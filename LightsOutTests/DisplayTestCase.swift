//
//  DisplayTestCase.swift
//  LightsOutTests

import CoreGraphics
import XCTest

/// Keeps the settings in memory, so the tests do not touch the real ones or each other.
class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

/// Runs the display logic of the app on a simulated Mac.
class DisplayTestCase: XCTestCase {
    var mac: SimulatedMac!
    var time: SimulatedTime!
    var app: DisplaysViewModel!
    var defaults: UserDefaults!
    
    let builtInID = SimulatedMac.builtIn
    let externalID = SimulatedMac.external
    let secondID = SimulatedMac.secondExternal
    
    override func setUp() {
        super.setUp()
        startMac()
    }
    
    override func tearDown() {
        // Applies to every test: this would freeze the real app until the screens wake up.
        XCTAssertEqual(mac.changesWhileAsleep, 0, "The displays were changed while the screens were asleep")
        XCTAssertEqual(mac.permanentMovesWhileMirrored, 0, "Mirroring was saved permanently")
        app = nil
        super.tearDown()
    }
    
    func startMac(externals: Int = 1) {
        defaults = MemoryDefaults()
        mac = SimulatedMac(externals: externals)
        startApp()
    }
    
    /// Starting it again is like a restart after a crash, only what was saved is kept.
    func startApp() {
        time = SimulatedTime()
        mac.scheduler = time
        app = DisplaysViewModel(system: mac, scheduler: time, defaults: defaults)
        time.pass(1)
    }
    
    var builtIn: DisplayInfo! { display(builtInID) }
    var external: DisplayInfo! { display(externalID) }
    var second: DisplayInfo! { display(secondID) }
    
    func display(_ id: CGDirectDisplayID) -> DisplayInfo? { app.displays.first { $0.id == id } }
    
    func blackOut(_ display: DisplayInfo, file: StaticString = #filePath, line: UInt = #line) throws {
        try app.turnOff(display, .blackOut)
        time.pass(10)
        XCTAssertEqual(display.state, .blackedOut, file: file, line: line)
        assertHonest(file: file, line: line)
    }
    
    func disconnect(_ display: DisplayInfo, file: StaticString = #filePath, line: UInt = #line) throws {
        try app.turnOff(display, .disconnect)
        time.pass(10)
        XCTAssertEqual(display.state, .disconnected, file: file, line: line)
        assertHonest(file: file, line: line)
    }
    
    func sleepScreens(for seconds: TimeInterval) {
        mac.sleepScreens()
        time.pass(seconds)
        mac.wakeScreens()
    }
    
    func sleepMac(for seconds: TimeInterval, isTooFast: Bool = false) {
        mac.sleepMac(isTooFast: isTooFast)
        time.pass(seconds)
        mac.wakeMac()
    }
    
    /// The most important rule: the app shows what the user sees.
    /// - Parameter mayMissOfflineDisplays: macOS does not tell when a display that is off is connected,
    ///   so it may be missing until the panel is opened.
    func assertHonest(_ context: String = "", mayMissOfflineDisplays: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        for monitor in mac.monitors.values.sorted(by: { $0.id < $1.id }) {
            let seen: DisplayState? = !monitor.isPlugged ? nil
                : !monitor.isEnabled ? .disconnected
                : monitor.mirrorSource == nil ? (monitor.isDark ? nil : .active)
                : monitor.isDark ? .blackedOut : .mirrored
            
            if monitor.isOnline && seen == nil {
                XCTFail("\(monitor.name) is dark on its own. \(context)", file: file, line: line)
            } else if monitor.isPlugged {
                if mayMissOfflineDisplays && !monitor.isEnabled && display(monitor.id) == nil { continue }
                XCTAssertEqual(display(monitor.id)?.state, seen, "\(monitor.name): \(context)", file: file, line: line)
            } else if let state = display(monitor.id)?.state {
                // Only a disconnected display may stay in the list without being there.
                XCTAssertEqual(state, .disconnected, "\(monitor.name) is unplugged. \(context)", file: file, line: line)
            }
        }
        XCTAssertEqual(Set(app.displays.map(\.id)).count, app.displays.count, "Listed twice. \(context)", file: file, line: line)
    }
    
    func assertPictureOnly(on ids: CGDirectDisplayID..., file: StaticString = #filePath, line: UInt = #line) {
        let visible = mac.monitors.keys.filter { mac.showsPicture($0) }.sorted()
        XCTAssertEqual(visible, ids.sorted(), "Displays with a picture", file: file, line: line)
        assertHonest(file: file, line: line)
    }
}
