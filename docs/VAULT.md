# Running AccountTray without Keychain prompts

AccountTray keeps one credential per configured account in the macOS login Keychain, under the
service `dev.corevector.accounttray`. macOS binds each item's ACL to the code identity that created
it. An **ad-hoc signed** build (the default, and what the Releases page ships until Developer ID
signing is set up) gets a *new* identity on every build — so after each update macOS no longer
recognises the app that wrote those items and prompts for each one, "Always Allow" or not.

The vault removes that. AccountTray can keep its credential pool in a Bitwarden-compatible vault
(self-hosted [Vaultwarden](https://github.com/dani-garcia/vaultwarden), or Bitwarden itself) which
it logs into non-interactively at launch with a password read from a file — the same shape
`switchyard` uses for its provider keys, minus the environment variables a GUI app never sees.

## What it does and does not remove

| Read | Owner | With a vault |
|---|---|---|
| The app's own pool (`dev.corevector.accounttray`) — every account, every refresh | AccountTray | **Vault. No keychain, no prompt.** |
| Which Claude account is active, every refresh | Claude CLI | **`~/.claude.json`. No keychain, no prompt** — after the first detection seeds AccountTray's own record |
| `Claude Code-credentials`, on a Claude switch, near token expiry, or when the two markers disagree | Claude CLI | Keychain, **through `/usr/bin/security`: no prompt** |

Antigravity is not in this table: AccountTray owns its Google grants, so they live in the pool
like every other account, and `agy`'s Keychain item is never read.

The Claude CLI's item cannot move: the CLI reads it from the Keychain and nowhere else. "Always
Allow" does **not** stick for it, even on a stably signed build. The CLI saves with
`security add-generic-password -U`, which resets the item's *partition list* to `apple-tool:` and
drops the `teamid:` partition that "Always Allow" added, so every AccountTray read after a save
asked for the login password again (#28).
AccountTray therefore reads and writes that item through `/usr/bin/security` too
(`SecurityCLISecretStore`). That tool is on the item's ACL and inside `apple-tool:` after every save
by the owner. Secrets travel on stdout and stdin, never in argv.

Detection takes two markers, never one: the CLI's `~/.claude.json` (which names the previous
account until the CLI re-checks its profile, so it lags every switch AccountTray makes) and
AccountTray's own `~/.config/account-tray/active-claude.json` (which records what it last
activated). `profileFetchedAt` decides between them — a profile the CLI fetched after our switch
wins, because by then the user may have run `/login` themselves. With either half missing,
AccountTray does the authoritative keychain read instead of guessing, and writes the record from
what it found.

A **stable code signature** still matters for the app's *own* pool when no vault is configured,
because the ACL you approve once then stays valid across updates. Any identity that is stable
across rebuilds will do, including a self-signed code-signing certificate, which needs no paid Apple
membership — `packaging/bundle.sh` signs with whatever `CODESIGN_IDENTITY` names and only defaults
to ad-hoc (`-`). The snapshot channel signs with the free-team Apple Development cert when its
secrets are set (`docs/DISTRIBUTION.md`, *Snapshot signing*); the Developer ID path additionally
gets notarization and a Gatekeeper-clean first launch.

## Setup

1. Create an account on your vault (PBKDF2 only — see below), and note its email and password.

2. Write `~/.config/account-tray/vault.json`:

   ```json
   {
     "url": "https://vault.example.com",
     "email": "you@example.com",
     "password": "your master password"
   }
   ```

   ```sh
   chmod 600 ~/.config/account-tray/vault.json
   ```

   Or keep the password in its own file:

   ```json
   { "url": "https://vault.example.com", "email": "you@example.com",
     "passwordFile": "~/.config/account-tray/vault-password" }
   ```

3. Restart AccountTray. Settings → **Credential store** shows `Vault — N items` once it has synced,
   or the reason it could not.

On the first launch after the vault is configured, AccountTray copies each pooled credential the
vault does not have yet out of the Keychain — that reads the keychain once per account, the last
time it will. The old keychain items are **left in place**: they simply stop being read. Delete them
yourself, from Keychain Access, once you are satisfied the vault works.

Environment variables override the file, which is what tests and `swift run` use:
`ACCOUNTTRAY_VAULT_URL`, `ACCOUNTTRAY_VAULT_EMAIL`, `ACCOUNTTRAY_VAULT_PASSWORD`,
`ACCOUNTTRAY_VAULT_PASSWORD_FILE`. A GUI app launched from Finder or at login inherits none of
these, so the file is the real configuration.

## The trade being made

The vault password sits in a 0600 file under your home directory rather than in the login Keychain.
That is a genuine downgrade in at-rest protection for **one** secret — in exchange for every
provider credential leaving the local Keychain for a vault you already trust, and for the app never
prompting for its own items again. Settings says so out loud if the file is readable by anyone but
you. If you would rather not make that trade, do not create the file: with no vault config, nothing
changes.

## Constraints

- **PBKDF2 only.** A vault created with Argon2id is refused at login with a clear message rather
  than a confusing "bad credentials" — Bitwarden's server answers a hash derived by the wrong KDF
  exactly as it answers a wrong password.
- **No 2FA.** An app that logs in by itself at launch cannot answer a challenge. Use an account
  without a second factor, which for a self-hosted vault holding these tokens is the same trust
  boundary the Keychain was.
- **Items are `accounttray/<poolKey>`**, type login, the credential in the password field — visible
  to any Bitwarden client, and to `cb get password 'accounttray/claude:you@example.com'`.
- **Deletes are soft.** Removing an account trashes the vault item; it stays recoverable.
- Credentials are cached in memory for the life of the process, exactly as `switchyard` caches
  its keys: the vault is asked once per launch, and a key changed upstream is picked up by a
  restart.

## Consumer contract

Other programs read AccountTray's vault items directly. `switchyard` serves router traffic from the
`codex` and `gemini` (Antigravity) items. Since switchyard#186 it reads them once, at
`switchyard secrets-import`, and refreshes its own copy from then on (see below).
For those two kinds, the item name, the tag and the field names below are an interface, pinned by
`vaultItemShapeIsAConsumerContract` in `KeychainPoolTests`. Renaming any of them breaks the reader
silently, so a change here needs a matching change in every consumer first.

Each item is named `accounttray/<provider>:<email>` (`VaultSecretStore.itemName` over
`Account.poolKey`), is of type login, and holds this JSON in its password field:

```json
{"tag": "<provider>", "v": { ...fields... }}
```

| Tag | Field | Meaning |
|---|---|---|
| `codex` | `accessToken`, `idToken`, `refreshToken` | ChatGPT OAuth tokens. The refresh token rotates, so only one party may refresh a grant: AccountTray, or a consumer that imported it and that AccountTray marks as its refresher. |
| | `accountId` | ChatGPT account id, sent as the `ChatGPT-Account-Id` header |
| | `lastRefresh` | RFC 3339, carried verbatim from Codex's `auth.json` |
| `gemini` | `accessToken`, `refreshToken`, `idToken`, `scope`, `tokenType` | Google OAuth grant. The refresh token does **not** rotate, so any reader may refresh. |
| | `expiryDate` | access-token expiry in **milliseconds** since the epoch |
| | `clientID` | the OAuth client that minted the grant, which a refresh must present. Absent means a grant from Gemini CLI's client (older builds). Every Code Assist RPC answers it 403, and AccountTray shows the row as *Sign in again*. |
| | `project` | Code Assist project from `loadCodeAssist` (`cloudaicompanionProject`). Absent until the account's first fetch, so a reader must fall back to calling `loadCodeAssist` itself. |
| | `tier` | plan label as the row shows it (`Pro`, `Free`). Absent until the first fetch. |

The tag is `gemini` although the UI says Antigravity, because renaming it would orphan every stored
account. Optional fields are omitted from the JSON, never written as `null`. AccountTray writes an
item at sign-in, after every token refresh, and when `loadCodeAssist` reports a different `project`
or `tier`.

Since switchyard#186 the router imports the `codex` and `gemini` items into its own secret store and
refreshes its copy there; it no longer reads or writes the vault item. From then on the router is the
Codex grant's only rotator, and an AccountTray that refreshed its copy would spend the shared refresh
token. Mark each imported account **Refreshed by switchyard** in Settings (`refreshedBy` in
`config.json`, see [`CONFIG.md`](CONFIG.md#refreshed-by-switchyard-router-owned-accounts)): AccountTray
then never writes a real token pair to that item after sign-in, nor `project`/`tier`. The one write
it makes, for a Codex account with `switchyard` configured, is the router-minted delegation (a
`sycdx_` surrogate in place of the refresh token), which the router never reads back.

## Tests

`swift test` covers the crypto against independently computed vectors, and the whole store against
an in-process Vaultwarden that encrypts for real. The end-to-end test needs a throwaway account:

```sh
ACCOUNTTRAY_E2E_VAULT_URL=https://vault.example.com \
ACCOUNTTRAY_E2E_VAULT_EMAIL=... \
ACCOUNTTRAY_E2E_VAULT_PASSWORD=... \
swift test --filter e2e
```
