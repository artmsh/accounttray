import Foundation

public enum OAuthBuilders {
    // --- Claude (manual-code PKCE) ---
    public static let claudeClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    static let claudeScopes = ["user:profile", "user:inference",
                               "user:sessions:claude_code", "user:mcp_servers", "user:file_upload"]
    static let claudeRedirect = "https://platform.claude.com/oauth/code/callback"

    public static func claudeAuthorize(challenge: String, state: String) -> URL {
        var c = URLComponents(string: "https://claude.com/cai/oauth/authorize")!
        c.queryItems = [
            .init(name: "code", value: "true"),
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: claudeClientID),
            .init(name: "redirect_uri", value: claudeRedirect),
            .init(name: "scope", value: claudeScopes.joined(separator: " ")),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        return c.url!
    }

    public static func claudeTokenExchange(code: String, verifier: String, state: String) -> HTTPRequest {
        let body: [String: Any] = ["grant_type": "authorization_code", "code": code,
            "redirect_uri": claudeRedirect, "client_id": claudeClientID,
            "code_verifier": verifier, "state": state]
        return HTTPRequest(method: "POST",
            url: URL(string: "https://platform.claude.com/v1/oauth/token")!,
            headers: ["Content-Type": "application/json", "anthropic-beta": "oauth-2025-04-20"],
            body: try? JSONSerialization.data(withJSONObject: body))
    }

    public static func claudeRefresh(refreshToken: String) -> HTTPRequest {
        let body: [String: Any] = ["grant_type": "refresh_token",
            "refresh_token": refreshToken, "client_id": claudeClientID]
        return HTTPRequest(method: "POST",
            url: URL(string: "https://platform.claude.com/v1/oauth/token")!,
            headers: ["Content-Type": "application/json", "anthropic-beta": "oauth-2025-04-20"],
            body: try? JSONSerialization.data(withJSONObject: body))
    }

    // --- Codex (loopback PKCE) ---
    public static let codexClientID = "app_EMoamEEZ73f0CkXaXp7hrann"

    public static func codexAuthorize(challenge: String, state: String, port: Int) -> URL {
        var c = URLComponents(string: "https://auth.openai.com/oauth/authorize")!
        c.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: codexClientID),
            .init(name: "redirect_uri", value: "http://localhost:\(port)/auth/callback"),
            .init(name: "scope", value: "openid profile email offline_access"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "id_token_add_organizations", value: "true"),
            .init(name: "codex_cli_simplified_flow", value: "true"),
        ]
        return c.url!
    }

    /// Live rate-limit status — same endpoint the Codex CLI's TUI status bar reads
    /// (`codex-rs/backend-client/src/client/rate_limit_resets.rs::rate_limit_status_url`,
    /// ChatGPT-API path style). A lightweight `GET`, not a `/responses` completion — costs no quota.
    public static func codexUsage(accessToken: String, accountId: String) -> HTTPRequest {
        HTTPRequest(method: "GET",
            url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
            headers: ["Authorization": "Bearer \(accessToken)",
                      "ChatGPT-Account-Id": accountId,
                      "User-Agent": "codex-cli"])
    }

    /// Banked usage-limit resets with their expiry dates. Read-only; redeeming (`…/consume`) is not
    /// something the app does.
    public static func codexResetCredits(accessToken: String, accountId: String) -> HTTPRequest {
        HTTPRequest(method: "GET",
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            headers: ["Authorization": "Bearer \(accessToken)",
                      "ChatGPT-Account-Id": accountId,
                      "User-Agent": "codex-cli"])
    }

    public static func codexRefresh(refreshToken: String) -> HTTPRequest {
        let form = "grant_type=refresh_token&client_id=\(codexClientID)&refresh_token=\(refreshToken)"
        return HTTPRequest(method: "POST",
            url: URL(string: "https://auth.openai.com/oauth/token")!,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(form.utf8))
    }

    // --- Gemini (loopback, NO PKCE — matches CLI) ---
    public static let geminiClientID = "681255809395-oo8ft2oprdrnp9e3aqf6av3hmdib135j.apps.googleusercontent.com"
    public static let geminiClientSecret = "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"
    static let geminiScopes = ["https://www.googleapis.com/auth/cloud-platform",
                               "https://www.googleapis.com/auth/userinfo.email",
                               "https://www.googleapis.com/auth/userinfo.profile"]

    public static func geminiAuthorize(port: Int, state: String) -> URL {
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: geminiClientID),
            .init(name: "redirect_uri", value: "http://localhost:\(port)/oauth2callback"),
            .init(name: "scope", value: geminiScopes.joined(separator: " ")),
            .init(name: "access_type", value: "offline"),
            .init(name: "state", value: state),
        ]
        return c.url!
    }

    public static func geminiTokenExchange(code: String, port: Int) -> HTTPRequest {
        let form = ["code=\(code)", "client_id=\(geminiClientID)",
                    "client_secret=\(geminiClientSecret)",
                    "redirect_uri=http://localhost:\(port)/oauth2callback",
                    "grant_type=authorization_code"].joined(separator: "&")
        return HTTPRequest(method: "POST",
            url: URL(string: "https://oauth2.googleapis.com/token")!,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(form.utf8))
    }
}
