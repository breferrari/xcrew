import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On } from 'claude-code'
import type { Report } from './cli'
import { callTool, mapStore, runCommand, stubCli } from './testing'
import { ledgerText as ledgerTextOf } from './ledger'

const TEST = 'GreetingTests/testHello'
const FAILED: Partial<Report> = { ok: false, failures: [{ title: TEST, message: 'XCTAssertEqual failed: ("Hi") is not equal to ("Hello")', where: 'GreetingTests.swift:9', isTest: true }] }
const BUILD_FAILED: Partial<Report> = { ok: false, failures: [{ title: 'Greeting.swift:4', message: 'cannot find greet in scope', isTest: false }] }
/** A pass whose results list the test as passed, as `xcrew report --passed` reads them. */
const PASSED: Partial<Report> = { ok: true, detail: '12 passed', passed: [{ test: TEST }] }
/** A pass whose results don't hold the test. */
const PASSED_OTHERS: Partial<Report> = { ok: true, detail: '11 passed', passed: [{ test: 'GreetingTests/testBye' }] }
/** A run whose result bundle lists its passed tests whole, and not `TEST`. */
const LEFT_OUT: Partial<Report> = { ...PASSED_OTHERS, bundle: '/runs/later.xcresult' }
const DAY_MS = 24 * 60 * 60_000

/**
 * A project on `branch` (the CLI names it and the project's root), whose test runs report the next of `reports`. The
 * store starts with `stored`; registered tools are collected in `registered`.
 */
