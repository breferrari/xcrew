import { expect, mock, test } from 'claude-code/testing'
import type { On, ToolCallResult } from 'claude-code'
import { callTool, stubCli, type CliCall } from './testing'
import { isUndone, marked } from './regenerate'

const GENERATE = 'tuist generate --no-open --path ios'
const MANIFEST = '/work/App/ios/Project.swift'
const DEPENDENCIES = '/work/App/ios/Tuist/Package.swift'

/**
 * A Tuist project whose CLI names `GENERATE` for an edit to `MANIFEST` and nothing for any other file, and gives each
 * file's hash by how far edits have moved it: an edit from `a` to `b` or a Write moves it on, one from `b` to `a` back. Beneath
 * the mod, every tool answers, a Bash command fails when `failing` holds it, a call is refused when `beneath.denies` says
 * so, and a build waits on `beneath.building`.
 */
function tuistProject(on: On, failing: string[] = [], beneath: { hold?: () => Promise<void>; denies?: (tool: string) => boolean; building?: () => Promise<void> } = {}): CliCall[] {
  mock.store(on)
  const versions = new Map<string, number>()
  const hashArgument = (args: readonly string[]) => args[args.indexOf('--hash') + 1] ?? ''
  const calls = stubCli(on, {
    project: async args => {
      if (args.includes('--hash')) await beneath.hold?.()
      return {
        isGenerated: true,
        ...(args.includes('--manifest') && [MANIFEST, DEPENDENCIES].some(file => args.includes(file)) ? { generate: GENERATE, app: 'ios' } : {}),
        ...(args.includes('--hash') ? { hash: `v${versions.get(hashArgument(args)) ?? 0}` } : {}),
      }
    },
  })
  on('tool.call', async (_, e) => {
    if (beneath.denies?.(e.tool)) return { deny: 'The person denied this call.' }
    if (e.tool.endsWith('build_sim')) await beneath.building?.()
    if (e.tool === 'Bash' && failing.includes(e.command)) return { isError: true, result: 'Exit code 1', text: 'Exit code 1' }
    // An undo the edit tools don't see, as git makes one.
    if (e.tool === 'Bash' && e.command === RESTORE) versions.set(MANIFEST, 0)
    if (e.tool === 'Edit') versions.set(e.file_path, (versions.get(e.file_path) ?? 0) + (e.new_string === 'a' ? -1 : 1))
    if (e.tool === 'Write') versions.set(e.file_path, (versions.get(e.file_path) ?? 0) + 1)
    return { result: {}, text: 'done' }
  })
  return calls
}

const RESTORE = 'git checkout -- ios/Project.swift'
const editManifest = (tool: Parameters<typeof callTool>[0]) => callTool(tool, 'Edit', { file_path: MANIFEST, old_string: 'a', new_string: 'b' })
const undoEdit = (tool: Parameters<typeof callTool>[0]) => callTool(tool, 'Edit', { file_path: MANIFEST, old_string: 'b', new_string: 'a' })
const build = (tool: Parameters<typeof callTool>[0], name = 'mcp__plugin_xcrew_MobileBuildMCP__build_sim') => callTool(tool, name)
const contextOf = (result: ToolCallResult) => (result.context ?? []).join('\n')

test('a build MobileBuildMCP forwards to the Xcode MCP is noted after a manifest edit too', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  const built = await callTool($, 'mcp__MobileBuildMCP__xcode_ide_call_tool', { remoteTool: 'BuildProject', arguments: '{}' })
  expect(built.deny).toBeUndefined()
  expect(contextOf(built)).toContain(`\`${GENERATE}\``)
})

/** An edit undone leaves the manifests as the last generate read them: nothing to generate, so nothing is noted. */
test('a manifest edit undone before the build leaves the build without a line', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await undoEdit($)
  expect(contextOf(await build($))).not.toContain(GENERATE)
})

/** Undone, then edited again: the manifests differ from the last generate's once more. */
test('an edit made again after an undo is noted again', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await undoEdit($)
  await editManifest($)
  expect(contextOf(await build($))).toContain(GENERATE)
})

