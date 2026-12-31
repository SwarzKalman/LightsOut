//
//  DisplaysViewModel.swift
//  BlackoutTest

import Combine
import CoreGraphics
import SwiftUI

/// Keeps the list of displays and turns them on and off.
///
/// The state of a display always has to be what the user sees, so it follows the system:
///
/// | State | What the system has to say |
/// |---|---|
/// | active | on, with its own picture |
/// | mirrored | on, with the picture of another display |
/// | blackedOut | shows another display (this keeps windows away) and is completely dark |
/// | pending | being blacked out, for a few seconds |
/// | disconnected | turned off by this app or another one, only the hardware knows about it |
///
/// If blacking out ends for any reason (its source was unplugged, it was changed in System Settings),
/// the display is on again. If only the darkness is lost (macOS resets the colors), it is made dark again.
///
/// Sleep: the displays are never changed while the screens are asleep, because that blocks the app until they
/// wake up. Changing them right after waking up is even worse: a dock connects its monitors again at that time,
/// and then all screens may stay black although macOS reports them as on. So the app waits until the displays
/// have settled (`isSettling`). A blacked out built-in display needs no change after waking up. A disconnected
/// one has to be turned on, otherwise an external monitor may stay black.
class DisplaysViewModel: ObservableObject {
    enum TurnOffMethod: String, Codable {
        case blackOut
        case disconnect
    }
    
    /// Seconds after waking up until the displays can be changed safely.
    private static let settlingTime: TimeInterval = 15
    
    private static let keepOneDisplayOnKey = "KeepOneDisplayOn"
    private static let turnOffBuiltInOnReconnectKey = "TurnOffBuiltInOnReconnect"
    private static let alwaysBlackOutKey = "AlwaysBlackOut"
    private static let rememberTurnedOffKey = "RememberTurnedOff"
    private static let turnedOffDisplaysKey = "TurnedOffDisplays"

    @Published var displays: [DisplayInfo] = [] {
        didSet { observeDisplayStates() }
    }
    /// When enabled, the last display that is still on cannot be turned off.
    @Published var keepOneDisplayOn: Bool {
        didSet { defaults.set(keepOneDisplayOn, forKey: Self.keepOneDisplayOnKey) }
    }
    /// When enabled, a built-in display that was turned on automatically is turned off again
    /// once an external monitor is back.
    @Published var turnOffBuiltInOnReconnect: Bool {
        didSet { defaults.set(turnOffBuiltInOnReconnect, forKey: Self.turnOffBuiltInOnReconnectKey) }
    }
    /// When enabled, displays are blacked out instead of disconnected, even without holding Shift.
    @Published var alwaysBlackOut: Bool {
        didSet { defaults.set(alwaysBlackOut, forKey: Self.alwaysBlackOutKey) }
    }
    
    /// When enabled, displays that are off when the app quits are turned off again when it starts.
    @Published var rememberTurnedOff: Bool {
        didSet {
            defaults.set(rememberTurnedOff, forKey: Self.rememberTurnedOffKey)
            if !rememberTurnedOff { displaysToTurnOff = [] }
            saveTurnedOffDisplays()
        }
    }
    
    private struct TurnedOffDisplay: Codable, Equatable {
        let uuid: String
        let isBuiltIn: Bool
        let method: TurnOffMethod
    }
    
    /// A display the app keeps dark. Its state is `.pending` or `.blackedOut`.
    private struct BlackOut {
        let startedAt: Date
        var source: CGDirectDisplayID
        var notMirroredSince: Date?
    }
    
    /// How long a disconnected monitor is known to be there.
    private struct Presence {
        let since: Date
        /// Many monitors look unplugged for a while when they go to standby. This one does not, so it is really gone if it is missing.
        var isReliable = false
        var missingSince: Date?
    }
    
    private let system: DisplaySystem
    private let scheduler: ActionScheduler
    private let defaults: UserDefaults
    private let disconnectedDisplaysStore: DisconnectedDisplaysStore
    
    private var blackOuts: [CGDirectDisplayID: BlackOut] = [:]
    /// Displays the user has turned off right after waking up. They are `.pending` until the displays have settled.
    private var delayedTurnOffs: [CGDirectDisplayID: TurnOffMethod] = [:]
    /// These were off when the app was quit. They are turned off again as soon as it is safe.
    private var displaysToTurnOff: [TurnedOffDisplay] = []
    private let startedAt: Date
    private var presences: [CGDirectDisplayID: Presence] = [:]
    /// Unplugged monitors that are not listed anymore. Turning on everything still tries them, in case they are there.
    private var unpluggedDisplays: Set<CGDirectDisplayID> = []
    /// Displays that are off, but not because of this app, and when they were first seen.
    private var unknownDisplays: [CGDirectDisplayID: Date] = [:]
    /// The ones that were added to the list. What happens to them during sleep is up to the app that turned them off.
    private var displaysTurnedOffElsewhere: Set<CGDirectDisplayID> = []
    /// Where the displays are while all of them are on.
    private var arrangement: [CGDirectDisplayID: CGPoint] = [:]
    private var lastChange: Date
    
