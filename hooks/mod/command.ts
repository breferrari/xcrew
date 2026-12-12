import type { CommandRunResult } from 'claude-code'
import { usualOf, stopwatch } from './format'
import { HISTORY, isStale } from './timing'
import { scopeParts } from './context'

export const USAGE = [
  '/xcrew setup    pick the container, schemes and simulators MobileBuildMCP uses, in a pane',
  '/xcrew doctor   check this Mac and project, with the fix for anything wrong',
  '/xcrew xcode    which Xcode is which: those installed, the selected one, the project\'s pin, CI\'s, and the one open',
  '/xcrew history  how long each build, test and app run usually takes',
  '/xcrew ledger   the tests seen failing and then passing on this branch, for a pull request',
  '/xcrew flaky    the tests marked flaky on this branch, with how often each failed',
  '/xcrew evidence this branch\'s evidence for a pull request, then the images to attach',
  '/xcrew failures every failing test and compile error from the last failing run, in a pane',
  '/xcrew close    close that pane',
  '/xcrew timings  the build, test and run calls that waited a second or more before they started, step by step',
  '/xcrew <command> any other xcrew command, as in /xcrew affected or /xcrew graph --owner <file>; /xcrew help lists them',
].join('\n')

/** What `/xcrew` takes, in its usage's order. */
const SUBCOMMANDS = ['setup', 'doctor', 'xcode', 'history', 'ledger', 'flaky', 'evidence', 'failures', 'close', 'timings']

/** `/xcrew`, answered by the mod itself, or by the CLI for any other command: nothing costs a turn. */
export const COMMAND = {
  name: 'xcrew',
  description: `Xcrew: ${SUBCOMMANDS.join(', ')}, or any xcrew command`,
  argumentHint: `[${SUBCOMMANDS.join('|')}|<command>]`,
}

/**
 * `/xcrew`'s answer, a text of more than one line starting on the line below the `xcrew: ` Claude Code draws before it
 * (docs/findings.md, *A command's answer under the plugin's name*).
 */
export function belowName(answer: CommandRunResult): CommandRunResult {
  const text = answer.text
  return text !== undefined && text.trimEnd().includes('\n') && !text.startsWith('\n') ? { ...answer, text: `\n${text}` } : answer
}

/** A command line's arguments as a shell splits them: by spaces, with a single- or double-quoted part kept whole. */
export function splitArguments(line: string): string[] {
  const words: string[] = []
  let word: string | undefined
  let quote: string | undefined
  for (const character of line) {
    if (quote !== undefined) {
      if (character === quote) quote = undefined
      else word += character
    } else if (character === '"' || character === "'") {
      quote = character
      word ??= ''
    } else if (character.trim() === '') {
      if (word !== undefined) words.push(word)
      word = undefined
    } else {
      word = (word ?? '') + character
    }
  }
  if (word !== undefined) words.push(word)
  return words
}

/** Which history lines a look keeps: those a run updated within the kept `days`; an undated one is dated now. */
export function keptHistory(tools: string[], updated: Readonly<Record<string, unknown>>, now: number, days: number): { kept: string[]; stamp: string[]; gone: string[] } {
  const sorted = { kept: [] as string[], stamp: [] as string[], gone: [] as string[] }
  for (const tool of tools) {
    if (typeof updated[tool] !== 'number') sorted.stamp.push(tool)
    if (isStale(updated[tool], now, days)) sorted.gone.push(tool)
    else sorted.kept.push(tool)
  }
  return sorted
}

/** A history row: a scope's passing and failed run times. */
type HistoryRow = { runs: number[]; failed: number[] }

/** A test selection's row, named by the suites it runs. */
type SelectionRow = HistoryRow & { name: string }

/** A row's usual time, which orders rows and groups: its passing runs' usual, or none. */
const usualRun = (row: HistoryRow) => (row.runs.length > 0 ? usualOf(row.runs) : 0)

/** A row's numbers: its passing runs' usual, last and count, then its failed runs' count and usual. */
function historyStats({ runs, failed }: HistoryRow): string {
  const failures = failed.length > 0 ? ` · ${failed.length} failed, ${stopwatch(usualOf(failed))}` : ''
  const passing = runs.length > 0 ? `usual ${stopwatch(usualOf(runs))} · last ${stopwatch(runs.at(-1) ?? 0)} · ${runs.length} passed` : 'no passing run yet'
  return `${passing}${failures}`
}

/**
 * `/xcrew history`: each tool and scheme's usual duration from its passing runs, and its failed runs apart, with its test
 * selections under it, each naming every suite it runs; those that ran once come last, under "run once:". Slowest first.
 */
export function historyText(stored: { tool: string; runs: number[] | undefined; failed?: number[] }[]): string {
  const timed = stored.map(({ tool, runs, failed }) => ({ tool, runs: runs ?? [], failed: failed ?? [] })).filter(row => row.runs.length > 0 || row.failed.length > 0)
  if (timed.length === 0) return 'No builds or test runs timed yet.'
  const groups = new Map<string, { own?: HistoryRow; selections: SelectionRow[] }>()
  for (const row of timed) {
    const { base, selections } = scopeParts(row.tool)
    const group = groups.get(base) ?? { selections: [] }
    if (selections.length === 0) group.own = row
    else group.selections.push({ ...row, name: selections.join(', ') })
    groups.set(base, group)
  }
  const slowest = (group: { own?: HistoryRow; selections: HistoryRow[] }) => Math.max(group.own ? usualRun(group.own) : 0, ...group.selections.map(usualRun))
  const bySlowest = (a: HistoryRow, b: HistoryRow) => usualRun(b) - usualRun(a)
  const ranOnce = (row: HistoryRow) => row.runs.length + row.failed.length === 1
  const lines: [stats: string, name: string][] = []
  for (const [base, group] of [...groups].sort(([, a], [, b]) => slowest(b) - slowest(a))) {
    lines.push([group.own ? historyStats(group.own) : '', base])
    const selection = (row: SelectionRow): [string, string] => [historyStats(row), `  › ${row.name}`]
    lines.push(...group.selections.filter(row => !ranOnce(row)).sort(bySlowest).map(selection))
    const once = group.selections.filter(ranOnce).sort(bySlowest)
    if (once.length > 0) lines.push(['', '  run once:'], ...once.map(selection))
  }
  // Claude Code puts the plugin's name before the first line; a heading keeps the rows aligned.
  const heading = `usual durations, over the last ${HISTORY} runs of each tool`
  // Numbers first: a long scheme and test selection then can't push them out of line.
  const width = Math.max(...lines.map(([stats]) => stats.length))
  return [heading, ...lines.map(([stats, name]) => `${stats.padEnd(width)}  ${name}`)].join('\n')
}
