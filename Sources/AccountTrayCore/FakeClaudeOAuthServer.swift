import Foundation

/// Test double for the three Claude endpoints AccountTray calls — token refresh, usage, profile —
/// that keeps the grant state a URL-keyed stub cannot: which refresh token is current, which were
/// spent, and which account each access token belongs to.
///
/// Deliberately stricter than the real server is known to be. A refresh token is single-use, and
/// presenting a spent one revokes the whole grant, as OAuth 2.1 reuse detection prescribes. That is
/// the failure that turns one stale exchange by AccountTray into Claude Code being logged out, so a
/// test run against this fake fails where the real server might only sometimes.
///
/// `@unchecked Sendable` for the same reason as `StubHTTPClient`: all state is behind `lock`.
public final class FakeClaudeOAuthServer: HTTPClient, @unchecked Sendable {
    public static let tokenURL = "https://platform.claude.com/v1/oauth/token"
    public static let usageURL = "https://api.anthropic.com/api/oauth/usage"
    public static let profileURL = "https://api.anthropic.com/api/oauth/profile"

    private struct Grant {
        let email: String
        var refreshToken: String
        var accessTokens: Set<String>
        var spentRefreshTokens: Set<String> = []
        var revoked = false
    }

    private let lock = NSLock()
    private var grants: [Grant] = []
    private var counter = 0
    private var _exchanges: [String] = []
    private var _reuses: [String] = []

    public let accessTokenLifetimeSec: Int64
    public init(accessTokenLifetimeSec: Int64 = 28_800) { self.accessTokenLifetimeSec = accessTokenLifetimeSec }

    /// Every refresh token presented to the token endpoint, in order.
    public var exchanges: [String] { lock.withLock { _exchanges } }
    /// Spent refresh tokens that were presented again — each one revoked its grant.
    public var reuses: [String] { lock.withLock { _reuses } }

    /// A fresh grant, as a browser login would create. `expiresAt` is what the client believes;
    /// pass a past value to model a copy whose access token has aged out.
    public func login(email: String, expiresAt: Int64? = nil,
                      subscriptionType: String? = "max", rateLimitTier: String? = "default_claude_max_5x") -> ClaudeCred {
        lock.withLock {
            let at = nextToken("at"), rt = nextToken("rt")
            grants.append(Grant(email: email, refreshToken: rt, accessTokens: [at]))
            return ClaudeCred(accessToken: at, refreshToken: rt,
                              expiresAt: expiresAt ?? Self.nowMs() + accessTokenLifetimeSec * 1000,
                              scopes: ["user:inference", "user:profile"],
                              subscriptionType: subscriptionType, rateLimitTier: rateLimitTier)
        }
    }

    /// Whether `refreshToken` is the current, unrevoked refresh token of some grant — i.e. whether
    /// a client holding it can still refresh.
    public func isLive(refreshToken: String?) -> Bool {
        guard let refreshToken else { return false }
        return lock.withLock { grants.contains { !$0.revoked && $0.refreshToken == refreshToken } }
    }

    /// Rotates a grant the way another client (Claude Code) would, without going through `send`.
    public func rotateOutOfBand(_ cred: ClaudeCred) -> ClaudeCred? {
        lock.withLock {
            guard let rt = cred.refreshToken, let (at, newRT) = rotateLocked(rt) else { return nil }
            var next = cred
            next.accessToken = at; next.refreshToken = newRT
            next.expiresAt = Self.nowMs() + accessTokenLifetimeSec * 1000
            return next
        }
    }

    public func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        switch req.url.absoluteString {
        case Self.tokenURL:
            guard let body = req.body,
                  let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  o["grant_type"] as? String == "refresh_token",
                  let rt = o["refresh_token"] as? String else { return (Data(), 400) }
            let rotated: (String, String)? = lock.withLock {
                _exchanges.append(rt)
                return rotateLocked(rt)
            }
            guard let (at, newRT) = rotated else {
                return (Data(#"{"error":"invalid_grant"}"#.utf8), 400)
            }
            let json: [String: Any] = ["access_token": at, "refresh_token": newRT,
                                       "expires_in": accessTokenLifetimeSec, "scope": "user:inference user:profile"]
            return (try JSONSerialization.data(withJSONObject: json), 200)
        case Self.usageURL:
            guard owner(of: req) != nil else { return (Data(), 401) }
            return (Data(#"{"five_hour":{"utilization":37.0,"resets_at":"2026-06-14T19:49:59+00:00"},"seven_day":{"utilization":12.5,"resets_at":"2026-06-20T00:00:00+00:00"}}"#.utf8), 200)
        case Self.profileURL:
            guard let email = owner(of: req) else { return (Data(), 401) }
            return (Data(#"{"account":{"email":"\#(email)","has_claude_max":true}}"#.utf8), 200)
        default:
            return (Data(), 404)
        }
    }

    private func owner(of req: HTTPRequest) -> String? {
        let bearer = (req.headers["Authorization"] ?? "").replacingOccurrences(of: "Bearer ", with: "")
        return lock.withLock { grants.first { !$0.revoked && $0.accessTokens.contains(bearer) }?.email }
    }

    /// Caller holds `lock`.
    private func rotateLocked(_ rt: String) -> (accessToken: String, refreshToken: String)? {
        if let i = grants.firstIndex(where: { $0.refreshToken == rt }), !grants[i].revoked {
            let at = nextToken("at"), newRT = nextToken("rt")
            grants[i].spentRefreshTokens.insert(rt)
            grants[i].refreshToken = newRT
            grants[i].accessTokens.insert(at)
            return (at, newRT)
        }
        if let i = grants.firstIndex(where: { $0.spentRefreshTokens.contains(rt) }) {
            _reuses.append(rt)
            grants[i].revoked = true
        }
        return nil
    }

    private func nextToken(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)-\(counter)"
    }

    private static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
