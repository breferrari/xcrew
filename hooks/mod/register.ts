import { atom } from 'claude-code'
import type { CommandRunResult, EngineInterface, Register, RenderElement, ToolCallResult } from 'claude-code'
import type { BandProblems, BandRun, CliBuild, ElsewhereRuns, FailureList, FullRuns, ResultRow, SetupForm, StaleProject } from '../../types'
import { changedRun, elsewhereTree, endedRun, outcomeLine, problemsTree, promptLine, resultTree, runTree } from './band'
import { shortDescription } from './agent'
import { afterRead, ELSEWHERE_EVERY_MS } from './elsewhere'
import { type Phase, answerOf, buildFailure, progressLines, type FailedBuild, overlappedOf, couldntRun, flakyMarksOf, generatedOf, goneOf, type Head, hashOf, headOf, isGeneratedOf, knownBuild, readsYamlOf, manifestEditOf, namedBuild, notesOf, phaseArgs, profileSchemeOf, phaseOf, problemsOf, textAndProblemsOf, endedQuietly, printedOr, readLine, reportArgs, reportOf, elsewhereOf, sessionOf, setupOfferOf, shimPath, stampOf, withPinNamedOnce, xcodeHostsServerOf, xcodeSelectionOf, type Failure, type Problem, type Ran, type Report } from './cli'
import { type ConcurrencyGiven, withConcurrencyOnce } from './concurrency'
import { belowName, COMMAND, historyText, keptHistory, splitArguments, USAGE } from './command'
import { AFFECTED_TOOL, AFFECTED_TOOL_NAME, affectedArgs, affectedText } from './affected'
import { savedCard, type SavedCard } from './card'
import { currentProfile, describe, listingsSeen, profileKey, historyOf, isFullSuiteRun, isRepeatedRun, runsAllOfScope, lost, namesScheme, observe, observeSession, xcodeStarted } from './context'
import { EVIDENCE_TOOL, EVIDENCE_TOOL_NAME, EVIDENCE_UNAVAILABLE, evidenceInput } from './evidence'
import { LOOK_TOOL, LOOK_TOOL_NAME, lookArgs } from './look'
import { afterTestRun, flakyText, type Ledger, LEDGER_PREFIX, LEDGER_TOOL, LEDGER_TOOL_NAME, LEDGER_UNAVAILABLE, ledgerKey, ledgerOf, ledgerRoot, ledgerText, staleLedgers, type TestRun } from './ledger'
import { afterRun, paneTree, summary } from './failures'
import { drawsForm, type FormElements, formTree, formWithChoices, formWithPick, NO_FORM, PICK_KEYS, setupArgs, setupFact, WROTE } from './form'
import { type AffectedRead, loopNote, narrowing } from './loop'
import { FailedReads } from './failedreads'
import { usualOf } from './format'
import { readValue, updateValue, type Value } from './state'
import { decided, describedForGenerated, editQuestion, editRefusal, type Question, XCODE_WRITE_QUESTION, xcodeWriteRefusal } from './guard'
import { mostSerious } from './problems'
import { afterGenerate, editedNote, isGeneratedSince, isUndone, isUndoneAfterRefusal, letThroughNote, type Mark, marked, marksOf, refusal, refusalAfterUndo, refused, sameMark, UNDONE_NOTE, withoutMarks } from './regenerate'
import { DURATIONS_PREFIX, drawsBand, endingOf, failedKey, type Following, KEPT_DAYS_DEFAULT, keptDaysOf, historyKey, historyScopes, HISTORY, isStale, keepsScope, keyParts, labelOf, LONG_RUN_MS, logsKey, phaseStep, quietly, resultFor, SCOPE_PREFIXES, scopeKey, statusLine, storedScopes, testsKey, updatedKey, xcodeKey, withContext } from './timing'
import { drawsRow, rowOf } from './rows'
import { keptTimings, type Step, TIMINGS_KEY, timingsText, waitOf } from './timings'
import { buildsProject, FILE_EDITOR, forwardedTool, generatedPart, isYaml, kindOf, launchesAfterBuild, mayBeGenerated, mayBeManifest, MCP_TOOL, SAYS_FAILED_READS, parseTool, PROJECT_REWRITER, PROJECT_REWRITER_CALL, runsGenerate, runsSetup, type ToolKind } from './tools'

// The mod's state, which the loader reads only from atoms declared in the hooks module itself.
const RUN = { plugin: 'xcrew', key: 'run' } as const
/**
 * The band's run. Each hook's setter keeps a finished run with the conversation, so a resume brings it back and the band
 * draws it for what's left of its time; any other write, a run going or none, stops it coming back. `lasts` is a literal
 * at each call, as the API asks, and the plugin directory refuses a helper that takes `$`.
 */
const runState = atom(RUN, null as BandRun | null)
const ELSEWHERE = { plugin: 'xcrew', key: 'elsewhere' } as const
const elsewhereState = atom(ELSEWHERE, null as ElsewhereRuns | null)
const LOOP = { plugin: 'xcrew', key: 'loop' } as const
const loopState = atom(LOOP, {} as FullRuns)
const FAILURES = { plugin: 'xcrew', key: 'failures' } as const
const failuresState = atom(FAILURES, null as FailureList | null)
/** The problems the band shows; spelled whole where a hook gets or sets it, which the loader reads as a literal. */
const PROBLEMS = { plugin: 'xcrew', key: 'problems' } as const
const problemsState = atom(PROBLEMS, null as BandProblems | null)
/** The failures pane's id: a literal here, so the loader can read the pane hook's matcher. */
const FAILURES_PANE = 'xcrew-failures'
/** The shim's last answer, for the session: the build to run, or none. */
const BUILD = { plugin: 'xcrew', key: 'build' } as const
const buildState = atom(BUILD, null as CliBuild | null)
/** Each run's outcome for its result row in the transcript, by the call's `tool_use_id`: the row's own `requestId`. */
const ROW = { plugin: 'xcrew', key: 'row' } as const
const rowState = atom(ROW, null as ResultRow | null)
/** Whether this session has looked for a MobileBuildMCP profile with a build or test, after which it doesn't again. */
const SETUP = { plugin: 'xcrew', key: 'setup' } as const
const setupState = atom(SETUP, false as boolean)
/** A manifest edit the project hasn't been generated since, for the session. */
const STALE = { plugin: 'xcrew', key: 'stale' } as const
const staleState = atom(STALE, null as StaleProject | null)
/** The setup form's choices, picks and last write. */
const FORM = { plugin: 'xcrew', key: 'form' } as const
const formState = atom(FORM, null as SetupForm | null)
/** The form wrote a config Claude hasn't been told of yet. */
const WROTE_CONFIG = { plugin: 'xcrew', key: 'wroteConfig' } as const
const wroteConfigState = atom(WROTE_CONFIG, false as boolean)
/** The setup form's pane id: a literal here, so the loader can read the pane hook's matcher. */
const SETUP_PANE = 'xcrew-setup'

/**
 * What a helper may reach, each field one plain `$` call a hook writes out where it builds the object, as
 * `spawn: request => $.process.spawn(request)`: the plugin directory and Claude Code read `$` only as a hook's own, so
 * `$` goes to no function. A helper names in its signature the fields it takes, and reaches nothing else.
 */
type Reach = {
  /** `$.process.spawn`. */
  spawn: EngineInterface['process']['spawn']
  /** `$.plugin.root`, the plugin's own folder. */
  root: string
  /** `$.clock.now`. */
  now: EngineInterface['clock']['now']
  /** `$.clock.after`. */
  after: EngineInterface['clock']['after']
  /** `$.state.get` and `$.state.set` of the shim's last answer. */
  buildValue: Value<CliBuild | null>
  /** `$.state.get` and `$.state.set` of the band's problems. */
  problemsValue: Value<BandProblems | null>
  /** `$.store.get`, `$.store.set`, `$.store.keys` and `$.store.delete`, unversioned. */
  getStored: (key: string) => Promise<unknown>
  setStored: (key: string, value: unknown) => Promise<void>
  storedKeys: () => Promise<string[]>
  dropStored: (key: string) => Promise<void>
  /** `$.session.cwd`. */
  cwd: () => Promise<string>
  /** `$.state.get` and `$.state.set` of whether this session has looked for a profile with a build or test. */
  setupValue: Value<boolean>
  /** `$.state.get` and `$.state.set` of the band's run, its line and its ending. */
  runValue: Value<BandRun | null>
  /** `$.state.get` and `$.state.set` of the other worktrees' runs on the line. */
  elsewhereValue: Value<ElsewhereRuns | null>
  /** `$.state.get` and `$.state.set` of how many whole-suite runs each scope has had this session. */
  loopValue: Value<FullRuns>
  /** `$.state.get` and `$.state.set` of the last failing run's failures. */
  failuresValue: Value<FailureList | null>
  /** `$.state.get` and `$.state.set` of one result row's outcome, by its `requestId`. */
  rowValue: {
    get: (id: string) => Promise<{ value: ResultRow | null | undefined; version: number }>
    set: (id: string, value: ResultRow | null, options: { ifVersion: number }) => Promise<{ isSet: boolean }>
  }
  /** `$.state.get` and `$.state.set` of the manifest edit the project hasn't been generated since. */
  staleValue: Value<StaleProject | null>
  /** `$.state.get` and `$.state.set` of the setup form's choices, picks and last write. */
  formValue: Value<SetupForm | null>
  /** `$.state.get` and `$.state.set` of whether the form wrote a config Claude hasn't been told of yet. */
  wroteConfigValue: Value<boolean>
  /** `$.ui.ask`. */
  ask: EngineInterface['ui']['ask']
  /** `$.ui.notify`. */
  notify: EngineInterface['ui']['notify']
  /** `$.ui.toast`. */
  toast: EngineInterface['ui']['toast']
  /** `$.ui.open`. */
  openPane: EngineInterface['ui']['open']
  /** `$.ui.close`. */
  closePane: EngineInterface['ui']['close']
  /** `$.ui.invalidate`. */
  invalidate: EngineInterface['ui']['invalidate']
  /** `$.agent.list`. */
  listAgents: EngineInterface['agent']['list']
  /** `$.session.id`. */
  sessionId: EngineInterface['session']['id']
  /** `$.session.surfaces`. */
  surfaces: EngineInterface['session']['surfaces']
  /** `$.clock.every`. */
  every: EngineInterface['clock']['every']
}

/** What a read of the CLI reaches that says its failure on the band. */
type AnswerReach = Pick<Reach, 'spawn' | 'root' | 'now' | 'after' | 'buildValue' | 'problemsValue'>

/** What a run's ending reaches: its row, its records, the band and its notices. */
type EndingReach = AnswerReach & Pick<Reach, 'getStored' | 'setStored' | 'storedKeys' | 'dropStored' | 'cwd' | 'runValue' | 'loopValue' | 'failuresValue' | 'rowValue' | 'notify' | 'toast' | 'closePane' | 'sessionId'>

/** What a run of the CLI reaches: the run and the build it runs, without the band's problems. */
type RunReach = Pick<Reach, 'spawn' | 'root' | 'now' | 'buildValue'>


/**
 * xcrew's mod: the only file that touches `$` or registers a hook. The plugin directory reads `$` only
 * as a hook's own, in plain `$.noun.method(...)` calls, so every `$` call is spelled in a hook here and
 * every other file is plain data in, data out. docs/architecture.md has the rule and the docs it comes from.
 *
 * Hooks on one event run in the order registered, each wrapping the ones after it: the guard
 * refuses before anything starts, so timing never counts a refused call.
 */
