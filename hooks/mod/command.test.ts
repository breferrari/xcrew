import { expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import type { Engine } from 'claude-code/testing'
import { failedKey, historyKey, scopeKey, updatedKey } from './timing'
import { callTool, runCommand } from './testing'

/** Stands for the engine: registers commands, and answers `libexec/xcrew` with `outputs[subcommand]`. */
function engine(on: On, outputs: Record<string, string> = {}) {
  const registered: string[] = []
  const runs: (readonly string[])[] = []
  on('command.register', (_, e) => {
    registered.push(e.name)
    return { value: { command: e.name } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('process.spawn', async function* (_, e) {
    const argv = e.argv
    // Which build to run, the session start's own look for problems, and its read of Xcode's selection, aren't a
    // command's run.
    if (argv.includes('--binary-path')) return { value: { code: 0, signal: null } }
    if (!argv.includes('--problems') && !argv.includes('--xcode')) runs.push(argv)
    const stdout = outputs[argv[1] ?? ''] ?? ''
    if (stdout) yield { stream: 'stdout' as const, text: stdout }
    return { value: { code: 0, signal: null } }
  })
  return { registered, runs }
}

async function start($: Engine) {
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
}

test('the session offers /xcrew', async ($, on) => {
  mock.store(on)
  const seen = engine(on)
  await start($)
  expect(seen.registered).toEqual(['xcrew'])
})

test('/xcrew doctor names its session, so the doctor checks the session it runs in', async ($, on) => {
  mock.store(on)
  const seen = engine(on, { doctor: JSON.stringify({ text: 'ok    xcrew/briefing-current  the running xcrew\'s', problems: [] }) })
  on('session.id', () => ({ value: '5f0c1a2b-0000-4000-8000-000000000004' }))
  await start($)
  await runCommand($, 'xcrew', 'doctor')
  expect(seen.runs.map(argv => argv.slice(1))).toEqual([['doctor', '--text-and-problems', '--session', '5f0c1a2b-0000-4000-8000-000000000004']])
})

test('/xcrew doctor shows the doctor\'s report without a turn for Claude', async ($, on) => {
  mock.store(on)
  const seen = engine(on, { doctor: JSON.stringify({ text: 'ok    xcode-mcp/headless-enabled  enabled\nwarn  xcode/pin  Xcode 26.4 is not installed', problems: [] }) })
  await start($)

  const ran = await runCommand($, 'xcrew', 'doctor')

  // One run of the checks gives both the report and the band's problems.
  expect(seen.runs.map(argv => argv.slice(1))).toEqual([['doctor', '--text-and-problems']])
  expect(seen.runs[0]?.[0]).toMatch(/\/libexec\/xcrew$/)
  expect(ran.text).toContain('warn  xcode/pin')
  expect(ran.context).toBeUndefined()
})

/**
 * The doctor waits for a new Xcode MCP bridge however long it takes, and says what it waits on as it waits: the line
 * shows in the status line until the doctor answers, and the report is the doctor's alone.
 */
test('/xcrew doctor shows what it waits on while it waits', async ($, on) => {
  mock.store(on)
  const statuses: (string | undefined)[] = []
  on('ui.status', (_, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  let release = () => {}
  const released = new Promise<void>(resolve => (release = resolve))
  let waiting = () => {}
  const said = new Promise<void>(resolve => (waiting = resolve))
  on('process.spawn', async function* (_, e) {
    if (!e.argv.includes('--text-and-problems')) return { value: { code: 0, signal: null } }
    yield { stream: 'stderr' as const, text: 'xcrew progress: waiting for a new Xcode MCP bridge to answer (xcrew mcpbridge)\n' }
    waiting()
    await released
    yield { stream: 'stdout' as const, text: JSON.stringify({ text: 'ok    xcode-mcp/handshake  answers', problems: [] }) }
    return { value: { code: 0, signal: null } }
  })
  await start($)
  const ran = runCommand($, 'xcrew', 'doctor')
  await said
  await Promise.resolve()
  expect(statuses.at(-1)).toBe('xcrew doctor: waiting for a new Xcode MCP bridge to answer (xcrew mcpbridge)')
  release()
  expect((await ran).text).toBe('ok    xcode-mcp/handshake  answers')
  expect(statuses.at(-1)).toBeUndefined()
})

test('/xcrew history lists each tool\'s usual duration, slowest first', async ($, on) => {
  mock.store(on, {
    [historyKey(scopeKey('', 'build_sim'))]: [60_000, 80_000],
    [historyKey(scopeKey('', 'RunAllTests'))]: [300_000],
    'other.key': 1,
  })
  engine(on)
  await start($)

  const ran = await runCommand($, 'xcrew', 'history')

  expect(ran.text).toBe('\nusual durations, over the last 10 runs of each tool\nusual 5:00 · last 5:00 · 1 passed  RunAllTests\nusual 1:10 · last 1:20 · 2 passed  build_sim')
})

const DAY = 24 * 60 * 60_000

test('/xcrew history drops a line no run has updated for 30 days', async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const clock = mock.clock(on)
  const now = clock.now()
  mock.store(on, {
    [historyKey(scopeKey('', 'test_sim · › AppTests'))]: [60_000],
    [updatedKey(scopeKey('', 'test_sim · › AppTests'))]: now - 31 * DAY,
    [historyKey(scopeKey('', 'test_sim › AppTests'))]: [50_000],
    [updatedKey(scopeKey('', 'test_sim › AppTests'))]: now - DAY,
  })
  engine(on)
  await start($)
  await clock.settle()

  const ran = await runCommand($, 'xcrew', 'history')

  expect(ran.text).toBe('\nusual durations, over the last 10 runs of each tool\n                                   test_sim\n                                     run once:\nusual 0:50 · last 0:50 · 1 passed    › AppTests')
})

/** A month-old run says nothing about today's build: it mustn't count toward the usual time, or come back. */
test('a run 30 days after its line was last updated starts the line afresh', async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const clock = mock.clock(on)
  mock.store(on, { [historyKey(scopeKey('', 'BuildProject'))]: [600_000, 600_000], [updatedKey(scopeKey('', 'BuildProject'))]: clock.now() - 31 * DAY })
  engine(on)
  on('tool.call', async () => {
    await clock.advance(30_000)
    return { result: {}, text: 'built' }
  })
  await start($)
  await callTool($, 'mcp__xcode__BuildProject')

  expect((await runCommand($, 'xcrew', 'history')).text).toContain('usual 0:30 · last 0:30 · 1 passed  BuildProject')
})

test('/xcrew history keeps an undated line for 30 days from the first look', async ($, on) => {
  on('settings.read', () => ({ value: {} }))
  const clock = mock.clock(on)
  mock.store(on, { [historyKey(scopeKey('', 'build_sim'))]: [60_000] })
  engine(on)
  await start($)

  expect((await runCommand($, 'xcrew', 'history')).text).toContain('build_sim')
  await clock.advance(29 * DAY)
  expect((await runCommand($, 'xcrew', 'history')).text).toContain('build_sim')
  await clock.advance(2 * DAY)
  expect((await runCommand($, 'xcrew', 'history')).text).toBe('No builds or test runs timed yet.')
})

/** Claude Code keeps sessions for `cleanupPeriodDays`: the history is kept that long too. */
test('/xcrew history keeps a line for the days Claude Code keeps sessions', async ($, on) => {
  const clock = mock.clock(on)
  const now = clock.now()
  mock.store(on, {
    [historyKey(scopeKey('', 'build_sim'))]: [60_000],
    [updatedKey(scopeKey('', 'build_sim'))]: now - 11 * DAY,
    [historyKey(scopeKey('', 'test_sim'))]: [50_000],
    [updatedKey(scopeKey('', 'test_sim'))]: now - 9 * DAY,
  })
  engine(on)
  on('settings.read', () => ({ value: { cleanupPeriodDays: 10 } }))
  await start($)
  await clock.settle()

  expect((await runCommand($, 'xcrew', 'history')).text).toBe('\nusual durations, over the last 10 runs of each tool\nusual 0:50 · last 0:50 · 1 passed  test_sim')
})

test('/xcrew history with nothing timed yet says so', async ($, on) => {
  mock.store(on)
  engine(on)
  await start($)
  const ran = await runCommand($, 'xcrew', 'history')
  expect(ran.text).toBe('No builds or test runs timed yet.')
})

/**
 * Claude Code draws a command's answer under the plugin's name, `xcrew: ` before its first line (docs/findings.md, *A
 * command's answer under the plugin's name*), so an answer of several lines starts on the line below, in the columns
 * of the rest.
 */
test('/xcrew doctor starts its report on the line below the name, in the columns of the other checks', async ($, on) => {
  mock.store(on)
  engine(on, { doctor: JSON.stringify({ text: 'ok    mobilebuildmcp/version  2.7.1\nwarn  xcode/pin  Xcode 26.4 is not installed', problems: [] }) })
  await start($)
  const ran = await runCommand($, 'xcrew', 'doctor')
  expect(ran.text).toBe('\nok    mobilebuildmcp/version  2.7.1\nwarn  xcode/pin  Xcode 26.4 is not installed')
})

test('/xcrew space starts on the line below the name, in the columns of its other lines', async ($, on) => {
  mock.store(on)
  engine(on, { space: 'Sizes are decimal, as Finder counts them.\n\nMobileBuildMCP\n  this project takes 13 B\n' })
  await start($)
  const ran = await runCommand($, 'xcrew', 'space')
  expect(ran.text).toBe('\nSizes are decimal, as Finder counts them.\n\nMobileBuildMCP\n  this project takes 13 B')
})

test('/xcrew keeps a one-line answer after the name, a line break at its end included', async ($, on) => {
  mock.store(on)
  engine(on, { doctor: JSON.stringify({ text: 'ok    mobilebuildmcp/version  2.7.1\n', problems: [] }) })
  await start($)
  const ran = await runCommand($, 'xcrew', 'doctor')
  expect(ran.text).toBe('ok    mobilebuildmcp/version  2.7.1\n')
})

test('/xcrew xcode shows which Xcode is which, from the CLI', async ($, on) => {
  mock.store(on)
  const seen = engine(on, { xcode: 'selected  Xcode 27.2, at /Applications/Xcode.app\n' })
  await start($)
  const ran = await runCommand($, 'xcrew', 'xcode')
  expect(seen.runs.map(argv => argv.slice(1))).toEqual([['xcode']])
  expect(ran.text).toBe('selected  Xcode 27.2, at /Applications/Xcode.app')
})

test('/xcrew passes any other command to the CLI, with its arguments, and answers with what it printed', async ($, on) => {
  mock.store(on)
  const seen = engine(on, { affected: 'AppTests\nCoreTests\n' })
  await start($)
  const ran = await runCommand($, 'xcrew', 'affected --base main')
  expect(seen.runs.map(argv => argv.slice(1))).toEqual([['affected', '--base', 'main']])
  expect(ran.text).toBe('\nAppTests\nCoreTests')
})

test('/xcrew passes one of its own names to the CLI when arguments follow, as in /xcrew setup --worktree', async ($, on) => {
  mock.store(on)
  const seen = engine(on, { setup: 'wrote .mobilebuildmcp/config.yaml\n' })
  await start($)
  const ran = await runCommand($, 'xcrew', 'setup --worktree')
  expect(seen.runs.map(argv => argv.slice(1))).toEqual([['setup', '--worktree']])
  expect(ran.text).toBe('wrote .mobilebuildmcp/config.yaml')
})

test('/xcrew keeps a quoted argument whole, spaces included', async ($, on) => {
  mock.store(on)
  const seen = engine(on)
  await start($)
  await runCommand($, 'xcrew', 'graph --owner "Sources/App/My View.swift"')
  await runCommand($, 'xcrew', "graph --owner 'Sources/App/Other View.swift'")
  expect(seen.runs.map(argv => argv.slice(1))).toEqual([
    ['graph', '--owner', 'Sources/App/My View.swift'],
    ['graph', '--owner', 'Sources/App/Other View.swift'],
  ])
})

test('/xcrew alone says any other xcrew command runs through it', async ($, on) => {
  mock.store(on)
  engine(on)
  await start($)
  const ran = await runCommand($, 'xcrew')
  expect(ran.text).toContain('/xcrew affected')
})

test('/xcrew alone lists what it can do', async ($, on) => {
  mock.store(on)
  const seen = engine(on)
  await start($)
  const ran = await runCommand($, 'xcrew')
  expect(ran.text).toMatch(/doctor[\s\S]*history[\s\S]*ledger[\s\S]*flaky[\s\S]*failures/)
  expect(ran.text).not.toContain('repair')
  expect(seen.runs).toEqual([])
})

test('/xcrew history names the scheme and tests each duration belongs to', async ($, on) => {
  mock.store(on, { [historyKey(scopeKey('', 'test_sim · App › SmallTests'))]: [45_000], [historyKey(scopeKey('', 'build_sim'))]: [60_000] })
  engine(on)
  await start($)

  const ran = await runCommand($, 'xcrew', 'history')

  expect(ran.text).toBe('\nusual durations, over the last 10 runs of each tool\nusual 1:00 · last 1:00 · 1 passed  build_sim\n                                   test_sim · App\n                                     run once:\nusual 0:45 · last 0:45 · 1 passed    › SmallTests')
})

/** The Xcode MCP's runs are kept whether or not the session has seen its scheme: a selection without one is named plainly. */
test('/xcrew history names a test selection without a scheme plainly', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  engine(on)
  on('session.surfaces', () => ({ value: [] }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.toast', () => ({ value: undefined }))
  on('tool.call', async () => {
    await clock.advance(45_000)
    return { result: {}, text: 'ok' }
  })
  await start($)
  await callTool($, 'mcp__xcode__RunAllTests', { extraArgs: ['-only-testing:SmallTests'] })

  const ran = await runCommand($, 'xcrew', 'history')

  expect(ran.text).toBe('\nusual durations, over the last 10 runs of each tool\n                                   RunAllTests\n                                     run once:\nusual 0:45 · last 0:45 · 1 passed    › SmallTests')
})

/** A row says what it counts: its passing runs, then its failed ones, as the issue's large app showed them. */
test('/xcrew history counts a scope\'s passing runs as passed, beside its failed ones', async ($, on) => {
  mock.store(on, {
    [historyKey(scopeKey('', 'test_sim · App'))]: [66_000],
    [failedKey(scopeKey('', 'test_sim · App'))]: [74_000, 74_000],
    [historyKey(scopeKey('', 'build_sim · App'))]: [97_000],
    [failedKey(scopeKey('', 'build_sim · App'))]: [112_000],
  })
  engine(on)
  await start($)

  expect((await runCommand($, 'xcrew', 'history')).text).toBe(
    '\nusual durations, over the last 10 runs of each tool\nusual 1:37 · last 1:37 · 1 passed · 1 failed, 1:52  build_sim · App\nusual 1:06 · last 1:06 · 1 passed · 2 failed, 1:14  test_sim · App',
  )
})

/**
 * A scheme's test selections are grouped under it, each with every suite it names; those that ran once come last in the
 * group, under "run once:". Groups go slowest first, as rows did.
 */
test('/xcrew history groups a scheme\'s selections under it, those run once last', async ($, on) => {
  mock.store(on, {
    [historyKey(scopeKey('', 'test_sim · App'))]: [120_000],
    [historyKey(scopeKey('', 'test_sim · App › OnceTests'))]: [45_000],
    [historyKey(scopeKey('', 'test_sim · App › SmallTests'))]: [30_000, 30_000, 30_000],
    [historyKey(scopeKey('', 'test_sim · App › LoginTests, CartTests'))]: [60_000, 62_000],
    [failedKey(scopeKey('', 'test_sim · App › FailedOnceTests'))]: [10_000],
    [historyKey(scopeKey('', 'build_sim · App'))]: [90_000],
  })
  engine(on)
  await start($)

  expect((await runCommand($, 'xcrew', 'history')).text).toBe(
    [
      '',
      'usual durations, over the last 10 runs of each tool',
      'usual 2:00 · last 2:00 · 1 passed    test_sim · App',
      'usual 1:01 · last 1:02 · 2 passed      › LoginTests, CartTests',
      'usual 0:30 · last 0:30 · 3 passed      › SmallTests',
      '                                       run once:',
      'usual 0:45 · last 0:45 · 1 passed      › OnceTests',
      'no passing run yet · 1 failed, 0:10    › FailedOnceTests',
      'usual 1:30 · last 1:30 · 1 passed    build_sim · App',
    ].join('\n'),
  )
})
