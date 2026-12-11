import { expect, test } from 'claude-code/testing'
import { readValue, updateValue } from './state'

/** A value held as `$.state` holds it: its version counts the writes, and a write given another version misses. */
function held<T>(value: T | undefined, version = value === undefined ? 0 : 1) {
  const cell = { value, version, writes: 0 }
  return {
    cell,
    get: async () => ({ value: cell.value, version: cell.version }),
    set: async (next: T, options: { ifVersion: number }) => {
      cell.writes += 1
      if (options.ifVersion !== cell.version) return { isSet: false as const, version: cell.version }
      cell.value = next
      cell.version += 1
      return { isSet: true as const, version: cell.version }
    },
  }
}

test('a value never written reads as its initial, and a written one as itself', async () => {
  expect(await readValue(held<number | null>(undefined).get, null)).toBe(null)
  expect(await readValue(held<number | null>(3).get, null)).toBe(3)
  expect(await readValue(held<boolean>(false).get, true)).toBe(false)
})

test('a change applies to the initial while nothing is written, writes at the version it read, and answers what it wrote', async () => {
  const count = held<number>(undefined)
  expect(await updateValue(count.get, count.set, 10, value => value + 1)).toBe(11)
  expect(count.cell).toEqual({ value: 11, version: 1, writes: 1 })
})

test('a change another write beat is read and applied again, until it lands', async () => {
  const count = held<number>(1)
  let beaten = 2
  const set = async (next: number, options: { ifVersion: number }) => {
    // Another write lands between this one's read and its write, twice.
    if (beaten-- > 0) count.cell.version += 1
    return count.set(next, options)
  }
  const seen: number[] = []
  expect(await updateValue(count.get, set, 0, value => (seen.push(value), value * 2))).toBe(2)
  expect(seen).toEqual([1, 1, 1])
  expect(count.cell.writes).toBe(3)
})

test('a change beaten on every one of its 64 tries writes nothing and fails', async () => {
  const count = held<number>(1)
  const set = async (next: number, options: { ifVersion: number }) => {
    count.cell.version += 1
    return count.set(next, options)
  }
  await expect(updateValue(count.get, set, 0, value => value + 1)).rejects.toThrow('nothing was written')
  expect(count.cell.writes).toBe(64)
  expect(count.cell.value).toBe(1)
})