export const register: Register = on => {
  // Registered first, so it wraps the others: a read any of them made of the CLI that failed, before or after its call,
  // goes out with that call's result, once.
  on('tool.call', { tool: SAYS_FAILED_READS }, async ($, e, next) => failedReads.withResult(await next(e))).catch(async ($, e, next) => next(e))
  // Outside every hook that reads a result: a refusal the innermost hook handed up as a deny, which xcrew didn't make,
  // goes to Claude as Claude Code gave it.
  on('tool.call', { tool: MCP_TOOL }, async ($, e, next) => {
    const result = await next(e).catch((error: unknown) => {
      takeHandedUp(e.tool_use_id)
      throw error
    })
    return takeHandedUp(e.tool_use_id) ?? result
  }).catch(async ($, e, next) => next(e))
  // The two tool.call hooks fail open, as the engine would without a handler; it's stated so validate reads it, and so
  // a later change can't turn either into a refusal by accident. Nothing below them throws today.
  on('tool.call', { tool: PROJECT_REWRITER_CALL }, async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      ask: (question, options) => $.ui.ask(question, options),
    } satisfies Partial<Reach>
    const parsed = parseTool(e.tool)
    const target = parsed && (forwardedTool(parsed, e as unknown as Record<string, unknown>) ?? parsed)
    if (target?.tool !== 'XcodeWrite' || !(await isGeneratedProject(reach))) return next(e)
    const decision = decided(XCODE_WRITE_QUESTION, await askUser(reach, XCODE_WRITE_QUESTION))
    return decision.allows ? next(e) : { deny: xcodeWriteRefusal(decision.said) }
  }).catch(async ($, e, next) => next(e))
  on('tool.describe', { tool: PROJECT_REWRITER }, async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
    } satisfies Partial<Reach>
    const described = await next(e)
    return (await isGeneratedProject(reach)) ? { ...described, description: describedForGenerated(described.description) } : described
  })
  // Claude Code raises it only for a call allowed to run, whoever refused the others: a PreToolUse hook, a permission
  // rule, a plugin's check or the person at the prompt (docs/findings.md, *Claude Code checks a call after the project's
  // hooks ran*). The innermost tool.call hook reads a call it never marked as one that never ran.
  on('tool.run', { tool: MCP_TOOL }, async ($, e, next) => {
    if (e.tool_use_id !== undefined) ran.add(e.tool_use_id)
    return next(e)
  }).catch(async ($, e, next) => next(e))
  // After a manifest edit, the first call that builds the project is refused with the generate command; the next goes
  // through. Decided when Claude Code checks the call, after the project's own PreToolUse hooks, which may have
  // generated it (docs/findings.md, *When a generated project is stale*).
  on('tool.check', { tool: MCP_TOOL }, async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      staleValue: { get: () => $.state.get(STALE), set: (value, options) => $.state.set(STALE, value, options) },
    } satisfies Partial<Reach>
    const parsed = parseTool(e.tool)
    const target = parsed && (forwardedTool(parsed, (e.input ?? {}) as Record<string, unknown>) ?? parsed)
    if (target === undefined || !buildsProject(target)) return next(e)
    const stored = await quietly(() => readValue(reach.staleValue, staleState.initial))
    // Edits undone since leave the manifests as the last generate read them, and an app generated since is current: those marks go.
    const dropped = stored ? await dropCurrent(reach, stored, { stamps: true }) : undefined
    const stale = dropped?.stale ?? null
    const generates = marksOf(stale).map(mark => mark.generate)
    if (!stale || generates.length === 0) return next(e)
    // A query with no call behind it is answered as the call would be, and changes nothing.
    const call = e.tool_use_id
    if (!stale.refused) {
      const offersRetry = marksOf(stale).some(mark => mark.stamp === undefined)
      const reason = dropped && dropped.undoneAfterRefusal.length > 0 ? refusalAfterUndo(generates) : refusal(generates, offersRetry)
      if (call === undefined) return { decision: 'deny', reason }
      // Refused only once the mark says so: a refusal it can't record would repeat for good.
      if (!(await markStale(reach, refused))) return next(e)
      checked.set(call, { refused: reason })
      return { decision: 'deny', reason }
    }
    if (call === undefined) return next(e)
    // The marks go once the call has run (`tool.call`), not here: something below may still refuse it.
    checked.set(call, { letThrough: generates, marks: marksOf(stale) })
    return next(e)
  }).catch(async ($, e, next) => next(e))
  // A call the check let through without a generate says so once it ran.
  on('tool.call', { tool: MCP_TOOL }, async ($, e, next) => {
    const reach = {
      staleValue: { get: () => $.state.get(STALE), set: (value, options) => $.state.set(STALE, value, options) },
    } satisfies Partial<Reach>
    const result = await next(e).catch((error: unknown) => {
      forgetVerdict(e.tool_use_id)
      throw error
    })
    const verdict = takeVerdict(e.tool_use_id, 'letThrough')
    if (!verdict || result.deny !== undefined) return result
    // It ran without the generate: the marks it ran without go, and one an edit left or changed meanwhile stays.
    await markStale(reach, current => withoutMarks(current, verdict.marks))
    return withContext(result, letThroughNote(verdict.letThrough, verdict.marks.every(mark => mark.stamp !== undefined)))
  }).catch(async ($, e, next) => next(e))
  // The session's first MobileBuildMCP build or test says to offer setup while there's no scheme to build with. The mark
  // is set before the call, so calls started together ask once; a call refused before it ran gives it back, as the
  // stale-project check refuses below this hook. The line is bookkeeping, so the call's result stands.
  on('tool.call', { tool: MCP_TOOL }, async ($, e, next) => {
    const parsed = parseTool(e.tool)
    if (parsed?.server !== 'MobileBuildMCP' || !buildsProject(parsed)) return next(e)
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      setupValue: { get: () => $.state.get(SETUP), set: (value, options) => $.state.set(SETUP, value, options) },
    } satisfies Partial<Reach>
    let isFirst = false
    await quietly(() => updateValue(reach.setupValue, setupState.initial, looked => ((isFirst = !looked), true)))
    if (!isFirst) return next(e)
    const result = await next(e)
    if (result.deny !== undefined) {
      await quietly(() => updateValue(reach.setupValue, setupState.initial, () => false))
      return result
    }
    const offer = setupOfferOf(await answer(reach, ['project', '--profiles']))
    return offer === undefined ? result : withContext(result, offer)
  }).catch(async ($, e, next) => next(e))
  on('tool.call', { tool: FILE_EDITOR }, async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      staleValue: { get: () => $.state.get(STALE), set: (value, options) => $.state.set(STALE, value, options) },
      ask: (question, options) => $.ui.ask(question, options),
    } satisfies Partial<Reach>
    const path = e.tool === 'Write' || e.tool === 'Edit' ? e.file_path : undefined
    // An edit to a file a generator writes waits for the person: the next generate would overwrite it.
    if (path !== undefined && mayBeGenerated(path)) {
      const generated = generatedOf(await answer(reach, ['project', '--generated', path]))
      if (generated) {
        const shown = generatedPart(path)
        const question = editQuestion(shown, generated)
        const decision = decided(question, await askUser(reach, question))
        if (!decision.allows) return { deny: editRefusal(shown, generated, decision.said) }
      }
    }
    // What the file held before its first edit since the last generate, so an edit undone later can be told; read only
    // for a name a manifest may have: a YAML file's only in a project whose generator reads YAML.
    const mayBe = path !== undefined && mayBeManifest(path, isYaml(path) && (await quietly(() => readsYaml(reach))) === true)
    const isFirstEdit = path !== undefined && mayBe && !marksOf(await quietly(() => readValue(reach.staleValue, staleState.initial))).some(mark => path in (mark.files ?? {}))
    const before = isFirstEdit ? hashOf(await answer(reach, ['project', '--hash', path])) : undefined
    const result = await next(e)
    if (path === undefined || result.deny !== undefined || result.isError || !mayBe) return result
    const edit = manifestEditOf(await answer(reach, ['project', '--manifest', path]))
    if (!edit) return result
    if (!(await markStale(reach, stale => marked(stale, edit, { path, before: before ?? null })))) return result
    // An edit that puts the manifests back clears the app's mark, and needs no generate.
    const after = await quietly(() => readValue(reach.staleValue, staleState.initial))
    const dropped = after ? await dropCurrent(reach, after, { stamps: false }) : undefined
    const isCleared = dropped !== undefined && !marksOf(dropped.stale).some(mark => mark.app === edit.app)
    return withContext(result, isCleared ? UNDONE_NOTE : editedNote(edit.generate, edit.stamp !== undefined))
  }).catch(async ($, e, next) => next(e))
  on('tool.call', async ($, e, next) => {
    const parsed = parseTool(e.tool)
    if (!parsed) return next(e)
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      getStored: key => $.store.get(key),
      setStored: (key, value) => $.store.set(key, value),
      storedKeys: () => $.store.keys(),
      dropStored: key => $.store.delete(key),
      cwd: () => $.session.cwd(),
      runValue: { get: () => $.state.get(RUN), set: (value, options) => (value?.ended ? $.state.set(RUN, value, { ...options, lasts: 'transcript' }) : $.state.set(RUN, value, options)) },
      elsewhereValue: { get: () => $.state.get(ELSEWHERE), set: (value, options) => $.state.set(ELSEWHERE, value, options) },
      loopValue: { get: () => $.state.get(LOOP), set: (value, options) => $.state.set(LOOP, value, options) },
      failuresValue: { get: () => $.state.get(FAILURES), set: (value, options) => $.state.set(FAILURES, value, options) },
      rowValue: {
        get: id => $.state.get({ plugin: 'xcrew', key: 'row', id }),
        set: (id, value, options) => $.state.set({ plugin: 'xcrew', key: 'row', id }, value, options),
      },
      notify: text => $.ui.notify(text),
      toast: text => $.ui.toast(text),
      closePane: pane => $.ui.close(pane),
      sessionId: () => $.session.id(),
      invalidate: event => $.ui.invalidate(event),
      listAgents: () => $.agent.list(),
      every: (ms, fn) => $.clock.every(ms, fn),
    } satisfies Partial<Reach>
    const name = parsed.tool
    const kind = kindOf(parsed)
    const launches = launchesAfterBuild(parsed)
    if (!kind) {
      // Not timed, but its answer may say what the next build will use.
      const result = await next(e)
      const forwarded = forwardedTool(parsed, e as unknown as Record<string, unknown>)
      if (forwarded && result.deny === undefined) lost(forwarded)
      // MobileBuildMCP answers its session tools in text, which the CLI reads.
      else if (observe(parsed, result.text ?? '').needsReading) await quietly(async () => observeSession(sessionOf(await answer(reach, ['session'], result.text ?? ''))))
      // A call that failed may have a way around it, which the CLI names: an Xcode MCP call whose connection closed, or a
      // MobileBuildMCP error with another route. Not an Xcode MCP tool MobileBuildMCP proxies, through a bridge of its own
      // that reconnecting the plugin's server doesn't restart.
      if (parsed.proxied || result.isError !== true) return result
      const notes = notesOf(await answer(reach, ['note', '--server', parsed.server, '--error'], result.text ?? ''))
      return notes.length > 0 ? withContext(result, ...notes) : result
    }
    const target = describe(parsed, e as unknown as Record<string, unknown>)
    const label = labelOf(name, target)
    const input = e as unknown as Record<string, unknown>
    // How long each awaited step before the call took, kept when they add up to a second or more (`/xcrew timings`).
    const waitedFrom = await quietly(() => $.clock.now())
    const steps: Step[] = []
    const step = async <T>(stepName: string, work: () => Promise<T>): Promise<T> => {
      const from = await quietly(() => $.clock.now())
      try {
        return await work()
      } finally {
        const to = await quietly(() => $.clock.now())
        if (from !== undefined && to !== undefined) steps.push({ name: stepName, ms: to - from })
      }
    }
    // Durations and test totals are kept per repository, scheme and test selection, not only per tool. A MobileBuildMCP
    // call that names no scheme is kept under the scheme its log names; the one worked out from Xcode's selection at the
    // server's start or the profile only picks the usual time and test total until then. Without a log, it's kept nowhere.
    if (parsed.server === 'MobileBuildMCP' && input.scheme === undefined) await step('readXcodeStart', () => quietly(() => readXcodeStart(reach)))
    const needsScheme = parsed.server === 'MobileBuildMCP' && !namesScheme(parsed, input)
    const fallbackScheme = needsScheme ? await step('profileScheme', () => profileScheme(reach)) : undefined
    const root = await step('sessionRoot', () => sessionRoot(reach))
    const estimate = needsScheme && fallbackScheme === undefined ? undefined : scopeKey(root, historyOf(parsed, input, fallbackScheme))
    let scope = historyOf(parsed, input, fallbackScheme)
    let key = needsScheme ? undefined : estimate
    const keyFor = (scheme: string) => {
      const named = historyOf(parsed, { ...input, scheme })
      return { scope: named, key: scopeKey(root, named) }
    }

    const started = await quietly(() => $.clock.now())
    const { passed: estimated, failed: estimatedFailed, xcode: estimatedXcode } = await step('earlierRuns', () => earlierRuns(reach, estimate, started))
    const usual = estimated.length > 0 ? usualOf(estimated) : undefined
    const usesBand = drawsBand((await step('surfaces', () => quietly(() => $.session.surfaces()))) ?? [])
    // While this run goes, the other worktrees' runs are read too, so the line under it stays current.
    if (usesBand) void quietly(() => followElsewhere(reach))
    // MobileBuildMCP logs xcodebuild's output as the run goes; the Xcode MCP writes nothing to follow.
    const followsLog = parsed.server === 'MobileBuildMCP'
    let expectedTests = followsLog && estimate !== undefined ? ((await step('store', () => quietly(() => $.store.get(testsKey(estimate))))) as number | undefined) : undefined
    const writesLog = followsLog && (await step('store', () => quietly(() => $.store.get(logsKey(name))))) === true
    // The usual time is the server's own, which leaves out a pre-build hook; for a tool that logs,
    // the gauge starts when the log appears, before which the run itself hasn't begun.
    let measuredFrom = writesLog ? undefined : started
    let following: Following = {}
    const by = await step('agentDescription', () => quietly(() => agentDescription(reach, e.agentId)))
    // What the band showed before, put back if this call is refused before it runs: a refusal comes from below this hook.
    let shownBefore: BandRun | null = null
    if (usesBand && started !== undefined) await step('startRun', () => quietly(() => updateValue(reach.runValue, runState.initial, run => ((shownBefore = run ?? null), { tool: name, target, startedAt: started, ...(usual === undefined ? {} : { usual }), ...(measuredFrom === undefined ? {} : { measuredFrom }), ...(by === undefined ? {} : { by }) }))))
    // Moved to the background, the call answers with a handle while its run goes on: its log is followed until it ends.
    let inBackground = false
    const readPhase = async (since: number): Promise<Phase> => {
      const found = (await quietly(() => runPhase(reach, name, launches, since, expectedTests, following.logPath))) ?? {}
      const step = phaseStep(following, found, writesLog)
      following = step.following
      // Once the log names the scheme, the run is that scheme's, its progress counted out of that scheme's tests.
      if (needsScheme && key === undefined && found.scheme !== undefined) {
        ;({ scope, key } = keyFor(found.scheme))
        const named = key
        if (named !== estimate) expectedTests = (await quietly(() => $.store.get(testsKey(named)))) as number | undefined
      }
      if (step.logAppeared) {
        if (!writesLog) await quietly(() => $.store.set(logsKey(name), true))
        if (measuredFrom === undefined) {
          measuredFrom = await quietly(() => $.clock.now())
          const from = measuredFrom
          if (usesBand && from !== undefined) await quietly(() => updateValue(reach.runValue, runState.initial, run => changedRun(run, { measuredFrom: from })))
        }
      }
      const shown = step.newPhase
      if (usesBand && shown !== undefined) await quietly(() => updateValue(reach.runValue, runState.initial, run => (run?.startedAt === started ? changedRun(run, { phase: shown }) : run)))
      return found
    }
    // A run in the background ends on its log's verdict, which the band shows; its notification still records it, once.
    // Its log is read no more after.
    const endInBackground = async (found: Phase) => {
      stopFollowing()
      const now = await quietly(() => $.clock.now())
      if (found.outcome === undefined || started === undefined || now === undefined) {
        if (usesBand) await quietly(() => updateValue(reach.runValue, runState.initial, run => (run?.startedAt === started && !run?.ended ? null : run)))
        return
      }
      const ok = found.outcome
      if (usesBand) await showEndingOf(reach, started, { at: now, elapsed: now - started, ok })
    }
    // Once a second, as the band shows a run's time in whole seconds (`format.ts`): each tick is a second shown, none is
    // skipped, and the phase it reads is as fresh (docs/findings.md, *What a tick costs*). A tick still going holds back the next, so reads of a slow CLI
    // don't pile up behind it.
    let ticking = false
    const ticker = started === undefined ? undefined : await quietly(() =>
      $.clock.every(1000, async () => {
        if (ticking) return
        ticking = true
        try {
          const found = followsLog ? await readPhase(started) : undefined
          if (inBackground && found && found.outcome !== undefined) return await endInBackground(found)
          if (usesBand) return await quietly(() => $.ui.invalidate('ui.render'))
          const now = await quietly(() => $.clock.now())
          if (now !== undefined) await quietly(() => $.ui.status(statusLine(label, started, now, measuredFrom, usual, following.phase)))
        } finally {
          ticking = false
        }
      }),
    )

    // Whether to ask the CLI for the run's passed tests is read while the run goes, off the path to its result. The
    // result waits for nothing of the ledger's: when that read hasn't answered by then, or another run wrote the ledger
    // meanwhile, a test run asks for them, which the report reads within its own time.
    const writesAtStart = ledgerWritesQueued
    let knownPassed: boolean | undefined
    void quietly(async () => {
      knownPassed = await asksForPassed(reach, kind)
    })
    const listsPassed = () => kind === 'test' && ((knownPassed ?? true) || ledgerWritesQueued !== writesAtStart)
    // However the call ends, the run stops counting, unless it goes on in the background; one that failed beneath leaves
    // the band too.
    function stopFollowing() {
      ticker?.cancel()
      if (!usesBand) void quietly(() => $.ui.status(undefined))
    }
    // A scope's second full run asks which tests the change can break as it starts: the run takes minutes and the read
    // well under a second, so the answer is in by its result, and Claude edits nothing during its own call.
    const affected = kind === 'test' && isFullSuiteRun(parsed, input) ? await quietly(() => readAffectedAtSecond(reach, scope)) : undefined
    void keepWait(reach, name, waitedFrom, steps)
    const result = await next(e).catch(async (error: unknown) => {
      stopFollowing()
      if (usesBand) await quietly(() => updateValue(reach.runValue, runState.initial, () => null))
      throw error
    })
    try {
    const ended = await quietly(() => $.clock.now())
    if (started === undefined || ended === undefined) return result
    // A denied call never ran: it has no outcome to show and no time that says how long a run takes, and the band shows
    // what it showed before, unless another run has started since.
    if (result.deny !== undefined) {
      if (usesBand) await quietly(() => updateValue(reach.runValue, runState.initial, run => (run?.startedAt === started ? shownBefore : run)))
      return result
    }

    // The CLI reads the server's output: the outcome, the failures, the duration it reports, and what Claude reads.
    // It never throws: without the CLI it falls back to whether the server reported an error.
    const repeated = kind === 'test' && isRepeatedRun(e as unknown as Record<string, unknown>)
    // A run that ended before the ticker read its log's scheme has the CLI find that log, from the tool and its start.
    const findsScheme = needsScheme && key === undefined
    const report = await asked(reach, [...reportArgs(parsed.server, kind, result.isError === true, repeated, listsPassed()), ...(findsScheme ? ['--tool', name, '--since', String(started)] : [])], result.text ?? '')
    const reported = 'answer' in report ? report.answer : undefined
    const reportedOutcome = reportOf(reported, result.isError === true)
    // A report the CLI couldn't give leaves the server's result as it came, and says why.
    if ('failed' in report) reportedOutcome.notes.push(report.failed)
    // The ticker may have read the scheme while the report was asked for; the run's notes then go to the scheme found.
    if (findsScheme && key === undefined && reportedOutcome.scheme !== undefined) ({ scope, key } = keyFor(reportedOutcome.scheme))
    const outcome = withConcurrencyOnce(withPinNamedOnce(reportedOutcome, pinsNamed), scope, concurrencyGiven)
    // The server's own duration leaves out what ran around the call: a project's pre-build hook, a permission prompt.
    const elapsed = outcome.durationMs ?? ended - started
    // A result that says no outcome, as a call moved to the background answers, shows as neither and records nothing:
    // its real end comes later, as a task notification (`UserMessage` below).
    // The runs before this one are its own scheme's, read again when its log named another than the one worked out; a run
    // whose log named none is measured against the usual time it was shown with.
    const { passed: earlier, failed: earlierFailed, xcode: earlierXcode } = key === undefined || key === estimate ? { passed: estimated, failed: estimatedFailed, xcode: estimatedXcode } : await earlierRuns(reach, key, started)
    const run: Ending = { tool: name, scope, ...(key === undefined ? {} : { key }), startedAt: started, earlierFailed, ...(earlierXcode === undefined ? {} : { earlierXcode }), server: parsed.server, kind, earlier, usesBand, fullSuite: isFullSuiteRun(parsed, input), ...(affected ? { affected } : {}), allOfScope: runsAllOfScope(parsed, input), ...(e.tool_use_id ? { toolUseId: e.tool_use_id } : {}), ...(by === undefined ? {} : { by }) }
    if (outcome.isUnread && buildsProject(parsed)) {
      if (outcome.backgroundTask) {
        // A run whose log is followed stays on the band, going, until its log or its notification ends it.
        inBackground = followsLog && ticker !== undefined
        backgrounded.set(outcome.backgroundTask, { ...run, repeated, launches, ...(following.logPath === undefined ? {} : { log: following.logPath }), ...(needsScheme && key === undefined ? { keyFor } : {}), stop: stopFollowing })
        // Kept and followed until its notification's row is drawn, however many wait: one dropped would never be read as
        // a run.
      }
      if (inBackground && usesBand) await quietly(() => updateValue(reach.runValue, runState.initial, current => (current?.startedAt === started && !current.ended ? { ...current, inBackground: true as const } : current)))
      else await showEnding(reach, name, { at: ended, elapsed, ok: true, isUnread: true }, usesBand, by)
      // A run that ended, read or not, may have fixed what the doctor found; one moved to the background hasn't ended.
      if (!outcome.backgroundTask) recheckProblems(reach)
      return resultFor(result, outcome)
    }
    const loop = await recordEnding(reach, run, outcome, reported !== undefined, ended, elapsed)
    const resulting = resultFor(result, outcome)
    return loop ? withContext(resulting, loop) : resulting
    } finally {
      if (!inBackground) stopFollowing()
    }
  }).catch(async ($, e, next) => next(e))
  // A background task's notification carries the result of the call moved there: read as that call's, it ends the run
  // as a call answering in the foreground does, and Claude reads the shorter result with xcrew's notes. The call is
  // found by its task's id in the text; the CLI reads the rest. A result that can't be read leaves the run's log.
  on('prompt.submit', { origin: { kind: 'task-notification' } }, async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      getStored: key => $.store.get(key),
      setStored: (key, value) => $.store.set(key, value),
      storedKeys: () => $.store.keys(),
      dropStored: key => $.store.delete(key),
      cwd: () => $.session.cwd(),
      runValue: { get: () => $.state.get(RUN), set: (value, options) => (value?.ended ? $.state.set(RUN, value, { ...options, lasts: 'transcript' }) : $.state.set(RUN, value, options)) },
      loopValue: { get: () => $.state.get(LOOP), set: (value, options) => $.state.set(LOOP, value, options) },
      failuresValue: { get: () => $.state.get(FAILURES), set: (value, options) => $.state.set(FAILURES, value, options) },
      rowValue: {
        get: id => $.state.get({ plugin: 'xcrew', key: 'row', id }),
        set: (id, value, options) => $.state.set({ plugin: 'xcrew', key: 'row', id }, value, options),
      },
      notify: text => $.ui.notify(text),
      toast: text => $.ui.toast(text),
      closePane: pane => $.ui.close(pane),
      sessionId: () => $.session.id(),
    } satisfies Partial<Reach>
    const task = [...backgrounded.keys()].find(id => !backgrounded.get(id)?.taken && e.text.includes(id))
    const call = task === undefined ? undefined : backgrounded.get(task)
    if (task === undefined || !call) return next(e)
    // The notification ends the run: its log is followed no more.
    call.stop?.()
    const reading = readTask(reach, call, e.text)
    backgrounded.set(task, { ...call, taken: reading.then(Boolean) })
    const reply = await reading
    // A read that failed for it, its report's among them, is said with it.
    const context = [...(e.context ?? []), ...(reply?.notes ?? []), ...failedReads.take()]
    return next({ ...e, ...(reply?.result === undefined ? {} : { text: reply.result }), ...(context.length > 0 ? { context } : {}) })
  }).catch(async ($, e, next) => next(e))
  // The notification's row names its task: one whose result wasn't read gets its line, just after the drawing, which
  // changes nothing itself.
  on('ui.render', { component: 'UserMessage', props: { origin: { kind: 'task-notification' } } }, async ($, e, next) => {
    const reach = {
      after: (ms, fn) => $.clock.after(ms, fn),
      runValue: { get: () => $.state.get(RUN), set: (value, options) => (value?.ended ? $.state.set(RUN, value, { ...options, lasts: 'transcript' }) : $.state.set(RUN, value, options)) },
      toast: text => $.ui.toast(text),
    } satisfies Partial<Reach>
    const task = (e.props as { task?: { id?: string; status?: string; durationMs?: number } }).task
    const call = task?.id === undefined ? undefined : backgrounded.get(task.id)
    // A row drawn before its notification is read leaves the call to the reading; a later drawing says what it found.
    if (task?.id !== undefined && call?.taken) {
      backgrounded.delete(task.id)
      void quietly(() =>
        $.clock.after(0, async () => {
          if (await call?.taken) return
          const now = await quietly(() => $.clock.now())
          if (now === undefined) return
          const usesBand = drawsBand((await quietly(() => $.session.surfaces())) ?? [])
          // A run going meanwhile keeps the band: the notification is an earlier call's.
          if (usesBand && (await anotherRunGoing(reach, call.startedAt))) return
          await showEnding(reach, call.tool, { at: now, elapsed: task.durationMs ?? 0, ok: true, background: { ...(task.status ? { status: task.status } : {}), ...(task.durationMs === undefined ? {} : { durationMs: task.durationMs }) } }, usesBand, call.by)
        }),
      )
    }
    return next(e)
  })
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey) return next(e)
    const reach = {
      elsewhereValue: { get: () => $.state.get(ELSEWHERE), set: (value, options) => $.state.set(ELSEWHERE, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      runValue: { get: () => $.state.get(RUN), set: (value, options) => (value?.ended ? $.state.set(RUN, value, { ...options, lasts: 'transcript' }) : $.state.set(RUN, value, options)) },
      failuresValue: { get: () => $.state.get(FAILURES), set: (value, options) => $.state.set(FAILURES, value, options) },
    } satisfies Partial<Reach>
    const elements = $.ui.resolve(e)
    const elsewhere = await quietly(() => readValue(reach.elsewhereValue, elsewhereState.initial))
    // The other worktrees' runs go on a line of their own, below whatever the band shows first.
    const withElsewhere = (first: RenderElement): RenderElement =>
      elsewhere ? elements.Box({ flexDirection: 'column', children: [first, elsewhereTree(elements, elsewhere.runs)] }) : first
    const run = await readValue(reach.runValue, runState.initial)
    const now = await $.clock.now()
    // A run going has the band; then the restart, which fixes most of what a finished run or a problem shows.
    if (run && !run.ended) return withElsewhere(runTree(elements, run, now, e.viewport && e.props.bodyColumns))
    const problems = await readValue(reach.problemsValue, problemsState.initial)
    if (problems?.isRestart) return withElsewhere(problemsTree(elements, problems))
    // A finished run stays until it's seen or acted on, so the doctor's line goes below it rather than waiting behind it.
    const finished = run ? runTree(elements, await withListedFailures(reach, run), now, e.viewport && e.props.bodyColumns) : undefined
    if (finished && problems) return withElsewhere(elements.Box({ flexDirection: 'column', children: [finished, problemsTree(elements, problems)] }))
    if (finished) return withElsewhere(finished)
    if (problems) return withElsewhere(problemsTree(elements, problems))
    return elsewhere ? elsewhereTree(elements, elsewhere.runs) : next(e)
  })
  // A run's row in the transcript draws its outcome while the surface says it's collapsed; expanded (ctrl+o), or where the
  // surface doesn't say, it's the result Claude read, which is untouched.
  on('ui.render', { component: 'ToolResult', props: { tool: MCP_TOOL } }, async ($, e, next) => {
    const parsed = parseTool(e.props.tool)
    // Only a build or a test run has a row, so no other call's drawing reads state.
    if (e.props.isExpanded !== false || !parsed || !drawsRow(kindOf(parsed))) return next(e)
    const reach = {
      rowValue: {
        get: id => $.state.get({ plugin: 'xcrew', key: 'row', id }),
        set: (id, value, options) => $.state.set({ plugin: 'xcrew', key: 'row', id }, value, options),
      },
    } satisfies Partial<Reach>
    const row = await readValue(rowAt(reach.rowValue, e.requestId), rowState.initial)
    return row ? resultTree($.ui.resolve(e), parsed.tool, row) : next(e)
  })
  // Claude's question before a full test run: which tests the branch's changes can break.
  on('tool.call', { tool: AFFECTED_TOOL_NAME }, async ($, e) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
    } satisfies Partial<Reach>
    const reply = await asked(reach, affectedArgs(e as unknown as Record<string, unknown>))
    // An answer the CLI couldn't give says why, after what that leaves.
    return { result: 'failed' in reply ? `${affectedText(undefined)} ${reply.failed}` : affectedText(reply.answer) }
  })
  // Claude's read of the ledger, for a pull request's test plan.
  on('tool.call', { tool: LEDGER_TOOL_NAME }, async $ => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      getStored: key => $.store.get(key),
    } satisfies Partial<Reach>
    return { result: await ledgerNow(reach) }
  })
  // Claude's look at a failed UI test: the steps before the failure and the screen at it.
  on('tool.call', { tool: LOOK_TOOL_NAME }, async ($, e) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
    } satisfies Partial<Reach>
    return { result: await cliText(reach, lookArgs(e as unknown as Record<string, unknown>)) }
  })
  // Claude's evidence for a pull request's body.
  on('tool.call', { tool: EVIDENCE_TOOL_NAME }, async $ => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      getStored: key => $.store.get(key),
      storedKeys: () => $.store.keys(),
      cwd: () => $.session.cwd(),
    } satisfies Partial<Reach>
    return { result: await evidenceNow(reach) }
  })
  on('command.run', { command: 'xcrew' }, async ($, e) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      getStored: key => $.store.get(key),
      setStored: (key, value) => $.store.set(key, value),
      storedKeys: () => $.store.keys(),
      dropStored: key => $.store.delete(key),
      cwd: () => $.session.cwd(),
      runValue: { get: () => $.state.get(RUN), set: (value, options) => (value?.ended ? $.state.set(RUN, value, { ...options, lasts: 'transcript' }) : $.state.set(RUN, value, options)) },
      failuresValue: { get: () => $.state.get(FAILURES), set: (value, options) => $.state.set(FAILURES, value, options) },
      formValue: { get: () => $.state.get(FORM), set: (value, options) => $.state.set(FORM, value, options) },
      openPane: pane => $.ui.open(pane),
      closePane: pane => $.ui.close(pane),
      surfaces: () => $.session.surfaces(),
    } satisfies Partial<Reach>
    const subcommand = (e.args ?? '').trim()
    // Every branch's answer goes through belowName in one place: the engine takes only a function literal as the hook.
    const answer = async (): Promise<CommandRunResult> => {
      if (subcommand === 'doctor') {
        // Named, the session is the one the doctor's session checks read, as a process the mod starts isn't told it.
        const session = await quietly(() => $.session.id())
        // One run of the checks gives the report and the band's problems: a problem fixed since leaves the band.
        const args = ['doctor', '--text-and-problems', ...(session ? ['--session', session] : [])]
        const askedFor = ++problemsAsked
        // What the doctor waits on shows until it answers, as a bridge waiting on Xcode's approval may take long.
        const reply = await asked(reach, args, undefined, async line => $.ui.status(`xcrew doctor: ${line}`))
        await quietly(() => $.ui.status(undefined))
        const both = 'answer' in reply ? textAndProblemsOf(reply.answer) : undefined
        // A doctor that couldn't run isn't run again here: the band reads it on the next prompt, as after any failed read.
        if (!both) {
          doctorOnNextPrompt = true
          return { text: 'failed' in reply ? reply.failed : `xcrew ${args.join(' ')} gave no report xcrew could read` }
        }
        // An older read still going is left when it lands, as this one is newer.
        await quietly(() => applyNewestProblems(reach, askedFor, both.problems))
        return { text: both.text }
      }
      if (subcommand === 'xcode') return { text: await cliText(reach, ['xcode']) }
      // What reads under them failed is said after them.
      if (subcommand === 'history') return { text: failedReads.withText(await history(reach)) }
      if (subcommand === 'ledger') return { text: failedReads.withText(await ledgerNow(reach)) }
      if (subcommand === 'flaky') return { text: failedReads.withText(await ledgerNow(reach, flakyText)) }
      if (subcommand === 'evidence') return { text: failedReads.withText(await evidenceNow(reach)) }
      if (subcommand === 'failures') {
        await dismissFailedRun(reach)
        return { text: await openFailures(reach) }
      }
      if (subcommand === 'setup') return { text: await openForm(reach) }
      if (subcommand === 'timings') return { text: timingsText(await quietly(() => $.store.get(TIMINGS_KEY))) }
      if (subcommand === 'close') {
        await dismissFailedRun(reach)
        return { text: await closeFailures(reach) }
      }
      // Any other command line is the CLI's, one of the names above with arguments too, as in `setup --worktree`; Claude
      // reads what it printed.
      const words = splitArguments(subcommand)
      if (words.length > 0) return { text: await cliText(reach, words) }
      return { text: USAGE }
    }
    return belowName(await answer())
  }).catch(async ($, e, next) => belowName({ text: `/xcrew ${(e.args ?? '').trim()} couldn't answer: ${next.error?.message ?? 'it failed'}` }))
  on('ui.render', { component: 'Pane', requestId: FAILURES_PANE }, async ($, e) => {
    const reach = {
      failuresValue: { get: () => $.state.get(FAILURES), set: (value, options) => $.state.set(FAILURES, value, options) },
    } satisfies Partial<Reach>
    return paneTree($.ui.resolve(e), await readValue(reach.failuresValue, failuresState.initial))
  })
  on('ui.render', { component: 'Pane', requestId: SETUP_PANE }, async ($, e) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      formValue: { get: () => $.state.get(FORM), set: (value, options) => $.state.set(FORM, value, options) },
      wroteConfigValue: { get: () => $.state.get(WROTE_CONFIG), set: (value, options) => $.state.set(WROTE_CONFIG, value, options) },
      sessionId: () => $.session.id(),
    } satisfies Partial<Reach>
    return formTree($.ui.resolve(e) as unknown as FormElements, await readValue(reach.formValue, formState.initial), {
      pick: (key, value) => void quietly(() => pickInForm(reach, key, value)),
      write: () => void quietly(() => writeFromForm(reach)),
      close: () => void quietly(() => $.ui.close({ id: SETUP_PANE })),
    })
  })
  // The one unmatched session start hook: offers `/xcrew`, and looks for problems without holding the session up.
  on('session.start', async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      getStored: key => $.store.get(key),
      storedKeys: () => $.store.keys(),
      dropStored: key => $.store.delete(key),
      cwd: () => $.session.cwd(),
      sessionId: () => $.session.id(),
    } satisfies Partial<Reach>
    const started = await next(e)
    cliFolder = await quietly(() => $.session.root())
    await $.command.register(COMMAND)
    for (const tool of [LEDGER_TOOL, AFFECTED_TOOL, LOOK_TOOL, EVIDENCE_TOOL]) await quietly(() => $.tool.register(tool))
    startOver()
    keptFor.isRead = false
    void quietly(() => buildInBackground(reach))
    void quietly(() => loadProblems(reach))
    void quietly(() => readXcodeStart(reach))
    // What's kept is pruned once the days it's kept for are known. The card is saved from the history as it's left: fresh,
    // and this version's.
    void readKeptDays(() => $.settings.read({ key: 'cleanupPeriodDays' })).then(() => quietly(() => pruneHistory(reach))).then(() => saveCard(reach))
    void quietly(() => pruneGone(reach))
    return started
  })
  // A `/clear` or a `/resume` fires no session start, the process going on under another conversation: that one starts
  // over here, and its first prompt reads the doctor, since a CLI call can't finish within this event's bound.
  for (const reason of ['clear', 'resume'] as const) {
    on('session.end', { reason }, async ($, e, next) => {
      startOver()
      doctorOnNextPrompt = true
      return next(e)
    })
  }
  // A compaction that stands briefs the conversation again, as the plugin's session start hook runs on it: its next prompt
  // reads the doctor, so a warning the new briefing settles, as an earlier xcrew's rules, leaves the band.
  on('session.compact', async ($, e, next) => {
    const compacted = await next(e)
    // Only the main conversation's compaction briefs it again; a subagent's or a fork's, or one computed ahead of time,
    // installs nothing there. Its read gets a try of its own when it fails, since what it may clear stays until done.
    if (!('skip' in compacted) && e.agentId === undefined && e.trigger !== 'precompute') (doctorOnNextPrompt = true), (retriedRead = false)
    return compacted
  })
  // The one unmatched prompt hook. The doctor is read here only on the first prompt after a `/clear`, `/resume` or compaction: what
  // it checks, what xcrew needs to run, a prompt doesn't change, so it runs at session start, after setup, when asked, and,
  // while it has a problem on the band, after a run's end or a generate.
  on('prompt.submit', async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      runValue: { get: () => $.state.get(RUN), set: (value, options) => (value?.ended ? $.state.set(RUN, value, { ...options, lasts: 'transcript' }) : $.state.set(RUN, value, options)) },
      elsewhereValue: { get: () => $.state.get(ELSEWHERE), set: (value, options) => $.state.set(ELSEWHERE, value, options) },
      invalidate: event => $.ui.invalidate(event),
      sessionId: () => $.session.id(),
      every: (ms, fn) => $.clock.every(ms, fn),
      formValue: { get: () => $.state.get(FORM), set: (value, options) => $.state.set(FORM, value, options) },
      wroteConfigValue: { get: () => $.state.get(WROTE_CONFIG), set: (value, options) => $.state.set(WROTE_CONFIG, value, options) },
    } satisfies Partial<Reach>
    // A config the form wrote is told once: the session's MobileBuildMCP still runs on the old one. A read first, so
    // a prompt writes nothing when there's nothing to tell.
    if ((await quietly(() => readValue(reach.wroteConfigValue, wroteConfigState.initial))) === true) {
      await quietly(() => updateValue(reach.wroteConfigValue, wroteConfigState.initial, () => false))
      e = withContext(e, setupFact((await quietly(() => readValue(reach.formValue, formState.initial)))?.written ?? []))
    }
    if (doctorOnNextPrompt) {
      doctorOnNextPrompt = false
      void quietly(() => loadProblems(reach))
    }
    // A prompt you sent at the terminal had the band in front of you: a pass, which asks for nothing, goes with it, and so
    // does a failed read it drew. Behind a doctor's problem a failed read shows only in its count, so it waits until
    // that's fixed.
    const yours = e.origin?.kind === 'composer'
    if (yours) void quietly(() => updateValue(reach.runValue, runState.initial, run => (run?.ended?.ok ? null : run)))
    if (yours && found.length === 0) {
      failedReads.seenAtPrompt()
      void quietly(() => showVisibleProblems({ problemsValue: reach.problemsValue }))
    }
    // Between your prompts the build's sources change only by an edit made in this turn, which the next prompt picks up;
    // the shim is asked again after each (docs/findings.md, *When the mod asks the shim again*).
    if (yours) {
      buildAsksForgotten += 1
      void quietly(() => updateValue(reach.buildValue, buildState.initial, () => null))
    }
    void (async () => {
      if (!drawsBand((await quietly(() => $.session.surfaces())) ?? [])) return
      void quietly(() => followElsewhere(reach))
    })().catch(() => undefined)
    return next(e)
  })
  // Setup may have written the config: look at once whether MobileBuildMCP now needs a restart. A generate that finished
  // brings the project up to its manifests.
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const reach = {
      spawn: request => $.process.spawn(request),
      root: $.plugin.root,
      now: () => $.clock.now(),
      after: (ms, fn) => $.clock.after(ms, fn),
      buildValue: { get: () => $.state.get(BUILD), set: (value, options) => $.state.set(BUILD, value, options) },
      problemsValue: { get: () => $.state.get(PROBLEMS), set: (value, options) => $.state.set(PROBLEMS, value, options) },
      staleValue: { get: () => $.state.get(STALE), set: (value, options) => $.state.set(STALE, value, options) },
      sessionId: () => $.session.id(),
    } satisfies Partial<Reach>
    const result = await next(e)
    if (e.tool !== 'Bash') return result
    if (runsSetup(e.command) || runsGenerate(e.command)) yamlRead = undefined
    if (runsSetup(e.command)) afterSetup(reach)
    if (runsGenerate(e.command) && !e.run_in_background && result.deny === undefined && !result.isError) {
      await markStale(reach, stale => afterGenerate(stale, e.command))
      recheckProblems(reach)
    }
    return result
  }).catch(async ($, e, next) => next(e))
  // Registered last, so it's innermost: a call refused before it ran comes back from Claude Code as an error, and every
  // hook above reads it as the refusal it is, a deny. The stale-project check's refusal is xcrew's own, so Claude reads
  // its reason.
  on('tool.call', { tool: MCP_TOOL }, async ($, e, next) => {
    const result = await next(e).catch((error: unknown) => {
      forgetVerdict(e.tool_use_id)
      takeRan(e.tool_use_id)
      throw error
    })
    const id = e.tool_use_id
    const didRun = takeRan(id)
    const verdict = takeVerdict(id, 'refused')
    if (id === undefined || result.isError !== true || didRun) return result
    // The stale check's own refusal: Claude reads its reason, not Claude Code's permission error.
    if (verdict) return { deny: verdict.refused }
    // Any other refusal: xcrew's hooks read it as a deny, and the outer hook gives Claude Claude Code's own result back.
    handedUp.set(id, result)
    return { deny: String(result.text ?? '') }
  }).catch(async ($, e, next) => next(e))
}

