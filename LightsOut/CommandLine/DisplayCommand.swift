//
//  DisplayCommand.swift
//  LightsOut

import CoreGraphics
import Foundation

/// What can be done with the `lightsout` command.
enum DisplayCommand: Equatable {
    case list(asJSON: Bool)
    case turnOn(String)
    case turnOff(String, blackOut: Bool)
    case toggle(String, blackOut: Bool)
    case reset
}

struct UsageError: Error, Equatable {
    let message: String
}

struct CommandResult: Codable, Equatable {
    var output: [String] = []
    var errors: [String] = []
    
    var exitCode: Int32 { errors.isEmpty ? 0 : 1 }
}

extension DisplayCommand {
    static let usage = """
        Usage: lightsout <command>
        
          list [--json]                      Show the displays and their state
          off <display> [--black-out]        Turn a display off
          on <display>                       Turn a display on
          toggle <display> [--black-out]     Turn a display off if it is on, and on if it is off
          reset                              Same as Control-Option-Command-L: turn on every display. If all of
                                             them are on already, restart the external ones to get back their picture
          help                               Show this text
          version                            Show the version of the app
        
        <display> is one of these:
        
          builtin                            The display of the MacBook
          external                           Every external display
          all                                Every display, only for "on"
          an ID or a name from the list      A part of the name is enough: lightsout off benq
        
        --black-out darkens the display instead of disconnecting it, like holding Shift in the panel.
        The displays stay off as long as LightsOut Plus is running. It is started if necessary.
        """
    
    init(arguments: [String]) throws(UsageError) {
        let options = arguments.filter { $0.hasPrefix("-") }
        let words = arguments.filter { !$0.hasPrefix("-") }
        guard let command = words.first else { throw UsageError(message: "A command is missing.") }
        // Names with spaces work without quotes too.
        let display = words.dropFirst().joined(separator: " ")
        
        let allowedOptions: [String]
        switch command {
        case "list":
            allowedOptions = ["--json"]
            self = .list(asJSON: options.contains("--json"))
        case "reset":
            allowedOptions = []
            self = .reset
        case "on":
            allowedOptions = []
            self = .turnOn(display)
        case "off":
            allowedOptions = ["--black-out"]
            self = .turnOff(display, blackOut: !options.isEmpty)
        case "toggle":
            allowedOptions = ["--black-out"]
            self = .toggle(display, blackOut: !options.isEmpty)
        default:
            throw UsageError(message: "Unknown command: \(command)")
        }
        
        if let unknown = options.first(where: { !allowedOptions.contains($0) }) {
            throw UsageError(message: "Unknown option for \"\(command)\": \(unknown)")
        }
        if command == "list" || command == "reset" {
            guard display.isEmpty else { throw UsageError(message: "\"\(command)\" does not need a display.") }
            return
        }
        if display.isEmpty { throw UsageError(message: "Which display? Use an ID or a name from \"lightsout list\", or \"builtin\".") }
        if display.lowercased() == "all" && command != "on" {
            throw UsageError(message: "\"all\" only works with \"on\", because one display has to stay on.")
        }
    }
}

// MARK: - Running commands

extension DisplaysViewModel {
    func run(_ command: DisplayCommand) -> CommandResult {
        let isAwake = refreshIfAwake()
        if case .list(let asJSON) = command { return CommandResult(output: list(asJSON: asJSON)) }
        
        // Changing the displays now would block the app until they wake up.
        guard isAwake else { return CommandResult(errors: ["The screens are asleep, displays can only be changed while they are awake."]) }
        
        switch command {
        case .list:
            return CommandResult()
        case .reset:
            let failed = resetAllDisplays()
            return failed.isEmpty
                ? CommandResult(output: ["All displays are on."])
                : CommandResult(errors: failed.map { "Could not turn on \($0.name)." })
        case .turnOn(let name):
            return forEachDisplay(name, turnOn)
        case .turnOff(let name, let blackOut):
            return forEachDisplay(name) { try self.turnOff($0, blackOut: blackOut) }
        case .toggle(let name, let blackOut):
            return forEachDisplay(name) { $0.state.isOn ? try self.turnOff($0, blackOut: blackOut) : try self.turnOn($0) }
        }
    }
    
