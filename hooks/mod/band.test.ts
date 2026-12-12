import { expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import type { Engine } from 'claude-code/testing'
import { historyKey, scopeKey, testsKey } from './timing'
import { callTool, runCommand, stubCli, submitPrompt } from './testing'
import { segments } from './band'
import * as captured from './fixtures'
import { replays } from './replays'

const BAND = {
  plugin: 'xcrew',
  component: 'AbovePrompt',
  props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows: 10, bodyColumns: 100, scroll: { offset: 0, bodyRows: 10 }, view: {} },
} as const

/** A terminal session: the band draws there, so the status line isn't needed. */
function inTerminal(on: On) {
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.invalidate', () => ({ value: undefined }))
}

/** The band shows a run's time in whole seconds (`format.ts`), so it's redrawn each second: no shown second is skipped. */
test('while a run goes, the band is redrawn at each second', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.toast', () => ({ value: undefined }))
  stubCli(on)
  let from: number | undefined
  const redrawn: number[] = []
  on('ui.invalidate', (_, e) => {
    if (from !== undefined && e.event === 'ui.render') redrawn.push(clock.now() - from)
    return { value: undefined }
  })
  on('tool.call', async () => {
    from = clock.now()
    // Short of the other worktrees' first read after the start, at 5 s, so each redraw here is a tick's.
    await clock.advance(4_500)
    from = undefined
    return { result: {}, text: 'done' }
  })

  await callTool($, 'mcp__MobileBuildMCP__build_sim')

  expect(redrawn.filter(at => at > 0)).toEqual([1_000, 2_000, 3_000, 4_000])
})

/**
 * With no run going here or in another worktree, nothing redraws the band on a timer: the ticker stops with the run, and
 * the other worktrees' reads stop after the first that finds none, 5 s after the run started.
 */
test('once the run ends and none goes elsewhere, the band is redrawn no more', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.toast', () => ({ value: undefined }))
  stubCli(on, { runs: () => [] })
  let endedAt: number | undefined
  const redrawn: number[] = []
  on('ui.invalidate', (_, e) => {
    if (endedAt !== undefined && e.event === 'ui.render') redrawn.push(clock.now() - endedAt)
    return { value: undefined }
  })
  on('tool.call', async () => {
    await clock.advance(3_000)
    return { result: {}, text: 'done' }
  })

  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  await clock.settle()
  endedAt = clock.now()
  await clock.advance(60_000)

  expect(redrawn).toEqual([2_000])
})

test('while a run is going the band shows it in colour, and the plain status line stays empty', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  const statuses: (string | undefined)[] = []
  on('ui.status', (_, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })
  let drawn: { dot?: unknown; tool?: unknown; time?: string } = {}
  on('tool.call', async () => {
    await clock.advance(41_000)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    const dot = await ui.find({ type: 'Text', text: '●' })
    const tool = await ui.find({ type: 'Text', text: /^test_sim$/ })
    const time = await ui.find({ type: 'Text', text: /^0:41$/ })
    drawn = { dot: dot?.props.color, tool: tool?.props.weight, time: time?.text }
    await ui.unmount()
    return { result: {}, text: replays['swift-testing'].text }
  })

  await callTool($, 'mcp__MobileBuildMCP__test_sim')

  expect(drawn).toEqual({ dot: '#ec501d', tool: 'semibold', time: '0:41' })
  expect(statuses.filter(Boolean)).toEqual([])
})

test('when it ends the band shows the outcome: success green, failure and its detail red', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  stubCli(on, { reports: [{ ok: true, detail: '3 passed' }, { ok: false, detail: "MacroProbe.swift:13 Cannot convert value of type 'String' to specified type 'Int'" }] })
  on('tool.call', async () => {
    await clock.advance(12_000)
    return { result: {}, text: 'the server\'s result' }
  })

  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  await clock.settle()
  let ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text', text: '✓' }))?.props.color).toBe('success')
  expect((await ui.find({ type: 'Text', text: /^3 passed$/ }))?.props.color).toBeUndefined()
  await ui.unmount()

  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text', text: '✗' }))?.props.color).toBe('error')
  expect((await ui.find({ type: 'Text', text: /^MacroProbe\.swift:13/ }))?.props.color).toBe('error')
  await ui.unmount()
})

