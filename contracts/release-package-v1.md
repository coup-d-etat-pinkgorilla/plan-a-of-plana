# M6 / X1 release format v1

This is the committed offline packager/launcher boundary. The production update
launcher, actual first alpha ZIP acceptance and user upload are separate steps.
No network, installed client, shared-store write or lock update is performed by
`backend/tools/package_release.py`.

## Prohibited inputs and the final ZIP audit

Both the packager and Windows runtime-copy preflight reject env/credential/private
key files, database files/sidecars, GameAssembly.dll/global-metadata.dat, test and
fixture directories, private state, and known key-extraction tool names. Checks
are case-insensitive, include hidden files, and run before publication. Neither
image-bundling flag permits these inputs. No secret-file contents are scanned.
The separate root developer_tools build remains excluded from app packaging.

Windows sync builds a production-only portable Python using wheel RECORDs;
third-party tests/fixtures are omitted. It no longer copies the development
virtual environment wholesale. Build stamps omit flutterCommand, and the
packager also excludes old root .ba_planner_build.json stamps.

For the final ZIP, prepare a separate build/source allow-list before archiving:
`{"schemaVersion":1,"files":[{"path":"app/...","bytes":123,"sha256":"..."}]}`.
Its paths/pins come from the committed source export, verified portable-runtime
report, fresh Flutter/launcher build and explicitly generated release metadata;
do not derive it from the ZIP being audited. Run from backend:
`py -3.11 -m tools.audit_release_payload --zip <zip> --allowlist <allowlist.json> --report <fresh-report.json>`.
The audit requires exact membership, checks every payload SHA256/byte count and
CRC, compares the release manifest and rejects prohibited names even if listed.
Since R-100 (CM 2026-12-04) an app ZIP also carries one unchecked-hash `.pyc`
(PEP 552, CPython 3.11) in `__pycache__/` beside each Python source under
`app/backend/`: the allow-list names the sources only, never a `.pyc`, and the
audit compiles every allowed source itself from the verified ZIP bytes and
requires exactly those `.pyc` members, byte for byte and pinned by the release
manifest (a forged, missing or source-less `.pyc` fails).
Publish the allow-list/provenance and audit receipt with X2 packaging evidence.

## Files and identity

- `latest-app.json` and `latest-data.json` are **independent stable endpoints**.
  Writers follow `release-latest-v1.schema.json`. Launchers from 1.1.0 require the listed fields and ignore unknown descriptor, release manifest, snapshot and file-pin fields. Updater-owned markers remain exact. The required descriptor keys are `schemaVersion:1`,
  `releaseType:app|data`, `appVersion`, `dataVersionId`, `dataSnapshotSha256`,
  `zipUrl`, `sha256`, `notes`, `minLauncher`. Versions are semantic version strings;
  the URL is absolute HTTPS without credentials/fragment; SHA256 is lowercase hex.
  `releaseType` must match the endpoint. This split supersedes the original single
  `latest.json`; new generation does not write that ambiguous file. The schema of
  each entry remains v1. Publishing one channel preserves the other file's bytes.
- Versions (`appVersion`, `minLauncher`) are `MAJOR.MINOR.PATCH` with an optional
  `-prerelease` and no `+build` part; the packager and the launcher refuse any
  other form. They are ordered by Semantic Versioning 2.0 precedence: numbers
  compare as numbers and a prerelease sorts below its release, so `0.99.0` <
  `0.99.1` < `1.0.0-rc.1` < `1.0.0`. A rehearsal release before 1.0 uses a
  version below `1.0.0` (for example `0.99.0`), so that 1.0.0 supersedes it.
- `data-snapshot-v1.schema.json`: `.ba_planner_data_snapshot.json` records the raw
  lock SHA, both server pins and their client-file hashes, each pinned kind's
  provenance SHA and canonical files-map SHA, and the exact shipped
  `backend/data/**` file byte counts/SHA256s. `dataVersionId` is the selected pin
  (`jp` by default). Local store paths and source extract contents are not copied.
- Kind records are **lock references**, not a claim that every shipped field was
  regenerated or independently verified. Manual/KR/legacy residual fields retain
  their existing values/provenance. M3 removal is not implied.
