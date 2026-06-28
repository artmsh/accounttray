# Smart Quota Notifications — Design

## Goal

Add useful, low-noise macOS notifications that warn before AI-provider quota is
exhausted, announce critical states, and report quota recovery. Alerts cover every
provider using semantics appropriate to its available metrics.

The feature has one global enable/disable setting. Thresholds and event types are
fixed defaults in this release.

## Scope

### In scope

- Claude and Codex usage-window warning, critical, and reset notifications.
- Gemini per-model bucket warning, critical, and recovery notifications.
- DeepSeek zero-balance and restored-balance notifications.
- Event deduplication across refreshes and app restarts.
- Grouping simultaneous events to prevent notification bursts.
- Deferred macOS notification authorization at the first warning-or-more-severe
  event.
- A global Settings toggle, authorization status, and a route to macOS notification
  settings when permission is denied.

### Out of scope

- Per-account, per-provider, or per-metric configuration.
- User-editable thresholds.
- Quiet hours, snoozing, or notification schedules.
- Usage history, forecasting, or spend-rate analysis.
- Alerting on provider fetch failures or stale data.
- Interactive notification actions such as account switching.
- Currency conversion or configurable DeepSeek low-balance thresholds.

## Alert Policy

### Claude and Codex

Each reported usage window is evaluated independently.

| State | Condition |
|---|---|
| Warning | Usage is at least 70% |
| Critical | Usage is at least 90% |
| Recovered | A previously alerted window falls to 10% usage or less |

A recovery notification uses quota-reset wording. A new reset cycle rearms the
window after recovery.

### Gemini

Each reported model bucket is evaluated independently.

| State | Condition |
|---|---|
| Warning | Remaining quota is 30% or less |
| Critical | Remaining quota is 10% or less |
| Recovered | A previously alerted bucket returns to at least 90% remaining |

Simultaneous bucket events for one account and severity are grouped into one
notification.

### DeepSeek

Each reported currency balance is evaluated independently.

| State | Condition |
|---|---|
| Critical | Balance reaches zero |
| Recovered | A previously depleted balance becomes positive |

DeepSeek does not emit a warning because the provider supplies an absolute balance
without a meaningful percentage baseline. No currency conversion is performed.
Recovery uses balance-restored wording instead of quota-reset wording.

### Failed and stale reports

Only successful, current provider reports participate in evaluation. A failed or
stale fetch does not advance state, emit an event, or imply recovery.

## State Transitions and Deduplication

Alert state is tracked by provider, account pool key, and normalized metric identity.
The identity distinguishes window labels, Gemini model buckets, and DeepSeek
currencies.

- `healthy -> warning` emits one warning.
- `healthy -> critical` emits one critical.
- `warning -> critical` emits one critical escalation.
- Repeated observations in the same state emit nothing.
- Movement back across a warning or critical boundary does not rearm the metric.
- A recovery transition emits once and rearms the metric for a later cycle.
- A changed provider reset timestamp may identify a new cycle, but does not emit a
  recovery unless the metric also satisfies its recovery condition.
- The first successful observation establishes state and emits when already warning
  or critical. This ensures an already-low account can trigger authorization and an
  alert.

Persisted state prevents relaunching the app from replaying an event. Removing an
account prunes its alert state.

## Architecture

### AccountTrayCore

`AlertMetric` is a normalized provider observation containing:

- provider and account pool key;
- account display label or email;
- stable metric identity and display name;
- metric kind (`usedPercent`, `remainingFraction`, or `balance`);
- current value;
- optional reset timestamp.

`AlertEvent` is a semantic event containing its metric context and one of:

- `warning`;
- `critical`;
- `recovered`.

`AlertEvaluator` is a pure state machine. It accepts normalized metrics and prior
state, applies the fixed policy, and returns updated state plus emitted events. It
has no dependency on SwiftUI, `UserNotifications`, files, or wall-clock globals.
The caller supplies the observation time where needed.

`AlertStateStore` persists evaluator state atomically as JSON at:

```text
~/Library/Application Support/AccountTray/alert-state.json
```

The store creates its parent directory when needed. Missing state means an empty
state. Malformed or unsupported state is discarded and replaced on the next
successful write; it must not block quota refresh. The serialized format contains a
schema version so incompatible future changes can be handled explicitly.

### App layer

`AlertCoordinator` runs after each completed refresh:

1. Ignore unsuccessful provider results.
2. Normalize successful reports into `AlertMetric` values.
3. Load prior state and evaluate all metrics.
4. Persist the new state atomically.
5. If alerts are enabled, group emitted events and send them through
   `NotificationDelivery`.

The coordinator continues evaluating and persisting observations while alerts are
disabled. Re-enabling alerts therefore does not replay transitions that occurred
while disabled; only later transitions notify.

