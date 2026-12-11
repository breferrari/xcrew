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

/** A call the project's own `PreToolUse` hook blocks never runs, as one refused at the check. */
test('a build the project\'s own PreToolUse hook blocks keeps no run', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }) })
  on('classic.PreToolUse', () => ({ deny: 'a package host is unreachable' }))
  on('tool.call', () => ({ result: {}, text: 'done' }))
  const result = await callTool($, BUILD)
  expect(result.deny).toBeUndefined()
  expect(result.isError).toBe(true)
  expect(String(result.text)).toContain('a package host is unreachable')
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
})

/** A build that ran and failed is still read: only a call Claude Code never ran is left. */
test('a build that failed on its own is still reported', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }), reports: [{ ok: false, detail: 'error: no such module' }] })
  on('tool.call', () => ({ isError: true, result: 'Error: Build failed', text: 'Build failed: PreToolUse:x hook error is not at the start' }))
  await callTool($, BUILD)
  expect(calls.some(call => call.args[0] === 'report')).toBe(true)
})

/**
 * A call the person refuses at the permission prompt, or a permission rule denies, never runs: Claude Code raises no
 * `tool.run` for it (docs/findings.md, *A generate the mod doesn't see*). A test plays the person's no as a
 * `PermissionRequest` hook's deny.
 */
test('a build refused at the permission prompt keeps no run', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }) })
  on('tool.check', () => ({ decision: 'ask' }))
  on('classic.PermissionRequest', () => ({ decision: { behavior: 'deny', message: 'not now' } }))
  on('tool.call', () => ({ result: {}, text: 'done' }))
  const result = await callTool($, BUILD)
  expect(result.deny).toBeUndefined()
  expect(result.isError).toBe(true)
  expect(result.text).toBe('not now')
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
})

/** A failure whose text begins as a refusal's does but that ran is still read: only a call that never ran is left. */
test('a build that ran and failed with a refusal\'s words is still reported', async ($, on) => {
  timed(on)
  const calls = stubCli(on, { project: () => ({ isGenerated: false }), reports: [{ ok: false, detail: 'error: denied' }] })
  const text = `Permission to use ${BUILD} denied by plugins other: a script the build ran printed this`
  on('tool.call', () => ({ isError: true, result: `Error: ${text}`, text }))
  await callTool($, BUILD)
  expect(calls.some(call => call.args[0] === 'report')).toBe(true)
})
