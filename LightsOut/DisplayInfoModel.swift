//
//  DisplayInfoModel.swift
//  BlackoutTest


import CoreGraphics
import os
import SwiftUI

let displaysLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "LightsOut", category: "displays")

enum DisplayState {
    /// Mirrored to keep windows away, and made completely dark.
    case blackedOut
    /// On, and showing the picture of another display.
    case mirrored
    case disconnected
    /// Being blacked out.
    case pending
    case active
    
    func isOff() -> Bool {
        switch self {
        case .blackedOut, .disconnected:
            return true
        default:
            return false
        }
    }
    
    var isOn: Bool { self == .active || self == .mirrored }
}

class DisplayInfo: ObservableObject, Identifiable, Hashable {
    let id: CGDirectDisplayID
    /// Stored, because the system may not be able to tell once the display is disconnected.
    let isBuiltIn: Bool
    /// Nil if the display was already off when the app found it.
    var uuid: String?
    @Published var name: String
    @Published var isPrimary: Bool
    @Published var state: DisplayState {
        didSet {
            guard state != oldValue else { return }
            displaysLog.notice("Display \(self.id, privacy: .public): \(String(describing: oldValue), privacy: .public) -> \(String(describing: self.state), privacy: .public)")
        }
    }

    init(id: CGDirectDisplayID, name: String, state: DisplayState, isPrimary: Bool, isBuiltIn: Bool, uuid: String? = nil) {
        self.id = id
        self.uuid = uuid
        self.isBuiltIn = isBuiltIn
        self.name = name
        self.state = state
        self.isPrimary = isPrimary
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
    
    static func == (lhs: DisplayInfo, rhs: DisplayInfo) -> Bool {
        return lhs.id == rhs.id
    }
}
