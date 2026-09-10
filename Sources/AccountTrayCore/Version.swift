import Foundation

public enum AccountTrayCore {
    public static let version = "0.1.0"

    /// The version string the app shows in its Settings pane.
    ///
    /// A versioned release and the rolling snapshots cut on top of it share the
    /// same `VERSION` integer — `CFBundleShortVersionString` alone therefore
    /// cannot tell them apart. Snapshot bundles carry one extra Info.plist key,
    /// `ATSnapshotCommit` (the short sha the build came from, stamped by
    /// `packaging/bundle.sh` when `SNAPSHOT_COMMIT` is set); released bundles
    /// omit the key entirely.
    ///
    ///     displayVersion(short: "4")                              // "4"
    ///     displayVersion(short: "4", snapshotCommit: "2ed4ef6")   // "4 (snapshot 2ed4ef6)"
    ///     displayVersion(short: nil)                              // "dev" — run unbundled
    ///
    /// `CFBundleVersion` is deliberately *not* shown: macOS requires it to be a
    /// period-separated list of integers, so a snapshot's build id is
    /// `<VERSION>.<commit count>` (e.g. `4.318`) — monotonic, but not readable.
    public static func displayVersion(short: String?, snapshotCommit: String? = nil) -> String {
        let name = trimmed(short) ?? "dev"
        guard let commit = trimmed(snapshotCommit) else { return name }
        return "\(name) (snapshot \(commit))"
    }

    private static func trimmed(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