test('where no surface draws bands, the plain status line carries the run', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  on('session.surfaces', () => ({ value: ['vscode'] }))
  on('ui.toast', () => ({ value: undefined }))
  const statuses: (string | undefined)[] = []
  on('ui.status', (_, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })
  on('tool.call', async () => {
    await clock.advance(3_000)
    return { result: {}, text: 'ok' }
  })

  await callTool($, 'mcp__xcode__BuildProject')

  expect(statuses).toContain('BuildProject running · 0:03')
})

test('a run much slower than usual shows its usual time in the band', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on, { [historyKey(scopeKey('', 'build_sim · App'))]: [10_000, 10_000, 10_000, 10_000, 10_000] })
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  on('tool.call', async () => {
    await clock.advance(15_000)
    return { result: {}, text: 'ok' }
  })

  await callTool($, 'mcp__MobileBuildMCP__build_sim', { scheme: 'App' })

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text', text: /^\(usual 0:10\)$/ }))?.props.color).toBe('#ec501d')
  await ui.unmount()
})

test('where the band draws, it carries the outcome alone, with no toast repeating it', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  const toasts: string[] = []
  on('ui.toast', (_, e) => {
    toasts.push(e.text)
    return { value: undefined }
  })
  on('tool.call', async () => {
    await clock.advance(5_000)
    return { result: {}, text: replays['swift-testing'].text }
  })

  await callTool($, 'mcp__MobileBuildMCP__test_sim')

  expect(toasts).toEqual([])
})

/** A tick's read of the run's phase that hasn't answered keeps the next ticks from starting another. */
test("a phase read still going holds back the next tick's", async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  let release = () => {}
  const held = new Promise<void>(resolve => {
    release = resolve
  })
  let asked = 0
  const phase = () => {
    asked += 1
    return asked === 1 ? held.then(() => ({ phase: 'compiling' })) : { phase: 'compiling' }
  }
  stubCli(on, { phase: phase as unknown as (args: readonly string[]) => { phase: string } })
  const seen: number[] = []
  on('tool.call', async () => {
    await clock.advance(1_000)
    await clock.advance(3_000)
    seen.push(asked)
    release()
    await clock.advance(1_000)
    seen.push(asked)
    return { result: {}, text: replays['swift-testing'].text }
  })

  await callTool($, 'mcp__MobileBuildMCP__test_sim')

  expect(seen).toEqual([1, 2])
})

test('the band carries the phase after the time, in the theme\'s text colour', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on, { [testsKey(scopeKey('', 'test_sim · App'))]: 959 })
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  stubCli(on, { phase: () => ({ log: '/logs/test_sim_1.log', phase: 'testing 1 of 959' }) })
  let phase: unknown
  on('tool.call', async () => {
    await clock.advance(3_000)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    phase = (await ui.find({ type: 'Text', text: /^testing 1 of 959$/ }))?.props.color
    await ui.unmount()
    return { result: {}, text: replays['swift-testing'].text }
  })

  await callTool($, 'mcp__MobileBuildMCP__test_sim')

  expect(phase).toBeUndefined()
})