function project(on: On, reports: Partial<Report>[], options: { branch?: () => string | Error; stored?: Record<string, unknown>; readsStore?: boolean; reportFails?: () => boolean; holdFirst?: Promise<void>; flaky?: unknown[] | ((stdin: string | undefined) => unknown); beforeBranch?: () => Promise<void> } = {}) {
  const clock = mock.clock(on, { now: Date.UTC(2026, 9, 30, 12, 0) })
  // A test that reads what the mod kept gets the store as a plain map.
  const store = options.readsStore ? mapStore(on) : (mock.store(on, options.stored ?? {}), undefined)
  const registered: { name: string; isDeferred?: unknown }[] = []
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.toast', () => ({ value: undefined }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('tool.register', (_, e) => {
    registered.push({ name: e.name, isDeferred: e.isDeferred })
    return { value: { tool: `mcp__xcrew__${e.name}` } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('session.end', (_, e) => ({ sessionId: e.sessionId }))
  const calls = stubCli(on, {
    reports,
    ...(options.reportFails ? { reportFails: options.reportFails } : {}),
    // `xcrew flaky`'s answers, one per repeated run, in order, or worked out from what it's sent: the CLI works out the
    // marks, the mod keeps them.
    ...(options.flaky ? { flaky: (stdin: string | undefined) => { const flaky = options.flaky; return typeof flaky === 'function' ? flaky(stdin) : (flaky?.shift() ?? null) } } : {}),
    project: async args => {
      if (!args.includes('--branch')) return { isGenerated: false }
      await options.beforeBranch?.()
      const branch = options.branch?.() ?? 'feat/ledger'
      // A CLI that can't answer: the stand-in fails as a process that timed out would.
      if (branch instanceof Error) throw branch
      return { isGenerated: false, root: '/work/App', branch }
    },
  })
  // The first call, with `holdFirst`, stays open until it settles, so another run can end meanwhile.
  let held = options.holdFirst
  // A run takes longer than the reads its start begins, as a real one does: those settle before it answers.
  on('tool.call', async () => {
    const hold = held
    held = undefined
    await hold
    await clock.settle()
    return { result: {}, text: 'the server\'s result' }
  })
  return { calls, clock, registered, store }
}

const LEDGER = 'mcp__xcrew__ledger'
const run = (tool: Engine, selection?: string) => callTool(tool, 'mcp__MobileBuildMCP__test_sim', selection ? { extraArgs: [`-only-testing:${selection}`] } : {})
/** A run of the `App` scheme, of `selection` or its whole suite, with `args` besides. */
const runApp = (tool: Engine, selection?: string, args: string[] = []) => callTool(tool, 'mcp__MobileBuildMCP__test_sim', { scheme: 'App', extraArgs: [...(selection ? [`-only-testing:${selection}`] : []), ...args] })
const ledgerText = async (tool: Engine) => String((await callTool(tool, LEDGER)).result ?? '')

test('a test that fails and then passes in the same scope is listed red, then green, with both runs', async ($, on) => {
  const { clock } = project(on, [FAILED, PASSED])
  await run($, 'AppTests')
  await clock.advance(7 * 60_000)
  await run($, 'AppTests')
  const text = await ledgerText($)
  expect(text).toContain('Red, then green, on feat/ledger (1 test)')
  expect(text).toMatch(new RegExp(`- ${TEST}: red .* in test_sim › AppTests: XCTAssertEqual failed.*; green .* in test_sim › AppTests`))
  expect(text).not.toContain('Still red')
})

test('a test with two failures in one run, its own and a crash, is red with its first', async ($, on) => {
  const crashed: Partial<Report> = { ok: false, failures: [...FAILED.failures!, { title: TEST, message: 'Crash: xctest at GreetingTests.testHello()', isTest: true }] }
  project(on, [crashed])
  await run($, 'AppTests')
  const text = await ledgerText($)
  expect(text).toMatch(new RegExp(`- ${TEST}: red .* in test_sim › AppTests: XCTAssertEqual failed`))
  expect(text).not.toContain('Crash: xctest')
})

test('a test run asks the CLI for its passed tests only while its branch has a red waiting', async ($, on) => {
  const { calls } = project(on, [FAILED, PASSED, PASSED])
  const asked = () => calls.filter(call => call.args[0] === 'report').map(call => call.args.includes('--passed'))
  // Not on a clean ledger, then while the red waits, and not once it's green.
  await run($)
  await ledgerText($)
  await run($)
  await ledgerText($)
  await run($)
  expect(asked()).toEqual([false, true, false])
})

/** The read of the branch's ledger begins with the run, off the path to its result: one that hasn't answered by then asks. */
test('a test run whose ledger read has not answered by its end asks for its passed tests', async ($, on) => {
  let release = () => {}
  const held = new Promise<void>(resolve => { release = resolve })
  // The first read names the session's root; the second, the ledger's, is held past the run's end.
  let reads = 0
  const { calls } = project(on, [PASSED], { beforeBranch: () => (++reads === 2 ? held : Promise.resolve()) })
  await run($)
  release()
  expect(calls.filter(call => call.args[0] === 'report').map(call => call.args.includes('--passed'))).toEqual([true])
})

test('a run that a red was written during asks for its passed tests, and turns that red green', async ($, on) => {
  let release = () => {}
  const holdFirst = new Promise<void>(resolve => { release = resolve })
  // The held run's report comes second: the other run ends first, failing the test.
  const { calls } = project(on, [FAILED, PASSED], { holdFirst })
  const held = run($, 'AppTests')
  await run($, 'AppTests/GreetingTests')
  await ledgerText($)
  release()
  await held
  const reports = calls.filter(call => call.args[0] === 'report')
  expect(reports.at(-1)?.args).toContain('--passed')
  expect(await ledgerText($)).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST}: red`)
})

/** A run that left some of its scope's tests out on purpose, by a test plan or a skip, says nothing of a red it left out. */
test('a narrowed run says nothing of a red it left out', async ($, on) => {
  project(on, [FAILED, LEFT_OUT, LEFT_OUT])
  await runApp($)
  await runApp($, undefined, ['-testPlan', 'UnitOnly'])
  await runApp($, undefined, ['-skip-testing:AppTests/GreetingTests'])
  expect(await ledgerText($)).not.toContain('not in the newest run')
})

/** Runs whose scheme was never learned may be of different schemes: one says nothing of another's red. */
test('a run of an unknown scheme says nothing of a red it left out', async ($, on) => {
  project(on, [FAILED, LEFT_OUT])
  await run($)
  await run($)
  expect(await ledgerText($)).not.toContain('not in the newest run')
})

/** A red test the newest run in its scope didn't run, as one deleted since it failed, says so until it runs again. */
test('a red test the newest run in its scope left out says so, until a run lists it', async ($, on) => {
  project(on, [FAILED, LEFT_OUT, FAILED])
  await runApp($, 'AppTests/GreetingTests')
  await runApp($, 'AppTests/GreetingTests')
  expect(await ledgerText($)).toMatch(new RegExp(`- ${TEST}: red .*: XCTAssertEqual failed: .*; not in the newest run of its scope, \\w{3} \\d+ \\d\\d:\\d\\d$`, 'm'))
  await runApp($, 'AppTests/GreetingTests')
  expect(await ledgerText($)).not.toContain('not in the newest run')
})

/** The whole suite left out a red from a selection of it: as clear a sign as any that the test is gone. */
test('a whole-suite run that leaves out a red from a selection says so', async ($, on) => {
  project(on, [FAILED, LEFT_OUT])
  await runApp($, 'AppTests/GreetingTests')
  await runApp($)
  expect(await ledgerText($)).toContain('not in the newest run of its scope')
})

/** A run that selected other tests says nothing of a red it never selected. */
test('a run of another selection says nothing of a red it never selected', async ($, on) => {
  project(on, [FAILED, LEFT_OUT])
  await runApp($, 'AppTests/GreetingTests')
  await runApp($, 'AppTests/FarewellTests')
  expect(await ledgerText($)).not.toContain('not in the newest run')
})

/** A run whose passed tests may be cut short, as the Xcode MCP's are past 100 results, or that passed none, as a failed
 * build's, is no sign a red is gone: only a whole list, from a result bundle, is. */
test('a run without a whole list of its passed tests says nothing of a red it left out', async ($, on) => {
  project(on, [FAILED, PASSED_OTHERS, { ok: false, passed: [], bundle: '/runs/build.xcresult' }])
  await runApp($, 'AppTests/GreetingTests')
  await runApp($, 'AppTests/GreetingTests')
  expect(await ledgerText($)).not.toContain('not in the newest run')
  await runApp($, 'AppTests/GreetingTests')
  expect(await ledgerText($)).not.toContain('not in the newest run')
})

/** A later run that lists the red as passed ran it, though one pass doesn't turn a flaky test green: the note goes. */
test('a run that passes a flaky red without greening it ends the note', async ($, on) => {
  project(on, [FAILED, MIXED, LEFT_OUT, PASSED], { flaky: [MARKED(0)] })
  await runApp($, 'AppTests/GreetingTests/testHello')
  await runApp($, 'AppTests/GreetingTests/testHello', ['-test-iterations', '5', '-test-repetition-relaunch-enabled', 'YES'])
  await runApp($, 'AppTests/GreetingTests/testHello')
  expect(await ledgerText($)).toContain('not in the newest run')
  await runApp($, 'AppTests/GreetingTests/testHello')
  const text = await ledgerText($)
  expect(text).toContain(`Still red (1):\n- ${TEST} (flaky`)
  expect(text).not.toContain('not in the newest run')
})

/** A red test left out of a run and then passed is green, with nothing said of the run that left it out. */
test('a red test a run left out and a later run passes reads only as green', async ($, on) => {
  project(on, [FAILED, LEFT_OUT, PASSED])
  await runApp($, 'AppTests/GreetingTests')
  await runApp($, 'AppTests/GreetingTests')
  await runApp($, 'AppTests/GreetingTests')
  const text = await ledgerText($)
  expect(text).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST}: red`)
  expect(text).not.toContain('not in the newest run')
})

