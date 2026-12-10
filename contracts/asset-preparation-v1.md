# F2 recognition cache preparation v1

Alpha-1 scope (CM D-ALPHA-SPLIT, 2026-10-20): recognition assets only. Existing
Flutter UI images stay bundled. F5 UI extraction/manual449 is alpha-2. This API
does not run a game process, capture/input, download, decrypt or read key material.
The runtime reads only the selected installed client's plain catalog, bundle
revisions and unencrypted recognition textures/sprites/fonts using the existing
extractor. The first-run frontend is CF-owned.

`asset-preparation-v1.schema.json` is the strict protocol v1 envelope contract.
All request payloads reject unknown keys. There is no arbitrary replay/output
path, force-delete, UI image stage or new scanner kind.

| Method | Request payload | Successful response payload |
|---|---|---|
| `assets.prepare.status` | `{}` | status below |
| `assets.prepare.game_dir.set` | `{path:string|null}` | status; null returns to automatic discovery |
| `assets.prepare.start` | `{}` (full) or `{scope:"plana"}` | `{job_id,generation}` |
| `assets.prepare.cancel` | `{job_id,generation}` | `{job_id,generation,cancel_requested:bool}` |
| `assets.prepare.snapshot` | `{job_id,generation}` | `{job:jobSnapshot}` |

Status exact fields:

- `game_dir`: `path` (selected root/null), `source:auto|user|none`, `valid`,
  `reason` (null or bounded code), `catalog_sha256`, `bundle_revision` (nullable).
  The user override is retained even if a later patch/move makes it invalid.
  Automatic discovery uses the existing Steam libraryfolders/appmanifest logic.
  Validation needs BlueArchive_Data/StreamingAssets/PUB/Resource, a CCDB-v1
  Catalog/Windows/catalog_Windows.bytes and consistent numeric BundleRevision
  files in **all three** Catalog/Preload/GameData folders. Missing, malformed or
  mismatched revisions are explicit reasons; Steam buildid is not substituted.
- `cache`: `state:missing|unknown|invalid|stale|ready|partial`,
  `catalog_sha256`, `bundle_revision`, `icons`, `sprites`, `fonts`, `failed`.
  Unknown/invalid/stale counts are zero and failed is null; these are not a
  successful zero-extraction claim. Ready/partial require the current catalog,
  extractor and rarity identities, mandatory sprites/fonts, safe member paths
  and **every derived file's hash**. Missing optional icons yields partial;
  Start retries partial extraction. Failed extraction preserves the old tree.
- `native`: exact `state`, `required`, `available`, `missing`, `generated`.
  State is `unknown|missing|invalid|partial|ready`. Unknown/missing/invalid have
  all four counts null; do not display them as zero. Partial/ready have integer
  counts: required is positive, available+missing equals required, generated
  counts locally rendered/copied required image/font members. Ready requires
  missing=0; partial requires missing>0. `cache.ready` alone describes the F2
  supplemental extraction and **does not imply native scanner readiness**.
- `busy` (preparation or folder change owns the gate), `scanner_busy`, current
  `job` (nullable), `last_result` (nullable, persisted terminal result), `metadata`.
- `metadata`: nullable `data_version_id`, `data_snapshot_sha256`,
  `steam_bundle_revision`, `steam_matches_snapshot`; `jp_update_required:null`.
  These come from the installed app's `.ba_planner_data_snapshot.json` (M6).
  Absence/malformed metadata is unknown. Steam revision disagreement is local
  evidence only; it cannot prove a JP table update is needed. Network latest
  lookup and app/data update choice belong to the release updater.

While a job is `running` or `cancelling`, `game_dir`, `cache`, `native`,
`metadata`, `plana` and `ui_images` are the values of the last status taken
after the previous job ended and before this job started (or of this job's
first status when none was taken in between); `busy`, `scanner_busy`, `job` and
`last_result` stay live. The files are read again once the job is terminal.
`scanner.recognition.status` answers the same way during a job, a refusal
included; no scan can start then (gate 25-d B1).

