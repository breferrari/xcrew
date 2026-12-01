import { expect, mock, test } from 'claude-code/testing'
import type { On, ToolCallResult } from 'claude-code'
import { callTool, stubCli, type CliCall } from './testing'

/** The CLI's line, whatever it says: the mod passes it on as given. */
const NUDGE = 'offer setup, as the CLI words it'

/** A project whose config has a scheme to build with or not; beneath the mod, every tool answers. */
function project(on: On, hasProfiles: boolean): CliCall[] {
  mock.store(on)
  const calls = stubCli(on, { project: args => (args.includes('--profiles') && !hasProfiles ? { isGenerated: false, setup: NUDGE } : { isGenerated: false }) })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  return calls
}

const contextOf = (result: ToolCallResult) => (result.context ?? []).join('\n')

test('the first MobileBuildMCP build without a profile says to offer setup, and only the first', async ($, on) => {
  project(on, false)
  expect(contextOf(await callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__build_sim'))).toContain(NUDGE)
  expect(contextOf(await callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__test_sim'))).not.toContain(NUDGE)
})

test('a test run under the server\'s own registration says it too', async ($, on) => {
  project(on, false)
  expect(contextOf(await callTool($, 'mcp__MobileBuildMCP__test_sim'))).toContain(NUDGE)
})

test('with a profile that names a scheme, a build says nothing of setup', async ($, on) => {
  project(on, true)
  expect(contextOf(await callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__build_sim'))).not.toContain(NUDGE)
})

test('the Xcode MCP\'s builds and MobileBuildMCP\'s reads ask nothing', async ($, on) => {
  const calls = project(on, false)
  expect(contextOf(await callTool($, 'mcp__plugin_xcrew_xcode__BuildProject'))).not.toContain(NUDGE)
  expect(contextOf(await callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__list_schemes'))).not.toContain(NUDGE)
  expect(calls.filter(call => call.args.includes('--profiles'))).toHaveLength(0)
})

test('builds started together say it once', async ($, on) => {
  project(on, false)
  const results = await Promise.all([callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__build_sim'), callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__test_sim')])
  expect(results.filter(result => contextOf(result).includes(NUDGE))).toHaveLength(1)
})

test('an Xcode MCP build proxied through MobileBuildMCP isn\'t one of MobileBuildMCP\'s, so it asks nothing', async ($, on) => {
  const calls = project(on, false)
  expect(contextOf(await callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__xcode_tools_BuildProject'))).not.toContain(NUDGE)
  expect(calls.filter(call => call.args.includes('--profiles'))).toHaveLength(0)
})

/** A first build refused before it ran, as the stale-project check refuses one after a manifest edit, leaves the offer for the next. */
test('a first build refused before it ran keeps the offer for the build that runs', async ($, on) => {
  mock.store(on)
  const manifest = '/work/App/Project.swift'
  stubCli(on, {
    project: args =>
      args.includes('--profiles')
        ? { isGenerated: true, setup: NUDGE }
        : { isGenerated: true, ...(args.includes('--manifest') && args.includes(manifest) ? { generate: 'tuist generate --no-open', app: '' } : {}) },
  })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  await callTool($, 'Edit', { file_path: manifest, old_string: 'a', new_string: 'b' })
  const refused = await callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__build_sim')
  expect(refused.deny).toContain('tuist generate --no-open')
  expect(contextOf(await callTool($, 'mcp__plugin_xcrew_MobileBuildMCP__build_sim'))).toContain(NUDGE)
})