test('only the separators are faint: the time, the time left, the phase and the target read in the theme\'s text colour', () => {
  const running = segments({ tool: 'test_sim', target: 'App on iPhone 18 | Unit', startedAt: 0, measuredFrom: 0, usual: 110_000, phase: 'preparing' }, 44_000)
  const ended = segments({ tool: 'test_sim', target: 'App on iPhone 18 | Unit', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: true, detail: '3 passed' } }, 50_000)
  for (const drawn of [running, ended]) {
    const faint = drawn.filter(segment => segment.color === 'subtle')
    expect(faint.length).toBeGreaterThan(0)
    expect(faint.every(segment => segment.text === ' · ')).toBe(true)
  }
  for (const value of ['0:44', '~1:06 left', 'preparing', 'App on iPhone 18 | Unit']) {
    expect([value, running.find(segment => segment.text.trim() === value)?.color]).toEqual([value, undefined])
  }
  for (const value of ['0:50', '3 passed', 'App on iPhone 18 | Unit']) {
    expect([value, ended.find(segment => segment.text.trim() === value)?.color]).toEqual([value, undefined])
  }
})

test('a finished run ends with its target too, so a narrow terminal cuts that before the outcome', () => {
  const drawn = segments({ tool: 'test_sim', target: 'App on iPhone 18 | Unit', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: false, detail: '3 of 961 failed', comparison: '(usual 0:45)', hasFailures: true } }, 50_000)
  expect(drawn.map(segment => segment.text).join('')).toBe('✗ test_sim · 0:50 (usual 0:45) · 3 of 961 failed · /xcrew failures · App on iPhone 18 | Unit')
})

test('a separator and its value are drawn as one text, so a narrow terminal cuts them together', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  let joined: string | undefined
  on('tool.call', async () => {
    await clock.advance(41_000)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    joined = (await ui.find({ type: 'Text', text: ' · 0:41' }))?.text
    await ui.unmount()
    return { result: {}, text: replays['swift-testing'].text }
  })

  await callTool($, 'mcp__MobileBuildMCP__test_sim')

  expect(joined).toBe(' · 0:41')
})

test('the time and phase come before the target, so a narrow terminal cuts what you already know', () => {
  const run = { tool: 'build_sim', target: 'App on iPhone 12', startedAt: 0, phase: 'compiling Utility' }
  expect(segments(run, 41_000).map(segment => segment.text)).toEqual(['●', ' ', 'build_sim', ' · ', '0:41', ' · ', 'compiling Utility', ' · ', 'App on iPhone 12'])
})

test('with a usual time to go by, the band draws a gauge and the time left after the clock', () => {
  const run = { tool: 'build_sim', target: 'App on iPhone 12', startedAt: 0, measuredFrom: 0, usual: 36_000, phase: 'compiling Net' }
  const drawn = segments(run, 21_000)
  expect(drawn.map(segment => segment.text)).toEqual(['●', ' ', 'build_sim', ' · ', '0:21', ' ', '━━━━╸', '───', ' ', '~0:15 left', ' · ', 'compiling Net', ' · ', 'App on iPhone 12'])
  expect(drawn.find(segment => segment.text === '━━━━╸')?.color).toBe('success')
  expect(drawn.find(segment => segment.text === '───')?.color).toBe('inactive')
})

test('past the usual time the gauge turns to the warning colour and says how far over', () => {
  const drawn = segments({ tool: 'test_sim', startedAt: 0, measuredFrom: 0, usual: 44_000 }, 52_000)
  expect(drawn.map(segment => segment.text)).toEqual(['●', ' ', 'test_sim', ' · ', '0:52', ' ', '━━━━━━━━', '', ' ', '0:08 over'])
  expect(drawn.find(segment => segment.text === '━━━━━━━━')?.color).toBe('warning')
  expect(drawn.find(segment => segment.text === '0:08 over')?.color).toBe('warning')
})

test('the gauge measures from when the run itself began, while the clock shows the whole wait', () => {
  const drawn = segments({ tool: 'test_sim', startedAt: 0, measuredFrom: 20_000, usual: 36_000 }, 41_000)
  expect(drawn.map(segment => segment.text)).toEqual(['●', ' ', 'test_sim', ' · ', '0:41', ' ', '━━━━╸', '───', ' ', '~0:15 left'])
})

