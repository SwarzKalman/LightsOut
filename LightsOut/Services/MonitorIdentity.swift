//
//  MonitorIdentity.swift
//  LightsOut

import CoreGraphics

/// What a monitor says about itself. Monitors of the same model may have no serial number, so it is not always unique.
struct MonitorIdentity: Hashable {
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32
}

extension MonitorIdentity {
    /// macOS keeps listing displays that are not there anymore, or never were. Only those are really connected
    /// that the hardware knows about too.
    /// - Parameter hardware: every connected monitor, including the ones that are on.
    static func connected(
        offline: [(id: CGDirectDisplayID, identity: MonitorIdentity)],
        online: [MonitorIdentity],
        hardware: [MonitorIdentity]
    ) -> [CGDirectDisplayID] {
        var available = Dictionary(hardware.map { ($0, 1) }, uniquingKeysWith: +)
        for identity in online { available[identity, default: 0] -= 1 }
        return offline.compactMap { id, identity in
            guard available[identity, default: 0] > 0 else { return nil }
            available[identity]! -= 1
            return id
        }
    }
}