/** An undo that leaves the manifests as the last generate read them asks for no generate. */
test('the undo itself says the next build needs no generate', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  const undone = await undoEdit($)
  expect(contextOf(undone)).toBe("xcrew: this edit puts the project's manifests back as the last generate read them, so the next build or test needs no generate.")
})

/** Of two edited files, one undone leaves the other's edit standing. */
test('an app with one of two edits undone is still noted', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Edit', { file_path: DEPENDENCIES, old_string: 'a', new_string: 'b' })
  await undoEdit($)
  expect(contextOf(await build($))).toContain(GENERATE)
})

/**
 * An edit made while a build reads the hashes is kept: what was undone goes, not what the build read before. The undo is
 * one the edit tools don't see, so the build is what finds it.
 */
test('an edit made while a build reads the hashes is noted on that build', async ($, on) => {
  let release = () => {}
  let reached = () => {}
  let holding = false
  const held = new Promise<void>(resolve => (release = resolve))
  const reading = new Promise<void>(resolve => (reached = resolve))
  tuistProject(on, [], { hold: () => (holding ? (reached(), held) : Promise.resolve()) })
  await editManifest($)
  await callTool($, 'Bash', { command: RESTORE })
  holding = true
  const building = build($)
  await reading
  holding = false
  await callTool($, 'Edit', { file_path: DEPENDENCIES, old_string: 'a', new_string: 'b' })
  release()
  expect(contextOf(await building)).toContain(GENERATE)
})

/** A mark an older mod saved names no file: its edit can't be told undone, and a later file's hash doesn't change that. */
test('a mark without files keeps its edit standing when a file is added to it', () => {
  const stale = marked({ marks: [{ app: 'ios', generate: GENERATE }] }, { app: 'ios', generate: GENERATE }, { path: DEPENDENCIES, before: 'v0' })
  const mark = stale.marks[0]
  expect(mark && isUndone(mark, { [DEPENDENCIES]: 'v0' })).toBe(false)
})

test('the first build after an edit runs, says why, and the next one runs plainly', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  const first = await build($)
  expect(first.deny).toBeUndefined()
  expect(contextOf(first)).toContain(`xcrew: \`${GENERATE}\` hasn't run in this session since a manifest edit, so this may have built the project as it was, unless the person or a project's own hook or script regenerated it.`)
  // The mark is gone: the person may have generated in their own terminal, which the mod can't see.
  expect(contextOf(await build($))).not.toContain(GENERATE)
})

test('the edit itself says the generated project changes only after the command', async ($, on) => {
  tuistProject(on)
  const edited = await editManifest($)
  expect(contextOf(edited)).toBe(`xcrew: this is one of the project's manifests, so the generated project changes only once \`${GENERATE}\` runs from the project's root. A project's own hook or script may also run it when a build starts; xcrew sees it only when Claude runs it.`)
})

test('a generate that succeeds clears the mark, so the build carries no line', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Bash', { command: `cd /work/App && ${GENERATE}` })
  expect(contextOf(await build($))).not.toContain(GENERATE)
})

test('a generate that fails leaves the mark, so the build is still noted', async ($, on) => {
  tuistProject(on, [GENERATE])
  await editManifest($)
  await callTool($, 'Bash', { command: GENERATE })
  expect(contextOf(await build($))).toContain(GENERATE)
})

test('a generate sent to the background clears nothing: it has not finished when the call returns', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Bash', { command: GENERATE, run_in_background: true })
  expect(contextOf(await build($))).toContain(GENERATE)
})

test('Write marks the project as Edit does, and test runs are noted under either registration', async ($, on) => {
  tuistProject(on)
  await callTool($, 'Write', { file_path: MANIFEST, content: 'import ProjectDescription' })
  expect(contextOf(await build($, 'mcp__xcode__RunAllTests'))).toContain(GENERATE)
  await callTool($, 'Write', { file_path: MANIFEST, content: 'import ProjectDescription' })
  expect(contextOf(await build($, 'mcp__plugin_xcrew_xcode__BuildProject'))).toContain(GENERATE)
})

