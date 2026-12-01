import type { StaleProject } from '../../types'
import { generatedApps } from './tools'
import { joined } from './format'

/**
 * Builds after a manifest edit. The generated project changes only when the generator runs again, so a build before
 * that builds the project as it was, and its errors don't say why. Tuist rewrites only the files whose content changed,
 * so the project's file times can't tell a stale project from a current one (docs/findings.md): the mark comes from
 * what this session did. A Tuist app also has a generate stamp, which every generate moves, so a generate the mod
 * doesn't see, from a project's own pre-build hook or the person's terminal, clears the mark too. The decision is made
 * when Claude Code checks the call, after those hooks ran. The first build after an edit is refused once; the next goes
 * through, since an app without a stamp may have been generated where the mod can't see.
 */

/**
 * What Claude reads after editing a manifest. `seesGenerates` when the app has a generate stamp: then a project's own
 * hook running the generate is seen, and the note says one may.
 */
export function editedNote(generate: string, seesGenerates: boolean): string {
  const hook = seesGenerates ? " A project's own hook or script may run it when a build starts." : ''
  return `xcrew: this is one of the project's manifests, so the generated project changes only once \`${generate}\` runs from the project's root.${hook}`
}

/**
 * Why the first build or test after a manifest edit is refused. `offersRetry` when an app has no generate stamp, so a
 * generate outside the session goes unseen and the next build goes through in its place.
 */
export function refusal(generates: readonly string[], offersRetry: boolean): string {
  return (
    `xcrew: the project's manifests changed since it was last generated, so this would build the project as it was. ` +
    `It builds as the manifests are once ${listed(generates)} ${generates.length > 1 ? 'have' : 'has'} run from the project's root` +
    (offersRetry ? `; if the person regenerated ${generates.length > 1 ? 'them' : 'it'} already, the next try goes through.` : '.')
  )
}

/**
 * Why a build is held back again after the edit a build was refused for is undone: the person may have generated from
 * the edit meanwhile, which the mod can't see, and the next build goes through.
 */
export function refusalAfterUndo(generates: readonly string[]): string {
  return (
    `xcrew: the manifest edit a build was refused for is undone, but the project may have been generated from that edit since, in the person's own terminal, so the generated project may still hold it. ` +
    `It builds as the manifests are once ${listed(generates)} ${generates.length > 1 ? 'have' : 'has'} run from the project's root; if it wasn't generated, the next try goes through.`
  )
}

/** What Claude reads after an edit that puts the manifests back as the last generate read them. */
export const UNDONE_NOTE = "xcrew: this edit puts the project's manifests back as the last generate read them, so the next build or test needs no generate."

/**
 * What Claude reads after the build it tried again without a generate. `seesGenerates` when every app has a generate
 * stamp: then none ran, and the build used the project as it was.
 */
export function letThroughNote(generates: readonly string[], seesGenerates: boolean): string {
  if (seesGenerates) return `xcrew: ${listed(generates)} ${generates.length > 1 ? "haven't" : "hasn't"} run since a manifest edit, so this built the project as it was.`
  return `xcrew: this ran without ${listed(generates)} since a manifest edit, taken as regenerated where xcrew can't see, so it may have built the project as it was.`
}

/** The commands in code, one after another: `a`, `b` and `c`. */
function listed(generates: readonly string[]): string {
  return joined(generates.map(generate => `\`${generate}\``))
}

/** One app's stale mark. */
export type Mark = StaleProject['marks'][number]

/** Whether two marks are the same, as they were when read. */
export function sameMark(a: Mark, b: Mark): boolean {
  return JSON.stringify(a) === JSON.stringify(b)
}

/** The marks of a stale project, or none: a session that began on an older mod may hold another shape. */
export function marksOf(stale: StaleProject | null | undefined): readonly Mark[] {
  return Array.isArray(stale?.marks) ? stale.marks : []
}