    /// How the built-in display was off before it was turned on automatically, nil if it was not.
    private var builtInStateBeforeRestore: DisplayState?
    
    private var screensAreAsleep = false
    private var lastWake: Date?
    /// The displays have just woken up, and changing them may leave them without a picture.
    private var isSettling = false
    private var hasChangedWhileSettling = false
    /// Turned on because of sleeping, it has to be checked whether that worked.
    private var builtInTurnedOnForSleep: DisplayInfo?
    /// Turned off for a moment to get back their signal.
    private var restartingDisplays: [DisplayInfo] = []
    
    private var displayStatesObserver: AnyCancellable?
    private var pendingRefresh: AnyCancellable?
    private var pendingBlackOutCheck: AnyCancellable?
    private var pendingOfflineCheck: AnyCancellable?
    private var pendingBuiltInRestore: AnyCancellable?
    private var pendingBuiltInTurnOff: AnyCancellable?
    private var pendingWakeStep: AnyCancellable?
    private var pendingStartStep: AnyCancellable?
    private var pendingRestart: AnyCancellable?
    
    init(system: DisplaySystem, scheduler: ActionScheduler, defaults: UserDefaults = .standard) {
        self.system = system
        self.scheduler = scheduler
        self.defaults = defaults
        disconnectedDisplaysStore = DisconnectedDisplaysStore(defaults: defaults)
        lastChange = scheduler.now
        startedAt = scheduler.now
        keepOneDisplayOn = defaults.object(forKey: Self.keepOneDisplayOnKey) as? Bool ?? true
        turnOffBuiltInOnReconnect = defaults.object(forKey: Self.turnOffBuiltInOnReconnectKey) as? Bool ?? true
        alwaysBlackOut = defaults.bool(forKey: Self.alwaysBlackOutKey)
        rememberTurnedOff = defaults.bool(forKey: Self.rememberTurnedOffKey)
        
        if rememberTurnedOff, let data = defaults.data(forKey: Self.turnedOffDisplaysKey) {
            displaysToTurnOff = (try? JSONDecoder().decode([TurnedOffDisplay].self, from: data)) ?? []
        }
        // Displays that are on again become active while refreshing.
        displays = disconnectedDisplaysStore.load()
        refresh()
        system.onEvent = { [weak self] in self?.handle($0) }
        scheduleRememberedTurnOff(after: Self.settlingTime)
    }
    
    private func handle(_ event: DisplayEvent) {
        switch event {
        case .changed:
            lastChange = scheduler.now
            scheduleRefresh()
        case .removed(let id):
            displayWasRemoved(id)
        case .added:
            displayWasAdded()
        case .screensWentToSleep:
            screensWentToSleep()
        case .screensWokeUp:
            wokeUp()
        case .systemWillSleep:
            systemWillSleep()
        case .systemWokeUp:
            systemWokeUp()
        }
    }
    
    private var builtInDisplay: DisplayInfo? { displays.first(where: \.isBuiltIn) }
    
    private func reported(_ display: DisplayInfo) -> SystemDisplay? {
        return system.onlineDisplays().first { $0.id == display.id }
    }
    
    /// Every change of the displays has to go through here.
    private func change(_ action: () throws -> Void) throws {
        try action()
        if isSettling { hasChangedWhileSettling = true }
    }
}

// MARK: - Following the system

extension DisplaysViewModel {
    /// Refreshes the list when the user asks for it, so the screens must be awake.
    func fetchDisplays() {
        screensAreAsleep = false
        refresh()
    }
    
    /// Refreshes the list for a command, which may arrive while the screens are asleep. Returns whether they are awake.
    func refreshIfAwake() -> Bool {
        refresh()
        return !screensAreAsleep
    }
    
    /// A single change is reported once per display, so wait for the reports to settle before refreshing.
    private func scheduleRefresh() {
        pendingRefresh = scheduler.after(0.5) { [weak self] in self?.refresh() }
    }
    
