# Student scan review persistence v1

A scan candidate is distinct from confirmed current. A terminal student session
(`completed`, `failed`, or `cancelled`) may apply an individually valid approved
candidate. An unfinished session cannot write. Inventory/tactical behavior is
unchanged. A failure on a later student does not invalidate earlier candidates.
Applying lays the candidate's values over the student's saved confirmed record:
a field the candidate carries (read, corrected, or cleared to null in review)
replaces the saved value, a field it does not carry (an observation skipped or
set aside, per-form stats a scan never reads) keeps it, and provenance follows
its value (AW-64).

`scanner.candidate.defer` takes exactly the same seven request fields as
`scanner.candidate.commit`. It saves the candidate as **pending review**, without
approval, training, current-state application or a scan-history entry. Response:
`candidate_id`, `candidate_revision`, `profile_id`, `revision`, and
`disposition: "pending_review"`. Profile revision advances atomically. Existing
revision-conflict and idempotency protections apply. Use a distinct idempotency
key for each candidate/action; retry the identical request after a write error.
A profile keeps one pending row per student (Q-P15). Saving one replaces the saved
rows of that student (rows keep no time, so the last saved reading stands) and
drops saved rows that would apply nothing, every value they carry being already
the student's confirmed value, and unidentified rows an earlier build saved (no
values, never applicable); the saved row itself is kept as sent. Committing any
scan candidate of a student drops that student's pending rows, the rows that then
apply nothing and unidentified rows, in the same current/history transaction.

The UI applies normal students individually and defers unapproved review rows.
It must continue past a review row and report separate applied/pending/failed
counts. A real write/revision failure is shown with its reason and remaining
candidates retained; it must not be reported as success or blindly retried.

When a student's four stats depend on another outfit's bond rank, the scan checks
them once it ends, and the check changes only review flags, never values (R-68):
an outfit this scan read, even without a sure identity, is checked with its read
rank and never solved for, so a mismatch stays in review (`student_stat_validation`
`mismatch` or reconciliation `equation_conflict`); an outfit the scan did not visit
counts as unowned only when the scan proved its student list showed every owned
student, or when the user answered it unowned in an earlier applied review and the
profile does not hold it (R-88, below); otherwise the student clears only when every
possible rank of that outfit adds nothing to the four stats (not owned or rank 1),
in a full, stopped or single-student scan. Anything else stays in review as
`student_stat_validation` `dependency_missing` with an `alternate_relationship`
dependency, which the UI words as "다른 복장의 인연을 알 수 없어 능력치를 확인하지
못했습니다".

A full scan starts on the student list, or on the lobby with one press of its
student-list button; any other screen refuses it with `student_list_required` and
no input (R-74). Before its first student input it reads the list: a tab other
than All or a lit filter marker refuses it with `student_list_filtered`, an unread
tab or marker with `student_list_unread`. The list proves that it shows every owned
student only when it also reads the search closed and the yellow-dot-only toggle
off (on the KR client, plain paper where the JP toggle sits reads as off). The proof
also needs no pause, no unidentified visit and a visit to every student the
profile already holds, confirmed or pending review. A restart keeps it (context
version 3); an edit does not.

Equipment slots enter that check as follows (R-75, R-73). The orange dot of general
slot 1-3 proves the slot empty where the trusted level has opened it; the dot of
slot 4 does not, since it also marks an equipped favorite that can still grow.
Slot 4 counts only for a student whose favorite the KR client shows according to
the scanner's student catalog, not the stat catalog's region columns. A favorite
read from its dot alone clears only in a full scan, when every other required
field is trusted, every other outfit's bond was read in the same scan, the four
stats match with the favorite empty and every tier the bond opens would change
them; its `favorite_tier_not_checked` evidence then becomes `verified`
`favorite_stat_proof`. A favorite that adds nothing to the four stats stays in
review. An edit that does not confirm slot 4, a revalidation, a change in its
family or a restart turns that evidence back to `favorite_tier_not_checked`.

Review answers (R-88). A review value for slot 1-3 must be `empty`, `locked`,
`level_locked` or `T1`-`T10`, and for slot 4 `empty`, `locked`, `level_locked`,
`love_locked`, `T1` or `T2`; a tier's level lies within that tier's cap. Anything
else, surrounding spaces included, is `invalid_payload` with `details.field` and
`details.allowed`, and the candidate is unchanged. A field listed in
`confirmed_fields` gets a `verified` `user_review` evidence row that reconciliation
trusts even beside the scan's own dot row; the dot alone never is. Other outfits are
answered with `relationship_ranks` and `relationship_unowned_ids` sent together.