`NotificationDelivery` is a small protocol for authorization status, authorization
requests, and event delivery. `SystemNotificationDelivery` is its production
implementation and is the only new component that imports `UserNotifications`.
Tests use a deterministic fake.

`StatusModel` owns or receives the coordinator and invokes it after refresh results
are available. It does not contain alert thresholds or transition logic. The
existing in-popover reset toast may remain independent; this feature does not depend
on the toast implementation.

## Notification Authorization

`AppConfig` gains:

```swift
alertsEnabled: Bool // default true
```

Decoding must supply `true` when the field is absent so existing configuration
files remain valid.

AccountTray does not request notification permission on launch. On the first
warning-or-more-severe event:

1. If authorization is already granted, deliver the grouped event immediately.
2. If status is not determined, request authorization.
3. If the user grants permission, deliver the triggering event immediately.
4. If the user denies permission, discard the triggering delivery and do not prompt
   again automatically.
5. If authorization is denied, Settings shows that status and offers an action to
   open macOS notification settings.

A direct healthy-to-critical transition counts as warning-or-more-severe and may
trigger the initial permission request. Recovery events alone do not trigger a
permission request.

Disabling the global toggle suppresses authorization requests and notification
delivery but does not alter the system authorization setting.

## Grouping and Message Content

Events from one refresh are grouped by account and severity. This bounds a refresh
to at most one warning, one critical, and one recovery notification per account.
Provider is implicit in the account and included in the notification title.

Each notification includes:

- provider name;
- account label when present, otherwise email;
- affected metric names;
- current percentage or balance;
- reset time when available.

Example messages:

- `Claude · work@example.com — 5h quota at 72%, resets in 1h 18m`
- `Codex · personal@example.com — 5h quota critical at 93%`
- `Gemini · work@example.com — 3 model quotas at 10% remaining or less`
- `DeepSeek · api@example.com — USD balance depleted`
- `Claude · work@example.com — 5h quota reset`

Grouping is deterministic: metric names are sorted before message construction.
When grouped metrics have different reset times, the notification omits a combined
reset time rather than presenting an inaccurate value.

## Settings

Settings adds a `Quota alerts` toggle backed by `AppConfig.alertsEnabled`.

The row also displays the current macOS authorization state:

- not requested;
- allowed;
- denied.

When denied, an `Open Notification Settings` action opens the relevant macOS
settings page. Enabling the toggle does not itself request authorization; the first
warning-or-more-severe event does.

## Error Handling

- Alert evaluation and persistence failures must not fail or delay provider refresh.
- A state-store read failure is treated as empty state and logged.
- A state-store write failure is logged; delivery may proceed, accepting that a
  later refresh or restart could repeat the event.
- A notification delivery failure is logged and is not retried immediately.
  Future state transitions remain eligible.
- Denied authorization is not treated as an application error.
- Unknown provider metrics are ignored until a policy exists for them.

## Testing

### Evaluator unit tests

- Claude/Codex healthy-to-warning-to-critical-to-recovered transitions.
- Direct healthy-to-critical transition.
- Initial observation already warning or critical.
- No duplicate event for repeated observations.
- Threshold oscillation does not rearm.
- Recovery rearms a later warning.
- Changed reset timestamp with and without a recovery value.
- Independent state for accounts and metric identities.
- Gemini warning, critical, and recovery thresholds.
- DeepSeek zero and restored balance in multiple currencies.

### Coordinator and grouping tests

- Failed reports preserve prior state and emit nothing.
- Disabled alerts persist observations without delivery or later replay.
- Multiple Gemini buckets group by account and severity.
- Different accounts remain separate.
- Mixed severities remain separate.
- Grouped metric ordering is deterministic.
- Conflicting reset times are omitted from grouped messages.

### Persistence and configuration tests

- State survives store reload.
- Missing and corrupt state recover safely.
- Atomic writes create the Application Support directory.
- Removed-account state is pruned.
- Existing config without `alertsEnabled` decodes with alerts enabled.
- Config round-trip preserves the setting.

### Authorization and delivery tests

- Granted authorization delivers immediately.
- Not-determined authorization requests once and delivers the triggering event after
  approval.
- Denial discards delivery and does not prompt again.
- Direct critical transition triggers authorization.
- Recovery alone does not trigger authorization.
- Delivery failure does not affect refresh results.

## Acceptance Criteria

- All successful provider reports are evaluated according to the metric-specific
  policy above.
- A threshold or recovery transition produces no more than one grouped notification
  per account and severity per refresh.
- The same transition is not repeated after refresh or app restart.
- Existing AccountTray config files continue to decode.
- The app requests notification authorization only after the first
  warning-or-more-severe event while alerts are enabled.
- Turning alerts off prevents permission prompts and delivery without replaying
  suppressed events when turned back on.
- Provider refresh and account switching continue to work when state persistence,
  authorization, or delivery fails.
