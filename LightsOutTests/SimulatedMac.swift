//
//  SimulatedMac.swift
//  LightsOutTests

import Combine
import CoreGraphics
import Foundation

/// Behaves like macOS does with real displays, based on what was seen in the system log.
class SimulatedMac: DisplaySystem {
    struct Monitor {
        let id: CGDirectDisplayID
        let name: String
        let isBuiltIn: Bool
        var isPlugged = true
        var isEnabled = true
        var isDark = false
        /// macOS does not tell when it is lost.
        var hasSignal = true
        var mirrorSource: CGDirectDisplayID?
        var origin: CGPoint
        
        var isOnline: Bool { isPlugged && isEnabled }
    }
    
    struct Failure: Error {}
    
    static let builtIn: CGDirectDisplayID = 1
    static let external: CGDirectDisplayID = 2
    static let secondExternal: CGDirectDisplayID = 3
    
    var onEvent: ((DisplayEvent) -> Void)?
    var isScreenLocked = false
    private(set) var monitors: [CGDirectDisplayID: Monitor] = [:]
    private(set) var isAsleep = false
    private var savedOrigins: [CGDirectDisplayID: CGPoint] = [:]
    /// The screens are about to fall asleep, but this was not reported yet.
    private var isFallingAsleep = false
    private var lastWake: Date?
    private var hasMacSlept = false
    
    /// A display that refuses to be turned on or mirrored.
    var brokenDisplay: CGDirectDisplayID?
    /// Monitors that look unplugged while they are in standby.
    var monitorsInStandby: Set<CGDirectDisplayID> = []
    /// Only Apple silicon can.
    var canTellWhatIsConnected = true
    /// The next time a display is turned on, it reports success but has no effect.
    var ignoresNextEnabling = false
    /// Changes of the arrangement: each one makes the screens flicker, and may take the signal of a monitor.
    private(set) var changes = 0
    /// These block the real app until the screens wake up.
    private(set) var changesWhileAsleep = 0
    private(set) var permanentMovesWhileMirrored = 0
    
    init(externals: Int = 1) {
        add(Monitor(id: Self.builtIn, name: "Built-in", isBuiltIn: true, origin: .zero))
        if externals > 0 {
            add(Monitor(id: Self.external, name: "BenQ", isBuiltIn: false, origin: CGPoint(x: -272, y: -1080)))
        }
        if externals > 1 {
            add(Monitor(id: Self.secondExternal, name: "Dell", isBuiltIn: false, origin: CGPoint(x: 1440, y: 0)))
        }
    }
    
    private func add(_ monitor: Monitor) {
        monitors[monitor.id] = monitor
        savedOrigins[monitor.id] = monitor.origin
    }
    
    /// The main display is always at zero, so losing it moves the others.
    private func moveMainDisplayToZero() {
        guard let mainID, let offset = monitors[mainID]?.origin, offset != .zero else { return }
        for id in monitors.keys {
            monitors[id]!.origin.x -= offset.x
            monitors[id]!.origin.y -= offset.y
        }
    }
    
    /// Connecting a display brings back the saved arrangement, ending the mirroring does not always do it.
    private func displayIsAdded(_ id: CGDirectDisplayID) {
        for (id, origin) in savedOrigins { monitors[id]?.origin = origin }
        moveMainDisplayToZero()
        monitors[id]?.hasSignal = true
        report(.changed, .added(id))
    }
    
    /// Changing the displays right after waking up takes the signal of the monitors behind a dock.
    /// After the whole Mac was asleep the built-in display gets black too.
    private func loseSignalsAfterWake() {
        guard let lastWake, let scheduler, scheduler.now.timeIntervalSince(lastWake) < 10,
              monitors.values.contains(where: { !$0.isBuiltIn && $0.isPlugged }) else { return }
        loseSignals(includingBuiltIn: hasMacSlept)
    }
    
    func loseSignals(includingBuiltIn: Bool) {
        for monitor in monitors.values where !monitor.isBuiltIn || includingBuiltIn { monitors[monitor.id]?.hasSignal = false }
    }
    
    private var mainID: CGDirectDisplayID? {
        return monitors.values.filter { $0.isOnline && $0.mirrorSource == nil }
            .min { ($0.origin == .zero ? 0 : 1, $0.id) < ($1.origin == .zero ? 0 : 1, $1.id) }?.id
    }
    