Discovery reads (`assets.prepare.status`, `scanner.recognition.status`,
`scanner.target.list`, `plana.assets.status`, empty payload) run in order on
one worker. Account reads (`repository.profile.list` and
`repository.profile.current` with an empty payload, `repository.state.get` and
`repository.plan.get` with only `profile_id`) and the empty-payload catalog
reads `planning.student.catalog` and `planning.inventory.catalog` answer beside
them; every other request waits for the earlier discovery reads (gate 25-d B2;
`repository.plan.get` from gate 26 I-T1).

Folder settings/result are separate atomic JSON files under the existing
resolved repository user-data root (`asset-preparation.json`,
`asset-preparation-result.json`). They survive ZIP replacement. Recognition
cache uses the same `resolve_extracted_asset_root()` as SynthProvider, and the
same catalog-hash directory/manifest; no second extraction tree is created.
These are user-generated local files excluded from distribution. This slice
does not silently migrate current paths to a new `v7` suffix; that remains X3.

## Jobs and UI events

Event method: `assets.prepare.event`. Payload exact job snapshot fields plus
`event_kind:progress|terminal`. Snapshots contain:
`job_id`, `generation`, `sequence`, `state`, `stage`, `done`, `total`,
`unit:"bundles"`, `created`, `available`, `reused`, `failed`, `reason_codes`.

States: running/cancelling then succeeded/partial/failed/cancelled. Stages:
validating/icons/sprites/fonts/catalog/complete. `done` is completed bundle work,
**never an icon count**. `total` may be null (sprite/font search stops when its
targets are found); hide denominator/percentage/ETA then. A final known stage
denominator describes only that completed stage, not a predeclared whole-job
total. There is no fixed 1,330 denominator or whole-job percentage.

The `catalog` stage uses `unit:"files"`, with done/total counting required and
optional specification entries examined, including unresolved recipes. It is
not a count of newly created images. The four extraction stages retain
`unit:"bundles"`; terminal complete retains the last stage's unit. Do not show
one combined percentage across bundle and catalog work. Inside the student scan
portrait and public portrait recipes `done` also advances once per portrait,
staying below the recipe's own end (gate 25-d B3); it still counts
specification entries, not newly created images.

Before completion `created/reused/failed` may be null; `available` counts only
validated published assets (initially zero). At success/partial, available is
icons+sprites+fonts, created is newly generated files and reused is unchanged
files reused from prior cache. Failed/cancelled counts remain null when exact
counts cannot be established. Missing reasons are summarized as `assets_missing`;
other bounded terminal reasons: cancelled, asset_cache_invalid,
asset_extract_failed, native_assets_missing, result_not_saved. No original path, key, stack trace or
exception text is emitted in errors. Consumers should use reason codes.

When extraction succeeds but native recipes are incomplete, the job ends
`partial` with `native_assets_missing`. Its existing created/available/reused/
failed counters still describe the supplemental icons+sprites+fonts, not native
catalog counts. Query status.native for those. A complete native catalog is
required before the image-free distribution constructs the real scanner;
failure uses existing bounded scanner error `asset_manifest_invalid`.

## User-local native catalog

Native generations live below the same user cache's `.native-v1/`, keyed by
source manifests/JSON, client catalog/revision, extracted font, generator and
Pillow version. Each generation has an ownership marker and immutable contents.
Publication atomically replaces a small pointer only after all present file
hashes, conserved requirements, input identity and cancellation are checked.
Incomplete or corrupt old generations and unknown files are not deleted.
Corrupt published files invalidate reuse; rebuilding publishes another owned
generation. A new publication invalidates the idle lazy scanner so its next
construction uses the current catalog. Existing complete development assets or
an explicit complete recognition override remain available for developer runs.

The first implementation renders the 600 reviewed numeric glyphs from the
local Medium font and prepares the two font members. Their v7 pixel parity is
tested. It copies only byte-pinned JSON specification inputs; it never copies
legacy recognition PNGs, screenshots or captures. The 2,426 remaining required
image recipes have no validated source/rendering path yet, so first native
preparation remains partial. New recipes require their source specification and
consumer validation; they cannot be replaced by encoded legacy images or by
marking required entries optional. No real game extraction/native acceptance
was performed for the implementation tests.

