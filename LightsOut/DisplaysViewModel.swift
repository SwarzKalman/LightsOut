//
//  DisplaysViewModel.swift
//  BlackoutTest

import Combine
import CoreGraphics
import os
import SwiftUI

@_silgen_name("CGSConfigureDisplayEnabled")
func CGSConfigureDisplayEnabled(_ cid: CGDisplayConfigRef, _ display: UInt32, _ enabled: Bool) -> Int

private let displayReconfigurationCallback: CGDisplayReconfigurationCallBack = { displayID, flags, userInfo in
    guard !flags.contains(.beginConfigurationFlag), let userInfo else { return }
    let viewModel = Unmanaged<DisplaysViewModel>.fromOpaque(userInfo).takeUnretainedValue()
    DispatchQueue.main.async { [weak viewModel] in
        viewModel?.scheduleRefresh()
        if flags.contains(.removeFlag) {
            viewModel?.displayWasRemoved(displayID)
        }
        if flags.contains(.addFlag) {
            viewModel?.displayWasAdded()
        }
    }
}

class DisplaysViewModel: ObservableObject {
    private static let keepOneDisplayOnKey = "KeepOneDisplayOn"
    private static let turnOffBuiltInOnReconnectKey = "TurnOffBuiltInOnReconnect"
    private static let alwaysBlackOutKey = "AlwaysBlackOut"

