import { expect, mock, test } from 'claude-code/testing'
import type { On, ToolCallResult } from 'claude-code'
import { callTool, checkTool, stubCli, valueAfter, type CliCall } from './testing'
import { isUndone, marked } from './regenerate'

const GENERATE = 'tuist generate --no-open --path ios'
const MANIFEST = '/work/App/ios/Project.swift'
const DEPENDENCIES = '/work/App/ios/Tuist/Package.swift'

/**
 * A Tuist project whose CLI names `GENERATE` for an edit to `MANIFEST` and nothing for any other file, and gives each
 * file's hash by how far edits have moved it: an edit from `a` to `b` or a Write moves it on, one from `b` to `a` back. Beneath
 * the mod, every tool answers, and a Bash command fails when `failing` holds it. With `generated.stamp`, the app has a
 * generate stamp, which `--manifest` and `--stamp` give as it is when asked: a test moves it to stand for a generate the
 * mod doesn't see.
 */
function tuistProject(on: On, failing: string[] = [], hashes: { hold?: () => Promise<void> } = {}, generated: { stamp?: string } = {}): CliCall[] {
  mock.store(on)
  const versions = new Map<string, number>()
  const calls = stubCli(on, {
    project: async args => {
      if (args.includes('--hash')) await hashes.hold?.()
      const stamp = generated.stamp === undefined ? {} : { stamp: generated.stamp }
      return {
        isGenerated: true,
        ...(args.includes('--manifest') && [MANIFEST, DEPENDENCIES].some(file => args.includes(file)) ? { generate: GENERATE, app: 'ios', ...stamp } : {}),
        ...(args.includes('--hash') ? { hash: `v${versions.get(valueAfter(args, '--hash') ?? '') ?? 0}` } : {}),
        ...(valueAfter(args, '--stamp') === 'ios' ? stamp : {}),
      }
    },
  })
  on('tool.call', (_, e) => {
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
/** Claude Code runs the project's own PreToolUse hooks after a mod's `tool.call` and before `tool.check` (docs/findings.md). */
test('the refusal is decided when Claude Code checks the call, after the project\'s own pre-build hooks', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  const checked = await checkTool($, 'mcp__plugin_xcrew_MobileBuildMCP__build_sim')
  expect(checked).toEqual({ decision: 'deny', reason: expect.stringContaining(`\`${GENERATE}\``) })
})

/** A query of the check, with no call behind it, is answered and changes nothing: the build that follows is still refused. */
test('a check with no call behind it uses up no refusal', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect(await checkTool($, 'mcp__plugin_xcrew_MobileBuildMCP__build_sim', {}, null)).toEqual({ decision: 'deny', reason: expect.stringContaining(GENERATE) })
  expect((await build($)).deny).toContain(GENERATE)
})

/** A generate the mod doesn't see, as a project's own pre-build hook or the person's terminal runs, moves the app's stamp. */
test('a generate the mod did not see since the edit lets the build run, with no note', async ($, on) => {
  const generated = { stamp: '1577836800.5' }
  tuistProject(on, [], {}, generated)
  await editManifest($)
  generated.stamp = '1577836900.25'
  const built = await build($)
  expect(built.deny).toBeUndefined()
  expect(contextOf(built)).not.toContain(GENERATE)
  expect((await build($)).deny).toBeUndefined()
})

/** The stamp is read at each edit: a generate before the latest edit doesn't hold that edit. */
test('an edit made after an unseen generate is refused: the stamp is the one read at the latest edit', async ($, on) => {
  const generated = { stamp: '1577836800.5' }
  tuistProject(on, [], {}, generated)
  await editManifest($)
  generated.stamp = '1577836900.25'
  await callTool($, 'Edit', { file_path: DEPENDENCIES, old_string: 'a', new_string: 'b' })
  expect((await build($)).deny).toContain(GENERATE)
})

/** An app with no workspace yet gets its first stamp from its first generate. */
test('an app never generated before the edit counts as generated once it has a stamp', async ($, on) => {
  const generated = { stamp: '' }
  tuistProject(on, [], {}, generated)
  await editManifest($)
  expect((await build($)).deny).toContain(GENERATE)
  await editManifest($)
  generated.stamp = '1577836900.25'
  expect((await build($)).deny).toBeUndefined()
})

/** An app with a stamp is seen when it's generated, so its refusal doesn't offer the retry that stands in for a generate the mod can't see. */
test('a Tuist app with a generate stamp is refused with the command alone', async ($, on) => {
  tuistProject(on, [], {}, { stamp: '1577836800.5' })
  await editManifest($)
  expect((await build($)).deny).toBe(`xcrew: the project's manifests changed since it was last generated, so this would build the project as it was. It builds as the manifests are once \`${GENERATE}\` has run from the project's root.`)
})

/**
 * App a's edit is refused, a is generated from it, the edit is undone where the edit tools don't see, as git undoes it,
 * and an edit to app b then asks for a refusal again: a's moved stamp can't say the generate came after the undo, so a
 * stays held back with b.
 */
test('a generate before an unseen undo of a refused edit is no sign the app is current', async ($, on) => {
  const stamps: Record<string, string> = { 'apps/a': '1577836800.5', 'apps/b': '1577836800.5' }
  const restore = { command: 'git checkout -- apps/a/Project.swift', file: APPS.a.file }
  twoApps(on, { stamps, hashes: { [APPS.a.file]: 'v0', [APPS.b.file]: 'v0' }, restore })
  await edit($, 'a')
  expect((await build($)).deny).toContain(APPS.a.generate)
  stamps['apps/a'] = '1577836900.25'
  await callTool($, 'Bash', { command: restore.command })
  await edit($, 'b')
  const refused = (await build($)).deny
  expect(refused).toContain(APPS.a.generate)
  expect(refused).toContain(APPS.b.generate)
})

/** Let through after a refusal, a build that something else then refuses still never ran. */
test('a build let through after a refusal and then refused below the mod keeps no run', async ($, on) => {
  const calls = tuistProject(on)
  let refusesElsewhere = false
  on('tool.check', () => (refusesElsewhere ? { decision: 'deny', reason: 'not on this machine' } : { decision: 'allow' }))
  await editManifest($)
  expect((await build($)).deny).toContain(GENERATE)
  refusesElsewhere = true
  const result = await build($)
  expect(String(result.text)).toContain('not on this machine')
  // It never ran, so nothing says it ran without the generate, and the build that does run next still says it.
  expect(contextOf(result)).not.toContain('ran without')
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
  refusesElsewhere = false
  const ran = await build($)
  expect(ran.deny).toBeUndefined()
  expect(contextOf(ran)).toContain('ran without')
})

/** Let through after a refusal, a build the person then refuses at the permission prompt never ran either. */
test('a build let through after a refusal and then refused at the permission prompt keeps its marks', async ($, on) => {
  const calls = tuistProject(on)
  let personSaysNo = false
  on('tool.check', () => (personSaysNo ? { decision: 'ask' } : { decision: 'allow' }))
  on('classic.PermissionRequest', () => ({ decision: { behavior: 'deny', message: 'not now' } }))
  await editManifest($)
  expect((await build($)).deny).toContain(GENERATE)
  personSaysNo = true
  const result = await build($)
  expect(result.text).toBe('not now')
  expect(contextOf(result)).not.toContain('ran without')
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
  personSaysNo = false
  const ran = await build($)
  expect(ran.deny).toBeUndefined()
  expect(contextOf(ran)).toContain('ran without')
})

/** A build let through runs while another app's manifest is edited: only the marks it ran without go. */
test('an edit made while a let-through build runs keeps only the new mark', async ($, on) => {
  let release = () => {}
  let reached = () => {}
  let holding: Promise<void> | undefined
  twoApps(on, { builds: () => (reached(), holding ?? Promise.resolve()) })
  await edit($, 'a')
  expect((await build($)).deny).toContain(APPS.a.generate)
  holding = new Promise<void>(resolve => (release = resolve))
  const atServer = new Promise<void>(resolve => (reached = resolve))
  const running = build($)
  await atServer
  await edit($, 'b')
  holding = undefined
  release()
  expect((await running).deny).toBeUndefined()
  const refused = (await build($)).deny
  expect(refused).toContain(APPS.b.generate)
  expect(refused).not.toContain(APPS.a.generate)
})

/** A refused build never ran: it has no report, outcome or time to keep. */
test('a refused build asks the CLI for no report', async ($, on) => {
  const calls = tuistProject(on)
  await editManifest($)
  expect((await build($)).deny).toContain(GENERATE)
  expect(calls.some(call => call.args[0] === 'report')).toBe(false)
})

test('after a manifest edit the first build is refused with the command that regenerates the project', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  const refused = await build($)
  expect(refused.deny).toContain(`\`${GENERATE}\``)
})