/** A finished build, test or run call, as its ending is recorded. */
type Ending = { tool: string; scope: string; key?: string; startedAt: number; earlierFailed: readonly number[]; earlierXcode?: string; server: string; kind: ToolKind; earlier: readonly number[]; usesBand: boolean; fullSuite: boolean; allOfScope: boolean; toolUseId?: string; by?: string; affected?: AffectedRead }

/** A call moved to the background, as its notification's reading needs it: once read, whether its result was. */
type Backgrounded = Ending & { repeated: boolean; launches: boolean; log?: string; taken?: Promise<boolean>; keyFor?: (scheme: string) => { scope: string; key: string }; stop?: () => void }

/** One result row's outcome, by its `requestId`, as a value of its own. */
function rowAt(rowValue: Reach['rowValue'], id: string): Value<ResultRow | null> {
  return { get: () => rowValue.get(id), set: (value, options) => rowValue.set(id, value, options) }
}

/**
 * Records how a run ended: its failures, the ledger when the CLI read the run (`isRead`) and
 * read more than a log's verdict, the card, and for a MobileBuildMCP test run the tidy of its finished bundles; then,
 * once the result is returned, its row, the band or a toast, the
 * notification for a long run, and its time in the history (`endAfterResult`); the loop note, after a scope's second
 * full run, or after the next run when its read hadn't answered by then; and the doctor again, when it has a problem on
 * the band the run may have shown fixed.
 */
