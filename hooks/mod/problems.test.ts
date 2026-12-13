import { expect, mock, test } from 'claude-code/testing'
import type { On, SessionMessage } from 'claude-code'
import type { Problem, Report } from './cli'
import { RESTART_CHECK } from './problems'
import { runCommand, stubCli, submitPrompt } from './testing'

const BAND = {
  plugin: 'xcrew',
  component: 'AbovePrompt',
  props: { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 10, bodyColumns: 100, scroll: { offset: 0, bodyRows: 10 }, view: {} },
} as const

const PIN: Problem = { status: 'warn', id: 'xcode/pin', message: 'The project pins Xcode 26.4, which isn\'t installed: xcodes install 26.4' }
const UNSIGNED: Problem = { status: 'warn', id: 'xcode-mcp/unsigned-agents-off', message: 'Xcode accepts unsigned agents: defaults write com.apple.dt.Xcode IDEAllowUnauthenticatedAgents -bool NO' }
const STALE: Problem = { status: 'warn', id: RESTART_CHECK, message: "the config changed after this session's MobileBuildMCP started: restart Claude Code to load it" }
const OLD_RULES: Problem = { status: 'warn', id: 'xcrew/briefing-current', message: "this session's rules are xcrew 0.20.1's, and xcrew 0.21.0 is running: restart Claude Code to load 0.21.0's" }
const NOT_APPROVED: Problem = { status: 'fail', id: 'xcode-mcp/claude-approved', message: "Claude Code isn't approved in Xcode: call XcodeOpenWorkspace and approve it" }

/** Stands for the engine: the doctor prints `problems` whenever asked, and the band draws nothing of its own. */
function sessionWith(on: On, problems: Problem[], doctorFails = () => false, reports?: Partial<Report>[]) {
  const clock = mock.clock(on)
  mock.store(on)
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('session.end', (_, e) => ({ sessionId: e.sessionId }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  const calls = stubCli(on, { problems, doctorFails, ...(reports ? { reports } : {}) })
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: ['engine'] })
  })
  on('tool.call', () => ({ result: {}, text: 'ok' }))
  on('prompt.submit', (_, e) => ({ text: e.text }))
  return { calls, clock }
}

test('a problem found at session start shows on the band, with where to look', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()

  expect(calls.map(call => call.args)).toContainEqual(['doctor', '--problems', '--json'])
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text', text: '⚠' }))?.props.color).toBe('warning')
  expect((await ui.find({ type: 'Text', text: /^The project pins Xcode 26.4/ }))?.props.color).toBe('warning')
  expect((await ui.find({ type: 'Text', text: /^\/xcrew doctor$/ }))?.props.color).toBeUndefined()
  await ui.unmount()
})

