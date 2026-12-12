import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On } from 'claude-code'
import type { Report } from './cli'
import { failedKey, historyKey, keptDaysOf, scopeKey, storedScopes, testsKey, updatedKey, xcodeKey } from './timing'
import { callTool, mapStore, runCommand, stubCli } from './testing'

const NOW = Date.UTC(2026, 9, 30, 12, 0)
const DAY = 24 * 60 * 60_000

/**
 * A session whose project's root is `root`, as `xcrew project --branch` answers, its MobileBuildMCP profile building
 * `scheme` (none: no scheme to build), each build taking the next of `took`, its outcome the next of `reports`.
 */
function session(
  on: On,
  { root = '/work/App', scheme, took = [], reports = [{ ok: true }], stored = {}, rootFails = 0, cwd = root, profiles = {}, xcode, xcodeServerAfter = 0, xcodeHeld, selections = [], outputs = {}, logScheme, gone, overlapped, sawEnv }: {
    root?: string; scheme?: string; took?: number[]; reports?: Partial<Report>[]; stored?: Record<string, unknown>; rootFails?: number; cwd?: string
    /** What `xcrew gone` answers for the folders it's asked about; no answer when undefined. */
    gone?: (folders: readonly string[]) => unknown
    /** What `xcrew runs --overlapped` answers. */
    overlapped?: (args: readonly string[]) => unknown
    /** Told each CLI call's arguments and environment. */
    sawEnv?: (args: readonly string[], env: Readonly<Record<string, string>>) => void
    /** The scheme the run's log names once `xcrew phase` finds it; no log when undefined. */
    logScheme?: string
    /** Each profile's scheme, as `--profiles --profile <name>` answers it. */
    profiles?: Record<string, string>
    /** What `--xcode` answers when Xcode hosts MobileBuildMCP's server: the selection at its start. */
    xcode?: { activeProfile: string; scheme: string; follows: boolean }
    /** How many `--xcode` asks find no server before one is found; what holds each answer back until it resolves. */
    xcodeServerAfter?: number
    xcodeHeld?: Promise<void>
    /** What each `--xcuserstate` read answers in turn, the last one again after. */
    selections?: string[]
    /** What a tool answers, by its name. */
    outputs?: Record<string, string>
  } = {},
) {
  const clock = mock.clock(on, { now: NOW })
  const store = mapStore(on, stored)
  const toasts: string[] = []
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('tool.register', (_, e) => ({ value: { tool: `mcp__xcrew__${e.name}` } }))
  on('session.surfaces', () => ({ value: ['vscode'] }))
  on('session.cwd', () => ({ value: cwd }))
  on('ui.toast', (_, e) => {
    toasts.push(e.text)
    return { value: undefined }
  })
  on('ui.status', () => ({ value: undefined }))
  on('ui.notify', () => ({ value: { isSent: true, channel: 'terminal_bell' } }))
  const cli = stubCli(on, {
    // The first `rootFails` reads of the root get no answer naming one, as a CLI still building answers.
    project: async args => {
      if (args.includes('--xcode') && xcodeHeld) await xcodeHeld
      const server = !args.includes('--xcode') || xcodeServerAfter-- <= 0
      const profile = args.includes('--profile') ? profiles[args[args.indexOf('--profile') + 1] ?? ''] : scheme
      const selected = args.includes('--xcuserstate') ? (selections.length > 1 ? selections.shift() : selections[0]) : undefined
      return {
        isGenerated: false,
        ...(args.includes('--branch') && rootFails-- <= 0 ? { root, branch: 'main' } : {}),
        ...(args.includes('--profiles') && profile ? { scheme: profile } : {}),
        ...(args.includes('--xcode') && server ? { xcodeHostsServer: xcode !== undefined } : {}),
        ...(args.includes('--xcode') && server && xcode ? { activeProfile: xcode.activeProfile, xcodeState: '/work/App/App.xcworkspace/xcuserdata/someone.xcuserdatad/UserInterfaceState.xcuserstate', xcodeScheme: xcode.scheme, followsXcode: xcode.follows } : {}),
        ...(selected ? { xcodeScheme: selected } : {}),
      }
    },
    reports,
    phase: () => (logScheme === undefined ? {} : { log: '/logs/test_sim_1.log', scheme: logScheme }),
    ...(gone ? { gone } : {}),
    ...(overlapped ? { overlapped } : {}),
    ...(sawEnv ? { sawEnv } : {}),
  })
  on('tool.call', async (_, e) => {
    const output = outputs[e.tool.split('__').pop() ?? '']
    if (output !== undefined) return { result: {}, text: output }
    await clock.advance(took.shift() ?? 0)
    return { result: {}, text: 'done' }
  })
  return { clock, store, toasts, cli }
}