/** Without a stamp, a generate elsewhere goes unseen, so the refusal says the next try goes through. */
test('an app without a generate stamp is refused with the retry it offers', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect((await build($)).deny).toBe(
    `xcrew: the project's manifests changed since it was last generated, so this would build the project as it was. It builds as the manifests are once \`${GENERATE}\` has run from the project's root; if the person regenerated it already, the next try goes through.`,
  )
})

test('a build MobileBuildMCP forwards to the Xcode MCP is refused after a manifest edit too', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  const refused = await callTool($, 'mcp__MobileBuildMCP__xcode_ide_call_tool', { remoteTool: 'BuildProject', arguments: '{}' })
  expect(refused.deny).toContain(`\`${GENERATE}\``)
})

/** An edit undone leaves the manifests as the last generate read them: nothing to generate, so nothing is refused. */
test('a manifest edit undone before the build lets the build run', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await undoEdit($)
  const built = await build($)
  expect(built.deny).toBeUndefined()
  expect(contextOf(built)).not.toContain(GENERATE)
})

/** Undone, then edited again: the manifests differ from the last generate's once more. */
test('an edit made again after an undo is refused again', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await undoEdit($)
  await editManifest($)
  expect((await build($)).deny).toContain(GENERATE)
})

/** Refused, the person may have generated from the edit in their own terminal: an undo then leaves that project stale. */
test('an edit undone after its build was refused still holds the build back', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await build($)
  await undoEdit($)
  expect((await build($)).deny).toContain(GENERATE)
})

