//
//  CommandLineTool.swift
//  LightsOut

import AppKit

/// Runs instead of the app when it is started by the `lightsout` command.
enum CommandLineTool {
    /// Set by the `lightsout` script.
    static let argument = "--command-line"
    
    static func run(_ arguments: [String]) -> Int32 {
        switch arguments.first {
        case nil, "help", "-h", "--help":
            print(DisplayCommand.usage)
            return 0
        case "version", "--version":
            print(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")
            return 0
        default:
            break
        }
        
        do throws(UsageError) {
            _ = try DisplayCommand(arguments: arguments)
        } catch {
            printError("\(error.message)\nSee \"lightsout help\".")
            return 2
        }
        
        do {
            let result = try sendStartingApp(arguments)
            result.output.forEach { print($0) }
            result.errors.forEach(printError)
            return result.exitCode
        } catch CommandSocket.Failure.notRunning {
            printError("LightsOut Plus could not be started.")
        } catch {
            printError("LightsOut Plus does not answer.")
        }
        return 1
    }
    
    private static func sendStartingApp(_ arguments: [String]) throws -> CommandResult {
        do {
            return try CommandSocket.send(arguments)
        } catch CommandSocket.Failure.notRunning {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        }
        for _ in 1...50 {
            Thread.sleep(forTimeInterval: 0.2)
            do { return try CommandSocket.send(arguments) } catch CommandSocket.Failure.notRunning {}
        }
        throw CommandSocket.Failure.notRunning
    }
    
    private static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
