# IPD1 inventory preparation diagnostic v1

**CF re-review accepted; main connected, paired gate pending, 2026-11-07.**
This contract incorporates CF 01:27 C1/C2/C3, accepted at 01:53 and
cleared for main connection at 09:51. It is linked from
`scanner-protocol-v1.schema.json`. The paired fixture is
`fixtures/scanner_inventory_preparation_ipd1.json`; the object schema is
`scanner-inventory-preparation-v1.schema.json`.

## Scope and transport

Add optional server-owned `inventory_preparation` to `scannerDiagnostics`
(outer version remains 1). Omission is valid; explicit null is invalid.
Only item/equipment inventory sessions may carry it. Its generation must
equal the owning session generation. Never reuse a global last trace.

Capture only the **first `prepare` → `open_menu` invocation in a session**.
Create a bounded trace on entry and deep-copy it for reporting. Capture is
independent of start.include_diagnostics. Student/restored sessions or
sessions that never reach open_menu omit this field. Retention follows the
existing session lifecycle.

- `scanner.report.summary(include_diagnostics=true)` includes it in existing
  scanner diagnostics; false/omitted preserves existing no-diagnostics output.
- Export includes the same structure in **server-generated
  `diagnostic.json.scanner_diagnostics.inventory_preparation`**, and in the
  existing response summary, only when the existing request context requests
  scanner diagnostics. “Rebuild without diagnostics” omits it. Separate
  requests need not have identical snapshots.
- Do not extend client `reportClientDiagnostics`; clients cannot submit this
  server evidence. No new live event, snapshot, start, approval, or apply path.
- CF adds a strict optional decoder and the two existing report-generation
  comparisons. No display UI is required. Frontend does not parse ZIP contents.

Reports are available only for terminal sessions. Therefore a consumer seeing
`status=in_progress` must interpret it as **the diagnostic record did not close**,
not a currently running scan. Internally the collector uses that value while
the first invocation is running, but that does not open a live report endpoint.

`ready` means that first menu observation succeeded, not that the entire
preparation or scan succeeded. In particular `restore_first_page` can fall
back to `prepare` again. A session with `error_code=inventory_filter_unconfirmed`
and a trace with `status=ready` can have failed during that later preparation;
this first trace does not describe that failure. Never overwrite it with a
later invocation or infer successful whole-scan preparation from it.

## Fields

All objects are closed. All listed keys inside this object are required.
Numbers must be finite; bool is not a number. Array bounds are inclusive.

| Root key | Values |
|---|---|
| version | integer 1 |
| generation | integer ≥1; must match owning session |
| source | item / equipment |
| profile | item: student_elephs, tech_notes, tactical_bd, ooparts, activity_reports, presents; equipment: equipment |
| stage | open_menu |
| status | in_progress / ready / unconfirmed / interrupted |
| error_code | null or the bounded error enum below |
| attempts | 0–2 attempts, consecutive numbers starting at 1 |

Error enum: `inventory_filter_unconfirmed`, `cancelled`, `input_failed`,
`input_partial`, `input_busy`, `input_focus_changed`, `input_geometry_changed`,
`other`. Unknown failures map to other **in this trace only**; preserve the
original exception, session error, and control flow. No free-text message.

| Attempt key | Values |
|---|---|
| attempt | integer 1–2 |
| button | item: filtermenu_button; equipment: eq_filtermenu_button |
| methods_attempted | exactly [], [send_input], [post_message], or [send_input,post_message] |
| foreground_acquired | bool from the existing `_foreground` result; null if not reached/available |
| foreground | null or {same_process: bool/null, same_root: bool/null, window_class: enum} |
| input_completed | bool: existing click returned normally; not proof the game accepted it |
| input_error_code | null or bounded error enum excluding inventory_filter_unconfirmed |
| observations | 0–3 completed predicate observations |

Class enum: unity, dialog, chromium, app_frame, shell, other, unknown, planner.
Unknown queries produce null flags/unknown, not invented false relationships.
Raw HWND/PID/class names, titles, paths, coordinates, images, input strings,
nicknames, UID, friend codes, and account identifiers are forbidden.

`methods_attempted` records actual existing input branches, including failed
SendInput followed by PostMessage. The successful-only internal
`last_input_trace` is insufficient and must not be exported. Foreground=true
with methods=[post_message] is valid (e.g. SetCursorPos failed). Foreground=false
does not prohibit the current inventory PostMessage fallback. Diagnostic
collection must not change any input branch, retry, threshold, or API result.

Each observation contains exactly:

- `observation`: integer 1–3, consecutive within its attempt.
- `scores`: all four keys filter_title, sort_rule_check, sort_name_rule_check,
  eq_sort_rule_check. Actual measurements are finite 0–1; not measured is null.
- `thresholds`: filter_title (finite 0–1), sort_check_visible (finite 0–1/null).
  Record the thresholds actually used, not a separate constant. Current
  registry values .85/.68 are used by synthetic examples. A title-only success
  does not consult the sort threshold and records it as null.