    @Published var displays: [DisplayInfo] = [] {
        didSet { observeDisplayStates() }
    }
    /// When enabled, the last display that is still on cannot be turned off.
    @Published var keepOneDisplayOn: Bool = UserDefaults.standard.object(forKey: keepOneDisplayOnKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepOneDisplayOn, forKey: Self.keepOneDisplayOnKey) }
    }
    /// When enabled, a built-in display that was turned on automatically is turned off again
    /// once an external monitor is back.
    @Published var turnOffBuiltInOnReconnect: Bool = UserDefaults.standard.object(forKey: turnOffBuiltInOnReconnectKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(turnOffBuiltInOnReconnect, forKey: Self.turnOffBuiltInOnReconnectKey) }
    }
    /// When enabled, displays are blacked out instead of disconnected, even without holding Shift.
    @Published var alwaysBlackOut: Bool = UserDefaults.standard.bool(forKey: alwaysBlackOutKey) {
        didSet { UserDefaults.standard.set(alwaysBlackOut, forKey: Self.alwaysBlackOutKey) }
    }
    private var displayStatesObserver: AnyCancellable?
    private var gammaService = GammaUpdateService()
    private var arrengementCache = DisplayArrangementCacheService()
    private var pendingRefresh: DispatchWorkItem?
    private var pendingBuiltInRestore: DispatchWorkItem?
    private var pendingBuiltInTurnOff: DispatchWorkItem?
    /// How the built-in display was off before it was turned on automatically, nil if it was not.
    private var builtInStateBeforeRestore: DisplayState?
    private var lastWake: Date?
    private var pendingWakeRecovery: DispatchWorkItem?
    private var builtInTurnedOnForSleep = false
    private var sleepObservers: Set<AnyCancellable> = []
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "LightsOut", category: "displays")
    private var disconnectedDisplaysStore = DisconnectedDisplaysStore()
    
    init() {
        // Displays that are on again are replaced by their active counterpart while fetching.
        displays = disconnectedDisplaysStore.load()
        fetchDisplays()
        CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, Unmanaged.passUnretained(self).toOpaque())
        observeSleep()
    }
    
    deinit {
        CGDisplayRemoveReconfigurationCallback(displayReconfigurationCallback, Unmanaged.passUnretained(self).toOpaque())
    }
    
    /// A single change is reported once per display, so wait for the reports to settle before refreshing.
    fileprivate func scheduleRefresh() {
        pendingRefresh?.cancel()
        let refresh = DispatchWorkItem { [weak self] in self?.fetchDisplays() }
        pendingRefresh = refresh
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: refresh)
    }
    
    func fetchDisplays() {
        print("Fetching displays.")
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        var activeDisplays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &activeDisplays, &displayCount)
        
        let primaryDisplayID = CGMainDisplayID()
        
        // Known displays keep their object, so their mirroring links and pending changes survive a refresh.
        let knownDisplays = Dictionary(displays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        
        // A display showing the picture of another one is online, but not active.
        var onlineCount: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &onlineCount)
        var onlineDisplays = [CGDirectDisplayID](repeating: 0, count: Int(onlineCount))
        CGGetOnlineDisplayList(onlineCount, &onlineDisplays, &onlineCount)
        let mirroredIDs = Set(onlineDisplays.prefix(Int(onlineCount)).filter { CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay })
        let displayIDs = Set(activeDisplays.prefix(Int(displayCount))).union(mirroredIDs)
        
        var new_displays = Set(displayIDs.map { displayID in
            let screenName = NSScreen.screens.first(where: { $0.displayID == displayID })?.localizedName
            let state: DisplayState = mirroredIDs.contains(displayID) ? .mirrored : .active
            if let known = knownDisplays[displayID] {
                // Mirrored displays have no screen, so keep the name they had before.
                known.name = screenName ?? known.name
                known.isPrimary = displayID == primaryDisplayID
                // Follow changes made outside of the app, but a blacked out display is mirrored by the app.
                if known.state != .blackedOut && known.state != .pending && known.state != state {
                    known.state = state
                }
                return known
            }
            return DisplayInfo(
                id: displayID,
                name: screenName ?? "Display \(displayID)",
                state: state,
                isPrimary: displayID == primaryDisplayID
            )
        })
        
        // Ensuring the off/pending displays are not "deleted" - manually adding them to the new list.
        for display in displays {
            // Unlike disconnected ones, blacked out displays stay online until they are unplugged.
            let isUnplugged = display.state == .blackedOut && CGDisplayIsOnline(display.id) != 1
            if (display.state.isOff() && !isUnplugged) || display.state == .pending {
                display.isPrimary = false
                new_displays.insert(display)
            }
        }
        
        displays = Array(new_displays)
        
        displays.sort {
            if $0.isPrimary {
                return true
            }
            if $1.isPrimary {
                return false
            }
            return $0.id < $1.id
        }
        
        // While a display is off the others are rearranged, which must not replace the original arrangement.
        if !arrengementCache.hasArrangement || displays.allSatisfy({ $0.state == .active }) {
            try! arrengementCache.cache()
        }
        disconnectedDisplaysStore.save(displays)
    }
    
    func disconnectDisplay(display: DisplayInfo) throws(DisplayError) {
        guard canTurnOff(display) else {
            // The list may be stale (e.g. a monitor was unplugged), so let the views re-evaluate.
            objectWillChange.send()
            return
        }
        
        try releaseMirroring(of: display)
        if display.isBuiltIn { builtInStateBeforeRestore = nil }
        display.state = .pending
        var cid: CGDisplayConfigRef?
        let beginStatus = CGBeginDisplayConfiguration(&cid)
        
        guard beginStatus == .success, let config = cid else {
            display.state = .active
            throw DisplayError(msg: "Failed to begin configuring '\(display.name)'.")
        }
        
        let status = CGSConfigureDisplayEnabled(config, display.id, false)
        guard status == 0 else {
            CGCancelDisplayConfiguration(config)
            display.state = .active
            throw DisplayError(msg: "Failed to disconnect '\(display.name)'.")
        }
        
        let completeStatus = CGCompleteDisplayConfiguration(config, .forAppOnly)
        guard completeStatus == .success else {
            display.state = .active
            throw DisplayError(msg: "Failed to finish configuring '\(display.name)'.")
        }
        
        display.state = .disconnected
        unRegisterMirrors(display: display)
        disconnectedDisplaysStore.save(displays)
    }

    
    func disableDisplay(display: DisplayInfo) throws(DisplayError) {
        guard canTurnOff(display) else {
            // The list may be stale (e.g. a monitor was unplugged), so let the views re-evaluate.
            objectWillChange.send()
            return
        }
        
        try releaseMirroring(of: display)
        if display.isBuiltIn { builtInStateBeforeRestore = nil }
        display.state = .pending
        
        
        do {
            guard let alternateDisplay = selectAlternateDisplay(excluding: display.id) else {
                throw DisplayError(msg: "No suitable alternate display found for mirroring.")
            }
            try mirrorDisplay(display, to: alternateDisplay)
            gammaService.setZeroGamma(for: display)
        } catch {
            display.state = .active
            throw DisplayError(msg: "Failed to apply a mirror-based disable to '\(display.name)'.")
        }
        unRegisterMirrors(display: display)
    }
    
    /// Removes a disconnected display that cannot be turned on anymore, because it was unplugged.
    func forgetDisplay(_ display: DisplayInfo) {
        displays.removeAll { $0 == display }
        fetchDisplays()
    }
    
    func turnOnDisplay(display: DisplayInfo) throws(DisplayError) {
        switch display.state {
        case .disconnected:
            try reconnectDisplay(display: display)
        // Pending means the display is being mirrored and dimmed, which enabling it stops.
        case .blackedOut, .pending:
            try enableDisplay(display: display)
        default:
            break
        }
    }
    
    /// Turns on every display and returns the ones that could not be turned on.
    @discardableResult
    func resetAllDisplays() -> [DisplayInfo] {
        builtInStateBeforeRestore = nil
        var failed: [DisplayInfo] = []
        for display in displays {
            do {
                if display.state == .mirrored {
                    try stopMirroring(display)
                } else {
                    try turnOnDisplay(display: display)
                }
            } catch {
                print(error.msg)
                failed.append(display)
            }
        }
        CGDisplayRestoreColorSyncSettings()
        CGRestorePermanentDisplayConfiguration()
        return failed
    }
    
    /// Displays blacked out by mirroring `display` lose their source when it goes off, so they are turned on again.
    func unRegisterMirrors(display: DisplayInfo) {
        for mirror in display.mirroredTo where mirror.state == .blackedOut || mirror.state == .pending {
            gammaService.restoreGamma(for: mirror)
            if CGDisplayIsInMirrorSet(mirror.id) == 1 {
                do {
                    try unmirrorDisplay(mirror)
                } catch {
                    print("Failed to unmirror '\(mirror.name)': \(error)")
                }
            }
            mirror.state = .active
            mirror.mirrorSource = nil
        }
        display.mirroredTo.removeAll()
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
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        var activeDisplays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &activeDisplays, &displayCount)
        
        // Turning off the source ends the mirroring, so a mirrored display stays on by itself.
        if displays.contains(where: { $0 != display && $0.state == .mirrored && CGDisplayIsOnline($0.id) == 1 }) { return true }
        
        // A blacked out display can still be reported by the system, although it is black.
        let notOn = Set(displays.filter { $0.state != .active }.map(\.id))
        
        return activeDisplays.prefix(Int(displayCount)).contains { $0 != display.id && !notOn.contains($0) }
    }
    
    /// Whether a display can be turned off depends on the state of all the others,
    /// so a state change of any display has to refresh every view.
    private func observeDisplayStates() {
        displayStatesObserver = Publishers.MergeMany(displays.map { $0.$state.dropFirst() })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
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
        do {
            try mirrorDisplay(display, to: source)
        } catch {
            throw DisplayError(msg: "Failed to show '\(source.name)' on '\(display.name)'.")
        }
        display.state = .mirrored
    }
    
    func stopMirroring(_ display: DisplayInfo) throws(DisplayError) {
        guard display.state == .mirrored else { return }
        
        try releaseMirroring(of: display)
        do {
            try arrengementCache.restore()
        } catch {
            print("Failed to restore the display arrangement: \(error)")
        }
    }
    
    /// Ends the mirroring `display` takes part in, no matter if it shows another display or is shown on others.
    private func releaseMirroring(of display: DisplayInfo) throws(DisplayError) {
        for mirror in displays where mirror.state == .mirrored {
            guard mirror == display || CGDisplayMirrorsDisplay(mirror.id) == display.id else { continue }
            do {
                try unmirrorDisplay(mirror)
            } catch {
                throw DisplayError(msg: "Failed to stop mirroring on '\(mirror.name)'.")
            }
            mirror.state = .active
        }
    }
}

