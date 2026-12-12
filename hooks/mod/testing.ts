import type { Engine } from 'claude-code/testing'
import type { On, ToolCallArgs, ToolCallResult } from 'claude-code'
import type { Phase, Problem, Report } from './cli'

/** The store as a plain map, holding `stored` at first, so a test reads what the mod kept. */
export function mapStore(on: On, stored: Record<string, unknown> = {}): Map<string, unknown> {
  const store = new Map<string, unknown>(Object.entries(stored))
  on('store.get', (_, e) => ({ value: store.get(e.key) }))
  on('store.set', (_, e) => {
    store.set(e.key, e.value)
    return { value: undefined }
  })
  on('store.keys', () => ({ value: [...store.keys()] }))
  on('store.delete', (_, e) => {
    store.delete(e.key)
    return { value: undefined }
  })
  return store
}

/**
 * Calls a tool by its full name. The generated types know only the MCP servers connected when the
 * mod last loaded, which differs per machine, so the name stays untyped here.
 */
export function callTool($: Engine, tool: string, args: Record<string, unknown> = {}): Promise<ToolCallResult> {
  return $.tool.call({ tool, ...args } as unknown as ToolCallArgs)
}

/**
 * Asks Claude Code's check of a call to a tool by its full name, as it runs after the PreToolUse hooks; untyped as
 * `callTool` is. With `toolUseId` null, a query with no call behind it, as a plugin may ask.
 */
export function checkTool($: Engine, tool: string, input: Record<string, unknown> = {}, toolUseId: string | null = 'checked'): ReturnType<Engine['tool']['check']> {
  return $.tool.check({ tool, input, ...(toolUseId === null ? {} : { tool_use_id: toolUseId }) } as unknown as Parameters<Engine['tool']['check']>[0])
}

/** The value given after `option` in a CLI call's arguments, or none when the option isn't there. */
export function valueAfter(args: readonly string[], option: string): string | undefined {
  return args.includes(option) ? args[args.indexOf(option) + 1] ?? '' : undefined
}

/** Runs a slash command as the person would from the prompt. */
export function runCommand($: Engine, command: string, args = '') {
  return $.command.run({ command, args, origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 100 } })
}

/** The person typing `text` at the prompt and pressing return. */
/** The task a test run moved to the background is in these tests. */
export const BACKGROUND_TASK = 'k4q5tm9v2'

/** What a call Claude Code moved to the background as `task` answers with (Claude Code 2.1.314, docs/findings.md). */
export function backgroundHandle(task = BACKGROUND_TASK): string {
  return `MCP tool "plugin:xcrew:MobileBuildMCP/test_sim" is still running after 120s. It was moved to the background as task ${task} and keeps running; you'll receive a notification with the result when it completes.`
}

/** The task's notification as Claude Code 2.1.314 words one, around `result`. */
export function notificationText(result: string, task = BACKGROUND_TASK): string {
  return `<task-notification>\n<task-id>${task}</task-id>\n<status>completed</status>\n<summary>MCP task ${task} (plugin:xcrew:MobileBuildMCP/test_sim) completed.</summary>\n<result>\n${result}\n</result>\n</task-notification>`
}

export function submitPrompt($: Engine, text: string) {
  return $.prompt.submit({ text, wait: false, origin: { kind: 'composer' } })
}

/** What `xcrew project` answers: with `--profiles`, the line offering setup when MobileBuildMCP has no scheme to build with; with `--manifest`, the command that regenerates the project when the file is a manifest. */
type ProjectAnswer = { isGenerated: boolean; readsYaml?: boolean; setup?: string; scheme?: string; activeProfile?: string; xcodeState?: string; xcodeScheme?: string; followsXcode?: boolean; xcodeHostsServer?: boolean; generate?: string; app?: string; root?: string; branch?: string; commit?: string; manifest?: string }

/** A CLI call a stub answered: its arguments, what was piped in, the program when not the shim, and whether it was spawned. */
export type CliCall = { args: readonly string[]; stdin?: string; program?: string; spawned?: true }

/**
 * Answers every `$.process.spawn`: a spawn of `--binary-path` names `BUILT_BINARY`, after `held` when given; `fails`
 * makes it unable to start, and `printsNothing` ends it with nothing on standard output, as a killed or failed build
 * does. Each is recorded in `calls`, marked `spawned`.
 */