test('before the run itself begins there is no gauge to draw', () => {
  const drawn = segments({ tool: 'test_sim', startedAt: 0, usual: 36_000, phase: 'preparing' }, 10_000)
  expect(drawn.map(segment => segment.text)).toEqual(['●', ' ', 'test_sim', ' · ', '0:10', ' · ', 'preparing'])
})

// MARK: How long a finished run stays

test('/xcrew close takes a failed run off the band', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  on('ui.close', () => ({ value: undefined }))
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: ['engine'] })
  })
  stubCli(on, { reports: [{ ok: false, detail: 'App.swift:3 Cannot find Foo in scope' }] })
  on('tool.call', () => ({ result: {}, isError: true, text: 'the server\'s result' }))

  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  await runCommand($, 'xcrew', 'close')
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /BuildProject/ })).toBeUndefined()
  await ui.unmount()
})

/** A run's ending waits for the overlap check; a run started meanwhile stays on the band, going, and the earlier one's
 * ending goes to a toast instead. */
test("a late ending doesn't end a run that started meanwhile", async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  const toasts: string[] = []
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.toast', (_, e) => {
    toasts.push(e.text)
    return { value: undefined }
  })
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  let answerFirst: (worktrees: string[]) => void = () => {}
  const first = new Promise<string[]>(resolve => { answerFirst = resolve })
  let asked = 0
  stubCli(on, { overlapped: () => (asked++ === 0 ? first : []) })
  let finishSecond: () => void = () => {}
  const second = new Promise<void>(resolve => { finishSecond = resolve })
  let calls = 0
  on('tool.call', async () => {
    calls += 1
    if (calls === 1) {
      await clock.advance(10_000)
      return { result: {}, text: 'the build' }
    }
    await second
    return { result: {}, text: 'the tests' }
  })

  await callTool($, 'mcp__xcode__BuildProject')
  const going = callTool($, 'mcp__MobileBuildMCP__test_sim')
  await clock.settle()
  answerFirst([])
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /^test_sim$/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: '✓' })).toBeUndefined()
  await ui.unmount()
  expect(toasts.some(toast => toast.startsWith('✓ BuildProject'))).toBe(true)
  finishSecond()
  await going
})

/** A failure the person closed while its ending waited for the overlap check stays off the band. */
test("/xcrew close before a failed run's ending is shown keeps it off the band", async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  on('ui.close', () => ({ value: undefined }))
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: ['engine'] })
  })
  let answer: (worktrees: string[]) => void = () => {}
  const held = new Promise<string[]>(resolve => { answer = resolve })
  stubCli(on, { reports: [{ ok: false, detail: 'App.swift:3 Cannot find Foo in scope' }], overlapped: () => held })
  on('tool.call', () => ({ result: {}, isError: true, text: 'the server\'s result' }))

  await callTool($, 'mcp__xcode__BuildProject')
  await runCommand($, 'xcrew', 'close')
  answer([])
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /App\.swift:3/ })).toBeUndefined()
  await ui.unmount()
})

// MARK: Where the pointer to the failures goes

