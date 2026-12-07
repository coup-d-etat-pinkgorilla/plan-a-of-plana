# WPD1 weapon panel diagnostic v1 (CF decoder comparison candidate)

Add **optional** `recognition_observations.attempts[].weapon.panel_trace`.
No start/event/snapshot/candidate fields change. Existing diagnostic opt-in report summary
and JSON report export carry the same object. Existing diagnostic collection remains
session memory; export without diagnostics contains identical member bytes. No new
runtime opt-in flag. No UI rendering is requested. The strict Dart weapon decoder must
accept and validate this field before production emission; a paired release is required.

`panel_trace`: closed object, required `version: 1`, `events: array <=64`, `truncated: bool`.
It is absent for legacy reports, non-weapon work, or when no detail operation occurs.
Events append on completion (nested operation ends before enclosing transaction).
Additional events beyond 64 are dropped and truncated becomes true. All event keys required:

| Key | Type / closed values |
|---|---|
| phase | open, read, restore |
| stage | transaction, open_input, capture, menu_check, detail_read, restore_input |
| outcome | returned, raised |
| methods | array <=2 of send_input, post_message; first-attempt order, unique |
| state | null or basic, level, star, weapon, equipment, skill, stat, unknown |
| scores | null or closed object: basic, level, star, weapon, equipment, skill, stat; each finite -1..1 or null |
| thresholds | null or closed object: tab.correlation_floor, title.score, title.margin, title.ambiguous, tab.score; each finite 0..1 or null |
| error | null or existing SF2 closed `{kind, code}` cause (same kind/code relation) |
| foreground | null, planner, game, other, none |
| elapsed_ms | integer 0..600000; operation duration, floored, saturated, excludes observer finish overhead |

Scores are the existing recognizer's computed values, never a second classification.
Signed title scores are possible; **do not clamp to 0**. Null means unavailable.
`menu_check` records classification/identity verification, and also the exhausted
bounded-poll failure before recovery can mask it. `transaction` brackets recovery open,
recapture, restore; a restore with no active panel is a no-op returned transaction.
`detail_read` records the underlying reader exception before the existing wrapper.
No error text/class strings are accepted; OSError/ValueError/TypeError/KeyError map to
io/value/type/key; unregistered classes/codes map to unknown. SectionStopped is control.

Methods indicate an attempted native route, not delivered input or a visible menu.
Empty means no native click/key attempt was observed (including fake ports).
`returned` means function returned, not recognition confirmed. Success still requires
existing detail_opened/detail_result/restore. Foreground is sampled at stage completion
with read-only native metadata: game by target HWND/process/root, planner by verified
launcher ancestry; none only means GetForegroundWindow returned zero. Unavailable
API/identity yields null, never an invented owner. No HWND/PID/title is retained.

No image, coordinate, nickname, UID, exception message, filesystem path or arbitrary
dictionary copying. The diagnostic observer cannot replace results/exceptions, add
input, retry, activate windows, or change thresholds/authority conditions. Existing
schema v1/SF2 fields and legacy fixture acceptance remain unchanged.

See `fixtures/scanner_weapon_panel_wpd1_v1.json`: synthetic only, valid legacy/success/
open-unconfirmed/read-failure/restoration-failure/interrupted and invalid enum/bounds/
privacy examples. Runtime schema and scanner-protocol schema must match exactly.