async function start($: Engine, clock: { settle: () => Promise<void> }, root = '/work/App') {
  await $.session.start({ cwd: root, surface: 'terminal', isInteractive: true })
  await clock.settle()
}

/** Two checkouts with a scheme of one name measure their runs apart: each is its own repository's. */
test("another repository's runs of the same scheme are no usual time here", async ($, on) => {
  const stored = { [historyKey(scopeKey('/work/Other', 'BuildProject'))]: [600_000], [updatedKey(scopeKey('/work/Other', 'BuildProject'))]: NOW }
  const { toasts, clock } = session(on, { took: [60_000], stored })
  await start($, clock)
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect(toasts.at(-1)).toBe('✓ BuildProject · 1:00')
})

/** A failed run ends early: its time is kept apart and never taken as the usual one. */
test("a failed run's time is kept apart from the usual time", async ($, on) => {
  const { toasts, clock, store } = session(on, { took: [60_000, 5_000, 80_000], reports: [{ ok: true }, { ok: false }, { ok: true }] })
  await start($, clock)
  for (let run = 0; run < 3; run += 1) {
    await callTool($, 'mcp__xcode__BuildProject')
    await clock.settle()
  }
  expect(toasts.at(-1)).toBe('✓ BuildProject · 1:20 (usual 1:00)')
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toEqual([60_000, 80_000])
  expect(store.get(failedKey(scopeKey('/work/App', 'BuildProject')))).toEqual([5_000])
  expect((await runCommand($, 'xcrew', 'history')).text).toContain('1 failed run, 0:05')
})

/** A run that overlapped another checkout's run took longer for it: it says nothing of a run on its own. */
test("a run that overlapped another checkout's run is kept out of the usual time", async ($, on) => {
  const overlaps = [[], ['feature'], ['feature'], []]
  const { clock, store } = session(on, { took: [60_000, 90_000, 5_000, 70_000], reports: [{ ok: true }, { ok: true }, { ok: false }, { ok: true }], overlapped: () => overlaps.shift() ?? [] })
  await start($, clock)
  for (let run = 0; run < 4; run += 1) {
    await callTool($, 'mcp__xcode__BuildProject')
    await clock.settle()
  }
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toEqual([60_000, 70_000])
  expect(store.get(failedKey(scopeKey('/work/App', 'BuildProject')))).toEqual([])
})

/** Overlap decides only what's stored, so the result doesn't wait on it: it's asked once the result is back. */
test('the result is returned before the overlap check answers', async ($, on) => {
  let answer: (worktrees: string[]) => void = () => {}
  const held = new Promise<string[]>(resolve => { answer = resolve })
  const { clock, store } = session(on, { took: [60_000], overlapped: () => held })
  await start($, clock)
  await callTool($, 'mcp__xcode__BuildProject')
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toBeUndefined()
  answer([])
  await clock.settle()
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toEqual([60_000])
})

