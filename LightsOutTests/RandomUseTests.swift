//
//  RandomUseTests.swift
//  LightsOutTests

import XCTest

/// Uses the app in thousands of random ways, to find combinations nobody thought of.
final class RandomUseTests: DisplayTestCase {
    /// Always the same numbers for a seed, so a failure can be repeated.
    private struct Numbers: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
    
    private enum Step: CaseIterable {
        case blackOut, disconnect, turnOn, mirror, stopMirroring, turnOnAll
        case unplug, plug, screenSleep, macSleep, resetColors, endMirroring, turnOffElsewhere
        case restartApp
    }
    
    /// Waits after every step, like a person would.
    func testSlowUse() { use(pauses: [60]) }
    
    /// Does the next step while the previous one is still in progress.
    func testQuickUse() { use(pauses: [0, 0.2, 0.6, 1.2, 2.5, 4, 16, 18]) }
    
    private func use(pauses: [TimeInterval]) {
        continueAfterFailure = false
        for seed in 1...400 {
            var numbers = Numbers(state: UInt64(seed))
            startMac(externals: seed % 2 + 1)
            app.rememberTurnedOff = seed % 4 < 2
            var history: [String] = []
            
            for _ in 1...25 {
                history.append(perform(Step.allCases.randomElement(using: &numbers)!, &numbers))
                let pause = pauses.randomElement(using: &numbers)!
                time.pass(pause)
                history.append("\(pause)s")
                
                if pause >= 60 { assertSettled(seed, history) }
            }
            time.pass(60)
            assertSettled(seed, history)
            XCTAssertEqual(mac.changesWhileAsleep, 0, "seed \(seed): \(history.joined(separator: ", "))")
        }
    }
    
    private func assertSettled(_ seed: Int, _ history: [String]) {
        let context = "seed \(seed): \(history.joined(separator: ", "))"
        assertHonest(context, mayMissOfflineDisplays: true)
        XCTAssertTrue(mac.monitors.keys.contains { mac.showsPicture($0) }, "Everything is black. \(context)")
        XCTAssertFalse(app.displays.contains { $0.state == .pending }, context)
        
        // Opening the panel.
        app.fetchDisplays()
        time.pass(4)
        assertHonest(context)
    }
    
    private func perform(_ step: Step, _ numbers: inout Numbers) -> String {
        let display = app.displays.randomElement(using: &numbers)
        // The built-in display cannot be unplugged.
        let monitor = mac.monitors.keys.filter { $0 != builtInID }.sorted().randomElement(using: &numbers)!
        let seconds = [1.0, 6, 40, 3600].randomElement(using: &numbers)!
        
        switch step {
        case .blackOut: if let display { try? app.turnOff(display, .blackOut) }
        case .disconnect: if let display { try? app.turnOff(display, .disconnect) }
        case .turnOn: if let display { try? app.turnOnDisplay(display: display) }
        case .mirror: if let display { try? app.startMirroring(display) }
        case .stopMirroring: if let display { try? app.stopMirroring(display) }
        case .turnOnAll: app.resetAllDisplays()
        case .unplug: mac.unplug(monitor)
        case .plug: mac.plug(monitor)
        case .screenSleep:
            mac.sleepScreens()
            time.pass(seconds / 2)
            // Docks are often unplugged and monitors reset while the screens are asleep.
            if Bool.random(using: &numbers) { mac.unplug(monitor) } else { mac.resetColors() }
            time.pass(seconds / 2)
            mac.wakeScreens()
        case .macSleep:
            sleepMac(for: seconds, isTooFast: Bool.random(using: &numbers))
        case .resetColors: mac.resetColors()
        case .endMirroring: if let display { mac.endMirroring(display.id) }
        case .restartApp:
            // Nothing can get back signals that were lost right after waking up, if the app quits before it does.
            time.pass(30)
            app = nil
            mac.appQuits()
            startApp()
        case .turnOffElsewhere:
            // The other app keeps one display on too.
            if mac.monitors.keys.filter({ mac.showsPicture($0) }).count > 1 { mac.turnOffElsewhere(monitor) }
        }
        return "\(step) \(display?.id ?? 0)/\(monitor)"
    }
}