    private func refresh() {
        // The displays are not reported correctly while they are asleep. Waking up refreshes the list.
        guard !screensAreAsleep else { return }
        
        let online = system.onlineDisplays()
        let onlineIDs = Set(online.map(\.id))
        unpluggedDisplays.subtract(onlineIDs)
        displaysTurnedOffElsewhere.subtract(onlineIDs)
        for id in blackOuts.keys where !onlineIDs.contains(id) {
            blackOuts[id] = nil
            system.restorePicture(of: id)
        }
        let restartingIDs = restartingDisplays.map(\.id)
        delayedTurnOffs = delayedTurnOffs.filter { onlineIDs.contains($0.key) || restartingIDs.contains($0.key) }
        
        let knownDisplays = Dictionary(displays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var newDisplays: [DisplayInfo] = []
        for reported in online {
            let isTurnedOff = blackOuts[reported.id] != nil || delayedTurnOffs[reported.id] != nil
            guard reported.isActive || reported.mirrorSource != nil || isTurnedOff else { continue }
            
            let state: DisplayState = reported.mirrorSource == nil ? .active : .mirrored
            // Known displays keep their object, because the views are watching it.
            let display = knownDisplays[reported.id] ?? DisplayInfo(
                id: reported.id,
                name: reported.name ?? "Display \(reported.id)",
                state: state,
                isPrimary: reported.isPrimary,
                isBuiltIn: reported.isBuiltIn
            )
            display.uuid = reported.uuid ?? display.uuid
            // Displays without a screen keep the name they had before.
            display.name = reported.name ?? display.name
            display.isPrimary = reported.isPrimary
            if !isTurnedOff { display.state = state }
            newDisplays.append(display)
        }
        
        // The system does not report disconnected displays, but they have to stay in the list.
        // Unless they are on again with another ID.
        let onlineUUIDs = Set(online.compactMap(\.uuid))
        for display in displays where display.state == .disconnected && !newDisplays.contains(display) {
            if let uuid = display.uuid, onlineUUIDs.contains(uuid) { continue }
            display.isPrimary = false
            newDisplays.append(display)
        }
        
        displays = sorted(newDisplays)
        
        // While a display is off the others are rearranged, which must not replace the original arrangement.
        if arrangement.isEmpty || displays.allSatisfy({ $0.state == .active }) {
            arrangement = Dictionary(online.map { ($0.id, $0.origin) }, uniquingKeysWith: { first, _ in first })
        }
        disconnectedDisplaysStore.save(displays)
        checkBlackOuts()
        checkOfflineDisplays()
        saveTurnedOffDisplays()
    }
    
    private func sorted(_ displays: [DisplayInfo]) -> [DisplayInfo] {
        return displays.sorted { ($0.isPrimary ? 0 : 1, $0.id) < ($1.isPrimary ? 0 : 1, $1.id) }
    }
    
    /// Whether a display can be turned off depends on the state of all the others,
    /// so a state change of any display has to refresh every view.
    private func observeDisplayStates() {
        displayStatesObserver = Publishers.MergeMany(displays.map { $0.$state.dropFirst() })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }
    
    private func restoreArrangement() {
        let moved = system.onlineDisplays().filter {
            guard $0.mirrorSource == nil, let origin = arrangement[$0.id] else { return false }
            return origin != $0.origin
        }
        guard !moved.isEmpty else { return }
        
        // All displays that stay in place have to be included, otherwise the system may move them.
        let origins = arrangement.filter { id, _ in
            system.onlineDisplays().contains { $0.id == id && $0.mirrorSource == nil }
        }
        do {
            // Saving it permanently would also save which displays are mirrored.
            let isEverythingOn = displays.allSatisfy { $0.state == .active }
            try change { try system.move(origins, permanently: isEverythingOn) }
        } catch {
            displaysLog.error("Failed to restore the arrangement: \(String(describing: error), privacy: .public)")
        }
    }
}

// MARK: - Turning displays off and on

extension DisplaysViewModel {
    /// How clicking a display turns it off.
    func turnOffMethod(isShiftPressed: Bool) -> TurnOffMethod {
        return isShiftPressed || alwaysBlackOut ? .blackOut : .disconnect
    }
    
    func turnOff(_ display: DisplayInfo, _ method: TurnOffMethod) throws(DisplayError) {
        guard display.state.isOn, canTurnOff(display) else {
            // The list may be stale (e.g. a monitor was unplugged), so let the views re-evaluate.
            objectWillChange.send()
            return
        }
        if isSettling {
            displaysLog.notice("Turning off display \(display.id, privacy: .public) after the displays have settled")
            delayedTurnOffs[display.id] = method
            display.state = .pending
            return
        }
        
        try releaseMirroring(of: display)
        try turnOnDisplaysBlackedOut(through: display)
        if display.isBuiltIn { builtInStateBeforeRestore = nil }
        switch method {
        case .blackOut: try blackOut(display)
        case .disconnect: try disconnect(display)
        }
    }
    
    func isWaitingToTurnOff(_ display: DisplayInfo) -> Bool { delayedTurnOffs[display.id] != nil }
    
    private func turnOffDelayedDisplays() {
        let delayed = delayedTurnOffs
        delayedTurnOffs = [:]
        for display in displays {
            // It may be disconnected already, if it was unplugged while it was restarting.
            guard let method = delayed[display.id], display.state == .pending else { continue }
            display.state = stateWithoutApp(display)
            do throws(DisplayError) { try turnOff(display, method) } catch {}
        }
    }
    
    /// A display that is waiting to be turned off still has its picture.
    private func isStillOn(_ display: DisplayInfo) -> Bool {
        return display.state.isOn || delayedTurnOffs[display.id] != nil
    }
    
    /// The state of a display that is not turned off by the app.
    private func stateWithoutApp(_ display: DisplayInfo) -> DisplayState {
        return reported(display)?.mirrorSource == nil ? .active : .mirrored
    }
    
    private func disconnect(_ display: DisplayInfo) throws(DisplayError) {
        do {
            try change { try system.setEnabled(false, for: display.id) }
        } catch {
            throw failure("Failed to disconnect '\(display.name)'.", error)
        }
        display.state = .disconnected
        disconnectedDisplaysStore.save(displays)
    }
    
