# AccountTray — Beckon end-to-end scenarios

These scenarios run against the isolated `AccountTrayQA.app` bundle built by
`Tools/beckon-qa.sh`. The bundle id is `dev.corevector.accounttray.qa`, its credentials are
in-memory, its config and Codex files live under a temporary QA home, and the screen must be
unlocked before any `ax_*` call.

The paths below are accessibility identifiers. Re-read the tree after every action because
popover child paths change when the popover is reopened.

## Scenario 1 — Popover

1. `ax_press x,0` on `statusbar.item`.
2. `ax_tree` under the status item.
3. Confirm `toolbar-arrow.clockwise`, `toolbar-chart.bar`, `toolbar-plus`, `toolbar-gearshape`,
   `toolbar-power`, and the Codex rows are present.

Second-path check. The status item is the menu-bar route to the same popover, and the tree exposes
the two fixture accounts (`starter@example.test`, `backup@example.test`).

Evidence: [scenario-01-popover.ax.txt](e2e-scenarios/scenario-01-popover.ax.txt)

## Scenario 2 — Add an account by API key

1. Press `toolbar-plus`.
2. Press `providerCard-deepseek`.
3. Set `emailField` to `e2e-deepseek` and press `continueButton`.
4. Set `apiKeyField` to the disposable value `x` and press `saveButton`.
5. Press `settingsDoneButton` and inspect the popover again.

Second-path check. `config.json` contains the new `deepseek/e2e-deepseek` account, while the
credential is held only by the in-memory store. The settings tree also shows
`accountRow-deepseek-e2e-deepseek`.

Evidence: [scenario-02-add-api-key.ax.txt](e2e-scenarios/scenario-02-add-api-key.ax.txt)

## Scenario 3 — Switch account with confirmation

1. Press `useAccount-codex:backup@example.test`.
2. Confirm the opaque confirmation card exposes `switchAccount.cancel` and
   `switchAccount.confirm`.
3. Press `switchAccount.cancel` and verify `starter@example.test` remains active.
4. Repeat step 1, then press `switchAccount.confirm`.

Second-path check. The popover says `Switched Codex → backup@example.test` and the QA home’s
`.codex/auth.json` contains the fixture account id `backup`.

Evidence: [scenario-03-switch-confirmation.ax.txt](e2e-scenarios/scenario-03-switch-confirmation.ax.txt)

## Scenario 4 — Usage range

1. Press `toolbar-chart.bar`.
2. Verify the Usage window exposes `statsRangePicker` with `Today`, `7 days`, `30 days`, and
   `All`, plus `statsRescanButton`.
3. Press the `7 days` segment and read the selected value back from the radio group.

Second-path check. The range selection is reflected by the selected AX segment, and the rescan
control remains available without accessing the user’s real CLI directories.

Evidence: [scenario-04-usage-range.ax.txt](e2e-scenarios/scenario-04-usage-range.ax.txt)

## Scenario 5 — Settings

1. Press `toolbar-gearshape`.
2. Verify `settingsDoneButton`, `addAccountButton`, `refreshIntervalField`, and the fixture rows.
3. Verify the credential-store line reads `In-memory (UI testing)`.
4. Press `settingsDoneButton`, then reopen Settings through `toolbar-gearshape`.

Second-path check. The account rows are loaded from the QA `config.json`, and reopening the panel
shows the same rows after the popover round trip.

Evidence: [scenario-05-settings.ax.txt](e2e-scenarios/scenario-05-settings.ax.txt)

## XCUITest target decision

Keep `AccountTrayUITestHost` and `AccountTrayUITests`. Its normal-window host provides a stable
CI path for the add-account flow, while these scenarios cover the menu-bar popover, confirmation,
usage window, and settings routing that the host does not expose. The two paths use separate bundle
ids and hermetic stores, so retaining both gives coverage of distinct surfaces.
