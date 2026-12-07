# Scanner inventory events v1 (R-89)

An inventory scan reads every tile from the grid and never presses a slot to identify it. The session says
when its last game input is done (`input_finished`) and reports each slot as it is read (`slot_read`). The
final candidate stays the only authority for approval, application and history. Protocol version 1 and the
`scanner.session.event` envelope are unchanged.

## Negotiation

`scanner.session.start` accepts `inventory_events_version: 1` for `scan_kind: inventory` only; any other value
or scan kind is `invalid_payload`. The start response and `scanner.session.snapshot` echo it. A session that
did not ask behaves exactly as before: it may press slots and it never emits the two new event kinds (a
client that does not know them would discard them). It combines with `input_policy` and
`resume_effect_version`.

## No pressing

The only game inputs left are preparation (filter and sort checks), the clean first-page capture, page moves,
the first-page return and the return of the original selection. A tile the grid (synthetic tiles, the session
bank, catalog order) cannot name goes to review on its own, as an existing `scanner.candidate.unresolved_slots`
row: picture, up to three `candidates`, `order_choices`/`order_proposal` for equipment and ooparts, and
`detail_available` for equipment and ooparts as before. A confident bank identity whose two quantity reads
disagree also goes to review, with that identity first. Tactical BD and ooparts no longer drop their whole
image pass for one undecided tile. `PRESS_PROFILES` (backend) lists profiles that keep pressing; it is empty.
A profile added there after the live measurement still emits both events, and its `input_finished` follows
its last press and return. A displayed K quantity (10,000 or more) arrives as `quantity_kind: abbreviated`
with `thousands_quantity`; the exact value comes from the user (QPV1).

## `input_finished`

`{"event_kind": "input_finished", "input_finished": {inventory_scan_profile, pages, slots, read_slots}}`, with
`scan_kind: inventory`. `pages` is the pages walked, `slots` the occupied tiles seen, `read_slots` the slots
already reported by `slot_read`. It is sent once, after the session's last game input including every return.
**After it the session sends no game input**: any key, click, wheel, drag or return attempt fails with
`input_after_finished`. The planner may close its compact mode then. A session that ends before it sends only
`terminal`; one that fails after it keeps it and ends with one `terminal`.

| Profiles | Collection | `input_finished` |
|---|---|---|
| equipment, tactical_bd, ooparts | long image first | after collection, first-page return and selection return; before the analysis |
| tech_notes, presents, student_elephs, activity_reports | page walk | after the last page and the selection return; slots were reported during the walk |

Order: (page-walk `slot_read`s) → `input_finished` → (long-image `slot_read`s) → `candidate` → `terminal`.

## `slot_read`

`{"event_kind": "slot_read", "slot": {index, revision, state, item_id, candidates, quantity}}`, with
`scan_kind: inventory`.

- `index`: 0-based position in the sorted, filtered list (five per row), equal to the final candidate's
  `entries[].observed_slot` and the unresolved row's `slot`.
- `revision`: from 1 per index; the larger wins. Version 1 reads each slot once, so it is always 1.
- `state`: `identified` (`item_id` set, `candidates` empty) or `review` (`item_id` null, `candidates` as
  `[{item_id, score}]`, best first, at most three, possibly empty).
- `quantity`: null when unread, otherwise the QPV1 projection `{quantity_kind: numeric_candidate | abbreviated
  | unreadable, recognized_text, quantity, thousands_quantity}`.

Empty tiles and tiles outside the scanned profile are not reported. Results that may still be discarded (a
pressing profile's image pass before its live fallback) are never reported; the pass that stands reports its
slots. No pictures or window identifiers are included. The final candidate replaces every partial row; a row
the user already edited is never overwritten by a later `slot_read`.

## Recovery

Both kinds are part of the session event log. A client that sees `snapshot_required` resynchronizes from
`scanner.session.snapshot` `events` as for every other kind. Once the final candidate exists it is enough.

Shared cases: `fixtures/scanner_inventory_events_r89_v1.json`.