/** Runs that end while an earlier one's overlap check is still out each keep their time, whichever answer comes first. */
test("a run's time isn't lost to another that ends before its overlap check answers", async ($, on) => {
  let answerFirst: (worktrees: string[]) => void = () => {}
  const first = new Promise<string[]>(resolve => { answerFirst = resolve })
  const answers: (Promise<string[]> | string[])[] = [first, []]
  const { clock, store } = session(on, { took: [60_000, 70_000], overlapped: () => answers.shift() ?? [] })
  await start($, clock)
  await callTool($, 'mcp__xcode__BuildProject')
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  answerFirst([])
  await clock.settle()
  expect([...(store.get(historyKey(scopeKey('/work/App', 'BuildProject'))) as number[])].sort()).toEqual([60_000, 70_000])
})

/** A CLI that can't say whether the run overlapped another stores its time, as before the check. */
test("a run's time is stored when the overlap check can't answer", async ($, on) => {
  const { clock, store } = session(on, { took: [60_000], overlapped: () => new Error('timed out') })
  await start($, clock)
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toEqual([60_000])
})

/** The overlap check is asked for the run's own time, from its start for as long as it took; the report isn't. */
test("overlap is asked for the run's own time", async ($, on) => {
  const { clock, cli } = session(on, { took: [60_000] })
  await start($, clock)
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect(cli.filter(call => call.args[0] === 'report').map(call => call.args.includes('--since'))).toEqual([false])
  expect(cli.filter(call => call.args[0] === 'runs' && call.args.includes('--overlapped')).map(call => call.args)).toEqual([['runs', '--overlapped', '--since', String(NOW), '--until', String(NOW + 60_000)]])
})

/** An overlapped run's ending carries no comparison: its time says nothing of a run on its own. */
test("an overlapped run's ending carries no comparison with the usual time", async ($, on) => {
  const overlaps = [[], ['feature']]
  const { clock, toasts } = session(on, { took: [60_000, 90_000], overlapped: () => overlaps.shift() ?? [] })
  await start($, clock)
  for (let run = 0; run < 2; run += 1) {
    await callTool($, 'mcp__xcode__BuildProject')
    await clock.settle()
  }
  expect(toasts.at(-1)).toBe('✓ BuildProject · 1:30')
})

/** A CLI that can't say whether the run overlapped another shows its ending compared, as its time is stored. */
test("a run's ending is compared when the overlap check can't answer", async ($, on) => {
  // The first run's check answers; every ask after it fails, the shim's second try included.
  let asked = 0
  const { clock, toasts } = session(on, { took: [60_000, 90_000], overlapped: () => (asked++ === 0 ? [] : new Error('timed out')) })
  await start($, clock)
  for (let run = 0; run < 2; run += 1) {
    await callTool($, 'mcp__xcode__BuildProject')
    await clock.settle()
  }
  expect(toasts.at(-1)).toBe('✓ BuildProject · 1:30 (usual 1:00)')
})

