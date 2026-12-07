# Startup user-data migration boundary v1

Default user state is copied from the legacy user directory into its `v7/`
child once. Originals are retained. An owned UUID staging directory is verified
against before/after file hashes and atomically renamed; incomplete copies are
never exposed as the current repository. Explicit user/storage overrides skip
this default migration once they pass the location rule below. Symlinks/reparse
points, pending repository recovery, active OS locks and unrecognized
destinations still block copying.

Nothing else may create or write under the default `v7/` before the backend's
first migration has published it there; the backend never adopts a `v7/` it did
not create, even one holding only an update result or setting, and refuses it
with `v7_destination_unrecognised` at every start before reading any legacy
data (AW-30).

## User data location in a distribution (AW-56)

This is the one statement of the rule. The release launcher and the backend
(`backend/core/runtime_paths.py`) both apply it, and
`backend/tests/fixtures/user_data_location/cases-v1.json` holds the cases both
are tested against. It applies only when the backend runs from a distribution,
`<install root>\app\backend`; a source checkout and the test suites are not
affected.

An app update replaces `app\` as a whole (`app-staging`, `app-previous` and
`app-rejected-*` are its working names), so anything kept inside those folders
is deleted by a later update. Before reading or writing any user data:

1. `BA_PLANNER_USER_DIR` and `BA_PLANNER_STORAGE_ROOT`, when set, are full paths:
   a drive letter and separator (`D:\...`) or a share (`\\server\share\...`).
   A relative value (`user`, `.\user`, `..\user`), a drive-relative (`D:user`)
   or root-relative (`\user`) one and `~` are refused, wherever they would
   resolve: the launcher, the app (`app\`) and the backend (`app\backend`) each
   resolve them against a different folder. The `LOCALAPPDATA` value the default
   user folder comes from is held to the same test.
2. The user folder and the account store (`BA_PLANNER_STORAGE_ROOT`, otherwise
   `repository` inside the user folder) are judged by their actual location:
   `.` and `..` resolved, names compared without regard to letter case, and
   junctions, symbolic links, substituted drives and short names in the existing
   part of the path followed. Neither may be `app`, `app-staging`, `app-previous`
   or an `app-rejected-*` folder of the install root, or lie inside one. The
   install root itself and its other children are allowed.

The backend refuses with `user_data_location_unsafe` (source kept, restart
required); nothing is read, created or moved. The launcher shows why and
neither updates nor starts the app. Moving data that is already there is the
user's step.

The JSONL service opens before the copy starts. While migration is running,
every trusted request receives a correlated global `user_data_migrating` error,
before method-specific allowlists. Exactly `code`, `message`, `retryable:true`,
and `details` are present. Details are exactly:

```json
{"phase":"copying","completed_files":1,"total_files":3,
 "completed_bytes":1024,"total_bytes":4096,
 "source_kept":true,"restart_required":false}
```

Phase is checking/copying/verifying/initializing; the four counts are nonnegative
integers or null when unknown. Counts describe the current phase, not a global
percentage. Verification reads both source and staging, so its totals include
both. No filenames, paths or account data are exposed. There are no new methods
or unsolicited progress events. A client polls the same startup request (about
500ms apart) until a normal response or the existing blocked response arrives.
Do not treat progress as a successful empty account response, or terminate the
process because total migration time exceeds the normal 30-second probe limit.
Each individual request still has its normal timeout; a lost/unresponsive
process remains a failure. User cancellation/closing the app may stop the process.
Runtime metadata/asset paths and writable repositories bind only after migration
publishes the destination. Explicit user/storage roots retain the fast path.
Until migration has counted a file to move (a fresh install checks an empty
folder and publishes an empty copy), a request waits up to 2 seconds for it to
end and then gets the normal answer instead of `user_data_migrating`; a longer
check still answers with progress.

On Windows, migration filesystem calls use normalized absolute extended-length
drive paths (`\\?\C:\...`) or UNC paths (`\\?\UNC\server\share\...`). This
includes inventory, copy, marker publication, locks and owned-stage cleanup.
The system registry and process manifests are not changed. Relative keys in the
migration record retain their portable spelling; the prefix is an I/O detail.
[Microsoft's path-length documentation](https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation)
specifies these forms and their normalization requirements.

If migration fails, the JSONL backend remains available in a restricted startup
state. It does not construct ApplicationProtocolV1, scanner/preparation services
or a normal writable repository. Each trusted request receives the correlated
`user_data_migration_failed` response defined in the adjacent schema. This is a
global startup error, before all method-specific error sets. Success DTOs and
methods are unchanged. Malformed or untrusted envelopes remain ignored.

Details are exactly `reason`, `source_kept:true`, `restart_required:true`. Reasons
are allowlisted. OSError becomes `user_data_io_error`; exception messages, account
data, filenames and absolute paths are not returned or printed. Unknown migration
reasons become `user_data_migration_failed`. After resolving the cause, restart
the backend/app; a request cannot silently switch the blocked process to another
user root. An empty account or fallback writes into the legacy root are not used.

The developer-tool process retains its separate v1 one-shot error shape:
`{version:1,ok:false,error:{type:"UserStateMigrationError",message:...}}` and exit
code 1. It consumes the request before reporting the safe startup failure.

The persistent `.v7-migration.guard` file anchors an OS byte-range lock. Its
existence or age is not evidence of a live/stale lock. The handle owns the lock;
normal exit releases it while retaining the anchor. Leave the file in place.
Deleting an apparently old guard can split synchronization between processes;
the backend and tests do not automatically delete it. Only this invocation's
fresh staging directory is removed on an ordinary handled copy failure. A
cooperative close or process kill preserves a durable `.v7-migration-owner.json`
record and any copied payload. Under the same root/repository locks, the next
start reuses that stage only when its kind/UUID/source identity/full source hash
map all match and every staged entry is expected and contains no links. Exact
files are skipped; incomplete expected files are recopied, then both complete
inventories are checked again before atomic publication. No additional large
UUID copy is created on a normal interrupted retry.

Marked stages with unknown entries, changed source maps or multiple valid
owners fail closed with migration_staging_unrecognised,
migration_staging_source_changed or migration_staging_conflict. Nothing is
deleted in these cases. Older unmarked staging copies remain unknown and are
never automatically reused or removed; read-only byte comparison and an
explicit user recovery decision are separate. The two real legacy copies are
not retroactively assigned an ownership marker by this change. The ownership
record is written as `.v7-migration-owner.tmp` and renamed into place, so a
cut-off write leaves an unmarked stage; a stage whose only entry is a
`.v7-migration-owner.json` that is not complete JSON (an older build's cut-off
write, made before any payload) is likewise skipped and left in place, however
many source files there are now (such a record is read up to 16 MiB; a larger
one fails closed), while a broken record beside any other entry still fails
closed (AW-40).

CF pairing: PlanningProtocolClient accepts the new global code before method
allowlists and validates both exact detail shapes. Existing typed success DTOs and Mock
methods are unchanged. Add process coverage with synthetic LOCALAPPDATA or
explicit temporary user/storage overrides. Tests must never use the actual user
directory. Native user-data migration and first-run explanatory UI remain
separate acceptance/CM follow-ups.
