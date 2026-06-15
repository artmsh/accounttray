import Foundation

public enum AtomicFile {
    /// Atomic same-directory write with 0600 perms and a `.bak` of the prior content.
    public static func write(_ data: Data, to url: URL, mode: Int16 = 0o600, backup: Bool = true) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if backup, fm.fileExists(atPath: url.path) {
            let bak = url.appendingPathExtension("bak")
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tmp, options: .atomic)
        try fm.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: tmp.path)
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
    }
}