test('an edit to a file no generator reads marks nothing, and only names a manifest might have are asked about', async ($, on) => {
  const calls = tuistProject(on)
  await callTool($, 'Edit', { file_path: '/work/App/ios/App/ContentView.swift', old_string: 'a', new_string: 'b' })
  // A source file named like a manifest is asked about, and the CLI says it isn't one.
  await callTool($, 'Edit', { file_path: '/work/App/ios/App/Models/Project.swift', old_string: 'a', new_string: 'b' })
  expect(contextOf(await build($))).not.toContain(GENERATE)
  expect(calls.filter(call => call.args.includes('--manifest')).map(call => call.args.at(-1))).toEqual(['/work/App/ios/App/Models/Project.swift'])
})

test('an edit that failed marks nothing', async ($, on) => {
  mock.store(on)
  stubCli(on, { project: () => ({ isGenerated: true, generate: GENERATE, app: 'ios' }) })
  on('tool.call', (_, e) => (e.tool === 'Edit' ? { isError: true, result: 'String not found', text: 'String not found' } : { result: {} }))
  await editManifest($)
  expect(contextOf(await build($))).not.toContain(GENERATE)
})

test('when the CLI can\'t answer, an edit marks nothing and builds carry no line', async ($, on) => {
  mock.store(on)
  on('process.spawn', async function* () {
    throw new Error('xcrew not built')
  })
  on('tool.call', () => ({ result: {} }))
  const edited = await editManifest($)
  expect(edited.isError).toBeUndefined()
  expect(contextOf(await build($))).not.toContain('since a manifest edit')
})

test('a clean or a launch after a manifest edit runs, and leaves the line for the build', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect(contextOf(await callTool($, 'mcp__MobileBuildMCP__clean'))).not.toContain(GENERATE)
  expect(contextOf(await callTool($, 'mcp__MobileBuildMCP__launch_app_sim'))).not.toContain(GENERATE)
  expect(contextOf(await build($))).toContain(GENERATE)
})

test('a generate piped into another command clears nothing: the pipe\'s status is the last command\'s', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Bash', { command: `${GENERATE} 2>&1 | tail -5` })
  expect(contextOf(await build($))).toContain(GENERATE)
})

test('tools that only read are never noted, however stale the project', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect(contextOf(await callTool($, 'mcp__xcode__GetBuildLog'))).not.toContain(GENERATE)
  expect(contextOf(await build($))).toContain(GENERATE)
})

test('running the app through the Xcode MCP builds it first, so it is noted once too; a launch alone is not', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect(contextOf(await callTool($, 'mcp__xcode__RunProject'))).toContain(GENERATE)
  await editManifest($)
  expect(contextOf(await callTool($, 'mcp__MobileBuildMCP__launch_app_sim'))).not.toContain(GENERATE)
  expect(contextOf(await build($))).toContain(GENERATE)
})

/** Refused beneath the mod, as by a project's own hook or the person, the build said nothing: the next one carries the line. */
test('a build refused beneath the mod keeps the mark, so the next build carries the line', async ($, on) => {
  let denies = true
  tuistProject(on, [], { denies: tool => denies && tool.endsWith('build_sim') })
  await editManifest($)
  const refused = await build($)
  expect(refused.deny).toBe('The person denied this call.')
  denies = false
  expect(contextOf(await build($))).toContain(GENERATE)
})

test('an edit made while a build runs keeps its mark for the next build', async ($, on) => {
  let release = () => {}
  let reached = () => {}
  let holding = true
  const held = new Promise<void>(resolve => (release = resolve))
  const running = new Promise<void>(resolve => (reached = resolve))
  tuistProject(on, [], { building: () => (holding ? ((holding = false), reached(), held) : Promise.resolve()) })
  await editManifest($)
  const building = build($)
  await running
  await callTool($, 'Edit', { file_path: DEPENDENCIES, old_string: 'a', new_string: 'b' })
  release()
  expect(contextOf(await building)).toContain(GENERATE)
  expect(contextOf(await build($))).toContain(GENERATE)
})