/** Held back again after an undo, the refusal says why, and that the next build goes through. */
test('a build held back after an undo says the edit was refused for, so a generate may have run, and the next goes through', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await build($)
  await undoEdit($)
  const refused = await build($)
  expect(refused.deny).toBe(
    `xcrew: the manifest edit a build was refused for is undone, but the project may have been generated from that edit since, in the person's own terminal, so the generated project may still hold it. It builds as the manifests are once \`${GENERATE}\` has run from the project's root; if it wasn't generated, the next try goes through.`,
  )
  expect((await build($)).deny).toBeUndefined()
})

/** An undo that leaves the manifests as the last generate read them asks for no generate. */
test('the undo itself says the next build needs no generate', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  const undone = await undoEdit($)
  expect(contextOf(undone)).toBe("xcrew: this edit puts the project's manifests back as the last generate read them, so the next build or test needs no generate.")
})

/** Of two edited files, one undone leaves the other's edit standing. */
test('an app with one of two edits undone is still refused', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Edit', { file_path: DEPENDENCIES, old_string: 'a', new_string: 'b' })
  await undoEdit($)
  expect((await build($)).deny).toContain(GENERATE)
})

/**
 * An edit made while a build reads the hashes is kept: what was undone goes, not what the build read before. The undo is
 * one the edit tools don't see, so the build is what finds it.
 */
test('an edit made while a build reads the hashes keeps its mark', async ($, on) => {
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
  expect((await building).deny).toContain(GENERATE)
})

