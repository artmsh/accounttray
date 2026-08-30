# AccountTray — Design

**Date:** 2026-06-14
**Status:** Implemented (see `docs/superpowers/specs/assembled-accounttray-features-spec.md` for the shipped feature spec; quota notifications extend this design per `docs/superpowers/specs/2026-06-28-smart-quota-notifications-design.md`)
**Author:** Artem (+ Claude)

A native macOS menu-bar app that manages multiple accounts across four AI-coding providers — Claude Code (Anthropic), Codex (ChatGPT/OpenAI), Google Gemini, and DeepSeek. For each configured `provider + email` account it can: run a user-assisted OAuth login (where the provider supports it), display plan + quota usage + reset timings + extra usage, show which account is currently active, and switch the active account (Claude + Codex).

All API endpoints, payload shapes, file schemas, and Swift APIs below were verified live on this machine on 2026-06-14 (research log: workflow `wf_91f6df87-de8`).

---

## 1. Problem

Four CLIs, four credential stores, four ways to read quota, and no single place to see "which account is active, how much of my 5h/weekly limit is left, and when does it reset." Switching the active Claude or Codex account today means hand-editing a keychain item / `auth.json`. `ml.clj` solves this for Claude only, as a CLI. AccountTray unifies all four behind one always-visible menu-bar item.

## 2. Goals / Non-goals