- `dataSnapshotSha256` hashes the exact snapshot JSON bytes. It distinguishes
  regenerated data under the same game pin. A launcher compares this as well as
  app/data versions; a change in the Steam secondary pin is therefore observable.
- `release-package-v1.schema.json` defines the root `release-manifest.json` in
  the ZIP: release type/versions/snapshot SHA and every other archive member's
  portable path/byte count/SHA. The manifest does not hash itself. All other
  members must appear exactly once, with no unlisted members/case collisions.
  Newly generated manifests also record `bundledUiAssets` (boolean). For older
  manifests its absence means false. Only app manifests may set it true.

## App first, then compatible data

The launcher reads `latest-app.json` first and validates its app entry. If
`app.appVersion` is newer than the installed version, automatically install the app ZIP
first, subject to the user's automatic-update setting and version/downgrade policy. Never
apply a data ZIP to make up for a missing or invalid app descriptor. After the
new app starts, check `latest-data.json`. If app versions already match, only
consider a data entry with that **same appVersion** and a different
`dataSnapshotSha256`; a missing data endpoint or a data entry for another app
version means no compatible data update. Comparing the game version alone misses
rebuilds under the same pin. An app mismatch is not permission for a silent
downgrade. `minLauncher`, hashes and staging/rollback still apply. This follows
the user's 2026-10-19 automatic-update decision. An explicit check bypasses the
automatic-update opt-out once, at the next safe launcher invocation; GUI wiring
for that request is a separate paired slice.

Both descriptor URLs must remain reachable independently. Publish the current
app descriptor even when only data is released. If both URLs are assets of the
same GitHub `releases/latest` release, **attach both descriptors on every release**,
carrying forward the unchanged counterpart and its immutable ZIP URL. Keeping a
descriptor only on an older tag does not satisfy that latest-release URL. The
offline packager preserves a counterpart already in output-dir but does not
fetch one or claim a complete publication when that counterpart is absent.

## ZIP layouts and consumer rules

Full `app` ZIP: `BA Planner v7.exe` (explicit distribution launcher input),
`release-manifest.json`, `app/ba_planner_v7.exe`, `app/backend/**`, Flutter native
runtime/data, `app/.ba_planner_data_snapshot.json`, `app/CHANGELOG-data.md`.
The existing C# development launcher is not made update-capable by packaging it;
the first distributable bootstrap ZIP requires the follow-up launcher change.

Data ZIP: `release-manifest.json`, `app/backend/data/**`,
`app/.ba_planner_data_snapshot.json`, `app/CHANGELOG-data.md` only. No launcher,
Python source, EXE/DLL, profile or scanner image is included. `appVersion` is the
**exact compatible installed app version**. A data update cannot jump from another
app version or erase/replace `app/` using this partial tree. The updater must copy
the current app to staging, replace only these declared files, validate the full
staged data inventory, then swap the complete app with rollback. Files that were
removed from the old data inventory are removed only inside staging/backend/data,
based on the previous/new snapshot lists. No user-data directory is a target.
The full current app remains usable until the final swap succeeds.

