# Scan report v1 (X5)

Two additive protocol-1 scanner methods. Existing snapshots/events and the
student-scan-diagnostic-v1 exporter retain their shapes. Reports support terminal
student/inventory sessions (`completed`, `failed`, `cancelled`). No upload,
capture/input, arbitrary file path or repository write occurs in this API.

## UI handoff

On the terminal event call `scanner.report.summary` with `{session_id,generation}`.
It returns distinct `fallback_cells`, `unconfirmed_cells`, `failed_slots`,
`candidate_count`, `review_required_count`, `evidence_status_counts`,
`unlock_recaptures`, `limits`, `limit_exceeded`, `limit_calibration`.

Cells are keyed by candidate and field; `_fallback` aliases the original field,
and `entries[n]`/`slots[n]` share an inventory slot. A whole unresolved slot or
unconfirmed item identity contributes one failed slot. Repeated events do not
contribute. `shadow`, `deferred`, profile `skipped`, stat-validation aggregates
and unlock transport evidence are excluded from cell counts. Known detail
sources and explicit fallback rows identify fallback reads, subject to the DIC1
mandatory inventory identity exemption below. Unlock recaptures
have their own count. N/T limits are **null**, calibration `pending`, and
`limit_exceeded` is **null** until actual measurements establish a policy.
The UI must not turn null into a guessed threshold or an exceeded flag.

### DIC1 mandatory detail identity and quantity fallback

For inventory only, one evidence row does not contribute a fallback cell when
all these conditions hold:

- source is exactly `inventory_detail_template`, status is exactly `ok`;
- raw field is exactly `entries[n].item_id` or `slots[n].item_id` (no
  `_fallback` suffix);
- exactly one entry in that candidate has integer `observed_slot == n` (not
  the entry's array position), and its `item_id` is a nonempty protocol token;
- that entry's `inventory_scan_profile` is one of `equipment`,
  `activity_reports`, `tech_notes`, `tactical_bd`, `ooparts`, `presents`,
  `student_elephs`. Missing/unknown profile or ambiguous binding keeps the
  previous fallback contribution.

The exclusion is per observation, before cell deduplication: another fallback
row for the same cell still counts. ID success does not imply quantity success.
Student counts, unconfirmed/failed counts, review/approval and observed values
do not change. `synth_detail_icon`, `inventory_detail_panel`, explicit fallback
fields/sources and the existing shadow/deferred/skipped exclusions remain.

For inventory, exact `entries[n].quantity` or `slots[n].quantity` rows with
source `inventory_detail_pitch` (count failed, pitch read used) or
`inventory_detail_item_bank` (equipment templates unavailable, item bank used)
also contribute a fallback cell. These sources were previously omitted from
the fallback count. They do not contribute for students or non-quantity fields.
The normal `inventory_detail_count` source does not itself add fallback.

Counting and diagnostic retention are separate: successful mandatory detail ID
evidence and its entry remain in exports even when all three cell counts are
zero. Both added quantity fallback sources also retain evidence and associated
entries. Free-form notes/details and image opt-in/retention policy are unchanged.
There are no new wire keys, source names, versions or thresholds. A scan using
pitch may still show a report band; a clean mandatory-ID/direct-count scan has
zero problem counts. Historical exports omit normal quantity evidence, so
recounting their retained ID rows to zero cannot prove the original full
snapshot would have zero pitch/item-bank fallback cells.

Shared synthetic input/expected count examples for Python and Dart Mock are in
`fixtures/scan_report_detail_count_dic1_v1.json`. Each case contains a terminal
snapshot with candidate payload entries/evidence and expected
`fallback_cells`, `unconfirmed_cells`, `failed_slots`. Defensive binding cases
are summary-unit inputs, not repository-validation fixtures. No user captures
or reports are embedded.

`scanner.report.export` payload (all keys required):

```json
{"session_id":"...","generation":1,"candidate_ids":["..."],"include_images":false,"note":"one line, at most 240 characters","context":{"app_version":null,"data_version_id":null,"asset_version":null,"window_size":null,"dpi":null,"scan_profile":null}}
```

Only explicitly selected candidates enter the bundle. An empty selection is
allowed when the session produced no candidates, so early capture failures can
still be reported. Context version IDs/DPI are supplied by the caller; unknown
values remain null. The backend replaces scan_profile with the session's actual
profile/mode and prefers retained source_size over a caller's window dimensions.
Version identifiers are context, not a server attestation of a release pin.

Response: `filename` (generic ZIP suggestion), `zip_base64`, `bytes`, `sha256`,
`summary` (selected candidates), `recognition_replay`, `images_included`.
Decode bytes, verify size/digest, use the native Save dialog, then offer the
existing user-driven folder/Issues flow. Canceling the dialog writes nothing.
The backend sends no email, issue, HTTP upload or folder-open operation.

New errors use the existing scanner `error {code,message,details?}` shape:
`report_not_ready`, `report_unsupported`, `report_too_large`,
`invalid_report_image`; validation/correlation/session/candidate errors retain
their existing codes. Tutorial routing uses the same session scope checks as
snapshot/review; ended/replaced practice sessions return
`practice_profile_required`. The global `practice_cleanup_failed` startup
decoder remains ahead of method-specific error lists.

## ZIP privacy and lifecycle

The version-1 bundle contains `diagnostic.json`, `scenarios.json`,
`golden/x5-report.json`, `manifest.json`, and optional `roi/NNNN.png`.
Candidates have local ordinal numbers, not account/profile IDs. No account name,
window title, filesystem path, free-form recognizer note, audit trail, repository
history, goals or full frame is copied. Selected students retain confirmed
fields; inventory retains entries belonging to problem slots or retained
mandatory detail ID diagnostics (including successful confirmations). Structured
numeric stat expected/observed/delta and dependency keys remain available for
formula/metadata/recognizer triage. The only free-form text is the user's explicit
one-line note.

Since R-103 (CM 2026-12-04 14:00) the real engine also adds `client/backend-stderr.log` and `client/backend-stderr.previous.log` when the app's engine log files exist in `<user folder>/logs/` (the app's already-masked engine stderr tail and connection record of this and the previous run). Each is bound by the manifest, holds at most 64 KiB of the newest whole lines, and is masked again by the backend: the user, app and Windows folders become placeholders, other absolute folders `<path>` and network paths `<unc-path>` (file names stay), and Windows user/computer names and secret fields are hidden. No other file is read, a link is not followed, an unreadable log is left out, and tests and tutorial practice read none.