test('the band shows the doctor\'s first problem, which it lists worst first, and how many more there are', async ($, on) => {
  const { clock } = sessionWith(on, [NOT_APPROVED, PIN])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text', text: '⚠' }))?.props.color).toBe('error')
  expect((await ui.find({ type: 'Text', text: /^Claude Code isn't approved in Xcode/ }))?.text).toBe("Claude Code isn't approved in Xcode: call XcodeOpenWorkspace and approve it")
  expect((await ui.find({ type: 'Text', text: /^\(\+1 more\)$/ }))).toBeDefined()
  await ui.unmount()
})

test('with nothing wrong the band stays as it was', async ($, on) => {
  const { clock } = sessionWith(on, [])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text' }))?.text).toBe('engine')
  await ui.unmount()
})

/** A finished run and the doctor each have their line, as the other worktrees' runs do: neither hides the other. */
test('a failing check found after a failed run shows on its own line, and the run stays', async ($, on) => {
  const problems: Problem[] = []
  const { clock } = sessionWith(on, problems, () => false, [{ ok: false, detail: 'App.swift:3 Cannot find Foo in scope' }])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.tool.call({ tool: 'mcp__xcode__BuildProject' } as never)
  await clock.settle()
  problems.push(NOT_APPROVED)
  await runCommand($, 'xcrew', 'doctor')
  await clock.settle()

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text', text: '✗' }))?.props.color).toBe('error')
  expect(await ui.find({ type: 'Text', text: /isn't approved/ })).toBeDefined()
  await ui.unmount()
})

// MARK: Keeping the band current

/** Every warning on the band names its fix, so it stays, as a failure does, until the doctor, run again, finds it fixed. */
test('a warning stays on the band through prompts and time until the doctor finds it fixed', async ($, on) => {
  const problems = [PIN]
  const { clock } = sessionWith(on, problems)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(2 * 60 * 60_000)
  await submitPrompt($, 'go on')
  await clock.settle()
  expect(await ui.find({ type: 'Text', text: '⚠' })).toBeDefined()
  problems.splice(0)
  await runCommand($, 'xcrew', 'doctor')
  await clock.settle()
  expect(await ui.find({ type: 'Text', text: '⚠' })).toBeUndefined()
  await ui.unmount()
})

test('a failure stays until the doctor, run again, finds it fixed', async ($, on) => {
  const problems = [NOT_APPROVED]
  const { clock, calls } = sessionWith(on, problems)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(10 * 60_000)
  expect(await ui.find({ type: 'Text', text: /isn't approved/ })).toBeDefined()

  problems.splice(0)
  await submitPrompt($, 'build it')
  await clock.settle()
  expect(await ui.find({ type: 'Text', text: /isn't approved/ })).toBeDefined()
  const doctorRuns = () => calls.filter(call => call.args[0] === 'doctor').length
  const before = doctorRuns()
  await runCommand($, 'xcrew', 'doctor')
  await clock.settle()
  expect(await ui.find({ type: 'Text', text: /isn't approved/ })).toBeUndefined()
  // One run of the checks gives both the report and the band's problems.
  expect(doctorRuns() - before).toBe(1)
  await ui.unmount()
})

/** The doctor holds what xcrew needs to run, which a prompt doesn't change: it runs at session start, and again only when asked or after setup. */
test('a prompt never runs the doctor again', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const doctorRuns = () => calls.filter(call => call.args[0] === 'doctor' && call.args.includes('--problems')).length
  expect(doctorRuns()).toBe(1)

  await submitPrompt($, 'one')
  await clock.advance(31_000)
  await submitPrompt($, 'two')
  await clock.advance(10 * 60_000)
  await submitPrompt($, 'three')
  await clock.settle()
  expect(doctorRuns()).toBe(1)
})

test('a warning found later joins the ones still standing', async ($, on) => {
  const problems = [PIN]
  const { clock } = sessionWith(on, problems)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await clock.advance(3 * 60_000)

  problems.push(UNSIGNED)
  await runCommand($, 'xcrew', 'doctor')
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /pins Xcode 26.4/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /^\(\+1 more\)$/ })).toBeDefined()
  await ui.unmount()
})

test('a doctor that couldn\'t run leaves the band as it was', async ($, on) => {
  let failing = false
  const { clock } = sessionWith(on, [NOT_APPROVED], () => failing)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  failing = true
  await clock.advance(31_000)
  await submitPrompt($, 'while the CLI rebuilds')
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /isn't approved/ })).toBeDefined()
  await ui.unmount()
})

test('a new session shows its warnings again', async ($, on) => {
  const { clock } = sessionWith(on, [PIN])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await clock.advance(3 * 60_000)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: '⚠' })).toBeDefined()
  await ui.unmount()
})

test('a cleared conversation reads the doctor once, on its first prompt, and shows its warnings again', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  const doctorRuns = () => calls.filter(call => call.args[0] === 'doctor' && call.args.includes('--problems')).length
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await clock.advance(3 * 60_000)

  await $.session.end({ reason: 'clear', sessionId: 'before', resume: { id: 'before' } })
  await clock.settle()
  expect(doctorRuns()).toBe(1)
  await submitPrompt($, 'first after the clear')
  await clock.settle()
  expect(doctorRuns()).toBe(2)
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: '⚠' })).toBeDefined()
  await ui.unmount()

  await submitPrompt($, 'second')
  await clock.settle()
  expect(doctorRuns()).toBe(2)
})

test('a compacted conversation, briefed again, reads the doctor once on its next prompt', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  const summary: SessionMessage = { role: 'user', text: 'the summary', toolUses: [] }
  on('session.compact', () => ({ messages: [summary] }))
  const doctorRuns = () => calls.filter(call => call.args[0] === 'doctor' && call.args.includes('--problems')).length
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()

  await $.session.compact({ trigger: 'manual', messages: [summary] })
  await submitPrompt($, 'first after the compaction')
  await clock.settle()
  expect(doctorRuns()).toBe(2)
  await submitPrompt($, 'second')
  await clock.settle()
  expect(doctorRuns()).toBe(2)
})

test('a compaction that briefs Claude with the running xcrew\'s rules takes the warning off the band at the next prompt', async ($, on) => {
  const problems: Problem[] = [OLD_RULES]
  const { clock } = sessionWith(on, problems)
  on('session.compact', (_, e) => ({ messages: e.messages }))
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.session.compact({ trigger: 'auto', messages: [{ role: 'user', text: 'before', toolUses: [] }] })
  problems.length = 0
  await submitPrompt($, 'after')
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /restart Claude Code/ })).toBeUndefined()
  await ui.unmount()
})

test('a subagent\'s compaction leaves the main conversation\'s briefing as it was, so the next prompt reads nothing again', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  on('session.compact', (_, e) => ({ messages: e.messages }))
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.session.compact({ trigger: 'auto', agentId: 'helper', messages: [{ role: 'user', text: 'before', toolUses: [] }] })
  await submitPrompt($, 'after')
  await clock.settle()
  expect(calls.filter(call => call.args[0] === 'doctor' && call.args.includes('--problems')).length).toBe(1)
})