    /// The display stays connected, but gets completely dark.
    private func blackOut(_ display: DisplayInfo) throws(DisplayError) {
        guard let source = displays.first(where: { $0 != display && $0.state == .active && reported($0)?.isActive == true }) else {
            throw DisplayError(msg: "'\(display.name)' can only be blacked out while another display is on.")
        }
        
        // Mirroring may show the picture for a moment, or reset the darkness.
        system.makeDark(display.id)
        do {
            try change { try system.setMirrorSource(source.id, for: display.id) }
        } catch {
            system.restorePicture(of: display.id)
            throw failure("Failed to black out '\(display.name)'.", error)
        }
        system.makeDark(display.id)
        
        blackOuts[display.id] = BlackOut(startedAt: scheduler.now, source: source.id)
        display.state = .pending
        lastChange = scheduler.now
        scheduleBlackOutCheck()
    }
    
    func turnOnDisplay(display: DisplayInfo) throws(DisplayError) {
        displaysToTurnOff.removeAll { $0.uuid == display.uuid }
        switch display.state {
        case .disconnected:
            try reconnect(display)
        case .blackedOut, .pending:
            if delayedTurnOffs.removeValue(forKey: display.id) != nil {
                display.state = stateWithoutApp(display)
            } else {
                try stopBlackingOut(display)
            }
        case .active, .mirrored:
            break
        }
    }
    
    /// Turns on every display and returns the ones that could not be turned on.
    /// If all of them are on already, but the user cannot see anything, it gets back their signal.
    @discardableResult
    func resetAllDisplays() -> [DisplayInfo] {
        displaysLog.notice("Turning on all displays")
        builtInStateBeforeRestore = nil
        pendingBuiltInTurnOff = nil
        displaysToTurnOff = []
        let isEverythingOn = displays.allSatisfy { $0.state == .active }
        var failed: [DisplayInfo] = []
        for display in displays {
            do throws(DisplayError) {
                if display.state == .mirrored {
                    try stopMirroring(display)
                } else {
                    try turnOnDisplay(display: display)
                }
            } catch {
                failed.append(display)
            }
        }
        // Fails if they are really unplugged.
        for id in unpluggedDisplays { try? change { try system.setEnabled(true, for: id) } }
        system.restoreDefaults()
        scheduleRefresh()
        if isSettling {
            // Restarting them now could make it worse, but it is done as soon as it is safe.
            hasChangedWhileSettling = true
        } else if isEverythingOn {
            restartExternalDisplays()
        }
        return failed
    }
    
    /// Removes a disconnected display that cannot be turned on anymore, because it was unplugged.
    func forgetDisplay(_ display: DisplayInfo) {
        displays.removeAll { $0 == display }
        fetchDisplays()
    }
    
    private func reconnect(_ display: DisplayInfo) throws(DisplayError) {
        do {
            try change { try system.setEnabled(true, for: display.id) }
        } catch {
            // It may be on already, for example because the lid was opened.
            guard reported(display) != nil else {
                throw failure("Failed to turn on '\(display.name)'.", error)
            }
        }
        display.state = .active
        disconnectedDisplaysStore.save(displays)
    }
    
    private func failure(_ message: String, _ error: Error) -> DisplayError {
        displaysLog.error("\(message, privacy: .private) \(String(describing: error), privacy: .public)")
        return DisplayError(msg: message)
    }
}

// MARK: - Remembering displays that are off

extension DisplaysViewModel {
    /// They are on again as soon as the app quits, so this has to be saved all the time.
    private func saveTurnedOffDisplays() {
        guard rememberTurnedOff else { return defaults.set(nil, forKey: Self.turnedOffDisplaysKey) }
        
        let turnedOff = displays.compactMap { display -> TurnedOffDisplay? in
            guard let uuid = display.uuid, let method = methodToRemember(for: display) else { return nil }
            return TurnedOffDisplay(uuid: uuid, isBuiltIn: display.isBuiltIn, method: method)
        }
        let waiting = displaysToTurnOff.filter { entry in !turnedOff.contains { $0.uuid == entry.uuid } }
        defaults.set(try? JSONEncoder().encode(turnedOff + waiting), forKey: Self.turnedOffDisplaysKey)
    }
    
    private func methodToRemember(for display: DisplayInfo) -> TurnOffMethod? {
        if let method = delayedTurnOffs[display.id] { return method }
        guard !restartingDisplays.contains(display) else { return nil }
        // The built-in display may only be on until a monitor is connected again.
        let isOnForNow = display.isBuiltIn && turnOffBuiltInOnReconnect
        switch isOnForNow ? builtInStateBeforeRestore ?? display.state : display.state {
        case .disconnected: return .disconnect
        case .blackedOut, .pending: return .blackOut
        case .active, .mirrored: return nil
        }
    }
    
    private func scheduleRememberedTurnOff(after delay: TimeInterval) {
        guard !displaysToTurnOff.isEmpty else { return }
        pendingStartStep = scheduler.after(delay) { [weak self] in self?.turnOffRememberedDisplays() }
    }
    
