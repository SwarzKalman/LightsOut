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
/// | disconnected | turned off by the app, the system does not know about it |
///
/// If blacking out ends for any reason (its source was unplugged, it was changed in System Settings),
/// the display is on again. If only the darkness is lost (macOS resets the colors), it is made dark again.
///
/// Sleep: the displays are never changed while the screens are asleep, because that blocks the app until they
/// wake up. A disconnected built-in display is turned on when they wake up, otherwise an external monitor may
/// stay black. A blacked out one needs no change, it stays dark.
class DisplaysViewModel: ObservableObject {
    private static let keepOneDisplayOnKey = "KeepOneDisplayOn"
    private static let turnOffBuiltInOnReconnectKey = "TurnOffBuiltInOnReconnect"
    private static let alwaysBlackOutKey = "AlwaysBlackOut"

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
    
    /// A display the app keeps dark. Its state is `.pending` or `.blackedOut`, and no other display has these.
    private struct BlackOut {
        let startedAt: Date
        var source: CGDirectDisplayID
        var notMirroredSince: Date?
    }
    
    private let system: DisplaySystem
    private let scheduler: ActionScheduler
    private let defaults: UserDefaults
    private let disconnectedDisplaysStore: DisconnectedDisplaysStore
    
    private var blackOuts: [CGDirectDisplayID: BlackOut] = [:]
    /// Where the displays are while all of them are on.
    private var arrangement: [CGDirectDisplayID: CGPoint] = [:]
    private var lastChange: Date
    
    /// How the built-in display was off before it was turned on automatically, nil if it was not.
    private var builtInStateBeforeRestore: DisplayState?
    
    private var screensAreAsleep = false
    private var lastWake: Date?
    /// Turned on because of sleeping, it has to be checked whether that worked.
    private var builtInTurnedOnForSleep: DisplayInfo?
    /// Turned off for a moment to get back their signal.
    private var restartingDisplays: [DisplayInfo] = []
    
    private var displayStatesObserver: AnyCancellable?
    private var pendingRefresh: AnyCancellable?
    private var pendingBlackOutCheck: AnyCancellable?
    private var pendingBuiltInRestore: AnyCancellable?
    private var pendingBuiltInTurnOff: AnyCancellable?
    private var pendingWakeCheck: AnyCancellable?
    
    init(system: DisplaySystem, scheduler: ActionScheduler, defaults: UserDefaults = .standard) {
        self.system = system
        self.scheduler = scheduler
        self.defaults = defaults
        disconnectedDisplaysStore = DisconnectedDisplaysStore(defaults: defaults)
        lastChange = scheduler.now
        keepOneDisplayOn = defaults.object(forKey: Self.keepOneDisplayOnKey) as? Bool ?? true
        turnOffBuiltInOnReconnect = defaults.object(forKey: Self.turnOffBuiltInOnReconnectKey) as? Bool ?? true
        alwaysBlackOut = defaults.bool(forKey: Self.alwaysBlackOutKey)
        
        // Displays that are on again become active while refreshing.
        displays = disconnectedDisplaysStore.load()
        refresh()
        system.onEvent = { [weak self] in self?.handle($0) }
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
}

// MARK: - Following the system

extension DisplaysViewModel {
    /// Refreshes the list when the user asks for it, so the screens must be awake.
    func fetchDisplays() {
        screensAreAsleep = false
        refresh()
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
        for id in blackOuts.keys where !onlineIDs.contains(id) {
            blackOuts[id] = nil
            system.restorePicture(of: id)
        }
        
        let knownDisplays = Dictionary(displays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var newDisplays: [DisplayInfo] = []
        for reported in online {
            let isBlackedOut = blackOuts[reported.id] != nil
            guard reported.isActive || reported.mirrorSource != nil || isBlackedOut else { continue }
            
            let state: DisplayState = reported.mirrorSource == nil ? .active : .mirrored
            // Known displays keep their object, because the views are watching it.
            let display = knownDisplays[reported.id] ?? DisplayInfo(
                id: reported.id,
                name: reported.name ?? "Display \(reported.id)",
                state: state,
                isPrimary: reported.isPrimary,
                isBuiltIn: reported.isBuiltIn
            )
            // Displays without a screen keep the name they had before.
            display.name = reported.name ?? display.name
            display.isPrimary = reported.isPrimary
            if !isBlackedOut { display.state = state }
            newDisplays.append(display)
        }
        
        // The system does not report disconnected displays, but they have to stay in the list.
        for display in displays where display.state == .disconnected && !newDisplays.contains(display) {
            display.isPrimary = false
            newDisplays.append(display)
        }
        
        displays = newDisplays.sorted { ($0.isPrimary ? 0 : 1, $0.id) < ($1.isPrimary ? 0 : 1, $1.id) }
        
        // While a display is off the others are rearranged, which must not replace the original arrangement.
        if arrangement.isEmpty || displays.allSatisfy({ $0.state == .active }) {
            arrangement = Dictionary(online.map { ($0.id, $0.origin) }, uniquingKeysWith: { first, _ in first })
        }
        disconnectedDisplaysStore.save(displays)
        checkBlackOuts()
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
            try system.move(origins, permanently: displays.allSatisfy { $0.state == .active })
        } catch {
            displaysLog.error("Failed to restore the arrangement: \(String(describing: error), privacy: .public)")
        }
    }
}

// MARK: - Turning displays off and on

extension DisplaysViewModel {
    func disconnectDisplay(display: DisplayInfo) throws(DisplayError) {
        guard try prepareTurningOff(display) else { return }
        
        do {
            try system.setEnabled(false, for: display.id)
        } catch {
            throw failure("Failed to disconnect '\(display.name)'.", error)
        }
        display.state = .disconnected
        disconnectedDisplaysStore.save(displays)
    }
    