async function recordEnding({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, dropStored, cwd, runValue, loopValue, failuresValue, rowValue, notify, toast, closePane, sessionId }: EndingReach, run: Ending, outcome: Report, isRead: boolean, ended: number, elapsed: number): Promise<string | undefined> {
  const { tool, scope, key, kind, earlier } = run
  recheckProblems({ spawn, root, now, after, buildValue, problemsValue, sessionId })
  const show = async (comparesNone: boolean) => {
    const ending = endingOf(outcome, ended, elapsed, comparesNone ? [] : earlier)
    const requestId = run.toolUseId
    if (drawsRow(kind) && requestId) await quietly(() => updateValue(rowAt(rowValue, requestId), rowState.initial, () => rowOf(ending, outcome.failures, run.by) ?? null))
    await showEnding({ runValue, toast }, tool, ending, run.usesBand, run.by, run.startedAt)
    // Long enough that the person has likely looked away; their notification settings decide how it arrives.
    if (elapsed >= LONG_RUN_MS) await quietly(() => notify(outcomeLine(tool, ending)))
  }
  void quietly(() => endAfterResult({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, cwd }, run, outcome.ok, ended, elapsed, show, outcome.xcodeBuild))
  await quietly(() => recordRun({ failuresValue, closePane }, scope, outcome.ok, outcome.failures, outcome.cause))
  // Only what the CLI read goes in the ledger: without it, or from a log's verdict alone, the outcome says no test's own.
  const readTests = kind === 'test' && isRead && !outcome.isVerdictOnly
  if (readTests) await quietly(() => recordLedger({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, dropStored }, { scope, at: ended, ok: outcome.ok, failures: outcome.failures, repeated: outcome.repeated ?? [], ...(outcome.passed ? { passed: outcome.passed } : {}), bundle: outcome.bundle, ...(run.allOfScope ? {} : { narrowed: true as const }) }))
  // A failed run may have stopped early: its count is no total for the next run's.
  if (key !== undefined && outcome.ok && outcome.tests !== undefined) await quietly(() => setStored(testsKey(key), outcome.tests))
  saveCard({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd })
  if (kind === 'test' && run.server === 'MobileBuildMCP') tidy({ spawn, root, now, after, buildValue, problemsValue })
  // A whole suite run again and again: past the budget, the tests the change can break would do.
  // Only a run the CLI read and that ran tests counts: a test build that failed ran none.
  const ranTests = outcome.tests === undefined ? outcome.ok || outcome.failures.some(failure => failure.isTest) : outcome.tests > 0
  const later = [...loopLater.values()].filter(each => each.read.isSettled)
  for (const each of later) loopLater.delete(each.scope)
  const count = readTests && ranTests && run.fullSuite ? await quietly(() => countFullRun({ loopValue }, scope)) : undefined
  const second = count === 2 && run.affected ? { read: run.affected, scope, selects: run.server === 'MobileBuildMCP' } : undefined
  if (second && !second.read.isSettled) loopLater.set(second.scope, second)
  const said = [...later, ...(second?.read.isSettled ? [second] : [])].flatMap(each => {
    const narrowed = narrowing(each.read.answer)
    return narrowed ? [loopNote(each.scope, narrowed, each.selects)] : []
  })
  return said.length > 0 ? said.join('\n') : undefined
}