// MARK: - Built-in display auto-restore

extension DisplaysViewModel {
    /// Turns the built-in display back on when the last other display is unplugged.
    fileprivate func displayWasRemoved(_ displayID: CGDirectDisplayID) {
        // Turning a display off in the app is reported as a removal too, but that is intentional.
        if let display = displays.first(where: { $0.id == displayID }), display.state.isOff() || display.state == .pending { return }
        
        // Wait a little, a loose cable or a monitor changing its input may come back right away.
        pendingBuiltInRestore?.cancel()
        let restore = DispatchWorkItem { [weak self] in self?.restoreBuiltInDisplayIfNeeded() }
        pendingBuiltInRestore = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: restore)
    }
    
    private func restoreBuiltInDisplayIfNeeded() {
        guard let builtIn = displays.first(where: { $0.isBuiltIn && $0.state.isOff() }),
              !isAnyPhysicalDisplayOn() else { return }
        
        let previousState = builtIn.state
        do {
            try turnOnDisplay(display: builtIn)
            builtInStateBeforeRestore = previousState
        } catch {
            print("Failed to restore the built-in display: \(error.msg)")
        }
    }
    
    /// Turns the built-in display off again if it was only on because the last other display was unplugged.
    fileprivate func displayWasAdded() {
        guard builtInStateBeforeRestore != nil else { return }
        
        // Wait until the new monitor is set up, it must be on before the built-in display goes off.
        pendingBuiltInTurnOff?.cancel()
        let turnOff = DispatchWorkItem { [weak self] in self?.turnOffRestoredBuiltInDisplayIfNeeded() }
        pendingBuiltInTurnOff = turnOff
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: turnOff)
    }
    
    private func turnOffRestoredBuiltInDisplayIfNeeded() {
        guard turnOffBuiltInOnReconnect, let previousState = builtInStateBeforeRestore else { return }
        // The built-in display may be the only one with a picture in these cases.
        guard !isScreenLocked, !justWokeUp else {
            log.notice("Keeping the built-in display on: locked or just woke up")
            return
        }
        
        fetchDisplays()
        guard let builtIn = displays.first(where: { $0.isBuiltIn && $0.state == .active }),
              isAnyPhysicalDisplayOn(besides: builtIn) else { return }
        log.notice("Turning the built-in display off again")
        
        do {
            if previousState == .blackedOut {
                try disableDisplay(display: builtIn)
            } else {
                try disconnectDisplay(display: builtIn)
            }
        } catch {
            print("Failed to turn the built-in display off again: \(error.msg)")
            builtIn.state = .active
            fetchDisplays()
        }
    }
    
    private func isAnyPhysicalDisplayOn(besides display: DisplayInfo? = nil) -> Bool {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        var activeDisplays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &activeDisplays, &displayCount)
        
        let off = Set(displays.filter { $0.state.isOff() }.map(\.id))
        // Without any monitor macOS may create a placeholder display, which has no known vendor.
        let unknownVendors: Set<UInt32> = [0, UInt32(kDisplayVendorIDUnknown), .max]
        
        return activeDisplays.prefix(Int(displayCount)).contains {
            $0 != display?.id && !off.contains($0) && !unknownVendors.contains(CGDisplayVendorNumber($0))
        }
    }
}