    func onlineDisplays() -> [SystemDisplay] {
        let mainID = mainID
        guard mainID != nil else {
            // macOS needs at least one display.
            return [SystemDisplay(id: 14, uuid: nil, name: nil, isBuiltIn: false, isPhysical: false, isActive: !isAsleep,
                                  isAsleep: isAsleep, isPrimary: true, mirrorSource: nil, origin: .zero)]
        }
        return monitors.values.filter(\.isOnline).sorted { $0.id < $1.id }.map {
            SystemDisplay(
                id: $0.id,
                uuid: "uuid of \($0.name)",
                name: $0.mirrorSource == nil ? $0.name : nil,
                isBuiltIn: $0.isBuiltIn,
                isPhysical: true,
                isActive: $0.mirrorSource == nil && !isAsleep,
                isAsleep: isAsleep,
                isPrimary: $0.id == mainID,
                mirrorSource: $0.mirrorSource,
                origin: $0.origin
            )
        }
    }
    
    func offlineDisplays() -> [OfflineDisplay]? {
        guard canTellWhatIsConnected else { return nil }
        return monitors.values.filter { $0.isPlugged && !$0.isEnabled && !monitorsInStandby.contains($0.id) }
            .sorted { $0.id < $1.id }
            .map { OfflineDisplay(id: $0.id, name: $0.isBuiltIn ? nil : $0.name, isBuiltIn: $0.isBuiltIn) }
    }
    
    // MARK: Changes by the app
    
    func setEnabled(_ enabled: Bool, for id: CGDirectDisplayID) throws {
        try beginChange()
        guard let monitor = monitors[id], monitor.isPlugged, monitor.isEnabled != enabled, !(enabled && id == brokenDisplay) else { throw Failure() }
        if enabled && ignoresNextEnabling {
            ignoresNextEnabling = false
            return
        }
        monitors[id]?.isEnabled = enabled
        if enabled {
            displayIsAdded(id)
        } else {
            displayIsGone(id)
        }
        loseSignalsAfterWake()
    }
    
    func setMirrorSource(_ source: CGDirectDisplayID?, for id: CGDirectDisplayID) throws {
        try beginChange()
        guard let monitor = monitors[id], monitor.isOnline, id != brokenDisplay else { throw Failure() }
        // "No valid display config commands detected."
        guard monitor.mirrorSource != source else { throw Failure() }
        if let source {
            guard monitors[source]?.isOnline == true, monitors[source]?.mirrorSource == nil else { throw Failure() }
        }
        monitors[id]?.mirrorSource = source
        // Mirroring resets the colors.
        monitors[id]?.isDark = false
        moveMainDisplayToZero()
        report(.changed)
        loseSignalsAfterWake()
    }
    
    func move(_ origins: [CGDirectDisplayID: CGPoint], permanently: Bool) throws {
        try beginChange()
        if permanently && monitors.values.contains(where: { $0.mirrorSource != nil }) { permanentMovesWhileMirrored += 1 }
        for (id, origin) in origins { monitors[id]?.origin = origin }
        report(.changed)
        loseSignalsAfterWake()
    }
    
    func isDark(_ id: CGDirectDisplayID) -> Bool { monitors[id]?.isDark ?? false }
    func makeDark(_ id: CGDirectDisplayID) { monitors[id]?.isDark = true }
    func restorePicture(of id: CGDirectDisplayID) { monitors[id]?.isDark = false }
    func restoreDefaults() { resetColors() }
    
    private func beginChange() throws {
        changes += 1
        guard !isAsleep else {
            changesWhileAsleep += 1
            throw Failure()
        }
        // Cannot be avoided, the app does not know about it yet.
        if isFallingAsleep { throw Failure() }
    }
    
    // MARK: Changes from outside
    
    func unplug(_ id: CGDirectDisplayID) {
        guard monitors[id]?.isPlugged == true else { return }
        let wasOnline = monitors[id]!.isOnline
        monitors[id]?.isPlugged = false
        monitors[id]?.isDark = false
        monitors[id]?.mirrorSource = nil
        if wasOnline { displayIsGone(id) }
    }
    
    func plug(_ id: CGDirectDisplayID) {
        guard monitors[id]?.isPlugged == false else { return }
        monitors[id]?.isPlugged = true
        if monitors[id]!.isOnline { displayIsAdded(id) }
    }
    
    /// The monitor is there, but it takes a moment until it is on.
    func plugSlowly(_ id: CGDirectDisplayID) {
        monitors[id]?.isPlugged = true
        monitors[id]?.isEnabled = false
        report(.changed)
        scheduler?.enqueue(after: 2) { [weak self] in
            self?.monitors[id]?.isEnabled = true
            self?.displayIsAdded(id)
        }
    }
    
    /// The Mac does not recognize a monitor that was unplugged, it gets a new ID and is still off.
    func plugAsNew(_ id: CGDirectDisplayID, newID: CGDirectDisplayID) {
        guard let old = monitors.removeValue(forKey: id), !old.isPlugged else { return }
        monitors[newID] = Monitor(id: newID, name: old.name, isBuiltIn: false, isEnabled: old.isEnabled, origin: old.origin)
    }
    
