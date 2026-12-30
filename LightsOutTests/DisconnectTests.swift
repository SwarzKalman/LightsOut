//
//  DisconnectTests.swift
//  LightsOutTests

import XCTest

final class DisconnectTests: DisplayTestCase {
    func testDisconnectAndTurnOn() throws {
        try disconnect(external)
        assertPictureOnly(on: builtInID)
        try app.turnOnDisplay(display: external)
        time.pass(1)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testLastDisplayCannotBeTurnedOff() throws {
        try disconnect(builtIn)
        XCTAssertFalse(app.canTurnOff(external))
        try app.turnOff(external, .disconnect)
        try app.turnOff(external, .blackOut)
        time.pass(5)
        assertPictureOnly(on: externalID)
    }
    
    func testBlackedOutDisplayDoesNotCountAsOn() throws {
        try blackOut(builtIn)
        XCTAssertFalse(app.canTurnOff(external))
        try app.turnOff(external, .disconnect)
        time.pass(5)
        assertPictureOnly(on: externalID)
    }
    
    func testEverythingCanBeTurnedOffWithoutTheProtection() throws {
        app.keepOneDisplayOn = false
        try disconnect(builtIn)
        try disconnect(external)
        assertPictureOnly()
        XCTAssertEqual(app.resetAllDisplays(), [])
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testEmergencyShortcutTurnsOnEverything() throws {
        startMac(externals: 2)
        try blackOut(builtIn)
        try disconnect(external)
        XCTAssertEqual(app.resetAllDisplays(), [])
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID, secondID)
    }
    
    func testEmergencyShortcutContinuesAfterAnError() throws {
        startMac(externals: 2)
        try disconnect(builtIn)
        try disconnect(external)
        mac.brokenDisplay = builtInID
        XCTAssertEqual(app.resetAllDisplays().map(\.id), [builtInID])
        XCTAssertTrue(mac.showsPicture(externalID))
        XCTAssertEqual(builtIn.state, .disconnected)
    }
    
    /// macOS reported both displays as on, so there was nothing to turn on, but no screen had a picture.
    func testEmergencyShortcutBringsBackLostSignals() {
        mac.loseSignals(includingBuiltIn: true)
        assertPictureOnly()
        app.resetAllDisplays()
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testEmergencyShortcutRightAfterWaking() throws {
        sleepMac(for: 40)
        time.pass(2)
        mac.loseSignals(includingBuiltIn: true)
        app.resetAllDisplays()
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testBuiltInIsBlackedOutByDefault() {
        XCTAssertEqual(app.turnOffMethod(for: builtIn), .blackOut)
        XCTAssertEqual(app.turnOffMethod(for: builtIn, isShiftPressed: true), .disconnect)
        XCTAssertEqual(app.turnOffMethod(for: external), .disconnect)
        XCTAssertEqual(app.turnOffMethod(for: external, isShiftPressed: true), .blackOut)
        app.alwaysBlackOut = true
        for display in app.displays {
            XCTAssertEqual(app.turnOffMethod(for: display), .blackOut)
            XCTAssertEqual(app.turnOffMethod(for: display, isShiftPressed: true), .blackOut)
        }
    }
    
    func testBuiltInComesBackWhenTheLastMonitorIsUnplugged() throws {
        try disconnect(builtIn)
        mac.unplug(externalID)
        time.pass(5)
        assertPictureOnly(on: builtInID)
    }
    
    func testBuiltInGoesOffAgainOnReconnect() throws {
        try disconnect(builtIn)
        mac.unplug(externalID)
        time.pass(10)
        mac.plug(externalID)
        time.pass(5)
        XCTAssertEqual(builtIn.state, .disconnected)
        assertPictureOnly(on: externalID)
    }
    
    func testBuiltInStaysOnOnReconnectWhileLocked() throws {
        try disconnect(builtIn)
        mac.unplug(externalID)
        time.pass(10)
        mac.isScreenLocked = true
        mac.plug(externalID)
        time.pass(60)
        assertPictureOnly(on: builtInID, externalID)
        mac.isScreenLocked = false
        time.pass(6)
        assertPictureOnly(on: externalID)
    }
    
    func testBuiltInStaysOffWhileAnotherMonitorIsConnected() throws {
        startMac(externals: 2)
        try disconnect(builtIn)
        mac.unplug(externalID)
        time.pass(10)
        assertPictureOnly(on: secondID)
    }
    
    func testBuiltInThatWasOnStaysOnOnReconnect() {
        mac.unplug(externalID)
        time.pass(10)
        mac.plug(externalID)
        time.pass(10)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testDisplayStaysInTheListIfTurningOnFails() throws {
        try disconnect(external)
        mac.brokenDisplay = externalID
        XCTAssertThrowsError(try app.turnOnDisplay(display: external))
        time.pass(5)
        XCTAssertEqual(external.state, .disconnected)
        
        app.forgetDisplay(external)
        XCTAssertNil(external)
    }
    
    func testDisconnectedDisplayIsRememberedAfterACrash() throws {
        try disconnect(external)
        startApp()
        XCTAssertEqual(external.state, .disconnected)
        try app.turnOnDisplay(display: external)
        time.pass(1)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testSettingsAreRemembered() {
        app.keepOneDisplayOn = false
        app.turnOffBuiltInOnReconnect = false
        app.alwaysBlackOut = true
        startApp()
        XCTAssertFalse(app.keepOneDisplayOn)
        XCTAssertFalse(app.turnOffBuiltInOnReconnect)
        XCTAssertTrue(app.alwaysBlackOut)
    }
}

final class MirrorTests: DisplayTestCase {
    func testMirrorTheBuiltInDisplay() throws {
        try app.startMirroring(external)
        time.pass(5)
        XCTAssertEqual(external.state, .mirrored)
        XCTAssertEqual(external.name, "BenQ")
        assertPictureOnly(on: builtInID, externalID)
        
        try app.stopMirroring(external)
        time.pass(5)
        XCTAssertEqual(external.state, .active)
        assertHonest()
    }
    
    func testTurningOffAMirroredDisplayOrItsSource() throws {
        for turnOff in [externalID, builtInID] {
            for blackOutInstead in [true, false] {
                startMac()
                try app.startMirroring(external)
                time.pass(5)
                let target = try XCTUnwrap(display(turnOff))
                if blackOutInstead { try blackOut(target) } else { try disconnect(target) }
                assertPictureOnly(on: turnOff == externalID ? builtInID : externalID)
            }
        }
    }
    
    func testMirroringIsKeptDuringSleep() throws {
        try app.startMirroring(external)
        time.pass(5)
        sleepScreens(for: 60)
        time.pass(30)
        XCTAssertEqual(external.state, .mirrored)
        assertHonest()
    }
    
    func testEmergencyShortcutEndsMirroring() throws {
        try app.startMirroring(external)
        time.pass(5)
        app.resetAllDisplays()
        time.pass(5)
        XCTAssertEqual(external.state, .active)
        assertHonest()
    }
}