test('a red turns green from another tool of the same scheme whose results list it as passed', async ($, on) => {
  project(on, [FAILED, PASSED])
  await callTool($, 'mcp__xcode__RunAllTests')
  await callTool($, 'mcp__xcode__RunSomeTests')
  expect(await ledgerText($)).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST}: red`)
})

/** A green an older xcrew inferred from a run's selection can't be trusted, and its red is long over: the entry goes. */
test('a green an older xcrew inferred from a run\'s selection is left out, and its red with it', async ($, on) => {
  const at = Date.UTC(2026, 9, 30, 11, 0)
  const inferred = { test: TEST, red: { scope: 'test_sim', at, message: 'gone' }, failing: 'test_sim', green: { scope: 'test_sim › AppTests', at }, last: at }
  const red = { test: 'GreetingTests/testBye', red: { scope: 'test_sim', at, message: 'still failing' }, failing: 'test_sim', last: at }
  project(on, [PASSED], { stored: { 'ledger./work/App @ feat/ledger': { entries: [inferred, red], updated: at } } })
  const text = await ledgerText($)
  expect(text).toContain('Still red (1):\n- GreetingTests/testBye: red')
  expect(text).not.toContain(TEST)
})

/** A flaky test an older xcrew turned green after one clean repeated run still needs its passes: it stays, red, marked. */
test('a flaky test an older xcrew turned green is kept red with its mark', async ($, on) => {
  const at = Date.UTC(2026, 9, 30, 11, 0)
  const inferred = { test: TEST, red: { scope: 'test_sim', at, message: 'gone' }, failing: 'test_sim', flaky: { failed: 2, runs: 5 }, green: { scope: 'test_sim › AppTests', at }, last: at }
  project(on, [PASSED], { stored: { 'ledger./work/App @ feat/ledger': { entries: [inferred], updated: at } } })
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST} (flaky: failed 2 of 5 runs): red`)
})

/** With only inferred greens left, no red waits for a run's passed tests, so none are asked for. */
test('a ledger whose only entries an older xcrew turned green asks a test run for no passed tests', async ($, on) => {
  const at = Date.UTC(2026, 9, 30, 11, 0)
  const inferred = { test: TEST, red: { scope: 'test_sim', at, message: 'gone' }, failing: 'test_sim', green: { scope: 'test_sim › AppTests', at }, last: at }
  const { calls } = project(on, [PASSED], { stored: { 'ledger./work/App @ feat/ledger': { entries: [inferred], updated: at } } })
  await run($, 'AppTests')
  expect(calls.filter(call => call.args[0] === 'report' && call.args.includes('--passed'))).toEqual([])
})

test('a pass in a scheme that shares the red scheme\'s first part leaves the red red', async ($, on) => {
  project(on, [FAILED, PASSED])
  await callTool($, 'mcp__MobileBuildMCP__test_sim', { scheme: 'Shop · Staging' })
  await callTool($, 'mcp__MobileBuildMCP__test_sim', { scheme: 'Shop · Release' })
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}: red`)
})

test('a stored ledger with an entry that isn\'t one is read without it', async ($, on) => {
  const at = Date.UTC(2026, 9, 30, 11, 0)
  const entry = { test: TEST, red: { scope: 'test_sim', at, message: 'kept' }, failing: 'test_sim', last: at }
  project(on, [PASSED], { stored: { 'ledger./work/App @ feat/ledger': { entries: [null, entry], updated: at } } })
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}: red`)
})

test('a red test a passing run doesn\'t list as passed stays red, though the run selected its class', async ($, on) => {
  // The field case: a test deleted since its red, then a run of its class, whose results don't hold it.
  project(on, [FAILED, { ok: true, detail: '4 passed', passed: [{ test: 'GreetingTests/testBye' }, { test: 'GreetingTests/testWave' }] }])
  await run($, 'AppTests/GreetingTests/testHello')
  await run($, 'AppTests/GreetingTests')
  const text = await ledgerText($)
  expect(text).toContain(`Still red (1):\n- ${TEST}: red`)
  expect(text).not.toContain('Red, then green')
})

test('a red test the run lists as passed turns green, whatever the run selected', async ($, on) => {
  project(on, [FAILED, PASSED])
  await run($, 'AppTests/GreetingTests/testHello')
  await run($, 'OtherTests')
  expect(await ledgerText($)).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST}: red`)
})

test('a pass that skipped other tests turns green the reds it lists as passed', async ($, on) => {
  project(on, [FAILED, PASSED])
  await run($)
  await callTool($, 'mcp__MobileBuildMCP__test_sim', { extraArgs: ['-skip-testing:AppTests/FarewellTests'] })
  expect(await ledgerText($)).toContain('Red, then green, on feat/ledger (1 test)')
})

test('a pass under another scheme leaves a red red, though it lists the test', async ($, on) => {
  project(on, [FAILED, PASSED])
  await run($)
  await callTool($, 'mcp__MobileBuildMCP__test_sim', { scheme: 'Other' })
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}: red`)
})

