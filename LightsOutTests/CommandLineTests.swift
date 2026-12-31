//
//  CommandLineTests.swift
//  LightsOutTests

import XCTest

final class CommandLineTests: DisplayTestCase {
    private func run(_ arguments: String..., file: StaticString = #filePath, line: UInt = #line) throws -> CommandResult {
        return app.run(try DisplayCommand(arguments: arguments))
    }
    
    func testParsing() throws {
        XCTAssertEqual(try DisplayCommand(arguments: ["list"]), .list(asJSON: false))
        XCTAssertEqual(try DisplayCommand(arguments: ["list", "--json"]), .list(asJSON: true))
        XCTAssertEqual(try DisplayCommand(arguments: ["on", "all"]), .turnOn("all"))
        XCTAssertEqual(try DisplayCommand(arguments: ["reset"]), .reset)
        XCTAssertEqual(try DisplayCommand(arguments: ["off", "BenQ", "GW2270"]), .turnOff("BenQ GW2270", blackOut: false))
        XCTAssertEqual(try DisplayCommand(arguments: ["off", "--black-out", "2"]), .turnOff("2", blackOut: true))
        XCTAssertEqual(try DisplayCommand(arguments: ["toggle", "builtin", "--black-out"]), .toggle("builtin", blackOut: true))
    }
    
    func testWrongUsage() {
        for arguments in [
            [], ["--json"], ["dance"], ["off"], ["on"], ["off", "all"], ["toggle", "ALL"], ["list", "2"], ["reset", "2"],
            ["off", "2", "--blackout"], ["on", "2", "--black-out"], ["list", "--black-out"],
        ] {
            XCTAssertThrowsError(try DisplayCommand(arguments: arguments), "\(arguments)") { XCTAssertTrue($0 is UsageError) }
        }
    }
    
    func testList() throws {
        try disconnect(external)
        XCTAssertEqual(try run("list").output, [
            "1    on            Built-in (built-in, primary)",
            "2    disconnected  BenQ",
        ])
        let json = try JSONSerialization.jsonObject(with: Data(run("list", "--json").output.joined().utf8)) as? [[String: Any]]
        XCTAssertEqual(json?.map { $0["state"] as? String }, ["on", "disconnected"])
        XCTAssertEqual(json?.map { $0["name"] as? String }, ["Built-in", "BenQ"])
    }
    
    func testTurningOffAndOn() throws {
        for name in ["2", "BenQ", "benq", "en", "external"] {
            XCTAssertEqual(try run("off", name), CommandResult(output: ["BenQ is disconnected."]), name)
            time.pass(1)
            assertPictureOnly(on: builtInID)
            XCTAssertEqual(try run("off", name).output, ["BenQ is already off."])
            XCTAssertEqual(try run("on", name), CommandResult(output: ["BenQ is on."]))
            time.pass(1)
            assertPictureOnly(on: builtInID, externalID)
            XCTAssertEqual(try run("on", name).output, ["BenQ is already on."])
        }
    }
    
    func testBlackingOut() throws {
        XCTAssertEqual(try run("off", "builtin", "--black-out").output, ["Built-in is blacked out."])
        time.pass(5)
        XCTAssertEqual(builtIn.state, .blackedOut)
        XCTAssertEqual(try run("toggle", "builtin").output, ["Built-in is on."])
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
        
        app.alwaysBlackOut = true
        XCTAssertEqual(try run("toggle", "builtin").output, ["Built-in is blacked out."])
    }
    