/** Each scope's second full run whose `affected` read hadn't answered by its result: its note goes on a later result. */
const loopLater = new Map<string, { read: AffectedRead; scope: string; selects: boolean }>()

/** Starts the `affected` read when `scope` has had one full run this session, so this one is its second. */
async function readAffectedAtSecond(reach: RunReach & Pick<Reach, 'loopValue'>, scope: string): Promise<AffectedRead | undefined> {
  const runs = await readValue(reach.loopValue, loopState.initial)
  if (runs[scope] !== 1) return undefined
  const read: AffectedRead = { isSettled: false }
  void asked(reach, ['affected']).then(
    reply => Object.assign(read, { isSettled: true }, 'answer' in reply ? { answer: reply.answer } : {}),
    () => Object.assign(read, { isSettled: true }),
  )
  return read
}

/**
 * What follows a run's result, which Claude reads first: whether the CLI says another checkout's run went while it did
 * (`xcrew runs --overlapped`), then its ending, `show`n compared with the usual time only when none did, then its time
 * in its scope's history, apart when it failed, unless one did. That run shared the Mac, so its time says nothing of a
 * run on its own (docs/findings.md, *Runs that overlap another checkout's*). A CLI that can't answer counts as none, as
 * before the check; a run kept under no scope asks nothing.
 */
async function endAfterResult({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, cwd }: AnswerReach & Pick<Reach, 'getStored' | 'setStored' | 'storedKeys' | 'cwd'>, run: Ending, ok: boolean, ended: number, elapsed: number, show: (comparesNone: boolean) => Promise<void>, xcodeBuild?: string): Promise<void> {
  const key = run.key
  // The run went from the call's start for `elapsed`: the server's own duration where it gives one, else until the call
  // answered, or for a call moved to the background, until its notification.
  const answer = key === undefined ? undefined : await answerInBackground({ spawn, root, now, after, buildValue, problemsValue }, ['runs', '--overlapped', '--since', String(run.startedAt), '--until', String(run.startedAt + elapsed)])
  const overlapped = key !== undefined && overlappedOf(answer).length > 0
  // A run on another build of Xcode than the scope's times were taken under timed another toolchain: it compares with none
  // of them, and the scope's times start afresh with it.
  const isOtherBuild = (stored: string | undefined) => xcodeBuild !== undefined && stored !== undefined && stored !== xcodeBuild
  await quietly(() => show(overlapped || isOtherBuild(run.earlierXcode)))
  if (key === undefined || overlapped) return
  // Another run of the scope may have ended while this one's check was out: the history is read again just before it's
  // written, one write a scope at a time, so neither run's time is lost.
  const write = (durationWrites.get(key) ?? Promise.resolve()).then(async () => {
    // A failed run's time is kept apart: one that fails early would pull the usual time down. A scope gone stale since
    // the run began starts over whichever way the run ended.
    const stored = await earlierRuns({ getStored }, key, run.startedAt)
    const { passed, failed } = isOtherBuild(stored.xcode) ? { passed: [], failed: [] } : stored
    const add = (runs: readonly number[]) => [...runs, elapsed].slice(-HISTORY)
    await quietly(() => setStored(historyKey(key), ok ? add(passed) : [...passed]))
    await quietly(() => setStored(failedKey(key), ok ? [...failed] : add(failed)))
    if (xcodeBuild !== undefined) await quietly(() => setStored(xcodeKey(key), xcodeBuild))
    const updated = await quietly(() => getStored(updatedKey(key)))
    await quietly(() => setStored(updatedKey(key), typeof updated === 'number' ? Math.max(updated, ended) : ended))
  })
  durationWrites.set(key, write)
  await write
  if (durationWrites.get(key) === write) durationWrites.delete(key)
  // The card's dates come from the run scopes, this one's now written.
  saveCard({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd })
}

/** Each scope's duration writes in flight, one after another, so two runs ending together each keep their time. */
const durationWrites = new Map<string, Promise<void>>()

/**
 * The days Claude Code keeps sessions, its `cleanupPeriodDays`, read at each session's start: the history, ledgers and
 * card are kept as long, and once it's read every CLI call is told it as `XCREW_KEPT_DAYS` for the card, images and
 * stamps it keeps. A call before that, or after a read that failed, tells none: the CLI keeps the days it last recorded.
 */
const keptFor = { days: KEPT_DAYS_DEFAULT, isRead: false }

/**
 * The days a record is kept on the mod's side: none is stale until the setting is read, as pruning on a guess could
 * drop what a person set to keep longer.
 */
function keptDaysNow(): number {
  return keptFor.isRead ? keptFor.days : Number.POSITIVE_INFINITY
}

/**
 * Reads `cleanupPeriodDays`, through `readSetting`, into `keptFor`: an unset one is its default. One that can't be read
 * leaves nothing stale on the mod's side and passes the CLI no days, so it keeps the ones it recorded.
 */
async function readKeptDays(readSetting: () => Promise<unknown>): Promise<void> {
  const read = await Promise.resolve().then(readSetting).then(value => ({ value }), () => undefined)
  keptFor.days = keptDaysOf(read?.value)
  keptFor.isRead = read !== undefined
}

/**
 * Reads a backgrounded call's notification for its result, or the run's log when that has none to read, and records
 * how the run ended, from the call to the notification. Nothing, when neither says.
 */
async function readTask({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, dropStored, cwd, runValue, loopValue, failuresValue, rowValue, notify, toast, closePane, sessionId }: EndingReach, call: Backgrounded, text: string): Promise<{ result?: string; notes: string[] } | undefined> {
  // A log the call never saw, as one that appeared only after the call moved, the CLI finds from the tool and its start;
  // the Xcode MCP writes none.
  const finds = call.log === undefined && call.server === 'MobileBuildMCP'
  // What the ledger said at the run's start may be old by now, as after a branch switch, and nothing waits on it here:
  // a test run lists its passed tests, which the report reads within its own time.
  const args = [...reportArgs(call.server, call.kind, false, call.repeated, call.kind === 'test'), '--notification', ...(call.launches ? ['--launches'] : []), ...(call.log !== undefined ? ['--log', call.log] : finds ? ['--tool', call.tool, '--since', String(call.startedAt)] : [])]
  const reported = await answer({ spawn, root, now, after, buildValue, problemsValue }, args, text)
  const outcome = withPinNamedOnce(reportOf(reported, false), pinsNamed)
  if (reported === undefined || outcome.isUnread) {
    recheckProblems({ spawn, root, now, after, buildValue, problemsValue, sessionId })
    return undefined
  }
  // A run whose log appeared only after it was moved to the background is kept under the scheme the log names.
  if (call.key === undefined && call.keyFor && outcome.scheme !== undefined) call = { ...call, ...call.keyFor(outcome.scheme) }
  const ended = await quietly(() => now())
  if (ended === undefined) return undefined
  // A run going meanwhile keeps the band: this one ended earlier, in the background. This one, still followed there, isn't another.
  const usesBand = call.usesBand && !(await anotherRunGoing({ runValue }, call.startedAt))
  // The runs that ended meanwhile count among the earlier ones; the server's time leaves out the wait for the notification.
  const { passed: earlier, failed: earlierFailed, xcode: earlierXcode } = await earlierRuns({ getStored }, call.key, ended)
  const loop = await recordEnding({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, dropStored, cwd, runValue, loopValue, failuresValue, rowValue, notify, toast, closePane, sessionId }, { ...call, usesBand, earlier, earlierFailed, ...(earlierXcode === undefined ? {} : { earlierXcode }) }, outcome, true, ended, outcome.durationMs ?? ended - call.startedAt)
  // Given only once it reaches Claude: a note dropped above isn't counted as read.
  const notes = withConcurrencyOnce(outcome, call.scope, concurrencyGiven).notes
  return { ...(outcome.result === undefined ? {} : { result: outcome.result }), notes: [...notes, ...(loop ? [loop] : [])] }
}

/** Whether a run other than the one started at `startedAt` is going now: it keeps the band from a call that ended in the background meanwhile. */
async function anotherRunGoing({ runValue }: Pick<Reach, 'runValue'>, startedAt?: number): Promise<boolean> {
  const going = await quietly(() => readValue(runValue, runState.initial))
  return going !== undefined && going !== null && !going.ended && going.startedAt !== startedAt
}

/**
 * The stale project without the marks found current, as they were when read: each edited file back to its hash from
 * before its first edit (`xcrew project --hash`), or, with `stamps`, the app generated since its latest edit by its
 * generate stamp (`xcrew project --stamp`), whoever ran the generate. Both are read at once. A mark whose files are back
 * after its build was refused stays, and is named in `undoneAfterRefusal`: the person may have generated from the edit,
 * before an undo the stamp can't order. A hash or stamp that can't be read keeps the mark.
 */
async function dropCurrent({ spawn, root, now, after, buildValue, problemsValue, staleValue }: AnswerReach & Pick<Reach, 'staleValue'>, stale: StaleProject, { stamps }: { stamps: boolean }): Promise<{ stale: StaleProject | null; undoneAfterRefusal: readonly Mark[] }> {
  const marks = marksOf(stale)
  const files = [...new Set(marks.flatMap(mark => Object.keys(mark.files ?? {})))]
  const apps = stamps ? [...new Set(marks.filter(mark => mark.stamp !== undefined).map(mark => mark.app))] : []
  const [hashes, stampsNow] = await Promise.all([
    Promise.all(files.map(async file => [file, hashOf(await answer({ spawn, root, now, after, buildValue, problemsValue }, ['project', '--hash', file]))] as const)).then(Object.fromEntries),
    Promise.all(apps.map(async app => [app, stampOf(await answer({ spawn, root, now, after, buildValue, problemsValue }, ['project', '--stamp', app === '' ? '.' : app]))] as const)).then(Object.fromEntries),
  ])
  const undoneAfterRefusal = marks.filter(mark => isUndoneAfterRefusal(mark, hashes))
  const kept = (mark: Mark) => undoneAfterRefusal.some(other => sameMark(other, mark))
  const gone = marks.filter(mark => isUndone(mark, hashes) || (!kept(mark) && isGeneratedSince(mark, stampsNow)))
  if (gone.length === 0) return { stale, undoneAfterRefusal }
  let left: StaleProject | null = stale
  await quietly(() => updateValue(staleValue, staleState.initial, current => (left = withoutMarks(current, gone))))
  return { stale: left, undoneAfterRefusal }
}

/** Changes the marks of a stale project; false when the state couldn't be written. */
function markStale({ staleValue }: Pick<Reach, 'staleValue'>, change: (stale: StaleProject | null) => StaleProject | null): Promise<boolean> {
  return quietly(async () => {
    await updateValue(staleValue, staleState.initial, change)
    return true
  }).then(Boolean)
}

/** The person's answer to `question`, or nothing when there's nobody to ask: a run without a person, or a dismissed dialog. */
function askUser({ ask }: Pick<Reach, 'ask'>, question: Question): Promise<string | undefined> {
  return quietly(() => ask(question.question, { options: [...question.options], header: question.header }))
}

/**
 * Where every CLI call starts: the session's root, read at its start, so the project read is the session's, not the folder
 * a `cd` in the Bash tool moved its working directory to (docs/findings.md, *The folder the CLI starts in*). Unread, the
 * session's working directory.
 */
let cliFolder: string | undefined

/**
 * Runs a program of the CLI's to its end through `$.process.spawn`: nothing of xcrew's or the API's stops it, and each
 * piece read is a `$` call, which a hook's own budget doesn't count (docs/findings.md, *No budgets*). Every CLI call goes
 * through it. A program that can't start rejects.
 */
async function start({ spawn, root }: Pick<Reach, 'spawn' | 'root'>, program: string, args: string[], stdin?: string, waitsOn?: WaitsOn): Promise<Ran> {
  const child = spawn({ argv: [program, ...args], ...(cliFolder === undefined ? {} : { cwd: cliFolder }), env: { XCREW_ROOT: root, ...(keptFor.isRead ? { XCREW_KEPT_DAYS: String(keptFor.days) } : {}) }, ...(stdin === undefined ? {} : { input: stdin }) })
  let stdout = ''
  let stderr = ''
  let piece = await child.next()
  for (; !piece.done; piece = await child.next()) {
    if (piece.value.stream === 'stdout') {
      stdout += piece.value.text
      continue
    }
    const whole = stderr.lastIndexOf('\n') + 1
    stderr += piece.value.text
    // Each whole line saying what the CLI waits on, once it's written.
    const lines = progressLines(stderr.slice(whole, stderr.lastIndexOf('\n') + 1))
    if (waitsOn) for (const line of lines) await quietly(() => waitsOn(line))
  }
  return { stdout, stderr, exitCode: piece.value.code ?? 1 }
}

/** Shown each time the CLI says what it waits on, as the doctor does for a bridge that hasn't answered. */
type WaitsOn = (line: string) => Promise<unknown>

