//
//  CommandSocket.swift
//  LightsOut

import Foundation

/// Connects the `lightsout` command to the running app. The command is the same program started again,
/// so both can access the folder of the app, but other apps cannot.
enum CommandSocket {
    enum Failure: Error {
        case notRunning
        case noAnswer
    }
    
    static var defaultPath: String { NSHomeDirectory() + "/lightsout.sock" }
    
    fileprivate static let maximumSize = 64 * 1024
    
    static func send(_ arguments: [String], to path: String = defaultPath) throws -> CommandResult {
        guard let connection = open(path, connect) else { throw Failure.notRunning }
        defer { close(connection) }
        setTimeout(connection, seconds: 20)
        
        write(try JSONEncoder().encode(arguments), to: connection)
        // Tells the app that this was everything.
        shutdown(connection, SHUT_WR)
        guard let result = try? JSONDecoder().decode(CommandResult.self, from: read(from: connection)) else { throw Failure.noAnswer }
        return result
    }
    
    /// Returns nil if the path is too long, or if `action` fails.
    fileprivate static func open(
        _ path: String, _ action: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32
    ) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                action(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard status == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }
    
    fileprivate static func setTimeout(_ connection: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        // Otherwise the program is terminated if the other side is gone.
        var isOn: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &isOn, socklen_t(MemoryLayout<Int32>.size))
    }
    
    fileprivate static func read(from connection: Int32) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < maximumSize {
            let count = Darwin.read(connection, &buffer, buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
    
    fileprivate static func write(_ data: Data, to connection: Int32) {
        var rest = data[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Darwin.write(connection, $0.baseAddress, $0.count) }
            guard count > 0 else { return }
            rest = rest.dropFirst(count)
        }
    }
}

/// Receives the commands in the app.
class CommandServer {
    private let path: String
    private let source: DispatchSourceRead
    
    /// Returns nil if the commands cannot be received, for example because another copy of the app already does.
    /// - Parameter handler: called on the main thread.
    init?(path: String = CommandSocket.defaultPath, handler: @escaping ([String]) -> CommandResult) {
        if let other = CommandSocket.open(path, connect) {
            close(other)
            return nil
        }
        // Left behind by a crash.
        unlink(path)
        guard let listener = CommandSocket.open(path, bind) else { return nil }
        chmod(path, 0o600)
        guard listen(listener, 8) == 0 else {
            close(listener)
            return nil
        }
        
        self.path = path
        source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { return }
            DispatchQueue.global(qos: .userInitiated).async { Self.answer(connection, handler) }
        }
        source.setCancelHandler { close(listener) }
        source.resume()
    }
    
    deinit {
        source.cancel()
        unlink(path)
    }
    
    private static func answer(_ connection: Int32, _ handler: @escaping ([String]) -> CommandResult) {
        defer { close(connection) }
        CommandSocket.setTimeout(connection, seconds: 5)
        guard let arguments = try? JSONDecoder().decode([String].self, from: CommandSocket.read(from: connection)) else { return }
        let result = DispatchQueue.main.sync { handler(arguments) }
        if let data = try? JSONEncoder().encode(result) { CommandSocket.write(data, to: connection) }
    }
}
