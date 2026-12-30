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
        try app.turnOff(builtIn, .blackOut)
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
    
    /// The dock connects its monitor again, which ends the mirroring, so both displays are on.
    /// The built-in one goes dark again when this cannot take the signal of the monitor anymore.
    func testBlackedOutDisplayIsDarkAgainAfterTheMacSlept() throws {
        for isTooFast in [false, true] {
            startMac()
            try blackOut(builtIn)
            let changes = mac.changes
            sleepMac(for: 40, isTooFast: isTooFast)
            time.pass(10)
            assertPictureOnly(on: builtInID, externalID)
            XCTAssertEqual(mac.changes, changes, "Too early to change anything")
            time.pass(40)
            XCTAssertEqual(builtIn.state, .blackedOut)
            assertPictureOnly(on: externalID)
        }
    }
    
    func testBuiltInStaysOnAfterSleepWhileLockedOrIfTheSettingIsOff() throws {
        try blackOut(builtIn)
        mac.isScreenLocked = true
        sleepMac(for: 40)
        time.pass(300)
        assertPictureOnly(on: builtInID, externalID)
        mac.isScreenLocked = false
        time.pass(20)
        assertPictureOnly(on: externalID)
        
        app.turnOffBuiltInOnReconnect = false
        sleepMac(for: 40)
        time.pass(300)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testMonitorComesBackLongAfterWaking() throws {
        try blackOut(builtIn)
        mac.sleepScreens()
        time.pass(10)
        mac.unplug(externalID)
        time.pass(60)
        mac.wakeScreens()
        time.pass(100)
        assertPictureOnly(on: builtInID)
        mac.plug(externalID)
        time.pass(10)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertPictureOnly(on: externalID)
    }
    
    /// Both screens stayed black: the built-in display was turned on while the dock was connecting its monitor.
    func testNoScreenIsBlackAfterTheMacSleptWithTheBuiltInDisconnected() throws {
        for isTooFast in [false, true] {
            startMac()
            try disconnect(builtIn)
            sleepMac(for: 15, isTooFast: isTooFast)
            time.pass(5)
            XCTAssertTrue(mac.showsPicture(externalID), "Nothing may take the signal of the monitor")
            time.pass(60)
            assertPictureOnly(on: builtInID, externalID)
        }
    }
    
    func testNothingIsChangedIfTheBuiltInWasTurnedOnBeforeSleep() throws {
        try disconnect(builtIn)
        mac.sleepMac()
        XCTAssertTrue(mac.monitors[builtInID]!.isEnabled)
        let changes = mac.changes
        time.pass(3600)
        mac.wakeMac()
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
        XCTAssertEqual(mac.changes, changes)
    }
    
    func testDisconnectedBuiltInIsTurnedOnAfterTheScreensSlept() throws {
        try disconnect(builtIn)
        let changes = mac.changes
        sleepScreens(for: 40)
        time.pass(10)
        XCTAssertEqual(mac.changes, changes, "Too early to change anything")
        XCTAssertTrue(mac.showsPicture(externalID))
        time.pass(30)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testUndockingDuringSleepWhileDisconnected() throws {
        try disconnect(builtIn)
        mac.sleepScreens()
        time.pass(10)
        mac.unplug(externalID)
        time.pass(60)
        mac.wakeScreens()
        time.pass(4)
        assertPictureOnly(on: builtInID)
    }
    
    func testTurningOnTheBuiltInWithoutEffectIsRepeated() throws {
        try disconnect(builtIn)
        mac.ignoresNextEnabling = true
        sleepScreens(for: 30)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
        
        try disconnect(builtIn)
        mac.ignoresNextEnabling = true
        sleepMac(for: 30)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testFallingAsleepWhileTheMonitorIsRestarting() throws {
        try disconnect(builtIn)
        sleepScreens(for: 30)
        time.pass(19)
        XCTAssertEqual(external.state, .disconnected)
        sleepScreens(for: 60)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    /// Turning off a display is the first thing the user may do after waking up.
    func testTurningOffRightAfterWakingWaitsUntilItIsSafe() throws {
        for (id, method) in [(builtInID, .blackOut), (builtInID, .disconnect), (externalID, .disconnect)] as [(CGDirectDisplayID, DisplaysViewModel.TurnOffMethod)] {
            startMac()
            sleepMac(for: 40)
            time.pass(3)
            let changes = mac.changes
            try app.turnOff(display(id)!, method)
            time.pass(5)
            XCTAssertEqual(display(id)!.state, .pending)
            XCTAssertEqual(mac.changes, changes)
            time.pass(60)
            XCTAssertEqual(display(id)!.state, method == .blackOut ? .blackedOut : .disconnected)
            assertPictureOnly(on: id == builtInID ? externalID : builtInID)
        }
    }
    
    func testDelayedTurnOffCanBeCancelled() throws {
        sleepMac(for: 40)
        time.pass(3)
        try app.turnOff(builtIn, .blackOut)
        time.pass(1)
        try app.turnOnDisplay(display: builtIn)
        XCTAssertEqual(builtIn.state, .active)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    /// The user cannot wait if there is no picture, so the monitor gets back its signal later.
    func testTurningOnRightAfterWaking() throws {
        try disconnect(external)
        sleepMac(for: 40)
        time.pass(3)
        try app.turnOnDisplay(display: external)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    /// The built-in display must not go off before the monitor has its signal back.
    func testTurningOffTheBuiltInAfterTheMonitorLostItsSignal() throws {
        try disconnect(external)
        sleepMac(for: 40)
        time.pass(3)
        try app.turnOnDisplay(display: external)
        time.pass(1)
        XCTAssertFalse(mac.showsPicture(externalID))
        try app.turnOff(builtIn, .blackOut)
        time.pass(60)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertPictureOnly(on: externalID)
    }
    
    /// Turning off the monitor must not prevent getting back the picture of the built-in display.
    func testTurningOffTheMonitorAfterEverythingLostItsSignal() throws {
        try disconnect(external)
        sleepMac(for: 40)
        time.pass(3)
        try app.turnOnDisplay(display: external)
        time.pass(1)
        assertPictureOnly()
        for method in [DisplaysViewModel.TurnOffMethod.blackOut, .disconnect] {
            try app.turnOff(external, method)
        }
        time.pass(60)
        XCTAssertEqual(external.state, .blackedOut)
        assertPictureOnly(on: builtInID)
    }
    
    /// The app must not forget a display it has disconnected, otherwise it cannot be turned on again.
    func testUnpluggingTheMonitorWhileItIsRestarting() throws {
        sleepMac(for: 40)
        time.pass(3)
        app.resetAllDisplays()
        try app.turnOff(external, .blackOut)
        time.pass(16)
        XCTAssertEqual(external.state, .disconnected)
        mac.unplug(externalID)
        time.pass(60)
        mac.plug(externalID)
        time.pass(5)
        XCTAssertEqual(external.state, .disconnected)
        try app.turnOnDisplay(display: external)
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testMacSleepsWhileTheMonitorIsRestarting() throws {
        app.resetAllDisplays()
        time.pass(1)
        XCTAssertEqual(external.state, .disconnected)
        sleepMac(for: 40)
        time.pass(10)
        XCTAssertTrue(mac.showsPicture(builtInID))
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testMirroringRightAfterWakingIsRefused() {
        sleepMac(for: 40)
        time.pass(3)
        XCTAssertThrowsError(try app.startMirroring(external))
        time.pass(30)
        XCTAssertNoThrow(try app.startMirroring(external))
    }
    
    func testTurningOffAgainAfterWakingUpIsStable() throws {
        for turnOff in [disconnect, blackOut] as [(DisplayInfo, StaticString, UInt) throws -> Void] {
            sleepMac(for: 60)
            time.pass(40)
            try turnOff(builtIn, #filePath, #line)
            time.pass(300)
            assertPictureOnly(on: externalID)
            try app.turnOnDisplay(display: builtIn)
            time.pass(5)
        }
    }
}