test('a pass with no list of its passed tests turns nothing green', async ($, on) => {
  project(on, [FAILED, { ok: true, detail: '12 passed' }])
  await run($)
  await run($)
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}: red`)
})

test('a test named with () on one side only is the same test', async ($, on) => {
  project(on, [FAILED, { ok: true, passed: [{ test: `${TEST}()` }] }, { ok: false, failures: [{ title: 'GreetingTests/testWave()', message: 'nope', isTest: true }] }, { ok: true, passed: [{ test: 'GreetingTests/testWave' }] }])
  for (let each = 0; each < 4; each++) await run($)
  expect(await ledgerText($)).toContain('Red, then green, on feat/ledger (2 tests)')
})

const FAILED_IN_TARGET: Partial<Report> = { ok: false, failures: [{ ...FAILED.failures![0]!, target: 'AppTests' }] }

test('a test whose target the report named is green once a pass in that target lists it', async ($, on) => {
  project(on, [FAILED_IN_TARGET, { ok: true, passed: [{ test: TEST, target: 'AppTests' }] }])
  await run($)
  await run($, 'AppTests')
  expect(await ledgerText($)).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST}: red`)
})

test('a test of the same name passing in another target leaves a red whose target the report named red', async ($, on) => {
  project(on, [FAILED_IN_TARGET, { ok: true, passed: [{ test: TEST, target: 'OtherTests' }] }])
  await run($)
  await run($)
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}: red`)
})

test('a test that fails again in another target takes the newest target the report names', async ($, on) => {
  project(on, [FAILED_IN_TARGET, { ok: false, failures: [{ ...FAILED.failures![0]!, target: 'NewTests' }] }, { ok: true, passed: [{ test: TEST, target: 'AppTests' }] }, { ok: true, passed: [{ test: TEST, target: 'NewTests' }] }])
  await run($)
  await run($)
  await run($)
  expect(await ledgerText($)).toContain('Still red (1)')
  await run($)
  expect(await ledgerText($)).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST}: red`)
})

test('a pass of the whole suite on the same tool and scheme turns a selection\'s red green', async ($, on) => {
  project(on, [FAILED, PASSED])
  await run($, 'AppTests')
  await run($)
  expect(await ledgerText($)).toMatch(new RegExp(`- ${TEST}: red .* in test_sim › AppTests: .*; green .* in test_sim$`, 'm'))
})

test('a test that fails again shows its newest message, keeping the date of its first red', async ($, on) => {
  const again: Partial<Report> = { ok: false, failures: [{ title: TEST, message: 'XCTAssertEqual failed: ("Hey") is not equal to ("Hello")', where: 'GreetingTests.swift:9', isTest: true }] }
  const { clock } = project(on, [FAILED, again])
  await run($)
  const firstRed = /red (\w{3} \d+)/.exec(await ledgerText($))?.[1]
  await clock.advance(DAY_MS)
  await run($)
  const text = await ledgerText($)
  expect(text).toContain('("Hey") is not equal to ("Hello")')
  expect(text).not.toContain('("Hi")')
  expect(firstRed).toBeDefined()
  expect(/red (\w{3} \d+)/.exec(text)?.[1]).toBe(firstRed)
})

test('a flaky test that then fails every run reads as failing all its runs', async ($, on) => {
  project(on, [
    { ok: false, repeated: [{ test: TEST, failed: 2, passed: 3, runs: 5, verdict: 'flaky' }] },
    { ok: false, repeated: [{ test: TEST, failed: 5, passed: 0, runs: 5, verdict: 'real' }] },
  ])
  await run($, 'AppTests/GreetingTests/testHello')
  expect(await ledgerText($)).toContain('failed some of its repeated runs')
  await run($, 'AppTests/GreetingTests/testHello')
  const text = await ledgerText($)
  expect(text).toContain('failed all 5 runs')
  expect(text).not.toContain('failed some of its repeated runs')
})

test('a test that fails again after its green is red again, keeping its first red', async ($, on) => {
  const { clock } = project(on, [FAILED, PASSED, FAILED])
  await run($)
  const first = await ledgerText($)
  await clock.advance(60 * 60_000)
  await run($)
  await clock.advance(60 * 60_000)
  await run($)
  const text = await ledgerText($)
  expect(text).toContain('Still red (1)')
  expect(text).not.toContain('Red, then green')
  // The red is the first run's, an hour before either later one.
  expect(text).toBe(first)
})

test('a red test keeps the result bundle of the run it first failed in, for the evidence pack', async ($, on) => {
  const { clock, store } = project(on, [{ ...FAILED, bundle: '/runs/first.xcresult' }, { ...FAILED, bundle: '/runs/second.xcresult' }], { readsStore: true })
  await run($)
  await clock.advance(60 * 60_000)
  await run($)
  const ledger = [...(store?.entries() ?? [])].find(([key]) => key.startsWith('ledger.'))?.[1] as { entries: { test: string; red: { bundle?: string } }[] } | undefined
  expect(ledger?.entries.find(entry => entry.test === TEST)?.red.bundle).toBe('/runs/first.xcresult')
})

test('a compile error never enters the ledger', async ($, on) => {
  project(on, [BUILD_FAILED, PASSED])
  await run($)
  await run($)
  expect(await ledgerText($)).toBe('No test has failed on feat/ledger yet.')
})

