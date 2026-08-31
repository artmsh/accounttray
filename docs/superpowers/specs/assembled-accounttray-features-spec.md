# AccountTray Features — Spec

## Goal
Native macOS menu-bar app that displays quota/balance across four AI-coding providers (Claude, Codex, Gemini, DeepSeek) per configured account, marks the active account, and switches the active account for Claude and Codex.

## Inputs
- `~/.config/account-tray/config.json` — list of `{provider, email, label?, gcpProject?, baseUrl?}` entries + `refreshIntervalSec` (default 300).
- macOS Keychain — app pool (`dev.corevector.accounttray`) storing per-account `Credential` blobs; Claude native item (`service="Claude Code-credentials"`, `account=NSUserName()`); Codex native file `~/.codex/auth.json`; Gemini `~/.gemini/oauth_creds.json`.
- `~/.codex/logs_2.sqlite` — Codex usage snapshots (primary; no quota burn).
- User: OAuth flows (browser + code paste / loopback callback / API-key paste), account add/remove via Settings, explicit switch tap.

## Outputs
- Menu-bar icon + popover showing one card per configured account (see Behaviour).
- App credential pool updates (Keychain) on login / token refresh.

## Constraints
- macOS 13+ deployment target; Swift 6; SwiftPM binary wrapped into `.app`.
- `LSUIElement=true`; no Dock icon; non-sandboxed; ad-hoc signed (`codesign -s -`).
- No runtime dependency on provider CLIs, `clz`, or Vaultwarden.
- Pool item format: `kSecAttrAccount = "<provider>:<email>"`.
- Refresh timer: `refreshIntervalSec`; also refresh on menu open.
- Concurrent fetch: `TaskGroup`; one account failure must not block others.

## Behaviour

### Menu-bar display
Each account renders a card showing only the fields its provider actually has (no forced uniform layout):
- **Claude / Codex** (windowed): 5h and 7d usage windows (`usedPercent`, `resetsAt`). Claude also shows `seven_day_sonnet`, `seven_day_opus`, and rotating codename keys (parse known names, ignore null/unknown). Codex windows from most-recent SQLite snapshot row.
- **Claude** extras: `extra_usage` block (`isEnabled`, `usedCredits`, `monthlyLimit`, `currency`); plan derived from `has_claude_max`/`has_claude_pro`/`rate_limit_tier`/`subscription_status`; next-billing date from `subscription_created_at` (month-roll).
- **Codex** extras: `credits` from snapshot; plan from `chatgpt_plan_type` (JWT); identity via `tokens.account_id`.
- **Gemini** (rolling buckets): per-model `remainingFraction` + `resetTime`; tier from `currentTier.id ∈ {free-tier, legacy-tier, standard-tier}`. `remainingAmount` omitted at 100% — treat as absent.
- **DeepSeek** (balance): `total_balance`, `granted_balance`, `topped_up_balance` per currency (JSON strings → `Decimal(string:)`). No usage/rate-limit endpoint; balance only.
- Active marker (●) on the account whose identity matches the provider's native location: Claude (`account.email`/`account.uuid` from `/api/oauth/profile`), Codex (`tokens.account_id` from `auth.json` JWT — don't re-derive from refreshed access_token), Gemini (`id_token` email from `oauth_creds.json`), DeepSeek (no active concept).
- Stale/error badge on failed fetch; last-good value retained.

### Account switch (Claude + Codex only)
User taps **Switch** on a card.
- **Claude**: `SecItemCopyMatching` the native keychain item → replace only `.claudeAiOauth` (preserve `.mcpOAuth` and all unknown siblings) → `SecItemUpdate`. Never `delete`+`add`.
- **Codex**: write temp file in `~/.codex/` → `fchmod 0600` before rename → `FileManager.replaceItemAt` (atomic, same device). Preserve `OPENAI_API_KEY: null`; carry `last_refresh` verbatim (not `now`). Back up prior content as `auth.json.bak`.
- Both: soft warning if consuming CLI may be running (detected by a today-dated `mdat`); don't hard-block.
- Immediate refresh after switch.

### OAuth login / credential capture
Three strategies (all use `NSWorkspace.shared.open` + `URLSession` token exchange):
1. **Manual-code PKCE** (Claude): open browser → user pastes `code#state` from callback page. Accept `code#state` (split on `#`, verify `state`) or bare `code`. Token exchange: POST `https://platform.claude.com/v1/oauth/token`, header `anthropic-beta: oauth-2025-04-20`. Refresh only within ~60s of expiry (rate-limited endpoint).
2. **Loopback PKCE** (Codex, fixed port 1455 — matches the client's redirect_uri allow-list, path `/auth/callback`; Gemini, any ephemeral port, path `/oauth2callback`): raw BSD socket on `127.0.0.1` (`NWListener` needs a network entitlement SwiftPM test builds don't have — see `LoopbackServer`). Codex uses PKCE S256; Gemini omits PKCE (matches CLI).
3. **API-key paste** (DeepSeek): sheet input, validated by `/user/balance` probe.

PKCE: `code_verifier = hex(32 bytes)`, `code_challenge = base64url(SHA256(verifier))` via CryptoKit; `state = hex(16 bytes)`.

Stored in app pool as: `ClaudeCred {accessToken, refreshToken, expiresAt(ms), scopes, subscriptionType, rateLimitTier}`, `CodexCred {accessToken, accountId, idToken, refreshToken, lastRefresh}`, `GeminiCred {accessToken, refreshToken, idToken, expiryDate(ms), scope, tokenType}`, DeepSeek: raw API key string.

### Token auto-refresh
Runs lazily before a fetch when stored token is within skew of expiry. Claude: see above rate-limit constraint. Codex: POST `https://auth.openai.com/oauth/token` form-urlencoded (`grant_type=refresh_token, client_id=app_EMoamEEZ73f0CkXaXp7hrann`). Gemini: POST `https://oauth2.googleapis.com/token` (requires `client_secret = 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`).

### Settings / account management
Settings window: add account (triggers provider `authenticate`), remove account (removes from config + pool). `gcpProject` optional field (Gemini quota call). `label` optional display override.

### Launch-at-login
`SMAppService.mainApp.register()` — best-effort under ad-hoc signing; may fail with `SMAppServiceErrorDomain Code=1`. Expose toggle that deep-links to System Settings (`openSystemSettingsLoginItems()`).

## Error handling
- Expired token + refresh token present → silent refresh → re-fetch; failure → **Re-login** CTA.
- Gemini `403` from `retrieveUserQuota` → "quota unavailable for this account" (not auth error).
- Missing Gemini project id → omit quota call, show tier only.
- Claude keychain `errSecAuthFailed` → "click to authorize keychain access" (distinct from `errSecItemNotFound` / not-configured).
- DeepSeek `401` → "Re-enter key".
- Codex SQLite log scrape empty (current CLI versions no longer log the raw rate-limit response body) → automatic fallback to a live `GET https://chatgpt.com/backend-api/wham/usage` (the same status endpoint the Codex TUI reads; costs no quota, unlike a `/responses` call).

## Out of scope
- Switching the active Gemini or DeepSeek account (display-only).
- Cross-machine credential sync (local Keychain only).
- Usage history, charts, threshold alerts/notifications.
- Notarized / Developer-ID distribution; reliable launch-at-login (requires stable cert).
- ~~Optional Gemini `serviceusage` static-limit panel (gated on `gcpProject`)~~ — implemented, config.json only.
- Google One storage view — deferred, needs a `drive.readonly` scope bump (see 2026-06-14 design doc §14).
