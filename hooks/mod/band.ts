import type { ElementConstructor, RenderElement } from 'claude-code'
import type { BandProblems, BandRun, ElsewhereRun, ResultRow } from '../../types'
import { ELSEWHERE_LABEL, elsewhereRuns } from './elsewhere'
import { estimate, stopwatch } from './format'

/** The X's orange, the brand colour; everything else follows the person's theme. */
const ORANGE = '#ec501d'

/** The run while it's still going, with its phase or the time its own time began changed. */
export function changedRun(run: BandRun | null, change: Pick<BandRun, 'phase'> | Pick<BandRun, 'measuredFrom'>): BandRun | null {
  return run && !run.ended ? { ...run, ...change } : run
}

export function endedRun(run: BandRun | null, ended: NonNullable<BandRun['ended']>): BandRun | null {
  return run ? { ...run, ended } : run
}

/** `cut`: which pieces the band cuts to its width, the lower first: a subagent's words, then the outcome. `opening`
 * and `closing` stay around what's cut, as quotes do. */
type Segment = { text: string; color?: string; weight?: 'semibold'; cut?: 1 | 2; opening?: string; closing?: string }

/** A piece of the line in the theme's text colour, unless `color` names another. */
function segment(text: string, color?: string, weight?: 'semibold'): Segment {
  return { text, ...(color ? { color } : {}), ...(weight ? { weight } : {}) }
}

/** The faint ` · ` between pieces. Only separators are faint: the values read in the theme's own text colour. */
const SEPARATOR = segment(' · ', 'subtle')

/** A value after its separator; the band draws the two as one text, so a narrow terminal cuts them together. */
function piece(text: string, color?: string): Segment[] {
  return [SEPARATOR, segment(text, color)]
}

/** The band's one line, as coloured pieces: the run's outcome or progress, then what's for the prompt. What changes
 * comes first, so a narrow terminal cuts the target last. At `columns`, the cells the band is laid out in, a
 * subagent's words and then a long outcome are cut first, so where the failures are and the target stay drawn. */
export function segments(run: BandRun, now: number, columns?: number): Segment[] {
  return fit([...outcomeSegments(run, now), ...pointer(run.ended), ...(run.target ? piece(run.target) : []), ...by(run.by)], columns)
}

/** The pieces cut to `columns` by those that can run long, in their `cut` order, each ending with `…` inside its
 * `opening` and `closing`, no space before it. One with nothing left goes with its separator, so where the failures
 * are and the target keep the room, unless it's an outcome whose `…` alone fits. What still doesn't fit is left to the band's own cut at its width. No width
 * known, or room to spare, leaves them whole. */
function fit(parts: Segment[], columns: number | undefined): Segment[] {
  if (columns === undefined) return parts
  let fitted = parts
  for (const rank of [1, 2] as const) {
    const over = fitted.reduce((total, part) => total + [...part.text].length, 0) - columns
    const index = fitted.findIndex(part => part.cut === rank)
    const long = fitted[index]
    if (over <= 0) break
    if (!long) continue
    const { opening = '', closing = '' } = long
    const body = [...long.text].slice([...opening].length, [...long.text].length - [...closing].length)
    const kept = body.slice(0, Math.max(0, body.length - over - 1)).join('').trimEnd()
    const shows = kept !== '' || (long.cut === 2 && body.length > over)
    fitted = shows ? fitted.with(index, { ...long, text: `${opening}${kept}…${closing}` }) : fitted.filter((_, at) => at !== index && at !== index - 1)
  }
  return fitted
}

/** Which subagent started the run, by its own description, quoted since the words are the agent's: last, so a narrow
 * terminal cuts it first. */
function by(description: string | undefined): Segment[] {
  const opening = 'by "'
  const closing = '"'
  return description ? [SEPARATOR, { ...segment(`${opening}${description}${closing}`), cut: 1, opening, closing }] : []
}

/** The run alone: going, with its time, gauge and phase, or ended, with its outcome. */
function outcomeSegments(run: BandRun, now: number): Segment[] {
  if (run.ended) return endedSegments(run.tool, run.ended)
  const elapsed = now - run.startedAt
  const phase = run.phase ? piece(run.phase) : []
  const background = run.inBackground ? piece('in the background') : []
  return [segment('●', ORANGE), segment(' '), segment(run.tool, undefined, 'semibold'), ...background, ...piece(stopwatch(elapsed)), ...(run.measuredFrom === undefined ? [] : gaugeSegments(now - run.measuredFrom, run.usual)), ...phase]
}

/** A finished run's outcome: the mark, the tool, its time and how it compares, and what it came to. */
function endedSegments(tool: string, ended: NonNullable<BandRun['ended']>): Segment[] {
  const { ok, elapsed, comparison, detail } = ended
  // Neither passed nor failed: no mark, and no colour that reads as either.
  if (ended.background) return [segment(tool, undefined, 'semibold'), segment(backgroundNote(ended.background.status, ended.background.durationMs))]
  if (ended.isUnread) return [segment(tool, undefined, 'semibold'), ...piece(`no result yet, ${stopwatch(elapsed)}`)]
  return [
    segment(ok ? '✓' : '✗', ok ? 'success' : 'error'),
    segment(' '),
    segment(tool, undefined, 'semibold'),
    ...piece(stopwatch(elapsed)),
    ...(comparison ? [segment(' '), segment(comparison, ORANGE)] : []),
    ...(detail ? [SEPARATOR, { ...segment(detail, ok ? undefined : 'error'), cut: 2 as const }] : []),
  ]
}

