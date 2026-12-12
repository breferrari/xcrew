import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On, ToolCallResult } from 'claude-code'
import type { Report } from './cli'
import { callTool, stubCli } from './testing'

/** What `xcrew affected` answers here: 1 of the suite's 3 test targets. */
const NARROWS = { base: 'origin/main', changed: ['Core/Store.swift'], selections: ['CoreTests'], runAll: null, suite: 3 }

/**
 * A project whose every test run takes `durationMs`, by the server's own count, and passes 40 tests, unless `report`
 * says how it ended; `affected` answers as given. Gives the clock, and how many times `affected` had been asked as each
 * call reached the server.
 */
function project(on: On, durationMs: number, report: Partial<Report> = { ok: true, tests: 40 }, affected: () => unknown = () => NARROWS) {
  const clock = mock.clock(on, { now: Date.UTC(2026, 9, 30, 12, 0) })
  mock.store(on, {})
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.notify', () => ({ value: { isSent: true, channel: 'terminal_bell' } }))
  const calls = stubCli(on, { reports: [{ ...report, durationMs }], affected })
  const askedAtCall: number[] = []
  on('tool.call', () => {
    askedAtCall.push(calls.filter(call => call.args[0] === 'affected').length)
    return { result: {}, text: "the server's result" }
  })
  return { clock, askedAtCall, asked: () => calls.filter(call => call.args[0] === 'affected').length }
}

const MINUTE = 60_000
const loopNote = (result: ToolCallResult) => (result.context ?? []).find(line => line.includes('full run'))

/** Runs `count` full suites, `every` apart, and gives each run's loop note. */
async function fullRuns($: Engine, clock: ReturnType<typeof mock.clock>, count: number, every: number, tool = 'mcp__MobileBuildMCP__test_sim', args: Record<string, unknown> = {}) {
  const notes: (string | undefined)[] = []
  for (let index = 0; index < count; index += 1) {
    if (index > 0) await clock.advance(every)
    notes.push(loopNote(await callTool($, tool, args)))
  }
  return notes
}

test('the second full run of a scope names the affected tool, with how many of the suite its changes reach', async ($, on) => {
  const { clock } = project(on, 70_000)
  const notes = await fullRuns($, clock, 2, 10 * MINUTE)
  expect(notes[0]).toBeUndefined()
  expect(notes[1]).toBe(
    "xcrew: that's the second full run of `test_sim` this session, and this branch's changes can break 1 of the suite's 3 test targets. The `affected` tool (search for it) can narrow the next one to them, with the `-only-testing:` arguments that run them.",
  )
})

/** A full run takes minutes and the read about 64 ms, so asked at the start, the answer is in before the result. */
test('affected is asked as the second full run starts, and not for the first', async ($, on) => {
  const { clock, askedAtCall } = project(on, 70_000)
  await fullRuns($, clock, 2, 10 * MINUTE)
  expect(askedAtCall).toEqual([0, 1])
})

test('it is said once a session: a third full run, or a sixth, says nothing more', async ($, on) => {
  const { clock, asked } = project(on, 70_000)
  const notes = await fullRuns($, clock, 6, 5 * MINUTE)
  expect(notes.map(note => note !== undefined)).toEqual([false, true, false, false, false, false])
  expect(asked()).toBe(1)
})

test('however short the suite, or far apart the runs, the second full run is the one', async ($, on) => {
  const { clock } = project(on, 20_000)
  expect((await fullRuns($, clock, 2, 120 * MINUTE)).map(note => note !== undefined)).toEqual([false, true])
})

test('an answer that selects the whole suite, none, or nothing narrower, or that fails, says nothing', async ($, on) => {
  const answers: unknown[] = [{ ...NARROWS, selections: ['AppTests', 'CoreTests', 'FeatureTests'] }, { ...NARROWS, selections: [] }, { selections: null, runAll: 'no target owns README.md' }, new Error('spawn ENOENT')]
  const { clock } = project(on, 70_000, { ok: true, tests: 40 }, () => answers.shift())
  const scopes = ['A', 'B', 'C', 'D']
  for (const scheme of scopes) {
    expect(await fullRuns($, clock, 2, 5 * MINUTE, 'mcp__MobileBuildMCP__test_sim', { scheme })).toEqual([undefined, undefined])
  }
})