    private func forEachDisplay(_ name: String, _ action: (DisplayInfo) throws -> String) -> CommandResult {
        var result = CommandResult()
        do {
            for display in try find(name) {
                do {
                    result.output.append(try action(display))
                } catch let error as DisplayError {
                    result.errors.append(error.msg)
                }
            }
        } catch {
            result.errors.append((error as? DisplayError)?.msg ?? "\(error)")
        }
        return result
    }
    
    private func find(_ name: String) throws -> [DisplayInfo] {
        let name = name.lowercased()
        let matches: [DisplayInfo]
        switch name {
        case "builtin", "built-in": matches = displays.filter(\.isBuiltIn)
        case "all": return displays
        case "external": return try nonEmpty(displays.filter { !$0.isBuiltIn }, "There is no external display.")
        default:
            let withID = displays.filter { String($0.id) == name }
            let withName = displays.filter { $0.name.lowercased() == name }
            let withPart = displays.filter { $0.name.lowercased().contains(name) }
            matches = [withID, withName, withPart].first { !$0.isEmpty } ?? []
        }
        guard matches.count <= 1 else {
            let list = matches.map { "\($0.id) (\($0.name))" }.joined(separator: ", ")
            throw DisplayError(msg: "More than one display matches \"\(name)\", use the ID: \(list)")
        }
        return try nonEmpty(matches, "There is no display \"\(name)\". See \"lightsout list\".")
    }
    
    private func nonEmpty(_ displays: [DisplayInfo], _ message: String) throws -> [DisplayInfo] {
        guard !displays.isEmpty else { throw DisplayError(msg: message) }
        return displays
    }
    
    private func turnOn(_ display: DisplayInfo) throws -> String {
        guard !display.state.isOn else { return "\(display.name) is already on." }
        try turnOnDisplay(display: display)
        return "\(display.name) is on."
    }
    
    private func turnOff(_ display: DisplayInfo, blackOut: Bool) throws -> String {
        guard display.state.isOn else { return "\(display.name) is already off." }
        guard canTurnOff(display) else {
            throw DisplayError(msg: "\(display.name) is the last display that is on, so it stays on. \"Keep one display on\" in the panel can be turned off to allow this.")
        }
        try turnOff(display, turnOffMethod(isShiftPressed: blackOut))
        if isWaitingToTurnOff(display) {
            return "\(display.name) will be turned off in a few seconds, because the displays have just woken up."
        }
        return display.state == .disconnected ? "\(display.name) is disconnected." : "\(display.name) is blacked out."
    }
    
    // MARK: List
    
    private struct ListedDisplay: Encodable {
        let id: CGDirectDisplayID
        let name: String
        let state: String
        let isBuiltIn: Bool
        let isPrimary: Bool
    }
    
    private func list(asJSON: Bool) -> [String] {
        let listed = displays.map {
            ListedDisplay(id: $0.id, name: $0.name, state: $0.state.commandLineName, isBuiltIn: $0.isBuiltIn, isPrimary: $0.isPrimary)
        }
        if asJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return [(try? encoder.encode(listed)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"]
        }
        guard !listed.isEmpty else { return ["No displays detected"] }
        return listed.map { display in
            let notes = [display.isBuiltIn ? "built-in" : nil, display.isPrimary ? "primary" : nil].compactMap { $0 }
            let id = String(display.id).padding(toLength: 5, withPad: " ", startingAt: 0)
            let state = display.state.padding(toLength: 14, withPad: " ", startingAt: 0)
            return id + state + display.name + (notes.isEmpty ? "" : " (\(notes.joined(separator: ", ")))")
        }
    }
}

private extension DisplayState {
    var commandLineName: String {
        switch self {
        case .active: return "on"
        case .mirrored: return "mirrored"
        case .blackedOut: return "blacked-out"
        case .disconnected: return "disconnected"
        case .pending: return "pending"
        }
    }
}
