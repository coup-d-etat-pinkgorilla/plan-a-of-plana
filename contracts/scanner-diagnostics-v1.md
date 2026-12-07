# Scanner diagnostics v1

These protocol-1 additions are optional. The schema is
`scanner-protocol-v1.schema.json`; producer examples are in
`fixtures/scanner_diagnostics_x2r.json`.

`scanner.session.start`, `scanner.session.snapshot`, and `scanner.report.summary`
accept `include_diagnostics: true`. Omitted or false preserves the previous
response/event field sets. A start opt-in adds `termination` to student terminal
events; snapshot and summary opt-ins apply to their own responses.

Student termination has `version: 1`, `reason`, `last_student_id`,
`last_student_index`, `processed_students`, `collected_candidates`,
`total_students`, and `coverage_complete`. IDs are canonical student/form refs or
null. The index is a one-based visit index, not a catalog ordinal. Retries retain
their visit index; alternate forms count as one student visit. Unknown visits
count as processed but have no invented student ID. A failed unreadable frame
has null ID/index rather than naming the preceding successful frame.

Reasons are `single_complete`, `full_complete`, `identity_review_limit`,
`navigation_limit`, `navigation_unconfirmed`, `cancelled`, `failed`,
`restored_review`, or `unknown`. A completed outcome alone does not prove a full
scan: only `coverage_complete: true` does. Early bounded stops have false
coverage, single/restored review has null coverage, and native total is null.
The finite tutorial scenario supplies its known total. Restored review is not a
new scan and has no last visit ID/index.

Report export retains the required six context keys (`app_version`,
`data_version_id`, `asset_version`, `window_size`, `dpi`, `scan_profile`). An
optional `scanner_diagnostics: {readiness: ...}` requests diagnostics in the
response summary and ZIP. Readiness may be null or contain exactly `state`,
`ready`, `missing_count`, `corrupt_count`, `missing_names`, `corrupt_names`, and
`error_code`. States ready/not_ready have measured integer counts and matching
true/false readiness. Request_failed/unknown have null readiness/counts and
empty names. Names are bounded catalog-declared basenames, at most 32 per list;
if the catalog is unavailable, send counts with empty names. Paths, arbitrary
names, and raw error messages are rejected. Error codes are schema allowlisted.

If the backend itself cannot load its catalog, export additionally accepts
structurally valid bounded basename lists but discards every name before storing
or returning diagnostics. Counts remain unchanged. Paths, controls, oversized
lists, inconsistent counts and raw errors still reject. A successfully loaded
catalog, including an empty catalog, continues to reject undeclared names.
This fallback does not admit unverified names into either the response or ZIP.

The diagnostics object contains `version: 1`, `readiness`, `termination`, and
`dpi`. Termination comes from the backend session, never the client. Summary
without an export context has null readiness. DPI is an actual retained window
measurement (48..960) or null, with no assumed 96. Optional target `dpi` is sampled
inside the same PID/thread identity bracket as other target metadata. A reused
HWND discards the measurement. A UI may show measured dpi/96*100 percent, and
must distinguish missing measurement from 100 percent.

The selected virtual tutorial runs without native recognizers or a game catalog.
Native readiness still verifies all required catalog members. Readiness does
not construct native matchers, which also prevents a first profile-create
request queued behind readiness from paying their cold initialization cost.

When Windows discovery finds no matching game window, target listing also
performs fresh full readiness verification and returns an empty list without
constructing decoders. Missing/invalid readiness still follows the native
factory gate. If a game window is present, initialization completes before its
target response as before; this optimization does not shift that work onto the
first real scan. Discovery calls metadata enumeration only, not capture/input.

## Input failure observation (R2/R3)

An optional `input_failure` object is retained when an existing native input
guard rejects focus, hit-window occlusion, or click geometry. It appears in
opted-in terminal events, snapshots and `diagnostics` from report summary/export.
It is omitted when no valid observation was captured. Legacy calls without an
opt-in keep their existing fields. The client cannot supply or replace this
object in report context. The schema definition is `$defs/inputFailure`.

The object has exactly `version:1`, `action`, `stage`, `target_class`,
`foreground` and `hit`. Actions are `click`, `key`, `scroll`, `drag` (both drag
implementations). Stages are `focus`, `occlusion`, `geometry`. The foreground
handle and hit root used for the failed guard are retained locally at that
decision, then projected into bounded metadata before cleanup. Reports and
summary queries never resample the foreground. A later focus-restoration error
retains the original input-failure observation, while preserving the existing
`input_restore_failed` terminal code. A new guarded input clears prior context.

`foreground` and `hit` are null when unavailable, otherwise exactly:

```json
{"same_process": true, "same_root": false, "window_class": "dialog"}
```

Unknown process/root queries produce null flags, not false assertions. Window
classes are mapped to `unity`, `dialog`, `chromium`, `app_frame`, `shell`,
`other` or `unknown`; `target_class` uses the same enum. Arbitrary class names,
window titles, native HWND/PID/thread IDs, paths and coordinates are not in this
contract. A newly added raw field or invalid enum makes the observation invalid
and the session drops it rather than exporting it.

This is diagnostic evidence, not a change to input authorization. A same-process
overlay with a different root still blocks input. A normal child whose root is
the target remains accepted. Background message fallback, foreground recovery,
geometry checks and held-input protection keep their existing behavior. New
scans are needed to distinguish the causes of the user's earlier R2/R3 failures;
their old reports contain no such observation and must not be retroactively
assigned a cause.


## R3/R4 typed recognition observations

See [recognition-diagnostics-v1.md](recognition-diagnostics-v1.md) for the optional closed fields, consent-gated registered ROI extension and strict replay bindings. Recognition thresholds and observed-value semantics are unchanged.