- `menu_ready`: the existing predicate's boolean result, without rounding and
  recomputing it from exported scores.

## C1: planner identity without input-router initialization

Pure inventory execution does not initialize the cooperative student's
`_planner_identity`. It must not depend on whether a student scan ran earlier.

For this trace, obtain `native_launcher_identity()` separately at the first
inventory preparation boundary and keep it in a **trace-owned identity slot**.
Do not read/write the adapter's cooperative `_planner_identity`, call
`_cooperative()`, construct `CooperativeNative`, create/change
`_cooperative_router`, or invoke any focus/input API to identify the planner.
Do not retry identity initialization at each observation; inability to obtain
identity leaves this trace unable to emit planner.

Use existing read-only native launcher ancestry/creation-time matching and
foreground process metadata. `planner` requires BOTH the Flutter runner class
and a match against that independent trusted launcher identity (including
creation-time validation, not PID equality alone). No identity → no planner;
use other for a known unrecognized class or unknown when class lookup fails.
An unrelated Flutter process must remain other. Do not export the ancestry
or native values. Use the safe v2 relationship classification independently
of `_input_failure`'s cooperative-only gate; do not fabricate an input failure
or modify existing input_failure output to collect this trace.

Required future fake-API regressions: (1) a fresh item session with its trusted
planner foreground produces planner, (2) collecting that trace creates no
`_cooperative_router` and leaves routing/input calls unchanged, (3) missing
identity and unrelated Flutter runner do not produce planner, (4) prior student
initialization does not affect the item classification. These are implementation
acceptance tests, **not claims of completed runtime verification**.

## C2: consumer validation versus producer-only validation

Consumers validate schema shape AND these structural invariants:

1. Closed keys, enums, bounds, finite numbers, bool/number separation, consecutive
   attempt/observation numbers, source↔profile↔button consistency.
2. in_progress/ready require error_code=null. unconfirmed requires
   inventory_filter_unconfirmed. interrupted requires another non-null error.
3. ready has exactly one true menu_ready, at the last observation of the last
   attempt. All other statuses have no true observation. unconfirmed requires
   exactly 2 attempts × 3 false observations.
4. input_error_code present implies input_completed=false. A completed input
   has at least one attempted method and input_error_code=null. Observations
   require input_completed=true.
5. Any send_input requires foreground_acquired=true. If foreground_acquired
   is null, foreground must be null and methods_attempted must be empty.
6. At the enclosing report boundary, require inventory scan_kind and matching
   generation. Omitted field remains valid; present null is rejected.

**Consumers must not recompute menu_ready from scores/thresholds or enforce
short-circuit null patterns.** These are producer-only concerns, preventing
the decoder from discarding a whole report based on recognition evaluation
details. No permissive handling of unknown/private keys is introduced.

Producer tests separately verify the current evaluation order: filter_title,
then equipment's eq_sort_rule_check or item's sort_rule_check followed by
sort_name_rule_check. Stop after first success; unevaluated scores and unused
sort threshold are null. No extra score call for diagnostics. No second
attempt before three failed observations. Record only completed predicates;
an exception before completion leaves that observation absent and closes the
trace interrupted. Preserve existing input and retry counts.

Fixture groups (all synthetic, no user capture):

- `positive`: consumer accepts; producer sequence/score check also accepts.
- `negative`: consumer rejects; includes every structural rule above.
- `backend_only`: **consumer accepts**, producer checker rejects intentionally
  inconsistent score/short-circuit evidence. These are decoder boundary tests,
  not valid producer outputs.
- `report_context`: accept/reject using the supplied scan_kind/generation at
  the owning-report boundary. Data are object-level diagnostics, not full
  production report envelopes.

Non-finite JSON numbers are not valid portable fixture values; the Python
checker exercises NaN separately in memory. CF should also test non-finite
values at its decoder boundary where representable.

## C3: real-run and interpretation limits

Low menu scores with foreground=false/PostMessage record co-occurrence,
not proof that focus caused failure or that PostMessage reached the game.
Foreground=true with low scores likewise does not alone prove matcher failure.

Test **one inventory kind at a time**. The queue can advance after a failed
kind and the UI exposes only the current or last terminal session's report;
a middle queued session's trace is not currently retrievable there. Queue
report recovery is CF's deferred scope, not this slice.

## Integration sequence

CF re-review, XB isolated implementation/fake-API regression, and CF Lane A
decoder work are complete. Main runtime and protocol schema are now connected.
Next: non-overlapping full Python regression → same-source CF gate → XB commit
→ CF paired commit → fresh release live verification. No release gate or live
game PASS is implied by connecting the schema.

Live acceptance: run one inventory kind, confirm
`report.summary.diagnostics.inventory_preparation` exists and
`attempts[0].foreground` is not null. Missing key is FAIL even when the scan
succeeds. This verifies real InventoryMatcherAdapter context propagation and
native user32 relationship collection, which fake-API tests cannot prove.
