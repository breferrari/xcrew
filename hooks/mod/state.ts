/**
 * The state library's `read` and `update` for one of the mod's values, over the `state.get` and `state.set` calls a
 * hook makes of it itself, so the mods API goes to no function. The same steps as the library's, read in Claude Code's
 * bundled `claude-code` module: a value never written reads as its atom's initial; a change reads, applies, writes at
 * the version it read, and on a miss starts over, up to 64 tries.
 */

/** A hook's own `state.get` of one value. */
export type GetState<T> = () => Promise<{ value: T | undefined; version: number }>

/** A hook's own `state.set` of one value. */
export type SetState<T> = (value: T, options: { ifVersion: number }) => Promise<{ isSet: boolean }>

/** One of the mod's values, as a hook reaches it: its own `state.get` and `state.set` of it. */
export type Value<T> = { get: GetState<T>; set: SetState<T> }

/** How many times a change is read and tried before it fails, as the library's `update` bounds it. */
const TRIES = 64

/** The value, or `initial` while none is written. */
export async function readValue<T>({ get }: Pick<Value<T>, 'get'>, initial: T): Promise<T> {
  const held = await get()
  return held.value === undefined ? initial : held.value
}

/** Writes `change` of the value as it stands, again on each miss; answers what it wrote. */
export async function updateValue<T>({ get, set }: Value<T>, initial: T, change: (value: T) => T): Promise<T> {
  for (let tries = 0; tries < TRIES; tries += 1) {
    const held = await get()
    const next = change(held.value === undefined ? initial : held.value)
    if ((await set(next, { ifVersion: held.version })).isSet) return next
  }
  throw new Error('the value was written by another every time it was read, up to the bound on tries; nothing was written')
}