/** A 90-second test run with one failure, on `surface`; returns what was toasted and what was notified. */
async function longFailingRun($: Engine, on: On, surface: 'terminal' | 'vscode') {
  const clock = mock.clock(on)
  mock.store(on)
  on('session.surfaces', () => ({ value: [surface] }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.invalidate', () => ({ value: undefined }))
  const toasts: string[] = []
  const notes: string[] = []
  on('ui.toast', (_, e) => {
    toasts.push(e.text)
    return { value: undefined }
  })
  on('ui.notify', (_, e) => {
    notes.push(e.text)
    return { value: { isSent: true, channel: 'terminal_bell' } }
  })
  stubCli(on, { reports: [{ ok: false, detail: '1 of 9 failed', failures: [{ title: 'testLogin', message: 'XCTAssertEqual failed' }] }] })
  on('tool.call', async () => {
    await clock.advance(90_000)
    return { result: {}, isError: true, text: 'the server\'s result' }
  })
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  return { toasts, notes }
}

test('where no band draws, the toast points at the failures and the notification carries the outcome alone', async ($, on) => {
  const { toasts, notes } = await longFailingRun($, on, 'vscode')
  expect(toasts).toEqual(['✗ test_sim · 1:30 · 1 of 9 failed · /xcrew failures'])
  expect(notes).toEqual(['✗ test_sim · 1:30 · 1 of 9 failed'])
})

test('where the band draws, it ends with the pointer and the notification carries the outcome alone', async ($, on) => {
  const { notes } = await longFailingRun($, on, 'terminal')
  expect(notes).toEqual(['✗ test_sim · 1:30 · 1 of 9 failed'])
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /\/xcrew failures/ })).toBeDefined()
  await ui.unmount()
})

/** A build refused before it ran, as the stale-project check refuses one, takes nothing off the band: the run going there stays. */
test('a build refused before it ran leaves the run already on the band', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  const manifest = '/work/App/Project.swift'
  stubCli(on, { project: args => ({ isGenerated: true, ...(args.includes('--manifest') && args.includes(manifest) ? { generate: 'tuist generate --no-open', app: '' } : {}) }) })
  let release = () => {}
  const held = new Promise<void>(resolve => (release = resolve))
  on('tool.call', async (_, e) => {
    if (e.tool === 'mcp__MobileBuildMCP__test_sim') await held
    return { result: {}, text: 'done' }
  })
  const going = callTool($, 'mcp__MobileBuildMCP__test_sim')
  await clock.settle()
  await callTool($, 'Edit', { file_path: manifest, old_string: 'a', new_string: 'b' })
  expect((await callTool($, 'mcp__MobileBuildMCP__build_sim')).deny).toContain('tuist generate --no-open')
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  const shown = await ui.find({ type: 'Text', text: /^test_sim$/ })
  await ui.unmount()
  release()
  await going
  expect(shown).toBeDefined()
})

/** The band's run as `$.state` names it. */
const RUN = { plugin: 'xcrew', key: 'run' } as const

/**
 * A finished run is kept with the conversation, so `claude --resume` brings it back; a run still going isn't, as the
 * process that ran it is gone (docs/findings.md, *A resumed session's band*).
 */
test('a finished run is kept with the conversation, and a run still going is not', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  const writes: { value: unknown; lasts?: string }[] = []
  on('state.set', ($, e, next) => {
    if (e.plugin === RUN.plugin && e.key === RUN.key) writes.push({ value: e.value, ...(e.lasts === undefined ? {} : { lasts: e.lasts }) })
    return next(e)
  })
  stubCli(on, { reports: [{ ok: false, detail: 'App.swift:3 Cannot find Foo in scope' }] })
  on('tool.call', async () => {
    await clock.advance(12_000)
    return { result: {}, isError: true, text: 'the server\'s result' }
  })

  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()

  const going = writes.filter(write => (write.value as { ended?: unknown } | null)?.ended === undefined)
  const ended = writes.filter(write => (write.value as { ended?: unknown } | null)?.ended !== undefined)
  expect(going.length).toBeGreaterThan(0)
  expect(going.every(write => write.lasts === undefined)).toBe(true)
  expect(ended.at(-1)?.lasts).toBe('transcript')
  // Once closed the run is cleared by a write that doesn't keep it, so a later resume brings nothing back.
  await runCommand($, 'xcrew', 'close')
  expect(writes.at(-1)).toEqual({ value: null })
})

/**
 * A failed run a resume brings back has no failures list beside it, as only the run is kept with the conversation: the
 * band draws no pointer at a pane that would open empty. Here the list's write never lands, as in a new process.
 */
