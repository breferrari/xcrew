import { readKey, type Problem } from './cli'
import { withContext } from './timing'

/** How a read went changed what the band shows: it answered after failing, or it failed for the first time. */
export type ReadChange = 'answered' | 'new'

/**
 * The CLI reads that failed, as Claude is told them and the band shows them. A failure of a read a call waits on is said
 * each time, as that call goes without its fact; one nobody waits on, as the band's, is said once until it answers.
 * Either shows on the band until the person sends a prompt, as it names no fix of theirs; an answer takes it back from both.
 */
export class FailedReads {
  /** The reads whose last try failed and no result has said yet, by `readKey`: each said once. */
  private readonly unsaid = new Map<string, string>()
  /**
   * The reads nobody waits on whose failure was said, by `saidName`: the read by `readKey`, so `runs --overlapped --since
   * … --until …` is one read across runs, and the failure's own line, so a different failure is said too. Each goes once
   * its read answers.
   */
  private readonly said = new Set<string>()
  /** The reads whose last try failed, by `readKey`, as the band shows them, and those of them a prompt has since seen. */
  private readonly failing = new Map<string, Problem>()
  private readonly seen = new Set<string>()

  /** Records how a read of `question` went: what that changes on the band, if anything. */
  went(question: string, failed: string | undefined, waited: boolean): ReadChange | undefined {
    const read = readKey(question)
    const id = `xcrew/read ${read}`
    if (failed === undefined) {
      this.unsaid.delete(read)
      for (const said of [...this.said]) if (said.startsWith(`${read}\n`)) this.said.delete(said)
      this.seen.delete(read)
      return this.failing.delete(read) ? 'answered' : undefined
    }
    const isNew = !this.failing.has(read)
    this.failing.set(read, { status: 'warn', id, message: failed })
    const said = saidName(question, failed)
    if (waited || !this.said.has(said)) this.unsaid.set(read, failed)
    if (!waited) this.said.add(said)
    return isNew ? 'new' : undefined
  }

  /**
   * A prompt the person sent had the band in front of them: the failed reads it showed leave it. One that keeps failing
   * stays recorded, hidden, so it isn't new again; only an answer, then a failure, shows it again.
   */
  seenAtPrompt(): void {
    for (const read of this.failing.keys()) this.seen.add(read)
  }

  /** The failed reads the band shows: those no prompt has seen yet. */
  shown(): Problem[] {
    return [...this.failing].filter(([read]) => !this.seen.has(read)).map(([, problem]) => problem)
  }

  /** The failed reads no result has said yet, taken to be said now. */
  take(): string[] {
    const lines = [...this.unsaid.values()]
    this.unsaid.clear()
    return lines
  }

  /** A command's text with the failed reads no result has said yet after it. */
  withText(text: string): string {
    return [text, ...this.take()].join('\n')
  }

  /** A result of xcrew's tools with the failed reads not said yet; a refused call leaves them to the next. */
  withResult<Result extends { deny?: unknown; context?: readonly string[] }>(result: Result): Result {
    if (result.deny !== undefined || this.unsaid.size === 0) return result
    return withContext(result, ...this.take())
  }

  /** Forgets them all: the conversation before's failed reads were its own. */
  clear(): void {
    this.unsaid.clear()
    this.said.clear()
    this.failing.clear()
    this.seen.clear()
  }
}

/** A background read's failure as it's said once: the read by `readKey`, then the failure's line. */
function saidName(question: string, failed: string): string {
  const read = readKey(question)
  // The failure's line names the read: by its moments too, which are left out of it here.
  return `${read}\n${failed.replaceAll(question, read)}`
}