/** A mark an older mod saved names no file: its edit can't be told undone, and a later file's hash doesn't change that. */
test('a mark without files keeps its edit standing when a file is added to it', () => {
  const stale = marked({ marks: [{ app: 'ios', generate: GENERATE }], refused: false }, { app: 'ios', generate: GENERATE }, { path: DEPENDENCIES, before: 'v0' })
  const mark = stale.marks[0]
  expect(mark && isUndone(mark, { [DEPENDENCIES]: 'v0' })).toBe(false)
})

test('a second build without a generate goes through, says why, and the next one runs plainly', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await build($)
  const second = await build($)
  expect(second.deny).toBeUndefined()
  expect(contextOf(second)).toBe(
    `xcrew: this ran without \`${GENERATE}\` since a manifest edit, taken as regenerated where xcrew can't see, so it may have built the project as it was.`,
  )
  // The mark is gone: the person may have generated in their own terminal, which the mod can't see.
  const third = await build($)
  expect(third.deny).toBeUndefined()
  expect(contextOf(third)).not.toContain(GENERATE)
})

test('the edit itself says the generated project changes only once the command runs', async ($, on) => {
  tuistProject(on)
  const edited = await editManifest($)
  expect(contextOf(edited)).toBe(`xcrew: this is one of the project's manifests, so the generated project changes only once \`${GENERATE}\` runs from the project's root.`)
})

/** With a generate stamp, a project's own hook running the generate is seen, so the note says it may. */
test('the edit of a stamped app says a project hook may run the command', async ($, on) => {
  tuistProject(on, [], {}, { stamp: '1577836800.5' })
  const edited = await editManifest($)
  expect(contextOf(edited)).toBe(
    `xcrew: this is one of the project's manifests, so the generated project changes only once \`${GENERATE}\` runs from the project's root. A project's own hook or script may run it when a build starts.`,
  )
})

/** A stamped app let through had no generate since the edit, which xcrew would have seen: it built the project as it was. */
test('a stamped app built again without a generate is told it built the project as it was', async ($, on) => {
  tuistProject(on, [], {}, { stamp: '1577836800.5' })
  await editManifest($)
  await build($)
  expect(contextOf(await build($))).toBe(`xcrew: \`${GENERATE}\` hasn't run since a manifest edit, so this built the project as it was.`)
})

test('a generate that succeeds clears the mark, so the build runs', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Bash', { command: `cd /work/App && ${GENERATE}` })
  expect((await build($)).deny).toBeUndefined()
})

test('a generate that fails leaves the mark, so the build is still refused', async ($, on) => {
  tuistProject(on, [GENERATE])
  await editManifest($)
  await callTool($, 'Bash', { command: GENERATE })
  expect((await build($)).deny).toContain(GENERATE)
})

test('a generate sent to the background clears nothing: it has not finished when the call returns', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Bash', { command: GENERATE, run_in_background: true })
  expect((await build($)).deny).toContain(GENERATE)
})

test('Write marks the project as Edit does, and test runs are refused under either registration', async ($, on) => {
  tuistProject(on)
  await callTool($, 'Write', { file_path: MANIFEST, content: 'import ProjectDescription' })
  expect((await build($, 'mcp__xcode__RunAllTests')).deny).toContain(GENERATE)
  await callTool($, 'Write', { file_path: MANIFEST, content: 'import ProjectDescription' })
  expect((await build($, 'mcp__plugin_xcrew_xcode__BuildProject')).deny).toContain(GENERATE)
})

test('an edit to a file no generator reads marks nothing, and only names a manifest might have are asked about', async ($, on) => {
  const calls = tuistProject(on)
  await callTool($, 'Edit', { file_path: '/work/App/ios/App/ContentView.swift', old_string: 'a', new_string: 'b' })
  // A source file named like a manifest is asked about, and the CLI says it isn't one.
  await callTool($, 'Edit', { file_path: '/work/App/ios/App/Models/Project.swift', old_string: 'a', new_string: 'b' })
  expect((await build($)).deny).toBeUndefined()
  expect(calls.filter(call => call.args.includes('--manifest')).map(call => call.args.at(-1))).toEqual(['/work/App/ios/App/Models/Project.swift'])
})