The start response precedes that job's events even for an immediate cache hit.
Per-backend generation and per-job sequence are monotonic. CF accepts only the
selected job/generation and increasing sequences; duplicates/old jobs are
discarded. Recover a gap with snapshot and treat its cursor as authoritative.
Only the current job is retained in memory, plus its last terminal result on
disk; after backend restart there is no resumable old job. Re-query status and
start anew. A stale cursor returns asset_prepare_job_not_found.

Start is an explicit action, not an idempotent restart request: active jobs return
asset_prepare_busy; after completion, another start checks/reuses the cache.
Cancel acknowledges a **request**, not terminal cancellation. Keep controls busy
until terminal/status confirms release. Cancellation is checked between bundles
and individual Unity objects/stages; an in-progress UnityPy decode must return
before cancellation completes. It does not terminate the decoding thread.

## Scanner and publication boundary

The production backend shares one atomic gate between scanner starts,
preparation and folder changes. Any active (including paused) scan rejects
preparation/folder change with scanner_busy. Preparation rejects scan/new prep/
folder changes with asset_prepare_busy. Gate scope is one app backend process;
running multiple independent backend instances over the same user cache is not
a supported coordination mode. No existing scanner event/response keys change.

Extraction stages in a sibling private directory. Cancel/failure removes only
that staging tree; publication renames the old target to a recoverable sibling,
publishes the checked staged tree, and rolls back on replace failure. A crash
between those renames is recovered by restoring the old sibling on the next
extraction. The previous version is pruned only after a new validated cache is
published. Input catalog/revisions/rarity and bundle stats are rechecked before
publication. Readiness is rechecked before announcing successful preparation.

The production scanner's SynthProvider uses the prepared cache loader. It
**never silently extracts during a scan**. If preparation is missing/invalid,
the synthetic tier reports SynthUnavailable and the existing detail/labeling
flow continues; packaged scanner recognition readiness is still the independent
`scanner.recognition.status`. A successful F2 job does not manufacture missing
packaged recognition templates. Legacy direct SynthProvider callers retain
their existing default behavior; the app backend uses explicit preparation.

## CF Dart changes before runtime commit

- New service DTO/interface (suggested `services/asset_preparation_service.dart`):
  strict request validators, status/game/cache/metadata/job/cancel DTOs, bounded
  enums and exact nullable counts; keep scanner DTOs separate.
- `process_app_service.dart`/app service surface: methods above and event stream;
  bind preparation events by job/generation and close subscriptions on restart.
- `mock_app_service.dart`: synthetic missing/stale/ready/partial/failure/cancel
  states, same scan/prep exclusion and start-response/event cursor semantics.
- First-run/settings controller: remember selected root, start/cancel/poll,
  snapshot gap recovery, null denominator handling and no false JP freshness.
- Process/contract/Mock/controller/widget tests: strict unknown-key rejection,
  restart/folder persistence, cursor filtering, busy and cancellation lifecycle.

XB edits no frontend files. Runtime may be committed only after the same-source
CF paired gate; synthetic tests do not establish real-client/native acceptance.
# Test discovery control

`BA_PLANNER_DISABLE_GAME_DISCOVERY=1` disables automatic Steam-library discovery
for process tests. It does not invalidate an explicitly selected user folder.
Tests that use an isolated repository and this flag can query status or clear a
folder override without inspecting an installed game. The default runtime keeps
automatic discovery enabled.

## R8: Plana-only preparation

`assets.prepare.start` accepts exactly `{}` or `{"scope":"plana"}`. The empty
payload preserves full recognition + Plana + native preparation and its legacy
job shape. Explicit null, `all`, other scopes and extra keys are rejected.
The start cursor is unchanged. Plana-only jobs add **optional `scope:"plana"`**
to job snapshots, events and persisted `last_result`; old/full jobs omit it.
Consumers must support this bounded optional field before enabling the request.

The scoped path validates the selected installed game's catalog/revision and
uses the existing Plana source-pin and cache-publication checks. It does not
call recognition `_cache`/`validated_cache`, extraction, native builder, or
`catalog_changed`; it never constructs or invalidates the lazy scanner.
Game identity validation still reads/hashes the installed catalog, and Plana
preparation still performs file IO/decoding, so this is not a zero-cost call.
No game window is needed. An unavailable Plana service/bundle returns
`asset_prepare_unavailable`; invalid installation keeps `invalid_game_dir`.
Neither starts a job, and both release the shared gate.