    func testSeveralDisplays() throws {
        startMac(externals: 2)
        XCTAssertEqual(try run("off", "external").output, ["BenQ is disconnected.", "Dell is disconnected."])
        time.pass(5)
        assertPictureOnly(on: builtInID)
        XCTAssertEqual(try run("on", "all").output, ["Built-in is already on.", "BenQ is on.", "Dell is on."])
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID, secondID)
    }
    
    func testReset() throws {
        XCTAssertEqual(try run("off", "external").exitCode, 0)
        XCTAssertEqual(try run("reset"), CommandResult(output: ["All displays are on."]))
        time.pass(20)
        assertPictureOnly(on: builtInID, externalID)
        
        // Only this command restarts the monitors.
        mac.loseSignals(includingBuiltIn: false)
        _ = try run("on", "all")
        time.pass(5)
        assertPictureOnly(on: builtInID)
        _ = try run("reset")
        time.pass(5)
        assertPictureOnly(on: builtInID, externalID)
    }
    
    func testLastDisplayStaysOn() throws {
        _ = try run("off", "builtin")
        let result = try run("off", "external")
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertEqual(result.output, [])
        time.pass(5)
        assertPictureOnly(on: externalID)
    }
    
    func testUnknownOrAmbiguousDisplay() throws {
        XCTAssertEqual(try run("off", "LG").exitCode, 1)
        XCTAssertEqual(try run("off", "e").exitCode, 0)
        startMac(externals: 2)
        // Both "BenQ" and "Dell".
        let result = try run("off", "e")
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(result.errors[0].contains("2 (BenQ), 3 (Dell)"), result.errors[0])
        assertPictureOnly(on: builtInID, externalID, secondID)
    }
    
    func testFailure() throws {
        _ = try run("off", "2")
        mac.brokenDisplay = externalID
        XCTAssertEqual(try run("on", "2"), CommandResult(errors: ["Failed to turn on 'BenQ'."]))
        XCTAssertEqual(try run("reset"), CommandResult(errors: ["Could not turn on BenQ."]))
    }
    
    /// Any change would freeze the app until the screens wake up, `tearDown` checks that there was none.
    func testNothingChangesDuringSleep() throws {
        _ = try run("off", "builtin", "--black-out")
        time.pass(10)
        mac.sleepScreens()
        time.pass(60)
        for arguments in [["on", "all"], ["reset"], ["on", "builtin"], ["off", "external"], ["toggle", "builtin"]] {
            XCTAssertEqual(app.run(try DisplayCommand(arguments: arguments)).exitCode, 1)
        }
        XCTAssertEqual(try run("list").exitCode, 0)
        time.pass(60)
        mac.wakeScreens()
        time.pass(60)
        assertPictureOnly(on: externalID)
    }
    
    func testTurningOffRightAfterWaking() throws {
        sleepMac(for: 60)
        time.pass(3)
        XCTAssertTrue(try run("off", "builtin").output[0].contains("in a few seconds"))
        time.pass(60)
        assertPictureOnly(on: externalID)
    }
}

final class CommandSocketTests: XCTestCase {
    private var path: String!
    
    override func setUp() {
        path = NSTemporaryDirectory() + "lightsout-\(UUID().uuidString.prefix(8))"
    }
    
    /// The app answers on its main thread, so the command has to wait on another one.
    private func send(_ arguments: [String]) -> Result<CommandResult, Error> {
        let answered = expectation(description: "answered")
        var result: Result<CommandResult, Error>!
        DispatchQueue.global().async { [path] in
            result = Result { try CommandSocket.send(arguments, to: path!) }
            answered.fulfill()
        }
        wait(for: [answered], timeout: 10)
        return result
    }
    
    func testCommandsAreAnswered() throws {
        let long = String(repeating: "ő", count: 9000)
        let server = CommandServer(path: path) { arguments in
            XCTAssertTrue(Thread.isMainThread)
            return CommandResult(output: arguments, errors: ["error"])
        }
        XCTAssertNotNil(server)
        for arguments in [["off", "BenQ"], [], [long]] {
            XCTAssertEqual(try send(arguments).get(), CommandResult(output: arguments, errors: ["error"]))
        }
    }
    
    func testAppIsNotRunning() {
        XCTAssertThrowsError(try send(["list"]).get()) { XCTAssertEqual($0 as? CommandSocket.Failure, .notRunning) }
        var server = CommandServer(path: path) { _ in CommandResult() }
        XCTAssertNotNil(server)
        server = nil
        XCTAssertThrowsError(try send(["list"]).get()) { XCTAssertEqual($0 as? CommandSocket.Failure, .notRunning) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
    
    func testOnlyOneAppReceivesCommands() {
        let first = CommandServer(path: path) { _ in CommandResult(output: ["first"]) }
        XCTAssertNotNil(first)
        XCTAssertNil(CommandServer(path: path) { _ in CommandResult(output: ["second"]) })
        XCTAssertEqual(try send([]).get().output, ["first"])
    }
    
    func testFileLeftBehindByACrash() throws {
        FileManager.default.createFile(atPath: path, contents: Data())
        let server = CommandServer(path: path) { _ in CommandResult(output: ["works"]) }
        XCTAssertNotNil(server)
        XCTAssertEqual(try send([]).get().output, ["works"])
    }
    
    func testPathThatIsTooLong() {
        XCTAssertNil(CommandServer(path: "/tmp/" + String(repeating: "x", count: 200)) { _ in CommandResult() })
    }
}
