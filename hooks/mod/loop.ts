import { AFFECTED_TOOL, type Affected } from './affected'

/**
 * The loop note: at a scope's second full run in a session, when the tests this branch's changes can break are fewer than
 * the suite, the run's result names the `affected` tool, once (docs/findings.md, *The second full run*). The run itself
 * always goes ahead.
 */

/** An `affected` read started as a full run starts: its answer once it has come, and whether it has. */
export type AffectedRead = { answer?: unknown; isSettled: boolean }

/** How many of the suite's test targets the answer selects, when they're fewer than the suite and more than none. */
export function narrowing(answer: unknown): { selected: number; suite: number } | undefined {
  const affected = (answer ?? {}) as Affected
  const selected = Array.isArray(affected.selections) ? affected.selections.length : 0
  const suite = typeof affected.suite === 'number' ? affected.suite : 0
  return selected > 0 && selected < suite ? { selected, suite } : undefined
}

/** What Claude reads after a scope's second full run. Only MobileBuildMCP's tests are selected with `-only-testing:`. */
export function loopNote(scope: string, narrowed: { selected: number; suite: number }, selectsWithOnlyTesting: boolean): string {
  // Only MobileBuildMCP's tests take a selection, through `-only-testing:`; the Xcode MCP's run is the whole suite.
  const tool = `The \`${AFFECTED_TOOL.name}\` tool (search for it)`
  const said = selectsWithOnlyTesting ? `${tool} can narrow the next one to them, with the \`-only-testing:\` arguments that run them.` : `${tool} names them.`
  return `xcrew: that's the second full run of \`${scope}\` this session, and this branch's changes can break ${narrowed.selected} of the suite's ${narrowed.suite} test targets. ${said}`
}
