# Glossary

The vocabulary AccountTray's code actually uses, derived from the source rather than from prose.
Every entry names the file where the term is defined; where the README and the code disagree, the
code wins and the difference is called out in [Known drift](#known-drift-readme-vs-code).

Terms are grouped by area. A term marked **(UI-only)** or **(informal)** is a name for something the
code does not itself call by that name.

- [Accounts, credentials and storage](#accounts-credentials-and-storage)
- [Providers and quota models](#providers-and-quota-models)
- [The usage report](#the-usage-report)
- [Active account and switching](#active-account-and-switching)
- [Alerts](#alerts)
- [Menu bar and popover](#menu-bar-and-popover)
- [The usage (stats) window](#the-usage-stats-window)
- [Build and release](#build-and-release)
- [Known drift (README vs code)](#known-drift-readme-vs-code)

---

## Accounts, credentials and storage

### account

A configured identity: `Account { provider, email, label?, gcpProject?, baseURL?, refreshedBy? }`. It carries no
secret; it is the *reference* under which a [credential](#credential) is stored and a
[usage report](#usage-report) is fetched.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift)

### router-owned account (refreshed by switchyard)

An account with `Account.refreshedBy` set (`"switchyard"`; `isRouterOwned`), because the router
imported its grant and is now the only holder of its real refresh token (switchyard#186). AccountTray
never runs an OpenAI or Google refresh exchange that could spend it, and never writes a real pair into
its [app pool](#app-pool-also-credential-pool) slot. A Codex account holds a
[delegation](#delegation-codex) when `switchyard` is configured, refreshes it at the router, and can
be [switched](#switching) to; without that configuration it is read-only and not switchable. A refused
token throws `RouterOwnedTokenRefused`, a router refusal `RouterDelegationRefused`; the row shows
both as `.routerOwned`, not `.needsLogin`. Antigravity refreshes in memory only (`GeminiTokenMemo`).
Offered on Codex and Antigravity (`Account.routerOwnableProviders`).
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift)

### delegation (Codex)

A router-minted login for a router-owned Codex account: the Codex `auth.json` object switchyard
answers on `POST /codex/accounts/{id}/delegations`, whose refresh token is a surrogate
(`sycdx_` + 43 characters) rather than OpenAI's. Refreshing it at `POST /codex/oauth/token` returns
the router's current access token and the same surrogate, so AccountTray and any number of Codex CLIs
share one login without spending the router's single-use refresh token. `SwitchyardBroker` mints and
refreshes; `SwitchyardBroker.isDelegated` is the test every write to a router-owned slot passes. A
refused mint is retried at most once an hour (`remintInterval`). Configured by `AppConfig.switchyard`
(`url`, `delegationKeyFile`).
[`Sources/AccountTrayCore/SwitchyardBroker.swift`](../Sources/AccountTrayCore/SwitchyardBroker.swift)

### pool key

`Account.poolKey`, the string `"<provider>:<email>"` (e.g. `claude:you@example.com`). It is the
stable identity used everywhere a per-account key is needed: the pool item's keychain/vault account
name, the [alert state](#alert-state) key, the expanded-row key in the popover.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift)

### credential

The secret itself: `Credential` is an enum over `ClaudeCred`, `CodexCred`, `GeminiCred`,
`.deepseek(apiKey:)` and `.apiKey(_:)`. Each OAuth provider's shape differs (Claude carries
`subscriptionType` / `rateLimitTier`, Codex carries `accountId` and a verbatim `lastRefresh`, Gemini
carries `expiryDate` in epoch ms).

`.apiKey` is the provider-agnostic case the four [API-key providers](#api-key-provider) share — they
store nothing but the key, so one case and one pool tag serve all of them. `.deepseek` keeps a case
of its own only because its items are already written under the `deepseek` tag; re-tagging stored
credentials would buy a migration and nothing else.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift)

### app pool (also credential pool)

AccountTray's own store of one credential per account, under the service
`dev.corevector.accounttray`, each value a tagged JSON envelope `{tag, v}` so the right `Credential`
case can be decoded back. AccountTray is the only writer.
[`Sources/AccountTrayCore/KeychainPool.swift`](../Sources/AccountTrayCore/KeychainPool.swift)

### provider-native location

Where a provider's *own* CLI keeps the credential it is currently using: the `Claude
Code-credentials` keychain item (account = `NSUserName()`), `~/.codex/auth.json`,
`~/.gemini/oauth_creds.json`. These belong to other tools; AccountTray reads them to detect the
[active account](#active-account) and writes them to [switch](#switching).
[`Sources/AccountTrayCore/ActiveDetector.swift`](../Sources/AccountTrayCore/ActiveDetector.swift),
[`ActiveAccountWriter.swift`](../Sources/AccountTrayCore/ActiveAccountWriter.swift),
[`providers/GeminiProvider.swift`](../Sources/AccountTrayCore/providers/GeminiProvider.swift)

### native locations

`NativeLocations`: the Claude CLI's keychain service/account and `~/.claude.json`, AccountTray's
[switch record](#switch-record), and Codex's `auth.json` and log database, as one value.
`NativeLocations.sandbox(root)` redirects all of them under a directory, which is what keeps a test
from writing the real switch record through the one initializer whose default it forgot.
[`Sources/AccountTrayCore/NativeLocations.swift`](../Sources/AccountTrayCore/NativeLocations.swift)

### secret store

The `SecretStore` protocol (`get` / `set` / `delete` by `service` + `account`), deliberately
synchronous. Implementations: `KeychainSecretStore`, `InMemorySecretStore`, `CachedSecretStore`,
`VaultSecretStore`.
[`Sources/AccountTrayCore/SecretStore.swift`](../Sources/AccountTrayCore/SecretStore.swift)

### cached store vs native store

The app pool is read through a `CachedSecretStore` (`AppEnv.keychainStore`), because AccountTray is
its sole writer; provider-native items are read *uncached* (`AppEnv.nativeStore`), because external
tools rotate them and a cached copy would freeze the active-account marker.
[`Sources/AccountTray/AppEnv.swift`](../Sources/AccountTray/AppEnv.swift),
[`CachedSecretStore.swift`](../Sources/AccountTrayCore/CachedSecretStore.swift)

### vault

An optional Bitwarden-compatible (self-hosted Vaultwarden) store that replaces the keychain *for the
app pool only*. Items are named `accounttray/<poolKey>`; the store logs in and syncs once on a
background queue at launch and serves every `get` from that in-memory map. It exists because an
ad-hoc-signed build gets a new code identity per build, so keychain ACLs stop matching and macOS
re-prompts.
[`Sources/AccountTrayCore/vault/VaultSecretStore.swift`](../Sources/AccountTrayCore/vault/VaultSecretStore.swift),
[`docs/VAULT.md`](VAULT.md)

### vault config

`{url, email, password}` (or `passwordFile`) from `~/.config/account-tray/vault.json`, overridable
by `ACCOUNTTRAY_VAULT_*` environment variables. No config means "no vault", which is not an error; a
half-written one is.
[`Sources/AccountTrayCore/vault/VaultConfigLoader.swift`](../Sources/AccountTrayCore/vault/VaultConfigLoader.swift)

### vault status

`loading` / `ready(items:)` / `failed(reason)`, surfaced in Settings as the *Credential store* line.
A vault that is down never falls back to the keychain; it retries.
[`Sources/AccountTrayCore/vault/VaultSecretStore.swift`](../Sources/AccountTrayCore/vault/VaultSecretStore.swift)

### vault migration

The one-time copy of pool items the vault does not have yet out of the keychain. It never deletes
the keychain items; they simply stop being read.
[`VaultSecretStore.migrate`](../Sources/AccountTrayCore/vault/VaultSecretStore.swift),
[`AppEnv.migrateToVaultIfNeeded`](../Sources/AccountTray/AppEnv.swift)

### config

`AppConfig` in `~/.config/account-tray/config.json`: `refreshIntervalSec` (always clamped to
30…86,400 s, default 300), `accounts`, `alertsEnabled`. Credentials are never in it.
[`Sources/AccountTrayCore/Config.swift`](../Sources/AccountTrayCore/Config.swift)

### loopback login / manual code

The two OAuth shapes. Codex (fixed port 1455, `/auth/callback` — its OAuth client allow-lists no
other) and Gemini (an OS-assigned ephemeral port, `/oauth2callback`) capture the redirect on a local
socket; Claude has the user paste a `code#state` string. Claude and Codex use PKCE; Gemini's flow
passes `state` only, no challenge or verifier. Note that the "waiting for browser" panel prints
`localhost:8126` for Gemini (`AddAccountFlow.loopbackPort`) while the listener actually binds port 0
— the displayed number is a placeholder, not the bound port.
[`Sources/AccountTrayCore/LoopbackServer.swift`](../Sources/AccountTrayCore/LoopbackServer.swift),
[`oauth/OAuthBuilders.swift`](../Sources/AccountTrayCore/oauth/OAuthBuilders.swift),
[`OAuthFlows.swift`](../Sources/AccountTrayCore/OAuthFlows.swift),
[`Sources/AccountTray/LoginController.swift`](../Sources/AccountTray/LoginController.swift),
[`AddAccountFlow.swift`](../Sources/AccountTray/AddAccountFlow.swift)

---

## Providers and quota models

### provider

The `Provider` protocol: `fetchUsage(_:account:)` returning a [usage report](#usage-report), plus
`currentActiveEmail()`. Implementations may refresh tokens as a side effect — for Claude, under the
[shared grant](#shared-grant) rules, into the pool store `ProviderRegistry.all(poolStore:…)` was
given, which must be the one the app reads.
[`Sources/AccountTrayCore/Provider.swift`](../Sources/AccountTrayCore/Provider.swift)

### provider id

`ProviderID`: `claude`, `codex`, `gemini`, `deepseek`, `anthropic-api`, `openai-api`, `openrouter`,
`vercel-ai-gateway`. Raw values are **persisted** — in `Account.poolKey`, in `config.json` and in the
[alert state](#alert-state) — so adding a case is safe and renaming one orphans every credential
stored under it. The two `-api` suffixes exist because the same vendors already have a subscription
case here (`claude` is Claude Code's OAuth login, `codex` is ChatGPT's), and a bare `anthropic` /
`openai` could never be told apart from those later. Display names ("Claude Code", "Anthropic API",
"Vercel AI Gateway", …) are assigned in the UI and in the alert coordinator, not in the enum — which
is how `gemini` is shown as "Antigravity", Google's replacement for Gemini CLI, without touching a
stored account.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift)

### provider capability

`ProviderCapability.of(id)`: `supportsOAuth`, `supportsSwitch`, `quotaModel`. Only Claude and Codex
are switchable; only Claude, Codex and Gemini use OAuth. Everything else is an
[API-key provider](#api-key-provider), and `supportsOAuth` is what the add-account panel keys off to
ask for a label and a key rather than an email and a browser.
[`Sources/AccountTrayCore/Provider.swift`](../Sources/AccountTrayCore/Provider.swift)

### quota model

How a provider's allowance is shaped: `windowed` (Claude, Codex — percentage used of a rolling time
window), `rollingBuckets` (Gemini — per-model remaining fraction), `balance` (DeepSeek, Vercel AI
Gateway — money left), `spend` (Anthropic API, OpenAI API, OpenRouter — money already spent).
Anthropic and OpenAI publish no balance endpoint at all; OpenRouter does
(`/api/v1/credits`), but only a management key may read it, so the model is named for what an
ordinary key of that provider can always report. No API-key provider fills `windows`: an API key has
no plan-window analogue, and a per-minute token bucket is not one.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift)

### snapshot (Codex)

A persisted `rate_limits` object the Codex CLI writes into `~/.codex/logs_2.sqlite`. AccountTray
reads the newest such row read-only + `immutable=1` so it never locks the running CLI's DB, and
costs no quota. It is now the *fallback* behind the [live usage reading](#live-usage-reading): it
belongs to whichever account the CLI last ran as, and recent CLI versions stopped logging it. Parsed
into `CodexRateLimitParser.Snapshot { windows, limitReached, resetCredits }`, like the live body.
(Nothing to do with the [snapshot release](#snapshot-release), which is a build channel.)
[`Sources/AccountTrayCore/CodexUsageStore.swift`](../Sources/AccountTrayCore/CodexUsageStore.swift),
[`parsers/CodexRateLimitParser.swift`](../Sources/AccountTrayCore/parsers/CodexRateLimitParser.swift)

### live usage reading

Codex usage is read first from the `/wham/usage` status endpoint the CLI's own TUI reads — a `GET`,
not a completion, so no quota burn — with the SQLite [snapshot](#snapshot-codex) as the fallback when
it answers non-200 or reports no windows. Live comes first because it is this credential's own
reading and the only source of [reset credits](#reset-credits-banked-resets). Its wire shape is
`rate_limit.{allowed,limit_reached,primary_window,secondary_window}` plus a top-level
`rate_limit_reset_credits`, unlike the log's `primary` / `secondary`.
[`providers/CodexProvider.swift`](../Sources/AccountTrayCore/providers/CodexProvider.swift),
[`oauth/OAuthBuilders.swift`](../Sources/AccountTrayCore/oauth/OAuthBuilders.swift)

### API-key provider

`APIKeyProvider`, a `Provider` whose whole credential is a pasted key and which can therefore
`validateKey` — the cheapest authenticated GET the provider offers, called by the add-account flow
*before* anything is stored. `AnthropicAPIProvider` (`GET /v1/models?limit=1`), `OpenAIAPIProvider`
(`GET /v1/models`), `OpenRouterProvider` (`GET /api/v1/key`, which validates and meters at once) and
`VercelAIGatewayProvider` (`GET /v1/credits` — its `/v1/models` needs no authentication and would
answer 200 to a garbage key). Failures come back as `APIKeyError`: `.invalidKey` is the user's to
fix, `.http(_)` is not.
[`Sources/AccountTrayCore/Provider.swift`](../Sources/AccountTrayCore/Provider.swift),
[`providers/`](../Sources/AccountTrayCore/providers)

### provider registry

`ProviderRegistry.all(poolStore:nativeStore:http:locations:)`, the one `[ProviderID: any Provider]`
the app runs on. It takes the pool store explicitly — `StatusModel` passes the one it reads, so a
rotated pair lands where the app looks (#13). It lives in Core rather than in `StatusModel` so the
"every provider id has a provider" invariant can be tested without building a `StatusModel`. A missing entry would
otherwise surface as a `noCredential` failure — the error row the API-key work exists to avoid.
[`Sources/AccountTrayCore/Provider.swift`](../Sources/AccountTrayCore/Provider.swift)

### usage coordinator

Fans `fetchUsage` out across all accounts concurrently and returns `[Account: Result<UsageReport,
Error>]`; a missing credential is a `CoordinatorError.noCredential` failure, not a silent skip.
[`Sources/AccountTrayCore/UsageCoordinator.swift`](../Sources/AccountTrayCore/UsageCoordinator.swift)

---

## The usage report

### usage report

`UsageReport`, the single contract every provider returns: `plan`, `windows`, `buckets`, `extra`,
`balance`, `nextBilling`, `staticLimits`, `unavailable`, `limitReached`, `resetCredits`. A provider fills only the fields its [quota
model](#quota-model) has.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift)

### window

`Window { label, usedPercent, resetsAt }`: one rolling quota period. Claude's keys are `five_hour` →
`"5h"`, `seven_day` → `"7d"`, plus `seven_day_sonnet` / `seven_day_opus`; unknown or codename keys
are ignored. Model-scoped quotas that have no key of their own (Fable on Max plans) come from the
`limits[]` array: each `weekly_scoped` entry naming a model becomes `"7d <model>"`. `session` /
`weekly_all` there fill in `5h` / `7d` only when the legacy key is missing, and on a label clash the
legacy key wins. Codex derives `"5h"`, `"7d"` (weekly), or `"30d"` (monthly, for Free ChatGPT plans) from
the window *length* (`limit_window_seconds` / `window_minutes`); with no length on the wire the slot
keeps its default label (`primary` → 5h, `secondary` → 7d). `reset_after_seconds` is never used for
the label — it is time remaining, and a monthly window with ten days left would read as weekly.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`parsers/ClaudeUsageParser.swift`](../Sources/AccountTrayCore/parsers/ClaudeUsageParser.swift),
[`parsers/CodexRateLimitParser.swift`](../Sources/AccountTrayCore/parsers/CodexRateLimitParser.swift)

### utilization

Claude's own name for the percentage of a window consumed; it is read straight into
`Window.usedPercent`. Codex calls the same quantity `used_percent`.
[`parsers/ClaudeUsageParser.swift`](../Sources/AccountTrayCore/parsers/ClaudeUsageParser.swift)

### 5h / 7d / 30d (1w / 1m)

The windows windowed providers report. `"5h"`, `"7d"`, and `"30d"` are the labels the parsers
produce; the popover's compact row prints the weekly one as **"1w"** and monthly as **"1m"** (UI-only).
Every reader of a label goes through one [window period](#window-period), so the row view-model, the
pace length and the menu-bar glance cannot disagree about what a label means.
[`Sources/AccountTray/CompactAccountRow.swift`](../Sources/AccountTray/CompactAccountRow.swift),
[`TrayTheme.swift` (`RowVM`)](../Sources/AccountTray/TrayTheme.swift),
[`StatusModel.glance(for:)`](../Sources/AccountTray/StatusModel.swift)

### reset credits (banked resets)

`ResetCredits { count, nextExpiry }` on `UsageReport.resetCredits`: Codex's banked usage-limit resets
(Go/Plus/Pro/Business), each redeemable to clear a reached limit early and each expiring 30 days
after it was credited. The count is `/wham/usage`'s `rate_limit_reset_credits.available_count`;
`nextExpiry` is the soonest `expires_at` among `status == "available"` entries of
`GET /wham/rate-limit-reset-credits`, asked for only when the count is non-zero and dropped (count
kept) if that call fails. Not a window — nothing depletes — and not `credits`, which on the same
body is the purchased balance. The popover shows a `↺N` chip and a "Banked resets" detail line, both
hidden at zero; the app never redeems one.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`parsers/CodexRateLimitParser.swift`](../Sources/AccountTrayCore/parsers/CodexRateLimitParser.swift),
[`providers/CodexProvider.swift`](../Sources/AccountTrayCore/providers/CodexProvider.swift)

### window period

`WindowPeriod(label:)`: what a window label says — its `length` (`.hours(n)`, `.day`, `.week`,
`.month`, or nil for an unknown label) and its model `scope` ("Sonnet" in `"7d Sonnet"`, nil for a
plan-wide window). It supplies `seconds` (the pace length) and `compactLabel` ("5h", "1d", "1w",
"1m"). The detail panel titles a scoped window by its model — "Weekly · Sonnet", "Weekly · Opus" —
beside the plain "Weekly window", because Claude reports all three.
[`Sources/AccountTrayCore/WindowPeriod.swift`](../Sources/AccountTrayCore/WindowPeriod.swift),
[`RowVM.formatWindow`](../Sources/AccountTray/TrayTheme.swift)

### reset time

`Window.resetsAt` / `Bucket.resetsAt`: the instant the period rolls over. Claude and Gemini give an
ISO timestamp; Codex gives a unix epoch — `resets_at` in current CLI rollouts, `reset_at` in older log
rows and `/wham/usage` — or, failing both, `now + reset_after_seconds`. Countdowns switch to days past
a day ("29d 8h", in the row and in alert bodies) so a monthly reset never reads as "704h 33m".
Absent reset time means no [pace](#pace-mark) can be computed — the code drops the pace rather than
guessing one.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`parsers/CodexRateLimitParser.swift`](../Sources/AccountTrayCore/parsers/CodexRateLimitParser.swift)

### bucket (legacy Gemini rolling quota)

`Bucket { model, remainingFraction, resetsAt, tokenType }`, one per model, from
`cloudcode-pa…:retrieveUserQuota`, retained as the last enterprise/legacy fallback. Antigravity
normally reports four `Window`s from `retrieveUserQuotaSummary` (Gemini and Claude/GPT, 5h and
weekly); accounts without that RPC fall back to two pooled `fetchAvailableModels` windows.
`remainingFraction` is the reliable field (`remainingAmount` is omitted at 100%).
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`parsers/GeminiQuotaParser.swift`](../Sources/AccountTrayCore/parsers/GeminiQuotaParser.swift)

### static limit

`StaticLimit { model, rpm, rpd, tpm, tpd }`: non-depleting per-model ceilings for a GCP project,
from `serviceusage.googleapis.com` `consumerQuotaMetrics?view=FULL` (paginated). It is a *ceiling*,
not consumption — distinct from a [bucket](#bucket-gemini-rolling-quota) — and appears only when the
account entry sets `gcpProject`. Any failure (missing `roles/serviceusage.serviceUsageConsumer`,
403, network) yields no panel rather than a failed fetch. Buckets whose `dimensions.model` is absent
are grouped as `project-wide`.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`parsers/GeminiServiceUsageParser.swift`](../Sources/AccountTrayCore/parsers/GeminiServiceUsageParser.swift)

### extra usage

Money spent against a ceiling: `ExtraUsage { isEnabled, usedCredits, monthlyLimit, currency, label }`.
`label` carries the line's *meaning* as well as its caption: `nil` is Claude's plan overage (from the
`extra_usage` object) — an alarm state the moment it is non-zero, drawn in amber with a warning glyph
— while an API-key provider passes its own caption ("Spend · month" for Anthropic, OpenAI and an
uncapped OpenRouter key, "Spend · total" for Vercel AI Gateway, "Key cap · month" for an OpenRouter
key with a monthly-refilling cap) and is `isOverage == false`, so the same figure is drawn without
the alarm. Only "Key cap · month" always carries a `monthlyLimit`; "Spend · month" carries one when
OpenAI reports an enforced `spend_limit`, and "Spend · total" never does. The popover shows the line
when it is enabled and there is either a ceiling or some spend.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`parsers/ClaudeUsageParser.swift`](../Sources/AccountTrayCore/parsers/ClaudeUsageParser.swift)

### usage unavailable

`UsageUnavailable { section, reason }` in `UsageReport.unavailable`: a section — `usage` or
`balance` — that a **valid** credential is not entitled to read. Anthropic and OpenAI put spend
behind an admin credential (`.requiresAdminKey`), and OpenRouter puts the account balance behind a
management key (`.requiresManagementKey`), so an ordinary key is a working account that simply
cannot report those. It is never a thrown error and never an [error row](#row-view-model-rowvm): the
row prints `message` ("Usage needs an admin API key") as its quietest line, and nothing retries,
because the answer will not change until the key does. `fetchUsage` still *throws* when the
credential itself is rejected, and on a 429 or a 5xx — a transient failure laundered into
"needs an admin key" would be a permanent wrong sentence on the row.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`providers/AnthropicAPIProvider.swift`](../Sources/AccountTrayCore/providers/AnthropicAPIProvider.swift),
[`providers/OpenRouterProvider.swift`](../Sources/AccountTrayCore/providers/OpenRouterProvider.swift)

### balance line

Pay-as-you-go money left, one line per currency — DeepSeek's `balance_infos`, Vercel AI Gateway's
`/v1/credits` (`granted` / `toppedUp` stay zero there: the free allowance and purchased credit are
not separable on the wire) and OpenRouter's `total_credits − total_usage`, which needs a management
key. Anthropic and OpenAI publish no balance endpoint at all, for any key kind.

DeepSeek's shape, in detail: `BalanceLine { currency, total, granted, toppedUp
}` — `granted` is promotional credit, `toppedUp` is money paid in, `total` is what alerts and the
popover read. Parsed from `balance_infos`; a non-200 response throws rather than being parsed into a
bogus figure.
[`Sources/AccountTrayCore/Models.swift`](../Sources/AccountTrayCore/Models.swift),
[`parsers/DeepSeekBalanceParser.swift`](../Sources/AccountTrayCore/parsers/DeepSeekBalanceParser.swift)

### plan

`UsageReport.plan`, a free-form display string whose source differs per provider: Claude `"Max"` /
`"Pro"` (else the org's `rate_limit_tier`), Codex `chatgpt_plan_type` decoded out of the `id_token`
JWT, Gemini's tier id mapped `free-tier` → `Free`, `legacy-tier` → `Legacy`, `standard-tier` →
`Paid`, OpenRouter `"management key"` / `"free tier"` from the `is_management_key` / `is_free_tier`
flags on `/api/v1/key` — which are read from the wire, not a tier name invented for the pill.
DeepSeek, the Anthropic API and the OpenAI API report none: no endpoint publishes a plan name for
an API key.
[`parsers/ClaudeProfileParser.swift`](../Sources/AccountTrayCore/parsers/ClaudeProfileParser.swift),
[`providers/CodexProvider.swift`](../Sources/AccountTrayCore/providers/CodexProvider.swift),
[`parsers/GeminiQuotaParser.swift`](../Sources/AccountTrayCore/parsers/GeminiQuotaParser.swift)

### next billing

`UsageReport.nextBilling` (shown as "renews"): the next occurrence of the day-of-month of Claude's
`organization.subscription_created_at`, computed in UTC. Claude only.
[`parsers/ClaudeProfileParser.swift`](../Sources/AccountTrayCore/parsers/ClaudeProfileParser.swift)

### row view-model (`RowVM`)

The mapping from a `UsageReport` (or a failure, or nothing yet) to the fields one popover row draws,
including its `kind`: `loading`, `failed`, `needsLogin`, `routerOwned`, `windowed`, `buckets`,
`balance`, `spend`, `unavailable`. A `.routerOwned` row reads "refreshed by switchyard · usage
unavailable here" in the quiet `text2` register, with no action: the token AccountTray holds for a
[router-owned account](#router-owned-account-refreshed-by-switchyard) was refused, and refreshing it
is the router's job. When the router itself refused the [delegation](#delegation-codex), the row
reads "switchyard: <the router's reason>" instead (`RowVM.routerReason`). A `.failed` row reads "unavailable — retrying" and waits for the next refresh. A
`.needsLogin` row reads "signed out" and offers "Sign in again", because only a new grant fixes it
(`FetchFailure.needsLogin`). `.unavailable` is the opposite of both — a working account
whose row prints a [usage-unavailable](#usage-unavailable) sentence — and the two must never be
confused. For a money row the kind is picked in falling order of what the row can actually say: a
balance wins the collapsed line; failing that, a key that carries a note and has spent nothing yet
leads with the note ("Balance needs a management key" is the news on an OpenRouter key's first day,
not "$0.00"); then the spend figure; then the note. Note that an uncapped API key at zero spend
still *has* a formatted figure — "$0.00 this month" is the whole reading when it is the only money
the row has — so it is the raw `usedCredits`, not the formatted string, that decides which of the
two leads.
[`Sources/AccountTray/TrayTheme.swift`](../Sources/AccountTray/TrayTheme.swift)

---

## Active account and switching

### active account

The account whose credential currently sits in the [provider-native
location](#provider-native-location), i.e. the one the provider's CLI will use on its next run. Only
Claude and Codex have the concept; every other provider returns `nil` — an API key is installed
nowhere, so there is nothing to be active.
[`Sources/AccountTrayCore/ActiveDetector.swift`](../Sources/AccountTrayCore/ActiveDetector.swift)

### switching

Copying a pooled credential *into* the native location so that CLI starts using it. Claude is a
read-merge-write of the keychain item; Codex is an atomic overwrite of `~/.codex/auth.json` (mode
0600, `OPENAI_API_KEY` explicitly null, `last_refresh` carried verbatim). Because it swaps live
credentials, the popover asks for confirmation first ("Use" → confirm → toast).

Before overwriting, the departing native copy is **adopted** into the pool: it is the copy the CLI
kept refreshing, and switching back later would otherwise install a refresh token the provider has
already spent. Codex's `auth.json` is attributed by [account id](#codex-account-id) (plus the id
token's email when several pooled accounts share the id); Claude Code's item by an equal refresh
token, else by `/api/oauth/profile` on its own access token. A copy that cannot be attributed is
not adopted anywhere, and an adoption the pool store refuses fails the switch before anything
native is overwritten.

A [router-owned](#router-owned-account-refreshed-by-switchyard) Codex account is switched to only
with its [delegation](#delegation-codex): one is minted first if the pool holds a real pair or
nothing, and a real pair is never installed. Its departing `auth.json` is adopted only when it holds
the delegation (`sycdx_`).
[`Sources/AccountTrayCore/AccountSwitcher.swift`](../Sources/AccountTrayCore/AccountSwitcher.swift),
[`ActiveAccountWriter.swift`](../Sources/AccountTrayCore/ActiveAccountWriter.swift),
[`StatusModel.requestSwitch` / `confirmSwitch`](../Sources/AccountTray/StatusModel.swift)

### Claude merge

Replacing only the `claudeAiOauth` sub-object of the Claude CLI's keychain blob and preserving every
sibling key (notably `mcpOAuth`). A present-but-non-JSON blob throws `malformedExistingBlob` rather
than being overwritten.
[`Sources/AccountTrayCore/ClaudeMerge.swift`](../Sources/AccountTrayCore/ClaudeMerge.swift)

### shared grant

What a Claude "Use" leaves behind: the pooled credential and Claude Code's keychain item are one
OAuth grant with one current refresh token, and a refresh token is spent by exchanging it. So when a
pooled Claude token nears expiry, `ClaudeProvider` first reads Claude Code's item. If it holds this
account's grant — the same refresh token, or a different fresh pair that `/api/oauth/profile` says
is this account's, or an expired one the [two markers](#two-marker-resolution) attribute to it — a
fresh pair is **adopted** into the pool with no exchange (Claude Code owns rotation), and an expired
one is exchanged using Claude Code's token and **written back** only if the item still holds that
token. Only a grant Claude Code does not hold is exchanged from the pool. Each refresh token is
exchanged at most once per process (`RefreshLedger`), however many refreshes overlap, and a pair
the pool store refused to save is held and saved on a later refresh rather than lost.
[`Sources/AccountTrayCore/providers/ClaudeProvider.swift`](../Sources/AccountTrayCore/providers/ClaudeProvider.swift)

### CLI marker

The Claude CLI's own record of who it is logged in as: `oauthAccount.emailAddress` plus
`oauthAccount.profileFetchedAt` (epoch ms) in `~/.claude.json`. Free to read and prompts for nothing
— but it names the *previous* account until the CLI re-fetches its profile after a switch.
[`Sources/AccountTrayCore/ClaudeActiveMarker.swift`](../Sources/AccountTrayCore/ClaudeActiveMarker.swift)

### switch record

AccountTray's own `{email, at}` note of what it last activated, in
`~/.config/account-tray/active-claude.json`. Its own file precisely so nothing else can clobber it.
[`Sources/AccountTrayCore/ClaudeActiveMarker.swift`](../Sources/AccountTrayCore/ClaudeActiveMarker.swift)

### two-marker resolution

`ClaudeActiveMarker.resolve(cli:ours:)`: with both markers present, the one that is newer wins (a
profile the CLI fetched *after* our switch is authoritative, because the user may have run `/login`
themselves). With either half missing it returns `nil` rather than a guess, and the caller falls
back to the [authoritative read](#authoritative-read).
[`Sources/AccountTrayCore/ClaudeActiveMarker.swift`](../Sources/AccountTrayCore/ClaudeActiveMarker.swift)

### authoritative read

The expensive path: read the Claude CLI's keychain item (which can prompt on an ad-hoc-signed build)
and resolve *identity* through `GET /api/oauth/profile`. Identity is deliberately **not** a
comparison of access-token bytes: the pooled copy and the CLI's copy refresh independently, so byte
equality breaks permanently at the first rotation. A successful read re-seeds the [switch
record](#switch-record), so the prompt costs once, not once per refresh.
[`Sources/AccountTrayCore/ActiveDetector.swift`](../Sources/AccountTrayCore/ActiveDetector.swift)

### Codex account id

`CodexCred.accountId`, taken from the `chatgpt_account_id` claim of the `id_token`. Codex
active-account detection is an id match between `~/.codex/auth.json` and the pooled credentials — no
network call needed. A credential without one is rejected at login.
[`Sources/AccountTrayCore/OAuthFlows.swift`](../Sources/AccountTrayCore/OAuthFlows.swift),
[`ActiveDetector.swift`](../Sources/AccountTrayCore/ActiveDetector.swift)

---

## Alerts

### alert metric

One watchable number: `AlertMetric { provider, poolKey, displayLabel, metricId, metricName, kind }`.
`kind` is `usedPercent(_, resetAt:)` (Claude/Codex windows), `remainingFraction(_, resetAt:)`
(Gemini buckets, keyed by model) or `balance(_)` (DeepSeek, keyed by currency). Metrics are derived
from a fetched report by `AlertCoordinator.normalize`.

The four [API-key providers](#api-key-provider) emit **no metrics at all**, deliberately. They would
otherwise inherit DeepSeek's balance-hits-zero policy, where it does not hold: an empty OpenRouter or
Vercel balance is not an outage (BYOK and free models keep serving; a Vercel team falls through to
its billing method), so a new or deliberately-empty account would fire a *critical* on its first
refresh and, since a permanent zero never recovers, never clear. Their real ceilings — OpenAI's
enforced `spend_limit`, OpenRouter's per-key cap — are hard billing caps rather than quota windows
that reset, so alerting on them needs [thresholds](#thresholds) of its own rather than the 70/90
window ladder; that is deferred, not forgotten.
[`Sources/AccountTrayCore/Alert.swift`](../Sources/AccountTrayCore/Alert.swift),
[`AlertCoordinator.swift`](../Sources/AccountTrayCore/AlertCoordinator.swift)

### metric level

The remembered state of a metric: `healthy`, `warned`, `critical`.
[`Sources/AccountTrayCore/AlertEvaluator.swift`](../Sources/AccountTrayCore/AlertEvaluator.swift)

### thresholds

The levels a metric's value maps to, with deliberate hysteresis (a metric between the recovery and
warning bands keeps its prior level rather than flapping):

| kind | critical | warning | back to healthy |
|---|---|---|---|
| `usedPercent` | ≥ 90 % used | ≥ 70 % used | ≤ 10 % used |
| `remainingFraction` | ≤ 0.10 remaining | ≤ 0.30 remaining | ≥ 0.90 remaining |
| `balance` | ≤ 0 | — | > 0 |

[`AlertEvaluator.targetLevel`](../Sources/AccountTrayCore/AlertEvaluator.swift)

### alert event / severity

An event is emitted only on a *transition*: `warning` (healthy → warned), `critical` (healthy/warned
→ critical) and `recovered` (warned/critical → healthy). Staying at a level emits nothing, so a hot
window notifies once, not every refresh.
[`Sources/AccountTrayCore/Alert.swift`](../Sources/AccountTrayCore/Alert.swift),
[`AlertEvaluator.transition`](../Sources/AccountTrayCore/AlertEvaluator.swift)

### recovered notice

The `recovered` notification: "5h, 7d reset", "N model quotas recovered", "balance restored". It is
the *only* severity that will not, on its own, trigger the first notification-permission prompt.
[`AlertCoordinator.recoveryBody`](../Sources/AccountTrayCore/AlertCoordinator.swift)

### alert state

`[String: MetricLevel]` keyed by `provider\0poolKey\0metricId`, persisted as `~/Library/Application
Support/AccountTray/alert-state.json` under a `version: 1` envelope. Keys not seen in the current
evaluation are pruned, so a removed account leaves no stale level behind.
[`Sources/AccountTrayCore/AlertEvaluator.swift`](../Sources/AccountTrayCore/AlertEvaluator.swift),
[`AlertStateStore.swift`](../Sources/AccountTrayCore/AlertStateStore.swift)

### notification group

Events are bundled per `(poolKey, severity)` into one system notification, titled `"<Provider> ·
<label>"`, so three windows crossing at once is one banner, not three.
[`AlertCoordinator.group`](../Sources/AccountTrayCore/AlertCoordinator.swift)

### reset toast (distinct from a recovered notice)

An in-popover bell toast when a window that was at ≥ 50 % used comes back at ≤ 10 %: "…5h reset,
quota freed". It is UI-local state in `StatusModel`, evaluated independently of the alert state
machine.
[`StatusModel.detectResets`](../Sources/AccountTray/StatusModel.swift)

---

## Menu bar and popover

### status item

The `NSStatusItem` AccountTray lives in; the app is an accessory (`LSUIElement`) with no Dock icon,
and closing every window must never quit it. Its button is image-only.
[`Sources/AccountTray/AppDelegate.swift`](../Sources/AccountTray/AppDelegate.swift)

### glance

What one menu-bar row says about one provider: `Glance { provider, text, segments }`, built from
that provider's active account's [binding window](#binding-window); `text` names the window
("1w 100%[-40]"). The tray stacks glances for Claude and Codex in a fixed order; providers with no
usable report are dropped.
[`StatusModel.Glance` / `glances`](../Sources/AccountTray/StatusModel.swift)

### binding window

The window that decides whether an account can serve right now, and so the one the
[glance](#glance) draws. Any plan-wide window at ≥ 100 % wins (of several, the one resetting last);
`UsageReport.limitReached` — Codex's `rate_limit.limit_reached` or `allowed: false` — fills the gauge
whichever window it lands on; otherwise the most-used window, a tie going to the shorter one.
Model-scoped windows ("7d Sonnet", "7d Opus") are passed over unless nothing else is reported: they
limit one model, not the account. The pace mark uses the chosen window's length.
[`GlanceFormat.reading` / `bindingWindow`](../Sources/AccountTrayCore/GlanceFormat.swift)

### glance text / pace bracket

The reading `15%[+5]`: percent of quota *spent*, then `expected − spent` in percentage points, where
"expected" is the elapsed share of the window. `[+5]` is five points of headroom against the clock,
`[-12]` is burning ahead of it. Without a reset time there is no bracket. The bars replaced this
text on screen, but it survives as the status button's tooltip and accessibility label, prefixed with
the [binding window](#binding-window)'s short label ("5h 15%[+5]").
[`Sources/AccountTrayCore/GlanceFormat.swift`](../Sources/AccountTrayCore/GlanceFormat.swift),
[`AppDelegate.updateButton`](../Sources/AccountTray/AppDelegate.swift)

### segments (lead / gap / tail)

The three stretches of a gauge, fractions that always sum to 1: `lead` is where spend and clock
agree (`min`), `gap` is their disagreement (`abs`), `tail` is what neither has reached.
`aheadOfPace` says which side the gap falls on — spend outrunning the clock is the alarming
direction. Taking min/max rather than a signed difference is what keeps all three non-negative when
spending runs hot.
[`GlanceFormat.Segments` / `segments`](../Sources/AccountTrayCore/GlanceFormat.swift)

### pace mark

The position of the elapsed-time fraction on a meter, i.e. the boundary of the `gap`.
`GlanceFormat.elapsedFraction` derives it from the reset time and a window length inferred from the
label (`windowSeconds(forLabel:)`, via [window period](#window-period): "5h" → 5 hours, "1d" → 1 day,
"week"/"7d" → 7 days, "month"/"30d" → 30 days, unknown → 5 hours).
[`Sources/AccountTrayCore/GlanceFormat.swift`](../Sources/AccountTrayCore/GlanceFormat.swift)

### status-bar glyph

The rendered menu-bar image: one row per provider, a 10 pt brand mark plus a 24 × 4 pt bar, rows
stacked because the menu bar is scarce horizontally and free vertically. Brand marks are SVG path
data compiled in, not template images (a brand mark that recolours with the system appearance stops
being one).
[`Sources/AccountTray/StatusBarGlyph.swift`](../Sources/AccountTray/StatusBarGlyph.swift)

### popover

The transient `NSPopover` hosting `MenuView`: the account list, per-provider groups, the ＋ button,
refresh, settings and the usage window. Fixed width `Tray.popWidth` (362 pt), height driven by
content.
[`AppDelegate.setupStatusItem`](../Sources/AccountTray/AppDelegate.swift),
[`MenuView.swift`](../Sources/AccountTray/MenuView.swift),
[`TrayTheme.swift`](../Sources/AccountTray/TrayTheme.swift)

### meter / fuel gauge

`MeterBar`, the capsule bar in the popover; it renders the same three
[segments](#segments-lead--gap--tail) as the menu-bar gauge so a window that looks alarming in the
menu bar looks alarming when you open the popover to find out why. "Fuel gauge" is the code's own
informal name for the colour ramp (`Tray.status`), which is keyed by **remaining** fraction: red
below 0.15, amber below 0.35, else green. `Tray.pace` is the same colour lifted toward white for the
gap segment.
[`Sources/AccountTray/TrayTheme.swift`](../Sources/AccountTray/TrayTheme.swift)

### compact metric

The `5h ▮ 78%` element on a collapsed account row: the number and the bar are both "% used", while
the colour is by "% remaining".
[`CompactMetric`](../Sources/AccountTray/TrayTheme.swift),
[`CompactAccountRow.swift`](../Sources/AccountTray/CompactAccountRow.swift)

### expanded row

The account row opened to its full breakdown (windows, resets, buckets, static limits, balance,
manage/sign-out). Tracked by `StatusModel.expandedKey`, which holds a
[pool key](#pool-key).
[`Sources/AccountTray/StatusModel.swift`](../Sources/AccountTray/StatusModel.swift),
[`CompactAccountRow.swift`](../Sources/AccountTray/CompactAccountRow.swift)

### toast

A transient message strip at the bottom of the popover, auto-dismissed after 3.2 s (switch
confirmations, refresh, [reset toast](#reset-toast-distinct-from-a-recovered-notice)).
[`StatusModel.flash`](../Sources/AccountTray/StatusModel.swift)

### window mode

Which panel the single Settings window shows: `.settings` or `.add`. The [usage
window](#the-usage-stats-window) is a *separate* `NSWindow`, because the settings window is pinned
to the popover's width.
[`StatusModel.WindowMode`](../Sources/AccountTray/StatusModel.swift),
[`AppDelegate.openSettings` / `openStats`](../Sources/AccountTray/AppDelegate.swift)

### design tokens

The `Tokens` struct: the light/dark colour palette (surfaces, hairlines, accent, green/amber/red)
the whole UI draws from, mirroring the prototype's CSS. See
[`DESIGN.md`](../DESIGN.md) for the type scale and palette this derives from.
[`Sources/AccountTray/TrayTheme.swift`](../Sources/AccountTray/TrayTheme.swift)

---

## The usage (stats) window

Everything here is mined from the agent CLIs' **local** session logs; nothing is sent anywhere.

### agent CLI

`AgentCLI`: `claudeCode`, `codex`, `antigravity`, `geminiCLI` — the log sources, deliberately a separate enum from
[`ProviderID`](#provider-id) (there is no DeepSeek CLI log), mapped back to provider identity only
for drawing the chip. `antigravity` reads generation accounting from the CLI's SQLite/protobuf
conversation databases. `geminiCLI` remains the legacy JSONL source and is labelled accordingly.
[`Sources/AccountTrayCore/stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift),
[`StatsView.providerID`](../Sources/AccountTray/StatsView.swift)

### session

One transcript / rollout file rolled into a `SessionStat`: id, start/end, tokens, per-model split,
tool calls, peak context. Claude sessions come from `~/.claude/projects/**/<sessionId>.jsonl`, Codex
from `~/.codex/sessions/**.jsonl`, Antigravity from
`~/.gemini/antigravity-cli/conversations/*.db`, and legacy Gemini from
`~/.gemini/tmp/*/chats/*.jsonl`.
[`stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift),
[`stats/UsageStatsScanner.swift`](../Sources/AccountTrayCore/stats/UsageStatsScanner.swift)

### subagent thread

A Codex sub-session that gets its own rollout file (`thread_source == "subagent"`, or a
`source.subagent` payload). Counted as `subagentSessions`, not `sessions`, so the session count is
not inflated and per-session averages are not deflated. Claude Code logs subagent turns *inside* the
parent transcript, so its sub-sessions are simply folded in.
[`stats/CodexRolloutParser.swift`](../Sources/AccountTrayCore/stats/CodexRolloutParser.swift),
[`stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift)

### runs

`sessions + subagentSessions`, the denominator for per-session averages: averages should describe
agent runs, not only user-started ones.
[`CLIStats.runs`](../Sources/AccountTrayCore/stats/UsageStats.swift)

### token totals

`TokenTotals`, normalised to a **disjoint** convention across CLIs: `input` is uncached prompt
tokens only, `cacheRead` / `cacheWrite5m` / `cacheWrite1h` counted separately, `output` includes
`reasoning` (tracked as a subset, never added to `total`). Claude's logs are already disjoint; the
Codex parser subtracts `cached_input_tokens` before filling this in.
[`stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift)

### API-equivalent cost

What a session's tokens *would* bill at published list prices, not what a subscription actually
charged. Rates are USD per **million** tokens; Anthropic's are built in, and cache rates default to
0.1× / 1.25× / 2× of input when unspecified.
[`stats/ModelPricing.swift`](../Sources/AccountTrayCore/stats/ModelPricing.swift)

### measured cost

A cost the CLI recorded itself (Claude's `cost-state.totalCostUSD`). It wins over the pricing table
wherever a transcript has it (`SessionCost.measured`).
[`stats/ClaudeTranscriptParser.swift`](../Sources/AccountTrayCore/stats/ClaudeTranscriptParser.swift),
[`stats/ModelPricing.swift`](../Sources/AccountTrayCore/stats/ModelPricing.swift)

### unpriced model / session

A model with no rate in the table (OpenAI's and Google's are deliberately absent rather than
guessed). Its tokens are counted but excluded from `costUSD`, and the window names the models. Rates
can be added per million tokens in `~/.config/account-tray/pricing.json`; lookup is longest-prefix,
so `claude-opus-5` matches a dated `claude-opus-5-20260401`.
[`stats/ModelPricing.swift`](../Sources/AccountTrayCore/stats/ModelPricing.swift)

### recorded model time

Summed `measuredAPIDurationMs`, i.e. only what a CLI logged itself (Claude's
`cost-state.totalAPIDuration`). Codex and Gemini CLI log none, and the UI says "not recorded by
these CLIs" rather than inferring it from wall-clock gaps. **Coverage** is the share of runs that
carried such a figure.
[`stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift),
[`Sources/AccountTray/StatsView.swift`](../Sources/AccountTray/StatsView.swift)

### peak context

`maxContextTokens`: the largest prompt actually sent in a session (input + cache read + cache
write), *not* the model's context ceiling. The window shows its average per CLI ("avg peak prompt").
[`stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift),
[`StatsView.metricGrid`](../Sources/AccountTray/StatsView.swift)

### scan cache

Per-file parse results keyed by `(size, mtime)` in an envelope stamped `version: 2`, so a rescan
only re-reads files that grew or appeared. `filesScanned` vs `reparsedFiles` reports the split. The
scanner takes the cache file as a `cacheURL`; the app is what points it at
`~/.config/account-tray/usage-stats-cache.json`.
[`stats/UsageStatsScanner.swift`](../Sources/AccountTrayCore/stats/UsageStatsScanner.swift),
[`StatsModel.defaultCacheURL`](../Sources/AccountTray/StatsModel.swift)

### summary snapshot

`UsageStatsSnapshot`: the last completed scan's rolled-up `UsageStatsSummary` for *every*
[range](#range), stamped `version: 1`, in `~/.config/account-tray/usage-stats-summary.json` (next to
the scan cache; the path is injected as `summaryURL`). `StatsModel` reads it at init, so the window
shows numbers the moment it opens after a relaunch and says "Updating…" while the background scan
replaces them. A cancelled scan never overwrites it, and a `today` entry taken on an earlier
calendar day is dropped rather than shown.
[`stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift),
[`StatsModel.defaultSummaryURL`](../Sources/AccountTray/StatsModel.swift)

### range

`UsageStatsRange`: `today`, `week` (7 days), `month` (30 days), `all` — the reporting period chosen
in the usage window's header picker and passed to `UsageStatsSummary.build(range:)`. It filters every
total, the per-CLI cards included. Bounded ranges are local calendar days, today included (`week`
starts at midnight six days ago). The choice is remembered in `UserDefaults` (`usageStatsRange`).
[`stats/UsageStats.swift`](../Sources/AccountTrayCore/stats/UsageStats.swift),
[`StatsView.header`](../Sources/AccountTray/StatsView.swift)

### per-session attribution

How a [session](#session) is placed in a [range](#range): it counts, whole, in the range it
**started** in (`SessionStat.start`), even when it ran on past the range's start. A session opened
yesterday evening and still running is not in "Today". Exact per-day totals would need the parsers
to emit per-day token buckets — a scan-cache version bump and a full reparse — and were deliberately
left out.
[`UsageStatsRange`](../Sources/AccountTrayCore/stats/UsageStats.swift)

### since

The oldest session start seen *within the selected [range](#range)*, i.e. the span the totals
actually cover. The header shows it only for `all`; a bounded range names its span in the picker.
[`UsageStatsSummary`](../Sources/AccountTrayCore/stats/UsageStats.swift)

### hero tile (UI-only)

The three headline numbers at the top of the usage window: TOKENS, COST, MODEL TIME.
[`StatsView.hero`](../Sources/AccountTray/StatsView.swift)

---

## Build and release

### version

A single integer in the `VERSION` file. It is always stamped into
`CFBundleShortVersionString`; `CFBundleVersion` takes it too unless `BUILD_ID` overrides it (a
[snapshot release](#snapshot-release) passes `<VERSION>.<commit count>`). Bump `VERSION` in the same
change as any non-minor code change.
[`VERSION`](../VERSION), [`packaging/bundle.sh`](../packaging/bundle.sh)

### build id

`CFBundleVersion`. macOS requires a period-separated list of integers, which is why a snapshot build
is `4.318` (VERSION plus `git rev-list --count HEAD`, i.e. every commit reachable from the pushed
commit, merged side branches included — monotonic across a VERSION bump) and not `4+g2ed4ef6`. The
sha is carried separately in `ATSnapshotCommit`, and the three are joined again for display by
`AccountTrayCore.displayVersion` — Settings reads `AccountTray v4 · build 4.318 (snapshot 2ed4ef6)`,
versus a bare `AccountTray v4` for a versioned build (whose build id equals `VERSION` and is therefore
left out), and `AccountTray dev` when run unbundled. The line is selectable, for pasting into a bug
report.
[`packaging/bundle.sh`](../packaging/bundle.sh),
[`Sources/AccountTrayCore/Version.swift`](../Sources/AccountTrayCore/Version.swift)

### versioned release

On a green push to `main`, CI cuts `v<VERSION>` through the Forgejo releases API **only if that tag
is not published yet**; docs/CI-only commits therefore release nothing. `workflow_dispatch` on
`main` re-runs the same job by hand. This is the stable channel: it is not a pre-release, so it is
what `GET /releases/latest` resolves to.
`.forgejo/workflows/ci.yml` (removed on the move to GitHub)

### snapshot release

The rolling pre-release channel: one release on the fixed `snapshot` tag, deleted and re-created on
the pushed commit by every green push to `main`. Assets are named without a version
(`AccountTray-snapshot.zip`, `AccountTray-snapshot.dmg`, and a `snapshot.json` sidecar carrying the
[build id](#build-id), commit and sha256s) so
`https://github.com/artmsh/accounttray/releases/download/snapshot/<name>` stays valid across every
re-publish — that URL resolves by (tag, asset name), unlike `/attachments/<uuid>` or anything built
from a release id, both of which are minted fresh each time. It is flagged `prerelease`, which is
what keeps it out of `GET /releases/latest`. Moving the tag requires deleting the release *and then*
the git tag: the releases API never deletes a tag, and creating a release over an existing tag
silently leaves the ref where it was. (Unrelated to the [Codex rate-limit snapshot](#snapshot-codex).)
`.forgejo/workflows/snapshot.yml` (removed on the move to GitHub)

### ad-hoc signed

`codesign -s -`, the default local signing, and the fallback for snapshots and releases whose
signing secrets are absent. It yields a new code identity per build, which is why keychain ACLs
stop matching and the [vault](#vault) exists. The alternatives set `CODESIGN_IDENTITY`: the
Apple Development cert (snapshots — stable, not notarizable) or a Developer ID identity plus
notarization (releases).
[`packaging/bundle.sh`](../packaging/bundle.sh), [`docs/DISTRIBUTION.md`](DISTRIBUTION.md)

### UI-testing mode

`--uitesting` swaps in an in-memory secret store and a throwaway config file so an XCUITest run
never touches the real Keychain, the real config, or the provider-native locations.
[`Sources/AccountTray/AppEnv.swift`](../Sources/AccountTray/AppEnv.swift)

### hermetic test defaults

Inside `swift test` (detected by XCTest being loaded, `AppEnv.isUnitTesting`) every `AppEnv`
default is a throwaway: in-memory pool and native stores, no vault, a per-process scratch config,
alert state and [native locations](#native-locations), and an `OfflineHTTPClient` that refuses every
request. App-target tests still build their models over a `TestSandbox` so they can assert on what
was written; the defaults are the backstop for the one a test forgets. Before this, launching an
`AppDelegate` in a test refreshed the user's real accounts, which could rotate a real Claude refresh
token.
[`Sources/AccountTray/AppEnv.swift`](../Sources/AccountTray/AppEnv.swift),
[`Tests/AccountTrayAppTests/TestSandbox.swift`](../Tests/AccountTrayAppTests/TestSandbox.swift)

---

## Known drift (README vs code)

Where these disagree, the code is what ships.

1. **"1w" is a UI label; the parsers say "7d".** README's provider table says "5h / 1w windows"; the
`Window.label` values produced are `"5h"` and `"7d"`, and only the compact row prints "1w".
[`parsers/ClaudeUsageParser.swift`](../Sources/AccountTrayCore/parsers/ClaudeUsageParser.swift),
[`CompactAccountRow.swift`](../Sources/AccountTray/CompactAccountRow.swift)

2. **"Credentials live in the macOS Keychain pool" is the default, not the whole story.** With
`vault.json` present, the app pool lives in the vault and the keychain is used only for
provider-native items. [`AppEnv.secretStore`](../Sources/AccountTray/AppEnv.swift)

3. **`Provider.currentActiveEmail()` is not what detects the active account.**
`ClaudeProvider.currentActiveEmail()` returns the sentinel string `"active"` rather than an email.
Active-account detection goes through [`ActiveDetector`](#active-account) instead; the protocol
method has no call site outside the implementations themselves (`grep -rn currentActiveEmail Sources
Tests`).
[`providers/ClaudeProvider.swift`](../Sources/AccountTrayCore/providers/ClaudeProvider.swift)