export function stubSpawn(on: On, calls: CliCall[] = [], { held, fails, printsNothing }: { held?: Promise<void>; fails?: boolean; printsNothing?: boolean } = {}): CliCall[] {
  on('process.spawn', async function* (_, e) {
    calls.push({ args: e.argv.slice(1), spawned: true })
    if (fails) throw new Error('spawn ENOENT')
    if (held) await held
    if (e.argv.includes('--binary-path') && printsNothing) {
      yield { stream: 'stderr' as const, text: BUILD_ERROR }
      return { value: { code: 1, signal: null } }
    }
    if (e.argv.includes('--binary-path')) yield { stream: 'stdout' as const, text: `${BUILT_BINARY}\n` }
    return { value: { code: 0, signal: null } }
  })
  return calls
}

/** What the stand-in shim writes when its build fails: the line building it, then the compiler's error. */
export const BUILD_ERROR = "xcrew: building the CLI for this version (once, 10 to 20 s)…\nSources/xcrew/main.swift:1:1: error: cannot find 'x' in scope\n"

/** Where the stand-in shim says its build is, for `--binary-path`. */
export const BUILT_BINARY = '/cache/0123456789abcdef/xcrew'

/**
 * Stands for the Swift CLI, which does the reading the mod hands off: each `report` answers with
 * the next of `reports` (the last one repeats), `phase` with what `phase` returns for its
 * arguments, `doctor` with `problems`, and `project` with `project`. `build` is how the build
 * itself behaves when the mod runs it directly: answers, or can't be started.
 */