Images come only from already retained problem cells: current student weapon
fallback ROIs and inventory problem-slot crops. Other fields, image opt-out and
already released crops are counted as unavailable/omitted. They are never
recaptured. PNGs are decoded/re-encoded without source metadata. Maximums are
128 crops, 512x512 per crop (including a 468x380 tile at 1440), 512 KiB encoded crop, 8 MiB ZIP and 16 MiB expanded
bundle. A crop must occupy less than a quarter of a known window. Report export
does not extend retention or release images; existing review/commit/close rules
continue to apply.

## Developer replay

```powershell
py -3.11 -m tools.scanner_consolidation_replay --report-zip report.zip --dump-dir debug/report-replay
```

The existing golden entry accepts the ZIP directly, validates all member pins
without extraction, and uses its existing exact JSON comparison/dump mechanism.
Mode is explicitly `roi-report-v1`: selected diagnostic candidates plus rereads
by the fixed bundled weapon-level/weapon-star/inventory-count reader map, with
the existing `{scenario,result,inputs,screens_captured,progress}` result shape.
No screen graph, whole-frame recognition or native navigation is reconstructed.
User/session learned templates are excluded. The export-time reread is an
**observed regression baseline, not an independently reviewed answer label**.
Analyst review precedes any promotion into maintained golden scenarios.

No images means diagnostic-only replay (`recognition_replay:false`), never an
image-recognition success claim. Reader output differences cause nonzero exit
and exact expected/actual/diff artifacts. Report mode refuses `--write` and
screen-scenario selection. Neither old screen fixtures nor their goldens change.


## R3/R4 typed recognition observations

See [recognition-diagnostics-v1.md](recognition-diagnostics-v1.md) for the optional closed fields, consent-gated registered ROI extension and strict replay bindings. Recognition thresholds and observed-value semantics are unchanged.
