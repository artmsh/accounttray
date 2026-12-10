# AccountTray — Beckon end-to-end scenarios

Build the QA bundle with `qa_app=$(./Tools/beckon-qa.sh)`. Its bundle ID is
`dev.corevector.accounttray.qa` and its URL scheme is `accounttray-qa://`.
The app uses in-memory credentials and fixture data under `$(dirname "$qa_app")/state`.

Check `ax_status` for Accessibility trust and an unlocked screen. Run `probe` against the
absolute bundle path, then `open_app` with `["--uitesting", "--uitesting-fixtures"]`.
If Launch Services needs the app registered first, use
`/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$qa_app"`.
Use the QA bundle path and PID for every action. Resolve identifiers from a fresh `ax_tree` with
`skip_roles: ["AXApplication"]`; paths change as windows and popovers open.

The excerpts below came from an offline QA run on macOS 27.0.1 on December 10, 2026.

## Scenario 1 — Popover

1. Press `statusbar.item` under the menu-bar extras (`x`).
2. `ax_tree` under the status item.
3. Confirm `toolbar-arrow.clockwise`, `toolbar-chart.bar`, `toolbar-plus`, `toolbar-gearshape`,
   `toolbar-power`, and the Codex rows are present.

Check `state/config.json` for both Codex fixture accounts and `state/.codex/auth.json` for
`tokens.account_id == "starter"`. The starter row should carry the Active label.

Evidence: [scenario-01-popover.ax.txt](e2e-scenarios/scenario-01-popover.ax.txt)

## Scenario 2 — Add an account by API key

1. Press `toolbar-plus`.
2. Press `providerCard-deepseek`.
3. Focus `emailField` by setting `AXFocused` to `true`. Set `AXSelectedTextRange` to `0,0`
   and insert `e2e-deepseek` through `AXSelectedText`. Press `continueButton` once enabled.
4. Focus `apiKeyField` and use Beckon's PID-targeted `type_text` to enter the disposable value
   `x`. Check that the field masks the value, then press `saveButton`.
5. Press `settingsDoneButton` and inspect the popover again.

Check that `state/config.json` contains the new `deepseek/e2e-deepseek` account and that the
settings tree shows
`accountRow-deepseek-e2e-deepseek`.

Evidence: [scenario-02-add-api-key.ax.txt](e2e-scenarios/scenario-02-add-api-key.ax.txt)

## Scenario 3 — Switch account with confirmation

1. Press `useAccount-codex:backup@example.test`.
2. Confirm the card names `backup@example.test` and exposes `switchAccount.cancel` and
   `switchAccount.confirm`. Read `state/.codex/auth.json` to confirm the account id is still
   `starter`.
3. Press `switchAccount.cancel`. Verify the card closes and the file still names `starter`.
4. Repeat step 1, then press `switchAccount.confirm`.

Check that the popover shows `backup@example.test` as Active and `state/.codex/auth.json`
now contains the fixture account id `backup`.

Evidence: [scenario-03-switch-confirmation.ax.txt](e2e-scenarios/scenario-03-switch-confirmation.ax.txt)

## Scenario 4 — Usage range

1. Press `toolbar-chart.bar`.
2. Verify the Usage window exposes `statsRangePicker` with `Today`, `7 days`, `30 days`, and
   `All`, plus `statsRescanButton`.
3. Press the `7 days` segment and check that it is selected and the summary says no sessions
   started in this range.
4. Press `statsRescanButton` and select `30 days`. Check for one session and 1.5k tokens.

Check `state/usage-stats-summary.json` for `summaries.week.total.sessions == 0` and
`summaries.month.total.sessions == 1`. The sole transcript fixture starts 15 days before the run.

Evidence: [scenario-04-usage-range.ax.txt](e2e-scenarios/scenario-04-usage-range.ax.txt)

## Scenario 5 — Settings

1. Press `toolbar-gearshape`.
2. Verify `settingsDoneButton`, `addAccountButton`, `refreshIntervalField`, and the fixture rows.
3. Verify the credential-store line reads `In-memory (UI testing)`.
4. Focus `refreshIntervalField`, select the full value through `AXSelectedTextRange`, replace
   it with `600` through `AXSelectedText`, and press `applyIntervalButton`.
5. Press `settingsDoneButton`, then reopen Settings through `toolbar-gearshape`.

Check `state/config.json` for `refreshIntervalSec == 600`. Settings still displays 600 after
reopening.

Evidence: [scenario-05-settings.ax.txt](e2e-scenarios/scenario-05-settings.ax.txt)

## XCUITest target decision

Keep `AccountTrayUITestHost` and `AccountTrayUITests`. The local XCUITest asserts the add flow
using actual keyboard input in a secure field and remains independently runnable with one
`xcodebuild test` command. The Beckon run exercised the same add flow along with the real
status item, switch, Usage and Settings routes. The hosted Swift tests cover accessibility
callbacks, and the XCUITest target is currently outside CI.

## Cleanup

Press `toolbar-power` in the QA popover, then unregister the QA bundle with
`lsregister -u "$qa_app"` using the binary path above. Remove the temporary directory returned
by the setup script once the QA PID exits.
