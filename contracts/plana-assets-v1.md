# NP0035 display assets v1

R-44 (2026-11-26): no baked bundle ships. Preparation makes the texture, the atlas
and the motion bundle (`plana-baked-v1.md` format) from the user's installed client
into the user cache. The status wire shape below is unchanged.

R8 adds explicit `assets.prepare.start` payload `{"scope":"plana"}` for the Plana
display assets alone. The full empty-payload operation is unchanged. Scoped
job fields, gate/cancel semantics and the one-attempt automatic consumer policy
are specified in `asset-preparation-v1.md` under R8; status itself stays read-only.

`plana.assets.status` is a local protocol1 request with payload `{}`. It is
read-only: it neither prepares assets nor creates the native scanner. Schema:
`plana-assets-v1.schema.json`; synthetic producer examples:
`fixtures/plana_assets_v1.json`. Paths are local renderer inputs and must never
be copied to user diagnostic exports, UI errors or remote messages.

The response has `format_version:1`, `state:ready|missing|pin_mismatch`, a bounded
`reason`, `source_pin_id`, `expected_source`, `actual_source`, `required:2`,
`available:0|2`, `failed:null|0|2`, `bundle`, `texture`, `atlas`. `bundle` carries
the verified motion manifest/geometry/clips paths of the selected cache generation
and is non-null only when ready. `source_pin_id` and `expected_source` come from the
build's verified source list, so they are known before anything is prepared.
Ready texture has local path, bytes, SHA256, width and height; atlas has local path,
bytes and SHA256. In both non-ready states bundle, texture and atlas are null: clear
any previous character and show only the dialogue strip. Missing files and
invalid generations never return stale ready paths. Unknown methods/unconfigured
service use the bounded existing protocol error shape (`plana_unavailable`);
extra request keys use `invalid_payload`.

Expected raw-source match keys are exactly `skel_sha256`, `atlas_text_sha256`,
`texture_raw_sha256`, `texture_width`, `texture_height`, `texture_format`,
`texture_raw_bytes`, `mip_count`. The digest is SHA256 of sorted compact UTF-8
JSON plus newline containing those eight keys. Skeleton and atlas are original
TextAsset bytes; texture hash is undecoded Texture2D image payload, before PNG
conversion. PNG hash checks generated-cache integrity, not source compatibility.

Only these existing keyless addresses are used:

- `assets/_mx/spinecharacters/np0035_spr/np0035_spr.skel.bytes`
- `assets/_mx/spinecharacters/np0035_spr/np0035_spr.atlas.txt`
- `assets/_mx/spinecharacters/np0035_spr/np0035_spr.png`

Preparation requires all eight match keys, and the pin must be in the build's
verified list (`core/plana_assets` `SUPPORTED_SOURCES`), before decoding the
texture or producing motion; otherwise it reports
`pin_mismatch/installed_source_mismatch`, failed2, decode0, produce0.
Original skeleton and bundles are read only and never copied: the skeleton is
parsed in memory and only derived geometry/clips are written. Atlas bytes remain
unchanged. Consumers bind the explicit texture path to the baked final UVs;
do not reparse the atlas to rotate or remap those UVs.

The converter (`core/plana_clean`, standard library only, written from the
public Spine format documents; provenance in `docs/plana-converter/`) evaluates
the pinned rig and writes the clip set the tutorial reads: `src:Idle_01` plus
`blink:00..20,99` (23 clips; the `full` set of 81 clips is a measured
alternative). It checks the same source pin itself and ends with an explicit
error on any other revision. `PRODUCER_VERSION` (`core/plana_assets`) changes
whenever output bytes would change; generations from another version or clip
set are not ready.

The converter runs on its own daemon thread. A cancel answers `cancelled` at
once; the converter is told to stop and that thread removes its stage when it
ends, so nothing is published. One bake runs per backend process: a new
preparation waits (stage `plana`, done 0) until an earlier cancelled bake has
ended. Closing the app does not wait for the bake; stage folders it leaves
(`.plana-stage-*`, with the converter's `.ow-l-*` temporary inside) are removed
by the next preparation, only inside the cache root and only known members.

Cache is `<BA_PLANNER_USER_DIR>/assets/plana/np0035/v2/` or the ordinary
LocalAppData user-root fallback (the v1 folder is never read). A storage-only
override does not relocate display assets. `owner.json` (format2) identifies this
cache; unknown contents or linked paths are refused. Immutable generation
directories are `<source_pin_id>-<cache_manifest_sha16>[-repair_nonce8]/`, with
exactly `manifest.json`, `texture.png`, `atlas.txt` and `motion/` holding exactly
`manifest.json`, `geometry.json`, `clips.bin`. The cache manifest
(`ba-plana-user-assets` format2) pins all five files and records the source,
`producer_version` and `clip_set`. Each generation is staged, validated
(`read_bundle`), fsynced and renamed once; `current.json` atomically selects a
complete generation; `last-attempt.json` records bounded source mismatch info,
or, after a failed preparation, `error: {step, type}` (the failing step and the
exception type only; no message, which may hold local paths).
Old/corrupt generations remain untouched; cancellation removes only this job's
known staging files, and a later prepare removes a crashed job's known staging
files. All five hashes and the motion structure are checked on status (cached by
file identity); watched installed catalog/bundle file identity changes invalidate
readiness and require source-pin revalidation by prepare, which reselects an
existing valid generation without decoding. No catalog change alone proves a
source mismatch. A successful retry supersedes a stale failure receipt.

`assets.prepare.status` adds `plana` with the same status shape whenever a Plana
service is configured (always in the app). After the primary extraction cache
validates, `assets.prepare.start` prepares NP0035 in stage `plana`, unit `files`,
progress0/2 (start), 1/2 (texture and atlas staged), 2/2 (motion staged and
validated). Two image inputs are counted; the motion bundle is part of readiness
but not counted; cache receipts/metadata are not counted. Created/available/reused/failed
are added to ordinary terminal totals. Failure yields partial with
`plana_assets_missing` or `plana_pin_mismatch`; cancellation keeps its established
terminal policy. If primary extraction itself fails, this supplemental stage is
not attempted. Native recognition availability and display assets remain separate.

A new verified source needs an app update (the pin list and producer are code).
Packaging rule 9 still refuses `backend/data/plana/v1/`; the package holds no
Plana-derived file. Six tutorial expression mappings and automatic blinking are
the user's X2Z choices (`plana_expression_clips.dart`).