test('an edit that failed marks nothing', async ($, on) => {
  mock.store(on)
  stubCli(on, { project: () => ({ isGenerated: true, generate: GENERATE, app: 'ios' }) })
  on('tool.call', (_, e) => (e.tool === 'Edit' ? { isError: true, result: 'String not found', text: 'String not found' } : { result: {} }))
  await editManifest($)
  expect((await build($)).deny).toBeUndefined()
})

test('when the CLI can\'t answer, an edit marks nothing and builds run', async ($, on) => {
  mock.store(on)
  on('process.spawn', async function* () {
    throw new Error('xcrew not built')
  })
  on('tool.call', () => ({ result: {} }))
  const edited = await editManifest($)
  expect(edited.isError).toBeUndefined()
  expect((await build($)).deny).toBeUndefined()
})

test('a clean or a launch after a manifest edit runs, and leaves the refusal for the build', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect((await callTool($, 'mcp__MobileBuildMCP__clean')).deny).toBeUndefined()
  expect((await callTool($, 'mcp__MobileBuildMCP__launch_app_sim')).deny).toBeUndefined()
  expect((await build($)).deny).toContain(GENERATE)
})

test('a generate piped into another command clears nothing: the pipe\'s status is the last command\'s', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  await callTool($, 'Bash', { command: `${GENERATE} 2>&1 | tail -5` })
  expect((await build($)).deny).toContain(GENERATE)
})

test('tools that only read are never refused, however stale the project', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect((await callTool($, 'mcp__xcode__GetBuildLog')).deny).toBeUndefined()
  expect((await build($)).deny).toContain(GENERATE)
})

test('running the app through the Xcode MCP builds it first, so it is refused once too; a launch alone is not', async ($, on) => {
  tuistProject(on)
  await editManifest($)
  expect((await callTool($, 'mcp__xcode__RunProject')).deny).toContain(GENERATE)
  await editManifest($)
  expect((await callTool($, 'mcp__MobileBuildMCP__launch_app_sim')).deny).toBeUndefined()
})

// MARK: Two Tuist apps in one repository

/** Each app's manifests, by the file edited, as the CLI answers for them. */
const APPS = {
  a: { file: '/work/Repo/apps/a/Project.swift', app: 'apps/a', generate: 'tuist generate --no-open --path apps/a' },
  b: { file: '/work/Repo/apps/b/Project.swift', app: 'apps/b', generate: 'tuist generate --no-open --path apps/b' },
  bDependencies: { file: '/work/Repo/apps/b/Tuist/Package.swift', app: 'apps/b', generate: 'tuist install --path apps/b && tuist generate --no-open --path apps/b' },
} as const

/**
 * A repository with two Tuist apps: the CLI names each app and its generate for an edit to its manifests. With `stamps`,
 * each app's generate stamp, given as it is when asked; with `hashes`, each file's hash, which an Edit moves on and the
 * `restore` command, standing for git, moves back.
 */
function twoApps(on: On, { stamps, hashes, restore, builds }: { stamps?: Record<string, string>; hashes?: Record<string, string>; restore?: { command: string; file: string }; builds?: () => Promise<void> } = {}): void {
  mock.store(on)
  stubCli(on, {
    project: args => {
      const edited = Object.values(APPS).find(app => args.includes(app.file))
      const hashed = valueAfter(args, '--hash')
      const stamped = valueAfter(args, '--stamp')
      return {
        isGenerated: true,
        ...(edited ? { generate: edited.generate, app: edited.app, ...(stamps ? { stamp: stamps[edited.app] } : {}) } : {}),
        ...(hashes && hashed !== undefined ? { hash: hashes[hashed] ?? '' } : {}),
        ...(stamps && stamped !== undefined ? { stamp: stamps[stamped] ?? '' } : {}),
      }
    },
  })
  on('tool.call', async (_, e) => {
    if (builds && e.tool.startsWith('mcp__')) await builds()
    if (hashes && e.tool === 'Edit') hashes[e.file_path] = 'v1'
    if (hashes && restore && e.tool === 'Bash' && e.command === restore.command) hashes[restore.file] = 'v0'
    return { result: {}, text: 'done' }
  })
}