    private func turnOffRememberedDisplays() {
        guard !screensAreAsleep, !isSettling, !system.isScreenLocked, scheduler.now.timeIntervalSince(lastChange) >= 5 else {
            return scheduleRememberedTurnOff(after: 5)
        }
        refresh()
        
        for entry in displaysToTurnOff {
            guard let display = displays.first(where: { $0.uuid == entry.uuid }) else { continue }
            // It may still be off after a crash, or be listed as off although it is not connected yet.
            guard display.state.isOn else { continue }
            // At least one display has to stay on, even if everything was off before.
            guard isAnyDisplayStayingOn else { continue }
            displaysLog.notice("Display \(display.id, privacy: .public) was off when the app was quit, turning it off again")
            displaysToTurnOff.removeAll { $0 == entry }
            do throws(DisplayError) { try turnOff(display, entry.method) } catch { refresh() }
        }
        
        if scheduler.now.timeIntervalSince(startedAt) >= 60 { forgetMissingDisplays() }
        saveTurnedOffDisplays()
        scheduleRememberedTurnOff(after: 5)
    }
    
    private var isAnyDisplayStayingOn: Bool {
        let turnedOffSoon = displays.filter { display in displaysToTurnOff.contains { $0.uuid == display.uuid } }.map(\.id)
        let notOn = displays.filter { !$0.state.isOn }.map(\.id)
        return system.onlineDisplays().contains {
            $0.isPhysical && $0.isActive && !turnedOffSoon.contains($0.id) && !notOn.contains($0.id)
        }
    }
    
    /// A monitor that is connected much later stays on. Without a monitor the built-in display stays on until there is one.
    private func forgetMissingDisplays() {
        if let builtIn = displaysToTurnOff.first(where: \.isBuiltIn) {
            builtInStateBeforeRestore = builtIn.method == .blackOut ? .blackedOut : .disconnected
        }
        displaysToTurnOff = []
    }
}

// MARK: - Displays that are off

extension DisplaysViewModel {
    /// The system does not tell when a display that is off gets unplugged, or when another app has turned one off.
    private func checkOfflineDisplays() {
        pendingOfflineCheck = nil
        // A dock may still be connecting its monitors. It is checked again once everything has settled.
        guard !screensAreAsleep, !isSettling, restartingDisplays.isEmpty else { return }
        guard let offline = system.offlineDisplays() else { return }
        
        removeUnpluggedDisplays(connected: Set(offline.map(\.id)))
        addUnknownDisplays(offline)
        
        if !unknownDisplays.isEmpty || displays.contains(where: { $0.state == .disconnected && !$0.isBuiltIn }) {
            pendingOfflineCheck = scheduler.after(3) { [weak self] in self?.checkOfflineDisplays() }
        }
    }
    
    /// Removing a monitor that is still there would be worse than listing one that is gone,
    /// so this needs a monitor that has been visible to the hardware long after it was turned off.
    private func removeUnpluggedDisplays(connected: Set<CGDirectDisplayID>) {
        let now = scheduler.now
        var current: [CGDirectDisplayID: Presence] = [:]
        for display in displays where display.state == .disconnected && !display.isBuiltIn {
            var presence = presences[display.id] ?? Presence(since: now)
            if connected.contains(display.id) {
                presence.missingSince = nil
                presence.isReliable = presence.isReliable || now.timeIntervalSince(presence.since) >= 60
            } else {
                presence.missingSince = presence.missingSince ?? now
            }
            current[display.id] = presence
        }
        presences = current
        
        let unplugged = displays.filter {
            guard let presence = current[$0.id], presence.isReliable, let since = presence.missingSince else { return false }
            return now.timeIntervalSince(since) >= 6
        }
        guard !unplugged.isEmpty else { return }
        for display in unplugged {
            displaysLog.notice("Display \(display.id, privacy: .public) was unplugged while it was off")
            presences[display.id] = nil
            unpluggedDisplays.insert(display.id)
        }
        displays.removeAll { unplugged.contains($0) }
        disconnectedDisplaysStore.save(displays)
    }
    
    /// A monitor that is just being connected is off for a moment too, so only add the ones that stay off.
    private func addUnknownDisplays(_ offline: [OfflineDisplay]) {
        let now = scheduler.now
        let known = Set(displays.map(\.id))
        unknownDisplays = Dictionary(offline.filter { !known.contains($0.id) }.map {
            ($0.id, unknownDisplays[$0.id] ?? now)
        }, uniquingKeysWith: { first, _ in first })
        
        let found = offline.filter { unknownDisplays[$0.id].map { now.timeIntervalSince($0) >= 3 } ?? false }
        guard !found.isEmpty else { return }
        for display in found {
            displaysLog.notice("Found display \(display.id, privacy: .public), which is off")
            unknownDisplays[display.id] = nil
            displaysTurnedOffElsewhere.insert(display.id)
            unpluggedDisplays.remove(display.id)
        }
        displays = sorted(displays + found.map {
            DisplayInfo(
                id: $0.id,
                name: $0.name ?? ($0.isBuiltIn ? "Built-in Display" : "Display \($0.id)"),
                state: .disconnected,
                isPrimary: false,
                isBuiltIn: $0.isBuiltIn
            )
        })
        disconnectedDisplaysStore.save(displays)
        
        // It may be the only display that is left.
        if found.contains(where: \.isBuiltIn) { scheduleBuiltInRestore() }
    }
}

// MARK: - Keep one display on

extension DisplaysViewModel {
    /// Whether turning off `display` is allowed by the "keep one display on" protection.
    func canTurnOff(_ display: DisplayInfo) -> Bool {
        return !keepOneDisplayOn || isAnotherDisplayOn(besides: display)
    }
    
