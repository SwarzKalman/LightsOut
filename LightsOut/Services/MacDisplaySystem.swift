//
//  MacDisplaySystem.swift
//  LightsOut

import AppKit
import Combine
import CoreGraphics
import IOKit

@_silgen_name("CGSGetDisplayList")
private func CGSGetDisplayList(
    _ capacity: UInt32, _ displays: UnsafeMutablePointer<CGDirectDisplayID>?, _ count: UnsafeMutablePointer<UInt32>?
) -> CGError

@_silgen_name("CGSConfigureDisplayEnabled")
private func CGSConfigureDisplayEnabled(_ config: CGDisplayConfigRef, _ display: CGDirectDisplayID, _ enabled: Bool) -> Int32

private let reconfigurationCallback: CGDisplayReconfigurationCallBack = { displayID, flags, userInfo in
    guard !flags.contains(.beginConfigurationFlag), let userInfo else { return }
    let system = Unmanaged<MacDisplaySystem>.fromOpaque(userInfo).takeUnretainedValue()
    DispatchQueue.main.async { [weak system] in
        system?.onEvent?(.changed)
        if flags.contains(.removeFlag) { system?.onEvent?(.removed(displayID)) }
        if flags.contains(.addFlag) { system?.onEvent?(.added(displayID)) }
    }
}

struct DisplaySystemError: Error {
    let action: String
    let code: Int32
}

/// Controls the displays of the Mac the app is running on.
class MacDisplaySystem: DisplaySystem {
    private typealias GammaTable = (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])
    
    var onEvent: ((DisplayEvent) -> Void)?
    private var originalGamma: [CGDirectDisplayID: GammaTable] = [:]
    private var sleepObservers: Set<AnyCancellable> = []
    
    init() {
        CGDisplayRegisterReconfigurationCallback(reconfigurationCallback, Unmanaged.passUnretained(self).toOpaque())
        
        let events: [(Notification.Name, DisplayEvent)] = [
            (NSWorkspace.screensDidSleepNotification, .screensWentToSleep),
            (NSWorkspace.screensDidWakeNotification, .screensWokeUp),
            // Must be handled before the notification returns, because the system goes to sleep after that.
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.didWakeNotification, .systemWokeUp),
        ]
        for (name, event) in events {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.onEvent?(event) }
                .store(in: &sleepObservers)
        }
    }
    
    deinit {
        CGDisplayRemoveReconfigurationCallback(reconfigurationCallback, Unmanaged.passUnretained(self).toOpaque())
    }
    
    var isScreenLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
    
    func onlineDisplays() -> [SystemDisplay] {
        let active = Set(displayList(CGGetActiveDisplayList))
        let names = Dictionary(NSScreen.screens.map { ($0.displayID, $0.localizedName) }, uniquingKeysWith: { first, _ in first })
        let main = CGMainDisplayID()
        let unknownVendors: Set<UInt32> = [0, UInt32(kDisplayVendorIDUnknown), .max]
        
        return displayList(CGGetOnlineDisplayList).map { id in
            let source = CGDisplayMirrorsDisplay(id)
            let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
            return SystemDisplay(
                id: id,
                uuid: uuid.map { CFUUIDCreateString(nil, $0) as String },
                name: names[id],
                isBuiltIn: CGDisplayIsBuiltin(id) == 1,
                isPhysical: !unknownVendors.contains(CGDisplayVendorNumber(id)),
                isActive: active.contains(id),
                isAsleep: CGDisplayIsAsleep(id) == 1,
                isPrimary: id == main,
                mirrorSource: source == kCGNullDirectDisplay ? nil : source,
                origin: CGDisplayBounds(id).origin
            )
        }
    }
    
    private func displayList(
        _ getList: (UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?) -> CGError
    ) -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard getList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }
}

// MARK: - Displays that are off

extension MacDisplaySystem {
    /// CGSGetDisplayList also returns displays that are off, but some of them do not exist.
    func offlineDisplays() -> [OfflineDisplay]? {
        let monitors = connectedMonitors()
        guard !monitors.isEmpty else { return nil }
        
        let online = displayList(CGGetOnlineDisplayList)
        let offline = displayList(CGSGetDisplayList).filter { !online.contains($0) }
        let isBuiltIn = { CGDisplayIsBuiltin($0) == 1 }
        
        let builtIn = isLidOpen ? offline.filter(isBuiltIn).map { OfflineDisplay(id: $0, name: nil, isBuiltIn: true) } : []
        let external = MonitorIdentity.connected(
            offline: offline.filter { !isBuiltIn($0) }.map { ($0, identity(of: $0)) },
            online: online.filter { !isBuiltIn($0) }.map(identity),
            hardware: monitors.map(\.identity)
        )
        return builtIn + external.map { id in
            OfflineDisplay(id: id, name: monitors.first { $0.identity == identity(of: id) }?.name, isBuiltIn: false)
        }
    }
    