/**
 * The build to run: the one the shim named since your last prompt or the session's start, else the shim's, which builds
 * it when there's none for this version or waits for the build another caller started, its lock keeping to one build at
 * a time. Waited for through `start`, so no hook waits on it outside a `$` call. A build that failed is remembered with
 * why until then too, so calls don't each build again (docs/findings.md, *Building after a reload*).
 */
async function build({ spawn, root, buildValue }: Pick<RunReach, 'spawn' | 'root' | 'buildValue'>): Promise<string | FailedBuild | undefined> {
  const known = knownBuild(await readValue(buildValue, buildState.initial))
  if (known !== 'ask') return known
  return askForBuild({ spawn, root, buildValue })
}

/** Your prompts so far, which each forget the shim's answer: one asked for before a prompt and given after it isn't kept. */
let buildAsksForgotten = 0

/** The ask in flight and the prompts there had been when it began: a caller since then shares it rather than asking again. */
let buildAsking: { asked: number; answer: Promise<string | FailedBuild | undefined> } | undefined

/** The shim's build, asked once for every caller while it's asked, unless your prompt came since the ask began. */
function askForBuild(reach: Pick<RunReach, 'spawn' | 'root' | 'buildValue'>): Promise<string | FailedBuild | undefined> {
  if (buildAsking?.asked === buildAsksForgotten) return buildAsking.answer
  const asking = { asked: buildAsksForgotten, answer: askShimForBuild(reach, buildAsksForgotten) }
  buildAsking = asking
  // The callers have the answer itself; this only clears the ask once it settles, either way.
  void asking.answer.finally(() => { if (buildAsking === asking) buildAsking = undefined }).catch(() => {})
  return asking.answer
}

/**
 * Asks the shim for the build, building it when there's none, and remembers its answer unless your prompt came after
 * `asked` prompts. A shim that ends well naming none leaves the command to the shim.
 */
async function askShimForBuild({ spawn, root, buildValue }: Pick<RunReach, 'spawn' | 'root' | 'buildValue'>, asked: number): Promise<string | FailedBuild | undefined> {
  const ran = await start({ spawn, root }, shimPath(root), ['--binary-path'])
  const named = namedBuild(ran.stdout)
  const shimSaid = named ?? ((ran.exitCode ?? 0) === 0 ? undefined : { failed: buildFailure(ran) })
  if (asked !== buildAsksForgotten) return shimSaid
  await updateValue(buildValue, buildState.initial, () => (typeof shimSaid === 'object' ? { path: null, failed: shimSaid.failed } : { path: shimSaid ?? null }))
  return shimSaid
}

/**
 * Starts the shim's build at a session's start, not waited on: a call that needs the CLI before it's built waits for
 * this build through the shim's lock.
 */
function buildInBackground({ spawn, root, buildValue }: RunReach): void {
  void quietly(() => askForBuild({ spawn, root, buildValue }))
}

/**
 * Runs the CLI to its end: the build the shim names runs directly, as the band asks once a second and the shim's own
 * work is several times the build's. When that build can't run, as one removed since, the shim runs the command; when
 * it couldn't be built, the call ends with why, as the shim would only build again.
 */
async function xcrew({ spawn, root, buildValue }: RunReach, args: string[], stdin?: string, waitsOn?: WaitsOn): Promise<Ran> {
  const binary = await quietly(() => build({ spawn, root, buildValue }))
  if (typeof binary === 'object') return { stdout: '', stderr: binary.failed, exitCode: 1 }
  if (binary) {
    try {
      return await start({ spawn, root }, binary, args, stdin, waitsOn)
    } catch {
      await quietly(() => updateValue(buildValue, buildState.initial, () => null))
    }
  }
  return start({ spawn, root }, shimPath(root), args, stdin, waitsOn)
}

/**
 * Shows a run's ending on the band, or where no band draws in a toast. With `startedAt`, as when the ending waited for
 * the overlap check, it ends only that run's entry: a run that started meanwhile stays going, and this ending goes to a
 * toast. A failure the person closed after its result came back (`failureClosedAt`) isn't put back.
 */
async function showEnding({ runValue, toast }: Pick<Reach, 'runValue' | 'toast'>, tool: string, ending: NonNullable<BandRun['ended']>, usesBand: boolean, by?: string, startedAt?: number): Promise<void> {
  if (!usesBand) return void (await quietly(() => toast(promptLine(tool, ending))))
  if (!ending.ok && failureClosedAt !== undefined && failureClosedAt >= ending.at) return
  let another = false
  await quietly(() => updateValue(runValue, runState.initial, run => {
    if (run && !run.ended && startedAt !== undefined && run.startedAt !== startedAt) {
      another = true
      return run
    }
    return run && !run.ended ? endedRun(run, ending) : { tool, startedAt: ending.at, ended: ending, ...(by === undefined ? {} : { by }) }
  }))
  if (another) await quietly(() => toast(promptLine(tool, ending)))
}

/** A run in the background ended on its log's verdict: shown on the band while it's still this run's. */
async function showEndingOf({ runValue }: Pick<Reach, 'runValue'>, startedAt: number, ending: NonNullable<BandRun['ended']>): Promise<void> {
  await quietly(() => updateValue(runValue, runState.initial, run => (run?.startedAt === startedAt && !run.ended ? endedRun(run, ending) : run)))
}

/**
 * The CLI's JSON answer, nothing when it printed nothing and ended well, as `card --save` does, or why there's none: it
 * couldn't run, or gave no answer xcrew could read.
 */
async function asked({ spawn, root, now, buildValue }: RunReach, args: string[], stdin?: string, waitsOn?: WaitsOn): Promise<{ answer: unknown } | { failed: string }> {
  let ran: Ran
  try {
    ran = await xcrew({ spawn, root, now, buildValue }, args, stdin, waitsOn)
  } catch (error) {
    return { failed: couldntRun(args, error) }
  }
  if (endedQuietly(ran)) return { answer: undefined }
  const answered = answerOf(ran)
  return answered === undefined ? { failed: readLine(args, ran) } : { answer: answered }
}

/**
 * The CLI's JSON answer for a call that waits on it, or nothing. A failure is said each time, with the call's result,
 * as the call goes without its fact; it shows on the band until your next prompt, or until it answers.
 */
async function answer({ spawn, root, now, buildValue, problemsValue }: AnswerReach, args: string[], stdin?: string): Promise<unknown> {
  return answerFor({ spawn, root, now, buildValue, problemsValue }, args, stdin, true)
}

/**
 * The CLI's JSON answer for a read nobody waits on, as the band's, or nothing. A failure is said once, until the read
 * answers, with the next result of xcrew's tools; it shows on the band as a waited-on read's does.
 */
async function answerInBackground({ spawn, root, now, buildValue, problemsValue }: AnswerReach, args: string[], stdin?: string): Promise<unknown> {
  return answerFor({ spawn, root, now, buildValue, problemsValue }, args, stdin, false)
}

async function answerFor({ spawn, root, now, buildValue, problemsValue }: Pick<AnswerReach, 'spawn' | 'root' | 'now' | 'buildValue' | 'problemsValue'>, args: string[], stdin: string | undefined, waited: boolean): Promise<unknown> {
  const conversation = conversations
  const reply = await asked({ spawn, root, now, buildValue }, args, stdin)
  // Recorded before the answer goes back, so the result it's for says it; one that outlived its conversation, as
  // across a `/clear`, was that conversation's.
  if (conversation === conversations) readWent({ problemsValue }, args.join(' '), 'failed' in reply ? reply.failed : undefined, waited)
  return 'answer' in reply ? reply.answer : undefined
}

/** The CLI reads that failed, as Claude is told them and the band shows them. */
const failedReads = new FailedReads()
/** Counts the conversations a `/clear` or `/resume` started over from, so a read can tell it outlived its own. */
let conversations = 0

/** Records how a read went (`FailedReads.went`), and redraws the band when that changes what it shows. */
function readWent({ problemsValue }: Pick<Reach, 'problemsValue'>, question: string, failed: string | undefined, waited: boolean): void {
  if (failedReads.went(question, failed, waited) === undefined) return
  void quietly(() => showVisibleProblems({ problemsValue }))
}

async function runPhase({ spawn, root, now, after, buildValue, problemsValue }: AnswerReach, tool: string, launches: boolean, since: number, expectedTests: number | undefined, log: string | undefined) {
  return phaseOf(await answerInBackground({ spawn, root, now, after, buildValue, problemsValue }, phaseArgs(tool, launches, since, expectedTests, log)))
}

/**
 * Whether the project's generator reads YAML, kept once the CLI has answered: asked again after setup or a generate, and
 * next time when the CLI couldn't answer. Two callers at once each ask, as neither waits on the other's read.
 */
let yamlRead: boolean | undefined

async function readsYaml({ spawn, root, now, after, buildValue, problemsValue }: AnswerReach): Promise<boolean> {
  if (yamlRead !== undefined) return yamlRead
  const answered = await answer({ spawn, root, now, after, buildValue, problemsValue }, ['project'])
  if (answered !== undefined) yamlRead = readsYamlOf(answered)
  return readsYamlOf(answered)
}

async function isGeneratedProject({ spawn, root, now, after, buildValue, problemsValue }: AnswerReach): Promise<boolean> {
  return isGeneratedOf(await answer({ spawn, root, now, after, buildValue, problemsValue }, ['project']))
}

/** A CLI command's own text, or why it couldn't run. */
function cliText({ spawn, root, now, buildValue }: RunReach, args: string[]): Promise<string> {
  return printedText({ spawn, root, now, buildValue }, args, undefined, ran => `${ran.stdout}${ran.stderr}`)
}

/**
 * What a CLI command printed, as `printed` reads it from the run, or why it couldn't run. With nothing printed, what it
 * wrote instead, or how it ended, is the answer.
 */
async function printedText({ spawn, root, now, buildValue }: RunReach, args: string[], stdin: string | undefined, printed: (ran: Ran) => string): Promise<string> {
  let ran: Ran
  try {
    ran = await xcrew({ spawn, root, now, buildValue }, args, stdin)
  } catch (error) {
    return couldntRun(args, error)
  }
  return printedOr(args, ran, printed(ran))
}

/** Opens the setup form and reads its choices behind it; where nothing draws pickers, names the skill. */
async function openForm({ spawn, root, now, buildValue, formValue, openPane, surfaces }: RunReach & Pick<Reach, 'formValue' | 'openPane' | 'surfaces'>): Promise<string> {
  if (!drawsForm((await quietly(() => surfaces())) ?? [])) return NO_FORM
  await updateValue(formValue, formState.initial, () => ({ choices: null, picks: {} }))
  const opened = await openPane({ id: SETUP_PANE, title: 'xcrew setup' })
  if (!opened.isPlaced) return `The setup form couldn't be placed${'reason' in opened && opened.reason ? `: ${opened.reason}` : ''}. /xcrew:setup, the skill, sets xcrew up from here.`
  // The pane says it's reading meanwhile; the command's own line waits for the choices.
  await quietly(() => readChoices({ spawn, root, now, buildValue, formValue }))
  return 'The setup form is open in a pane: pick, then Write config.'
}

/** Reads what setup offers, for `container` when the person picked one, and starts the picks from it. */
async function readChoices({ spawn, root, now, buildValue, formValue }: RunReach & Pick<Reach, 'formValue'>, container?: string, written?: string[]): Promise<void> {
  // The form says it when there's no answer.
  const reply = await asked({ spawn, root, now, buildValue }, ['setup', '--choices', ...(container ? ['--container', container] : [])])
  await updateValue(formValue, formState.initial, form => formWithChoices(form, 'answer' in reply ? reply.answer : undefined, 'failed' in reply ? reply.failed : undefined, container, written))
}

async function pickInForm({ spawn, root, now, buildValue, formValue }: RunReach & Pick<Reach, 'formValue'>, key: string, value: string): Promise<void> {
  if (key === 'container') {
    await updateValue(formValue, formState.initial, form => ({ choices: null, picks: { ...(form?.picks ?? {}), container: value } }))
    return readChoices({ spawn, root, now, buildValue, formValue }, value)
  }
  const pick = PICK_KEYS[key]
  if (!pick) return
  await updateValue(formValue, formState.initial, form => formWithPick(form, pick, value))
}

/** Runs `xcrew setup` with the picks, shows what it said, and has Claude told once when it wrote the config. */
async function writeFromForm({ spawn, root, now, after, buildValue, problemsValue, formValue, wroteConfigValue, sessionId }: AnswerReach & Pick<Reach, 'formValue' | 'wroteConfigValue' | 'sessionId'>): Promise<void> {
  // Taken in one update, so a second press while the first writes finds it taken.
  let form: SetupForm | null = null
  await updateValue(formValue, formState.initial, current => {
    if (!current?.choices || current.isWriting) return current
    form = current
    return { ...current, isWriting: true, written: undefined }
  })
  const taken = form as SetupForm | null
  if (!taken?.choices) return
  const said = await cliText({ spawn, root, now, buildValue }, setupArgs(taken.choices, taken.picks))
  const written = said.split('\n').filter(line => line.trim() !== '')
  await updateValue(formValue, formState.initial, current => (current ? { ...current, isWriting: false, written } : current))
  if (said.includes(WROTE)) {
    await quietly(() => updateValue(wroteConfigValue, wroteConfigState.initial, () => true))
    afterSetup({ spawn, root, now, after, buildValue, problemsValue, sessionId })
    // The config is xcrew's now: the form says so, and a second write needs no --force.
    await quietly(() => readChoices({ spawn, root, now, buildValue, formValue }, taken.picks.container, written))
  }
}

/** Setup may have written the profiles: their scheme is read again, and whether MobileBuildMCP needs a restart. */
function afterSetup({ spawn, root, now, after, buildValue, problemsValue, sessionId }: AnswerReach & Pick<Reach, 'sessionId'>): void {
  sessionProfileSchemes = new Map()
  void quietly(() => loadProblems({ spawn, root, now, after, buildValue, problemsValue, sessionId }))
}

/**
 * Asks the CLI to drop this checkout's finished test-run bundles, which it does only once setup recorded that choice
 * (`xcrew tidy`). Deleting several gigabytes takes a moment, so it's never awaited, and one runs at a time.
 */
function tidy({ spawn, root, now, after, buildValue, problemsValue }: AnswerReach): void {
  // One waiting is enough: it lists the folder when it starts, after the runs that ended meanwhile.
  if (tidyWaits) return
  tidyWaits = true
  tidying = tidying.then(() => { tidyWaits = false; return answerInBackground({ spawn, root, now, after, buildValue, problemsValue }, ['tidy']) }).catch(() => undefined)
}