// MARK: - Sleep

extension DisplaysViewModel {
    /// With the built-in display off, macOS may not draw the desktop on the external monitor after the screens
    /// wake up. But changing the displays right after waking up can leave monitors behind a dock without a signal.
    /// So the built-in display is turned on while the screens are going to sleep, and nothing is changed after
    /// waking up unless that failed.
    private func observeSleep() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in self?.prepareForSleep(reason: "screens went to sleep") }
            .store(in: &sleepObservers)
        // Must run before the notification returns, because the system goes to sleep after that.
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in self?.prepareForSleep(reason: "going to sleep") }
            .store(in: &sleepObservers)
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.recoverAfterWake() }
            .store(in: &sleepObservers)
        workspace.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in self?.recoverAfterWake() }
            .store(in: &sleepObservers)
    }
    
    private func prepareForSleep(reason: String) {
        pendingWakeRecovery?.cancel()
        pendingBuiltInTurnOff?.cancel()
        if turnOnBuiltInDisplay(reason: reason) { builtInTurnedOnForSleep = true }
    }
    
    private func recoverAfterWake() {
        lastWake = Date()
        pendingWakeRecovery?.cancel()
        let recovery = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var changed = self.turnOnBuiltInDisplay(reason: "it was still off after waking up")
            if self.builtInTurnedOnForSleep, let builtIn = self.displays.first(where: \.isBuiltIn), CGDisplayIsActive(builtIn.id) != 1 {
                // The change made while the screens were asleep had no effect. With a closed lid this does nothing.
                try? self.reconnectDisplay(display: builtIn)
                changed = CGDisplayIsActive(builtIn.id) == 1
            }
            self.builtInTurnedOnForSleep = false
            self.log.notice("Woke up, displays changed: \(changed, privacy: .public)")
            if changed { self.scheduleExternalDisplayRestart() }
        }
        pendingWakeRecovery = recovery
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: recovery)
    }
    
    /// Gets back the signal of external monitors after the displays had to be changed right after waking up.
    private func scheduleExternalDisplayRestart() {
        let restart = DispatchWorkItem { [weak self] in
            guard let self, let builtIn = self.displays.first(where: \.isBuiltIn),
                  builtIn.state == .active, CGDisplayIsActive(builtIn.id) == 1 else { return }
            for display in self.displays where !display.isBuiltIn && display.state == .active {
                self.restartDisplay(display)
            }
        }
        pendingWakeRecovery = restart
        // A dock needs some time to settle after waking up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: restart)
    }
    
    private func restartDisplay(_ display: DisplayInfo) {
        log.notice("Restarting display \(display.id, privacy: .public)")
        do {
            try disconnectDisplay(display: display)
        } catch {
            log.error("Failed to restart a display: \(error.msg, privacy: .public)")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            do throws(DisplayError) {
                try self?.turnOnDisplay(display: display)
            } catch {
                self?.log.error("Failed to turn a display on again: \(error.msg, privacy: .public)")
            }
        }
    }
    
    /// Returns whether the display was off and could be turned on.
    private func turnOnBuiltInDisplay(reason: String) -> Bool {
        guard let builtIn = displays.first(where: { $0.isBuiltIn && $0.state.isOff() }) else { return false }
        
        do {
            try turnOnDisplay(display: builtIn)
            log.notice("Turned on the built-in display: \(reason, privacy: .public)")
            return true
        } catch {
            log.error("Failed to turn on the built-in display (\(reason, privacy: .public)): \(error.msg, privacy: .public)")
            return false
        }
    }
    
    private var justWokeUp: Bool {
        guard let lastWake else { return false }
        return Date().timeIntervalSince(lastWake) < 30
    }
    
    private var isScreenLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}