    /// Asks the system instead of relying on `displays`, which may still contain unplugged monitors.
    private func isAnotherDisplayOn(besides display: DisplayInfo) -> Bool {
        let notOn = Set(displays.filter { !$0.state.isOn }.map(\.id))
        return system.onlineDisplays().contains {
            // Turning off its source ends the mirroring, so a mirrored display stays on by itself.
            $0.id != display.id && ($0.isActive || $0.mirrorSource != nil) && !notOn.contains($0.id)
        }
    }
}

// MARK: - Blacking out

extension DisplaysViewModel {
    /// Compares the blacked out displays with the system, and corrects the darkness or the state.
    private func checkBlackOuts() {
        guard !screensAreAsleep else { return }
        
        let now = scheduler.now
        let online = Dictionary(system.onlineDisplays().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for display in displays {
            // Unplugged displays are removed when the list is refreshed.
            guard var blackOut = blackOuts[display.id], let reported = online[display.id] else { continue }
            
            guard let source = reported.mirrorSource else {
                let since = blackOut.notMirroredSince ?? now
                blackOut.notMirroredSince = since
                blackOuts[display.id] = blackOut
                // It may only be missing for a moment while the displays are being rearranged.
                if now.timeIntervalSince(since) >= 1 { blackOutWasLost(display) }
                continue
            }
            blackOut.source = source
            blackOut.notMirroredSince = nil
            blackOuts[display.id] = blackOut
            
            let wasDark = system.isDark(display.id)
            if !wasDark {
                displaysLog.notice("Display \(display.id, privacy: .public) is not dark, making it dark")
                system.makeDark(display.id)
            }
            
            // macOS may reset the darkness after mirroring, so wait until it lasts. Do not wait forever though.
            let age = now.timeIntervalSince(blackOut.startedAt)
            if display.state == .pending, (wasDark && age >= 1) || age >= 5 {
                display.state = .blackedOut
            }
        }
        scheduleBlackOutCheck()
    }
    
    /// The colors can be reset without any notification, so keep checking while a display is dark.
    private func scheduleBlackOutCheck() {
        guard !blackOuts.isEmpty, !screensAreAsleep else {
            pendingBlackOutCheck = nil
            return
        }
        let isSettled = scheduler.now.timeIntervalSince(lastChange) > 10
        pendingBlackOutCheck = scheduler.after(isSettled ? 5 : 1) { [weak self] in self?.checkBlackOuts() }
    }
    
    /// The system ended the mirroring, so the display is on again and must not stay dark.
    private func blackOutWasLost(_ display: DisplayInfo) {
        displaysLog.notice("Display \(display.id, privacy: .public) is not mirrored anymore, showing its picture")
        endBlackOut(of: display, state: .active)
        
        // It was turned on by unplugging, or by a dock that connected its monitor again after sleep.
        if display.isBuiltIn, justWokeUp || !isAnyPhysicalDisplayOn(besides: display) {
            builtInStateBeforeRestore = .blackedOut
            scheduleBuiltInTurnOff()
        }
    }
    
    private func stopBlackingOut(_ display: DisplayInfo) throws(DisplayError) {
        // First of all the picture, so that the display does not stay dark if something fails.
        system.restorePicture(of: display.id)
        
        if reported(display)?.mirrorSource != nil {
            do {
                try change { try system.setMirrorSource(nil, for: display.id) }
            } catch {
                // The system may have ended the mirroring in the meantime, then there is nothing left to do.
                if reported(display)?.mirrorSource != nil {
                    endBlackOut(of: display, state: .mirrored)
                    throw failure("'\(display.name)' is on, but it still shows another display.", error)
                }
            }
        }
        endBlackOut(of: display, state: .active)
        restoreArrangement()
    }
    
    /// The only place where blacking out ends, so the picture always comes back.
    private func endBlackOut(of display: DisplayInfo, state: DisplayState) {
        blackOuts[display.id] = nil
        system.restorePicture(of: display.id)
        display.state = state
    }
    
    /// These displays would lose their source, so they are turned on instead of staying dark on their own.
    private func turnOnDisplaysBlackedOut(through source: DisplayInfo) throws(DisplayError) {
        for display in displays where blackOuts[display.id]?.source == source.id {
            try stopBlackingOut(display)
        }
    }
}

// MARK: - Showing the picture of another display

extension DisplaysViewModel {
    /// The display whose picture `display` can show: the built-in one if it is on, the primary one otherwise.
    func mirroringSource(for display: DisplayInfo) -> DisplayInfo? {
        guard !display.isBuiltIn else { return nil }
        let candidates = displays.filter { $0 != display && $0.state == .active }
        return candidates.first(where: \.isBuiltIn) ?? candidates.first(where: \.isPrimary)
    }
    
