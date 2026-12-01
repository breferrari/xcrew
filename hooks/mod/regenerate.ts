import type { StaleProject } from '../../types'
import { generatedApps } from './tools'
import { joined } from './format'

/**
 * Builds after a manifest edit. The generated project changes only when the generator runs again, so a build before
 * that builds the project as it was, and its errors don't say why. Tuist rewrites only the files whose content changed,
 * so file times can't tell a stale project from a current one (docs/findings.md): the mark comes from what this
 * session did. The first build after an edit carries a line naming the command and clears the mark, since the project
 * may have been regenerated where the mod can't see: the person's terminal, or a project's own hook or script.
 */

/** What Claude reads after editing a manifest. */
export function editedNote(generate: string): string {
  return `xcrew: this is one of the project's manifests, so the generated project changes only once \`${generate}\` runs from the project's root. A project's own hook or script may also run it when a build starts; xcrew sees it only when Claude runs it.`
}

/** What Claude reads after an edit that puts the manifests back as the last generate read them. */
export const UNDONE_NOTE = "xcrew: this edit puts the project's manifests back as the last generate read them, so the next build or test needs no generate."

/** What Claude reads with the first build after a manifest edit when no generate was seen. */
export function unseenGenerateNote(generates: readonly string[]): string {
  return `xcrew: ${listed(generates)} ${generates.length > 1 ? "haven't" : "hasn't"} run in this session since a manifest edit, so this may have built the project as it was, unless the person or a project's own hook or script regenerated it.`
}

/** The commands in code, one after another: `a`, `b` and `c`. */
function listed(generates: readonly string[]): string {
  return joined(generates.map(generate => `\`${generate}\``))
}

type Mark = StaleProject['marks'][number]

/** The marks of a stale project, or none: a session that began on an older mod may hold another shape. */
export function marksOf(stale: StaleProject | null | undefined): readonly Mark[] {
  return Array.isArray(stale?.marks) ? stale.marks : []
}

/**
 * The marks after an edit to an app's manifests: one per app, the next build naming its command. Of two commands for
 * the app, the one that holds the other stays, so an install a dependency edit needs isn't lost to a later edit. The
 * mark keeps each edited file's hash from before its first edit since the last generate (`before`, null when it couldn't
 * be read), so an edit undone can be told.
 */
export function marked(stale: StaleProject | null, mark: { app: string; generate: string }, file?: { path: string; before: string | null }): StaleProject {
  const earlier = marksOf(stale).find(other => other.app === mark.app)
  const generate = earlier?.generate.includes(mark.generate) ? earlier.generate : mark.generate
  // An earlier edit without its hash, as an older mod marked one, can't be told undone: nor can the mark, whatever follows.
  const files = earlier && !earlier.files ? (file ? { [file.path]: null } : {}) : { ...(file && { [file.path]: file.before }), ...earlier?.files }
  const kept = { app: mark.app, generate, ...(Object.keys(files).length > 0 ? { files } : {}) }
  return { marks: [...marksOf(stale).filter(other => other.app !== mark.app), kept] }
}

/**
 * Whether a mark's edits are all undone: each file it holds has the hash it had before its first edit, `now` giving
 * the hashes read now. A file whose hash couldn't be read, then or now, leaves the edit standing.
 */
export function isUndone(mark: Mark, now: Readonly<Record<string, string | undefined>>): boolean {
  const files = Object.entries(mark.files ?? {})
  return files.length > 0 && files.every(([path, before]) => now[path] === before)
}

/**
 * The stale project without these marks, as they were when read: a mark changed since, by an edit meanwhile, stays.
 * Null when none is left.
 */
export function withoutMarks(stale: StaleProject | null, read: readonly Mark[]): StaleProject | null {
  const same = (mark: Mark) => read.some(gone => JSON.stringify(gone) === JSON.stringify(mark))
  const left = marksOf(stale).filter(mark => !same(mark))
  return left.length > 0 ? { marks: left } : null
}

/**
 * The marks after a generate that succeeded: each app it names is up to date, matched by its path from the root or a
 * longer path ending in it; one generate that names none may have run in any app, and clears them all. The next
 * build names the command for the marks left.
 */
export function afterGenerate(stale: StaleProject | null, command: string): StaleProject | null {
  const ran = generatedApps(command)
  const isGenerated = (app: string) => ran.some(path => path === undefined || path === app || (app !== '' && path.endsWith(`/${app}`)))
  const left = marksOf(stale).filter(mark => !isGenerated(mark.app))
  return left.length > 0 ? { marks: left } : null
}
