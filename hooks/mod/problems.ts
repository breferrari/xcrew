import type { BandProblems } from '../../types'
import type { Problem } from './cli'

/**
 * The most serious problem the doctor found, for the band, and how many more; none when it found
 * nothing. The doctor lists them worst first, and reports nothing outside an Apple-platform project.
 */
export function mostSerious(found: Problem[]): BandProblems | null {
  // A failing check comes before rules from an earlier xcrew, which a restart settles and the failure's fix doesn't.
  const first = found.find(asksForRestart) ?? found.find(problem => problem.status === 'fail') ?? found.find(staysUntilDone) ?? found[0]
  if (!first) return null
  return { isFailure: first.status === 'fail', message: first.message, more: found.length - 1, ...(asksForRestart(first) ? { isRestart: true } : {}) }
}

/** The doctor's check that MobileBuildMCP has the current config (`ConfigLoadedCheck`; ManifestTests pairs them). */
export const RESTART_CHECK = 'mobilebuildmcp/config-loaded'

/** The doctor's check that Claude has the running xcrew's rules (`BriefingCurrentCheck`; ManifestTests pairs them). */
export const BRIEFING_CHECK = 'xcrew/briefing-current'

/** A restart for MobileBuildMCP's config is the one step left, and fixes most of what else shows, a finished run's outcome
 * included, so it comes first. */
function asksForRestart(problem: Problem): boolean {
  return problem.id === RESTART_CHECK
}

/** A restart asked for stays until done. One for an earlier xcrew's rules comes after any failing check, and below a
 * finished run's outcome, which those rules don't change. */
function staysUntilDone(problem: Problem): boolean {
  return asksForRestart(problem) || problem.id === BRIEFING_CHECK
}