// MARK: - TurnOn logic

extension DisplaysViewModel {
    fileprivate func reconnectDisplay(display: DisplayInfo) throws(DisplayError) {
        var cid: CGDisplayConfigRef?
        let beginStatus = CGBeginDisplayConfiguration(&cid)
        guard beginStatus == .success, let config = cid else {
            throw DisplayError(
                msg: "Failed to begin configuration for '\(display.name)'."
            )
        }
        
        let status = CGSConfigureDisplayEnabled(config, display.id, true)
        guard status == 0 else {
            CGCancelDisplayConfiguration(config)
            throw DisplayError(
                msg: "Failed to reconnect '\(display.name)'."
            )
        }
        
        let completeStatus = CGCompleteDisplayConfiguration(config, .forAppOnly)
        guard completeStatus == .success else {
            throw DisplayError(
                msg: "Failed to complete configuration for '\(display.name)'.")
        }
        
        display.state = .active
        disconnectedDisplaysStore.save(displays)
    }
    
    fileprivate func enableDisplay(display: DisplayInfo) throws(DisplayError) {
        gammaService.restoreGamma(for: display)
        
        do {
            try unmirrorDisplay(display)
            print("Unmirrored display \(display.name)!")
        } catch {
            throw DisplayError(
                msg: "Failed to enable '\(display.name)'."
            )
        }
        
        display.state = .active
        
        // The display is on at this point, even if the others cannot be moved back.
        do {
            try arrengementCache.restore()
        } catch {
            print("Failed to restore the display arrangement: \(error)")
        }
    }
}

