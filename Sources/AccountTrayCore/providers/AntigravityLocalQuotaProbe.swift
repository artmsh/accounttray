import Foundation
import Darwin

/// Bounded fallback for plans that deny the remote quota-summary endpoint. A fresh `agy` child is
/// launched with a random CSRF token and a PTY, only its own listening ports are inspected, and it
/// is always terminated after the first parseable summary. No OAuth secret leaves agy's process.
final class AntigravityLocalQuotaProbe: @unchecked Sendable {
    private let binary: String?
    private let timeout: TimeInterval

    init(binary: String? = AntigravityLocalQuotaProbe.findBinary(), timeout: TimeInterval = 7) {
        self.binary = binary
        self.timeout = timeout
    }

    func fetch() async -> Data? {
        guard let binary else { return nil }
        return await Task.detached(priority: .utility) { [timeout] in
            Self.run(binary: binary, timeout: timeout)
        }.value
    }

    static func findBinary(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        var candidates: [String] = []
        if let explicit = environment["ANTIGRAVITY_CLI_PATH"], !explicit.isEmpty { candidates.append(explicit) }
        if let path = environment["PATH"] {
            candidates += path.split(separator: ":").map { String($0) + "/agy" }
        }
        candidates += ["/opt/homebrew/bin/agy", "/usr/local/bin/agy",
                       NSHomeDirectory() + "/.local/bin/agy"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func run(binary: String, timeout: TimeInterval) -> Data? {
        var master: Int32 = -1, slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else { return nil }
        let masterHandle = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        // Drain terminal rendering so a full PTY buffer cannot stall agy during startup.
        masterHandle.readabilityHandler = { handle in _ = handle.availableData }

        let csrf = UUID().uuidString
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--csrf_token", csrf]
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle
        do { try process.run() } catch {
            masterHandle.readabilityHandler = nil
            return nil
        }
        slaveHandle.closeFile()
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            masterHandle.readabilityHandler = nil
            masterHandle.closeFile()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            for port in listeningPorts(pid: process.processIdentifier) {
                if let data = summary(port: port, csrf: csrf),
                   GeminiQuotaParser.parseQuotaSummary(data) != nil { return data }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }

    private static func listeningPorts(pid: Int32) -> [Int] {
        guard let output = subprocess("/usr/sbin/lsof",
            ["-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:LISTEN", "-Fn"]) else { return [] }
        return String(decoding: output, as: UTF8.self).split(separator: "\n").compactMap { line in
            guard line.first == "n", let colon = line.lastIndex(of: ":") else { return nil }
            return Int(line[line.index(after: colon)...])
        }
    }

    private static func summary(port: Int, csrf: String) -> Data? {
        let url = "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary"
        return subprocess("/usr/bin/curl", ["-ksS", "--max-time", "2", "-X", "POST",
            "-H", "X-Codeium-Csrf-Token: \(csrf)", "-H", "Connect-Protocol-Version: 1",
            "-H", "Content-Type: application/json", "--data",
            #"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","ideVersion":"unknown","locale":"en"}}"#,
            url])
    }

    private static func subprocess(_ executable: String, _ arguments: [String]) -> Data? {
        let pipe = Pipe(), process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}
