//
//  DisconnectedDisplaysStore.swift
//  LightsOut

import CoreGraphics
import Foundation

/// Remembers which displays are disconnected, so they can be turned back on
/// even if the app was force quit or crashed in the meantime.
class DisconnectedDisplaysStore {
    private struct Entry: Codable {
        let id: CGDirectDisplayID
        let name: String
        let isBuiltIn: Bool
        let uuid: String?
    }
    
    private struct Snapshot: Codable {
        let bootSession: String?
        let displays: [Entry]
    }
    
    private static let key = "DisconnectedDisplays"
    private let defaults: UserDefaults
    
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }
    
    func save(_ displays: [DisplayInfo]) {
        let entries = displays
            .filter { $0.state == .disconnected }
            .map { Entry(id: $0.id, name: $0.name, isBuiltIn: $0.isBuiltIn, uuid: $0.uuid) }
        let snapshot = Snapshot(bootSession: Self.bootSession, displays: entries)
        defaults.set(try? JSONEncoder().encode(snapshot), forKey: Self.key)
    }
    
    /// A restart turns every display back on and may change the display IDs,
    /// so displays saved before the last restart are ignored.
    func load() -> [DisplayInfo] {
        guard let data = defaults.data(forKey: Self.key),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.bootSession == Self.bootSession else { return [] }
        
        return snapshot.displays.map {
            DisplayInfo(
                id: $0.id, name: $0.name, state: .disconnected, isPrimary: false, isBuiltIn: $0.isBuiltIn, uuid: $0.uuid
            )
        }
    }
    
    private static let bootSession: String? = {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &value, &size, nil, 0) == 0 else { return nil }
        return String(cString: value)
    }()
}
