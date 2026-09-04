import Foundation

public enum AtomicFile {
    /// Atomic same-directory write with 0600 perms and a `.bak` of the prior content.
    /// - Parameter directoryMode: applied only to directories this call creates. A default 0755
    ///   would leave a world-readable directory around a 0600 secret.
    public static func write(_ data: Data, to url: URL, mode: Int16 = 0o600,
                             directoryMode: Int16 = 0o700, backup: Bool = true) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: NSNumber(value: directoryMode)])
        if backup, fm.fileExists(atPath: url.path) {
            let bak = url.appendingPathExtension("bak")
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tmp, options: .atomic)
        try fm.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: tmp.path)
        if fm.fileExists(atPath: url.path) {
            // Without `.usingNewMetadataOnly` the replacement inherits the *original* file's
            // metadata, so a pre-existing 0644 file would keep 0644 for the new secret contents.
            _ = try fm.replaceItemAt(url, withItemAt: tmp, options: [.usingNewMetadataOnly])
        } else {
            try fm.moveItem(at: tmp, to: url)
        }
        // replaceItemAt may hand back a different inode than `tmp`; re-assert the mode on the
        // final path so the invariant holds regardless of which branch ran.
        try fm.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: url.path)
    }
}