test('each branch keeps its own ledger, in the store, across sessions', async ($, on) => {
  let branch = 'feat/ledger'
  project(on, [FAILED], { branch: () => branch })
  await run($)
  branch = 'main'
  expect(await ledgerText($)).toBe('No test has failed on main yet.')
  branch = 'feat/ledger'
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}`)
})

test('a branch\'s ledger no run has written for 30 days is dropped', async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const old = { entries: [{ test: 'Old/testGone', red: { scope: 'test_sim', at: 0, message: 'gone' } }], updated: Date.UTC(2026, 8, 1) }
  const fresh = { entries: [{ test: 'New/testKept', red: { scope: 'test_sim', at: 0, message: 'kept' } }], updated: Date.UTC(2026, 9, 29) }
  let branch = 'feat/ledger'
  project(on, [FAILED], { branch: () => branch, stored: { 'ledger./work/App @ old': old, 'ledger./work/App @ fresh': fresh } })
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  // Writing this branch's ledger drops the ones no run has written for 30 days.
  await run($)
  branch = 'old'
  expect(await ledgerText($)).toBe('No test has failed on old yet.')
  branch = 'fresh'
  expect(await ledgerText($)).toContain('New/testKept')
})

/** Each ask reads which branch is checked out (docs/findings.md, *The branch a run is on*). */
test('a branch switched in Bash, or outside the session, shows at the next ask', async ($, on) => {
  let branch = 'feat/ledger'
  project(on, [FAILED], { branch: () => branch })
  await run($)
  expect(await ledgerText($)).toContain(TEST)
  branch = 'main'
  expect(await ledgerText($)).toBe('No test has failed on main yet.')
  branch = 'feat/ledger'
  expect(await ledgerText($)).toContain(TEST)
})

test('a cleared or resumed conversation reads the branch it is on', async ($, on) => {
  let branch = 'feat/ledger'
  project(on, [FAILED], { branch: () => branch })
  await run($)
  expect(await ledgerText($)).toContain(TEST)
  for (const reason of ['clear', 'resume'] as const) {
    branch = branch === 'main' ? 'feat/ledger' : 'main'
    await $.session.end({ reason, sessionId: 'before', resume: { id: 'before' } })
    const shown = await ledgerText($)
    if (branch === 'main') expect(shown).toBe('No test has failed on main yet.')
    else expect(shown).toContain(`Still red (1):\n- ${TEST}: red `)
  }
})

test('Claude reads the ledger through a tool registered behind ToolSearch, and /xcrew ledger shows the same text', async ($, on) => {
  const { registered } = project(on, [FAILED])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  expect(registered).toContainEqual({ name: 'ledger', isDeferred: undefined })
  await run($)
  const shown = await runCommand($, 'xcrew', 'ledger')
  expect(shown.text).toBe(`\n${await ledgerText($)}`)
  expect(shown.text).toContain(TEST)
})

test('when the CLI can\'t name the branch, the run goes on and the ledger says it can\'t be read', async ($, on) => {
  project(on, [FAILED], { branch: () => new Error('timed out') })
  const ran = await run($)
  expect(ran.deny).toBeUndefined()
  expect(ran.text).toBe('the server\'s result')
  expect(await ledgerText($)).toBe("The ledger couldn't be read: xcrew's CLI didn't say which branch is checked out. Run `/xcrew doctor`.")
})


test('two days later the times say which day, whatever the time zone', async ($, on) => {
  const { clock } = project(on, [FAILED, PASSED])
  await run($)
  await clock.advance(2 * DAY_MS)
  await run($)
  const [, redDay, greenDay] = /red (\w{3} \d+) \d\d:\d\d .*; green (\w{3} \d+) \d\d:\d\d/.exec(await ledgerText($)) ?? []
  expect(redDay).toBeDefined()
  expect(greenDay).not.toBe(redDay)
})

test('a run whose report the CLI couldn\'t read is no evidence: it turns nothing green', async ($, on) => {
  let fails = false
  project(on, [FAILED, PASSED], { reportFails: () => fails })
  await run($)
  fails = true
  await run($)
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}`)
})

test('an Xcode MCP run of some tests turns a red green when its results list it, and not when they don\'t', async ($, on) => {
  project(on, [FAILED, PASSED_OTHERS, PASSED])
  await callTool($, 'mcp__xcode__RunSomeTests')
  await callTool($, 'mcp__xcode__RunSomeTests')
  expect(await ledgerText($)).toContain('Still red (1)')
  await callTool($, 'mcp__xcode__RunSomeTests')
  expect(await ledgerText($)).toContain('Red, then green')
})

test('a test that fails again elsewhere is green only once that scope passes it', async ($, on) => {
  project(on, [FAILED, PASSED, FAILED, PASSED])
  await run($, 'AppTests')
  await run($, 'AppTests')
  await callTool($, 'mcp__MobileBuildMCP__test_sim', { scheme: 'Other' })
  // The first scope passes again; the test still fails in the other one.
  await run($, 'AppTests')
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST}: red`)
})

test('a failing run turns green the reds it ran without failing them', async ($, on) => {
  const OTHER = 'GreetingTests/testBye'
  const both: Partial<Report> = { ok: false, failures: [FAILED.failures?.[0] ?? { title: '', message: '' }, { title: OTHER, message: 'nope', isTest: true }] }
  project(on, [both, { ok: false, failures: [{ title: OTHER, message: 'still nope', isTest: true }], passed: [{ test: TEST }] }])
  await run($)
  await run($)
  const text = await ledgerText($)
  expect(text).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST}`)
  expect(text).toContain(`Still red (1):\n- ${OTHER}`)
})

test('two runs ending together each keep their entries', async ($, on) => {
  project(on, [FAILED, { ok: false, failures: [{ title: 'Other/testOther', message: 'nope', isTest: true }] }])
  await Promise.all([run($, 'AppTests'), run($, 'OtherTests')])
  const text = await ledgerText($)
  expect(text).toContain(TEST)
  expect(text).toContain('Other/testOther')
})

