# BUG: CURRENT ACTIVITY Tool and File are always Unavailable

**Status:** FIXED — pending PR review (issue #2)
**Reported:** 2026-11-30
**Severity:** Medium (misleading observability UI; no data loss)
**Component:** TUI sidebar / Overview panel — `CURRENT ACTIVITY`

---

## Summary

`CURRENT ACTIVITY → Tool` and `→ File` always render `Unavailable`, even while
tools are running in the session. The Timeline tab could also miss tool events.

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

1. Start a session.
2. Ask the agent to edit a file (any tool call works).
3. Open the `Ctrl+G` Overview panel or look at the sidebar.
4. Check `Tool` and `File`.

---

## Actual result

Both values always show `Unavailable`.

---

## Expected result

- `Tool` shows the latest tool name, labeled `observed`.
- `File` shows the latest file path from tool input, labeled `inferred`.

---

## Root cause

Two independent problems:

1. **The TUI never subscribed to tool events.** `src/tui.tsx` did not listen to
   `session.tool.input.started`, `session.tool.called`, `session.tool.success`,
   or `session.tool.failed`. Tool events only reached the timeline through the
   RPC history/push path. `hydrateHistory()` runs once at startup with no retry;
   if the server part is not ready, it permanently falls back to
   `History live-only`, so tool events never arrive. TUI-only loads have no RPC
   at all.

2. **The selector showed the first tool, not the latest.**
   `src/application/selectors.ts` used `if (!tool && …)` / `if (!file && …)`, so
   it locked onto the oldest tool/file event in the timeline. Duration also
   started from the first execution rather than the latest.

---

## Fix

- `src/tui.tsx` subscribes to the four tool event types and appends normalized
  events to the bounded timeline. `appendUnique` deduplicates by `event.id`, so
  RPC pushes cannot double count them.
- `src/application/selectors.ts` now makes the last observed tool name and file
  path win, and derives `durationMs` from the latest `session.execution.started`.
- Evidence labels remain honest: tool `observed`, file `inferred`.

---

## Verification

- `pnpm typecheck` passes.
- `pnpm test` passes: 104 tests across 17 files (was 101), including new
  coverage for latest tool/file selection, latest-execution duration, and the
  new TUI subscriptions.
- Manual check recommended before merge: run an edit tool and confirm `Tool`
  and `File` update in both the sidebar and the panel; run a second tool and
  confirm the values change to the latest ones. Also verify with
  `History live-only` that activity still populates without RPC history.

---

## Known limits

- `session.tool.called` has no tool name. The name comes from
  `session.tool.input.started`; the file path is inferred from the tool input.
- A tool with no file argument does not clear the previously observed file
  path; the section reports the latest observed file, not a claim about the
  current tool's arguments.
- Retrying `hydrateHistory()` after a late server start is a separate
  reliability change and is not part of this fix.