test('a compaction computed ahead of time installs nothing, so the next prompt reads nothing again', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  on('session.compact', (_, e) => ({ messages: e.messages }))
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.session.compact({ trigger: 'precompute', messages: [{ role: 'user', text: 'before', toolUses: [] }] })
  await submitPrompt($, 'after')
  await clock.settle()
  expect(calls.filter(call => call.args[0] === 'doctor' && call.args.includes('--problems')).length).toBe(1)
})

test('a compaction gives a failed read after it one more try, though the session already spent its own', async ($, on) => {
  let failing = false
  const problems: Problem[] = [OLD_RULES]
  const { clock } = sessionWith(on, problems, () => failing)
  on('session.compact', (_, e) => ({ messages: e.messages }))
  const compacted = () => $.session.compact({ trigger: 'manual', messages: [{ role: 'user', text: 'before', toolUses: [] }] })
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  failing = true
  await compacted()
  await submitPrompt($, 'fails')
  await clock.settle()
  await submitPrompt($, 'fails again, the session\'s one retry')
  await clock.settle()
  await compacted()
  await submitPrompt($, 'fails after the second compaction')
  await clock.settle()
  failing = false
  problems.length = 0
  await submitPrompt($, 'one more try')
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /restart Claude Code/ })).toBeUndefined()
  await ui.unmount()
})

test('a compaction that was skipped leaves the briefing as it was, so the next prompt reads nothing again', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  on('session.compact', () => ({ skip: 'not now' }))
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.session.compact({ trigger: 'manual', messages: [{ role: 'user', text: 'before', toolUses: [] }] })
  await submitPrompt($, 'after')
  await clock.settle()
  expect(calls.filter(call => call.args[0] === 'doctor').length).toBe(1)
})

test('a session that ends another way reads nothing again', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.session.end({ reason: 'other', sessionId: 'before', resume: { id: 'before' } })
  await submitPrompt($, 'after')
  await clock.settle()
  expect(calls.filter(call => call.args[0] === 'doctor').length).toBe(1)
})

test('the doctor read names its session, so the CLI records the mod as loaded in it', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN])
  on('session.id', () => ({ value: '5f0c1a2b-0000-4000-8000-000000000003' }))
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  expect(calls.map(call => call.args)).toContainEqual(['doctor', '--problems', '--json', '--session', '5f0c1a2b-0000-4000-8000-000000000003'])
})

test('a first doctor read that failed is tried once more, on the next prompt, and not again', async ($, on) => {
  const { calls, clock } = sessionWith(on, [PIN], () => true)
  const doctorRuns = () => calls.filter(call => call.args[0] === 'doctor').length
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const atStart = doctorRuns()
  await submitPrompt($, 'first')
  await clock.settle()
  const afterFirst = doctorRuns()
  expect(afterFirst).toBeGreaterThan(atStart)
  await submitPrompt($, 'second')
  await clock.settle()
  expect(doctorRuns()).toBe(afterFirst)
})