test('a failed run with no failures list in state draws no pointer at the pane', async ($, on) => {
  on('state.set', ($, e, next) => (e.plugin === 'xcrew' && e.key === 'failures' ? { value: { isSet: true as const, version: 0 } } : next(e)))
  await longFailingRun($, on, 'terminal')
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /test_sim/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /\/xcrew failures/ })).toBeUndefined()
  await ui.unmount()
})

/** A pass asks for nothing: once you send a prompt after it, you've had the band in front of you, so it goes. */
test('a passed run stays on the band until you send a prompt, however long that takes', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  // Stands for Claude Code's own drawing, which shows when the band steps aside.
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: ['engine'] })
  })
  on('prompt.submit', (_, e) => ({ text: e.text }))
  on('tool.call', () => ({ result: {}, text: captured.xcodeBuildPassed.text }))

  await callTool($, 'mcp__xcode__BuildProject')
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(60 * 60_000)
  expect(await ui.find({ type: 'Text', text: /BuildProject/ })).toBeDefined()
  await submitPrompt($, 'go on')
  await clock.settle()
  expect(await ui.find({ type: 'Text', text: /BuildProject/ })).toBeUndefined()
  await ui.unmount()
})

/** Only your own prompt at the terminal is a look: a background task's notification or another session's message isn't. */
test('a prompt you didn\'t send leaves a passed run on the band', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: ['engine'] })
  })
  on('prompt.submit', (_, e) => ({ text: e.text }))
  on('tool.call', () => ({ result: {}, text: captured.xcodeBuildPassed.text }))

  await callTool($, 'mcp__xcode__BuildProject')
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(60 * 60_000)
  for (const kind of ['task-notification', 'peer', 'scheduled-trigger'] as const) {
    await $.prompt.submit({ text: 'not yours', wait: false, origin: { kind } })
  }
  await clock.settle()
  expect(await ui.find({ type: 'Text', text: /BuildProject/ })).toBeDefined()
  await ui.unmount()
})

/** A failure asks for action: it stays through prompts and time until the next run, `/xcrew close` or `/xcrew failures`. */
test('a failed run stays on the band through prompts and time', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  inTerminal(on)
  on('ui.status', () => ({ value: undefined }))
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: ['engine'] })
  })
  on('prompt.submit', (_, e) => ({ text: e.text }))
  stubCli(on, { reports: [{ ok: false, detail: 'App.swift:3 Cannot find Foo in scope' }] })
  on('tool.call', () => ({ result: {}, isError: true, text: 'the server\'s result' }))

  await callTool($, 'mcp__xcode__BuildProject')
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(2 * 60 * 60_000)
  await submitPrompt($, 'go on')
  await clock.settle()
  expect(await ui.find({ type: 'Text', text: /BuildProject/ })).toBeDefined()
  await ui.unmount()
})

test('a long outcome takes the cut, so the band keeps where the failures are and the target at its width', () => {
  const detail = `Foo.swift:3 ${'cannot convert value of type String to Int '.repeat(14)}`
  const run = { tool: 'BuildProject', target: 'App on iPhone 18 | Unit', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: false, detail, hasFailures: true } }
  const drawn = segments(run, 50_000, 80).map(segment => segment.text).join('')
  expect(drawn).toBe('✗ BuildProject · 0:50 · Foo.swift:3… · /xcrew failures · App on iPhone 18 | Unit')
  expect(drawn.length).toBe(80)
})

test('an outcome that fits, or a band of no known width, keeps the outcome whole', () => {
  const run = { tool: 'BuildProject', target: 'App on iPhone 18 | Unit', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: false, detail: 'Foo.swift:3 cannot convert', hasFailures: true } }
  const whole = '✗ BuildProject · 0:50 · Foo.swift:3 cannot convert · /xcrew failures · App on iPhone 18 | Unit'
  expect(segments(run, 50_000, 200).map(segment => segment.text).join('')).toBe(whole)
  expect(segments(run, 50_000).map(segment => segment.text).join('')).toBe(whole)
})

