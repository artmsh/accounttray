import Foundation

/// Scans the local session logs of every agent CLI and rolls them into `UsageStatsSummary`.
///
/// The logs are large (~3 GB here) and append-only, so results are cached per file keyed by
/// `(size, mtime)`: a rescan only re-reads files that grew or appeared. Roots are injectable
/// so tests never touch the real `~/.claude` / `~/.codex` / `~/.gemini`.
public struct UsageStatsScanner: Sendable {
    public struct Roots: Sendable {
        public var claudeProjects: URL?
        public var codexSessions: URL?
        public var geminiTmp: URL?
        public var antigravityConversations: URL?

        public init(claudeProjects: URL?, codexSessions: URL?, geminiTmp: URL?,
                    antigravityConversations: URL? = nil) {
            self.claudeProjects = claudeProjects
            self.codexSessions = codexSessions
            self.geminiTmp = geminiTmp
            self.antigravityConversations = antigravityConversations
        }

        public static func standard(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> Roots {
            Roots(claudeProjects: home.appendingPathComponent(".claude/projects"),
                  codexSessions: home.appendingPathComponent(".codex/sessions"),
                  geminiTmp: home.appendingPathComponent(".gemini/tmp"),
                  antigravityConversations: home.appendingPathComponent(".gemini/antigravity-cli/conversations"))
        }
    }

    public struct Progress: Sendable, Equatable {
        public var scanned: Int
        public var total: Int
        public var reparsed: Int
    }

    public let roots: Roots
    public let cacheURL: URL?
    public let pricing: PricingTable

    public init(roots: Roots = .standard(), cacheURL: URL? = nil,
                pricing: PricingTable = PricingTable()) {
        self.roots = roots
        self.cacheURL = cacheURL
        self.pricing = pricing
    }

    // MARK: - Cache

    struct CacheEntry: Codable {
        var size: Int64
        var mtime: Double
        var session: SessionStat?   // nil ⇒ file parsed to nothing; don't re-read it
    }
    struct Cache: Codable {
        var version: Int = 2
        var entries: [String: CacheEntry] = [:]
    }

    static func loadCache(_ url: URL?) -> Cache {
        guard let url, let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Cache.self, from: data), c.version == 2
        else { return Cache() }
        return c
    }

    static func saveCache(_ cache: Cache, to url: URL?) {
        guard let url, let data = try? JSONEncoder().encode(cache) else { return }
        try? AtomicFile.write(data, to: url, mode: 0o644, directoryMode: 0o755, backup: false)
    }

    // MARK: - Scan

    /// The parsed sessions of one pass, before any range is applied.
    public struct Result: Sendable {
        public var sessions: [SessionStat]
        public var filesScanned: Int
        public var reparsedFiles: Int
        /// False when `isCancelled` stopped the pass early: `sessions` is then partial.
        public var completed: Bool
    }

    /// Full scan rolled up over every session (`UsageStatsRange.all`).
    public func scan(isCancelled: @Sendable () -> Bool = { false },
                     progress: (@Sendable (Progress) -> Void)? = nil) -> UsageStatsSummary {
        let r = scanSessions(isCancelled: isCancelled, progress: progress)
        return UsageStatsSummary.build(from: r.sessions, pricing: pricing,
                                       filesScanned: r.filesScanned, reparsedFiles: r.reparsedFiles)
    }

    /// Full scan. Runs synchronously; call it off the main actor.
    /// - Parameter progress: called as files are consumed (already off the main actor).
    public func scanSessions(isCancelled: @Sendable () -> Bool = { false },
                             progress: (@Sendable (Progress) -> Void)? = nil) -> Result {
        let files = discover()
        var cache = Self.loadCache(cacheURL)
        var next = Cache()
        var sessions: [SessionStat] = []
        var reparsed = 0
        var done = 0

        for file in files {
            if isCancelled() { break }
            let key = file.url.path
            let entry: CacheEntry
            if let hit = cache.entries[key], hit.size == file.size, hit.mtime == file.mtime {
                entry = hit
            } else {
                let parsed = try? file.kind.parse(file.url)
                entry = CacheEntry(size: file.size, mtime: file.mtime, session: parsed ?? nil)
                reparsed += 1
            }
            next.entries[key] = entry
            if let s = entry.session { sessions.append(s) }
            done += 1
            if done % 25 == 0 { progress?(Progress(scanned: done, total: files.count, reparsed: reparsed)) }
        }
        progress?(Progress(scanned: done, total: files.count, reparsed: reparsed))
        let completed = !isCancelled()
        if completed { Self.saveCache(next, to: cacheURL) }
        cache.entries.removeAll()

        return Result(sessions: sessions, filesScanned: done, reparsedFiles: reparsed,
                      completed: completed)
    }

    // MARK: - Discovery

    enum SourceKind: Sendable {
        case claude, codex, gemini, antigravity
        func parse(_ url: URL) throws -> SessionStat? {
            switch self {
            case .claude: return try ClaudeTranscriptParser.parse(fileURL: url)
            case .codex:  return try CodexRolloutParser.parse(fileURL: url)
            case .gemini: return try GeminiChatParser.parse(fileURL: url)
            case .antigravity: return try AntigravityDBParser.parse(fileURL: url)
            }
        }
    }

    struct DiscoveredFile: Sendable {
        var url: URL
        var kind: SourceKind
        var size: Int64
        var mtime: Double
    }

    func discover() -> [DiscoveredFile] {
        var out: [DiscoveredFile] = []
        out += jsonlFiles(under: roots.claudeProjects, kind: .claude)
        out += jsonlFiles(under: roots.codexSessions, kind: .codex)
        out += jsonlFiles(under: roots.geminiTmp, kind: .gemini)
        out += files(under: roots.antigravityConversations, extension: "db", kind: .antigravity)
        return out
    }

    private func files(under root: URL?, extension ext: String, kind: SourceKind) -> [DiscoveredFile] {
        guard let root else { return [] }
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]) else { return [] }
        return urls.compactMap { url in
            guard url.pathExtension == ext,
                  let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey,
                                                             .isRegularFileKey]),
                  v.isRegularFile == true else { return nil }
            return DiscoveredFile(url: url, kind: kind, size: Int64(v.fileSize ?? 0),
                                  mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
    }

    private func jsonlFiles(under root: URL?, kind: SourceKind) -> [DiscoveredFile] {
        guard let root else { return [] }
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root,
                                    includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey,
                                                                 .isRegularFileKey],
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var out: [DiscoveredFile] = []
        for case let url as URL in e {
            guard url.pathExtension == "jsonl" else { continue }
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey,
                                                            .isRegularFileKey]),
                  v.isRegularFile == true else { continue }
            out.append(DiscoveredFile(url: url, kind: kind,
                                      size: Int64(v.fileSize ?? 0),
                                      mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0))
        }
        return out
    }
}
