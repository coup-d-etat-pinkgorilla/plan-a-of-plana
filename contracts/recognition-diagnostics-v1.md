# R3/R4 recognition diagnostics v1

Additive, opt-in fields on `scannerDiagnostics`: `recognition_observations` and
`recognition_failure`. The definitions in scanner-protocol-v1.schema.json are
closed objects. Legacy start/event/snapshot and completed-student event enums
are unchanged. Only report.summary(include_diagnostics=true) and report.export
with context.scanner_diagnostics expose these observations. The client must not
send either recognition field back in report request context.

`recognition_observations` has version=1, generation, discarded_count, attempts
(max32). Each entry describes an attempted Basic Info screen, including repeated
navigation visits, rather than a unique roster count. visit_index increases at
_scan_current; completed_visits is the number completed before this attempt.
Capture retries share the entry and attempt=1..3 (including an entry-recovery capture). The failure record uses the
number actually completed at failure (a subsequent form/navigation error can
occur after that screen completed). A fresh identity capture clears confirmed
student_id; an earlier student is never used as the failed student's identity.
A confirmed alternate form has its exact canonical ref. Canonical membership is
validated against student_meta; pattern matching alone is insufficient.

Failure records the last confirmed identity in that visit. The game may have
moved to another student since that observation. For `panel_open_failed` and
`panel_restore_failed`, summary and JSON export may include `recovery` when
an explicit exception cause exists. The object contains version 1, one to four
closed kind/code pairs in nearest-cause order, and a boolean `truncated` for
longer or cyclic chains. Unknown exceptions map to `unknown/unknown`. Read
only explicit causes and emit only enum values. Earlier reports omit this key.
See `fixtures/scanner_recovery_sf2_v1.json` for six accepted and seven rejected
failure payloads. Both decoders must accept this contract before emission.

The SF2 control change targets the following user-visible outcomes. The existing
section boundary owns the pause reason and releases any held input before resume.

| Trigger | Before SF2 | Intended result after SF2 |
| --- | --- | --- |
| Section stops during open, basic screen restored | Candidate can contain `weapon_panel=partial` | Propagate the section stop. User input pauses with `input_detected`. The stopped read contributes no partial evidence. |
| Section stops during restore | Terminal `panel_restore_failed`, recognition code `unknown` | Surface the section's existing reason. Decline uses `input_section_declined`, expiry uses `input_section_expired`, unavailable authority uses `input_section_unavailable`. After resume, terminate the interrupted transaction with `input_section_unavailable`, or `input_focus_changed` / `input_geometry_changed` when the corresponding input diagnostic exists. Cancellation terminates with `cancelled`; an input release failure terminates with `input_release_failed`. |
| Basic screen belongs to another student during restore | Terminal `panel_restore_failed`, recognition code `unknown` | Keep the terminal stop. Record `error_code=panel_restore_failed` with the inner `scanner/panel_student_changed` cause. |

Identity contains up to two full-catalog canonical competitors, scores, margin,
source, scope and verified-basic flag. It uses existing computed ranks and makes
no additional matching call. Weapon includes student-star gate, final
state, four basic star occupancies/similarities, detail needed,
opened, read attempts/result and verified restoration state. null means not
observed; uncertain, skipped, not_supported and failed are distinct.
Bond layouts contain position digits and scores/margins, composed rank, sample
kind and bundled conflict; heart_ratio/independent_rank remain null if the existing
reader did not run them (including accepted bundled bank early return).
The independent conflict keeps result.value null. A number here is an observed
candidate, never a user-confirmed answer; no threshold/fallback/learning change.
Existing stat dependency_missing evidence remains separate in the report.

All scores are finite0..1 or null; bool is not an integer. Reject unknown keys,
IDs/enums, invalid lengths, generation mismatch, duplicate attempts/ROI names,
and inconsistent crop state. In-memory diagnostic metadata cannot contain text
outside the schema. Each session owns a trace. New scan/close expires previous
images; deleting/applying a candidate releases its original matching images even if identity was corrected during review. No new
persistence or profile reads, and export never captures fresh images.

## Images

The existing explicit include_images choice gates bytes. Diagnostics request is
also required. CF must expand the consent explanation to illustration, weapon
state/star/level and bond heart/number cells, and show included/omitted reasons.
The v1 registered geometry is pinned in recognition_diagnostics.REGISTERED_REGIONS
from the public recognition v1 region specs. Changed/custom geometry is unsafe_region,
never a full-frame/nameplate fallback. Original registered crops are retained;
no arbitrary resizing is performed. Source size, spec_version, dimensions,
PNG bytes and SHA-256 describe the actual image, not the whole frame.

Metadata max32 attempts, memory max128 PNGs and8MiB, each PNG512KiB/512x512
and area<quarter of source. Latest-attempt slots are reserved during export; old images are evicted first to preserve the latest
attempt, even if it produced no candidate. Sources above512px are omitted, not
resized (e.g. large illustration at1440p). Consent false yields no PNG and reason
consent_off for retained images. Other reasons: not_captured/not_supported/
limit_exceeded/unsafe_region/expired. A retained but unselected student's images
are not exported; selected canonical IDs and the last attempted screen are included.

ZIP remains version1 and8MiB/128 PNG/16MiB expanded. Diagnostic-only ROI rows
have reader=recognition_diagnostic, candidate=null, visit_index, field=name,
source_size, path, size, bytes, sha256. They are bound to the matching typed ROI
metadata and manifest; strict replay rejects mismatched/duplicate/missing rows.
They are not passed through an OCR replay reader and do not set recognition_replay
true by themselves. Existing weapon/inventory reader behavior is unchanged.

## CF pairing and next real runs

Read scanner_recognition_diagnostics_v1.json with the matching main schema.
Support optional typed summary/export fields; consent explanation and ROI counts /
unavailable reasons are CF-owned. No frontend code is included in this XB slice.
Full backend PASS and a fresh same-source CF gate are required before commit.

NEW_REPRO_REQUIRED: collect separate reports for the23-student stop and single
Aris/Aris(maid) weapon state, plus Nagisa/Ako(dress)/Mika(swimsuit) bond ranks.
User provides current actual number versus observed number/blank, student outfit,
star and weapon state/level/star. Export before editing candidate answers. Do not
request full screenshots, nickname, UID, friend codes or old private samples.