export function stubCli(
  on: On,
  answers: {
    reports?: Partial<Report>[]
    phase?: (args: readonly string[]) => Phase
    problems?: Problem[]
    /** The doctor can't run, as when its program can't be started. */
    doctorFails?: () => boolean
    /** The project isn't an Apple-platform one, where `xcrew doctor --problems` prints nothing. */
    notApplePlatform?: boolean
    /** A command that ends with this status, printing nothing. */
    exits?: (args: readonly string[]) => number | undefined
    /** What the CLI writes to standard error as it saves the card, which prints nothing. */
    cardStderr?: string
    /** The report can't be read, as when its program can't be started. */
    reportFails?: () => boolean
    /** A function may answer later, as a CLI that takes its time does. */
    project?: ProjectAnswer | ((args: readonly string[]) => ProjectAnswer | Promise<ProjectAnswer>)
    /** What `xcrew note` answers, for its arguments and what the mod pipes in. */
    notes?: (args: readonly string[], stdin: string | undefined) => string[]
    /** What `xcrew setup --choices` answers as JSON, or what a plain `xcrew setup` prints, for its arguments. */
    setup?: (args: readonly string[]) => unknown
    /** What `xcrew affected` answers, for its arguments. */
    affected?: (args: readonly string[]) => unknown
    /** The text `xcrew look` prints, for its arguments, or the Error it fails with. */
    look?: (args: readonly string[]) => string | Error
    /** What `xcrew evidence` prints, for what the mod sends it, with what it writes to stderr, or the Error it fails with. */
    evidence?: (stdin: string | undefined) => string | Error | { stdout: string; stderr: string }
    /** What `xcrew session` answers for a session tool's text the mod pipes in. */
    session?: (stdin: string | undefined) => unknown
    /** What `xcrew runs` answers each time: the other worktrees' runs, or the Error it fails with. */
    runs?: () => unknown
    /** What `xcrew runs --overlapped` answers, for its arguments: the worktrees whose run went meanwhile, a promise of them that answers later, or the Error it fails with. */
    overlapped?: (args: readonly string[]) => unknown
    /** Told each CLI call's arguments and the environment it was started with. */
    sawEnv?: (args: readonly string[], env: Readonly<Record<string, string>>) => void
    /** Called with each call's arguments and the folder it's started in, when the mod names one. */
    sawCwd?: (args: readonly string[], cwd: string | undefined) => void
    /** What `xcrew flaky` answers for the marks and repeated run the mod pipes in: the marks after the run. */
    flaky?: (stdin: string | undefined) => unknown
    /** What `xcrew gone` answers for the folders it's asked about, or the Error it fails with. */
    gone?: (folders: readonly string[]) => unknown
    /** The build for this version fails: the shim names none and says why. */
    noBuild?: boolean
    /** The build the shim names can't be started, as one removed since. */
    build?: { fails: 'to start' }
    /** How the session start's background build goes: held until a promise settles, or unable to start. */
    spawn?: { held?: Promise<void>; fails?: boolean; printsNothing?: boolean }
  } = {},
): CliCall[] {
  const calls: CliCall[] = []
  const reports = [...(answers.reports ?? [])]
  const build = { ...answers.spawn, ...(answers.noBuild ? { printsNothing: true } : {}) }
  // Every CLI call: how the stand-in CLI ends, and what it writes.
  const respond = async (argv: readonly string[], stdin: string | undefined): Promise<{ exitCode: number; stdout: string; stderr: string }> => {
    const args = argv.slice(1)
    const program = argv[0] ?? ''
    calls.push({ args, ...(stdin === undefined ? {} : { stdin }), ...(program.endsWith('/libexec/xcrew') ? {} : { program }), spawned: true })
    // The shim names the build it would run, building it first: after `held`, unable to start with `fails`, or naming
    // none with `printsNothing`, as a failed build does.
    if (args[0] === '--binary-path') {
      if (build.fails) throw new Error('spawn ENOENT')
      if (build.held) await build.held
      return build.printsNothing ? { exitCode: 1, stdout: '', stderr: BUILD_ERROR } : { exitCode: 0, stdout: `${BUILT_BINARY}\n`, stderr: '' }
    }
    if (args[0] === 'doctor' && answers.doctorFails?.()) throw new Error('spawn ENOENT')
    if (args[0] === 'report' && answers.reportFails?.()) throw new Error('spawn ENOENT')
    const exit = answers.exits?.(args)
    if (exit !== undefined) return { exitCode: exit, stdout: '', stderr: '' }
    const asksOverlap = args[0] === 'runs' && args.includes('--overlapped')
    const runs = args[0] === 'runs' && !asksOverlap ? answers.runs?.() : undefined
    if (runs instanceof Error) throw runs
    const overlapped = asksOverlap ? await answers.overlapped?.(args) : undefined
    if (overlapped instanceof Error) throw overlapped
    const gone = args[0] === 'gone' ? answers.gone?.(args.slice(1)) : undefined
    if (gone instanceof Error) throw gone
    // The commands that print text rather than JSON.
    // `card --save` prints nothing, as does the doctor outside an Apple-platform project.
    const printing = new Map<string, () => string | Error | { stdout: string; stderr: string } | undefined>([['look', () => answers.look?.(args)], ['evidence', () => answers.evidence?.(stdin)], ['card', () => ({ stdout: '', stderr: answers.cardStderr ?? '' })]])
    if (args[0] === 'doctor' && args.includes('--problems') && answers.notApplePlatform) printing.set('doctor', () => '')
    if (args[0] === 'setup' && !args.includes('--choices')) printing.set('setup', () => String(answers.setup?.(args) ?? ''))
    const answered = args[0] === undefined ? undefined : printing.has(args[0]) ? (printing.get(args[0])?.() ?? '') : undefined
    if (answered instanceof Error) throw answered
    const printed = typeof answered === 'object' ? answered.stdout : answered
    const stderr = typeof answered === 'object' ? answered.stderr : ''
    if (program === BUILT_BINARY && answers.build) throw new Error('spawn ENOENT')
    const answer = await (
      args[0] === 'report' ? ((reports.length > 1 ? reports.shift() : reports[0]) ?? {})
      : args[0] === 'phase' ? (answers.phase?.(args) ?? {})
      : args[0] === 'doctor' ? (args.includes('--text-and-problems') ? { text: 'the doctor\'s report', problems: answers.problems ?? [] } : (answers.problems ?? []))
      : args[0] === 'project' ? ((typeof answers.project === 'function' ? answers.project(args) : answers.project) ?? { isGenerated: false })
      : args[0] === 'affected' ? (answers.affected?.(args) ?? null)
      : args[0] === 'setup' ? (answers.setup?.(args) ?? null)
      : args[0] === 'note' ? { notes: answers.notes?.(args, stdin) ?? [] }
      : asksOverlap ? (overlapped ?? [])
      : args[0] === 'runs' ? (runs ?? [])
      : args[0] === 'flaky' ? (answers.flaky?.(stdin) ?? null)
      : args[0] === 'session' ? (answers.session?.(stdin) ?? {})
      : args[0] === 'gone' ? (gone ?? null)
      : null
    )
    // An answer that's an Error is a CLI that couldn't run.
    if (answer instanceof Error) throw answer
    return { exitCode: 0, stdout: printed ?? JSON.stringify(answer), stderr }
  }
  on('process.spawn', async function* (_, e) {
    answers.sawEnv?.(e.argv.slice(1), e.env ?? {})
    answers.sawCwd?.(e.argv.slice(1), e.cwd)
    const ran = await respond(e.argv, e.input)
    if (ran.stdout) yield { stream: 'stdout' as const, text: ran.stdout }
    if (ran.stderr) yield { stream: 'stderr' as const, text: ran.stderr }
    return { value: { code: ran.exitCode, signal: null } }
  })
  return calls
}
