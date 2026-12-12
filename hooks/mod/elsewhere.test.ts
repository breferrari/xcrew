import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On, RenderSurface } from 'claude-code'
import type { Problem, Report } from './cli'
import { callTool, stubCli, submitPrompt } from './testing'

const BAND = {
  plugin: 'xcrew',
  component: 'AbovePrompt',
  props: { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 10, bodyColumns: 100, scroll: { offset: 0, bodyRows: 10 }, view: {} },
} as const

const FEATURE = { worktree: 'feature', root: '/work/trees/feature', tool: 'test_sim', phase: 'testing 120 of 959' }
const SPIKE = { worktree: 'spike', root: '/work/trees/spike', tool: 'build_sim', phase: 'compiling' }
const FIX = { worktree: 'fix', root: '/work/trees/fix', tool: 'build_sim' }
const PROBLEM: Problem = { status: 'fail', id: 'xcode-mcp/claude-approved', message: "Claude Code isn't approved in Xcode" }

/** A session where `xcrew runs` answers the next of `answers` each time it's asked, the last one again after. */
function session(on: On, answers: unknown[], options: { problems?: Problem[]; surfaces?: RenderSurface[]; reports?: Partial<Report>[]; held?: Promise<void>; runs?: () => unknown } = {}) {
  const clock = mock.clock(on, { now: Date.UTC(2026, 10, 1, 12, 0) })
  mock.store(on)
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('tool.register', (_, e) => ({ value: { tool: `mcp__xcrew__${e.name}` } }))
  on('session.surfaces', () => ({ value: options.surfaces ?? ['terminal'] }))
  on('ui.invalidate', () => ({ value: undefined }))
  const statuses: (string | undefined)[] = []
  on('ui.status', (_, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })
  on('ui.toast', () => ({ value: undefined }))
  // Scoped to xcrew: since Claude Code 2.1.323 each mod draws its own row in the band, and an unscoped stand-in for
  // Claude Code's drawing is a row of its own, below xcrew's.
  on('ui.render', { plugin: 'xcrew' }, ($, e) => $.ui.resolve(e).Text({ children: ['engine'] }))
  on('prompt.submit', (_, e) => ({ text: e.text }))
  on('tool.call', async () => {
    if (options.held) await options.held
    await clock.advance(3_000)
    return { result: {}, text: 'ok' }
  })
  const queue = [...answers]
  const calls = stubCli(on, { runs: options.runs ?? (() => (queue.length > 1 ? queue.shift() : queue[0])), problems: options.problems ?? [], reports: options.reports ?? [{ ok: true }] })
  return { clock, calls, statuses }
}

async function bandLines($: Engine): Promise<string[]> {
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  const lines = (await ui.findAll({ type: 'Text' })).map(text => text.text)
  await ui.unmount()
  return lines
}

/** Whether the elsewhere line is the band's last: after it come only its own label and runs, in that order. */
function isLast(lines: string[]): boolean {
  const at = lines.findIndex(line => line.startsWith('elsewhere: '))
  const own = lines[at] ?? ''
  return at >= 0 && at === lines.length - 3 && lines[at + 1] === 'elsewhere: ' && own === `elsewhere: ${lines[at + 2]}`
}

async function start($: Engine, clock: { settle: () => Promise<void> }) {
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
}

test("another worktree's run shows as a fact on a line of its own, only its label dim", async ($, on) => {
  const { clock } = session(on, [[FEATURE]])
  await start($, clock)
  await submitPrompt($, 'go on')
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  const line = await ui.find({ type: 'Text', text: /^elsewhere: / })
  expect(line?.text).toBe('elsewhere: feature · test_sim · testing 120 of 959')
  expect(line?.props.color).toBeUndefined()
  expect((await ui.find({ type: 'Text', text: /^elsewhere:\s*$/ }))?.props.color).toBe('subtle')
  expect((await ui.find({ type: 'Text', text: /^feature · test_sim/ }))?.props.color).toBeUndefined()
  await ui.unmount()
})

test('past two runs, the line counts the rest', async ($, on) => {
  const { clock } = session(on, [[FEATURE, SPIKE, FIX]])
  await start($, clock)
  await submitPrompt($, 'go on')
  await clock.settle()
  expect((await bandLines($)).find(line => line.startsWith('elsewhere: '))).toBe('elsewhere: feature · test_sim · testing 120 of 959; spike · build_sim · compiling; +1 more; `/xcrew runs` lists them all')
})

