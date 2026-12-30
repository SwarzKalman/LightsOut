//
//  DisplaysViewModel.swift
//  BlackoutTest

import Combine
import CoreGraphics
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
    private static let alwaysUseMirroringKey = "AlwaysUseMirroring"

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
    /// When enabled, displays are turned off by mirroring even without holding Shift.
    @Published var alwaysUseMirroring: Bool = UserDefaults.standard.bool(forKey: alwaysUseMirroringKey) {
        didSet { UserDefaults.standard.set(alwaysUseMirroring, forKey: Self.alwaysUseMirroringKey) }
    }
    private var displayStatesObserver: AnyCancellable?
    private var gammaService = GammaUpdateService()
    private var arrengementCache = DisplayArrangementCacheService()
    private var pendingRefresh: DispatchWorkItem?
    private var pendingBuiltInRestore: DispatchWorkItem?
    private var pendingBuiltInTurnOff: DispatchWorkItem?
    /// How the built-in display was off before it was turned on automatically, nil if it was not.
    private var builtInStateBeforeRestore: DisplayState?
    private var disconnectedDisplaysStore = DisconnectedDisplaysStore()
    
    init() {
        // Displays that are on again are replaced by their active counterpart while fetching.
        displays = disconnectedDisplaysStore.load()
        fetchDisplays()
        CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, Unmanaged.passUnretained(self).toOpaque())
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
        
        var new_displays = Set(activeDisplays.prefix(Int(displayCount)).map { displayID in
            var displayName = "Display \(displayID)"
            if let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) {
                displayName = screen.localizedName
            }
            if let known = knownDisplays[displayID] {
                known.name = displayName
                known.isPrimary = displayID == primaryDisplayID
                // A disconnected display that is listed as active was brought back outside of the app.
                if known.state == .disconnected {
                    known.state = .active
                }
                return known
            }
            return DisplayInfo(
                id: displayID,
                name: displayName,
                state: .active,
                isPrimary: displayID == primaryDisplayID
            )
        })
        
        // Ensuring the off/pending displays are not "deleted" - manually adding them to the new list.
        for display in displays {
            // Unlike disconnected ones, mirrored displays stay online until they are unplugged.
            let isUnplugged = display.state == .mirrored && CGDisplayIsOnline(display.id) != 1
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
        
        if display.isBuiltIn { builtInStateBeforeRestore = nil }
        display.state = .pending
        
        
        do {
            try mirrorDisplay(display)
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
        case .mirrored, .pending:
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
                try turnOnDisplay(display: display)
            } catch {
                print(error.msg)
                failed.append(display)
            }
        }
        CGDisplayRestoreColorSyncSettings()
        CGRestorePermanentDisplayConfiguration()
        return failed
    }
    
    /// Displays mirroring `display` lose their source when it goes off, so they are turned on again.
    func unRegisterMirrors(display: DisplayInfo) {
        for mirror in display.mirroredTo {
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
        
        // A mirror-disabled display can still be reported by the system, although it is black.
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

// MARK: - Built-in display auto-restore

extension DisplaysViewModel {
    /// Turns the built-in display back on when the last other display is unplugged.
    fileprivate func displayWasRemoved(_ displayID: CGDirectDisplayID) {
        // Turning a display off in the app is reported as a removal too, but that is intentional.
        if let display = displays.first(where: { $0.id == displayID }), display.state != .active { return }
        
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
        
        fetchDisplays()
        guard let builtIn = displays.first(where: { $0.isBuiltIn && $0.state == .active }),
              isAnyPhysicalDisplayOn(besides: builtIn) else { return }
        
        do {
            if previousState == .mirrored {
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
    fileprivate func mirrorDisplay(_ display: DisplayInfo) throws {
        let targetDisplayID = display.id
        
        guard let alternateDisplay = selectAlternateDisplay(excluding: targetDisplayID) else {
            throw DisplayError(msg: "No suitable alternate display found for mirroring.")
        }
        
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
