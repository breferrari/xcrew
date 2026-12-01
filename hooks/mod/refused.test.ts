import { expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import { callTool, stubCli } from './testing'

/** A session that times its builds: a clock, a store and somewhere to show a run. */
function timed(on: On): void {
  mock.clock(on)
  mock.store(on)
  on('session.surfaces', () => ({ value: ['vscode'] }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
}

const BUILD = 'mcp__plugin_xcrew_MobileBuildMCP__build_sim'

/**
 * A call something below the mod refused never reached its server: xcrew asks for no report of it, so it keeps no run,
 * no outcome on the band and no time (docs/findings.md, *A generate the mod doesn't see*).
 */
test('a build another plugin refuses when Claude Code checks it keeps no run', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }) })
  on('tool.check', () => ({ decision: 'deny', reason: 'not on this machine' }))
  on('tool.call', () => ({ result: {}, text: 'done' }))
  const result = await callTool($, BUILD)
  // Claude reads Claude Code's own refusal, not one in xcrew's name.
  expect(result.deny).toBeUndefined()
  expect(result.isError).toBe(true)
  expect(String(result.text)).toContain('not on this machine')
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
})

/** Claude Code's text for a call a `PreToolUse` hook blocked with exit 2, as docs/findings.md records it. */
test('a build the project\'s own PreToolUse hook blocks keeps no run', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }) })
  const blocked = `PreToolUse:${BUILD} hook error: [bash "$CLAUDE_PROJECT_DIR/.claude/hooks/prebuild.sh"]: a package host is unreachable`
  on('tool.call', () => ({ isError: true, result: `Error: ${blocked}`, text: blocked }))
  const result = await callTool($, BUILD)
  expect(result.deny).toBeUndefined()
  expect(result.text).toBe(blocked)
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
})

/** A build that ran and failed is still read: only a refusal's own words mark a call that never ran. */
test('a build that failed on its own is still reported', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }), reports: [{ ok: false, detail: 'error: no such module' }] })
  on('tool.call', () => ({ isError: true, result: 'Error: Build failed', text: 'Build failed: PreToolUse:x hook error is not at the start' }))
  await callTool($, BUILD)
  expect(calls.some(call => call.args[0] === 'report')).toBe(true)
})

/** Claude Code's text for a call another plugin refused at the check, as docs/findings.md records it: a plugin ahead of xcrew may refuse it before xcrew's check runs. */
test('a build another plugin refused before xcrew could check it keeps no run', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }) })
  const refused = `Permission to use ${BUILD} denied by plugins other: not on this machine`
  on('tool.call', () => ({ isError: true, result: `Error: ${refused}`, text: refused }))
  const result = await callTool($, BUILD)
  expect(result.text).toBe(refused)
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
})