test('the line sits below a problem the band ranks first', async ($, on) => {
  const { clock } = session(on, [[FEATURE]], { problems: [PROBLEM] })
  await start($, clock)
  await submitPrompt($, 'go on')
  await clock.settle()
  const lines = await bandLines($)
  expect(isLast(lines)).toBe(true)
  expect(lines.join('')).toContain("Claude Code isn't approved in Xcode")
})

test("the line sits below this session's run while it goes", async ($, on) => {
  let release = () => {}
  const held = new Promise<void>(resolve => (release = resolve))
  const { clock } = session(on, [[FEATURE]], { held })
  await start($, clock)
  const running = callTool($, 'mcp__MobileBuildMCP__build_sim')
  await clock.settle()
  const lines = await bandLines($)
  expect(lines.join('')).toContain('build_sim')
  expect(isLast(lines)).toBe(true)
  release()
  await running
})

/** A prompt and a run starting together start one timer: once the line goes, nothing reads the other worktrees' runs again. */
test('reads started together share one timer, which stops once the line goes', async ($, on) => {
  const { clock, calls } = session(on, [[FEATURE], [FEATURE], []])
  await start($, clock)
  await Promise.all([submitPrompt($, 'one'), callTool($, 'mcp__MobileBuildMCP__build_sim')])
  await clock.settle()
  await clock.advance(5_000)
  await clock.advance(5_000)
  const asked = calls.filter(call => call.args[0] === 'runs').length
  await clock.advance(60_000)
  expect(calls.filter(call => call.args[0] === 'runs').length).toBe(asked)
})

/** A timer's read of the other worktrees that hasn't answered keeps the next ticks from starting another. */
test("a read of the other worktrees still going holds back the next tick's", async ($, on) => {
  let release = () => {}
  const held = new Promise<void>(resolve => {
    release = resolve
  })
  let asked = 0
  // The first read shows a run elsewhere, so the timer goes on; the second, the timer's first, holds.
  const { clock } = session(on, [], {
    runs: () => {
      asked += 1
      return asked === 2 ? held.then(() => [FEATURE]) : [FEATURE]
    },
  })
  await start($, clock)
  await submitPrompt($, 'go on')
  await clock.settle()
  await clock.advance(5_000)
  await clock.advance(15_000)
  expect(asked).toBe(2)
  release()
  await clock.settle()
})

test('the line goes when the CLI answers none, and the refresh stops', async ($, on) => {
  const { clock, calls } = session(on, [[FEATURE], []])
  await start($, clock)
  await submitPrompt($, 'go on')
  await clock.settle()
  await clock.advance(5_000)
  expect((await bandLines($)).some(line => line.startsWith('elsewhere: '))).toBe(false)
  const asked = calls.filter(call => call.args[0] === 'runs').length
  await clock.advance(30_000)
  expect(calls.filter(call => call.args[0] === 'runs').length).toBe(asked)
})

/** A read the CLI can't answer leaves the line as it was; the next one it can't answer either clears it. */
test("a CLI that can't answer keeps the line through one read, and clears it at the second", async ($, on) => {
  const { clock } = session(on, [[FEATURE], new Error('timed out')])
  await start($, clock)
  await submitPrompt($, 'go on')
  await clock.settle()
  await clock.advance(5_000)
  expect((await bandLines($)).some(line => line.startsWith('elsewhere: '))).toBe(true)
  await clock.advance(5_000)
  expect((await bandLines($)).some(line => line.startsWith('elsewhere: '))).toBe(false)
})

/**
 * Each read after the first says when the one before it was made, for the CLI to count a log written since as a run
 * going; the first says nothing, and the CLI goes by the processes alone.
 */
test('each read after the first passes the time of the read before it', async ($, on) => {
  const { clock, calls } = session(on, [[FEATURE]])
  await start($, clock)
  await submitPrompt($, 'go on')
  await clock.settle()
  const first = await clock.now()
  await clock.advance(5_000)
  const runs = calls.filter(call => call.args[0] === 'runs').map(call => call.args)
  expect(runs[0]).toEqual(['runs'])
  expect(runs[1]).toEqual(['runs', '--since', String(first)])
})

/** Where no band draws, the other worktrees' runs aren't read: the plain status line keeps this session's run only. */
test('where no band draws, the other worktrees are never read', async ($, on) => {
  const { clock, calls, statuses } = session(on, [[FEATURE]], { surfaces: [] })
  await start($, clock)
  await submitPrompt($, 'go on')
  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  expect(calls.some(call => call.args[0] === 'runs')).toBe(false)
  expect(statuses.some(text => text?.includes('elsewhere'))).toBe(false)
})