// MARK: The restart a changed config needs

test('a config MobileBuildMCP hasn\'t loaded outranks a failure, and stays', async ($, on) => {
  const { clock } = sessionWith(on, [NOT_APPROVED, STALE])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(3 * 60_000)
  expect(await ui.find({ type: 'Text', text: /restart Claude Code to load it/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /isn't approved/ })).toBeUndefined()
  await ui.unmount()
})

test('a failing check comes before rules from an earlier xcrew, which never hide it behind one more', async ($, on) => {
  const { clock } = sessionWith(on, [OLD_RULES, NOT_APPROVED])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(3 * 60_000)
  expect(await ui.find({ type: 'Text', text: /isn't approved/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /^\(\+1 more\)$/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /restart Claude Code to load 0\.21\.0's/ })).toBeUndefined()
  await ui.unmount()
})

test('rules from an earlier xcrew stay, and come before a warning', async ($, on) => {
  const { clock } = sessionWith(on, [PIN, OLD_RULES])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await clock.advance(3 * 60_000)
  expect(await ui.find({ type: 'Text', text: /restart Claude Code to load 0\.21\.0's/ })).toBeDefined()
  await ui.unmount()
})

test('the restart outranks a finished run', async ($, on) => {
  const { clock } = sessionWith(on, [STALE])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.tool.call({ tool: 'mcp__xcode__BuildProject' } as never)
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /restart Claude Code to load it/ })).toBeDefined()
  await ui.unmount()
})

test('rules from an earlier xcrew show below a finished run, which a build can act on', async ($, on) => {
  const { clock } = sessionWith(on, [OLD_RULES])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  await $.tool.call({ tool: 'mcp__xcode__BuildProject' } as never)
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /BuildProject/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /restart Claude Code/ })).toBeDefined()
  await ui.unmount()
})

test('running xcrew setup reads the doctor again at once, whatever setup printed', async ($, on) => {
  const problems: Problem[] = []
  const { clock } = sessionWith(on, problems)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  problems.push(STALE)
  await $.tool.call({ tool: 'Bash', command: '"/plugins/xcrew/libexec/xcrew" setup --app-scheme App' } as never)
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /restart Claude Code to load it/ })).toBeDefined()
  await ui.unmount()
})

test('after setup, a doctor read already in flight is followed by a fresh one', async ($, on) => {
  const problems: Problem[] = []
  const clock = mock.clock(on)
  mock.store(on)
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('session.surfaces', () => ({ value: ['terminal'] }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: ['engine'] })
  })
  on('tool.call', () => ({ result: {}, text: 'ok' }))
  // The doctor started at session start is still running when setup writes; it answers with what it saw before.
  let doctorRuns = 0
  let began = () => {}
  const firstBegan = new Promise<void>(resolve => (began = resolve))
  let release = () => {}
  const released = new Promise<void>(resolve => (release = resolve))
  on('process.spawn', async function* (_, e) {
    const args = e.argv.slice(1)
    if (args[0] === 'doctor') {
      doctorRuns += 1
      const seen = doctorRuns === 1 ? [] : [...problems]
      if (doctorRuns === 1) {
        began()
        await released
      }
      yield { stream: 'stdout' as const, text: JSON.stringify(seen) }
      return { value: { code: 0, signal: null } }
    }
    yield { stream: 'stdout' as const, text: args[0] === '--binary-path' ? '/built/xcrew\n' : '{}' }
    return { value: { code: 0, signal: null } }
  })
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await firstBegan
  problems.push(STALE)
  await $.tool.call({ tool: 'Bash', command: 'xcrew setup' } as never)
  release()
  await clock.settle()
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /restart Claude Code to load it/ })).toBeDefined()
  await ui.unmount()
})

/** A doctor that can't run, as while the CLI builds, isn't run again: the report says so, and the band reads it next prompt. */
test('/xcrew doctor that gets no answer says so without running the checks again', async ($, on) => {
  let fails = false
  const { calls, clock } = sessionWith(on, [PIN], () => fails)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  fails = true
  const before = calls.length
  const ran = await runCommand($, 'xcrew', 'doctor')
  expect(String(ran.text)).toContain("couldn't run")
  // The CLI's own wrapper may ask its shim once more; nothing runs the doctor in another form.
  const after = calls.slice(before).filter(call => call.args[0] === 'doctor')
  expect(after.length).toBeGreaterThan(0)
  expect(after.every(call => call.args.includes('--text-and-problems'))).toBe(true)
})