/** The tidy in flight, so test runs ending together delete one after another, and whether another waits behind it. */
let tidying: Promise<unknown> = Promise.resolve()
let tidyWaits = false

/**
 * Saves the project card for this folder and branch, for the session-start hook to print: Claude Code passes over a
 * plugin's prompt hooks on some plans, so the card can't ride on a prompt. After the ledger's own writes; best-effort,
 * never awaited, and saved one at a time.
 */
function saveCard({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd }: AnswerReach & Pick<Reach, 'getStored' | 'storedKeys' | 'cwd'>): void {
  cardWrites = cardWrites
    .then(async () => {
      const card = await cardNow({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd })
      const saved = card && JSON.stringify(card)
      if (!saved || saved === lastSavedCard) return
      await answerInBackground({ spawn, root, now, after, buildValue, problemsValue }, ['card', '--save'], saved)
      lastSavedCard = saved
    })
    .catch(() => undefined)
}

/**
 * What the mod knows of this folder and branch: the run scopes of this repository, still fresh, and the branch's
 * ledger as `/xcrew ledger` shows it, read once the ledger's pending writes have landed. The card and the evidence read
 * the same.
 */
async function branchState({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd }: AnswerReach & Pick<Reach, 'getStored' | 'storedKeys' | 'cwd'>) {
  await ledgerWrites
  const [folder, at] = await Promise.all([cwd(), now()])
  const projectRoot = await sessionRoot({ spawn, root, now, after, buildValue, problemsValue, cwd })
  const kept = await storedHistory({ getStored, storedKeys })
  const scopes = kept.filter(entry => entry.root === projectRoot && !isStale(entry.updated, at, keptDaysNow()))
  const { head, ledger } = await branchLedger({ spawn, root, now, after, buildValue, problemsValue, getStored })
  return { folder, now: at, head, scopes, entries: ledger?.entries ?? [], updated: ledger?.updated, keptDays: keptDaysNow() }
}

/** The card as the CLI keeps it: its folder and branch, the time of its newest data, and its text, if it has any. */
async function cardNow({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd }: AnswerReach & Pick<Reach, 'getStored' | 'storedKeys' | 'cwd'>): Promise<SavedCard | undefined> {
  const { folder, now: at, head, scopes, entries, updated, keptDays } = await branchState({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd })
  return head ? savedCard({ folder, head, now: at, scopes, entries, updated, keptDays }) : undefined
}

/** The evidence for this branch, as the CLI words it from the ledger. */
async function evidenceNow({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd }: AnswerReach & Pick<Reach, 'getStored' | 'storedKeys' | 'cwd'>): Promise<string> {
  const { head, entries } = await branchState({ spawn, root, now, after, buildValue, problemsValue, getStored, storedKeys, cwd })
  if (!head) return EVIDENCE_UNAVAILABLE
  // Its stdout alone: the block is pasted into a pull request as it is, and stderr is the shim's and the tools' own.
  return printedText({ spawn, root, now, buildValue }, ['evidence'], evidenceInput(entries), ran => ran.stdout)
}

/**
 * Every run scope the store holds under this version's keys, with its root, its passing and failed runs' durations, when
 * a run last updated it, and its test total.
 */
async function storedHistory({ getStored, storedKeys }: Pick<Reach, 'getStored' | 'storedKeys'>): Promise<{ key: string; root: string; scope: string; runs: number[]; failed: number[]; updated: unknown; tests?: number }[]> {
  const scoped = historyScopes(await storedKeys())
  return Promise.all(scoped.map(async ({ key, root, scope }) => {
    const [runs, failed, updated, tests] = await Promise.all([historyKey, failedKey, updatedKey, testsKey].map(name => quietly(() => getStored(name(key)))))
    return { key, root, scope, runs: Array.isArray(runs) ? (runs as number[]) : [], failed: Array.isArray(failed) ? (failed as number[]) : [], updated, ...(typeof tests === 'number' ? { tests } : {}) }
  }))
}

/**
 * The root of this session's repository, as `xcrew project --branch` names it, else the session's folder: kept once
 * read, so a read the CLI never answers holds up only its own caller.
 */
let sessionRootRead: string | undefined

async function sessionRoot({ spawn, root, now, after, buildValue, problemsValue, cwd }: AnswerReach & Pick<Reach, 'cwd'>): Promise<string> {
  if (sessionRootRead !== undefined) return sessionRootRead
  const current = await currentHead({ spawn, root, now, after, buildValue, problemsValue })
  const named = current?.root
  // Only a root the CLI named is kept: one it couldn't name yet, as while it builds, is asked for again.
  if (named !== undefined) sessionRootRead = named
  return named ?? (await quietly(() => cwd())) ?? ''
}

/** Whether a timer reads the other worktrees' runs: set before any wait, so callers at once start one. */
let followingElsewhere = false
/** When the last read of the other worktrees' runs that the CLI answered was asked, while they're followed. */
let elsewhereReadAt: number | undefined

/**
 * The scheme each MobileBuildMCP profile builds with, for a call that names none, once the CLI has answered: the config's
 * active one under `''`. Read again after setup.
 */
let sessionProfileSchemes = new Map<string, { scheme?: string }>()

async function profileScheme({ spawn, root, now, after, buildValue, problemsValue }: AnswerReach): Promise<string | undefined> {
  const profile = currentProfile()
  const cached = sessionProfileSchemes.get(profileKey())
  if (cached) return cached.scheme
  const answered = await answer({ spawn, root, now, after, buildValue, problemsValue }, ['project', '--profiles', ...(profile === undefined ? [] : ['--profile', profile])])
  if (answered === undefined) return undefined
  const scheme = profileSchemeOf(answered)
  sessionProfileSchemes.set(profileKey(), scheme === undefined ? {} : { scheme })
  return scheme
}

/**
 * Where MobileBuildMCP reads Xcode's selection and whether it follows it, once the CLI has answered; null when Xcode
 * doesn't host the server. Kept across a cleared conversation, as the server is.
 */
let xcodeSelection: { state: string; follows: boolean } | null | undefined

/**
 * Reads the selection at the server's start once: a CLI that couldn't answer, or found no server yet, is asked again.
 * Two callers at once each ask, as neither waits on the other's read.
 */
async function readXcodeStart({ spawn, root, now, after, buildValue, problemsValue }: AnswerReach): Promise<{ state: string; follows: boolean } | null | undefined> {
  if (xcodeSelection !== undefined) return xcodeSelection
  const listings = listingsSeen()
  const answered = await answer({ spawn, root, now, after, buildValue, problemsValue }, ['project', '--xcode'])
  if (xcodeHostsServerOf(answered) === undefined) return undefined
  const selection = xcodeSelectionOf(answered)
  if (selection) xcodeStarted(selection.scheme, selection.activeProfile, listings)
  xcodeSelection = selection ? { state: selection.state, follows: selection.follows } : null
  return xcodeSelection
}

/** A scope's passing and failed runs before this one, read when it began: none once no run has updated it for weeks. */
async function earlierRuns({ getStored }: Pick<Reach, 'getStored'>, key: string | undefined, now: number | undefined): Promise<{ passed: number[]; failed: number[]; xcode?: string }> {
  if (key === undefined) return { passed: [], failed: [] }
  const [passed, failed, updated, xcode] = await Promise.all([historyKey, failedKey, updatedKey, xcodeKey].map(name => quietly(() => getStored(name(key)))))
  const build = typeof xcode === 'string' ? { xcode } : {}
  // Runs from weeks ago say nothing about this one: they don't count, and this run starts the line afresh.
  if (now !== undefined && isStale(updated, now, keptDaysNow())) return { passed: [], failed: [], ...build }
  return { passed: Array.isArray(passed) ? (passed as number[]) : [], failed: Array.isArray(failed) ? (failed as number[]) : [], ...build }
}

/** Drops a scope's keys, its durations first: should a later delete fail, nothing is left to count or to be dated afresh. */
async function dropScope({ dropStored }: Pick<Reach, 'dropStored'>, key: string): Promise<void> {
  await quietly(() => dropStored(historyKey(key)))
  await Promise.all(SCOPE_PREFIXES.filter(prefix => prefix !== DURATIONS_PREFIX).map(prefix => quietly(() => dropStored(`${prefix}${key}`))))
}

/**
 * Leaves the history with this version's keys, each holding runs a run wrote lately: a scope stored before keys held
 * their root, one no run has updated for as long as the history is kept, and one with no runs, all go.
 */
async function pruneHistory({ now, getStored, storedKeys, dropStored }: Pick<Reach, 'now' | 'getStored' | 'storedKeys' | 'dropStored'>): Promise<void> {
  const [keys, at] = await Promise.all([storedKeys(), now()])
  await Promise.all([...storedScopes(keys)].map(async key => {
    const [runs, failed, updated] = await Promise.all([historyKey(key), failedKey(key), updatedKey(key)].map(name => getStored(name)))
    if (keepsScope(key, runs, failed, updated, at, keptDaysNow())) return
    await dropScope({ dropStored }, key)
  }))
}

/**
 * Drops the scopes and ledgers of checkouts that are gone, as a worktree removed since, as the CLI finds them: each
 * checkout asked about once, apart from the card, which covers only the session's own; nothing when the CLI can't say.
 */
async function pruneGone({ spawn, root, now, after, buildValue, problemsValue, storedKeys, dropStored }: AnswerReach & Pick<Reach, 'storedKeys' | 'dropStored'>): Promise<void> {
  const keys = await storedKeys()
  const scopes = [...storedScopes(keys)].flatMap(key => {
    const folder = keyParts(key)?.root
    return folder ? [{ key, root: folder }] : []
  })
  const ledgers = keys.flatMap(key => {
    const folder = ledgerRoot(key)
    return folder ? [{ key, root: folder }] : []
  })
  const roots = [...new Set([...scopes, ...ledgers].map(entry => entry.root))]
  if (roots.length === 0) return
  const gone = new Set(goneOf(await answerInBackground({ spawn, root, now, after, buildValue, problemsValue }, ['gone', ...roots])))
  await Promise.all([
    ...scopes.filter(entry => gone.has(entry.root)).map(entry => dropScope({ dropStored }, entry.key)),
    ...ledgers.filter(entry => gone.has(entry.root)).map(entry => quietly(() => dropStored(entry.key))),
  ])
}

/** Counts a full-suite run of `scope`: how many it has had this session, this one included. */
async function countFullRun({ loopValue }: Pick<Reach, 'loopValue'>, scope: string): Promise<number> {
  let count = 0
  await updateValue(loopValue, loopState.initial, runs => {
    count = (typeof runs[scope] === 'number' ? runs[scope] : 0) + 1
    return { ...runs, [scope]: count }
  })
  return count
}

/** The checkout the CLI names, read at each ask, so a switch in Bash or outside the session shows at the next (docs/findings.md, *The branch a run is on*). */
async function currentHead(reach: AnswerReach): Promise<Head | undefined> {
  return headOf(await answer(reach, ['project', '--branch']))
}

/** The checkout the CLI names, and its ledger. */
async function branchLedger({ spawn, root, now, after, buildValue, problemsValue, getStored }: AnswerReach & Pick<Reach, 'getStored'>): Promise<{ head?: Head; ledger?: Ledger }> {
  const head = await currentHead({ spawn, root, now, after, buildValue, problemsValue })
  if (!head) return {}
  const ledger = ledgerOf(await getStored(ledgerKey(head)))
  return { head, ...(ledger ? { ledger } : {}) }
}

/**
 * What was decided for a call when Claude Code checked it, by `tool_use_id`, until the call's hooks read it (`Verdict`).
 */
const checked = new Map<string, Verdict>()

/** The result Claude Code gave a call refused elsewhere, kept while xcrew's hooks read it as a deny, by `tool_use_id`. */
const handedUp = new Map<string, ToolCallResult>()

/** The call's result kept in `handedUp`, taken out, or none. */
function takeHandedUp(id: string | undefined): ToolCallResult | undefined {
  const original = id === undefined ? undefined : handedUp.get(id)
  if (id !== undefined) handedUp.delete(id)
  return original
}

/** A call's verdict when Claude Code checked it: refused by the stale-project check, with its reason, or let through by that check without a generate. */
type Verdict = { refused: string } | { letThrough: readonly string[]; marks: readonly Mark[] }

/** The calls Claude Code allowed to run (`tool.run`), by `tool_use_id`, until the innermost `tool.call` hook reads it. */
const ran = new Set<string>()

/** Whether the call ran, taken out of `ran`. */
function takeRan(id: string | undefined): boolean {
  return id !== undefined && ran.delete(id)
}

/**
 * A finished run as the band draws it: its pointer at the failures pane only while the pane has a list to show. A run a
 * resume brings back comes without one, as only the run is kept with the conversation.
 */
async function withListedFailures({ failuresValue }: Pick<Reach, 'failuresValue'>, run: BandRun): Promise<BandRun> {
  if (!run.ended?.hasFailures) return run
  const list = await quietly(() => readValue(failuresValue, failuresState.initial))
  return list ? run : { ...run, ended: { ...run.ended, hasFailures: false } }
}

/** Drops a call's verdict, as when the call ended without its hooks reading it. */
function forgetVerdict(id: string | undefined): void {
  if (id !== undefined) checked.delete(id)
}

/** Each kind of verdict, by its one key. */
type VerdictKind = Verdict extends infer V ? (V extends unknown ? keyof V : never) : never

/** The call's verdict of that kind, taken out of `checked`, or none. */
function takeVerdict<Kind extends VerdictKind>(id: string | undefined, kind: Kind): Extract<Verdict, Record<Kind, unknown>> | undefined {
  const verdict = id === undefined ? undefined : checked.get(id)
  if (id === undefined || !verdict || !(kind in verdict)) return undefined
  checked.delete(id)
  return verdict as Extract<Verdict, Record<Kind, unknown>>
}

/**
 * Keeps a call's wait before it reached its server when it came to a second or more: the steps timed, and the rest as
 * `other`. Bookkeeping: never awaited by the call.
 */
async function keepWait({ now, getStored, setStored }: Pick<Reach, 'now' | 'getStored' | 'setStored'>, tool: string, from: number | undefined, steps: Step[]): Promise<void> {
  const to = await quietly(() => now())
  const wait = waitOf(tool, from, to, steps)
  if (!wait) return
  const kept = keptTimings(await quietly(() => getStored(TIMINGS_KEY)), wait)
  await quietly(() => setStored(TIMINGS_KEY, kept))
}