Scoped progress is `plana` then `complete`, always `unit:"files"`, `total:2`.
Only texture PNG and atlas count: ready is available2/failed0 with created2 or
reused2. No native-recognition readiness is implied. A pin mismatch fails the
job with `plana_pin_mismatch`, available0/failed2 and no texture decode. Other
Plana preparation failures use `plana_assets_missing`; unknown counts after
exceptions/cancellation stay null. There is no scoped `partial` state.
Recheck source identity and ready cache before reporting success. A malformed
or unavailable result never becomes a successful zero-file preparation.

Existing scanner/preparation/folder-change exclusion, response-before-event
ordering, monotonic cursors, stale-cursor errors, cancellation acknowledgement
and terminal persistence apply. Cancel waits for decoding and owned staging
cleanup; gate ownership remains until then. Cancellation is rechecked before
publishing a reused generation's pointer as well. Cancellation racing an
already-completed atomic publication does not delete that valid generation.
Old/unknown cache trees and the recognition cache are preserved.

### Automatic-start consumer policy (CF)

This method remains an explicit backend command; neither status nor startup
silently invokes it. CF's automatic controller must enforce all these rules:

- Eligible only when `plana.state == missing` and reason is
  `assets_not_prepared` or `installation_changed`, with a valid selected
  installation, known expected `source_pin_id`, and an idle shared operation.
- Attempt identity is the selected canonical `game_dir.path`, catalog SHA256,
  bundle revision and expected Plana source pin. Persist a bounded local record
  of attempted identities across app/backend restart; it contains no credentials
  and must not be exported. One accepted automatic start per identity. Manual
  retry is explicit and may repeat the same identity; the backend does not
  silently suppress manual calls.
- Reserve the identity before sending to prevent duplicate callers. A definite
  `scanner_busy`/`asset_prepare_busy` means no attempt was accepted: release the
  reservation and defer to the next idle transition, not a polling retry loop.
  After a lost response, query current status/snapshot before considering a new
  start. Cancelled/failed jobs do not automatically retry the same identity.
- Ready, missing installation/bundle, invalid bundle/cache, unknown ownership,
  pin mismatch and preparation failure/cancellation require status/manual action.
  Never fall back to `{}` or clear the attempt record just because ready paths
  are absent. Same-catalog asset repair with unchanged identity is a manual retry.
- Keep global preparation controls busy through terminal; do not infer idle from
  cancellation acknowledgement. Clear scope-specific UI only after terminal or
  recovered status. Read `plana.assets.status` to attach the renderer after success.

CF implements and verifies this controller after the XB contract commit and
pair confirmation. The backend tests use synthetic installed files; they do not
establish actual-client runtime duration or automatic UI behavior.

### Inventory titles for a window size

`assets.prepare.start` accepts `{"scope":"inventory_titles","resolution":{"width":1600,"height":900}}`.
The two dimensions must be positive JSON integers, with at most 16,777,216
pixels. A malformed payload or an explicit 1280×720 request returns
`invalid_payload`. The regular full preparation already provides those titles.
After dimension validation, the exact aspect check is `width * 9 == height * 16`.
For instance, 1366×768 returns `unsupported_window_aspect_ratio` with the two
integer dimensions in `error.details`.

The start reply carries the normal job cursor. Its events, snapshot and status
job carry both scope and resolution. The stage is `catalog` during rendering,
then `complete`, with unit `files` and total 4. Successful publication has
done=available=4 and failed=0 or null. Cancellation or failure has available=0.
Dedicated preparation leaves the previous full preparation's last_result intact.

#### scanner.session.start errors

If the selected target has no usable client dimensions, the capture error
applies. A known client size with an unsupported aspect ratio returns
`unsupported_window_aspect_ratio`. Inventory scanning at a supported non-default
size without a verified set of four titles returns
`recognition_resolution_not_prepared`. Both errors carry only `width` and
`height` in details. They occur before session creation or input. After
successful preparation the caller may retry the original request.
