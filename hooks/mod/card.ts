import type { Head } from './cli'
import { usualOf, stopwatch } from './format'
import { covers, flakyLabel, isWholeScope, label, type LedgerEntry } from './ledger'
import { isStale } from './timing'

/**
 * The project card: what earlier runs in this folder say about the project, saved after each run and at session start
 * for `xcrew hook session-start` to print at the start of a conversation, and again after a /clear or a compaction. Every
 * conversation carries it, so a long list names a few and says where the rest is; no line is cut or dropped.
 */

/** The saved card's format, which the CLI reads (`ProjectCard` in the Swift package). */
export const CARD_VERSION = 1
export type SavedCard = { version: number; folder: string; branch: string; updated: number; oldest: number; text?: string }
/** A full run at least this long is worth a selection instead: Claude Code moves an MCP call to the background at
 * 120 s, so one this long leaves Claude's turn (docs/findings.md, *A call moved to the background*). */
export const SLOW_FULL_RUN_MS = 2 * 60_000
const SELECTIONS_SHOWN = 3
/** The red line's names stop here, the rest counted with where they all are. */
const RED_LINE_MAX = 360

/** A run scope's stored history: its durations, and its test total when it's a test run. */
export type ScopeHistory = { scope: string; runs: readonly number[]; tests?: number }

/**
 * What the card is made from: this folder and the checkout on it, the time now, the run scopes of its repository still
 * fresh, each with when a run last updated it, and the branch's ledger entries with when the ledger was last updated.
 */
export type CardState = { folder: string; head: Head; now: number; scopes: readonly (ScopeHistory & { updated: unknown })[]; entries: readonly LedgerEntry[]; updated: unknown; keptDays?: number }

/**
 * The card as the CLI keeps it: its folder and branch, the time of its newest data and of its oldest, and its text, if
 * it has any. It's read at every session start, so it drops what no run has written for as long as the history is kept:
 * the ledger's entries when the ledger was last updated that long ago, else each red entry no run has touched for that
 * long.
 */
export function savedCard({ folder, head, now, scopes, entries, updated, keptDays }: CardState): SavedCard {
  const red = isStale(updated, now, keptDays) ? [] : entries.filter(entry => !entry.green && !isStale(entry.last, now, keptDays))
  const text = cardText(scopes, red, label(head, true))
  const times = [...scopes.map(entry => entry.updated), ...red.map(entry => entry.last)].filter((time): time is number => typeof time === 'number')
  const [newest, oldest] = times.length > 0 ? [Math.max(...times), Math.min(...times)] : [now, now]
  return { version: CARD_VERSION, folder, branch: label(head, false), updated: newest, oldest, ...(text ? { text } : {}) }
}

/** The scopes with runs, longest usual time first, each with its usual time. */
function timedScopes(history: readonly ScopeHistory[]): (ScopeHistory & { usual: number })[] {
  return history.filter(entry => entry.runs.length > 0).map(entry => ({ ...entry, usual: usualOf(entry.runs) })).sort((a, b) => b.usual - a.usual)
}

/**
 * The card's text, or nothing when no run has left anything to say: the red tests, and a slow full run with the
 * selections run before it, the one run time that steers a run. Usual times alone are no card: Claude didn't act on them.
 */
export function cardText(history: readonly ScopeHistory[], red: readonly LedgerEntry[], branch: string): string | undefined {
  const timed = timedScopes(history)
  const slow = timed.find(entry => isWholeScope(entry.scope) && entry.tests !== undefined && entry.usual >= SLOW_FULL_RUN_MS)
  const selections = slow ? timed.filter(entry => entry.scope !== slow.scope && covers(slow.scope, entry.scope)) : []
  const slowLine = slow && selections.length > 0
    ? [`- A full ${slow.scope} run takes ${stopwatch(slow.usual)}; selections run before: ${selections.slice(0, SELECTIONS_SHOWN).map(entry => entry.scope).join(', ')}${more(selections.length, SELECTIONS_SHOWN, '/xcrew history lists them all')}.`]
    : []
  if (red.length === 0 && slowLine.length === 0) return undefined
  // The red tests come first: what's still failing matters more than how long runs take.
  return ['Xcrew\'s notes on this project, from earlier runs:', ...(red.length > 0 ? [redLine(red, branch)] : []), ...slowLine].join('\n')
}

/** The red tests, as many as fit, then how many more and where they all are. */
function redLine(red: readonly LedgerEntry[], branch: string): string {
  const opening = `- Still red on ${branch}: `
  const names: string[] = []
  for (const entry of red) {
    const name = `${entry.test}${flakyLabel(entry)} (${entry.failing})`
    if (names.length > 0 && opening.length + [...names, name].join(', ').length > RED_LINE_MAX) break
    names.push(name)
  }
  return `${opening}${names.join(', ')}${more(red.length, names.length, 'the ledger tool lists them all')}`
}

/** How many more than `shown` there are, and where they all are. */
function more(count: number, shown: number, where: string): string {
  return count > shown ? ` +${count - shown} more; ${where}` : ''
}