const edit = (tool: Parameters<typeof callTool>[0], app: keyof typeof APPS) => callTool(tool, 'Edit', { file_path: APPS[app].file, old_string: 'a', new_string: 'b' })
const editBoth = async (tool: Parameters<typeof callTool>[0]) => {
  await edit(tool, 'a')
  await edit(tool, 'b')
}

test('with both apps edited, the refusal names each app\'s generate', async ($, on) => {
  twoApps(on)
  await editBoth($)
  const refused = await build($)
  expect(refused.deny).toContain(`\`${APPS.a.generate}\``)
  expect(refused.deny).toContain(`\`${APPS.b.generate}\``)
})

test('with two apps refused, the retry names them both', async ($, on) => {
  twoApps(on)
  await editBoth($)
  expect((await build($)).deny).toContain('if the person regenerated them already, the next try goes through.')
})

test('generating one app leaves the other\'s mark, and generating that one too lets the build run', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: APPS.b.generate })
  const refused = await build($)
  expect(refused.deny).toContain(APPS.a.generate)
  expect(refused.deny).not.toContain(APPS.b.generate)
  await callTool($, 'Bash', { command: APPS.a.generate })
  expect((await build($)).deny).toBeUndefined()
})

test('both apps generated in one command clear both marks', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: `${APPS.a.generate} && ${APPS.b.generate}` })
  expect((await build($)).deny).toBeUndefined()
})

test('a generate after a cd into one app clears that app\'s mark alone', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: 'cd apps/a && tuist generate --no-open' })
  const refused = await build($)
  expect(refused.deny).toContain(APPS.b.generate)
  expect(refused.deny).not.toContain(APPS.a.generate)
})

test('an app named by its absolute path is the same app', async ($, on) => {
  twoApps(on)
  await edit($, 'a')
  await callTool($, 'Bash', { command: 'tuist generate --no-open --path /work/Repo/apps/a' })
  expect((await build($)).deny).toBeUndefined()
})

test('a generate that names no app may have run in any of them: it clears every mark', async ($, on) => {
  twoApps(on)
  await editBoth($)
  await callTool($, 'Bash', { command: 'tuist generate --no-open' })
  expect((await build($)).deny).toBeUndefined()
})

test('one app keeps one mark: after its dependencies change, the install stays in the command', async ($, on) => {
  twoApps(on)
  await edit($, 'bDependencies')
  await edit($, 'b')
  const refused = await build($)
  expect(refused.deny).toContain(`\`${APPS.bDependencies.generate}\``)
  expect(refused.deny).not.toContain(`\`${APPS.b.generate}\``)
})

// MARK: XcodeGen's included specs

test('an edit to a spec the XcodeGen spec includes marks the project, and other YAML only asks', async ($, on) => {
  mock.store(on)
  const included = '/work/App/targets/App.yml'
  const calls = stubCli(on, { project: args => ({ isGenerated: true, readsYaml: true, ...(args.includes(included) ? { generate: 'xcodegen generate', app: '' } : {}) }) })
  on('tool.call', () => ({ result: {}, text: 'done' }))
  await callTool($, 'Edit', { file_path: '/work/App/.github/workflows/ci.yml', old_string: 'a', new_string: 'b' })
  expect((await build($)).deny).toBeUndefined()
  await callTool($, 'Edit', { file_path: included, old_string: 'a', new_string: 'b' })
  expect((await build($)).deny).toContain('`xcodegen generate`')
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
  expect((await build($)).deny).toBeUndefined()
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
