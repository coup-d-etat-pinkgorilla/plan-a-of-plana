# Tutorial cleanup startup error

If startup cannot safely recover an orphan tutorial, the process exposes no
ordinary accounts or native scanner and replies to every trusted request with
`payload.error` containing exactly `code: practice_cleanup_failed`, a non-empty
safe `message`, and `retryable: true`. It serves JSONL until EOF and exits zero;
the user resolves the storage/ownership problem and restarts. Untrusted envelopes
are ignored as before. Paths and raw exceptions are never returned.

`startup-practice-v1.schema.json` is the global response schema. The client must
recognize it before method-specific error lists. This shape differs from X3's
`user_data_migration_failed` error and its required details object.

The public process composes `TutorialApplicationProtocol` over the ordinary
`ApplicationProtocolV1`. The latter remains the common per-repository dispatcher.
Ordinary profile reads optionally include boolean `is_practice`; absence means
false. Normal create/update cannot set it. Mixed real/tutorial history queries,
ordinary deletion of a tutorial and scanner scope violations return
`practice_profile_required`. Existing scanner methods, enums and events remain.

Owned repositories live under `repository/tutorial-practice/owned/<server-token>`.
Neither caller paths nor display names grant deletion ownership. A durable
registry and matching marker, canonical paths and reparse-point rejection guard
cleanup. An OS process lease is held only while practice-owned state exists;
idle ordinary backends do not reserve it. It prevents a second backend from
recovering a live tutorial. An idle backend that later acquires an abandoned
lease recovers the orphan before exposing any practice state. Lifecycle changes persist an intent before deleting old state and
persist complete request/response receipts afterward. Retries finish that intent
before returning the original response. Unknown directories and bad markers are
preserved and block exposure. This is process-crash recovery; power-loss
durability has not been certified.

A registry-reserved empty directory can be removed after a crash between
mkdir/marker publication or marker removal/rmdir. Nonempty unmarked directories
and unregistered directories remain protected.

Seed/reset use the common student and inventory writers and one synthetic prior
scan session, with two bucket events. The resulting revision is the base revision
plus two, matching CF's Mock. The synthetic prior scan is dated one day before
seeding. Reset first closes all virtual sessions and replaces
the owned repository, retaining the practice profile ID and invalidating old
session IDs. End/recover use the existing profile deletion journal and root guard
then v1/v2 participant order, remove owned caches and restore a surviving origin
or another valid real selection. Ordinary account contents are never copied.

Each participant lock (`.tactical.lock`, `.tactical-v2.lock`,
`.tactical-share-v1.lock`) is written in full under a temporary name and then
renamed into place, so an interrupted write never leaves an empty or cut-off
lock under its own name. A lock found when its folder's OS guard is newly taken
has no live holder. One whose text is exactly this lock's text is removed, in any
folder, as before. One that is empty or the start of that text, as an older
build's interrupted write left it, is removed only in a tutorial account folder
being cleaned up, and the startup record (stderr) gets one line: the lock's
name and size, no account name or folder path. Any other content, and an empty
or cut-off lock in an ordinary account folder, stays and still blocks (AW-68).

Student, tech-note and tactical BD replay use fixed content revision 3 through the
existing ScannerSessionService. Tactical BD is explicitly synthetic. No native
capture/input, installed client asset read, real sample training or recognition
accuracy claim is part of tutorial replay. The Yuuka evidence image is a labeled
synthetic tutorial crop. Existing forward-contract fixture runtimeImplemented
false records the original contract-only commit; the runtime trace for the paired
slice is separate evidence.

The preceding X3/M3R paired commit and freeze release are complete. This runtime
has been applied to main with tracked shared fixtures and the Maki correction.
Full Python, Almanac/diff and a new same-source CF gate are required before its
product commit. Focused tests alone do not certify release or native scanning.