test('an answer not back when the run ends rides on the next result, unwaited for', async ($, on) => {
  let answer: (value: unknown) => void = () => {}
  const held = new Promise(resolve => { answer = resolve })
  const { clock } = project(on, 70_000, { ok: true, tests: 40 }, () => held)
  const notes = await fullRuns($, clock, 2, 5 * MINUTE)
  expect(notes).toEqual([undefined, undefined])
  answer(NARROWS)
  await held
  await clock.advance(MINUTE)
  expect(loopNote(await callTool($, 'mcp__MobileBuildMCP__build_sim', {}))).toContain("that's the second full run of `test_sim` this session")
})

test('two scopes whose answers come late each get their note on a later result', async ($, on) => {
  const answers: ((value: unknown) => void)[] = []
  const held: Promise<unknown>[] = []
  const { clock } = project(on, 70_000, { ok: true, tests: 40 }, () => {
    const answer = new Promise(resolve => answers.push(resolve))
    held.push(answer)
    return answer
  })
  for (const scheme of ['A', 'B']) expect(await fullRuns($, clock, 2, 5 * MINUTE, 'mcp__MobileBuildMCP__test_sim', { scheme })).toEqual([undefined, undefined])
  for (const answer of answers) answer(NARROWS)
  await Promise.all(held)
  await clock.advance(MINUTE)
  const said = ((await callTool($, 'mcp__MobileBuildMCP__build_sim', {})).context ?? []).flatMap(note => note.split('\n')).filter(line => line.includes('full run'))
  expect(said.map(line => line.slice(0, 50))).toEqual(["xcrew: that's the second full run of `test_sim · A", "xcrew: that's the second full run of `test_sim · B"])
})

test('a selection, a repeat or a run that skips tests is not a full run', async ($, on) => {
  const { clock, asked } = project(on, 70_000)
  const kinds = [{ extraArgs: ['-only-testing:AppTests'] }, { extraArgs: ['-only-testing:AppTests/GreetingTests/testHello', '-test-iterations', '5', '-test-repetition-relaunch-enabled', 'YES'] }, { extraArgs: ['-skip-testing:AppTests/SlowTests'] }]
  for (const args of kinds) {
    expect(await fullRuns($, clock, 2, 5 * MINUTE, 'mcp__MobileBuildMCP__test_sim', args)).toEqual([undefined, undefined])
  }
  expect(asked()).toBe(0)
})

test('the whole scheme repeated, or narrowed or retried by another flag, is not a full run either', async ($, on) => {
  const { clock } = project(on, 70_000)
  const kinds = [['-test-iterations', '5'], ['-only-test-configuration', 'Fast'], ['-skip-test-configuration', 'Slow'], ['-testPlan', 'Smoke'], ['-retry-tests-on-failure'], ['-run-tests-until-failure']]
  for (const extraArgs of kinds) {
    expect(await fullRuns($, clock, 2, 5 * MINUTE, 'mcp__MobileBuildMCP__test_sim', { extraArgs })).toEqual([undefined, undefined])
  }
})

test('a run that ran no test, its build failing, does not count', async ($, on) => {
  const { clock } = project(on, 70_000, { ok: false, failures: [{ title: 'Greeting.swift:4', message: 'cannot find greet in scope', isTest: false }] })
  expect(await fullRuns($, clock, 3, 5 * MINUTE)).toEqual([undefined, undefined, undefined])
})

test('the Xcode MCP\'s full run counts too, and its note names the affected tool alone', async ($, on) => {
  const { clock } = project(on, 70_000)
  const notes = await fullRuns($, clock, 2, 10 * MINUTE, 'mcp__xcode__RunAllTests')
  expect(notes[1]).toContain('The `affected` tool (search for it) names them.')
  expect(notes[1]).not.toContain('can narrow')
  expect(notes[1]).not.toContain('-only-testing:')
})
