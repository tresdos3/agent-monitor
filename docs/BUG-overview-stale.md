# BUG: Overview counters never update; agents never show running

**Status:** FIXED — pending manual merge (issue #5)
**Reported:** 2026-11-30 by @tresdos3
**Severity:** Medium (misleading observability UI; no data loss)
**Component:** Overview panel / sidebar — counters and agent glyphs

---

## Summary

`Running`, `Completed`, and `Failed` stayed at `0` while an agent ran. Agent rows only showed `○` (unknown/idle), sometimes with a `completed` or `interrupted` note, but never a `●` running mark.

---

## Environment

| Item | Value |
|---|---|
| OpenCode host | 2.4.1 |
| Plugin | `github:tresdos3/agent-monitor#main` at `bb46ade` |
| Load method | user-level `opencode.json` `plugins` array |
| Node | v26.13.1 |
| OS | Linux |

---

## Reproduction

1. Start OpenCode with a project agent (for example `planner`).
2. Open Agent Monitor with `Ctrl+G`, Overview tab.
3. Run an agent / send a prompt.
4. Watch the counters and glyphs during and after the run.

---

## Actual result

```text
Running 0   Waiting 0   Completed 0   Failed 0
○architect PRIMARY
○backend PRIMARY
○planner PRIMARY completed
...
```

---

## Expected result

- During the run: `Running >= 1` and `●` for the active agent.
- After success: `Completed >= 1` and `✓`.
- After failure: `Failed >= 1` and `✕`.

---

## Root cause

1. `session.execution.started` only appended to the timeline and incremented the footer's `running()` counter. It did not set any session status override or refresh sessions, so definitions never saw a running state. The remaining running sources were the ephemeral `session.status: busy` event (which the host client store itself does not handle) and the 5-second `client.session.active()` poll, gated on the panel being open and on already-known sessions.

2. Terminal events (`succeeded` / `failed` / `interrupted`) only set `statusNotes` ("completed", "failed", "interrupted") and deleted the override. The node ended up `status: "idle"` plus a note, which renders as `○ … completed` and leaves the Completed/Failed counters at zero.

3. `buildAgentTree()` gave `session.outcome` precedence over event overrides, so a stale outcome from a previous run could mask a new execution.

4. Overview counters and glyphs derive from `definition.status`, so they faithfully reported the wrong derived state.

---

## Fix

- Added `mapExecutionEvent()` and an `executionOverrides` map to `src/application/reducer.ts`. It takes precedence over `outcome`, `statusOverrides`, and `activeSessions`.
- `src/tui.tsx` now:
  - sets `running` on `session.execution.started`, clears the terminal latch, and refreshes sessions;
  - sets `completed` / `failed` / `idle` on the corresponding terminal events, keeping the note and latching the session;
  - ignores `session.status` busy/idle/retry while an execution override is active, so a late or premature status event cannot corrupt the durable lifecycle state;
  - clears overrides and the latch on `session.deleted`.
- The `activeSessions` poll remains as a fallback for sessions that were already running when the plugin loaded.

---

## Verification

- `pnpm typecheck` passes.
- `pnpm test` passes: 118 tests across 17 files (was 109). New coverage: execution-event mapping, transient interruption classification, live run over a stale outcome, terminal status over a late idle, durable outcome fallback, subagent title inference, and the TUI lifecycle handlers.
- `agent-monitor-fixtures` `npm test` keeps its documented baseline: 3 passed, 1 intentional failure.
- Manual check still recommended before merge: run an agent and confirm `Running 1` / `●`, then `Completed 1` / `✓` (or `Failed 1` / `✕`).

---

## Known limits

- The `activeSessions` REST poll is still gated on the monitor being open, but it is now only a fallback; durable execution events drive the live state.
- `session.status: retry` is displayed as running with a `retry` note only when no execution override is active.
- `session.execution.interrupted` with reason `shutdown` or `superseded` is treated as a lifecycle handoff, not an agent result, so it no longer shows a false `interrupted` row or cancels a replacement run. Only `user` and `inactivity` interruptions mark an agent interrupted.
- Host delegated sessions report `agent: "general"`. Their project role is inferred only from a clear session-title prefix matching a visible agent definition; when there is no match, the agent stays unknown rather than being guessed. This inference is reported as such and never overrides an explicit `session.agent.selected`.
- A definition shows status only for sessions observed by the current monitor instance. Historical sessions from before the plugin loaded no longer mark unused agents as completed.
- `session.status: retry` is displayed as a host-observed note while the execution stays running; the final terminal event from the host remains authoritative.