    private func identity(of id: CGDirectDisplayID) -> MonitorIdentity {
        return MonitorIdentity(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id), serial: CGDisplaySerialNumber(id))
    }
    
    /// Asks the display controllers what is connected to them, no matter if it is turned on.
    /// Only the ones of Apple silicon can tell. The built-in display has no name, so it is not included.
    private func connectedMonitors() -> [(identity: MonitorIdentity, name: String)] {
        // The name depends on the chip.
        return ["AppleCLCD2", "IOMobileFramebufferShim"].flatMap(services).compactMap { service in
            defer { IOObjectRelease(service) }
            let attributes = property("DisplayAttributes", of: service) as? [String: Any]
            guard let product = attributes?["ProductAttributes"] as? [String: Any],
                  let name = product["ProductName"] as? String,
                  let vendor = product["LegacyManufacturerID"] as? NSNumber,
                  let model = product["ProductID"] as? NSNumber else { return nil }
            let serial = product["SerialNumber"] as? NSNumber
            return (
                MonitorIdentity(vendor: vendor.uint32Value, model: model.uint32Value, serial: serial?.uint32Value ?? 0),
                name
            )
        }
    }
    
    private var isLidOpen: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return property("AppleClamshellState", of: root) as? Bool == false
    }
    
    private func services(_ name: String) -> [io_service_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        return Array(sequence(state: iterator) { iterator in
            let service = IOIteratorNext(iterator)
            return service == 0 ? nil : service
        })
    }
    
    private func property(_ name: String, of service: io_service_t) -> CFTypeRef? {
        return IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

// MARK: - Configuration

extension MacDisplaySystem {
    func setEnabled(_ enabled: Bool, for id: CGDirectDisplayID) throws {
        try configure(enabled ? "enable" : "disable") { CGSConfigureDisplayEnabled($0, id, enabled) }
    }
    
    func setMirrorSource(_ source: CGDirectDisplayID?, for id: CGDirectDisplayID) throws {
        try configure(source == nil ? "unmirror" : "mirror") {
            CGConfigureDisplayMirrorOfDisplay($0, id, source ?? kCGNullDirectDisplay).rawValue
        }
    }
    
    func move(_ origins: [CGDirectDisplayID: CGPoint], permanently: Bool) throws {
        try configure("move", permanently ? .permanently : .forAppOnly) { config in
            for (id, origin) in origins {
                let error = CGConfigureDisplayOrigin(config, id, Int32(origin.x), Int32(origin.y))
                guard error == .success else { return error.rawValue }
            }
            return CGError.success.rawValue
        }
    }
    
    func restoreDefaults() {
        CGDisplayRestoreColorSyncSettings()
        CGRestorePermanentDisplayConfiguration()
    }
    
    private func configure(
        _ action: String,
        _ option: CGConfigureOption = .forAppOnly,
        _ change: (CGDisplayConfigRef) -> Int32
    ) throws {
        var newConfig: CGDisplayConfigRef?
        let beginError = CGBeginDisplayConfiguration(&newConfig)
        guard beginError == .success, let config = newConfig else {
            throw DisplaySystemError(action: "begin to \(action)", code: beginError.rawValue)
        }
        
        let changeError = change(config)
        guard changeError == CGError.success.rawValue else {
            CGCancelDisplayConfiguration(config)
            throw DisplaySystemError(action: action, code: changeError)
        }
        
        let completeError = CGCompleteDisplayConfiguration(config, option)
        guard completeError == .success else {
            throw DisplaySystemError(action: "finish to \(action)", code: completeError.rawValue)
        }
    }
}

// MARK: - Darkness

extension MacDisplaySystem {
    func isDark(_ id: CGDirectDisplayID) -> Bool {
        guard let table = gammaTable(of: id) else { return false }
        return Self.isDark(table)
    }
    
    func makeDark(_ id: CGDirectDisplayID) {
        if originalGamma[id] == nil, let table = gammaTable(of: id), !Self.isDark(table) {
            originalGamma[id] = table
        }
        let zeros = [CGGammaValue](repeating: 0, count: 256)
        CGSetDisplayTransferByTable(id, UInt32(zeros.count), zeros, zeros, zeros)
    }
    
    func restorePicture(of id: CGDirectDisplayID) {
        guard let original = originalGamma.removeValue(forKey: id) else {
            // Affects every display, but the ones that have to be dark are made dark again.
            if isDark(id) { CGDisplayRestoreColorSyncSettings() }
            return
        }
        CGSetDisplayTransferByTable(id, UInt32(original.red.count), original.red, original.green, original.blue)
    }
    
    private func gammaTable(of id: CGDirectDisplayID) -> GammaTable? {
        let capacity = max(256, Int(CGDisplayGammaTableCapacity(id)))
        var red = [CGGammaValue](repeating: 0, count: capacity)
        var green = red
        var blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, UInt32(capacity), &red, &green, &blue, &count) == .success, count > 0 else { return nil }
        let size = Int(count)
        return (Array(red.prefix(size)), Array(green.prefix(size)), Array(blue.prefix(size)))
    }
    
    private static func isDark(_ table: GammaTable) -> Bool {
        return (table.red + table.green + table.blue).allSatisfy { $0 < 0.001 }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return deviceDescription[key] as! CGDirectDisplayID
    }
}

extension DisplaysViewModel {
    /// Controls the displays of this Mac.
    convenience init() {
        self.init(system: MacDisplaySystem(), scheduler: MainQueueScheduler())
    }
}