    /// Another app turned a display off.
    func turnOffElsewhere(_ id: CGDirectDisplayID) {
        guard monitors[id]?.isOnline == true else { return }
        monitors[id]?.isEnabled = false
        monitors[id]?.isDark = false
        displayIsGone(id)
    }
    
    /// macOS turns every display on again when the app that turned them off quits.
    func appQuits() {
        for (id, monitor) in monitors {
            // Turning a display on connects to it again.
            if !monitor.isEnabled { monitors[id]?.hasSignal = true }
            monitors[id]?.isEnabled = true
            monitors[id]?.isDark = false
            monitors[id]?.mirrorSource = nil
        }
    }
    
    /// The same monitor may have another ID after a restart.
    func changeID(of id: CGDirectDisplayID, to newID: CGDirectDisplayID) {
        guard let old = monitors.removeValue(forKey: id) else { return }
        monitors[newID] = Monitor(id: newID, name: old.name, isBuiltIn: old.isBuiltIn, isPlugged: old.isPlugged, origin: old.origin)
    }
    
    /// Mirroring turned off in System Settings.
    func endMirroring(_ id: CGDirectDisplayID) {
        monitors[id]?.mirrorSource = nil
        report(.changed)
    }
    
    /// Happens without any notification.
    func resetColors() {
        for id in monitors.keys { monitors[id]?.isDark = false }
    }
    
    func sleepScreens() {
        guard !isAsleep else { return }
        isAsleep = true
        report(.changed, .screensWentToSleep)
    }
    
    func wakeScreens() {
        guard isAsleep else { return }
        isAsleep = false
        lastWake = scheduler?.now
        hasMacSlept = false
        // Waking up connects to every screen again.
        for id in monitors.keys { monitors[id]?.hasSignal = true }
        report(.changed, .screensWokeUp)
    }
    
    /// The whole Mac goes to sleep, not just its screens.
    /// - Parameter isTooFast: the screens fall asleep before the app could do anything.
    func sleepMac(isTooFast: Bool = false) {
        isFallingAsleep = isTooFast
        report(.systemWillSleep)
        scheduler?.pass(0)
        isFallingAsleep = false
        sleepScreens()
    }
    
    /// A dock connects its monitors again when the Mac wakes up.
    func wakeMac() {
        guard isAsleep else { return }
        let docked = monitors.values.filter { !$0.isBuiltIn && $0.isPlugged }.map(\.id)
        docked.forEach(unplug)
        wakeScreens()
        hasMacSlept = true
        report(.systemWokeUp)
        scheduler?.enqueue(after: 0.3) { [weak self] in docked.forEach { self?.plug($0) } }
    }
    
    private func displayIsGone(_ id: CGDirectDisplayID) {
        for mirror in monitors.values where mirror.mirrorSource == id { monitors[mirror.id]?.mirrorSource = nil }
        // Losing a monitor sets up the built-in display again.
        for monitor in monitors.values where monitor.isBuiltIn { monitors[monitor.id]?.hasSignal = true }
        monitors[id]?.mirrorSource = nil
        moveMainDisplayToZero()
        report(.changed, .removed(id))
    }
    
    var scheduler: SimulatedTime?
    
    /// Events arrive after the change that caused them, like in the real app.
    func report(_ events: DisplayEvent...) {
        for event in events {
            scheduler?.enqueue { [weak self] in self?.onEvent?(event) }
        }
    }
    
    // MARK: What the user sees
    
    func showsPicture(_ id: CGDirectDisplayID) -> Bool {
        guard let monitor = monitors[id] else { return false }
        return monitor.isOnline && !monitor.isDark && monitor.hasSignal
    }
}

/// Time that only passes when the test says so.
class SimulatedTime: ActionScheduler {
    private struct Entry {
        let time: Date
        let order: Int
        let action: () -> Void
    }
    
    private(set) var now = Date(timeIntervalSinceReferenceDate: 0)
    private var entries: [Int: Entry] = [:]
    private var nextOrder = 0
    
    func after(_ delay: TimeInterval, _ action: @escaping () -> Void) -> AnyCancellable {
        let order = add(delay, action)
        return AnyCancellable { [weak self] in self?.entries[order] = nil }
    }
    
    func enqueue(after delay: TimeInterval = 0, _ action: @escaping () -> Void) { _ = add(delay, action) }
    
    private func add(_ delay: TimeInterval, _ action: @escaping () -> Void) -> Int {
        nextOrder += 1
        entries[nextOrder] = Entry(time: now.addingTimeInterval(delay), order: nextOrder, action: action)
        return nextOrder
    }
    
    func pass(_ seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while let next = entries.values.filter({ $0.time <= end }).min(by: { ($0.time, $0.order) < ($1.time, $1.order) }) {
            entries[next.order] = nil
            now = max(now, next.time)
            next.action()
        }
        now = end
    }
}