// MARK: - Mirroring Extention

extension DisplaysViewModel {
    fileprivate func mirrorDisplay(_ display: DisplayInfo, to alternateDisplay: DisplayInfo) throws {
        let targetDisplayID = display.id
        
        var configRef: CGDisplayConfigRef?
        let beginConfigError = CGBeginDisplayConfiguration(&configRef)
        guard beginConfigError == .success, let config = configRef else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(beginConfigError.rawValue), userInfo: [
                NSLocalizedDescriptionKey: "Failed to begin display configuration."
            ])
        }
        
        let mirrorError = CGConfigureDisplayMirrorOfDisplay(config, targetDisplayID, alternateDisplay.id)
        guard mirrorError == .success else {
            CGCancelDisplayConfiguration(config)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(mirrorError.rawValue), userInfo: [
                NSLocalizedDescriptionKey: "Failed to mirror display \(alternateDisplay.name) to display \(display.name)."
            ])
        }
        
        let completeConfigError = CGCompleteDisplayConfiguration(config, .forAppOnly)
        guard completeConfigError == .success else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(completeConfigError.rawValue), userInfo: [
                NSLocalizedDescriptionKey: "Failed to complete display configuration."
            ])
        }
        
        alternateDisplay.mirroredTo.append(display)
        display.mirrorSource = alternateDisplay
        print("Successfully mirrored display \(display.name) to \(alternateDisplay.name).")
    }
    
    fileprivate func unmirrorDisplay(_ display: DisplayInfo) throws {
        var configRef: CGDisplayConfigRef?
        let beginConfigError = CGBeginDisplayConfiguration(&configRef)
        guard beginConfigError == .success, let config = configRef else {
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(beginConfigError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Failed to begin display configuration."]
            )
        }

        let unmirrorError = CGConfigureDisplayMirrorOfDisplay(config, display.id, kCGNullDirectDisplay)
        guard unmirrorError == .success else {
            CGCancelDisplayConfiguration(config)
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(unmirrorError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Failed to unmirror display \(display.name)."]
            )
        }

        let completeConfigError = CGCompleteDisplayConfiguration(config, .forAppOnly)
        guard completeConfigError == .success else {
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(completeConfigError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Failed to complete display configuration."]
            )
        }

        // Update the mirroredTo and mirrorSource relationships
        display.mirrorSource?.mirroredTo.removeAll { $0 == display }
        display.mirrorSource = nil

        print("Successfully unmirrored display \(display.name).")
    }
    
    private func selectAlternateDisplay(excluding currentDisplayID: CGDirectDisplayID) -> DisplayInfo? {
        return displays.first { $0.id != currentDisplayID && $0.state == .active}
    }
}

// MARK: - NScreen Extentrion

extension NSScreen {
    var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return deviceDescription[key] as! CGDirectDisplayID
    }
}
