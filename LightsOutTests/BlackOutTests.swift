//
//  BlackOutTests.swift
//  LightsOutTests

import XCTest

final class BlackOutTests: DisplayTestCase {
    func testBlackOutAndTurnOn() throws {
        try app.disableDisplay(display: builtIn)
        XCTAssertEqual(builtIn.state, .pending)
        time.pass(3)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertPictureOnly(on: externalID)
        
        try app.turnOnDisplay(display: builtIn)
        time.pass(1)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testTurningOnWhilePending() throws {
        try app.disableDisplay(display: builtIn)
        time.pass(0.3)
        try app.turnOnDisplay(display: builtIn)
        time.pass(10)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    /// "Blacked out" was shown while the built-in display was on and in use: the monitor was unplugged, which
    /// ended the mirroring, and trying to end it again failed.
    func testUnpluggingTheSourceTurnsTheDisplayOn() throws {
        try blackOut(builtIn)
        mac.unplug(externalID)
        time.pass(2)
        assertPictureOnly(on: builtInID)
        XCTAssertEqual(builtIn.state, .active)
    }
    
    func testUnpluggingTheSourceWhilePending() throws {
        try app.disableDisplay(display: builtIn)
        time.pass(0.3)
        mac.unplug(externalID)
        time.pass(10)
        assertPictureOnly(on: builtInID)
    }
    
    func testBlackedOutAgainOnReconnect() throws {
        try blackOut(builtIn)
        mac.unplug(externalID)
        time.pass(20)
        mac.plug(externalID)
        time.pass(10)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertPictureOnly(on: externalID)
    }
    
    func testStaysOnAfterReconnectIfTheSettingIsOff() throws {
        app.turnOffBuiltInOnReconnect = false
        try blackOut(builtIn)
        mac.unplug(externalID)
        time.pass(20)
        mac.plug(externalID)
        time.pass(10)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testLooseCable() throws {
        try blackOut(builtIn)
        mac.unplug(externalID)
        time.pass(0.8)
        mac.plug(externalID)
        time.pass(10)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertHonest()
    }
    
    func testUnpluggingTheBlackedOutDisplay() throws {
        try blackOut(external)
        mac.unplug(externalID)
        time.pass(5)
        XCTAssertNil(external)
        assertPictureOnly(on: builtInID)
        
        mac.plug(externalID)
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testDarknessIsKeptWhenTheColorsAreReset() throws {
        try blackOut(builtIn)
        time.pass(600)
        mac.resetColors()
        time.pass(6)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertPictureOnly(on: externalID)
    }
    
    func testMirroringEndedInSystemSettings() throws {
        try blackOut(builtIn)
        mac.endMirroring(builtInID)
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    /// Turning it on when the system has ended the mirroring already, but the app has not noticed it yet.
    func testTurningOnRightAfterTheMirroringEnded() throws {
        try blackOut(builtIn)
        mac.endMirroring(builtInID)
        try app.turnOnDisplay(display: builtIn)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testFailingToBlackOutKeepsThePicture() {
        mac.brokenDisplay = builtInID
        XCTAssertThrowsError(try app.disableDisplay(display: builtIn))
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testFailingToEndTheMirroringStillShowsAPicture() throws {
        try blackOut(builtIn)
        mac.brokenDisplay = builtInID
        XCTAssertThrowsError(try app.turnOnDisplay(display: builtIn))
        XCTAssertTrue(mac.showsPicture(builtInID))
        XCTAssertEqual(builtIn.state, .mirrored)
        
        mac.brokenDisplay = nil
        try app.stopMirroring(builtIn)
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testArrangementIsRestored() throws {
        let before = mac.monitors.mapValues(\.origin)
        try blackOut(builtIn)
        XCTAssertNotEqual(mac.monitors.mapValues(\.origin), before)
        try app.turnOnDisplay(display: builtIn)
        time.pass(5)
        XCTAssertEqual(mac.monitors.mapValues(\.origin), before)
    }
    
    /// Saving the arrangement permanently also saves the mirroring, which would remain after quitting the app.
    /// `tearDown` checks that this does not happen.
    func testMirroringIsNotSavedPermanently() throws {
        startMac(externals: 2)
        let before = mac.monitors.mapValues(\.origin)
        try blackOut(builtIn)
        try blackOut(second)
        try app.turnOnDisplay(display: builtIn)
        time.pass(5)
        XCTAssertEqual(second.state, .blackedOut)
        assertPictureOnly(on: builtInID, externalID)
        
        try app.turnOnDisplay(display: second)
        time.pass(5)
        XCTAssertEqual(mac.monitors.mapValues(\.origin), before)
    }
    
    /// Every change makes the screens flicker, so there must be no unnecessary ones.
    func testNumberOfChanges() throws {
        let before = mac.changes
        try blackOut(builtIn)
        time.pass(3600)
        XCTAssertEqual(mac.changes, before + 1)
        try app.turnOnDisplay(display: builtIn)
        time.pass(60)
        XCTAssertEqual(mac.changes, before + 3, "Ending the mirroring and restoring the arrangement")
    }
    
    func testTurningOffTheSourceTurnsOnTheDisplaysBlackedOutThroughIt() throws {
        startMac(externals: 2)
        try blackOut(builtIn)
        let source = mac.monitors[builtInID]!.mirrorSource!
        try app.disconnectDisplay(display: display(source)!)
        time.pass(10)
        XCTAssertTrue(mac.showsPicture(builtInID))
        assertHonest()
    }
    
    func testUnpluggingTheSourceWithAnotherMonitorKeepsItDark() throws {
        startMac(externals: 2)
        try blackOut(builtIn)
        mac.unplug(mac.monitors[builtInID]!.mirrorSource!)
        time.pass(10)
        XCTAssertEqual(builtIn.state, .blackedOut)
        assertHonest()
    }
}
