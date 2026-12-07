# Backend startup progress v1 — T1 / #38

Status: contract-only. This slice adds a schema, shared fixtures and contract tests;
it does **not** emit events or enable the title UI. Runtime producer and CF decoder
must be paired in a later same-source gate before enabling this capability.

## Transport and compatibility

The method is `backend.startup.event`. It uses the protocol-1 envelope, including
the required `id` (missing from the October 31 draft). See
`backend-startup-v1.schema.json` and `fixtures/backend_startup_v1.json`.
`id` is exactly `startup:<boot_id>:<sequence>`. `boot_id` is a random UUIDv4 for
this backend process, independent of profiles, paths and machine identifiers.

The future paired launcher must opt in with `BA_PLANNER_STARTUP_EVENTS=1` before
spawning the backend. Absent, empty or any other value means no startup events.
The old client must receive exactly its current wire behavior. Request-time
negotiation alone cannot cover early imports. This environment switch is a
reserved activation contract, not implemented by this slice.

Bootstrap publishes sequence 1 before heavy application/data imports, using only
the standard library and a minimal output writer. All later startup events and
ordinary responses share the same serialized, flushed JSONL writer. There must
be no competing direct stdout writes. `JsonlMultiplexer.publish_event` currently
requires scanner/session or preparation/job IDs: sending this event there without
adding an explicit startup stream is invalid. Do not invent a scanner session or
hold startup events until a scanner start response. Runtime implementation must
test writer handoff and concurrency; this contract test does not prove them.

## Actual work units

The denominator is fixed at five for v1. This is completed bootstrap work, not
elapsed-time percentage or a remaining-time estimate. Each unit finishes once.
Cached/no-op work may finish quickly, but it must actually have been checked.

| Active stage | Units / progress | Completion boundary before next stage |
| --- | --- | --- |
| loading_services | 0 / 0.0 | Minimal startup, migration and protocol infrastructure loaded |
| checking_user_data | 1 / 0.2 | Startup migration/verification succeeds; destination is safe to bind |
| loading_metadata | 2 / 0.4 | Application imports and canonical metadata/inventory catalogs are loaded |
| warming_calculations | 3 / 0.6 | Planning lookup caches and tutorial cleanup/application binding finish successfully |
| reading_accounts | 4 / 0.8 | First normal profile list/current response is successfully written and flushed |
| ready | 5 / 1.0 | Terminal; no later progress from this boot |

Metadata warm-up must be separated from calculation warm-up when instrumented;
the existing single `warm_backend_data()` call cannot justify invented intermediate
events. These stages never initialize the scanner, discover a game, extract assets
or perform input just to advance title progress.

The initial event is loading_services, sequence 1. Events follow table order,
with sequence increasing by exactly one on this reliable stream. No skipped stage,
duplicate sequence, regression, denominator change or timer-generated progress is
valid. No heartbeat is required. Empty successful account lists are success.
`repository.profile.list` or `repository.profile.current` success must precede
ready on the **same active process connection**. Migration/cleanup errors, timeouts
and failed account responses never count as success. Ready may not overtake the
response in the writer queue. A success belonging to a previous boot is irrelevant.

On unrecoverable startup failure emit terminal stage `failed`, preserving the
current completed units/progress, with `failed_stage` naming the active stage and
one bounded reason: initialization_failed, user_data_migration_failed,
practice_cleanup_failed, account_query_failed. Do not emit a false 100%, restart
automatically or hide the existing startup error. Migration in progress is **not**
a failure: the normal user_data_migrating response remains authoritative. Failed
stage must match the last active stage; no event follows ready or failed. Crashes
before the writer exists may have no event; the existing process failure path applies.

## CF consumption and presentation

Bind the first valid sequence-1 bootstrap event to the current process connection.
Do not accept an event from an old connection merely because its boot ID differs.
On explicit process restart clear old progress, sequence, account-success and
slow-notice state; bind the new boot. After binding, events with another boot ID
are ignored, not adopted. Validate envelope and semantic sequence/counter/id rules
before updating UI. Malformed current-boot events must not advance the title.

Before the first event, show ‘백엔드 시작 중’ without a made-up numeric progress.
CF renders the user-chosen diagonal bar in the Space-keycap position and localized
phase text. After more than 10,000 ms from the current launch, if not ready/failed,
show one help line. The client monotonic timer controls only this line: it never
changes progress or triggers a retry. Restart resets the timer.

The existing migration overlay takes priority over title progress and uses its
own file/byte counters. Keep title state behind it and resume presentation only
after migration clears; never combine file/byte progress into these five units.
Retain the existing startup error UI for failures. Exact wording/layout is CF-owned.

## Privacy and acceptance

Payload keys are closed. No exception text, filesystem path, file name, account
name, nickname, UID, friend code, HWND, PID, input value or machine identity is sent.
The only identifiers are the ephemeral random boot ID and event correlation ID.

Schema tests cover shapes, all unit boundaries, failures and forbidden additions.
The trace reference in the contract tests additionally checks ordering, stale boot,
restart, first successful account response and terminal semantics. It is a contract
oracle, not a runtime producer or Dart decoder. The later paired runtime slice must
exercise delayed/failed imports, migration/no migration, cleanup failure, empty
accounts, connection restart, stdout serialization and 10-second/overlay UI behavior
using isolated synthetic data. Actual startup latency is not verified by fixtures.