Applying a reviewed student keeps two kinds of answers for later scans, in the same
transaction, in optional private `student_scan_answers` profile metadata: the
favorite the user confirmed where the scan saw only its orange dot, with a 16 x 16
grey fingerprint of the slot's tier area, and the other outfits the user answered
unowned (answering one as owned later drops it). A later full or single scan takes
the favorite only when its own dot-only read shows the same slot picture: the
`favorite_tier_not_checked` row becomes one `verified` `user_carryover` row with
`details: {answered_at, value, slot_fingerprint}`, the value and its provenance
follow, and the favorite needs no review. Another picture (crafted, upgraded) asks
again. An edit that changes slot 4 without confirming it turns that row back to
`favorite_tier_not_checked`; confirming it again records the new answer. In a full
scan an answered-unowned outfit counts as rank 0 only where the scan did not visit
it and the profile does not hold it, confirmed or pending review, so a wrong answer
shows as a stat conflict rather than a silent value. The reconciliation context does
not keep those outfits: a refresh after an edit or a restart asks again. Nothing
else about the answers is on the wire; the protocol schema is unchanged.

`scanner.review.pending` accepts `{profile_id}` and returns `profile_id`, current
repository `revision`, `session`, and a normal `snapshot`. The session is a new
completed capture-free student session. Its candidates retain IDs, revisions,
payload/evidence/audit, require review and are unapproved. They can be edited,
explicitly approved and committed through existing methods. Committing that
candidate removes its pending row in the **same** current/history transaction,
with the other rows Q-P15 drops (above). The session reopens only the last row of
each student that would still apply something; reading writes nothing, so rows an
earlier build saved stay stored until the next save or commit drops them.
No account names, full frames or specimen/training images are persisted here.

An unidentified student has the exact scanner-only payload
`{version:1, student_id:null, values:{}, provenance:{}}`, `review_required:true`,
`approved:false`, with uncertain `student_id` evidence. Its ID is unknown;
the UI shows it as "미식별" in its own group ("학생 n명을 알아보지 못했습니다"),
apart from the needs-review count, and never invents a catalog ID. From 1.0.0
the UI does not defer it (hold, bulk apply and "검토 마침" save nothing for it;
discard is off), and the review can be finished with it left; it cannot be
approved/applied until a real student identity and valid payload are supplied.
The backend still accepts its deferral (builds before 1.0.0 saved such rows),
but `scanner.review.pending` does not reopen a saved unidentified row
(gate 26 W1): it holds no values and cannot be committed, so it stays stored as
it is, outside the restored session.
A full walk continues past it; eight consecutive
unidentified screens stop collection normally with incomplete coverage, rather
than loop indefinitely. Capture/input/navigation errors keep their fail-stop
behavior. Catalogue absence versus recognition failure remains unknown unless
separate evidence identifies the screen.

The user may name the student of an unidentified screen (N1, 1.0.1):
`scanner.session.start` takes `student_identity_override: {student_id}` with a
base student ID, only in a single student scan without
`student_identity_filters`; another scan, an explicit null or any other key is
`invalid_payload`. A student the catalog does not know, one not released on the
KR server or one with several forms is refused with
`identity_override_not_allowed` (`details.reason` `unknown_student`,
`not_kr_released` or `multi_form`, with `details.student_id`) before any game
input. Each such read is a new session and generation; the earlier unidentified
candidate is neither changed nor saved. The basic tab must already be on screen
(`panel_wrong_start`, no entry input). The named student replaces only the
portrait match: a confident portrait of another base student fails the scan with
`identity_override_conflict`; each of the five attribute axes (attack, defense,
role, position, combat class) must be read and equal the named student's
runtime and canonical metadata, else `identity_override_mismatch` (an axis
differs) or `identity_override_unverified` (an axis is unread or unknown).
Growth panels return only to a basic tab showing the same five attributes. The
candidate's `student_id` evidence is one `uncertain` `user_selected_student` row
with `details: {selected_student_id, portrait_ref, axes}`; it requires review,
and approving it is refused with `review_required` until a revalidation
(`edited_and_revalidated_in_scan_page`) lists `student_id` in
`confirmed_fields` for the same student, which makes that row `verified`
(confidence 1.0, same source). `student_id` stays refused in `confirmed_fields`
everywhere else. The named student is never a training label and no portrait
sample is stored.

Pending rows live in optional `student_scan_review` metadata in the existing
profile transaction, separate from the five data buckets. Legacy profiles need
no eager migration; pending rows survive restart and are removed with their
own profile. They never contribute to calculations or confirmed ownership.

Report version identifiers come from the packaged manifest/snapshot when
available; selected-window DPI is measured read-only. Unavailable measurements
remain null, and caller paths/titles are never included. Native focus restoration
is bounded cleanup even on capture failure/cancellation; background full scans
restore focus only when the game took it, preserving a new user selection.

Full student scans add one progress event per collected unidentified visit. The existing scanner.student.full.collected event carries student_id=null and outcome="unidentified" together, never for retries, identified visits, or terminal events. Its current counts collected rows. This does not count as an identified student.
