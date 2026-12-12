import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On } from 'claude-code'
import { historyKey, scopeKey, testsKey, updatedKey } from './timing'
import { callTool, stubCli, type CliCall } from './testing'

const NOW = Date.UTC(2026, 9, 30, 12, 0)

/** What the mod gave the CLI to save, in this session. */
let calls: CliCall[] = []

/** What earlier sessions stored: durations, when each was last updated, and test totals, by run scope in `folder`'s repository. */
function runs(scopes: Record<string, { runs: number[]; tests?: number }>, folder = '/work/App'): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(scopes).flatMap(([scope, { runs, tests }]) => [
      [historyKey(scopeKey(folder, scope)), runs],
      [updatedKey(scopeKey(folder, scope)), NOW - 60_000],
      ...(tests === undefined ? [] : [[testsKey(scopeKey(folder, scope)), tests]]),
    ]),
  )
}

/** A full run slow enough to steer a selection, with one selection run before it: the card's own line. */
const SLOW = { 'test_sim · App': { runs: [190_000, 186_000], tests: 959 }, 'test_sim · App › AppTests': { runs: [30_000], tests: 120 } }

/** A red test on `feat/card`, as A's ledger keeps it. */
function ledger(tests: { test: string; failing: string }[]): Record<string, unknown> {
  const entries = tests.map(({ test, failing }) => ({ test, red: { scope: failing, at: NOW - 60_000, message: 'failed' }, failing, last: NOW - 60_000 }))
  return { 'ledger./work/App @ feat/card': { entries, updated: NOW - 60_000 } }
}

/** A session in a project on `feat/card` whose store holds `stored`; the engine composes one section of its own. */
function session(on: On, stored: Record<string, unknown> | 'unavailable', options: { branch?: () => Promise<string> } = {}) {
  const clock = mock.clock(on, { now: NOW })
  if (stored !== 'unavailable') mock.store(on, stored)
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('tool.register', (_, e) => ({ value: { tool: `mcp__xcrew__${e.name}` } }))
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.toast', () => ({ value: undefined }))
  on('session.cwd', () => ({ value: '/work/App' }))
  calls = stubCli(on, {
    project: async args => ({ isGenerated: false, ...(args.includes('--branch') ? { root: '/work/App', branch: await (options.branch?.() ?? Promise.resolve('feat/card')) } : {}) }),
    reports: [{ ok: true }],
  })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  return clock
}

async function start(tool: Engine, clock: { settle: () => Promise<void> }): Promise<void> {
  await tool.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
}

/** The card the mod last gave `xcrew card --save`, which the session-start hook prints. */
function saved(): { folder?: string; branch?: string; updated?: number; oldest?: number; text?: string } | undefined {
  const save = calls.filter(call => call.args.join(' ') === 'card --save').at(-1)
  return save?.stdin === undefined ? undefined : JSON.parse(save.stdin)
}

async function card(_tool: Engine): Promise<string | undefined> {
  return saved()?.text
}

test('the card gives the red tests and, when a full run is slow, the selections run before; no usual times', async ($, on) => {
  const clock = session(on, {
    ...runs({ ...SLOW, 'build_sim · App': { runs: [45_000] } }),
    ...ledger([{ test: 'GreetingTests/testHello', failing: 'test_sim · App › AppTests' }]),
  })
  await start($, clock)
  const text = (await card($)) ?? ''
  expect(text).not.toContain('usually')
  expect(text).not.toContain('build_sim')
  expect(text).toContain('Still red on feat/card: GreetingTests/testHello (test_sim · App › AppTests)')
  expect(text).toMatch(/A full test_sim · App run takes 3:08; .*test_sim · App › AppTests/)
})

test('usual times alone make no card', async ($, on) => {
  const clock = session(on, runs({ 'build_sim · App': { runs: [45_000] }, 'test_sim · App': { runs: [60_000], tests: 959 } }))
  await start($, clock)
  expect(await card($)).toBeUndefined()
})

test('a slow full run with no selection run before it makes no card', async ($, on) => {
  const clock = session(on, runs({ 'test_sim · App': { runs: [190_000], tests: 959 } }))
  await start($, clock)
  expect(await card($)).toBeUndefined()
})

test('a full run under two minutes gets no hint', async ($, on) => {
  const clock = session(on, runs({ 'test_sim · App': { runs: [60_000], tests: 959 }, 'test_sim · App › AppTests': { runs: [20_000], tests: 120 } }))
  await start($, clock)
  expect(await card($)).not.toMatch(/A full/)
})

test('with nothing stored there is no card', async ($, on) => {
  const clock = session(on, {})
  await start($, clock)
  expect(await card($)).toBeUndefined()
})

test('a new session, as /clear starts, builds the card afresh', async ($, on) => {
  const clock = session(on, runs(SLOW))
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__test_sim', { scheme: 'App' })
  await start($, clock)
  expect(saved()?.updated).toBeGreaterThanOrEqual(NOW)
  expect(await card($)).toContain('A full test_sim · App run')
})

test('without a store the session starts and there is no card', async ($, on) => {
  const clock = session(on, 'unavailable')
  await start($, clock)
  expect(await card($)).toBeUndefined()
})

