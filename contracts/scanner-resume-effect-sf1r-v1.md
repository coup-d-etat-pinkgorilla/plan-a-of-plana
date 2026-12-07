# SF1R: explicit resume effect, version 1

CF comparison accepted 2026-11-06 01:35. Schema and fixture publication only: runtime emission requires the paired frontend and same-source gate.

`scanner.session.start` optionally accepts integer `resume_effect_version: 1`, together with `input_policy: cooperative_sections_v1`, for student and inventory scans. No other value, boolean, null, or tactical scan is accepted. The version is immutable for that session. Start response and snapshot echo it. Requests without the version retain their exact existing payloads. Frontend currently opts in for cooperative student scans only; inventory queue opt-in is outside this slice.

`resume_effect` is one of `continue`, `reapprove`, `terminal`, `unknown` (never null):

| Value | Meaning at the acknowledged pause boundary |
|---|---|
| continue | Normal return from this input-free boundary; later independent errors/approvals/cancellation remain possible. |
| reapprove | The existing path will request a fresh input lease before executing the operation. No reuse of old approval. |
| terminal | The existing path ends this scan without replaying the interrupted input. Existing terminal outcome/cancel precedence is unchanged. |
| unknown | A definitive continuation path has not been established. No inference from reason, active history, or a low-level throw is allowed. |

## Complete emission map

| Message | New fields for opted-in sessions |
|---|---|
| start request/response | resume_effect_version only |
| paused event payload | resume_effect, required by session-aware runtime validation |
| pause/resume response | resume_effect only when control_state is pause_requested or paused |
| snapshot | resume_effect_version throughout session; resume_effect only when pause_requested or paused |
| snapshot.events paused payload | Original emitted resume_effect, never rewritten |
| resumed/terminal/input_section/progress/candidate events | None |
| cancel/input.answer/candidate/review/pending responses | None |
| report.summary/export | None; existing explicit field selection remains |

pause_requested always reports unknown. Pause acknowledgement and effect selection are atomic under the session lock. Generic/competing checkpoint without proven context defaults to unknown; an already emitted paused effect is immutable. Successful resume clears effect; a new pause starts unknown. Target-not-ready resume rejection retains the effect even if reason becomes target_minimized. Cancel/release/timeout/replay semantics do not change. Nested callbacks do not acknowledge a pause inside admitted input.

The JSON schema validates message-local structure. Control replies and paused events do not contain the negotiated version, so enforcing opt-in presence/absence requires session-aware runtime and frontend checks. Snapshot validates its version/effect dependency and rejects effect-bearing history without a negotiated version. Diagnostic schema remains unchanged (its event object is already open); no report extension is introduced.

## Frontend copy (CF-owned)

- terminal: 이어서를 누르면 끊긴 동작을 다시 하지 않고 스캔을 끝냅니다. 읽은 칸은 남아 있습니다. Esc를 누르면 지금 중지합니다.
- reapprove: 읽은 칸은 남아 있습니다. 이어서를 누르면 입력 전용 구간 승인을 다시 요청합니다. Esc를 누르면 중지합니다.
- continue: 읽은 칸은 남아 있습니다. 이어서를 누르면 계속하고, Esc를 누르면 중지합니다.
- unknown: 읽은 칸은 남아 있습니다. 이어서를 누르면 상태를 다시 확인합니다. Esc를 누르면 중지합니다.
- Legacy absence: existing copy unchanged. No active-history inference fallback.

Fixture: `fixtures/scanner_resume_effect_sf1r_v1.json`: six synthetic full-envelope timelines (four effects, legacy, inventory), each including pause_requested, paused event/control/snapshot, not-ready rejection, resume and cleared running snapshot. No captured images or user data.
