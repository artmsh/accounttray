# AccountTray

[![Releases](https://img.shields.io/badge/releases-GitHub-blue)](https://github.com/artmsh/accounttray/releases)
[![Platform](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6-orange?logo=swift)](https://swift.org)

A native macOS menu-bar "quota cockpit" for people juggling multiple AI-coding accounts.
Track plan, quota windows (5h / daily / weekly / monthly) + reset timings, extra usage / spend / balance, and the active
account across **Claude Code**, **Codex**, **Antigravity**, **DeepSeek**, and the API-key accounts —
**Anthropic API**, **OpenAI API**, **OpenRouter** and **Vercel AI Gateway** — and hot-swap the
active Claude / Codex account when one taps out.

![AccountTray popover](docs/screenshots/popover.png)

The menu-bar glance is image-only: one bar each for Claude and Codex, on the active account's
binding window, recoloured green → amber → red as it depletes, with a pace mark. The text reading
(`5h 22%[+23]`, spend, pace) is the tooltip and accessibility label. Shown at 8× as the app
rasterizes it (the status item can sit under the notch, where it cannot be photographed):

![Menu-bar glance](docs/screenshots/glance.png)

Switching asks first; a reset surfaces as a toast. Antigravity shows its per-model pools, DeepSeek its
balance, and an account without a token reads "unavailable":

![States](docs/screenshots/states.png)

## Features

- **Glanceable menu bar** — stacked bars on the active Claude and Codex accounts' binding windows
  (an exhausted weekly or monthly allowance wins over an idle 5-hour one, otherwise the most-used
  window); `window %[±pace]` in the tooltip and accessibility label.
- **Per-provider groups** — rows with inline 5h / 1w (1m on Free ChatGPT) meters and a `↺N` chip
  for banked Codex resets; tap to expand windows, reset times, banked resets with the soonest
  expiry, extra usage / credit balance, manage / sign-out.
- **Confirmed switching** — flip the active Claude / Codex account; a confirm step guards the
  live-credential swap, then a toast confirms.
- **In-app OAuth** — browser hand-off, token captured into the Keychain (Claude manual-code,
  Codex / Antigravity loopback); on macOS 15+ the email field suggests your other accounts' addresses.
- **API keys** — DeepSeek, Anthropic / OpenAI platform, OpenRouter, Vercel AI Gateway; all but
  DeepSeek are verified before they are stored. Where spend needs an admin or management key, a
  plain key is still an account: the row says which key the missing reading needs, without error.
- **Quota alerts** — opt-in notifications at 70 % / 90 % used (or a DeepSeek balance at zero), one
  per metric, plus a recovered notice.
- **Usage window** — token, cost and session totals from the agent CLIs' local logs (see below).
- **Keychain-free credential pool** (optional) — a Bitwarden-compatible vault instead of the
  Keychain, so unsigned builds stop re-prompting ([`docs/VAULT.md`](docs/VAULT.md)).
- **Dark / light**, and self-contained: no `clz` / `cb` / provider CLIs needed at runtime.

## Install

- **Release** — the `.dmg` or `.zip` from [Releases](https://github.com/artmsh/accounttray/releases), into
  `/Applications`. Not notarized: right-click → Open on first launch.
- **Snapshot** — rebuilt from every green push to `main`, Apple Development-signed:
  `curl -LO https://github.com/artmsh/accounttray/releases/download/snapshot/AccountTray-snapshot.dmg`.
  `packaging/accounttray-update-agent.sh install` keeps `/Applications` on it automatically.
- **Nix** (Apple Silicon) — `nix profile install git+https://github.com/artmsh/accounttray` installs the
  prebuilt release; see [`docs/NIX.md`](docs/NIX.md).
- **Source** — `./packaging/bundle.sh && open AccountTray.app`.

Channels, the auto-installer, signing, Gatekeeper and versioning:
[`docs/DISTRIBUTION.md`](docs/DISTRIBUTION.md).

## Usage window

The chart icon opens a window of totals mined from the agent CLIs' own session logs (Claude Code,
Codex, Antigravity, legacy Gemini CLI) for a range picked in its header — today, 7 days, 30 days or
all time: tokens, API-equivalent cost, recorded model time, sessions per CLI (Codex subagent threads
counted separately), tool calls per session, session length and peak context. Nothing leaves the
machine. It opens on the last scan's saved totals and says "Updating…" while an incremental rescan
runs. Sources, cache files and `pricing.json` for unpriced models: [`docs/CONFIG.md`](docs/CONFIG.md#usage-window).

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

Accounts are `{provider, email}` pairs in `~/.config/account-tray/config.json`, added from the
menu-bar **＋**; credentials sit in the app's Keychain pool or a vault. Provider quota sources,
switching semantics, the optional Antigravity `gcpProject` panel and usage pricing:
[`docs/CONFIG.md`](docs/CONFIG.md).

A Codex or Antigravity login that switchyard has imported is the
router's to refresh: turn on **Refreshed by switchyard** under the account in Settings (or set
`"refreshedBy": "switchyard"` on its `config.json` entry). AccountTray then never spends that
grant's refresh token. With a `switchyard` block in `config.json` (router URL and delegation key
file), a marked Codex account holds a router-minted delegation that refreshes at the router, so
**Use** and switch.yard work on the same login at once; without it the account is read-only and has
no **Use** ([`docs/CONFIG.md`](docs/CONFIG.md#refreshed-by-switchyard-router-owned-accounts)).

## Development

```sh
swift build           # build
swift test            # unit tests (Core + app logic); no network, vault, real credentials or $HOME writes
./packaging/bundle.sh # build + version-stamp + sign AccountTray.app (ad-hoc unless CODESIGN_IDENTITY)
./packaging/test-signing.sh # E2E of the CI signing path with a throwaway self-signed identity
./packaging/notarize.sh # notarize + staple a Developer-ID-signed AccountTray.app (see docs/DISTRIBUTION.md)

nix develop           # release/packaging tooling (jq, curl, shellcheck, xcodegen) — no Swift:
                      # the Swift toolchain is your Xcode, see docs/NIX.md

# README screenshots (popover.png, states.png) from the real MenuView over fixture accounts:
ACCOUNTTRAY_RENDER_SCREENSHOTS=$PWD/docs/screenshots swift test --filter ReadmeScreenshotTests

# UI end-to-end test (needs an interactive automation session — local only, not in CI):
xcodegen generate
xcodebuild test -project AccountTray.xcodeproj -scheme AccountTrayUITestHost \
  -destination 'platform=macOS' CODE_SIGN_IDENTITY=-
```

`Sources/AccountTrayCore` is a pure, fully-tested library (models, OAuth builders, parsers, Keychain
pool, usage coordinator, active-account writer, quota-alert evaluator + coordinator).
`Sources/AccountTray` is the SwiftUI app: `TrayTheme` (tokens, primitives, `RowVM`),
`CompactAccountRow`, `MenuView` (the popover), `AddAccountPanel` / `AddAccountFlow`,
`SwitchOverlays`, `SettingsView`, `AppShell` (glance + window router), recreated from a
[claude.ai/design](https://claude.ai/design) prototype ([`DESIGN.md`](DESIGN.md)). Every domain
term, with the file it lives in, is in [`docs/GLOSSARY.md`](docs/GLOSSARY.md). There is
no CI on GitHub yet: run `swift test` and `./packaging/test-accounttray-update.sh` locally, and
upload release archives to GitHub Releases by hand. `AccountTray.xcodeproj` is generated
from `project.yml` by [xcodegen](https://github.com/yonaskolb/XcodeGen) and not committed.

## License

Apache-2.0, see [LICENSE](LICENSE).
