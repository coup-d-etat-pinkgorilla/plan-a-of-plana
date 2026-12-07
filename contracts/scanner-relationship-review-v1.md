# Scanner relationship review v1 (R7/R5)

`scanner.candidate.review` and `scanner.candidate.revalidate` accept two optional
candidate-local answer fields. They do not create or change alternate-costume
records in confirmed profile state.

```json
{
  "relationship_ranks": {"10122": 41},
  "relationship_unowned_ids": []
}
```

- Rank keys are canonical positive decimal character IDs; values are integers
  1–100. Zero, null, booleans, noncanonical keys and unrelated costume IDs fail
  with `invalid_payload` before candidate mutation.
- `relationship_unowned_ids` contains distinct positive integer alternate IDs.
  An ID cannot occur in both fields of one request. This is an explicit user
  declaration of no contribution, never an inference from a missing profile row.
- Send **both fields** to replace the complete candidate answer set. Sending
  `{}` and `[]` clears overrides and uses confirmed profile context, with absent
  ownership remaining unknown. Missing both fields preserves previous answers.
- For compatibility, ranks alone merge into existing answers and remove those
  IDs from the unowned set. An unowned array alone replaces that set and removes
  its IDs from stored ranks. Changing the candidate's student identity clears
  previous answers unless new answers are explicitly provided for that identity.
- Empty ranks alone retain the existing full-scan batch context. Batch values
  are not confirmed profile records. Only this candidate's valid alternate
  ranks are persisted when deferring a full-scan candidate.

## Candidate rows

`student_stat_validation.details.relationship_contributions` contains the current
student and all alternate costumes as soon as the student identity resolves,
including required-field/weapon/potential early returns. Each row retains
`kind`, `student_id`, `schaledb_id`, `rank`, `owned`, `applied`, and `modifier` and
adds:

| Field | Meaning |
| --- | --- |
| `display_name` | Static display label, independent of profile ownership |
| `ownership` | `unknown`, `owned`, or `unowned` |
| `confirmed_record` | Whether this character has a confirmed profile record; independent of candidate overrides |

`owned` remains a compatibility boolean (`ownership == "owned"`). Never use its
false value alone to infer unowned. `rank` is null for unknown/unowned. Explicit
unowned skips that contribution (`applied=false`, `modifier=null`) and resolves
that dependency. It does not guarantee matching total stats. `applied=false`
also occurs before calculation, so consumers must inspect ownership and evidence
status rather than using it as a sole failure reason.

Identity/name resolution uses the local character/form refs and canonical
metadata. If a newer stat record precedes canonical metadata, its static path
is the row ID; a recognized swimsuit suffix gets the existing base Korean name
plus `(수영복)`, otherwise the static path is the readable fallback. In this
packet, `10148` resolves to `iroha_swimsuit` / `이로하(수영복)`. Such a row is
editable by numeric ID without adding it to the profile or requiring a portrait.

The report export whitelist is unchanged: reports include dependencies and
stat comparisons, not these display rows or user answer maps. The live candidate
response is the source for the editor. A missing report row does not imply a
missing runtime row.

## Deferred review and application

`scanner.candidate.defer` persists optional `relationship_inputs` alongside the
existing pending row: `{ "ranks": {"10122":41}, "unowned_ids": [] }`.
The reader still accepts old rows without this field. New rows validate types,
ownership conflicts and alternate membership on load. Approval is never restored.
This is an additive current-reader extension; older binaries with an exact-key
pending reader cannot consume newly saved rows containing it.

Open `scanner.review.pending` without discovering or connecting a game window;
use its new session ID/generation and the candidate's latest revision for all
subsequent calls. Review with `approve:false` (including corrected candidate
values/confirmed fields), optionally revalidate, then review with `approve:true`
and commit against the current repository revision. Each review/revalidate
increments the candidate revision; revalidate always clears approval.

For restored sessions with the real validator, commit requires successful
`student_stat_validation=verified` and explicit approval. Stored evidence alone
does not authorize application. Missing dependencies/stat mismatches remain
blocked even if approve=true was requested. Other field evidence and the
existing manual-review rules remain in effect.

Editing/revalidating does not silently persist a queue update. If the user holds
the edited candidate again, call defer with its new revision, current repository
revision and a new idempotency key. Commit updates only the current student and
atomically removes that candidate from pending. Write/revision failures retain
the pending row and confirmed current; retry under the existing commit contract.

## Verification boundary

`tests.test_relationship_review_recovery` uses the real calculator, real
JsonRepository and strict request/response schema. It exercises a previously
captured S4 Mika fixture with known rank41, a separately labeled synthetic
unowned scenario, and 24 sanitized report payloads with their ranks left unknown.
The report test preserves full-scan batch context and checks the same missing
dependencies after restoration. It does not infer user alternate ranks or claim
their 24 actual candidates now pass. Frontend input/consumption and fresh CF gate
are separate from backend completion.