test('a test no run has written for 30 days leaves the ledger, while the branch keeps it', async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const { clock } = project(on, [FAILED, { ok: false, failures: [{ title: 'Other/testOther', message: 'nope', isTest: true }] }])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await run($, 'AppTests')
  await clock.advance(31 * DAY_MS)
  await run($, 'OtherTests')
  const text = await ledgerText($)
  expect(text).not.toContain(TEST)
  expect(text).toContain('Other/testOther')
})

// MARK: Flaky or real

const REPEATED = ['-only-testing:AppTests/GreetingTests/testHello', '-test-iterations', '5', '-test-repetition-relaunch-enabled', 'YES']
const repeat = (tool: Engine) => callTool(tool, 'mcp__MobileBuildMCP__test_sim', { extraArgs: REPEATED })
const MIXED: Partial<Report> = { ...FAILED, repeated: [{ test: TEST, failed: 2, passed: 3, runs: 5, verdict: 'flaky' }] }
const CLEAN: Partial<Report> = { ok: true, repeated: [{ test: TEST, failed: 0, passed: 5, runs: 5, verdict: 'passed' }], passed: [{ test: TEST }] }
const REAL: Partial<Report> = { ...FAILED, repeated: [{ test: TEST, failed: 5, passed: 0, runs: 5, verdict: 'real' }] }
const SKIPPED: Partial<Report> = { ok: true, repeated: [{ test: TEST, failed: 0, passed: 0, runs: 5, verdict: 'none' }] }

/** `xcrew flaky`'s marks: 2 of 5 failed, so 9 passes in a row are needed (`FlakyMark.needed`). */
const MARKED = (passes: number, settled = false) => [{ test: TEST, failed: 2, runs: 5, passes, needed: 9, settled }]