    func startMirroring(_ display: DisplayInfo) throws(DisplayError) {
        guard display.state == .active, let source = mirroringSource(for: display) else { return }
        guard !isSettling else {
            throw DisplayError(msg: "The displays are still waking up. Try again in a few seconds.")
        }
        
        try releaseMirroring(of: display)
        try turnOnDisplaysBlackedOut(through: display)
        do {
            try change { try system.setMirrorSource(source.id, for: display.id) }
        } catch {
            throw failure("Failed to show '\(source.name)' on '\(display.name)'.", error)
        }
        display.state = .mirrored
    }
    
    func stopMirroring(_ display: DisplayInfo) throws(DisplayError) {
        guard display.state == .mirrored else { return }
        
        try releaseMirroring(of: display)
        restoreArrangement()
    }
    
    /// Ends the mirroring `display` takes part in, no matter if it shows another display or is shown on others.
    private func releaseMirroring(of display: DisplayInfo) throws(DisplayError) {
        for mirror in displays where mirror.state == .mirrored {
            let source = reported(mirror)?.mirrorSource
            guard mirror == display || source == display.id else { continue }
            if source != nil {
                do {
                    try change { try system.setMirrorSource(nil, for: mirror.id) }
                } catch {
                    guard reported(mirror)?.mirrorSource == nil else {
                        throw failure("Failed to stop mirroring on '\(mirror.name)'.", error)
                    }
                }
            }
            mirror.state = .active
        }
    }
}

// MARK: - Unplugging and plugging monitors

extension DisplaysViewModel {
    private func displayWasRemoved(_ id: CGDirectDisplayID) {
        // Waking up takes care of everything that happened during sleep.
        guard !screensAreAsleep else { return }
        // Turning a display off in the app is reported as a removal too, but that is intentional.
        if let display = displays.first(where: { $0.id == id }), !display.state.isOn { return }
        
        for display in displays where blackOuts[display.id]?.source == id && reported(display)?.mirrorSource == nil {
            displaysLog.notice("Display \(display.id, privacy: .public) lost the display it was blacked out through")
            endBlackOut(of: display, state: .active)
            if display.isBuiltIn {
                builtInStateBeforeRestore = .blackedOut
                // Another monitor may still be on.
                scheduleBuiltInTurnOff()
            }
        }
        
        scheduleBuiltInRestore()
    }
    
    /// Wait a little, a loose cable or a monitor changing its input may come back right away.
    private func scheduleBuiltInRestore() {
        pendingBuiltInRestore = scheduler.after(3) { [weak self] in self?.restoreBuiltInDisplayIfNeeded() }
    }
    
    /// Turns the built-in display back on when the last other display is unplugged.
    private func restoreBuiltInDisplayIfNeeded() {
        guard !screensAreAsleep, let builtIn = builtInDisplay, builtIn.state == .disconnected,
              !isAnyPhysicalDisplayOn(besides: builtIn) else { return }
        
        if turnOnBuiltInDisplay(reason: "no other display is on") != nil {
            builtInStateBeforeRestore = .disconnected
        }
    }
    
    private func displayWasAdded() {
        guard !screensAreAsleep else { return }
        scheduleBuiltInTurnOff()
    }
    
    /// Turns the built-in display off again if it was only on because the last other display was unplugged.
    private func scheduleBuiltInTurnOff() {
        guard builtInStateBeforeRestore != nil else { return }
        // Wait until the new monitor is set up, it must be on before the built-in display goes off.
        pendingBuiltInTurnOff = scheduler.after(2) { [weak self] in self?.turnOffRestoredBuiltInDisplayIfNeeded() }
    }
    
    private func turnOffRestoredBuiltInDisplayIfNeeded() {
        guard !screensAreAsleep, turnOffBuiltInOnReconnect, let previousState = builtInStateBeforeRestore else { return }
        
        refresh()
        guard let builtIn = builtInDisplay, builtIn.state == .active, isAnyPhysicalDisplayOn(besides: builtIn) else { return }
        
        // The built-in display may be the only one with a picture in these cases, so try again later.
        guard !system.isScreenLocked, !justWokeUp else {
            pendingBuiltInTurnOff = scheduler.after(5) { [weak self] in self?.turnOffRestoredBuiltInDisplayIfNeeded() }
            return
        }
        
        displaysLog.notice("Turning the built-in display off again")
        do throws(DisplayError) {
            try turnOff(builtIn, previousState == .blackedOut ? .blackOut : .disconnect)
        } catch {
            refresh()
        }
    }
    
    private func isAnyPhysicalDisplayOn(besides display: DisplayInfo) -> Bool {
        let notOn = Set(displays.filter { !isStillOn($0) }.map(\.id))
        return system.onlineDisplays().contains {
            $0.id != display.id && $0.isPhysical && $0.isActive && !notOn.contains($0.id)
        }
    }
}

// MARK: - Sleep

extension DisplaysViewModel {
    private func screensWentToSleep() {
        screensAreAsleep = true
        pendingRefresh = nil
        pendingBlackOutCheck = nil
        pendingOfflineCheck = nil
        pendingBuiltInRestore = nil
        pendingBuiltInTurnOff = nil
        pendingWakeStep = nil
        pendingRestart = nil
    }
    
