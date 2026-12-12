/**
 * What xcrew starts in each flow, counted: the CLI calls the mod makes before a build or test call reaches its server,
 * while it runs, and after it, and how often it calls the server. Each literal is the count. A change to one is a
 * change to what xcrew costs, a decision for review, not a test to bring up to date.
 */
import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On } from 'claude-code'
import type { Report } from './cli'
import { callTool, mapStore, stubCli, submitPrompt, type CliCall } from './testing'

const LOG = '/workspaces/App/logs/test_sim.log'

/** A CLI call as a label: its arguments without the times and paths that change with the clock. */
const label = (call: CliCall) => call.args.filter((arg, index, args) => !/^\d+$/.test(arg) && arg !== '--expected' && args[index - 1] !== '--log' && arg !== '--log').join(' ')

/** How many calls each label had, in the order first seen. */
function tally(calls: readonly CliCall[]): Record<string, number> {
  const counted: Record<string, number> = {}
  for (const call of calls) counted[label(call)] = (counted[label(call)] ?? 0) + 1
  return counted
}

/** A terminal session in a classic project whose CLI answers `reports` in turn, and whose calls the server answers after `callMs`. */
function flow(on: On, { reports = [{ ok: true, tests: 40 }] as Partial<Report>[], callMs = 30_000, text = "the server's result" } = {}) {
  const clock = mock.clock(on, { now: Date.UTC(2026, 11, 12, 10, 0) })
  mapStore(on)
  on('session.surfaces', () => ({ value: ['terminal'] }))
  for (const event of ['ui.toast', 'ui.invalidate', 'ui.status'] as const) on(event, () => ({ value: undefined }))
  on('ui.notify', () => ({ value: { isSent: true, channel: 'terminal_bell' } }))
  on('ui.render', ($, e) => $.ui.resolve(e).Text({ children: ['drawn'] }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('tool.register', (_, e) => ({ value: { tool: `mcp__xcrew__${e.name}` } }))
  on('prompt.submit', (_, e) => ({ text: e.text, ...(e.context ? { context: e.context } : {}), origin: e.origin }))
  const cli = stubCli(on, { reports, phase: () => ({ log: LOG, phase: 'testing', scheme: 'App' }), project: args => ({ isGenerated: false, root: '/work/App', ...(args.includes('--profiles') ? { scheme: 'App' } : {}) }) })
  const server: { from: number; to?: number }[] = []
  on('tool.call', async () => {
    const call: { from: number; to?: number } = { from: cli.length }
    server.push(call)
    await clock.advance(callMs)
    call.to = cli.length
    return { result: {}, text }
  })
  return { clock, cli, server }
}

/** A flow's CLI calls: before the server's call, while it runs, after it until the result returns, after that, and the server's calls. */
async function steps(run: () => Promise<unknown>, cli: CliCall[], server: { from: number; to?: number }[], clock: { settle: () => Promise<void> }) {
  const from = cli.length
  const calls = server.length
  await run()
  const returned = cli.length
  await clock.settle()
  const own = server[calls]
  const [at, to] = own ? [own.from, own.to ?? returned] : [returned, returned]
  return { before: tally(cli.slice(from, at)), during: tally(cli.slice(at, to)), after: tally(cli.slice(to, returned)), offPath: tally(cli.slice(returned)), serverCalls: server.length - calls }
}


const BUILD = 'mcp__MobileBuildMCP__build_sim'
const TEST = 'mcp__MobileBuildMCP__test_sim'

async function started($: Engine, clock: { settle: () => Promise<void> }) {
  await $.session.start({ cwd: '/work/App', surface: 'terminal', isInteractive: true })
  await clock.settle()
}

test('a session start asks the shim for its build, the Xcode it runs and the doctor, and the server nothing', async ($, on) => {
  const { clock, cli, server } = flow(on)
  await started($, clock)
  // Three asks of the shim race at the start: the background build's, the doctor's and the Xcode's.
  expect(tally(cli)).toEqual({ '--binary-path': 3, 'project --xcode': 1, 'doctor --problems --json': 1 })
  expect(server).toEqual([])
})

test("a conversation's first build reads the project's profiles and branch, then one report", async ($, on) => {
  const { clock, cli, server } = flow(on)
  await started($, clock)
  expect(await steps(() => callTool($, BUILD, {}), cli, server, clock)).toEqual({
    before: { 'project --xcode': 1, 'project --profiles': 1, 'project --branch': 1, runs: 1 },
    during: { 'phase --tool build_sim --since': 30, 'runs --since': 6 },
    after: { 'report --server MobileBuildMCP --kind build': 1, 'runs --overlapped --since --until': 1, 'project --profiles': 1 },
    offPath: {},
    serverCalls: 1,
  })
})

test('a build after that reads the Xcode and the other worktrees first, one report after', async ($, on) => {
  const { clock, cli, server } = flow(on)
  await started($, clock)
  await steps(() => callTool($, BUILD, {}), cli, server, clock)
  expect(await steps(() => callTool($, BUILD, {}), cli, server, clock)).toEqual({
    before: { 'project --xcode': 1, 'runs --since': 1 },
    during: { 'phase --tool build_sim --since': 30, 'runs --since': 6 },
    after: { 'report --server MobileBuildMCP --kind build': 1, 'runs --overlapped --since --until': 1 },
    offPath: {},
    serverCalls: 1,
  })
})

/** The band redraws once a second: one phase read a second for the run, and one read of the other worktrees each 5 s. */
test('while a 30 s run goes, the band reads its phase 30 times and the other worktrees 6 times', async ($, on) => {
  const { clock, cli, server } = flow(on, { callMs: 30_000 })
  await started($, clock)
  const ran = await steps(() => callTool($, TEST, {}), cli, server, clock)
  expect(ran.during).toEqual({ 'phase --tool test_sim --since': 30, 'runs --since': 6 })
})

test('a test run reads the branch before and after it, and asks for its bundles to be tidied', async ($, on) => {
  const { clock, cli, server } = flow(on)
  await started($, clock)
  await steps(() => callTool($, BUILD, {}), cli, server, clock)
  expect(await steps(() => callTool($, TEST, {}), cli, server, clock)).toEqual({
    before: { 'project --xcode': 1, 'runs --since': 1, 'project --branch': 1 },
    during: { 'phase --tool test_sim --since': 30, 'runs --since': 6 },
    after: { 'report --server MobileBuildMCP --kind test': 1, 'runs --overlapped --since --until': 1, 'project --branch': 1, tidy: 1 },
    offPath: {},
    serverCalls: 1,
  })
})

test("a scope's second full run reads which tests the change can break, once", async ($, on) => {
  const { clock, cli, server } = flow(on)
  await started($, clock)
  await steps(() => callTool($, TEST, {}), cli, server, clock)
  const second = await steps(() => callTool($, TEST, {}), cli, server, clock)
  const third = await steps(() => callTool($, TEST, {}), cli, server, clock)
  expect(second.before).toEqual({ 'project --xcode': 1, 'runs --since': 1, 'project --branch': 1, affected: 1 })
  expect(third.before).toEqual({ 'project --xcode': 1, 'runs --since': 1, 'project --branch': 1 })
})

test('a prompt you send reads the other worktrees and asks the shim for its build again', async ($, on) => {
  const { clock, cli } = flow(on)
  await started($, clock)
  const from = cli.length
  await submitPrompt($, 'go on')
  await clock.settle()
  expect(tally(cli.slice(from))).toEqual({ '--binary-path': 1, runs: 1 })
})

test("the Xcode MCP's build and test follow no log: no phase read while they run", async ($, on) => {
  const { clock, cli, server } = flow(on)
  await started($, clock)
  await steps(() => callTool($, BUILD, {}), cli, server, clock)
  expect(await steps(() => callTool($, 'mcp__xcode__BuildProject', {}), cli, server, clock)).toEqual({
    before: { 'runs --since': 1 },
    during: { 'runs --since': 6 },
    after: { 'report --server xcode --kind build': 1, 'runs --overlapped --since --until': 1 },
    offPath: {},
    serverCalls: 1,
  })
  expect(await steps(() => callTool($, 'mcp__xcode__RunAllTests', {}), cli, server, clock)).toEqual({
    before: { 'runs --since': 1, 'project --branch': 1 },
    during: { 'runs --since': 6 },
    after: { 'report --server xcode --kind test': 1, 'runs --overlapped --since --until': 1, 'project --branch': 1 },
    offPath: {},
    serverCalls: 1,
  })
})

const TASK = 'k4q5tm9v2'
/** What a call Claude Code moved to the background answers with (Claude Code 2.1.314, docs/findings.md). */
const HANDLE = `MCP tool "plugin:xcrew:MobileBuildMCP/test_sim" is still running after 120s. It was moved to the background as task ${TASK} and keeps running; you'll receive a notification with the result when it completes.`
const NOTIFICATION = `<task-notification>\n<task-id>${TASK}</task-id>\n<status>completed</status>\n<summary>MCP task ${TASK} (plugin:xcrew:MobileBuildMCP/test_sim) completed.</summary>\n<result>\nthe server's result\n</result>\n</task-notification>`

test('a run moved to the background is followed once a second until its notification, which reads it once', async ($, on) => {
  const { clock, cli } = flow(on, { reports: [{ ok: true, isUnread: true, backgroundTask: TASK, notes: [] }, { ok: true, tests: 40 }], callMs: 5_000, text: HANDLE })
  await started($, clock)
  const from = cli.length
  await callTool($, TEST, {})
  const returned = cli.length
  await clock.advance(60_000)
  const ticked = cli.length
  await $.prompt.submit({ text: NOTIFICATION, wait: false, origin: { kind: 'task-notification' } })
  await clock.settle()
  const notified = cli.length
  await clock.advance(10_000)
  expect(tally(cli.slice(from, returned))).toEqual({ 'project --xcode': 1, 'project --profiles': 2, 'project --branch': 2, runs: 1, 'phase --tool test_sim --since': 5, 'runs --since': 1, 'report --server MobileBuildMCP --kind test': 1 })
  expect(tally(cli.slice(returned, ticked))).toEqual({ 'phase --tool test_sim --since': 60, 'runs --since': 12 })
  expect(tally(cli.slice(ticked, notified))).toEqual({ 'report --server MobileBuildMCP --kind test --passed --notification': 1, 'runs --overlapped --since --until': 1, 'project --branch': 1, tidy: 1, 'runs --since': 1 })
  // Once the notification ends it, the run is read no more.
  expect(tally(cli.slice(notified))).toEqual({ 'runs --since': 1 })
})
