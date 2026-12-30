//
//  DisplayInfoModel.swift
//  BlackoutTest


import SwiftUI
import CoreGraphics

enum DisplayState {
    /// Mirrored to keep windows away, and made completely dark.
    case blackedOut
    /// On, and showing the picture of another display.
    case mirrored
    case disconnected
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
}

class DisplayInfo: ObservableObject, Identifiable, Hashable {
    let id: CGDirectDisplayID
    /// Stored, because the system may not be able to tell once the display is disconnected.
    let isBuiltIn: Bool
    @Published var name: String
    @Published var isPrimary: Bool
    @Published var state: DisplayState {
        didSet {
            print("Display '\(name)' changed state to '\(state)'")
        }
    }
    var mirroredTo: [DisplayInfo] = []
    weak var mirrorSource: DisplayInfo?

    init(id: CGDirectDisplayID, name: String, state: DisplayState, isPrimary: Bool, isBuiltIn: Bool? = nil) {
        self.id = id
        self.isBuiltIn = isBuiltIn ?? (CGDisplayIsBuiltin(id) == 1)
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
