import type { ElsewhereRun, ElsewhereRuns } from '../../types'

/**
 * How often the other worktrees' runs are read again while the line shows or this session's own run goes: how stale a
 * phase on that line may be. A chosen value, with what each read costs beside it (docs/findings.md, *Chosen values*).
 */
export const ELSEWHERE_EVERY_MS = 5_000
/** How many runs the line names before it counts the rest. */
const NAMED = 2

/**
 * What the line holds after a read: the CLI's answer as of `now`, or, when it couldn't answer, what it held through that
 * read alone; the next it can't answer clears it.
 */
export function afterRead(held: ElsewhereRuns | null, read: ElsewhereRun[] | undefined, now: number): ElsewhereRuns | null {
  if (read !== undefined) return read.length > 0 ? { runs: read, at: now } : null
  return held && !held.missed ? { ...held, missed: true } : null
}

/** The line's label, drawn faint before the runs, which read in the theme's own text colour. */
export const ELSEWHERE_LABEL = 'elsewhere: '

/** `feature · test_sim · testing 120 of 959`: a fact, the first runs named and the rest counted. */
export function elsewhereRuns(runs: ElsewhereRun[]): string {
  const named = runs.slice(0, NAMED).map(run => [run.worktree, run.tool, ...(run.phase ? [run.phase] : [])].join(' · '))
  const more = runs.length > NAMED ? [`+${runs.length - NAMED} more; \`/xcrew runs\` lists them all`] : []
  return [...named, ...more].join('; ')
}