/** Where a failing run's failures are: a command for the prompt, so only lines beside one carry it. The pane opens
 * only when asked: docked or above the prompt, it takes room the chat needs. */
function pointer(ended: BandRun['ended']): Segment[] {
  return ended?.hasFailures ? piece('/xcrew failures') : []
}

/** The gauge and time left: green under the usual time, the warning colour past it, the time left in the text colour. */
function gaugeSegments(elapsed: number, usual: number | undefined): Segment[] {
  const parts = estimate(elapsed, usual)
  if (!parts) return []
  return [segment(' '), segment(parts.done, parts.isOver ? 'warning' : 'success'), segment(parts.rest, 'inactive'), segment(' '), segment(parts.text, parts.isOver ? 'warning' : undefined)]
}

/** The doctor's most serious problem, as the same pieces as a run. */
function problemSegments(problems: BandProblems): Segment[] {
  const tone = problems.isFailure ? 'error' : 'warning'
  return [segment('⚠', tone), segment(' '), segment(problems.message, tone), ...(problems.more > 0 ? [segment(' '), segment(`(+${problems.more} more)`, 'subtle')] : []), ...piece('/xcrew doctor')]
}

/** A finished run's outcome in plain text, for a notification, which arrives where no command can be typed. */
export function outcomeLine(tool: string, ended: NonNullable<BandRun['ended']>): string {
  return text(endedSegments(tool, ended))
}

/** The outcome with the pointer to its failures, for a toast, which sits beside the prompt where no band draws. */
export function promptLine(tool: string, ended: NonNullable<BandRun['ended']>): string {
  return text([...endedSegments(tool, ended), ...pointer(ended)])
}

function text(parts: Segment[]): string {
  return parts.map(part => part.text).join('')
}

/** The two elements of a `ui.render` hook's element table that this mod's trees use. */
export type Elements = { Box: ElementConstructor<any>; Text: ElementConstructor<any> }

/** A row of pieces, each separator drawn inside its value's text. */
function line({ Box, Text }: Elements, parts: Segment[]): RenderElement {
  const children: RenderElement[] = []
  for (let index = 0; index < parts.length; index += 1) {
    const part = parts[index]
    if (!part || part.text === '') continue
    const value = part === SEPARATOR ? parts[index + 1] : undefined
    if (value) {
      index += 1
      children.push(Text({ wrap: 'truncate-end', children: [Text({ color: part.color, children: [part.text] }), Text({ color: value.color, weight: value.weight, children: [value.text] })] }))
    } else {
      children.push(Text({ color: part.color, weight: part.weight, wrap: 'truncate-end', children: [part.text] }))
    }
  }
  return Box({ flexDirection: 'row', children })
}

/** The other worktrees' runs under what the band shows first, behind a dim label. */
export function elsewhereTree({ Text }: Elements, runs: ElsewhereRun[]): RenderElement {
  return Text({ wrap: 'truncate-end', children: [Text({ color: 'subtle', children: [ELSEWHERE_LABEL] }), Text({ children: [elsewhereRuns(runs)] })] })
}

/** The run above the prompt. */
export function runTree(elements: Elements, run: BandRun, now: number, columns?: number): RenderElement {
  return line(elements, segments(run, now, columns))
}

/** A finished run's row in the transcript: its outcome as the band drew it, then its first failures and how many more.
 * No `/xcrew failures` here: the pane holds the latest failing run's, and a row stays in the transcript after the next. */
export function resultTree(elements: Elements, tool: string, row: ResultRow): RenderElement {
  const failures = row.failures.map(failure => line(elements, [segment('✗', 'error'), segment(' '), segment(failure.title), ...(failure.where ? piece(failure.where) : [])]))
  const more = row.more > 0 ? [line(elements, [segment(`${row.more} more · ctrl+o shows them all`, 'subtle')])] : []
  return elements.Box({ flexDirection: 'column', children: [line(elements, [...endedSegments(tool, row.ended), ...by(row.by)]), ...failures, ...more] })
}

/** The doctor's most serious problem: a pending restart over a finished run, anything else while no run shows. */
export function problemsTree(elements: Elements, problems: BandProblems): RenderElement {
  return line(elements, problemSegments(problems))
}

/**
 * What a background task's notification says of the call that started it, after its name. The task ending
 * (`completed`) isn't the build passing, so that reads as neither; only a task failed or killed says how it ended.
 */
export function backgroundNote(status: string | undefined, durationMs: number | undefined): string {
  if (status === 'failed' || status === 'killed') return `'s background task was ${status}`
  return ` ended in the background${durationMs === undefined ? '' : ` (${stopwatch(durationMs)})`}: its result is in the conversation`
}
