//
//  RememberTests.swift
//  LightsOutTests

import XCTest

/// Turning displays off again after the app was quit or the Mac was restarted.
final class RememberTests: DisplayTestCase {
    override func startMac(externals: Int = 1) {
        super.startMac(externals: externals)
        app.rememberTurnedOff = true
    }
    
    private func quit() {
        app = nil
        mac.onEvent = nil
        mac.appQuits()
    }
    
    private func restart(waiting seconds: TimeInterval = 30) {
        quit()
        startApp()
        time.pass(seconds)
    }
    
    func testNothingIsRememberedByDefault() throws {
        app.rememberTurnedOff = false
        try disconnect(builtIn)
        restart()
        assertPictureOnly(on: builtInID, externalID)
        XCTAssertFalse(app.rememberTurnedOff)
    }
    
    func testDisconnectedDisplayIsTurnedOffAgain() throws {
        try disconnect(builtIn)
        quit()
        startApp()
        // A dock may still be connecting its monitors.
        time.pass(10)
        assertPictureOnly(on: builtInID, externalID)
        time.pass(20)
        XCTAssertEqual(builtIn.state, .disconnected)
        assertPictureOnly(on: externalID)
    }
    
    func testBlackedOutDisplayIsBlackedOutAgain() throws {
        try blackOut(builtIn)
        restart()
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertPictureOnly(on: externalID)
    }
    
    func testItIsRememberedMoreThanOnce() throws {
        try disconnect(external)
        restart()
        restart(waiting: 2)
        restart()
        assertPictureOnly(on: builtInID)
    }
    
    func testMonitorWithAnotherID() throws {
        try disconnect(external)
        quit()
        mac.changeID(of: externalID, to: 9)
        startApp()
        time.pass(30)
        XCTAssertEqual(display(9)?.state, .disconnected)
        assertPictureOnly(on: builtInID)
    }
    
    func testDisplayThatWasTurnedOnStaysOn() throws {
        try disconnect(external)
        try app.turnOnDisplay(display: external)
        time.pass(5)
        restart()
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testOneDisplayAlwaysStaysOn() throws {
        app.keepOneDisplayOn = false
        try disconnect(builtIn)
        try disconnect(external)
        restart(waiting: 300)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testBuiltInStaysOnWithoutAMonitor() throws {
        try disconnect(builtIn)
        quit()
        mac.unplug(externalID)
        startApp()
        time.pass(300)
        assertPictureOnly(on: builtInID)
        // Like after unplugging the monitor while the app is running.
        mac.plug(externalID)
        time.pass(10)
        assertPictureOnly(on: externalID)
    }
    
    func testBuiltInStaysOnIfItShouldNotGoOffOnReconnect() throws {
        app.turnOffBuiltInOnReconnect = false
        try disconnect(builtIn)
        mac.unplug(externalID)
        time.pass(10)
        mac.plug(externalID)
        time.pass(10)
        assertPictureOnly(on: builtInID, externalID)
        restart()
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testMonitorThatIsConnectedLater() throws {
        for (delay, isOn) in [(30.0, false), (600.0, true)] {
            startMac(externals: 2)
            try disconnect(second)
            quit()
            mac.unplug(secondID)
            startApp()
            time.pass(delay)
            mac.plug(secondID)
            time.pass(20)
            XCTAssertEqual(mac.showsPicture(secondID), isOn, "after \(delay)s")
            assertHonest()
        }
    }
    
    func testNothingIsTurnedOffWhileLocked() throws {
        try disconnect(builtIn)
        quit()
        mac.isScreenLocked = true
        startApp()
        time.pass(600)
        assertPictureOnly(on: builtInID, externalID)
        mac.isScreenLocked = false
        time.pass(6)
        assertPictureOnly(on: externalID)
    }
    
    func testNothingIsTurnedOffDuringSleep() throws {
        try disconnect(builtIn)
        quit()
        startApp()
        time.pass(5)
        sleepMac(for: 3600)
        time.pass(8)
        assertPictureOnly(on: builtInID, externalID)
        time.pass(30)
        assertPictureOnly(on: externalID)
    }
    
    func testEmergencyShortcutCancelsIt() throws {
        try disconnect(builtIn)
        quit()
        startApp()
        time.pass(5)
        app.resetAllDisplays()
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
        restart()
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testEmergencyShortcutCancelsItForMonitorsThatAreConnectedLater() throws {
        startMac(externals: 2)
        try disconnect(second)
        quit()
        // Ignored after a restart of the Mac.
        defaults.set(nil, forKey: "DisconnectedDisplays")
        mac.unplug(secondID)
        startApp()
        time.pass(5)
        app.resetAllDisplays()
        time.pass(10)
        mac.plug(secondID)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID, secondID)
    }
    
    func testTurningTheSettingOffForgetsEverything() throws {
        try disconnect(builtIn)
        quit()
        startApp()
        time.pass(5)
        app.rememberTurnedOff = false
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    /// A disconnected built-in display is turned on by sleeping and stays on, so this is how it was left.
    func testBuiltInTurnedOnBySleepStaysOn() throws {
        try disconnect(builtIn)
        sleepMac(for: 3600)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
        restart()
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testCrashWhileDisplaysAreOff() throws {
        try disconnect(external)
        // macOS did not turn it on.
        startApp()
        time.pass(60)
        assertPictureOnly(on: builtInID)
        restart()
        assertPictureOnly(on: builtInID)
    }
}