Where the user folder and the account store may lie in a distribution (never inside `app\` or its update working folders, which a later update deletes) is stated once, in `startup-user-data-v1.md` under "User data location in a distribution (AW-56)"; the launcher and the backend both apply it.

Before extraction the updater checks minLauncher first (from 1.1.0, an insufficient launcher records `launcher_too_old` before download), then ZIP SHA and ZIP membership,
rejects absolute/drive/traversal/linked/duplicate paths, then checks each file and
the snapshot SHA. On mismatch it discards staging and runs the current app. No
launcher self-replacement is attempted while it is running. These are consumer
requirements, not implemented updater behavior in this commit.

## Generator

```powershell
cd backend
py -3.11 tools/package_release.py --mode data --bundle-dir ../release --output-dir ../release --app-version 7.0.0-alpha.1 --zip-url 'https://github.com/OWNER/REPO/releases/download/TAG/{filename}' --notes 'Data release description'
# Full app: use --mode app and add --launcher '../BA Planner v7.exe'.
# Public app bundles use the eight approved image paths automatically.
```

Replace OWNER/REPO/TAG and the version/notes; no upload is automatic. The filename
is `Plan-A-of-Plana-<mode>-<appVersion>-<dataVersionId>-<snapshotSHA12>.zip`.
`{filename}` is substituted only in this command argument; `latest-<mode>.json`
contains the concrete final URL. Publish the ZIP/checksum and both independent
descriptor endpoints according to the rule above. CLI output `latestPath` names
the descriptor actually generated in this call; `latest` contains its v1 entry.
The generator also writes `<zip>.sha256`, `.ba_planner_data_snapshot.json` and
`CHANGELOG-data.md` in output-dir. Use release as output-dir for the requested
release sidecars, or a separate debug folder for inspection.

Repeated identical generation produces identical ZIP bytes and one changelog
entry. A published filename cannot be overwritten with different bytes. Notes
cannot silently change for an existing release identity. The ZIP is generated
from pinned file bytes and its channel descriptor is atomically replaced last. Changed
inputs during archiving abort publication. A separate developer_tools bundle
beside the main release is omitted; private repository/log/cache state, developer
writers and unexpected game image/font payloads cause a full-package failure.

The public 1.0 app package admits eight exact image paths under
`data/flutter_assets/assets/`. Seven are `home_menu/{inventory,plan,pvp,scan,shittim,statistics,students}.png`.
The eighth is `studio_features/plan_a_title.png`. The release manifest hashes the
bytes shipped and records `bundledUiAssets:true` when at least one approved image
is present. Every other standalone image path fails packaging, including recognition
images. Neither historical alpha option widens this list.

The public GyeonggiTitle Medium font at
`data/flutter_assets/assets/fonts/GyeonggiTitle-Medium.ttf` is independently
allowlisted by SHA256. It is not a game extraction. When present, the packager
includes the unchanged `backend/licenses/GyeonggiTitle-LICENSE.txt` source notice
as `app/licenses/GyeonggiTitle-LICENSE.txt` and hashes it in the manifest. A
different font hash/path or conflicting bundled notice fails. The official
[Gyeonggi font use conditions](https://web1.gg.go.kr/contents/contents.do?ciIdx=679&menuId=2457)
permit embedding/distribution with programs and prohibit selling/transferring
the font itself for a fee. No frontend asset is changed by the packager.

M4 mappings and the first-run extraction spec remain separate.
Synthetic packaging tests do not satisfy CM's native acceptance decision D.


### D-ALPHA-RECOG: private alpha-1 recognition pack

`--allow-bundled-recognition-assets` is a separate, app-only boolean opt-in.
Historical alpha packages included recognition images. The current packager
continues to validate the separately approved recognition font path and hash.
The manifest records `bundledRecognitionAssets` (absent means false); data
manifests must keep it false. CHANGELOG-data records the private alpha-1 scope.
Only a fully verified pack reports native ready; F2 supplemental extraction
still runs and a failure does not invalidate the pack or scanner fallback.
First-run complete generation and the remaining2426 recipes are alpha-2.

### Packaging the launcher update channel

For an application release, pass both `--latest-app-url` and `--latest-data-url` to the
packager to configure automatic update checks. Their values are the HTTPS URLs
of the two independent descriptors. The generated `app/update-channel.json`
contains the strings `latestAppUrl` and `latestDataUrl`. Its length and SHA-256
are recorded in the release manifest. The output directory receives identical
bytes at `update-channel.json`. A conflicting file in the input bundle fails
packaging. A public application release must pass both flags; an app package
without them fails (AW-04: an installed app keeps the channel of its own app ZIP,
so an app ZIP without one never updates again). Only an attended or internal
build may pass `--internal-no-update-channel` instead: its ZIP carries no
`update-channel.json`, its CHANGELOG-data entry says so, and it is not published.
That option rejects the channel flags, a channel file in the input bundle and
data-only packages.
Data-only packages reject the channel flags and leave the published sidecar intact.
The optional app channel object `portraitPack` is written with `--portrait-pack-url` and contains an HTTPS `url`, integer `bytes` (1 through 33,554,432), lowercase 64-hex `sha256`, and a `file` matching `^[a-z0-9][a-z0-9_-]*(\.[a-z0-9_-]+)*\.zip$` of at most 64 characters. From 1.1.0 the launcher reads the app copy first for this object and installs under `ui-assets/packs/`. With no entry it uses its built-in eleven-portrait pack. A malformed entry stops the fetch. Older launchers ignore the channel extension.
Keep the bootstrap paths stable across app updates: `app/ba_planner_v7.exe` and its running-process name, `app/backend/.venv/Scripts/python.exe`, the app, app-staging, app-previous and app-rejected-* directories, the user root specified in `startup-user-data-v1.md`, `update-channel.json` and `app/backend/data/`.

### Third-party notice of an application package

An application package fails unless the bundle contains
`data/flutter_assets/assets/licenses/THIRD-PARTY-NOTICES.txt` with one paragraph
each for the GCC runtime in NumPy's OpenBLAS DLL
(`GPL-3.0-or-later WITH GCC-exception-3.1`), Pillow's FriBiDi loader
(`fribidi-shim`, `LGPL-2.1-or-later`) and the Material Icons font (`CC-BY-4.0`),
plus the program's MIT License text, and unless `LGPL-2.1.txt` and
`MaterialIcons-CC-BY-4.0.txt` next to it equal `frontend/assets/licenses/`. When
the bundle has `numpy.libs/libscipy_openblas64_*.dll`, the NumPy `LICENSE.txt`
must contain the GCC Runtime Library Exception 3.1 and the GPL-3.0 text.

The installed launcher looks first for `update-channel.json` beside the launcher,
then inside `app/`. It requires both URLs and ignores additional channel fields.
The publisher chooses the production addresses.

### Last launcher update result

The launcher atomically writes `update/last-result.json` under its user data root after an attempted check or a verified rollback. No channel or automatic checks disabled preserves the previous file. A manual check still overrides the preference. Failure to persist the result leaves the launch and update result usable.

After a `failed` result the launcher skips automatic checks for 24 hours from `checkedAtUtc` and preserves the file; a manual check still runs. An install root the launcher cannot write fails as `install_failed` before the payload is downloaded.

| Field | Allowed values |
|---|---|
| `schemaVersion` | Integer 1 |
| `checkedAtUtc` | UTC time to whole seconds, e.g. `2026-11-24T12:34:56Z` |
| `outcome` | `up_to_date`, `updated_app`, `updated_data`, `rolled_back`, `failed` |
| `reason` | For failure, one of `channel_invalid`, `download_failed`, `verification_failed`, `install_failed`, `recovery_failed`, or `launcher_too_old` (from launcher 1.1.0). For verified rollback, `install_failed` or `verification_failed`. Otherwise null. |
| `version` | Optional installed app version on app update or rollback, or installed dataVersionId on data update. Omitted on failure and up-to-date. |

The reader distinguishes an absent result from a malformed or unsupported file. Unknown fields, outcomes and unsupported field combinations are invalid. A rollback ends this launch's check before the next network request. The reason contains only a category.

### Public release payload inspection

The packager pins each selected input, launcher, and generated member (including
the release manifest) by ZIP member name, byte count, and SHA-256. It runs the
payload checker on those bytes before writing, then reopens the temporary ZIP and
checks its actual members against the same pins. A missing, extra, duplicated,
or changed member, or a blocking content finding, fails the operation before the
release ZIP and channel descriptors are published.

The packaging result includes `payloadAudit.before` and `payloadAudit.after`.
Each contains `checker`, `files`, rule counts in `rules`, and a `review` list of
rule, member and location. A review finding is available for release review.
The existing on-disk release manifest and launcher descriptor formats still
apply. A successful package check establishes the contents of that package.
Launcher installation and first-run generation require their own checks.

The Windows runner at `app/ba_planner_v7.exe` carries the reviewed ring logo
as four PNG icon resources (16, 32, 48 and 256 pixels). The checker verifies
the four hashes and their membership in the runner's English (US)
`IDI_APP_ICON` group before accepting those file offsets. Other embedded
images pass through the regular content checks.
