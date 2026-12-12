import type { CommandRunResult } from 'claude-code'
import { usualOf, stopwatch } from './format'
import { HISTORY, isStale } from './timing'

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
 * `/xcrew`'s answer, with a text of more than one line starting on the line below the plugin's name: Claude Code draws
 * a command's answer under that name, `xcrew: ` before its first line (docs/findings.md, *A command's answer under the
 * plugin's name*), which would push that line out of the columns of the rest. A one-line text reads as it is after the
 * name.
 */
export function belowName(answer: CommandRunResult): CommandRunResult {
  const text = answer.text
  return text !== undefined && text.includes('\n') && !text.startsWith('\n') ? { ...answer, text: `\n${text}` } : answer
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

/** `/xcrew history`: each tool's usual duration, slowest first, from its passing runs, and its failed runs apart. */
export function historyText(stored: { tool: string; runs: number[] | undefined; failed?: number[] }[]): string {
  const rows = stored.map(({ tool, runs, failed }) => ({ tool, runs: runs ?? [], failed: failed ?? [] }))
  const timed = rows.filter(row => row.runs.length > 0 || row.failed.length > 0).sort((a, b) => (b.runs.length > 0 ? usualOf(b.runs) : 0) - (a.runs.length > 0 ? usualOf(a.runs) : 0))
  if (timed.length === 0) return 'No builds or test runs timed yet.'
  // Claude Code puts the plugin's name before the first line; a heading keeps the rows aligned.
  const heading = `usual durations, over the last ${HISTORY} runs of each tool`
  // Numbers first: a long scheme and test selection then can't push them out of line.
  const stats = timed.map(({ runs, failed }) => {
    const failures = failed.length > 0 ? ` · ${failed.length} failed ${failed.length === 1 ? 'run' : 'runs'}, ${stopwatch(usualOf(failed))}` : ''
    const passing = runs.length > 0 ? `usual ${stopwatch(usualOf(runs))} · last ${stopwatch(runs.at(-1) ?? 0)} · ${runs.length} ${runs.length === 1 ? 'run' : 'runs'}` : 'no passing run yet'
    return `${passing}${failures}`
  })
  const width = Math.max(...stats.map(stat => stat.length))
  const lines = timed.map(({ tool }, index) => `${(stats[index] ?? '').padEnd(width)}  ${tool}`)
  return [heading, ...lines].join('\n')
}
