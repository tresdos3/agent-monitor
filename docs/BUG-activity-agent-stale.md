# BUG: CURRENT ACTIVITY keeps the agent selected at session start

**Status:** FIXED — pending PR review (issue #1)
**Reported:** 2026-11-30
**Severity:** Medium (misleading observability UI; no data loss)
**Component:** TUI sidebar / Overview panel — `CURRENT ACTIVITY`

---

## Summary

The `CURRENT ACTIVITY` section shows the agent that was active when the session
was first loaded. Switching from `plan` to `build` (or any other agent) never
updates the value, in either the sidebar or the `Ctrl+G` Overview panel.

---

## Environment

| Item | Value |
|---|---|
| OpenCode host | 2.4.1 |
| Plugin | `github:tresdos3/agent-monitor#main` (repo HEAD `588dbfa`) |
| Load method | user-level `opencode.json` `plugins` array |
| Node | v26.13.1 |
| OS | Linux |

---

## Reproduction

1. Open a session started with the `plan` agent.
2. Press `Ctrl+G` and open the Overview panel (or look at the sidebar).
3. Switch the session to `build`.
4. Send a prompt or run a tool.
5. Read `CURRENT ACTIVITY → Agent`.

---

## Actual result

`Agent` still shows `plan`. It never changes for the lifetime of the session.

---

## Expected result

`Agent` shows `build` — the current agent.

---

## Root cause

`src/tui.tsx` subscribed to `session.created`, `session.forked`,
`session.deleted`, and `session.status`, but not `session.agent.selected`.

`src/application/reducer.ts` copied `session.agent` into `AgentNode.agent`, and
`selectCurrentActivity()` read `node.agent`. Sessions were only re-read on the
events above, so the agent captured on the first refresh was frozen.

The host emits `session.agent.selected` with `{ sessionID, agent, previous? }`
on every switch, and its own client store updates `Session.Info.agent` from
that event. The data was available; the plugin simply never subscribed.

---

## Fix

- `src/tui.tsx` subscribes to `session.agent.selected` and keeps an
  `agentOverrides` map (`sessionID -> agent`).
- The normalized event is appended to the bounded timeline, so the Timeline tab
  also shows observed agent switches.
- `src/application/reducer.ts` accepts `agentOverrides` in `AgentTreeOptions`
  and prefers the override over `session.agent`, including the fallback label.
- Overrides are cleared when the session is deleted.
- The override is authoritative, so the UI updates immediately instead of
  waiting for the next session refresh or status event.

---

## Verification

- `pnpm typecheck` passes.
- `pnpm test` passes: 106 tests across 17 files, including new coverage for the
  override precedence, the fallback label, the activity view, and the TUI
  subscription.
- Manual: start with `plan`, switch to `build`, confirm `CURRENT ACTIVITY →
  Agent` updates in both the sidebar and the panel without sending a prompt.

---

## Known limits

- Only the observed `session.agent.selected` payload is used. The monitor never
  infers an agent from prompt text or model output.
- Model switches (`session.model.selected`) are not part of this fix; the model
  is not rendered in the activity section.