/** The run's log names what it built, which keys its history, whatever scheme was worked out before it appeared. */
test('a run is kept under the scheme its log names, not the one worked out', async ($, on) => {
  const { clock, store } = session(on, { scheme: 'App', logScheme: 'Feature', took: [30_000] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  await clock.settle()
  expect(store.get(historyKey(scopeKey('/work/App', 'build_sim · Feature')))).toEqual([30_000])
  expect(store.get(historyKey(scopeKey('/work/App', 'build_sim · App')))).toBeUndefined()
})

/** A run that ends before the ticker reads its log has the report find that log, and is kept under the scheme it names. */
test('a run too fast for the ticker is kept under the scheme its report finds', async ($, on) => {
  const { clock, store, cli } = session(on, { took: [500], reports: [{ ok: true, scheme: 'Feature' }] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  await clock.settle()
  expect(store.get(historyKey(scopeKey('/work/App', 'build_sim · Feature')))).toEqual([500])
  const report = cli.filter(call => call.args[0] === 'report').map(call => call.args.slice(call.args.indexOf('--tool'), call.args.indexOf('--tool') + 4))
  expect(report).toEqual([['--tool', 'build_sim', '--since', String(NOW)]])
})

/** Without a log, nothing says what the run built: it's timed and shown, and kept nowhere. */
test('a run whose log never appears keeps no history, though a scheme was worked out', async ($, on) => {
  const { clock, store, toasts } = session(on, { scheme: 'App', took: [30_000] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  expect(toasts.at(-1)).toBe('✓ build_sim · 0:30')
  await clock.settle()
  expect([...store.keys()].filter(key => /^(durations|failed|updated|tests)\./.test(key))).toEqual([])
})

/**
 * Until a run's log names its scheme, the scheme worked out for it picks what it's measured against. Here, the test total
 * its progress is counted out of: `kept` gives a scope `tests` tests, written lately, and `countedOutOf` reads, for each
 * run in turn, the total its first progress read was counted out of.
 */
const kept = (scope: string, tests: number) => {
  const key = scopeKey('/work/App', scope)
  return { [historyKey(key)]: [10_000], [updatedKey(key)]: NOW, [testsKey(key)]: tests }
}
function countedOutOf(cli: { args: readonly string[] }[]): (string | undefined)[] {
  const firsts = new Map<string, readonly string[]>()
  for (const call of cli.filter(call => call.args[0] === 'phase')) {
    const since = call.args[call.args.indexOf('--since') + 1] ?? ''
    if (!firsts.has(since)) firsts.set(since, call.args)
  }
  return [...firsts.values()].map(args => (args.includes('--expected') ? args[args.indexOf('--expected') + 1] : undefined))
}

/** A MobileBuildMCP call that names no scheme builds the profile's: that's what it's measured against. */
test("a run whose call names no scheme is measured against the profile's scheme", async ($, on) => {
  const { clock, cli } = session(on, { scheme: 'App', stored: kept('test_sim · App', 7), took: [30_000] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['7'])
})

const switched = (profile: string) => JSON.stringify({ schema: 'mobilebuildmcp.output.session-profile', data: { previousProfile: 'unit', currentProfile: profile } })

/** A profile chosen before any answer listed the profiles builds its own scheme, which the config names. */
test("a run after choosing a profile is measured against that profile's scheme", async ($, on) => {
  const { clock, cli } = session(on, { scheme: 'AppTests', profiles: { app: 'App', unit: 'AppTests' }, stored: { ...kept('test_sim · App', 7), ...kept('test_sim · AppTests', 3) }, took: [30_000], outputs: { session_use_defaults_profile: switched('app') } })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__session_use_defaults_profile', { profile: 'app' })
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['7'])
  expect(cli.some(call => call.args.join(' ') === 'project --profiles --profile app')).toBe(true)
})

/** Under Xcode, MobileBuildMCP writes Xcode's selection at its start over the profile active then, and no other. */
test("under Xcode, the scheme selected at the server's start is the active profile's", async ($, on) => {
  const { clock, cli } = session(on, {
    scheme: 'AppTests', profiles: { app: 'App', unit: 'AppTests' }, xcode: { activeProfile: 'unit', scheme: 'Feature', follows: false },
    stored: { ...kept('test_sim · Feature', 7), ...kept('test_sim · App', 3) }, took: [30_000, 40_000], outputs: { session_use_defaults_profile: switched('app') },
  })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  await callTool($, 'mcp__MobileBuildMCP__session_use_defaults_profile', { profile: 'app' })
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['7', '3'])
})

/** The run's log says what it builds, so Xcode's selection isn't read before each run, though MobileBuildMCP follows it. */
test('no selection in Xcode is read before a run', async ($, on) => {
  const { clock, cli } = session(on, { scheme: 'AppTests', xcode: { activeProfile: 'unit', scheme: 'Feature', follows: true }, selections: ['Core'], took: [30_000, 40_000] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  expect(cli.some(call => call.args.includes('--xcuserstate'))).toBe(false)
})

/** The server's own listing of its defaults is newer than the selection at its start. */
test("a listing of the session's defaults wins over the selection at the server's start", async ($, on) => {
  const listed = JSON.stringify({ schema: 'mobilebuildmcp.output.session-defaults', data: { currentProfile: 'unit', profiles: { unit: { scheme: 'AppTests' } } } })
  const { clock, cli } = session(on, { scheme: 'AppTests', xcode: { activeProfile: 'unit', scheme: 'Feature', follows: true }, stored: { ...kept('test_sim · AppTests', 3), ...kept('test_sim · Feature', 7) }, took: [30_000], outputs: { session_show_defaults: listed } })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__session_show_defaults')
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['3'])
})

/** A listed profile whose scheme is JSON's null names none, so the config's is asked for. */
test("a listed profile's null scheme falls back to the config's", async ($, on) => {
  const listed = JSON.stringify({ schema: 'mobilebuildmcp.output.session-defaults', data: { currentProfile: 'unit', profiles: { unit: { scheme: null } } } })
  const { clock, cli } = session(on, { scheme: 'AppTests', profiles: { unit: 'AppTests' }, stored: kept('test_sim · AppTests', 3), took: [30_000], outputs: { session_show_defaults: listed } })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__session_show_defaults')
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['3'])
})

/** MobileBuildMCP names its global defaults `(default)`: the config's `sessionDefaults`, which the CLI answers for. */
test("after switching to the global defaults, a run is measured against their scheme", async ($, on) => {
  const { clock, cli } = session(on, { scheme: 'AppTests', profiles: { '(default)': 'Global' }, stored: kept('test_sim · Global', 5), took: [30_000], outputs: { session_use_defaults_profile: switched('(default)') } })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__session_use_defaults_profile', { global: true })
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['5'])
  expect(cli.some(call => call.args.join(' ') === 'project --profiles --profile (default)')).toBe(true)
})

/** A server not started yet when the session begins is looked for again, not taken as one Xcode didn't start. */
test("Xcode's selection is read once MobileBuildMCP's server is found", async ($, on) => {
  const { clock, cli } = session(on, { scheme: 'AppTests', xcode: { activeProfile: 'unit', scheme: 'Feature', follows: false }, xcodeServerAfter: 1, stored: kept('test_sim · Feature', 7), took: [30_000] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['7'])
})

/** The start selection is the config's active profile's, even when its answer comes after a switch. */
test("a selection at the server's start answered after a profile switch stays the config's active profile's", async ($, on) => {
  let release = () => {}
  const xcodeHeld = new Promise<void>(resolve => (release = resolve))
  const { clock, cli } = session(on, {
    scheme: 'AppTests', profiles: { app: 'App', unit: 'AppTests' }, xcode: { activeProfile: 'unit', scheme: 'Feature', follows: false }, xcodeHeld,
    stored: { ...kept('test_sim · App', 3), ...kept('test_sim · Feature', 7) }, took: [30_000], outputs: { session_use_defaults_profile: switched('app') },
  })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__session_use_defaults_profile', { profile: 'app' })
  release()
  await clock.settle()
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['3'])
})

/** A listing that lands while the start selection is being read is the newer of the two. */
test("a listing before the start selection's answer wins over it", async ($, on) => {
  let release = () => {}
  const xcodeHeld = new Promise<void>(resolve => (release = resolve))
  const listed = JSON.stringify({ schema: 'mobilebuildmcp.output.session-defaults', data: { currentProfile: 'unit', profiles: { unit: { scheme: 'AppTests' } } } })
  const { clock, cli } = session(on, { scheme: 'AppTests', xcode: { activeProfile: 'unit', scheme: 'Feature', follows: false }, xcodeHeld, stored: { ...kept('test_sim · AppTests', 3), ...kept('test_sim · Feature', 7) }, took: [30_000], outputs: { session_show_defaults: listed } })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__session_show_defaults')
  release()
  await clock.settle()
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(countedOutOf(cli)).toEqual(['3'])
})

/** With no scheme the run's can be named, it's timed and shown, and kept under no key without one. */
test('a run whose scheme no one can name keeps no history', async ($, on) => {
  const { clock, store, toasts } = session(on, { took: [30_000] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__build_sim')
  expect(toasts.at(-1)).toBe('✓ build_sim · 0:30')
  await clock.settle()
  expect([...store.keys()].filter(key => /^(durations|failed|updated|tests)\./.test(key))).toEqual([])
})

/** At the start of a session, the history is left with this version's keys, each holding runs a run wrote lately. */
test("a session's start drops old-format, stale and empty history", async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const kept = scopeKey('/work/App', 'build_sim · App'), stale = scopeKey('/work/App', 'test_sim · App'), empty = scopeKey('/work/App', 'test_sim · App › AppTests')
  const stored = {
    'durations.build_sim': [10_000], 'updated.build_sim': NOW, 'where.build_sim': '/work/App', 'tests.build_sim': 3,
    [historyKey(kept)]: [30_000], [updatedKey(kept)]: NOW - DAY,
    [historyKey(stale)]: [90_000], [updatedKey(stale)]: NOW - 31 * DAY, [testsKey(stale)]: 959,
    [historyKey(empty)]: [], [updatedKey(empty)]: NOW - DAY,
  }
  const { clock, store } = session(on, { stored })
  await start($, clock)
  expect([...store.keys()].sort()).toEqual([historyKey(kept), updatedKey(kept)].sort())
})

/** A checkout removed since, as a worktree deleted days ago, leaves nothing behind: its times and its ledgers go at the next start. */
test("a session's start drops the history and ledgers of a checkout that's gone", async ($, on) => {
  const here = scopeKey('/work/App', 'build_sim · App'), gone = scopeKey('/work/App-old', 'test_sim · App')
  const ledger = { entries: [], updated: NOW - DAY }
  const stored = {
    [historyKey(here)]: [30_000], [updatedKey(here)]: NOW - DAY,
    [historyKey(gone)]: [90_000], [updatedKey(gone)]: NOW - DAY, [testsKey(gone)]: 959,
    'ledger./work/App @ main': ledger, 'ledger./work/App-old @ feat/old': ledger,
  }
  const { clock, store } = session(on, { stored, gone: folders => ({ gone: folders.filter(folder => folder === '/work/App-old') }) })
  await start($, clock)
  expect([...store.keys()].filter(key => !key.startsWith('card.')).sort()).toEqual([historyKey(here), updatedKey(here), 'ledger./work/App @ main'].sort())
})

/** A ledger's checkout is read up to the last ` @ `, as a branch's name has no space: a folder may. */
test("a gone checkout whose path holds ' @ ' has its ledger dropped", async ($, on) => {
  const stored = { 'ledger./work/App @ main': { entries: [], updated: NOW - DAY }, 'ledger./work/a @ b @ feat/x': { entries: [], updated: NOW - DAY } }
  const { clock, store } = session(on, { stored, gone: folders => ({ gone: folders.filter(folder => folder === '/work/a @ b') }) })
  await start($, clock)
  expect([...store.keys()].filter(key => key.startsWith('ledger.'))).toEqual(['ledger./work/App @ main'])
})

/** When the CLI can't say which checkouts are gone, each keeps what it stored: a folder not found is the only reason to drop it. */
test("a checkout that can't be looked at keeps its history", async ($, on) => {
  const here = scopeKey('/work/App', 'build_sim · App')
  const stored = { [historyKey(here)]: [30_000], [updatedKey(here)]: NOW - DAY, 'ledger./work/App @ main': { entries: [], updated: NOW - DAY } }
  const { clock, store } = session(on, { stored, gone: () => new Error('timed out') })
  await start($, clock)
  expect([...store.keys()].filter(key => !key.startsWith('card.')).sort()).toEqual([historyKey(here), updatedKey(here), 'ledger./work/App @ main'].sort())
})

/** A failed run on a scope no run has updated for weeks starts it over: the old runs don't come back as usual times. */
test('a failed run after weeks away brings no old runs back', async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const key = scopeKey('/work/App', 'BuildProject')
  const stored = { [historyKey(key)]: [600_000], [updatedKey(key)]: NOW - 20 * DAY, [failedKey(key)]: [1_000] }
  // The session began before the scope went stale, so its start kept it.
  const { toasts, store, clock } = session(on, { took: [5_000, 60_000], reports: [{ ok: false }, { ok: true }], stored })
  await start($, clock)
  await clock.advance(20 * DAY)
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect(toasts.at(-1)).toBe('✓ BuildProject · 1:00')
  expect(store.get(failedKey(key))).toEqual([5_000])
})

/** A failed test run stops early: its count is no total for the next run's `testing 300 of 959`. */
test("a failed test run's count isn't kept as the total", async ($, on) => {
  const { clock, store } = session(on, { scheme: 'App', took: [5_000], reports: [{ ok: false, tests: 40 }] })
  await start($, clock)
  await callTool($, 'mcp__MobileBuildMCP__test_sim')
  expect(store.get(testsKey(scopeKey('/work/App', 'test_sim · App')))).toBeUndefined()
})

/** A root the CLI couldn't name yet, as while it builds, is asked again: the session's runs aren't kept under its folder for good. */
test('a root not named yet is asked for again', async ($, on) => {
  const { store, clock } = session(on, { root: '/work/App', cwd: '/work/App/ios', took: [10_000, 20_000], rootFails: 1 })
  await callTool($, 'mcp__xcode__BuildProject')
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toEqual([20_000])
})

/** A scope whose every run failed is still in the history, with no usual time. */
test('/xcrew history shows a scope whose runs all failed', async ($, on) => {
  const { clock } = session(on, { took: [5_000], reports: [{ ok: false }] })
  await start($, clock)
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect((await runCommand($, 'xcrew', 'history')).text).toContain('no passing run yet · 1 failed run, 0:05  BuildProject')
})

/** An Xcode update keeps the app's path and changes its build: the runs before it timed another toolchain. */
test('a run on another Xcode build starts its scope\'s usual time afresh', async ($, on) => {
  const { toasts, clock, store } = session(on, { took: [5_000, 60_000, 30_000, 40_000], reports: [{ ok: false, xcodeBuild: '27C52' }, { ok: true, xcodeBuild: '27C52' }, { ok: true, xcodeBuild: '27C60' }, { ok: true, xcodeBuild: '27C60' }] })
  await start($, clock)
  const key = scopeKey('/work/App', 'BuildProject')
  for (let run = 0; run < 3; run += 1) {
    await callTool($, 'mcp__xcode__BuildProject')
    await clock.settle()
  }
  expect(toasts.at(-1)).toBe('✓ BuildProject · 0:30')
  expect(store.get(historyKey(key))).toEqual([30_000])
  expect(store.get(failedKey(key))).toEqual([])
  expect(store.get(xcodeKey(key))).toBe('27C60')
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect(toasts.at(-1)).toBe('✓ BuildProject · 0:40 (usual 0:30)')
  expect(store.get(historyKey(key))).toEqual([30_000, 40_000])
})

test('a run whose Xcode build is unknown keeps its scope\'s usual time', async ($, on) => {
  const { toasts, clock, store } = session(on, { took: [60_000, 80_000], reports: [{ ok: true, xcodeBuild: '27C52' }, { ok: true }] })
  await start($, clock)
  for (let run = 0; run < 2; run += 1) {
    await callTool($, 'mcp__xcode__BuildProject')
    await clock.settle()
  }
  expect(toasts.at(-1)).toBe('✓ BuildProject · 1:20 (usual 1:00)')
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toEqual([60_000, 80_000])
  expect(store.get(xcodeKey(scopeKey('/work/App', 'BuildProject')))).toBe('27C52')
})

test('a scope\'s Xcode build goes with the scope', () => {
  expect([...storedScopes(['xcode.k'])]).toEqual(['k'])
})

/** Two runs that end together on a new build start the scope afresh once: neither one's time is lost. */
test('two runs ending together on another Xcode build both keep their time', async ($, on) => {
  let release: () => void = () => {}
  const bothAsked = new Promise<void>(resolve => { release = resolve })
  let asked = 0
  const overlapped = async () => {
    asked += 1
    if (asked === 2) release()
    await bothAsked
    return []
  }
  const { clock, store } = session(on, { overlapped, took: [30_000, 30_000], reports: [{ ok: true, xcodeBuild: '27C60' }, { ok: true, xcodeBuild: '27C60' }], stored: { [historyKey(scopeKey('/work/App', 'BuildProject'))]: [60_000], [xcodeKey(scopeKey('/work/App', 'BuildProject'))]: '27C52', [updatedKey(scopeKey('/work/App', 'BuildProject'))]: NOW } })
  await start($, clock)
  await Promise.all([callTool($, 'mcp__xcode__BuildProject'), callTool($, 'mcp__xcode__BuildProject')])
  await clock.settle()
  expect(asked).toBe(2)
  expect(store.get(historyKey(scopeKey('/work/App', 'BuildProject')))).toEqual([30_000, 30_000])
  expect(store.get(xcodeKey(scopeKey('/work/App', 'BuildProject')))).toBe('27C60')
})

/** A run's times were taken under the build its scope held when it began: one ending after another run stored the new build still compares with none. */
test('a run that began before its scope moved to a new Xcode build shows no usual time', async ($, on) => {
  const key = scopeKey('/work/App', 'BuildProject')
  let firstWrote: () => void = () => {}
  const wrote = new Promise<void>(resolve => { firstWrote = resolve })
  let asked = 0
  const overlapped = async () => {
    asked += 1
    if (asked === 2) await wrote
    return []
  }
  const { toasts, clock, store } = session(on, { overlapped, took: [30_000, 30_000], reports: [{ ok: true, xcodeBuild: '27C60' }, { ok: true, xcodeBuild: '27C60' }], stored: { [historyKey(key)]: [60_000], [xcodeKey(key)]: '27C52', [updatedKey(key)]: NOW } })
  await start($, clock)
  const both = Promise.all([callTool($, 'mcp__xcode__BuildProject'), callTool($, 'mcp__xcode__BuildProject')])
  for (let tries = 0; tries < 200 && store.get(xcodeKey(key)) !== '27C60'; tries += 1) await clock.settle()
  firstWrote()
  await both
  await clock.settle()
  expect(store.get(xcodeKey(key))).toBe('27C60')
  expect(toasts.filter(toast => toast.includes('usual'))).toEqual([])
  expect(store.get(historyKey(key))).toEqual([30_000, 30_000])
})

/**
 * The CLI keeps the card, images and stamps as long as the mod keeps the history: once the setting is read, every call
 * is told the days, and none is told another number, which the CLI would record over the setting.
 */
test('every CLI call is told the days Claude Code keeps sessions', async ($, on) => {
  const told = new Set<string>()
  const { clock } = session(on, { took: [30_000], sawEnv: (_, env) => { told.add(env.XCREW_KEPT_DAYS ?? 'none') } })
  on('settings.read', () => ({ value: { cleanupPeriodDays: 10 } }))
  await start($, clock)
  await callTool($, 'mcp__xcode__BuildProject')
  await clock.settle()
  expect([...told].filter(days => days !== 'none')).toEqual(['10'])
})

/** A number past what both sides read alike, as `1e21`, which the CLI can't parse, keeps the default on both. */
test('a kept age past a safe whole number is the default', () => {
  expect([1e21, Number.MAX_SAFE_INTEGER + 2, Number.MAX_SAFE_INTEGER].map(keptDaysOf)).toEqual([30, 30, Number.MAX_SAFE_INTEGER])
})

/** `cleanupPeriodDays` is "a whole number, minimum `1`"; anything else keeps records for its default of 30 days. */
test('the kept days are the setting\'s whole number of at least 1, else 30', () => {
  expect([45, 1, 0, -3, 1.5, '10', undefined, null].map(keptDaysOf)).toEqual([45, 1, 30, 30, 30, 30, 30, 30])
})