test('however much is stored, the card keeps every line, and a shortened list says where the rest is', async ($, on) => {
  const reds = Array.from({ length: 40 }, (_, index) => ({ test: `Module${index}Tests/SomeVeryLongTestCaseName/test_somethingQuiteDescriptive_${index}`, failing: `test_sim · Module${index}WithAVeryLongSchemeName` }))
  const selections = Object.fromEntries(Array.from({ length: 8 }, (_, index) => [`test_sim · App › Module${index}WithAVeryLongSchemeNameTests`, { runs: [30_000], tests: 100 }]))
  const clock = session(on, { ...runs({ ...SLOW, ...selections }), ...ledger(reds) })
  await start($, clock)
  const text = (await card($)) ?? ''
  expect(text).toMatch(/^- Still red on .* \+\d+ more; the ledger tool lists them all$/m)
  expect(text).toMatch(/^- A full test_sim · App run takes .* \+\d+ more; \/xcrew history lists them all\.$/m)
  expect(text).not.toContain('…')
})
test('runs another project left are no notes on this one', async ($, on) => {
  const clock = session(on, { ...runs(SLOW), ...runs({ 'test_sim · Shop': { runs: [250_000], tests: 1200 }, 'test_sim · Shop › ShopTests': { runs: [30_000], tests: 100 } }, '/work/Shop') })
  await start($, clock)
  const text = (await card($)) ?? ''
  expect(text).toContain('A full test_sim · App run')
  expect(text).not.toContain('Shop')
})

test('red tests no run has written within the history\'s time are no longer news', async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const old = NOW - 31 * 24 * 60 * 60_000
  const stale = { entries: [{ test: 'Old/testGone', red: { scope: 'test_sim', at: old, message: 'x' }, failing: 'test_sim', last: old }], updated: old }
  const clock = session(on, { ...runs(SLOW), 'ledger./work/App @ feat/card': stale })
  await start($, clock)
  expect(await card($)).not.toContain('Old/testGone')
})

/** Claude Code keeps sessions for `cleanupPeriodDays`: a red no run has written for longer is no longer news. */
test('red tests are no longer news after the days Claude Code keeps sessions', async ($, on) => {
  const old = NOW - 11 * 24 * 60 * 60_000
  const stale = { entries: [{ test: 'Old/testGone', red: { scope: 'test_sim', at: old, message: 'x' }, failing: 'test_sim', last: old }], updated: old }
  const clock = session(on, { ...runs(SLOW), 'ledger./work/App @ feat/card': stale })
  on('settings.read', () => ({ value: { cleanupPeriodDays: 10 } }))
  await start($, clock)
  expect(await card($)).not.toContain('Old/testGone')
})

test('a long red list says how many it left out', async ($, on) => {
  const reds = Array.from({ length: 12 }, (_, index) => ({ test: `Module${index}Tests/SomeVeryLongTestCaseName/test_somethingQuiteDescriptive_${index}`, failing: `test_sim · Module${index}WithAVeryLongSchemeName` }))
  const clock = session(on, ledger(reds))
  await start($, clock)
  expect((await card($)) ?? '').toMatch(/Still red on feat\/card: .* \+\d+ more; the ledger tool lists them all$/m)
})

test('a branch the CLI can\'t name leaves the card unsaved, and the session goes on', async ($, on) => {
  const clock = session(on, runs(SLOW), { branch: () => new Promise(() => {}) })
  await start($, clock)
  expect(saved()).toBeUndefined()
})

/**
 * Keyed as the store is, by the folder and the branch, and dated by its newest data, not by when it was saved: the hook
 * drops a card by the same age the mod drops its history.
 */
test('the saved card carries its folder, its branch and the time of its data', async ($, on) => {
  const clock = session(on, runs(SLOW))
  await start($, clock)
  expect(saved()).toMatchObject({ folder: '/work/App', branch: 'feat/card', updated: NOW - 60_000 })
})

/** The card is dropped by its oldest line's age, as the mod dropped each line by its own. */
test('the saved card carries the time of its oldest line too', async ($, on) => {
  const old = NOW - 5 * 24 * 60 * 60_000
  const clock = session(on, { ...runs(SLOW), [updatedKey(scopeKey('/work/App', 'test_sim · App › AppTests'))]: old })
  await start($, clock)
  expect(saved()).toMatchObject({ updated: NOW - 60_000, oldest: old })
})

test('a card that hasn\'t changed isn\'t saved again', async ($, on) => {
  const clock = session(on, runs(SLOW))
  await start($, clock)
  await start($, clock)
  expect(calls.filter(call => call.args.join(' ') === 'card --save')).toHaveLength(1)
})

test('a run saves the card again, as of that run', async ($, on) => {
  const clock = session(on, runs(SLOW))
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__test_sim', { scheme: 'App' })
  await clock.settle()
  expect(saved()?.text).toContain('A full test_sim · App run')
  expect(saved()?.updated).toBeGreaterThanOrEqual(NOW)
})

test('a flaky red test is marked so on the card', async ($, on) => {
  const entries = [{ test: 'GreetingTests/testHello', red: { scope: 'test_sim', at: NOW - 60_000, message: 'failed' }, failing: 'test_sim', last: NOW - 60_000, flaky: { failed: 2, runs: 5 } }]
  const clock = session(on, { 'ledger./work/App @ feat/card': { entries, updated: NOW - 60_000 } })
  await start($, clock)
  expect(await card($)).toContain('GreetingTests/testHello (flaky: failed 2 of 5 runs) (test_sim)')
})

test('a flaky red test on the card says how many of the passes it needs it has', async ($, on) => {
  const entries = [{ test: 'GreetingTests/testHello', red: { scope: 'test_sim', at: NOW - 60_000, message: 'failed' }, failing: 'test_sim', last: NOW - 60_000, flaky: { failed: 1, runs: 5, passes: 10, needed: 20, settled: false } }]
  const clock = session(on, { 'ledger./work/App @ feat/card': { entries, updated: NOW - 60_000 } })
  await start($, clock)
  expect(await card($)).toContain('GreetingTests/testHello (flaky: failed 1 of 5 runs; passed 10 of the 20 needed in repeated runs since) (test_sim)')
})
