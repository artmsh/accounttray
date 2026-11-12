# Forgejo audit and closure plan · 2026-11-12

Scope: [art/accounttray](https://github.com/artmsh/accounttray), audited against `f4321bd`.
All nine open issues are applicable to current AccountTray code. No stale, duplicate, storefront,
or externally owned issues were found. There are no open pull requests or external blockers.
Existing t-shirt labels cover every task; #41 moves from S to M because recovery spans the model
and both settings/popover UI. Original reproductions and attachment links remain on the issues.

| Order | Issues | Size | Change and closure evidence |
| --- | --- | --- | --- |
| 1 | #41 (accounttray#41) | M | Report config-load failure, block saves and account mutations, reload after repair. Test original file/credentials survive invalid input and editing resumes after repair. |
| 2 | #42 (accounttray#42) | S | Native Buttons for toolbar, Use, removal and flow Back; accessible names and actions. Verify activation and cancelable confirmations against fixture accounts. |
| 3 | #44 (accounttray#44), #47 (accounttray#47), #48 (accounttray#48) | S / XS / XS | Reveal presets in the fixed-height provider list, keep destination visible, use LABEL/EMAIL, disable Continue for invalid normalized input. Verify initial and repeated presets and enabled states. |
| 4 | #43 (accounttray#43) | XS | Opaque shared confirmation surface; inspect switch/sign-out cards in both appearances over populated rows. |
| 5 | #45 (accounttray#45), #46 (accounttray#46) | S / S | Latest blocking reset for exhausted plan-wide windows, no invented recovery when unknown, named clock tooltip; distinguish duplicate-duration pools. Verify monthly, weekly, scoped and equal-usage fixtures at 362pt. |
| 6 | #49 (accounttray#49) | XS | Name subagent runs and unpriced runs consistently; explain total runs. Preserve arithmetic and inspect the 33-session + 59-subagent / 92-unpriced example. |

The groups share files but have no hard implementation dependencies beyond #41's persistence
guard preceding edits to Settings. #45 relates to the existing #10 binding-window rule; #46 is
separate from #38's already-fixed expanded titles. #48 concerns availability, while #42 concerns
missing button actions. No tickets in other trackers are needed.

Plan review: retain strict config decoding and preserve the original bytes on any load failure;
do not coerce malformed values into defaults that could be saved over user data. Keep window
dimensions fixed, reuse native controls and existing tokens, and update DESIGN.md for new states.

Validation: `swift test`, focused fixture renders in both appearances, and accessibility inspection
of real hosted SwiftUI controls. All accounts, files and stores used for checks are disposable.
Remove generated review artifacts and test hosts after validation. Close issues with implementation
and verification links only when the corresponding change is available for review.

## Implementation and verification

Implemented all six groups, including all nine issues. Review retained the original short-window
clock for healthy accounts, used the latest known exhausted reset for blocked accounts, and hid
the countdown when any blocking reset is unknown. Duplicate-duration pools use a caption above
each meter; the first inline-name attempt wrapped at 362pt and was corrected before delivery.

Validation completed on macOS 27 / Apple Silicon:

- Full `swift test` with `METER_OUT` and `ACCOUNTTRAY_RENDER_SCREENSHOTS` enabled: 44 core XCTest
  cases, 125 app XCTest cases (one existing optional skip), and 313 Swift Testing cases; no failures.
- Config regression checks preserve original malformed JSON bytes and pool credentials, block
  writes, retain a last-good config after a failed reload, and restore editing after repair.
- Real hosted SwiftUI Accessibility checks activate toolbar callbacks and Use, open/cancel removal,
  verify actual Continue enabled states, and check preset card visibility for OpenRouter, Vercel,
  repeated links, and Claude. Hosts use the production 362 × 440 fixed window geometry.
- Inspected light/dark screenshots of populated switch/sign-out confirmations, lower-list provider
  presets, config recovery, monthly/weekly/scoped windows, and both Antigravity pool extremes.
- The minimum-width Usage fixture scans 92 synthetic rollout files and displays 33 sessions,
  59 subagent runs and 92 unpriced runs consistently. No production telemetry or credentials used.

`DESIGN.md` records the resulting controls, recovery state, pool captions, clock and count wording.
Generated screenshots and test logs are review scratch; their reproducible fixtures remain in tests.
