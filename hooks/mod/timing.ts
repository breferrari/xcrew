import type { BandRun } from '../../types'
import type { Report } from './cli'
import { comparison, estimate, stopwatch } from './format'

/**
 * Timing's arithmetic and words, for the hook in the hooks module that times builds, test runs and
 * app runs: the band counts while one runs and then shows its outcome and how it compares with the
 * last runs of the same tool. Where no band draws, the status line counts and a toast reports the
 * outcome. A long run also notifies.
 */

/** How many earlier runs of each tool the usual time is the median of, at most: a storage bound, chosen with no
 * measurement since no field history of run times exists. A run on another Xcode build starts them afresh. */
export const HISTORY = 10
export const DURATIONS_PREFIX = 'durations.'
/** A passing run's durations, by its scope's key: what the usual time is the median of. */
export const historyKey = (key: string) => `${DURATIONS_PREFIX}${key}`
/** A failed run's durations, kept apart: one that fails early would pull the usual time down. */
export const FAILED_PREFIX = 'failed.'
export const failedKey = (key: string) => `${FAILED_PREFIX}${key}`
/** When a run last added to a tool's history. */
export const updatedKey = (key: string) => `updated.${key}`

/** What ends a key's root: a character no path holds. */
const ROOT_END = '\u001f'
/** A run scope's key: the root of the repository it ran in, as `xcrew project --branch` names it, then the scope. */
export const scopeKey = (root: string, scope: string) => `${root}${ROOT_END}${scope}`
/** A key's root and scope; none for one stored before keys held their root. */
export function keyParts(key: string): { root: string; scope: string } | undefined {
  const at = key.indexOf(ROOT_END)
  return at < 0 ? undefined : { root: key.slice(0, at), scope: key.slice(at + ROOT_END.length) }
}
/**
 * How many days the history, ledgers and card are kept when Claude Code's `cleanupPeriodDays` can't be read: that
 * setting's documented default. They're kept as long as Claude Code keeps the sessions that made them
 * (docs/findings.md, *How long xcrew keeps a project's records*).
 */
export const KEPT_DAYS_DEFAULT = 30
const DAY_MS = 24 * 60 * 60_000

/**
 * The days a `cleanupPeriodDays` value keeps records for: a whole number of at least 1, as the setting takes, and no
 * larger than the largest safe integer, 2^53 − 1, which the CLI reads alike; else the default.
 */
export function keptDaysOf(setting: unknown): number {
  return typeof setting === 'number' && Number.isSafeInteger(setting) && setting >= 1 ? setting : KEPT_DAYS_DEFAULT
}

/** A record dated more than `days` before `now`. An undated one isn't stale: it's dated when next seen. */
export function isStale(updated: unknown, now: number, days: number): boolean {
  return typeof updated === 'number' && now - updated > days * DAY_MS
}
/** The build of the Xcode a scope's last run used, which a run on another starts the scope's times afresh from. */
export const xcodeKey = (key: string) => `xcode.${key}`
/** The last test run's total per tool, for the next run's `testing 312 of 959`. */
export const testsKey = (key: string) => `tests.${key}`
/** Every prefix a scope's keys carry, `where.` an earlier version's, for dropping a scope whole. */
export const SCOPE_PREFIXES = [DURATIONS_PREFIX, FAILED_PREFIX, 'updated.', 'tests.', 'xcode.', 'where.']

/** The scopes the store holds a key of, each once, by the key without its prefix. */
export function storedScopes(keys: readonly string[]): Set<string> {
  const scopes = new Set<string>()
  for (const stored of keys) {
    const prefix = SCOPE_PREFIXES.find(candidate => stored.startsWith(candidate))
    if (prefix) scopes.add(stored.slice(prefix.length))
  }
  return scopes
}

/** The scopes the store holds runs of under this version's keys, each once, with its root and scope. */
export function historyScopes(keys: readonly string[]): { key: string; root: string; scope: string }[] {
  const scoped = [...new Set([DURATIONS_PREFIX, FAILED_PREFIX].flatMap(prefix => keys.filter(key => key.startsWith(prefix)).map(key => key.slice(prefix.length))))]
  return scoped.flatMap(key => {
    const parts = keyParts(key)
    return parts ? [{ key, ...parts }] : []
  })
}

/**
 * Whether a scope's history is kept: this version's key, holding runs a run wrote lately. One stored before keys held
 * their root, one no run has updated for as long as the history is kept, and one with no runs, all go.
 */
