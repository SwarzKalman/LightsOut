//
//  SleepTests.swift
//  LightsOutTests

import XCTest

/// `tearDown` also checks that the displays are never changed while the screens are asleep.
final class SleepTests: DisplayTestCase {
    func testBlackedOutDisplayStaysDarkWithoutAnyChange() throws {
        try blackOut(builtIn)
        let changes = mac.changes
        for seconds in [5.0, 30, 3600] {
            sleepScreens(for: seconds)
            time.pass(30)
            XCTAssertEqual(builtIn.state, .blackedOut)
            assertPictureOnly(on: externalID)
        }
        XCTAssertEqual(mac.changes, changes, "Changing the displays after waking up may take the signal of the monitor")
    }
    
    func testBlackedOutDisplayIsDarkAgainIfSleepResetTheColors() throws {
        try blackOut(builtIn)
        mac.sleepScreens()
        time.pass(60)
        mac.resetColors()
        mac.wakeScreens()
        time.pass(0.1)
        XCTAssertFalse(mac.showsPicture(builtInID))
        time.pass(30)
        assertPictureOnly(on: externalID)
    }
    
    func testFallingAsleepWhilePending() throws {
        try app.disableDisplay(display: builtIn)
        time.pass(0.5)
        sleepScreens(for: 30)
        time.pass(10)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertPictureOnly(on: externalID)
    }
    
    func testUndockingDuringSleepWhileBlackedOut() throws {
        try blackOut(builtIn)
        mac.sleepScreens()
        time.pass(10)
        mac.unplug(externalID)
        time.pass(60)
        mac.wakeScreens()
        time.pass(3)
        assertPictureOnly(on: builtInID)
    }
    
    /// The dock may lose its monitors while sleeping, and get them back only after waking up.
    func testMonitorComesBackAfterWaking() throws {
        try blackOut(builtIn)
        mac.sleepScreens()
        time.pass(10)
        mac.unplug(externalID)
        time.pass(60)
        mac.wakeScreens()
        time.pass(4)
        mac.plug(externalID)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    /// Without the built-in display the external monitor may stay black after waking up.
    func testDisconnectedBuiltInIsTurnedOnRightAfterWaking() throws {
        try disconnect(builtIn)
        let changes = mac.changes
        mac.sleepScreens()
        time.pass(30)
        XCTAssertEqual(mac.changes, changes)
        mac.wakeScreens()
        time.pass(0)
        XCTAssertTrue(mac.showsPicture(builtInID))
        time.pass(120)
        assertPictureOnly(on: builtInID, externalID)
        XCTAssertEqual(mac.changes, changes + 1, "Turning on the built-in display must be the only change")
    }
    
    func testMonitorIsRestartedIfTheBuiltInWasTurnedOnLate() throws {
        try disconnect(builtIn)
        mac.ignoresNextEnabling = true
        sleepScreens(for: 30)
        time.pass(17)
        XCTAssertEqual(external.state, .disconnected)
        time.pass(10)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testFallingAsleepWhileTheMonitorIsRestarting() throws {
        try disconnect(builtIn)
        mac.ignoresNextEnabling = true
        sleepScreens(for: 30)
        time.pass(17)
        XCTAssertEqual(external.state, .disconnected)
        sleepScreens(for: 60)
        time.pass(30)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testBuiltInIsTurnedOnBeforeTheMacGoesToSleep() throws {
        try disconnect(builtIn)
        mac.report(.systemWillSleep)
        time.pass(0)
        XCTAssertTrue(mac.showsPicture(builtInID))
        let changes = mac.changes
        mac.sleepScreens()
        time.pass(3600)
        mac.report(.systemWokeUp)
        time.pass(1)
        mac.wakeScreens()
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
        XCTAssertEqual(mac.changes, changes)
    }
    
    func testMacGoesToSleepWithTheScreensAlreadyAsleep() throws {
        try disconnect(builtIn)
        mac.sleepScreens()
        time.pass(60)
        mac.report(.systemWillSleep)
        time.pass(3600)
        mac.report(.systemWokeUp)
        time.pass(20)
        mac.wakeScreens()
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testBuiltInStaysOnWhenTheMonitorComesBackRightAfterWaking() throws {
        try disconnect(builtIn)
        mac.unplug(externalID)
        time.pass(10)
        XCTAssertTrue(mac.showsPicture(builtInID))
        sleepScreens(for: 60)
        time.pass(5)
        mac.plug(externalID)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testTurningOffAgainAfterWakingUpIsStable() throws {
        for turnOff in [disconnect, blackOut] as [(DisplayInfo, StaticString, UInt) throws -> Void] {
            sleepScreens(for: 60)
            time.pass(40)
            try turnOff(builtIn, #filePath, #line)
            time.pass(300)
            assertPictureOnly(on: externalID)
            try app.turnOnDisplay(display: builtIn)
            time.pass(5)
        }
    }
}
