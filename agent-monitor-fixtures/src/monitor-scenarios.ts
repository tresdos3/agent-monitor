/**
 * Fixture-only simulation of the monitor's observation rules.
 *
 * This module deliberately has no plugin/host SDK imports. It exists so the
 * fake repository can validate repeatable scenarios independently of the real
 * TUI adapters.
 */

export interface ScenarioEvent {
  readonly id: string
  readonly created: number
  readonly type: string
  readonly data: Record<string, unknown>
}

export interface ScenarioSession {
  readonly id: string
  readonly parentID?: string
  readonly agent?: string
  readonly title?: string
  readonly outcome?: string
  readonly time?: { readonly created?: number; readonly updated?: number }
}

export type ObservedStatus = "running" | "completed" | "failed" | "idle"

const TRANSIENT_REASONS = new Set(["shutdown", "superseded"])
const GENERIC_AGENT_IDS = new Set(["build", "plan", "general", "explore", "title", "summary", "compaction"])

export function isGenericAgentID(agent: string | undefined): boolean {
  return typeof agent === "string" && GENERIC_AGENT_IDS.has(agent)
}

/** A lifecycle handoff is not an agent result. */
export function isTransientInterruption(reason: unknown): boolean {
  return typeof reason === "string" && TRANSIENT_REASONS.has(reason)
}

/** Infer a delegated role only from a clear title prefix; never guess. */
export function inferAgentFromTitle(title: string | undefined, agentIDs: readonly string[]): string | undefined {
  if (!title) return undefined
  const normalized = title.toLowerCase()
  return agentIDs.find((id) => normalized.startsWith(`${id.toLowerCase()} `))
}

/** Derive status from durable execution events, ignoring stale/out-of-order ones. */
export function deriveExecutionStatus(events: readonly ScenarioEvent[]): ObservedStatus | undefined {
  let status: ObservedStatus | undefined
  let newest = 0
  for (const event of events) {
    if (event.created < newest) continue
    if (event.type === "session.execution.started") status = "running"
    else if (event.type === "session.execution.succeeded") status = "completed"
    else if (event.type === "session.execution.failed") status = "failed"
    else if (event.type === "session.execution.interrupted") {
      if (isTransientInterruption(event.data.reason)) continue
      status = "idle"
    } else continue
    newest = event.created
  }
  return status
}

/** Host-observed retry notice; it adds a note but does not change a status. */
export function statusNoteFromEvent(event: ScenarioEvent): string | undefined {
  const status = event.data.status
  if (typeof status !== "object" || status === null) return undefined
  return (status as { type?: unknown }).type === "retry" ? "retry" : undefined
}

/**
 * Project agents linked by observed sessions only. Historical sessions that
 * predate the observer cannot mark an unused agent as completed.
 */
export function observedDefinitionAgents(
  sessions: readonly ScenarioSession[],
  observedIDs: readonly string[],
  agentIDs: readonly string[],
): string[] {
  const observed = new Set(observedIDs)
  const result = new Set<string>()
  for (const session of sessions) {
    if (!observed.has(session.id)) continue
    if (session.parentID && isGenericAgentID(session.agent)) {
      const inferred = inferAgentFromTitle(session.title, agentIDs)
      if (inferred) result.add(inferred)
    } else if (session.agent && agentIDs.includes(session.agent)) {
      result.add(session.agent)
    }
  }
  return [...result].sort()
}