test('a flaky test stays red, marked flaky, and a later pass of one run doesn\'t green it', async ($, on) => {
  project(on, [FAILED, MIXED, PASSED], { flaky: [MARKED(0)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await run($, 'AppTests/GreetingTests/testHello')
  const text = await ledgerText($)
  expect(text).toContain(`Still red (1):\n- ${TEST} (flaky: failed 2 of 5 runs; passed 0 of the 9 needed in repeated runs since)`)
  expect(text).not.toContain('Red, then green')
})

test('a flaky test that passes every run of a repeated run stays red until it has the passes needed', async ($, on) => {
  project(on, [FAILED, MIXED, CLEAN, CLEAN], { flaky: [MARKED(0), MARKED(5), MARKED(10, true)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST} (flaky: failed 2 of 5 runs; passed 5 of the 9 needed in repeated runs since)`)
  await repeat($)
  expect(await ledgerText($)).toContain(`Red, then green, on feat/ledger (1 test):\n- ${TEST} (flaky: failed 2 of 5 runs; passed 10 in a row in repeated runs since, of 9 needed)`)
})

test('the mod sends the CLI the marks it keeps and the run\'s repeated tests', async ($, on) => {
  const { calls } = project(on, [FAILED, MIXED, CLEAN], { flaky: [MARKED(0), MARKED(5)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  // Reading the ledger waits for the writes the runs queued.
  await ledgerText($)
  const sent = calls.filter(call => call.args[0] === 'flaky').map(call => JSON.parse(call.stdin ?? 'null'))
  expect(sent).toEqual([
    { marks: [], repeated: MIXED.repeated },
    { marks: [{ test: TEST, failed: 2, runs: 5, passes: 0 }], repeated: CLEAN.repeated },
  ])
})

/**
 * The CLI's marks as the stand-in works them out: each clean repeated run adds its 5 passes to the mark it's sent, the
 * first run marks the test, and 6 passes settle it.
 */
const addsPasses = (stdin: string | undefined) => {
  const sent = JSON.parse(stdin ?? '{}') as { marks: { passes: number }[] }
  const passes = (sent.marks[0]?.passes ?? -5) + 5
  return MARKED(passes, passes >= 6)
}

test('two repeated runs ending together each count their passes', async ($, on) => {
  project(on, [FAILED, MIXED, CLEAN, CLEAN], { flaky: addsPasses })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await Promise.all([repeat($), repeat($)])
  expect(await ledgerText($)).toContain(`${TEST} (flaky: failed 2 of 5 runs; passed 10 in a row in repeated runs since, of 9 needed)`)
})

test('a plain run that fails a flaky test starts its passes over, and asks the CLI nothing', async ($, on) => {
  const { calls } = project(on, [FAILED, MIXED, CLEAN, FAILED], { flaky: [MARKED(0), MARKED(5)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  await run($, 'AppTests/GreetingTests/testHello')
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST} (flaky: failed 2 of 5 runs; passed 0 of the 9 needed in repeated runs since)`)
  expect(calls.filter(call => call.args[0] === 'flaky')).toHaveLength(2)
})

test('a flaky test turned green by its passes goes red again on a plain failure, its passes started over', async ($, on) => {
  project(on, [FAILED, MIXED, CLEAN, CLEAN, FAILED], { flaky: [MARKED(0), MARKED(5), MARKED(10, true)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  await repeat($)
  await run($, 'AppTests/GreetingTests/testHello')
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST} (flaky: failed 2 of 5 runs; passed 0 of the 9 needed in repeated runs since)`)
})

test('a repeated run whose verdicts leave out a flaky test it failed starts that test\'s passes over', async ($, on) => {
  const leftOut: Partial<Report> = { ...FAILED, repeated: [{ test: 'Other/testOther', failed: 0, passed: 5, runs: 5, verdict: 'passed' }] }
  project(on, [FAILED, MIXED, CLEAN, leftOut], { flaky: [MARKED(0), MARKED(5), []] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  await repeat($)
  expect(await ledgerText($)).toContain(`- ${TEST} (flaky: failed 2 of 5 runs; passed 0 of the 9 needed in repeated runs since)`)
})

test('when the CLI can\'t work out the marks, a flaky run still marks its test, and no repeated run greens it', async ($, on) => {
  project(on, [FAILED, MIXED, CLEAN])
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST} (flaky: failed 2 of 5 runs)`)
})

test('a flaky test that later fails every run is no longer marked flaky', async ($, on) => {
  project(on, [FAILED, MIXED, REAL], { flaky: [MARKED(0), []] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  const text = await ledgerText($)
  expect(text).toContain(`Still red (1):\n- ${TEST}: red`)
  expect(text).not.toContain('flaky')
})

test('a mixed result is flaky even when the failures leave the test out', async ($, on) => {
  project(on, [FAILED, { ok: true, repeated: [{ test: TEST, failed: 2, passed: 3, runs: 5, verdict: 'flaky' }] }], { flaky: [MARKED(0)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST} (flaky: failed 2 of 5 runs; passed 0 of the 9 needed in repeated runs since)`)
})

test('a test that failed every repeated run, with no failure of its own listed, reads as the verdict says', async ($, on) => {
  project(on, [{ ok: false, repeated: [{ test: TEST, failed: 5, passed: 0, runs: 5, verdict: 'real' }] }])
  await repeat($)
  const text = await ledgerText($)
  expect(text).toContain(`Still red (1):\n- ${TEST}: red`)
  expect(text).toMatch(/: failed all 5 runs$/m)
  expect(text).not.toContain('failed some of its repeated runs')
})

test('a flaky test\'s counts are said once, in its label, as each run updates them', async ($, on) => {
  const folded = [{ test: TEST, failed: 5, runs: 10, passes: 0, needed: 5, settled: false }]
  project(on, [{ ok: false, repeated: [{ test: TEST, failed: 2, passed: 3, runs: 5, verdict: 'flaky' }] }, { ok: false, repeated: [{ test: TEST, failed: 3, passed: 2, runs: 5, verdict: 'flaky' }] }], { flaky: [MARKED(0), folded] })
  await repeat($)
  await repeat($)
  const text = await ledgerText($)
  expect(text).toContain(`- ${TEST} (flaky: failed 5 of 10 runs; passed 0 of the 5 needed in repeated runs since): red`)
  expect(text).not.toContain('2 of 5')
})

test('runs that gave no verdict clear nothing', async ($, on) => {
  project(on, [FAILED, MIXED, SKIPPED], { flaky: [MARKED(0), MARKED(0)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  expect(await ledgerText($)).toContain(`Still red (1):\n- ${TEST} (flaky`)
})

// MARK: /xcrew flaky

const OTHER = 'GreetingTests/testWave'
const OTHER_FLAKY: Partial<Report> = {
  ok: false,
  failures: [{ title: OTHER, message: 'XCTAssertTrue failed', where: 'GreetingTests.swift:20', isTest: true }],
  repeated: [{ test: OTHER, failed: 1, passed: 4, runs: 5, verdict: 'flaky' }],
}
const repeatOther = (tool: Engine) =>
  callTool(tool, 'mcp__MobileBuildMCP__test_sim', { extraArgs: ['-only-testing:AppTests/GreetingTests/testWave', '-test-iterations', '5', '-test-repetition-relaunch-enabled', 'YES'] })

test('/xcrew flaky lists the tests marked flaky on this branch, and no other red test', async ($, on) => {
  project(on, [{ ...FAILED, failures: [{ ...FAILED.failures![0]!, title: OTHER }] }, FAILED, MIXED], { flaky: [MARKED(0)] })
  await run($, 'AppTests/GreetingTests/testWave')
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  expect((await runCommand($, 'xcrew', 'flaky')).text).toBe(`\nFlaky on feat/ledger (1 test):\n- ${TEST}: failed 2 of 5 runs, in test_sim › AppTests/GreetingTests/testHello; passed 0 of the 9 needed in repeated runs since\nPasses needed: how many passes in a row, in repeated runs, the ledger takes to call a flaky test fixed.`)
})

test('/xcrew flaky names the repeated run that found it flaky, not a later plain run that failed it', async ($, on) => {
  project(on, [MIXED, FAILED])
  await repeat($)
  await run($)
  expect((await runCommand($, 'xcrew', 'flaky')).text).toBe(`\nFlaky on feat/ledger (1 test):\n- ${TEST}: failed 2 of 5 runs, in test_sim › AppTests/GreetingTests/testHello`)
})

test('/xcrew flaky lists the test found flaky last first, whatever touched the others since', async ($, on) => {
  const { clock } = project(on, [OTHER_FLAKY, MIXED, { ...FAILED, failures: [{ ...FAILED.failures![0]!, title: OTHER }] }], { flaky: [[{ test: OTHER, failed: 1, runs: 5, passes: 0, needed: 20, settled: false }], MARKED(0)] })
  await repeatOther($)
  await clock.advance(60_000)
  await repeat($)
  await clock.advance(60_000)
  await run($)
  expect((await runCommand($, 'xcrew', 'flaky')).text).toBe(
    `\nFlaky on feat/ledger (2 tests):\n- ${TEST}: failed 2 of 5 runs, in test_sim › AppTests/GreetingTests/testHello; passed 0 of the 9 needed in repeated runs since\n- ${OTHER}: failed 1 of 5 runs, in test_sim › AppTests/GreetingTests/testWave; passed 0 of the 20 needed in repeated runs since\nPasses needed: how many passes in a row, in repeated runs, the ledger takes to call a flaky test fixed.`,
  )
})

test('/xcrew flaky says when a flaky test has since passed the runs needed', async ($, on) => {
  project(on, [FAILED, MIXED, CLEAN], { flaky: [MARKED(0), MARKED(10, true)] })
  await run($, 'AppTests/GreetingTests/testHello')
  await repeat($)
  await repeat($)
  expect((await runCommand($, 'xcrew', 'flaky')).text).toBe(
    `\nFlaky on feat/ledger (1 test):\n- ${TEST}: failed 2 of 5 runs, in test_sim › AppTests/GreetingTests/testHello; passed 10 in a row in repeated runs since, of 9 needed, the last in test_sim › AppTests/GreetingTests/testHello\nPasses needed: how many passes in a row, in repeated runs, the ledger takes to call a flaky test fixed.`,
  )
})

test('/xcrew flaky with none marked says so, and without a branch says why', async ($, on) => {
  let branch: string | Error = 'feat/ledger'
  project(on, [FAILED], { branch: () => branch })
  await run($, 'AppTests/GreetingTests/testHello')
  expect((await runCommand($, 'xcrew', 'flaky')).text).toBe('No test is marked flaky on feat/ledger.')
  branch = new Error('timed out')
  // The read that failed is said after it.
  expect(String((await runCommand($, 'xcrew', 'flaky')).text)).toMatch(/^\nThe ledger couldn't be read: xcrew's CLI didn't say which branch is checked out\. Run `\/xcrew doctor`\.\nxcrew project --branch couldn't run: ./)
})

test('a red is kept with its whole message, and shown by its first line', async ($, on) => {
  const message = `XCTAssertEqual failed: ${'a long expected value '.repeat(10)}\nwith a second line`
  const { store } = project(on, [{ ok: false, failures: [{ title: TEST, message, where: 'GreetingTests.swift:9', isTest: true }] }], { readsStore: true })
  await run($)
  const ledger = [...(store?.entries() ?? [])].find(([key]) => key.startsWith('ledger.'))?.[1] as { entries: { test: string; red: { message?: string } }[] } | undefined
  expect(ledger?.entries.find(entry => entry.test === TEST)?.red.message).toBe(message)
  const text = await ledgerText($)
  expect(text).not.toContain('with a second line')
  expect(text).toContain('XCTAssertEqual failed: a long expected value')
})

/**
 * Twelve tests red, then green, in one run of six suites, as a field ledger held them (xcrew 0.16.0): the scope they
 * share is named once, not in each entry's red and green, which made one call 10.7 KB.
 */
test('a scope its entries share is named once', () => {
  const scope = `test_sim · Module › ${['A', 'B', 'C', 'D', 'E', 'F'].map(name => `ModuleTests/${name}ViewModelTests`).join(', ')}`
  const at = Date.UTC(2026, 10, 3, 10, 5)
  const entries = Array.from({ length: 12 }, (_, index) => ({ test: `AViewModelTests/test_case${index}`, red: { scope, at, message: 'XCTAssertEqual failed: ("nil") is not equal to ("Optional(1)")' }, failing: scope, green: { scope, at: at + 180_000 }, last: at + 180_000 }))
  const text = ledgerTextOf({ entries, updated: at + 180_000 }, { root: '/work/App', branch: 'feat/module' })
  expect(text.split(scope).length - 1).toBe(1)
  expect(text).toContain(`Red, then green, on feat/module (12 tests):\n- 12 tests red, then green, in ${scope}:\n`)
  for (let index = 0; index < 12; index++) {
    expect(text).toMatch(new RegExp(`^  - AViewModelTests/test_case${index}: red \\w{3} \\d+ \\d\\d:\\d\\d: XCTAssertEqual failed: \\("nil"\\) is not equal to \\("Optional\\(1\\)"\\); green \\w{3} \\d+ \\d\\d:\\d\\d$`, 'm'))
  }
})

/** A failure's first line is shown whole, however long: nothing measured backs a cut, and the store keeps the rest. */
test('a red\'s long first line is listed whole, without the lines below it', async ($, on) => {
  const at = Date.UTC(2026, 9, 30, 11, 0)
  const first = `XCTAssertEqual failed: (${'"a", '.repeat(25)}"z") is not equal to ("b")`
  const entry = { test: TEST, red: { scope: 'test_sim', at, message: `${first}\nsecond line` }, failing: 'test_sim', last: at }
  project(on, [PASSED], { stored: { 'ledger./work/App @ feat/ledger': { entries: [entry], updated: at } } })
  const text = await ledgerText($)
  expect(first.length).toBeGreaterThan(140)
  expect(text).toContain(`: ${first}`)
  expect(text).not.toContain('second line')
})

/** Until the setting is read nothing is stale: pruning on a guess could drop a ledger the setting keeps. */
test('a ledger write before the setting is read drops no other ledger', async ($, on) => {
  let answer: () => void = () => {}
  const read = new Promise<void>(resolve => { answer = resolve })
  on('settings.read', async () => {
    await read
    return { value: {} }
  })
  const old = { entries: [{ test: 'Old/testKept', red: { scope: 'test_sim', at: 0, message: 'kept' } }], updated: Date.UTC(2026, 8, 1) }
  let branch = 'feat/ledger'
  project(on, [FAILED], { branch: () => branch, stored: { 'ledger./work/App @ old': old } })
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await run($)
  branch = 'old'
  expect(await ledgerText($)).toContain('Old/testKept')
  answer()
})
