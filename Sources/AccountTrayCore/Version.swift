import Foundation

public enum AccountTrayCore {
    /// The version string the app shows in its Settings pane, `v` prefix included.
    ///
    /// A versioned release and the rolling snapshots cut on top of it share the
    /// same `VERSION` integer — `CFBundleShortVersionString` alone therefore
    /// cannot tell them apart. Two more Info.plist keys do:
    ///
    /// - `CFBundleVersion`, the build id. `packaging/bundle.sh` stamps `VERSION`
    ///   into it for a release and `<VERSION>.<commit count>` (e.g. `5.96`) for a
    ///   snapshot. It is shown only when it says something the short version does
    ///   not, so a release stays a bare `v5`. It is the same number the snapshot
    ///   release is titled with, which is what makes a bug report matchable to a
    ///   download.
    /// - `ATSnapshotCommit`, the short sha a snapshot was built from (stamped when
    ///   `SNAPSHOT_COMMIT` is set). Released bundles omit the key entirely.
    ///
    ///     displayVersion(short: "5", build: "5")                              // "v5"
    ///     displayVersion(short: "5", build: "5.96", snapshotCommit: "2ed4ef6") // "v5 · build 5.96 (snapshot 2ed4ef6)"
    ///     displayVersion(short: nil)                                          // "dev" — run unbundled
    ///
    /// The `v` lives here rather than at the call site: prefixed there, an
    /// unbundled run read "vdev".
    public static func displayVersion(short: String?, build: String? = nil,
                                      snapshotCommit: String? = nil) -> String {
        let shortVersion = trimmed(short)
        var text = shortVersion.map { "v\($0)" } ?? "dev"
        if let build = trimmed(build), build != shortVersion {
            text += " · build \(build)"
        }
        if let commit = trimmed(snapshotCommit) {
            text += " (snapshot \(commit))"
        }
        return text
    }

    private static func trimmed(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