**Goals**
- One menu-bar item; per-provider, per-account cards showing plan, quota windows + resets, extra usage / balance, and an active-account marker.
- User-assisted OAuth login per provider where supported; store the minted credential in the app's own credential pool.
- Switch the active account for **Claude** and **Codex** by writing each tool's native location safely.
- Self-contained: no dependency on `clz`, `cb`/Vaultwarden, or the provider CLIs at runtime (it *reads* their native files, but doesn't shell out to them).

**Non-goals (v1)**
- Switching the active **Gemini** or **DeepSeek** account. Both are display-only. (Gemini switch is mechanically feasible — see §6.3 — but out of v1 scope.)
- Cross-machine credential sync. The pool is local macOS Keychain.
- Editing/usage history, charts, notifications/alerts on threshold. Display + switch only.
- Notarized distribution. v1 is a locally-built, ad-hoc-signed personal tool (see §11).

## 3. Capability matrix (the shape of the heterogeneity)

| | Claude | Codex | Gemini | DeepSeek |
|---|---|---|---|---|
| Login | OAuth PKCE, **manual-code** | OAuth PKCE, **loopback** | OAuth, **loopback** (no PKCE) | **API-key paste** |
| Quota model | 5h + 7d windows (`utilization` %, `resets_at`) | 5h + 7d windows (`used_percent`, `reset_at`) | per-model rolling buckets (`remainingFraction`, `resetTime`) | account **balance** (money) |
| Plan / tier | derived from profile flags | `chatgpt_plan_type` (JWT) | `currentTier.id` | — |
| Extra usage | `extra_usage` object | `credits` in snapshot | — | granted vs topped-up balance |
| Active marker | `/oauth/profile` email/uuid | `tokens.account_id` (JWT) | `id_token` email | — (no active concept) |
| **Switch** | ✅ keychain merge-write | ✅ `auth.json` overwrite | ❌ display-only | ❌ display-only |

The UI renders only the fields a provider actually has; cards are not forced into a uniform shape.

## 4. Architecture

Menu-bar-only agent app. SwiftUI `MenuBarExtra` scene (`.menuBarExtraStyle(.window)` for the rich account list), `LSUIElement=1` (no Dock icon), non-sandboxed, ad-hoc dev-signed. Single Swift 6 binary, deployment target `.macOS(.v13)`. Built with SwiftPM, then wrapped into `AccountTray.app` (mandatory — see §11).

```
AccountTray.app
├── MenuBarExtra scene ── MenuView (SwiftUI) ── StatusModel (ObservableObject)
│                                                  │  timer + on-open refresh,
│                                                  │  parallel fetch via TaskGroup
│   Provider protocol (the seam)                   │
│   ├── ClaudeProvider     ┐                       │
│   ├── CodexProvider      │ each: authenticate /  │
│   ├── GeminiProvider     │ fetchUsage /          │
│   └── DeepSeekProvider   ┘ currentActiveEmail /  │
│                            activate              │
│   Support services
│   ├── KeychainStore        (app credential pool)
│   ├── ActiveAccountWriter  (atomic write to native locations)
│   ├── OAuthCoordinator     (loopback / manual-code / api-key strategies)
│   ├── JWT                  (native base64url decode)
│   └── Config               (~/.config/account-tray/config.json)
```

### 4.1 `Provider` protocol

```swift
enum ProviderID { case claude, codex, gemini, deepseek }
enum QuotaModel { case windowed     // Claude, Codex (5h/7d)
                  case rollingBuckets // Gemini (per-model)
                  case balance }      // DeepSeek

protocol Provider {
    var id: ProviderID { get }
    var quotaModel: QuotaModel { get }
    var supportsOAuth: Bool { get }
    var supportsSwitch: Bool { get }
    func authenticate(_ a: Account) async throws -> Credential
    func fetchUsage(_ c: Credential) async throws -> UsageReport
    func currentActiveEmail() -> String?            // reads native location
    func activate(_ a: Account, _ c: Credential) throws  // Claude/Codex only
}
```

`UsageReport` is a presence-optional struct — `plan: String?`, `windows: [Window]`, `buckets: [Bucket]`, `extra: ExtraUsage?`, `balance: [BalanceLine]`, `nextBilling: Date?`. A card renders the non-empty members. `Window = (label, usedPercent: Double, resetsAt: Date)`. `Bucket = (model, remainingFraction: Double?, resetsAt: Date?, tokenType)`.

### 4.2 Data flow

`Config.accounts` → `KeychainStore.credential(for:)` → `Provider.fetchUsage` (all accounts concurrently in a `TaskGroup`; one failure is isolated to its card) → `UsageReport` → `MenuView`. Active marker: each provider's `currentActiveEmail()` reads its native location every refresh and the matching row gets `●`. Switch: user taps **Switch** → `ActiveAccountWriter` → immediate refresh.

Refresh on menu-open + a background timer (`refreshIntervalSec`, default 300). Token auto-refresh (Claude/Codex/Gemini) runs lazily before a fetch when the stored token is within its skew of expiry; on failure the card shows a **Re-login** CTA.

## 5. Credential store & config

### 5.1 App credential pool — `KeychainStore`

The pool lives in the app's own macOS Keychain (chosen explicitly over Vaultwarden for self-containment). One generic-password item per account:

- `kSecClass = kSecClassGenericPassword`
- `kSecAttrService = "dev.corevector.accounttray"`
- `kSecAttrAccount = "<provider>:<email>"`  (e.g. `claude:artm.ua@gmail.com`)
- `kSecValueData = ` JSON `Credential` blob (provider-specific; see §6)

CRUD via `SecItemAdd` / `SecItemCopyMatching` / `SecItemUpdate` / `SecItemDelete`. No entitlement needed (non-sandboxed, no `kSecAttrAccessControl`). For Claude the pool stores **only** the `claudeAiOauth` sub-object, never `mcpOAuth` (§6.1).

### 5.2 `Config` — `~/.config/account-tray/config.json`

Non-secret. Lists managed accounts and per-provider settings:

```json
{
  "refreshIntervalSec": 300,
  "accounts": [
    { "provider": "claude",   "email": "artm.ua@gmail.com", "label": "personal" },
    { "provider": "codex",    "email": "artm.ua@gmail.com" },
    { "provider": "gemini",   "email": "artm.ua@gmail.com", "gcpProject": null },
    { "provider": "deepseek", "email": "work", "baseUrl": "https://api.deepseek.com" }
  ]
}
```

Editable via a Settings window + an "Add account" flow (which triggers the provider's `authenticate`). `gcpProject` is optional and only used by the secondary Gemini serviceusage view (§6.3).

## 6. Per-provider detail

### 6.1 Claude (Anthropic)

**OAuth (manual-code PKCE).** `client_id = 9d1c250a-e61b-44d9-88ed-5944d1962f5e`.
- Authorize (browser): `https://claude.com/cai/oauth/authorize` — **307-redirects** to `https://claude.ai/oauth/authorize`; the system browser follows it. Params: `code=true, response_type=code, client_id, redirect_uri, scope, state, code_challenge, code_challenge_method=S256`. Scopes: `user:profile user:inference user:sessions:claude_code user:mcp_servers user:file_upload` (the `user:profile` scope is required for `/usage` + `/profile`).
- The callback page (`https://platform.claude.com/oauth/code/callback`) shows a code in `code#state` form. The app shows a sheet; user pastes it. Accept both `code#state` (split on `#`, verify `state`) and a bare `code`.
- Token exchange/refresh (POST `https://platform.claude.com/v1/oauth/token`, header `anthropic-beta: oauth-2025-04-20`): exchange body `{grant_type:"authorization_code", code, redirect_uri, client_id, code_verifier, state}`; refresh body `{grant_type:"refresh_token", refresh_token, client_id}`. Response `{access_token, refresh_token, expires_in, token_type, scope}`. **Refresh only within ~60s of expiry — the endpoint is rate-limited.**

**Usage.** GET `https://api.anthropic.com/api/oauth/usage`, `Authorization: Bearer`, `anthropic-beta: oauth-2025-04-20`. Per-window fields: `utilization` (float 0–100) + `resets_at` (absolute ISO-8601 with offset). Windows: `five_hour`, `seven_day`, `seven_day_sonnet`, `seven_day_opus` (may be null), plus rotating codename keys (`seven_day_cowork`, `tangelo`, …) — **parse by known name, ignore unknown/null keys.** `extra_usage: {is_enabled, monthly_limit, used_credits, utilization, currency, disabled_reason}`.

**Plan + billing.** GET `…/api/oauth/profile`. No `plan` field — derive from `account.has_claude_max` / `account.has_claude_pro` + `organization.rate_limit_tier` / `organization.subscription_status`. Next-billing day computed from `organization.subscription_created_at` (month-roll logic from `ml.clj:238`). Identity for active marker: `account.email` + `account.uuid` (the keychain blob has no identity field).

**Switch — CRITICAL read-merge-write.** The native item is keychain generic-password `service="Claude Code-credentials"`, `account = NSUserName()`. Its value is JSON with **two** top-level siblings: `claudeAiOauth` and `mcpOAuth` (~19KB, ~30 MCP server OAuth tokens). Switch must: `SecItemCopyMatching` the current blob → replace **only** `.claudeAiOauth` → `SecItemUpdate`. Never overwrite the whole item (wipes all MCP auth). Inner blob keys: `accessToken, refreshToken, expiresAt (13-digit ms epoch), scopes, subscriptionType, rateLimitTier` — carry `rateLimitTier` through. Reading the item (created by Anthropic's signed binary) from a dev-signed app may raise an auth prompt or `errSecAuthFailed (-25293)`; handle distinctly from `errSecItemNotFound`.

### 6.2 Codex (ChatGPT/OpenAI)

**Native file.** `~/.codex/auth.json`, mode `0600`:
```json
{ "OPENAI_API_KEY": null, "auth_mode": "chatgpt", "last_refresh": "<RFC3339>",
  "tokens": { "access_token": "...", "account_id": "...", "id_token": "...", "refresh_token": "..." } }
```
Switch = overwrite the whole file with these keys (atomic, see §7). In chatgpt mode keep `OPENAI_API_KEY` as JSON `null` (present, not omitted). **Carry `last_refresh` verbatim** from the stored account — it equals the id_token `iat` (mint time, bookkeeping), not a refresh trigger; stamping `now` would falsely assert fresh tokens.

**Plan + identity (no network).** Decode `tokens.id_token` (JWT). `email` is top-level; plan/subscription are nested under the claim `"https://api.openai.com/auth"` → `chatgpt_plan_type`, `chatgpt_account_id`, `chatgpt_subscription_active_until/_start`. `tokens.account_id` is directly available and equals `chatgpt_account_id` — use it for the active marker (don't re-derive from a possibly-refreshed token; refreshed access_tokens can drop `chatgpt_account_id`). Session validity = `access_token` exp (~10 days), not the 1h `id_token` exp.

**Usage — read local SQLite snapshot (primary), no quota burn.** There is no clean usage GET; the Codex CLI receives `rate_limits` piggybacked on its `POST https://chatgpt.com/backend-api/codex/responses` stream and **persists snapshots** to `~/.codex/logs_2.sqlite` (889 rows observed, stamped `codex_api::endpoint::responses`). AccountTray reads the **most recent** snapshot row from that DB for the active Codex account — zero network, zero quota. Snapshot shape: `rate_limits: {allowed, limit_reached, primary:{used_percent, window_minutes (~300=5h), reset_after_seconds, reset_at (unix epoch)}, secondary:{… window_minutes ~10080=7d}}` + `plan_type`, `credits`. Reset wall-clock = `Date(timeIntervalSince1970: reset_at)`; fall back to `now + reset_after_seconds`. `used_percent` may be an integer — decode tolerant of Int/Double. *Fallback if the DB schema is unavailable/changed:* a single minimal `responses` request (with `chatgpt-account-id` header) — but this consumes quota and may return null `rate_limits` in non-interactive mode, so it is opt-in, not default.

**OAuth refresh / login.** Refresh: POST `https://auth.openai.com/oauth/token`, `application/x-www-form-urlencoded`, `grant_type=refresh_token, client_id=app_EMoamEEZ73f0CkXaXp7hrann, refresh_token`. Login: loopback PKCE at `https://auth.openai.com/oauth/authorize` (callback `http://localhost:1455`, extra params `id_token_add_organizations=true, codex_cli_simplified_flow=true, originator`). Outgoing account header is lowercase `chatgpt-account-id`. Persist `tokens.account_id` independently.

### 6.3 Gemini (Google) — display-only

**OAuth (loopback, no PKCE — matches the CLI).** Public desktop client: `client_id = 681255809395-oo8ft2oprdrnp9e3aqf6av3hmdib135j.apps.googleusercontent.com`, **`client_secret = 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`** (required on token exchange even though public). Authorize `https://accounts.google.com/o/oauth2/v2/auth`, params `response_type=code, redirect_uri=http://localhost:<port>/oauth2callback, scope="cloud-platform userinfo.email userinfo.profile", access_type=offline, state` (no `code_challenge`, no `prompt`). Token/refresh: POST `https://oauth2.googleapis.com/token` (form-urlencoded, `client_id`+`client_secret`). Creds shape matches `~/.gemini/oauth_creds.json` `{access_token, refresh_token, id_token, expiry_date(ms), scope, token_type}`. Identity from `id_token` (`email`). *Note: PKCE on loopback is acceptable to Google but diverges from the CLI; v1 omits it to match.*

**Plan/tier.** POST `https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist`, `Authorization: Bearer <oauth access_token>`, body `{metadata:{ideType:"IDE_UNSPECIFIED", pluginType:"GEMINI"}, cloudaicompanionProject?}` → `currentTier.id ∈ {free-tier, legacy-tier, standard-tier}` and `cloudaicompanionProject` (the project id for the next call).

**Quota (rolling window — the real personal surface).** POST `…/v1internal:retrieveUserQuota`, body `{project:"<projectId>"}` → `buckets: [{remainingFraction, resetTime (ISO-8601), tokenType, modelId, remainingAmount?}]`. **Parse on `remainingFraction`** (`remainingAmount` is omitted at 100%). `resetTime` gives the rolling-window reset. Both are undocumented `v1internal` endpoints: tolerate `403` (enterprise/Workspace accounts → show "quota unavailable", not auth failure) and missing fields. Project-id discovery: `loadCodeAssist.cloudaicompanionProject`, else `config.gcpProject`/`GOOGLE_CLOUD_PROJECT`, else omit the quota call.

> **Deviation from the originally-approved table (flagged for review):** the original Gemini row named the `serviceusage` generativelanguage RPM/RPD/TPM/TPD path. Research showed that surface reports *GCP-project static limits via a gcloud identity* — not what an OAuth-logged-in Gemini user actually consumes. This design uses `retrieveUserQuota` (real rolling usage + tier, same `oauth_creds` token) instead. The `serviceusage` view (`gemini-quota.clj`) remains an *optional* secondary panel gated on `config.gcpProject`.

### 6.4 DeepSeek — display-only

API-key only (no OAuth, no switch, no "active" concept). Credential = a dashboard-issued key pasted into a sheet, stored in the pool. Balance: GET `https://api.deepseek.com/user/balance`, `Authorization: Bearer <key>` → `{is_available: bool, balance_infos: [{currency, total_balance, granted_balance, topped_up_balance}]}`. **The three amounts are JSON strings** ("110.00") — decode as `String`, convert with `Decimal(string:)`. `balance_infos` is an array (one per currency: CNY/USD) — show the relevant currency. There is no usage/rate-limit query endpoint (rate limiting is concurrency-based, HTTP 429); balance is the only pollable signal. "Multiple DeepSeek accounts" = multiple keys, each queried independently.

## 7. Active-account write safety (`ActiveAccountWriter`)

The highest-risk operation; corrupting a native location breaks a working CLI.

- **Claude:** read-merge-write the keychain item via `SecItemUpdate` (atomic; never `delete`+`add`). Replace only `claudeAiOauth`, preserving `mcpOAuth` and any unknown sibling keys (§6.1).
- **Codex:** write a temp file in `~/.codex/` → `fchmod 0600` **before** rename → `FileManager.replaceItemAt` (atomic, same `st_dev`). Back up the prior content (`auth.json.bak`) so a bad switch is recoverable. Preserve `OPENAI_API_KEY: null` and carry `last_refresh`.
- **Both:** before switching, if the consuming CLI may be running and rotating its own credential (the live Claude item showed a today-dated `mdat`), surface a soft warning — a switch can be clobbered by the CLI's own refresh, and a concurrent Codex `auth.json` rewrite can race. v1: warn; don't hard-block.

## 8. OAuth capture (`OAuthCoordinator`)

Three strategies, all using a system-browser handoff (`NSWorkspace.shared.open`) + `URLSession` token exchange:

1. **Loopback** — `NWListener` on `127.0.0.1:<ephemeral>` (Codex, port 1455; Gemini, `/oauth2callback`), capture `code`+`state` from the request line, exchange. No entitlement (non-sandboxed). Codex uses PKCE S256; Gemini does not (matches CLI).
2. **Manual-code** — open browser to Claude's authorize URL; the callback page shows `code#state`; user pastes into a sheet; PKCE exchange. (Claude's callback is a copy page, not a loopback redirect.)
3. **API-key paste** — DeepSeek; a sheet to paste the key, validated by a `/user/balance` probe.

PKCE: `code_verifier = hex(32 bytes)`, `code_challenge = base64url(SHA256(verifier))` via CryptoKit; `state = hex(16 bytes)`.

## 9. Error handling

- Per-account isolation: a failed fetch shows the last-good value + a stale/error badge; never blocks other cards.
- Expired token + refresh token present → silent refresh, then fetch; on failure → **Re-login** CTA on that card.
- Gemini `403` from `retrieveUserQuota` → "quota unavailable for this account" (not an auth error).
- Missing Gemini project id → omit the quota call, show tier only.
- Keychain `errSecAuthFailed` reading Claude's item → "click to authorize keychain access" affordance, distinct from not-configured.
- DeepSeek `401` → invalid key → Re-enter.

## 10. Security notes

- Claude `mcpOAuth` preservation (§6.1/§7) is the single most important correctness rule.
- Don't poll Claude token refresh — rate-limited; refresh only near expiry.
- JWT claims (Codex/Gemini) are decoded **without** signature verification — used for display only, never for a security decision.
- Ad-hoc signing means the app's own keychain items sit in the shared `unsigned:` partition: reads are prompt-free across rebuilds (good UX) but any unsigned binary on the machine can read them. Acceptable for a single-user tool; not a security boundary until Developer-ID signed.
- Credential files written 0600; set process `umask 077` defensively.

## 11. Build & distribution

SwiftPM package (`platforms: [.macOS(.v13)]`, `executableTarget`). A `bundle.sh` wraps `.build/release/AccountTray` into `AccountTray.app/Contents/{MacOS,Resources}` with a hand-written `Info.plist` (`CFBundleIdentifier=dev.corevector.accounttray`, `CFBundleName=AccountTray`, `LSUIElement=true`, `LSMinimumSystemVersion=13.0`) then `codesign -s - --force AccountTray.app`. The `.app` wrap is **mandatory** — a bare executable doesn't read `Info.plist`, so Dock-suppression and login-item registration won't work.

**Launch-at-login** via `SMAppService.mainApp.register()` is **best-effort under ad-hoc signing** — registration can fail with `SMAppServiceErrorDomain Code=1` and status can stick at `.requiresApproval`. Expose a toggle that deep-links to System Settings (`SMAppService.openSystemSettingsLoginItems()`); document that reliable auto-launch needs a stable Developer-ID signature (out of v1 scope).

Toolchain note: machine is on a macOS 26 SDK; keep the deployment target pinned to `.v13` and avoid newer-only APIs, or the build won't launch on 13–15.

## 12. Testing

- Provider parsers behind the protocol → unit tests against recorded JSON fixtures captured during research (Claude usage/profile, Codex `rate_limits` snapshot + `logs_2.sqlite` row, Gemini `loadCodeAssist`/`retrieveUserQuota`, DeepSeek balance).
- JWT decode (nested `https://api.openai.com/auth` claim), PKCE/`state` generation, `Decimal(string:)` balance parsing → unit tests.
- `KeychainStore` round-trip against a temp service name; `ActiveAccountWriter` Claude-merge against a synthetic blob containing a fake `mcpOAuth` (assert it survives); Codex atomic write against a temp dir (assert mode 0600 + content).
- UI smoke via SwiftUI previews with a mock `StatusModel`.

## 13. Verify-at-implementation (honest unknowns)

- Claude authorize path `claude.com/cai/...` vs `claude.ai/oauth/authorize` — both live; confirm which the browser flow lands on. (Token/redirect/client_id/beta-header all corroborated.)
- `~/.codex/logs_2.sqlite` table/column names for the latest rate-limit snapshot — read schema at impl; fall back to the live `responses` request if absent.
- Codex headless `responses` may return null `rate_limits` (only relevant if the SQLite fallback is used).
- Gemini `v1internal` live behavior (403 on Workspace accounts, omitted `remainingAmount`, project-id requirement) — exercise against a real token.
- Dev-signed AccountTray reading Anthropic's keychain item: prompt vs `errSecItemNotFound` vs `errSecAuthFailed` — depends on the shipping cert; test on the real signed build.
- `SMAppService` registration reliability under this ad-hoc build.

## 14. Out of scope / future

- Gemini/DeepSeek active-account switching (Gemini: overwrite `oauth_creds.json` + `google_accounts.json.active`).
- Notarized, Developer-ID-signed distribution + reliable launch-at-login.
- Threshold alerts / notifications; usage history.
- ~~Optional Gemini `serviceusage` static-limit panel~~ — **implemented**, gated on `Account.gcpProject` (config.json only, no Settings UI field). Google One storage remains deferred: it needs a `drive.readonly` OAuth scope AccountTray doesn't currently request (would broaden every Gemini login's consent screen and require re-auth for existing accounts).
