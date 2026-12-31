//
//  DisplaySystem.swift
//  LightsOut

import Combine
import CoreGraphics
import Foundation

/// What macOS says about a display right now.
struct SystemDisplay: Equatable {
    /// May change when the Mac restarts.
    let id: CGDirectDisplayID
    /// Always the same for a monitor.
    let uuid: String?
    /// Nil if the display has no screen of its own, for example because it shows another one.
    let name: String?
    let isBuiltIn: Bool
    /// False for the placeholder display macOS may create when no monitor is connected.
    let isPhysical: Bool
    let isActive: Bool
    let isAsleep: Bool
    let isPrimary: Bool
    /// The display whose picture this one shows.
    let mirrorSource: CGDirectDisplayID?
    let origin: CGPoint
}

/// A display that is connected to the Mac, but turned off.
struct OfflineDisplay: Equatable {
    let id: CGDirectDisplayID
    let name: String?
    let isBuiltIn: Bool
}

enum DisplayEvent: Equatable {
    case changed
    case added(CGDirectDisplayID)
    case removed(CGDirectDisplayID)
    case screensWentToSleep
    case screensWokeUp
    case systemWillSleep
    case systemWokeUp
}

/// Everything the app needs from macOS to control displays.
/// The logic only uses this, so the tests can run it against a simulated Mac.
///
/// Changing the displays while the screens are asleep blocks the app until they wake up,
/// so it must be avoided.
protocol DisplaySystem: AnyObject {
    /// Called on the main thread.
    var onEvent: ((DisplayEvent) -> Void)? { get set }
    var isScreenLocked: Bool { get }
    
    func onlineDisplays() -> [SystemDisplay]
    /// Nil if this Mac cannot tell. A built-in display behind a closed lid is not included.
    func offlineDisplays() -> [OfflineDisplay]?
    
    func setEnabled(_ enabled: Bool, for id: CGDirectDisplayID) throws
    /// Nil ends the mirroring, which fails if the display is not mirrored.
    func setMirrorSource(_ source: CGDirectDisplayID?, for id: CGDirectDisplayID) throws
    func move(_ origins: [CGDirectDisplayID: CGPoint], permanently: Bool) throws
    
    func isDark(_ id: CGDirectDisplayID) -> Bool
    func makeDark(_ id: CGDirectDisplayID)
    func restorePicture(of id: CGDirectDisplayID)
    
    /// Brings back the colors and the arrangement the displays have without the app.
    func restoreDefaults()
}

/// Runs actions later. The tests replace it to control the time.
protocol ActionScheduler: AnyObject {
    var now: Date { get }
    /// The action is cancelled when the returned value is released.
    func after(_ delay: TimeInterval, _ action: @escaping () -> Void) -> AnyCancellable
}

class MainQueueScheduler: ActionScheduler {
    var now: Date { Date() }
    
    func after(_ delay: TimeInterval, _ action: @escaping () -> Void) -> AnyCancellable {
        let item = DispatchWorkItem(block: action)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return AnyCancellable { item.cancel() }
    }
}