const NOT_GENERATED: Problem = { status: 'warn', id: 'mobilebuildmcp/project-config', message: "the config points at App.generated.xcworkspace, which isn't generated in this checkout yet: run `tuist install && tuist generate --no-open` from the project's root" }

/** The field report: the session generated the workspace after the doctor ran, then tested against it. */
test('a passed test against a workspace the doctor called missing takes its warning off the band', async ($, on) => {
  const problems = [NOT_GENERATED]
  const { clock } = sessionWith(on, problems, () => false, [{ ok: true, detail: '3 passed' }])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  problems.splice(0)
  await clock.advance(3 * 60_000 + 31_000)
  await $.tool.call({ tool: 'mcp__MobileBuildMCP__test_sim' } as never)
  await clock.settle()

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /isn't generated in this checkout yet/ })).toBeUndefined()
  await ui.unmount()
})

test('a failed test leaves the band clean of the doctor when it was clean, and asks the doctor nothing', async ($, on) => {
  const { calls, clock } = sessionWith(on, [], () => false, [{ ok: false, detail: 'AppTests.swift:3 failed' }])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const doctorRuns = () => calls.filter(call => call.args[0] === 'doctor').length
  expect(doctorRuns()).toBe(1)
  await $.tool.call({ tool: 'mcp__MobileBuildMCP__test_sim' } as never)
  await clock.settle()
  expect(doctorRuns()).toBe(1)
})

test('a warning still true after a run stays on the band, read again once for the run', async ($, on) => {
  const { calls, clock } = sessionWith(on, [NOT_GENERATED], () => false, [{ ok: false, detail: 'the workspace does not exist' }])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  const doctorRuns = () => calls.filter(call => call.args[0] === 'doctor').length
  expect(doctorRuns()).toBe(1)
  await $.tool.call({ tool: 'mcp__plugin_xcrew_MobileBuildMCP__build_sim' } as never)
  await clock.settle()
  expect(doctorRuns()).toBe(2)

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /isn't generated in this checkout yet/ })).toBeDefined()
  await ui.unmount()
})

test('a generate run from the shell reads the doctor again while a warning stands', async ($, on) => {
  const problems = [NOT_GENERATED]
  const { clock } = sessionWith(on, problems)
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  problems.splice(0)
  await $.tool.call({ tool: 'Bash', command: 'tuist install && tuist generate --no-open' } as never)
  await clock.settle()

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /isn't generated in this checkout yet/ })).toBeUndefined()
  await ui.unmount()
})

const NO_WORKTREE_CONFIG: Problem = { status: 'fail', id: 'mobilebuildmcp/project-config', message: "no .mobilebuildmcp/config.yaml in this worktree: /xcrew setup --worktree writes it from the main checkout's" }

/** A worktree's session start writes its config in the background, which may land after the doctor read beside it. */
test('a worktree config written after the session-start read leaves the band at the next run\'s end', async ($, on) => {
  const problems = [NO_WORKTREE_CONFIG]
  const { clock } = sessionWith(on, problems, () => false, [{ ok: true, detail: '3 passed' }])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  problems.splice(0)
  await $.tool.call({ tool: 'mcp__MobileBuildMCP__build_sim' } as never)
  await clock.settle()

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /no \.mobilebuildmcp\/config\.yaml in this worktree/ })).toBeUndefined()
  await ui.unmount()
})

test('a run whose result the CLI couldn\'t read still reads a standing warning again, as it ended', async ($, on) => {
  const problems = [NOT_GENERATED]
  const { clock } = sessionWith(on, problems, () => false, [{ ok: true, isUnread: true, notes: [] }])
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
  problems.splice(0)
  await $.tool.call({ tool: 'mcp__MobileBuildMCP__build_sim' } as never)
  await clock.settle()

  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /isn't generated in this checkout yet/ })).toBeUndefined()
  await ui.unmount()
})
