import type { Report } from './cli'
import { scopeParts } from './context'

/** How far above the highest count Claude has read for a scheme a new count must be, as a share of it, to be given again. */
export const CONCURRENCY_RISE = 0.25

/** The scheme a run's scope names, without its tool and selections: `App` for `test_sim · App › AppTests/One`. */
export function schemeOfScope(scope: string): string {
  const base = scopeParts(scope).base
  const at = base.indexOf(' · ')
  return at < 0 ? '' : base.slice(at + 3)
}

/** What Claude has read of a scheme's concurrency diagnostics this session: the highest count, and every file a note counted. */
export type ConcurrencyGiven = { highest: number; files: Set<string> }

/** Whether a build's concurrency note is given: the first for its scheme this session, one whose count is at least a quarter
 * above the highest given, or one with diagnostics in a file no note given counted. A lower count, as an incremental build's
 * log holds, is the log's and not the code's, so it is given only for a new file. */
export function givesConcurrency(given: ConcurrencyGiven | undefined, counted: NonNullable<Report['concurrency']>): boolean {
  if (given === undefined || counted.count >= given.highest * (1 + CONCURRENCY_RISE)) return true
  return Object.keys(counted.files ?? {}).some(file => !given.files.has(file))
}

/**
 * Adds the run's concurrency note when `givesConcurrency` says so, and records it in `given`, by scheme: a build and a test
 * run of one scheme, whatever their selections, build the same code.
 */
export function withConcurrencyOnce(outcome: Report, scope: string, given: Map<string, ConcurrencyGiven>): Report {
  const counted = outcome.concurrency
  const scheme = schemeOfScope(scope)
  const before = given.get(scheme)
  if (!counted || !givesConcurrency(before, counted)) return outcome
  given.set(scheme, { highest: Math.max(before?.highest ?? 0, counted.count), files: new Set([...(before?.files ?? []), ...Object.keys(counted.files ?? {})]) })
  return { ...outcome, notes: [...outcome.notes, counted.note] }
}
