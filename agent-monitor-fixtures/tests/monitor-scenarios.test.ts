import { describe, expect, it } from "vitest"
import scenario from "../fixtures/events/scenario-10-monitor-observation.json"
import {
  deriveExecutionStatus,
  inferAgentFromTitle,
  isGenericAgentID,
  isTransientInterruption,
  observedDefinitionAgents,
  statusNoteFromEvent,
  type ScenarioEvent,
  type ScenarioSession,
} from "../src/monitor-scenarios.js"

const events = (input: readonly unknown[]): readonly ScenarioEvent[] => input as readonly ScenarioEvent[]
const sessions = scenario.sessions as readonly ScenarioSession[]

describe("monitor observation scenarios", () => {
  it("derives running while executing and completed after a terminal event", () => {
    expect(deriveExecutionStatus(events(scenario.startedOnly))).toBe("running")
    expect(deriveExecutionStatus(events(scenario.liveExecution))).toBe("completed")
  })

  it("treats shutdown and supersede interruptions as lifecycle handoffs", () => {
    expect(isTransientInterruption("shutdown")).toBe(true)
    expect(isTransientInterruption("superseded")).toBe(true)
    const sequence = [...events(scenario.startedOnly), ...events(scenario.transientInterruptions)]
    expect(deriveExecutionStatus(sequence)).toBe("running")
  })

  it("treats user and inactivity interruptions as terminal idle", () => {
    expect(isTransientInterruption("user")).toBe(false)
    expect(isTransientInterruption("inactivity")).toBe(false)
    const sequence = [...events(scenario.startedOnly), ...events(scenario.terminalInterruptions)]
    expect(deriveExecutionStatus(sequence)).toBe("idle")
  })

  it("surfaces a host retry as a note without changing a running execution", () => {
    expect(statusNoteFromEvent(scenario.retryStatus)).toBe("retry")
    expect(deriveExecutionStatus(events(scenario.startedOnly))).toBe("running")
  })

  it("infers delegated roles only from clear titles on generic agent IDs", () => {
    expect(isGenericAgentID("general")).toBe(true)
    expect(isGenericAgentID("reviewer")).toBe(false)
    expect(inferAgentFromTitle("Reviewer reviews M8 implementation", scenario.agentIDs)).toBe("reviewer")
    expect(inferAgentFromTitle("Tester executes M8 verification", scenario.agentIDs)).toBe("tester")
    expect(inferAgentFromTitle("Design patrol usage", scenario.agentIDs)).toBeUndefined()
  })

  it("links only observed sessions and leaves unused agents unknown", () => {
    expect(observedDefinitionAgents(sessions, scenario.observedSessionIDs, scenario.agentIDs)).toEqual([
      "reviewer",
      "tester",
    ])
    expect(observedDefinitionAgents(sessions, [], scenario.agentIDs)).toEqual([])
  })
})