test('a subagent\'s words are cut before the outcome, as the band cuts them first', () => {
  const run = { tool: 'BuildProject', target: 'App on iPhone 18 | Unit', by: 'Run the unit tests for the networking module', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: false, detail: 'Foo.swift:3 cannot convert', hasFailures: true } }
  expect(segments(run, 50_000, 104).map(segment => segment.text).join('')).toBe('✗ BuildProject · 0:50 · Foo.swift:3 cannot convert · /xcrew failures · App on iPhone 18 | Unit · by "R…"')
})

test('a subagent\'s words with no room left go with their separator', () => {
  const run = { tool: 'BuildProject', target: 'App on iPhone 18 | Unit', by: 'Run the unit tests for the networking module', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: false, detail: 'Foo.swift:3 cannot convert', hasFailures: true } }
  expect(segments(run, 50_000, 96).map(segment => segment.text).join('')).toBe('✗ BuildProject · 0:50 · Foo.swift:3 cannot convert · /xcrew failures · App on iPhone 18 | Unit')
})

test('the band fits the outcome to the cells it is laid out in', async ($, on) => {
  await longFailingRun($, on, 'terminal')
  const ui = await $.ui.mount({ ...BAND, props: { ...BAND.props, bodyColumns: 40 }, viewport: { columns: 45, rows: 20 }, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: ' · 1…' })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /\/xcrew failures/ })).toBeDefined()
  await ui.unmount()
})

test('a band its surface hasn\'t measured keeps the outcome whole', async ($, on) => {
  await longFailingRun($, on, 'terminal')
  const ui = await $.ui.mount({ ...BAND, props: { ...BAND.props, bodyColumns: 40 }, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: ' · 1 of 9 failed' })).toBeDefined()
  await ui.unmount()
})

test('a subagent\'s words are cut inside their quotes, and go whole when none fit', () => {
  const run = { tool: 'BuildProject', target: 'App on iPhone 18 | Unit', by: 'Run the unit tests for the networking module', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: false, detail: 'Foo.swift:3 cannot convert', hasFailures: true } }
  const whole = '✗ BuildProject · 0:50 · Foo.swift:3 cannot convert · /xcrew failures · App on iPhone 18 | Unit'
  for (const columns of [100, 101, 102, 103]) expect(segments(run, 50_000, columns).map(segment => segment.text).join('')).toBe(whole)
})

test('a cut outcome leaves no space before its …, and one with no room left goes with its separator', () => {
  const run = { tool: 'BuildProject', target: 'App on iPhone 18 | Unit', startedAt: 0, ended: { at: 50_000, elapsed: 50_000, ok: false, detail: 'Foo.swift:3 cannot convert', hasFailures: true } }
  expect(segments(run, 50_000, 81).map(segment => segment.text).join('')).toBe('✗ BuildProject · 0:50 · Foo.swift:3… · /xcrew failures · App on iPhone 18 | Unit')
  expect(segments(run, 50_000, 68).map(segment => segment.text).join('')).toBe('✗ BuildProject · 0:50 · /xcrew failures · App on iPhone 18 | Unit')
})

test('an outcome cut to nothing still shows its … where that fits, pointer or not', () => {
  const ended = { at: 50_000, elapsed: 50_000, ok: false, detail: 'Foo.swift:3 cannot convert', hasFailures: true }
  const run = { tool: 'BuildProject', target: 'App on iPhone 18 | Unit', startedAt: 0, ended }
  expect(segments(run, 50_000, 69).map(segment => segment.text).join('')).toBe('✗ BuildProject · 0:50 · … · /xcrew failures · App on iPhone 18 | Unit')
  const unlisted = { ...run, ended: { ...ended, hasFailures: false } }
  expect(segments(unlisted, 50_000, 51).map(segment => segment.text).join('')).toBe('✗ BuildProject · 0:50 · … · App on iPhone 18 | Unit')
})