    /// Blacks out the display: it stays connected, but gets completely dark.
    func disableDisplay(display: DisplayInfo) throws(DisplayError) {
        guard try prepareTurningOff(display) else { return }
        guard let source = displays.first(where: { $0 != display && $0.state == .active && reported($0)?.isActive == true }) else {
            throw DisplayError(msg: "'\(display.name)' can only be blacked out while another display is on.")
        }
        
        // Mirroring may show the picture for a moment, or reset the darkness.
        system.makeDark(display.id)
        do {
            try system.setMirrorSource(source.id, for: display.id)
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
        switch display.state {
        case .disconnected:
            try reconnect(display)
        case .blackedOut, .pending:
            try stopBlackingOut(display)
        case .active, .mirrored:
            break
        }
    }
    
    /// Turns on every display and returns the ones that could not be turned on.
    @discardableResult
    func resetAllDisplays() -> [DisplayInfo] {
        displaysLog.notice("Turning on all displays")
        builtInStateBeforeRestore = nil
        pendingBuiltInTurnOff = nil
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
        system.restoreDefaults()
        scheduleRefresh()
        return failed
    }
    
    /// Removes a disconnected display that cannot be turned on anymore, because it was unplugged.
    func forgetDisplay(_ display: DisplayInfo) {
        displays.removeAll { $0 == display }
        fetchDisplays()
    }
    
    /// Returns whether the display can be turned off now.
    private func prepareTurningOff(_ display: DisplayInfo) throws(DisplayError) -> Bool {
        guard display.state.isOn, canTurnOff(display) else {
            // The list may be stale (e.g. a monitor was unplugged), so let the views re-evaluate.
            objectWillChange.send()
            return false
        }
        try releaseMirroring(of: display)
        try turnOnDisplaysBlackedOut(through: display)
        if display.isBuiltIn { builtInStateBeforeRestore = nil }
        return true
    }
    
    private func reconnect(_ display: DisplayInfo) throws(DisplayError) {
        do {
            try system.setEnabled(true, for: display.id)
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
        
        // Without another monitor it was the unplugging that turned it on.
        if display.isBuiltIn, !isAnyPhysicalDisplayOn(besides: display) {
            builtInStateBeforeRestore = .blackedOut
        }
    }
    
    private func stopBlackingOut(_ display: DisplayInfo) throws(DisplayError) {
        // First of all the picture, so that the display does not stay dark if something fails.
        system.restorePicture(of: display.id)
        
        if reported(display)?.mirrorSource != nil {
            do {
                try system.setMirrorSource(nil, for: display.id)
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
        
        try releaseMirroring(of: display)
        try turnOnDisplaysBlackedOut(through: display)
        do {
            try system.setMirrorSource(source.id, for: display.id)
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
                    try system.setMirrorSource(nil, for: mirror.id)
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
        
        // Wait a little, a loose cable or a monitor changing its input may come back right away.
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
        // The built-in display may be the only one with a picture in these cases.
        guard !system.isScreenLocked, !justWokeUp else {
            displaysLog.notice("Keeping the built-in display on: locked or just woke up")
            return
        }
        
        refresh()
        guard let builtIn = builtInDisplay, builtIn.state == .active, isAnyPhysicalDisplayOn(besides: builtIn) else { return }
        displaysLog.notice("Turning the built-in display off again")
        do throws(DisplayError) {
            if previousState == .blackedOut {
                try disableDisplay(display: builtIn)
            } else {
                try disconnectDisplay(display: builtIn)
            }
        } catch {
            refresh()
        }
    }
    
    private func isAnyPhysicalDisplayOn(besides display: DisplayInfo) -> Bool {
        let notOn = Set(displays.filter { !$0.state.isOn }.map(\.id))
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
        pendingBuiltInRestore = nil
        pendingBuiltInTurnOff = nil
        pendingWakeCheck = nil
    }
    
    /// If the screens are still awake, the built-in display can be turned on before the Mac goes to sleep,
    /// so nothing has to change after waking up.
    private func systemWillSleep() {
        pendingBuiltInTurnOff = nil
        guard !screensAreAsleep else { return }
        builtInTurnedOnForSleep = turnOnBuiltInDisplay(reason: "the Mac is going to sleep") ?? builtInTurnedOnForSleep
    }
    
    private func systemWokeUp() {
        guard screensAreAsleep else { return wokeUp() }
        
        // Waking up the screens is normally reported separately. Make sure that missing it does not stop the app.
        pendingWakeCheck = scheduler.after(5) { [weak self] in
            guard let self, self.screensAreAsleep, self.system.onlineDisplays().contains(where: { !$0.isAsleep }) else { return }
            self.wokeUp()
        }
    }
    
    /// Changing the displays seconds after waking up can leave monitors behind a dock without a signal,
    /// so everything that needs a change is done right away.
    private func wokeUp() {
        screensAreAsleep = false
        lastWake = scheduler.now
        lastChange = scheduler.now
        
        turnOnRestartingDisplays()
        builtInTurnedOnForSleep = turnOnBuiltInDisplay(reason: "the screens woke up") ?? builtInTurnedOnForSleep
        checkBlackOuts()
        scheduleRefresh()
        
        pendingWakeCheck = scheduler.after(1.5) { [weak self] in self?.checkBuiltInDisplayAfterWake() }
    }
    
    private func checkBuiltInDisplayAfterWake() {
        var isTurnedOnLate = turnOnBuiltInDisplay(reason: "it was still off after waking up") != nil
        if let builtIn = builtInTurnedOnForSleep, reported(builtIn)?.isActive != true {
            // The previous attempt had no effect. With a closed lid this one does nothing either.
            try? system.setEnabled(true, for: builtIn.id)
            isTurnedOnLate = reported(builtIn)?.isActive == true
        }
        builtInTurnedOnForSleep = nil
        displaysLog.notice("Woke up, built-in display turned on late: \(isTurnedOnLate, privacy: .public)")
        
        guard isTurnedOnLate else { return }
        // This may have taken the signal of the external monitors. A dock needs some time before getting it back.
        pendingWakeCheck = scheduler.after(15) { [weak self] in self?.restartExternalDisplays() }
    }
    
    private func restartExternalDisplays() {
        guard let builtIn = builtInDisplay, builtIn.state == .active, reported(builtIn)?.isActive == true else { return }
        
        for display in displays where !display.isBuiltIn && display.state == .active {
            displaysLog.notice("Restarting display \(display.id, privacy: .public)")
            do throws(DisplayError) {
                try disconnectDisplay(display: display)
                restartingDisplays.append(display)
            } catch {}
        }
        pendingWakeCheck = scheduler.after(2) { [weak self] in self?.turnOnRestartingDisplays() }
    }
    
    private func turnOnRestartingDisplays() {
        for display in restartingDisplays {
            do throws(DisplayError) { try turnOnDisplay(display: display) } catch {}
        }
        restartingDisplays = []
    }
    
    /// Returns the built-in display if it was disconnected and could be turned on.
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