// MARK: Two Tuist apps in one repository

/** Each app's manifests, by the file edited, as the CLI answers for them. */
const APPS = {
  a: { file: '/work/Repo/apps/a/Project.swift', app: 'apps/a', generate: 'tuist generate --no-open --path apps/a' },
  b: { file: '/work/Repo/apps/b/Project.swift', app: 'apps/b', generate: 'tuist generate --no-open --path apps/b' },
  bDependencies: { file: '/work/Repo/apps/b/Tuist/Package.swift', app: 'apps/b', generate: 'tuist install --path apps/b && tuist generate --no-open --path apps/b' },
} as const

/** A repository with two Tuist apps: the CLI names each app and its generate for an edit to its manifests. */
function twoApps(on: On): void {
  mock.store(on)
  stubCli(on, {
    project: args => {
      const edited = Object.values(APPS).find(app => args.includes(app.file))
      return { isGenerated: true, ...(edited ? { generate: edited.generate, app: edited.app } : {}) }
    },
  })
  on('tool.call', () => ({ result: {}, text: 'done' }))
}

const edit = (tool: Parameters<typeof callTool>[0], app: keyof typeof APPS) => callTool(tool, 'Edit', { file_path: APPS[app].file, old_string: 'a', new_string: 'b' })
const editBoth = async (tool: Parameters<typeof callTool>[0]) => {
  await edit(tool, 'a')
  await edit(tool, 'b')
}

test('with both apps edited, the line names each app\'s generate', async ($, on) => {
  twoApps(on)
  await editBoth($)
  const built = await build($)
  expect(contextOf(built)).toContain(`xcrew: \`${APPS.a.generate}\` and \`${APPS.b.generate}\` haven't run in this session since a manifest edit, so this may have built the project as it was, unless the person or a project's own hook or script regenerated it.`)
})

test('generating one app leaves the other\'s mark', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: APPS.b.generate })
  const built = await build($)
  expect(contextOf(built)).toContain(APPS.a.generate)
  expect(contextOf(built)).not.toContain(APPS.b.generate)
})

test('generating each app in turn clears both marks', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: APPS.b.generate })
  await callTool($, 'Bash', { command: APPS.a.generate })
  const built = await build($)
  expect(contextOf(built)).not.toContain(APPS.a.generate)
  expect(contextOf(built)).not.toContain(APPS.b.generate)
})

test('both apps generated in one command clear both marks', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: `${APPS.a.generate} && ${APPS.b.generate}` })
  const built = await build($)
  expect(contextOf(built)).not.toContain(APPS.a.generate)
  expect(contextOf(built)).not.toContain(APPS.b.generate)
})

test('a generate after a cd into one app clears that app\'s mark alone', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: 'cd apps/a && tuist generate --no-open' })
  const built = await build($)
  expect(contextOf(built)).toContain(APPS.b.generate)
  expect(contextOf(built)).not.toContain(APPS.a.generate)
})

test('an app named by its absolute path is the same app', async ($, on) => {
  twoApps(on)
  await edit($, 'a')
  await callTool($, 'Bash', { command: 'tuist generate --no-open --path /work/Repo/apps/a' })
  expect(contextOf(await build($))).not.toContain(APPS.a.generate)
})

test('a generate that names no app may have run in any of them: it clears every mark', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: 'tuist generate --no-open' })
  const built = await build($)
  expect(contextOf(built)).not.toContain(APPS.a.generate)
  expect(contextOf(built)).not.toContain(APPS.b.generate)
})

test('one app keeps one mark: after its dependencies change, the install stays in the command', async ($, on) => {
  twoApps(on)
  await edit($, 'bDependencies')
  await edit($, 'b')
  const built = await build($)
  expect(contextOf(built)).toContain(`\`${APPS.bDependencies.generate}\``)
  expect(contextOf(built)).not.toContain(`\`${APPS.b.generate}\``)
})

