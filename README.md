# AccountTray

[![CI](https://github.com/artmsh/accounttray/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/artmsh/accounttray/actions?workflow=ci.yml)
[![Releases](https://img.shields.io/badge/releases-Forgejo-blue)](https://github.com/artmsh/accounttray/releases)
[![Platform](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6-orange?logo=swift)](https://swift.org)

A native macOS menu-bar "quota cockpit" for people juggling multiple AI-coding accounts.
Track plan, quota windows (5h / daily / weekly / monthly) + reset timings, extra usage / spend / balance, and the active
account across **Claude Code**, **Codex**, **Antigravity**, **DeepSeek**, and the API-key accounts —
**Anthropic API**, **OpenAI API**, **OpenRouter** and **Vercel AI Gateway** — and hot-swap the
active Claude / Codex account when one taps out.

![AccountTray popover](docs/screenshots/popover.png)

The menu-bar glance is image-only: a bar for Claude and one for Codex, each the active account's
binding window — an exhausted weekly or monthly allowance wins over an idle 5-hour one, otherwise the
most-used window — recoloured green → amber → red as it depletes, with a pace mark where the clock
has got to. The textual reading — `5h 22%[+23]`, the window, spend and a pace bracket — is the
button's tooltip and accessibility label. Below, the glyph as the app rasterizes it, at 8× (the status item can sit under
the notch, where it cannot be photographed):

![Menu-bar glance](docs/screenshots/glance.png)

Switching swaps live credentials, so it asks first; usage that just reset surfaces as a toast.
Antigravity shows its rolling per-model buckets, DeepSeek its pay-as-you-go balance, and accounts
without a token yet read as "unavailable":

![States](docs/screenshots/states.png)

## Features

- **Glanceable menu bar** — stacked bars on the active Claude and Codex accounts' binding windows
  (whichever window actually limits the account), system-adaptive; `window %[±pace]` in the tooltip
  and the accessibility label.
- **Per-provider groups** — minimal rows with inline 5h / 1w (1m on Free ChatGPT) fuel-gauge
  meters and a `↺N` chip for banked Codex usage-limit resets; tap to expand the full breakdown
  (windows, reset times, banked resets with the soonest expiry, extra usage / credit balance,
  manage / sign-out).
- **Confirmed switching** — flip the active Claude / Codex account; a confirm step guards the
  live-credential swap, then a toast confirms.
- **In-app OAuth** — add an account → browser hand-off → token captured into the macOS Keychain
  (Claude manual-code, Codex / Antigravity loopback). On macOS 15+ the email field suggests the
  addresses your other accounts already use, minus the ones the chosen provider already has.
- **API keys** — paste a key for DeepSeek, the Anthropic or OpenAI platform API, OpenRouter or
  Vercel AI Gateway; every one but DeepSeek is verified against the provider before it is stored,
  so a typo fails in the panel instead of becoming an account that never reports.
- **"Usage needs an admin API key"** — Anthropic and OpenAI put spend behind an admin credential,
  and OpenRouter puts the balance behind a management key. A plain key is still a real account: the
  row says in one quiet line which key kind the missing reading would need, and never shows an
  error or retries.
- **Quota alerts** — opt-in system notifications when a window crosses 70 % (warning) or
  90 % (critical) used — or, for a DeepSeek balance, when it reaches zero — one per metric,
  with a recovered notice when it resets; toggled in Settings.
- **Global usage window** (chart icon) — lifetime totals mined from the agent CLIs' own local
  session logs: tokens, API-equivalent cost, recorded model time, session counts per CLI
  (Codex subagent threads counted separately), average tool calls per session, median/mean
  session length, and average peak context.
- **Keychain-free credential pool** (optional) — point AccountTray at a Bitwarden-compatible
  vault (self-hosted Vaultwarden) and it logs in non-interactively at launch, so an unsigned build
  stops re-prompting for its own Keychain items after every update. See
  [`docs/VAULT.md`](docs/VAULT.md).
- **Dark / light** — built on the system material + token palette.
- Self-contained: no `clz` / `cb` / provider CLIs needed at runtime.

## Install

Grab the latest `.dmg` or `.zip` from [**Releases**](https://github.com/artmsh/accounttray/releases),
move `AccountTray.app` to `/Applications`, and launch it — it lives in the menu bar (no Dock icon).

Or take the **snapshot**: one rolling pre-release, rebuilt from `main` on every green push. Its
download URLs are stable, so they can be scripted or pinned in a nix flake:

```sh
curl -LO https://github.com/artmsh/accounttray/releases/download/snapshot/AccountTray-snapshot.dmg
# .zip and a snapshot.json sidecar (version, commit, sha256s) sit beside it
curl -s https://github.com/artmsh/accounttray/releases/download/snapshot/snapshot.json | jq .
```

The snapshot is marked pre-release, so `releases/latest` keeps pointing at the newest `v<N>`.
Settings shows a snapshot build as `AccountTray v5 · build 5.96 (snapshot 2ed4ef6)` — the same build
number the snapshot release is titled with — where a released one just shows `AccountTray v5`.
It is replaced in place on each push, so expect a download 404 for the few seconds of the
re-upload. A publish that fails mid-way leaves the channel empty or partly uploaded until the run is
re-run or the next green push to `main` replaces it; `snapshot.json` is uploaded last, so its
absence is the signal that the assets beside it are not a finished publish
(see `docs/DISTRIBUTION.md`).

**Auto-install every snapshot.** A LaunchAgent can keep `/Applications/AccountTray.app` on the
snapshot channel, checking every 10 minutes (and at login):

```sh
packaging/accounttray-update-agent.sh install     # links ~/.local/bin/accounttray-update, loads the agent
packaging/accounttray-update-agent.sh status      # launchd state + last log lines
packaging/accounttray-update-agent.sh uninstall   # unloads the agent, removes the plist and the link
```

Run `install` from the checkout you keep: `~/.local/bin/accounttray-update` is a symlink into it.
Each run compares `snapshot.json`'s `shortCommit` with the installed bundle's `ATSnapshotCommit`
and exits without touching anything when they match. Otherwise it downloads the zip, checks its
sha256 against the sidecar, unpacks it with `ditto` next to the target, requires
`codesign --verify --deep --strict` (ad-hoc and stably-signed builds both pass) and the expected
bundle id and commit, then swaps the bundle in and strips quarantine. Any failure leaves the
installed app as it was and is retried on the next run. Everything is logged to
`~/Library/Application Support/AccountTray/update.log` (**not** `~/Library/Logs`: a disk
cleaner swept that directory on 2026-09-20 and took the log with it).

- **Relaunch.** If the replaced build was running, the updater stops exactly the pids whose
  executable is `/Applications/AccountTray.app/Contents/MacOS/AccountTray` and opens the new one.
  Dev builds and other copies are never signalled, and nothing is quit by name. If AccountTray was
  not running, the new build is installed and left stopped.
- **Channel switch.** A versioned release carries no `ATSnapshotCommit`, so with the agent loaded,
  an installed `v<N>` is replaced by the snapshot. Uninstall the agent to stay on releases.
- **Keychain prompts.** Load the agent only once snapshots are stably signed (the
  `SNAPSHOT_SIGNING_P12_*` secrets, see `docs/DISTRIBUTION.md`); an ad-hoc snapshot is a new
  identity each build, so every auto-install would re-prompt for Keychain items AccountTray does
  not keep in the vault. A change of signing identity is logged as a `note:` line.
- **By hand.** `accounttray-update --dry-run` downloads, unpacks and verifies in a hidden
  staging dir inside the target directory (which proves it is writable), then removes it without
  swapping. `--target-dir DIR` installs somewhere other than `/Applications`, `--force` reinstalls
  the current commit, and `--no-relaunch` never stops or starts the app; a build left running that
  way keeps executing from a bundle that has been deleted, so restart it yourself.
  `accounttray-update --help` lists the rest. `packaging/test-accounttray-update.sh` runs its
  hermetic tests.
- **Reading `quit.log`.** An update restart is a SIGTERM, so it shows up in
  `~/Library/Application Support/AccountTray/quit.log` as `killed by SIGTERM` at the same second
  as a `restarted:` line in `update.log`. Both logs moved out of `~/Library/Logs/AccountTray`
  because a disk cleaner deletes that tree; an agent installed before the move keeps writing
  `update.stderr.log` to the old path until `packaging/accounttray-update-agent.sh install` is
  re-run, which re-renders the plist.

> Versioned releases are **ad-hoc signed** until Developer ID signing is set up; the snapshot
> channel is signed with a stable Apple Development identity once its secrets are set (see
> `docs/DISTRIBUTION.md`). Neither is notarized, so on first launch right-click → Open (or allow
> it in System Settings → Privacy & Security). A stable signature keeps Keychain "Always Allow"
> and launch-at-login across updates; ad-hoc builds re-prompt for Keychain access after each
> update. Moving the credential pool to a vault ([`docs/VAULT.md`](docs/VAULT.md)) removes the
> prompts for AccountTray's own items without a signing identity.

Or install the same prebuilt app with **Nix** (Apple Silicon only — the release binary is
arm64, and nixpkgs 26.11 has dropped `x86_64-darwin`):

```sh
nix profile install git+https://github.com/artmsh/accounttray
```

Nix installs skip the Gatekeeper prompt — `/nix/store` files carry no quarantine flag. See
[`docs/NIX.md`](docs/NIX.md) for flake-input usage, the rolling-snapshot channel, and how to
refresh the pinned release hash. The flake **installs a release build; it does not compile
AccountTray from source** (nixpkgs' Swift is 5.10.1 and cannot handle this package).

Or build from source:

```sh
./packaging/bundle.sh && open AccountTray.app
```

## Usage stats

The usage window reads `~/.claude/projects/**.jsonl`, `~/.codex/sessions/**.jsonl`, Antigravity's
`~/.gemini/antigravity-cli/conversations/*.db`, and legacy Gemini CLI JSONL directly — nothing is
sent anywhere. Antigravity generation accounting is decoded from the SQLite protobuf records; the
old source remains a separate "Gemini CLI (legacy)" row. The first scan reads every transcript; results
are cached per file by size+mtime in `~/.config/account-tray/usage-stats-cache.json`, so later
opens are incremental and near-instant.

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

## Deep links

`open 'accounttray://<route>'` drives the app from Raycast, Shortcuts or scripts:

| Route | Does |
|---|---|
| `popover` | toggle the menu-bar popover |
| `refresh` | refresh every account's quota |
| `stats` / `stats?rescan=1` | open the usage window / and rescan transcripts |
| `settings` | open Settings |
| `add` / `add?provider=codex` | open add-account, optionally on that provider |
| `switch?provider=claude&email=you@example.com` | ask to switch; you still confirm in the popover |

Unknown or malformed links are logged and ignored.

## Configure

Accounts live in `~/.config/account-tray/config.json` as `{provider, email}` pairs; credentials
live in the app's own macOS Keychain pool (`dev.corevector.accounttray`). Add accounts via the
menu-bar **＋** → provider → browser sign-in, or → API key for the key-based providers. Switching writes the provider's native location
(Claude Keychain item — merged to preserve the sibling `mcpOAuth` tokens; Codex `auth.json`,
written atomically), after first saving the departing account's CLI-refreshed tokens back into the
pool. A Claude account that is also Claude Code's current login is never refreshed out from under
it: AccountTray adopts Claude Code's newer tokens instead, and when both copies have expired it
refreshes once and writes the new pair back into Claude Code's item.

**Antigravity project quota (optional, config.json only):** set `gcpProject` on an Antigravity account entry
to add a static RPM/RPD/TPM/TPD panel — GCP-project ceilings from `serviceusage.googleapis.com`,
distinct from the rolling per-model quota shown by default. Needs the account's Google identity
to have `roles/serviceusage.serviceUsageConsumer` on that project; a `403` there just omits the
panel (not an error).
```json
{"provider": "gemini", "email": "you@example.com", "gcpProject": "your-gcp-project-id"}
```

Antigravity is Google's replacement for Gemini CLI. The account stays stored under the `gemini`
provider id (config, pool key, alert state), so existing accounts carry over. On macOS AccountTray
prefers the access token that `agy` owns and rotates in its `gemini` / `antigravity` Keychain item;
it never refreshes or writes that grant. The older pooled credential remains a compatibility fallback.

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

## Versioning & releases

The project uses a **single integer version** (`VERSION` file, starting at `1`). Bump it in the
same change as any **non-minor code change**:

```sh
echo $(( $(cat VERSION) + 1 )) > VERSION
```

There are two release channels, and they never interfere:

**Versioned** (`v<VERSION>`, `.forgejo/workflows/ci.yml`). On a green push to `main`, CI cuts a
release **only when `v<VERSION>` isn't published yet** — so docs/CI-only commits (which leave
`VERSION` untouched) don't release. The release job builds the `.app`, packages `.zip` + `.dmg`,
compiles notes from the commit messages since the previous `v*` tag, and publishes through the
Forgejo releases API. Minor changes ride along into the next bump. `workflow_dispatch` on `main`
re-runs the same job by hand if a run failed after the bump landed.

**Snapshot** (`snapshot`, `.forgejo/workflows/snapshot.yml`). Every green push to `main` deletes and
re-creates one rolling pre-release on the fixed `snapshot` tag, pointing at the pushed commit, with
version-free asset names (`AccountTray-snapshot.zip`, `AccountTray-snapshot.dmg`, `snapshot.json`).
It is a pre-release, so `GET /releases/latest` still resolves to the newest `v<VERSION>`. Snapshot
builds keep `CFBundleShortVersionString = <VERSION>` and set `CFBundleVersion = <VERSION>.<commit
count>` plus a private `ATSnapshotCommit` key, so they stay valid to macOS while remaining
individually identifiable.

The Nix flake pins `packages.default` to the newest `v<VERSION>` release (`nix/pin.json`); bumping
`VERSION` therefore means repinning it — see [`docs/NIX.md`](docs/NIX.md).

## Development

```sh
swift build           # build
swift test            # unit tests (Core + app logic); no network, vault, real credentials or $HOME writes
./packaging/bundle.sh # build + version-stamp + sign AccountTray.app (ad-hoc unless CODESIGN_IDENTITY)
./packaging/test-signing.sh # E2E of the CI signing path with a throwaway self-signed identity
./packaging/notarize.sh # notarize + staple a Developer-ID-signed AccountTray.app (see docs/DISTRIBUTION.md)

nix develop           # release/packaging tooling (jq, curl, shellcheck, xcodegen) — no Swift:
                      # the Swift toolchain is your Xcode, see docs/NIX.md

# UI end-to-end test (needs an interactive automation session — local only, not in CI):
xcodegen generate
xcodebuild test -project AccountTray.xcodeproj -scheme AccountTrayUITestHost \
  -destination 'platform=macOS' CODE_SIGN_IDENTITY=-
```

**Layout** — `Sources/AccountTrayCore` is a pure, fully-tested library (models, OAuth builders,
parsers, Keychain pool, usage coordinator, active-account writer, quota-alert evaluator +
coordinator). `Sources/AccountTray` is the
SwiftUI app: `TrayTheme` (design tokens + primitives + the `UsageReport`→view `RowVM`),
`CompactAccountRow`, `MenuView` (the popover), `AddAccountPanel` / `AddAccountFlow`,
`SwitchOverlays`, `SettingsView`, `AppShell` (menu-bar glance + window router). The UI is
recreated from a [claude.ai/design](https://claude.ai/design) prototype.

The domain vocabulary — account, pool key, window, bucket, glance, subagent thread and the
rest — is defined term by term, with the file each one lives in, in
[`docs/GLOSSARY.md`](docs/GLOSSARY.md).

CI (`.forgejo/workflows/ci.yml`) runs the unit suite on every push / PR, on the self-hosted
`mac` Forgejo runner — a host runner, so it uses the machine's own Swift / Xcode rather than a
`setup-xcode` step. `AccountTray.xcodeproj` is generated from `project.yml` via
[xcodegen](https://github.com/yonaskolb/XcodeGen) and is not committed.