    /// If the screens are still awake, the built-in display can be turned on before the Mac goes to sleep,
    /// so nothing has to change after waking up. It fails if the screens fall asleep at the same moment.
    private func systemWillSleep() {
        pendingBuiltInTurnOff = nil
        guard !screensAreAsleep else { return }
        turnOnBuiltInDisplayForSleep(reason: "the Mac is going to sleep")
    }
    
    private func systemWokeUp() {
        guard screensAreAsleep else { return wokeUp() }
        
        // Waking up the screens is normally reported separately. Make sure that missing it does not stop the app.
        pendingWakeStep = scheduler.after(5) { [weak self] in
            guard let self, self.screensAreAsleep, self.system.onlineDisplays().contains(where: { !$0.isAsleep }) else { return }
            self.wokeUp()
        }
    }
    
    private func wokeUp() {
        let now = scheduler.now
        // The Mac and the screens report it separately.
        if !screensAreAsleep, let lastWake, now.timeIntervalSince(lastWake) < 5 { return }
        
        screensAreAsleep = false
        lastWake = now
        lastChange = now
        isSettling = true
        hasChangedWhileSettling = false
        checkBlackOuts()
        scheduleRefresh()
        pendingWakeStep = scheduler.after(3) { [weak self] in self?.checkMonitorsAfterWake() }
    }
    
    /// If the monitor was unplugged during sleep, there is no picture anywhere, and no signal to lose. So do not wait.
    private func checkMonitorsAfterWake() {
        if let builtIn = builtInDisplay, builtIn.state == .disconnected, !isAnyPhysicalDisplayOn(besides: builtIn) {
            turnOnRestartingDisplays()
            if turnOnBuiltInDisplay(reason: "no other display is on after waking up") != nil {
                builtInStateBeforeRestore = .disconnected
            }
        }
        pendingWakeStep = scheduler.after(Self.settlingTime - 3) { [weak self] in self?.displaysHaveSettled() }
    }
    
    private func displaysHaveSettled() {
        turnOnRestartingDisplays()
        checkBuiltInTurnedOnForSleep()
        turnOnBuiltInDisplayForSleep(reason: "the displays have settled after waking up")
        displaysLog.notice("Displays have settled, changed after waking up: \(self.hasChangedWhileSettling, privacy: .public)")
        
        guard hasChangedWhileSettling else { return finishSettling() }
        pendingWakeStep = scheduler.after(3) { [weak self] in
            self?.checkBuiltInTurnedOnForSleep()
            self?.restartExternalDisplays()
            self?.pendingWakeStep = self?.scheduler.after(5) { [weak self] in self?.finishSettling() }
        }
    }
    
    private func turnOnBuiltInDisplayForSleep(reason: String) {
        guard let builtIn = builtInDisplay, !displaysTurnedOffElsewhere.contains(builtIn.id) else { return }
        builtInTurnedOnForSleep = turnOnBuiltInDisplay(reason: reason) ?? builtInTurnedOnForSleep
    }
    
    /// Turning it on may report success without any effect. With a closed lid trying it again does nothing either.
    private func checkBuiltInTurnedOnForSleep() {
        guard let builtIn = builtInTurnedOnForSleep, reported(builtIn)?.isActive != true else { return }
        displaysLog.notice("The built-in display is still off, turning it on again")
        try? change { try system.setEnabled(true, for: builtIn.id) }
    }
    
    private func finishSettling() {
        builtInTurnedOnForSleep = nil
        isSettling = false
        turnOffDelayedDisplays()
        checkOfflineDisplays()
    }
    
    /// Gets back the picture of displays that are black although macOS reports them as on.
    /// For the Mac this is the same as unplugging the monitors for a moment, so the built-in display must be on.
    private func restartExternalDisplays() {
        guard let builtIn = builtInDisplay, isStillOn(builtIn), reported(builtIn)?.isActive == true else { return }
        
        for display in displays where !display.isBuiltIn && isStillOn(display) && display.state != .mirrored {
            displaysLog.notice("Restarting display \(display.id, privacy: .public)")
            do throws(DisplayError) {
                try disconnect(display)
                restartingDisplays.append(display)
            } catch {}
        }
        pendingRestart = scheduler.after(2) { [weak self] in self?.turnOnRestartingDisplays() }
    }
    
    private func turnOnRestartingDisplays() {
        for display in restartingDisplays {
            guard display.state == .disconnected else { continue }
            do throws(DisplayError) { try reconnect(display) } catch { continue }
            if delayedTurnOffs[display.id] != nil { display.state = .pending }
        }
        restartingDisplays = []
    }
    
    /// Returns the built-in display if it was disconnected and could be turned on.
    @discardableResult
    private func turnOnBuiltInDisplay(reason: String) -> DisplayInfo? {
        guard let builtIn = builtInDisplay, builtIn.state == .disconnected else { return nil }
        do throws(DisplayError) {
            try turnOnDisplay(display: builtIn)
            displaysLog.notice("Turned on the built-in display: \(reason, privacy: .public)")
            return builtIn
        } catch {
            return nil
        }
    }
    
    private var justWokeUp: Bool {
        guard let lastWake else { return false }
        return scheduler.now.timeIntervalSince(lastWake) < 30
    }
}