/** Whether the next prompt is still to read the doctor: the first after a `/clear`, a `/resume` or a compaction, or after a failed read. */
let doctorOnNextPrompt = false
/** Whether a failed doctor read has had its one retry since the conversation began or was last compacted. */
let retriedRead = false

/** Forgets what the conversation was told: a new one's warnings show again, and the pin is named again. */
function startOver(): void {
  retriedRead = false
  sessionRootRead = undefined
  sessionProfileSchemes = new Map()
  found = []
  pinsNamed.clear()
  yamlRead = undefined
  agentDescriptions.clear()
  concurrencyGiven.clear()
  loopLater.clear()
  // The conversation before's failed reads were its own.
  failedReads.clear()
  conversations += 1
}

/** The doctor's last answer, which the band shows until the next: bookkeeping a reload may start over. */
let found: Problem[] = []

/**
 * The doctor's runs asked for, and the newest whose answer the band shows: an older answer that lands after a newer one
 * is left, so a read begun before setup wrote never undoes one begun after. Nothing waits on another's read.
 */
let problemsAsked = 0
let problemsShown = 0

/** Asks the doctor what's wrong and keeps what the band shows, with a redraw when new warnings' time ends. */
async function loadProblems({ spawn, root, now, after, buildValue, problemsValue, sessionId }: AnswerReach & Pick<Reach, 'sessionId'>): Promise<void> {
  const generation = ++problemsAsked
  await readProblems({ spawn, root, now, after, buildValue, problemsValue, sessionId }, generation)
}

async function readProblems({ spawn, root, now, after, buildValue, problemsValue, sessionId }: AnswerReach & Pick<Reach, 'sessionId'>, generation: number): Promise<void> {
  // Named, the session is where the CLI records the mod as loaded, before its checks run.
  const session = await quietly(() => sessionId())
  const answered = await answerInBackground({ spawn, root, now, after, buildValue, problemsValue }, ['doctor', '--problems', '--json', ...(session ? ['--session', session] : [])])
  // A doctor that couldn't run says nothing about what's fixed: the band stays as it was. Its first failure in a conversation,
  // and the first after each compaction, is tried once more on the next prompt, so the mod is still recorded as loaded.
  if (answered === undefined) {
    if (!retriedRead) (retriedRead = true), (doctorOnNextPrompt = true)
    return
  }
  await applyNewestProblems({ problemsValue }, generation, problemsOf(answered))
}

/**
 * Reads the doctor again while it has a problem on the band, as after a run's end or a generate, which may have fixed it,
 * as by generating the workspace it said is missing. A clean band asks nothing: the read is one CLI call, once per event.
 */
function recheckProblems(reach: AnswerReach & Pick<Reach, 'sessionId'>): void {
  if (found.length > 0) void quietly(() => loadProblems(reach))
}

/** Shows the problems one doctor run found, unless a run asked for later has already shown its own. */
async function applyNewestProblems({ problemsValue }: Pick<Reach, 'problemsValue'>, generation: number, problems: Problem[]): Promise<void> {
  if (generation < problemsShown) return
  problemsShown = generation
  // Each problem names its fix, so each stays until a later run finds it fixed (docs/findings.md, *How long a doctor's
  // warning stays*).
  found = problems
  await showVisibleProblems({ problemsValue })
}

async function showVisibleProblems({ problemsValue }: Pick<Reach, 'problemsValue'>): Promise<void> {
  await updateValue(problemsValue, problemsState.initial, () => mostSerious([...found, ...failedReads.shown()]))
}

/** Looking at the failures, or closing them, takes the failed run off the band. */
async function dismissFailedRun({ now, runValue }: Pick<Reach, 'now' | 'runValue'>): Promise<void> {
  failureClosedAt = await quietly(() => now())
  await quietly(() => updateValue(runValue, runState.initial, run => (run?.ended && !run.ended.ok ? null : run)))
}

/** When the person last closed a failed run: one whose ending was still waiting for the overlap check stays closed. */
let failureClosedAt: number | undefined

async function recordRun({ failuresValue, closePane }: Pick<Reach, 'failuresValue' | 'closePane'>, run: string, ok: boolean, items: Failure[], cause?: string): Promise<void> {
  const list = await readValue(failuresValue, failuresState.initial)
  const after = afterRun(list, run, ok, items, cause)
  if (after.list !== list) await updateValue(failuresValue, failuresState.initial, () => after.list)
  if (after.closesPane) await closePane({ id: FAILURES_PANE })
}

/** Opens the pane and says, in one line, what it holds. */
async function openFailures({ failuresValue, openPane }: Pick<Reach, 'failuresValue' | 'openPane'>): Promise<string> {
  await openPane({ id: FAILURES_PANE, title: 'Failures' })
  return summary(await readValue(failuresValue, failuresState.initial))
}

/** In Claude Code's default layout the pane's close mark can't be clicked; this closes it from the prompt. */
async function closeFailures({ closePane }: Pick<Reach, 'closePane'>): Promise<string> {
  await closePane({ id: FAILURES_PANE })
  return 'Closed the failures pane.'
}

/** The card's saves, one after another, so a later one never lands before an earlier. */
let cardWrites: Promise<unknown> = Promise.resolve()
/** The card last saved, so one that hasn't changed isn't saved again. */
let lastSavedCard: string | undefined
/** The calls moved to the background, by the task their handle named, until its notification's row is drawn. */
const backgrounded = new Map<string, Backgrounded>()

/** What Claude has read of each scheme's concurrency diagnostics this session: the highest count and the files counted. */
const concurrencyGiven = new Map<string, ConcurrencyGiven>()

/** The pins Claude has read of this session: each is named with the first failure it may explain, and not again. */
const pinsNamed = new Set<string>()
/** The ledger writes in flight, one after another, so two runs ending together each keep their entries. */
let ledgerWrites: Promise<unknown> = Promise.resolve()
/** How many ledger writes this session has queued: a run that sees it change knows the ledger may have a new red. */
let ledgerWritesQueued = 0

/**
 * Whether a test run asks the CLI for its passed tests: only while its branch's ledger, once the writes before it are
 * done, holds a red with no green, so a passing run on a clean ledger reads no test list. A branch the CLI can't name
 * keeps no ledger, so nothing is asked; nor when the store can't be read, as bookkeeping never fails a run.
 */
async function asksForPassed({ spawn, root, now, after, buildValue, problemsValue, getStored }: AnswerReach & Pick<Reach, 'getStored'>, kind: string): Promise<boolean> {
  if (kind !== 'test') return false
  await ledgerWrites
  const reply = await quietly(() => branchLedger({ spawn, root, now, after, buildValue, problemsValue, getStored }))
  return (reply?.ledger?.entries ?? []).some(entry => !entry.green)
}

/**
 * Writes a finished test run into its branch's ledger. What the CLI says, the branch and a repeated run's flaky marks, is
 * read here, in the hook the run's result is in; the write itself waits for the writes before it, which are the store's
 * alone, so no hook waits on the CLI through it. The marks are worked out from the ledger once the writes queued before
 * are done, and again when another run queued one meanwhile, so two runs ending together each count.
 */
async function recordLedger({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, dropStored }: AnswerReach & Pick<Reach, 'getStored' | 'setStored' | 'storedKeys' | 'dropStored'>, run: TestRun): Promise<void> {
  const head = await currentHead({ spawn, root, now, after, buildValue, problemsValue })
  if (!head) return
  const key = ledgerKey(head)
  for (;;) {
    const queued = ledgerWritesQueued
    await ledgerWrites
    // A repeated run's flaky marks are the CLI's to work out, from the marks kept and the run's repeated tests.
    const marks = run.repeated?.length ? flakyMarksOf(await answer({ spawn, root, now, after, buildValue, problemsValue }, ['flaky'], JSON.stringify({ marks: await keptMarks({ getStored }, key), repeated: run.repeated }))) : undefined
    if (ledgerWritesQueued !== queued) continue
    ledgerWritesQueued += 1
    ledgerWrites = ledgerWrites.then(() => writeLedger({ getStored, setStored, storedKeys, dropStored }, key, run, marks)).catch(() => undefined)
    return
  }
}

/** The flaky marks a branch's ledger keeps, as the CLI works on them. */
async function keptMarks({ getStored }: Pick<Reach, 'getStored'>, key: string): Promise<{ test: string; failed: number; runs: number; passes: number }[]> {
  return (ledgerOf(await getStored(key))?.entries ?? []).flatMap(entry => (entry.flaky ? [{ test: entry.test, failed: entry.flaky.failed, runs: entry.flaky.runs, passes: entry.flaky.passes ?? 0 }] : []))
}

/** Writes a run into its branch's ledger, and drops the ledgers no run has written for as long as the history is kept. */
async function writeLedger({ getStored, setStored, storedKeys, dropStored }: Pick<Reach, 'getStored' | 'setStored' | 'storedKeys' | 'dropStored'>, key: string, run: TestRun, marks: ReturnType<typeof flakyMarksOf>): Promise<void> {
  const ledger = ledgerOf(await getStored(key))
  await setStored(key, afterTestRun(ledger, run, marks, keptDaysNow()))
  const keys = await storedKeys()
  const others = keys.filter(stored => stored.startsWith(LEDGER_PREFIX) && stored !== key)
  const stored = Object.fromEntries(await Promise.all(others.map(async other => [other, await getStored(other)] as const)))
  await Promise.all(staleLedgers(stored, run.at, keptDaysNow()).map(stale => quietly(() => dropStored(stale))))
}

/**
 * Each subagent's short description by its id, once a list named it or didn't: an id no list names is a workflow's agent
 * or the engine's own fork, which no later list names either. A list that fails is asked again.
 */
const agentDescriptions = new Map<string, string | undefined>()

/** The short description of the subagent whose loop a call runs in; none on the main loop. */
async function agentDescription({ listAgents }: Pick<Reach, 'listAgents'>, agentId: string | undefined): Promise<string | undefined> {
  if (agentId === undefined) return undefined
  if (!agentDescriptions.has(agentId)) {
    const agents = await listAgents()
    agentDescriptions.set(agentId, shortDescription(agents.find(agent => agent.id === agentId)?.description))
  }
  return agentDescriptions.get(agentId)
}

/**
 * Reads the other worktrees' runs into the line: what the CLI answers, or what it held, through one read it can't answer.
 * Each read says when the last answered one was asked, for the CLI to count a log written since as a run going.
 */
async function readElsewhere({ spawn, root, now, after, buildValue, problemsValue, elsewhereValue, invalidate }: AnswerReach & Pick<Reach, 'elsewhereValue' | 'invalidate'>): Promise<void> {
  const asked = await quietly(() => now())
  const since = elsewhereReadAt
  const elsewhere = elsewhereOf(await answerInBackground({ spawn, root, now, after, buildValue, problemsValue }, ['runs', ...(since === undefined ? [] : ['--since', String(since)])]))
  if (elsewhere !== undefined && asked !== undefined) elsewhereReadAt = asked
  const at = await quietly(() => now())
  if (at === undefined) return
  await quietly(() => updateValue(elsewhereValue, elsewhereState.initial, held => afterRead(held, elsewhere, at)))
  await quietly(() => invalidate('ui.render'))
}

/** Reads the other worktrees' runs now, then every few seconds until none shows and no run of this session's goes. */
async function followElsewhere({ spawn, root, now, after, buildValue, problemsValue, runValue, elsewhereValue, invalidate, every }: AnswerReach & Pick<Reach, 'runValue' | 'elsewhereValue' | 'invalidate' | 'every'>): Promise<void> {
  // Taken before any wait, so callers at once start one timer.
  if (followingElsewhere) return readElsewhere({ spawn, root, now, after, buildValue, problemsValue, elsewhereValue, invalidate })
  followingElsewhere = true
  await readElsewhere({ spawn, root, now, after, buildValue, problemsValue, elsewhereValue, invalidate })
  let reading = false
  const timer = await quietly(() =>
    every(ELSEWHERE_EVERY_MS, async () => {
      // A read that outlasts the period isn't joined by another.
      if (reading) return
      reading = true
      try {
        await readElsewhere({ spawn, root, now, after, buildValue, problemsValue, elsewhereValue, invalidate })
        const [shown, run] = await Promise.all([quietly(() => readValue(elsewhereValue, elsewhereState.initial)), quietly(() => readValue(runValue, runState.initial))])
        if (shown || (run && !run.ended)) return
        timer?.cancel()
        followingElsewhere = false
        elsewhereReadAt = undefined
      } finally {
        reading = false
      }
    }),
  )
  if (!timer) {
    followingElsewhere = false
    elsewhereReadAt = undefined
  }
}

/** The ledger of the branch checked out now, after the writes of a run that just ended, as `text` words it. */
async function ledgerNow({ spawn, root, now, after, buildValue, problemsValue, getStored }: AnswerReach & Pick<Reach, 'getStored'>, text: (ledger: Ledger | undefined, head: Head) => string = ledgerText): Promise<string> {
  await ledgerWrites
  const { head, ledger } = await branchLedger({ spawn, root, now, after, buildValue, problemsValue, getStored })
  return head ? text(ledger, head) : LEDGER_UNAVAILABLE
}

/** `/xcrew history`: this repository's scopes, those a run updated within the history's time; an undated one is dated now. */
async function history({ spawn, root, now, after, buildValue, problemsValue, getStored, setStored, storedKeys, dropStored, cwd }: AnswerReach & Pick<Reach, 'getStored' | 'setStored' | 'storedKeys' | 'dropStored' | 'cwd'>): Promise<string> {
  const projectRoot = await sessionRoot({ spawn, root, now, after, buildValue, problemsValue, cwd })
  const everyScope = await storedHistory({ getStored, storedKeys })
  const stored = everyScope.filter(entry => entry.root === projectRoot)
  const keys = stored.map(entry => entry.key)
  const updated = Object.fromEntries(stored.map(entry => [entry.key, entry.updated]))
  // Dating and dropping lines is bookkeeping: without a clock the history still shows, all of it.
  const at = await quietly(() => now())
  const { kept, stamp, gone } = at === undefined ? { kept: keys, stamp: [], gone: [] } : keptHistory(keys, updated, at, keptDaysNow())
  await Promise.all(stamp.map(key => quietly(() => setStored(updatedKey(key), at))))
  await Promise.all(gone.map(key => dropScope({ dropStored }, key)))
  const byKey = new Map(stored.map(entry => [entry.key, entry]))
  return historyText(kept.flatMap(key => {
    const entry = byKey.get(key)
    return entry ? [{ tool: entry.scope, runs: entry.runs, failed: entry.failed }] : []
  }))
}