export function keepsScope(key: string, runs: unknown, failed: unknown, updated: unknown, now: number, days: number): boolean {
  const isEmpty = (!Array.isArray(runs) || runs.length === 0) && (!Array.isArray(failed) || failed.length === 0)
  return keyParts(key) !== undefined && !isEmpty && !isStale(updated, now, days)
}
/** Whether a tool has written a log before: those say they're preparing until this run's appears; `clean` writes none. */
export const logsKey = (tool: string) => `logs.${tool}`
export const PREPARING = 'preparing'
/**
 * Runs at least this long also send a notification. It matches Claude Code's own wait before its idle notification, which
 * measures idle time after a reply, not a run's length: an alignment, not a measurement (docs/findings.md, *Chosen
 * values*).
 */
export const LONG_RUN_MS = 60_000

/** Bookkeeping is best-effort: a clock, store or display failure must never fail a build. */
export async function quietly<T>(work: () => Promise<T> | T): Promise<T | undefined> {
  try {
    return await work()
  } catch {
    return undefined
  }
}

/** The band draws in colour where a surface can show it; elsewhere the plain status line carries the run. */
export function drawsBand(surfaces: readonly string[]): boolean {
  return surfaces.some(surface => surface === 'terminal' || surface === 'desktop')
}

export function labelOf(tool: string, target: string | undefined): string {
  return target ? `${tool} · ${target}` : `${tool} running`
}

/** The status line's gauge, the band's in plain text: ` ━━━━╸─── ~0:15 left`. */
function plainEstimate(elapsed: number, usual: number | undefined): string {
  const parts = estimate(elapsed, usual)
  return parts ? ` ${parts.done}${parts.rest} ${parts.text}` : ''
}

/** The status line while a run goes, where no band draws. */
export function statusLine(label: string, started: number, now: number, measuredFrom: number | undefined, usual: number | undefined, phase: string | undefined): string {
  return `${label} · ${stopwatch(now - started)}${measuredFrom === undefined ? '' : plainEstimate(now - measuredFrom, usual)}${phase ? ` · ${phase}` : ''}`
}

/** What a running call's log has told the hook so far. */
export type Following = { logPath?: string; phase?: string }

/**
 * What the hook does with what `xcrew phase` found: keep the log once it appears, and with it start
 * the gauge if it waited for the log; and show a phase that changed. Before its log appears xcodebuild
 * hasn't started (a pre-build hook, a permission prompt or the server's own preparation), so a tool
 * that writes one says it's preparing.
 */
export function phaseStep(following: Following, found: { log?: string; phase?: string }, writesLog: boolean): { following: Following; logAppeared: boolean; newPhase?: string } {
  const logAppeared = following.logPath === undefined && found.log !== undefined
  const logPath = logAppeared ? found.log : following.logPath
  const now = found.phase ?? (writesLog && logPath === undefined ? PREPARING : undefined)
  const newPhase = now !== undefined && now !== following.phase ? now : undefined
  return { following: { logPath, phase: newPhase ?? following.phase }, logAppeared, ...(newPhase === undefined ? {} : { newPhase }) }
}

/** A finished run's ending, for the band and the outcome line. */
export function endingOf(outcome: Report, at: number, elapsed: number, earlier: readonly number[]): NonNullable<BandRun['ended']> {
  return { at, elapsed, ok: outcome.ok, detail: outcome.detail, comparison: comparison(earlier), hasFailures: !outcome.ok && (outcome.failures.length > 0 || outcome.cause !== undefined) }
}

/**
 * What Claude reads: the CLI's shorter result and notes in place of the server's. Its own `result`,
 * without core's `ref`: with `ref` kept, core shows the model its own messages.
 */
export function resultFor<Result extends { context?: readonly string[]; isError?: unknown }>(result: Result, outcome: Report) {
  const context = outcome.notes.length > 0 ? { context: [...(result.context ?? []), ...outcome.notes] } : {}
  if (outcome.result !== undefined) return result.isError ? { result: outcome.result, isError: true as const, ...context } : { result: outcome.result, ...context }
  return { ...result, ...context }
}

/** A tool's result with lines for Claude after it. */
export function withContext<Result extends { context?: readonly string[] }>(result: Result, ...lines: string[]): Result {
  return { ...result, context: [...(result.context ?? []), ...lines] }
}
