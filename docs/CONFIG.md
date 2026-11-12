# Configuration

What AccountTray stores, where, and the optional knobs that only exist as files.

## Accounts and credentials

Accounts live in `~/.config/account-tray/config.json` as `{provider, email}` pairs; credentials
live in the app's own macOS Keychain pool (`dev.corevector.accounttray`), or in a Bitwarden-compatible
vault when one is configured (see [`VAULT.md`](VAULT.md)). Add accounts via the menu-bar **＋** →
provider → browser sign-in, or → API key for the key-based providers.

If this file cannot be read or decoded, AccountTray reports the problem in the popover and
Settings and pauses configuration changes. Repair the file shown in Settings, then choose
**Reload configuration**. The failed load never replaces the file with empty accounts or defaults.

Switching writes the provider's native location (Claude Keychain item — merged to preserve the
sibling `mcpOAuth` tokens; Codex `auth.json`, written atomically), after first saving the departing
account's CLI-refreshed tokens back into the pool. A Claude account that is also Claude Code's
current login is never refreshed out from under it: AccountTray adopts Claude Code's newer tokens
instead, and when both copies have expired it refreshes once and writes the new pair back into
Claude Code's item.

## Providers

| Provider | Quota source | Switchable |
|----------|--------------|:----------:|
| Claude Code | `/api/oauth/usage` + `/profile` (5h / 1w windows + extra usage) | ✅ |
| Codex | live `chatgpt.com/backend-api/wham/usage` (+ `/wham/rate-limit-reset-credits` when resets are banked), else local `~/.codex/logs_2.sqlite` rate-limits | ✅ |
| Antigravity | `retrieveUserQuotaSummary` (Gemini + Claude/GPT 5h/weekly); model and legacy fallbacks | — |
| DeepSeek | `api.deepseek.com/user/balance` (pay-as-you-go) | — |
| Anthropic API | `/v1/organizations/cost_report` month-to-date spend — **admin credential only**; a plain key reports none | — |
| OpenAI API | `/v1/organization/costs` + `/spend_limit` month-to-date spend against the enforced cap — **admin key only** | — |
| OpenRouter | `/api/v1/key` spend + that key's cap; balance from `/api/v1/credits` — **management key only** | — |
| Vercel AI Gateway | `/v1/credits` balance + spend to date (any gateway key) | — |

API keys report money, not quota windows: there is no plan-window analogue for an API key, so those
rows show spend and balance only. The metered Vercel `/v1/report` endpoint ($5 per 1,000 queries) is
never called.

### Antigravity

Antigravity is Google's replacement for Gemini CLI. The account stays stored under the `gemini`
provider id (config, pool key, alert state), so existing accounts carry over. AccountTray signs in
with Antigravity's own OAuth client and owns the grant: it refreshes the token and stores it in its
pool, and never reads `agy`'s sign-in or launches `agy`, so any number of accounts work whether or
not `agy` is installed. Google has banned accounts for third-party use of that client; that risk is
accepted. An account signed in by an older build holds a Gemini CLI grant, which reads the plan
but is refused every quota call. Its row reads as failed until it is signed in again.

**Project quota (optional, `config.json` only).** Set `gcpProject` on an Antigravity account entry
to add a static RPM/RPD/TPM/TPD panel — GCP-project ceilings from `serviceusage.googleapis.com`,
distinct from the rolling per-model quota shown by default. Needs the account's Google identity
to have `roles/serviceusage.serviceUsageConsumer` on that project; a `403` there just omits the
panel (not an error).

```json
{"provider": "gemini", "email": "you@example.com", "gcpProject": "your-gcp-project-id"}
```

## Usage window

The usage window reads `~/.claude/projects/**.jsonl`, `~/.codex/sessions/**.jsonl`, Antigravity's
`~/.gemini/antigravity-cli/conversations/*.db`, and legacy Gemini CLI JSONL directly — nothing is
sent anywhere. Antigravity generation accounting is decoded from the SQLite protobuf records; the
old source remains a separate "Gemini CLI (legacy)" row.

Two files sit next to `config.json`:

- `~/.config/account-tray/usage-stats-cache.json` — per-file parse results keyed by size+mtime, so
  only the first scan reads every transcript and later ones are incremental
  ([scan cache](GLOSSARY.md#scan-cache)).
- `~/.config/account-tray/usage-stats-summary.json` — the last completed scan's totals for every
  range, shown the moment the window opens while a background rescan runs
  ([summary snapshot](GLOSSARY.md#summary-snapshot)).

Both are caches: deleting them only costs one full rescan.

### Pricing

Cost is **API-equivalent** — what the tokens would bill at published list prices, not what a
subscription actually charged. Anthropic rates are built in (and Claude Code's own recorded
`totalCostUSD` wins whenever a transcript has it); models with no published rate we can cite
(OpenAI/Google) are counted in tokens but reported as *unpriced*. To include them, add rates
per million tokens to `~/.config/account-tray/pricing.json`:

```json
{ "gpt-5-codex": { "input": 1.25, "output": 10.0, "cacheRead": 0.125 } }
```

`cacheRead` / `cacheWrite5m` / `cacheWrite1h` are optional and default to 0.1× / 1.25× / 2× input.

"Model time" only counts what a CLI recorded itself (Claude Code's `totalAPIDuration`); Codex,
Antigravity and Gemini CLI log none, and the window says so rather than guessing from wall-clock gaps.
