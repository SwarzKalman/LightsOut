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
    
    func testClickDisconnectsAndShiftClickBlacksOut() {
        XCTAssertEqual(app.turnOffMethod(isShiftPressed: false), .disconnect)
        XCTAssertEqual(app.turnOffMethod(isShiftPressed: true), .blackOut)
        app.alwaysBlackOut = true
        XCTAssertEqual(app.turnOffMethod(isShiftPressed: false), .blackOut)
        XCTAssertEqual(app.turnOffMethod(isShiftPressed: true), .blackOut)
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

final class OfflineTests: DisplayTestCase {
    func testUnpluggedDisplayIsRemovedFromTheList() throws {
        try disconnect(external)
        time.pass(90)
        XCTAssertEqual(external.state, .disconnected)
        mac.unplug(externalID)
        time.pass(12)
        XCTAssertNil(external)
        assertPictureOnly(on: builtInID)
    }
    
    /// Many monitors seem to be unplugged for a moment when they go to standby.
    func testDisplayInStandbyStaysInTheList() throws {
        try disconnect(external)
        mac.monitorsInStandby = [externalID]
        time.pass(600)
        XCTAssertEqual(external?.state, .disconnected)
        try app.turnOnDisplay(display: XCTUnwrap(external))
        time.pass(1)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testEmergencyShortcutTriesDisplaysThatSeemToBeUnplugged() throws {
        try disconnect(external)
        time.pass(90)
        mac.monitorsInStandby = [externalID]
        time.pass(12)
        XCTAssertNil(external)
        app.resetAllDisplays()
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testDisplayStaysInTheListIfTheMacCannotTell() throws {
        mac.canTellWhatIsConnected = false
        try disconnect(external)
        time.pass(90)
        mac.unplug(externalID)
        time.pass(60)
        XCTAssertEqual(external.state, .disconnected)
    }
    
    func testUnpluggedDisplayComesBack() throws {
        try disconnect(external)
        time.pass(90)
        mac.unplug(externalID)
        time.pass(12)
        XCTAssertNil(external)
        mac.plugAsNew(externalID, newID: 7)
        app.fetchDisplays()
        time.pass(5)
        XCTAssertEqual(display(7)?.state, .disconnected)
        XCTAssertEqual(display(7)?.name, "BenQ")
        try app.turnOnDisplay(display: XCTUnwrap(display(7)))
        time.pass(1)
        assertPictureOnly(on: builtInID, 7)
    }
    
    /// Docks need a moment to connect their monitors again.
    func testDisconnectedDisplaysStayInTheListDuringSleep() throws {
        startMac(externals: 2)
        try disconnect(external)
        time.pass(90)
        mac.sleepMac()
        time.pass(3600)
        mac.monitorsInStandby = [externalID]
        mac.wakeMac()
        for second in 1...70 {
            time.pass(1)
            if second == 12 { mac.monitorsInStandby = [] }
            XCTAssertEqual(external?.state, .disconnected, "\(second)s after waking up")
        }
        assertHonest()
    }
    
    func testDisplayTurnedOffByAnotherAppCanBeTurnedOn() throws {
        mac.turnOffElsewhere(externalID)
        time.pass(5)
        XCTAssertEqual(external.state, .disconnected)
        XCTAssertFalse(app.canTurnOff(builtIn))
        try app.turnOnDisplay(display: external)
        time.pass(1)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testDisplayTurnedOffBeforeTheAppWasStarted() {
        mac.turnOffElsewhere(builtInID)
        startApp()
        time.pass(5)
        XCTAssertEqual(builtIn.state, .disconnected)
        XCTAssertEqual(builtIn.name, "Built-in Display")
        app.resetAllDisplays()
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testBuiltInTurnedOffByAnotherAppComesBackIfTheMonitorIsUnplugged() {
        mac.turnOffElsewhere(builtInID)
        mac.unplug(externalID)
        time.pass(10)
        assertPictureOnly(on: builtInID)
    }
    
    func testBuiltInTurnedOffByAnotherAppStaysOffDuringSleep() {
        mac.turnOffElsewhere(builtInID)
        time.pass(10)
        sleepMac(for: 3600)
        time.pass(60)
        XCTAssertEqual(builtIn.state, .disconnected)
        assertPictureOnly(on: externalID)
    }
    
    func testDisplayThatIsJustBeingConnectedIsNotListedAsOff() {
        mac.unplug(externalID)
        time.pass(10)
        mac.plugSlowly(externalID)
        for _ in 1...40 {
            time.pass(0.1)
            XCTAssertNotEqual(external?.state, .disconnected)
        }
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testOnlyDisplaysKnownToTheHardwareAreConnected() {
        let benQ = MonitorIdentity(vendor: 2513, model: 30939, serial: 5)
        let dell = MonitorIdentity(vendor: 4268, model: 1, serial: 0)
        let leftover = MonitorIdentity(vendor: 1552, model: 41033, serial: 9)
        
        XCTAssertEqual(MonitorIdentity.connected(offline: [(3, leftover)], online: [benQ], hardware: [benQ]), [])
        XCTAssertEqual(MonitorIdentity.connected(offline: [(2, benQ), (3, leftover)], online: [], hardware: [benQ]), [2])
        // Two monitors of the same model, one of them is on.
        XCTAssertEqual(MonitorIdentity.connected(offline: [(5, dell)], online: [dell], hardware: [dell, dell]), [5])
        XCTAssertEqual(MonitorIdentity.connected(offline: [(5, dell)], online: [dell], hardware: [dell]), [])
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
