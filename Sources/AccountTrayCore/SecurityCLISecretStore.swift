import Foundation

/// Keychain access for items *other tools* own (`Claude Code-credentials`, agy's `gemini`),
/// done through `/usr/bin/security` — the same tool those owners write them with (#28).
///
/// Why not `SecItem*`: both owners save with `security add-generic-password -U`, which resets the
/// item's partition list to `apple-tool:`. An "Always Allow" granted to AccountTray adds its
/// `teamid:` partition, and the owner's next token save (hourly for agy's Google token) wipes it
/// again, so every read after a rotation prompted for the login password. `/usr/bin/security` is
/// on the item's ACL and inside `apple-tool:` after every owner save, so it never prompts.
///
/// Secrets stay out of argv (visible to `ps`) where `security` allows it: reads come back on
/// stdout, writes go to `security -i` on stdin, hex-encoded (`-X`) exactly as go-keyring does.
/// The exception is a write whose command line is longer than `security -i` reads in one line
/// (`interactiveLineLimit`). There, `security` runs the first 4 KB as a write of a truncated value and
/// then fails on the rest, which corrupted Claude Code's item and failed every Claude "Use" once its
/// `mcpOAuth` grants pushed the blob past ~2 KB (dk 986). Such a write goes in argv, which is
/// exactly what Claude Code does for the same item.
public struct SecurityCLISecretStore: SecretStore {
    /// Runs `/usr/bin/security` with `args`, feeding `stdin`; returns exit status and stdout.
    public typealias Runner = @Sendable (_ args: [String], _ stdin: Data?) -> (status: Int32, stdout: Data)

    /// `security`'s exit status for errSecItemNotFound.
    static let notFound: Int32 = 44
    /// The longest line `security -i` reads, newline included: it reads 4096-byte lines, and one
    /// that does not fit is split into separate commands. Measured on macOS 27: a 4094-character
    /// command works, and a 4096-character command fails after storing a truncated value.
    static let interactiveLineLimit = 4095
    let run: Runner

    public init(run: @escaping Runner = SecurityCLISecretStore.process) { self.run = run }

    public func get(service: String, account: String) -> Data? {
        let r = run(["find-generic-password", "-s", service, "-a", account, "-w"], nil)
        guard r.status == 0 else { return nil }
        var out = r.stdout
        if out.last == UInt8(ascii: "\n") { out.removeLast() }
        return Self.decodeHexIfBinary(out)
    }

    public func set(_ data: Data, service: String, account: String) throws {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let line = "add-generic-password -U -s \(Self.quote(service)) -a \(Self.quote(account)) -X \(hex)\n"
        let r = line.utf8.count <= Self.interactiveLineLimit
            ? run(["-i"], Data(line.utf8))
            : run(["add-generic-password", "-U", "-s", service, "-a", account, "-X", hex], nil)
        guard r.status == 0 else { throw KeychainError.status(r.status) }
    }

    public func delete(service: String, account: String) throws {
        let r = run(["delete-generic-password", "-s", service, "-a", account], nil)
        guard r.status == 0 || r.status == Self.notFound else { throw KeychainError.status(r.status) }
    }

    /// `-w` prints a printable secret as-is and anything else as bare lowercase hex. The owners'
    /// payloads are JSON or `go-keyring-base64:…`, never pure hex, so hex output means binary.
    static func decodeHexIfBinary(_ out: Data) -> Data {
        guard !out.isEmpty, out.count % 2 == 0,
              out.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }) else { return out }
        var bytes = Data(capacity: out.count / 2)
        var i = out.startIndex
        while i < out.endIndex {
            let s = String(decoding: out[i..<out.index(i, offsetBy: 2)], as: UTF8.self)
            bytes.append(UInt8(s, radix: 16)!)
            i = out.index(i, offsetBy: 2)
        }
        return bytes
    }

    /// `security -i` splits on whitespace and honours double quotes with backslash escapes.
    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// The real runner. A hung `security` (e.g. a locked keychain waiting on a dialog) is killed
    /// after `timeout` rather than stalling a refresh.
    public static let process: Runner = { args, stdin in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = args
        let outPipe = Pipe(), inPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = stdin == nil ? FileHandle.nullDevice : inPipe
        do { try p.run() } catch { return (-1, Data()) }
        if let stdin {
            inPipe.fileHandleForWriting.write(stdin)
            try? inPipe.fileHandleForWriting.close()
        }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timer)
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        return (p.terminationStatus, out)
    }
}