// MARK: XcodeGen's included specs

test('an edit to a spec the XcodeGen spec includes marks the project, and other YAML only asks', async ($, on) => {
  mock.store(on)
  const included = '/work/App/targets/App.yml'
  const calls = stubCli(on, { project: args => ({ isGenerated: true, readsYaml: true, ...(args.includes(included) ? { generate: 'xcodegen generate', app: '' } : {}) }) })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  await callTool($, 'Edit', { file_path: '/work/App/.github/workflows/ci.yml', old_string: 'a', new_string: 'b' })
  expect(contextOf(await build($))).not.toContain('xcodegen generate')
  await callTool($, 'Edit', { file_path: included, old_string: 'a', new_string: 'b' })
  expect(contextOf(await build($))).toContain('`xcodegen generate`')
  // The CLI decides for every YAML file: a spec can include another by any name.
  expect(calls.filter(call => call.args.includes('--manifest')).map(call => call.args.at(-1))).toEqual(['/work/App/.github/workflows/ci.yml', included])
})

/** Two YAML edits in a project whose CLI answers `project` with `answered`, and the CLI's `project` calls they made. */
async function yamlEdits($: Parameters<typeof callTool>[0], on: On, answered: { isGenerated: boolean }): Promise<string[][]> {
  mock.store(on)
  const calls = stubCli(on, { project: () => answered })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  await callTool($, 'Edit', { file_path: '/work/App/.github/workflows/ci.yml', old_string: 'a', new_string: 'b' })
  await callTool($, 'Write', { file_path: '/work/App/docs/config.yaml', content: 'x' })
  const asked = calls.filter(call => call.args[0] === 'project').map(call => [...call.args])
  expect(contextOf(await build($))).not.toContain('since a manifest edit')
  return asked
}

test('in a Tuist project, a YAML edit asks the CLI once a session whether the project reads YAML, and nothing more', async ($, on) => {
  expect(await yamlEdits($, on, { isGenerated: true })).toEqual([['project']])
})

test('in a project nothing generates, a YAML edit asks the CLI once a session whether the project reads YAML, and nothing more', async ($, on) => {
  expect(await yamlEdits($, on, { isGenerated: false })).toEqual([['project']])
})

test('after a generate, a project XcodeGen now generates has its YAML edits read', async ($, on) => {
  mock.store(on)
  let readsYaml = false
  const calls = stubCli(on, { project: args => ({ isGenerated: readsYaml, ...(readsYaml ? { readsYaml } : {}), ...(args.includes('--manifest') ? { generate: 'xcodegen generate', app: '' } : {}) }) })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  await callTool($, 'Edit', { file_path: '/work/App/project.yml', old_string: 'a', new_string: 'b' })
  readsYaml = true
  await callTool($, 'Bash', { command: 'xcodegen generate' })
  await callTool($, 'Edit', { file_path: '/work/App/project.yml', old_string: 'b', new_string: 'c' })
  expect(calls.filter(call => call.args.includes('--manifest')).map(call => call.args.at(-1))).toEqual(['/work/App/project.yml'])
})

test('a CLI that couldn\'t say whether the project reads YAML is asked again at the next YAML edit', async ($, on) => {
  mock.store(on)
  let fails = true
  const calls = stubCli(on, { project: args => {
    if (fails && args.length === 1) throw new Error('timed out')
    return { isGenerated: true, readsYaml: true, ...(args.includes('--manifest') ? { generate: 'xcodegen generate', app: '' } : {}) }
  } })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  await callTool($, 'Edit', { file_path: '/work/App/project.yml', old_string: 'a', new_string: 'b' })
  fails = false
  await callTool($, 'Edit', { file_path: '/work/App/project.yml', old_string: 'b', new_string: 'c' })
  expect(calls.filter(call => call.args.includes('--manifest')).map(call => call.args.at(-1))).toEqual(['/work/App/project.yml'])
})