/**
 * The marks after an edit to an app's manifests: one per app, and a build refused again for it. Of two commands for
 * the app, the one that holds the other stays, so an install a dependency edit needs isn't lost to a later edit. The
 * mark keeps each edited file's hash from before its first edit since the last generate (`before`, null when it couldn't
 * be read), so an edit undone can be told, and the app's generate stamp as this edit read it, so only a generate after
 * the latest edit clears it.
 */
export function marked(stale: StaleProject | null, mark: { app: string; generate: string; stamp?: string }, file?: { path: string; before: string | null }): StaleProject {
  const earlier = marksOf(stale).find(other => other.app === mark.app)
  const generate = earlier?.generate.includes(mark.generate) ? earlier.generate : mark.generate
  // An earlier edit without its hash, as an older mod marked one, can't be told undone: nor can the mark, whatever follows.
  const files = earlier && !earlier.files ? (file ? { [file.path]: null } : {}) : { ...(file && { [file.path]: file.before }), ...earlier?.files }
  const kept = {
    app: mark.app,
    generate,
    ...(Object.keys(files).length > 0 ? { files } : {}),
    ...(mark.stamp === undefined ? {} : { stamp: mark.stamp }),
    ...(earlier?.wasRefused ? { wasRefused: true as const } : {}),
  }
  return { marks: [...marksOf(stale).filter(other => other.app !== mark.app), kept], refused: false }
}

/**
 * Whether a mark's edits are all undone: each file it holds has the hash it had before its first edit, `now` giving
 * the hashes read now. A file whose hash couldn't be read, then or now, leaves the edit standing, and so does a mark a
 * build was refused for: the person may have generated from the edit since.
 */
export function isUndone(mark: Mark, now: Readonly<Record<string, string | undefined>>): boolean {
  return !mark.wasRefused && isBack(mark, now)
}

/** Whether a mark a build was refused for has its edits all undone since: it still holds the build back, once. */
export function isUndoneAfterRefusal(mark: Mark, now: Readonly<Record<string, string | undefined>>): boolean {
  return mark.wasRefused === true && isBack(mark, now)
}

/** Whether each file a mark holds has the hash it had before its first edit. */
function isBack(mark: Mark, now: Readonly<Record<string, string | undefined>>): boolean {
  const files = Object.entries(mark.files ?? {})
  return files.length > 0 && files.every(([path, before]) => now[path] === before)
}

/** The stale project as a refusal leaves it: each mark refused for, and the next build let through. */
export function refused(stale: StaleProject | null): StaleProject | null {
  return stale && { marks: marksOf(stale).map(mark => ({ ...mark, wasRefused: true as const })), refused: true }
}

/**
 * Whether an app was generated since its mark's latest edit: its stamp, `now` giving the stamps read now, moved from
 * the one that edit read. An app without a stamp, then or now, tells nothing, and neither does one still empty.
 */
export function isGeneratedSince(mark: Mark, now: Readonly<Record<string, string | undefined>>): boolean {
  const stamp = now[mark.app]
  return mark.stamp !== undefined && stamp !== undefined && stamp !== '' && stamp !== mark.stamp
}

/**
 * The stale project without the marks found undone or generated since, as they were when read: a mark changed since, by
 * an edit meanwhile, stays. Null when none is left.
 */
export function withoutMarks(stale: StaleProject | null, gone: readonly Mark[]): StaleProject | null {
  const left = marksOf(stale).filter(mark => !gone.some(other => sameMark(other, mark)))
  return left.length > 0 && stale ? { ...stale, marks: left } : null
}

/**
 * The marks after a generate that succeeded: each app it names is up to date, matched by its path from the root or a
 * longer path ending in it; one generate that names none may have run in any app, and clears them all. A build is
 * refused again for the marks left.
 */
export function afterGenerate(stale: StaleProject | null, command: string): StaleProject | null {
  const ran = generatedApps(command)
  const isGenerated = (app: string) => ran.some(path => path === undefined || path === app || (app !== '' && path.endsWith(`/${app}`)))
  const left = marksOf(stale).filter(mark => !isGenerated(mark.app))
  return left.length > 0 ? { marks: left, refused: false } : null
}
