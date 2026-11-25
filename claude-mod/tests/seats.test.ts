import { describe, expect, test } from 'claude-code/testing'

import { readSeats, type SeatFile, type SeatIo, type SeatRow, seatsDir, sessionsDir, startTimeOf, useConfigDir } from '../hooks/seats'

const HOME = '/home/t'

// A /proc/<pid>/stat line whose field 22 is `start`. The command name holds
// a space and a `)`, which is why fields are counted from the last `)`.
const stat = (pid: number, start: string) =>
  `${pid} (claude (x) y) S 1 ${pid} ${pid} 0 -1 4194560 ` +
  `1 2 3 4 5 6 7 8 20 0 12 0 ${start} 999 99 18446744073709551615`

const seat = (pid: number, procStart: string, writtenAt = 1000): SeatFile => ({
  pid,
  procStart,
  sessionId: `session-${pid}`,
  model: 'claude-opus-5-5',
  binding: { noteId: 849, title: 'TODO lane-mod-s1 (2026-10-29)', lane: 'lane-mod-s1' },
  worktree: '~/repos/burl-lane-mod-s1',
  writtenAt,
})

// The disk as a map of path to text; a path not in it is missing.
function disk(files: Record<string, string>): SeatIo {
  return {
    list: async dir =>
      Object.keys(files)
        .filter(path => path.startsWith(`${dir}/`))
        .map(path => path.slice(dir.length + 1)),
    read: async path => files[path] ?? null,
  }
}

// A seat as a live session leaves it: its per-pid file, Claude Code's
// sessions file, and its /proc stat, all with one procStart.
const live = (pid: number, start: string): Record<string, string> => ({
  [`${HOME}/.claude/burl-mod/seats/${pid}.json`]: JSON.stringify(seat(pid, start)),
  [`${HOME}/.claude/sessions/${pid}.json`]: JSON.stringify({ pid, procStart: start }),
  [`/proc/${pid}/stat`]: stat(pid, start),
})

const none: ReadonlyMap<number, SeatRow> = new Map()

describe('startTimeOf', () => {
  test('reads field 22, counted from the last parenthesis', () => {
    expect(startTimeOf(stat(42, '216666348'))).toBe('216666348')
  })

  test('answers null for a line with no command name', () => {
    expect(startTimeOf('garbage')).toBe(null)
  })
})

describe('readSeats', () => {
  test('lists a live seat', async () => {
    const rows = await readSeats(disk(live(3604542, '216666348')), HOME, 5000, none)

    expect([...rows.keys()]).toEqual([3604542])
    expect(rows.get(3604542)).toEqual({ seat: { ...seat(3604542, '216666348'), waits: [] }, readAt: 5000, isHeld: false })
  })

  test('keeps the waits a seat published, and leaves out one not spelled as a wait', async () => {
    const files = live(3604542, '216666348')
    const good = { kind: 'question', id: 'w1', noteId: 1135, stableId: '01a1aaf232787e6b8d517a3169f2932a', title: 'Item 9b', noteTitle: 'REVIEW' }
    const text = { kind: 'text', id: 'w2', text: 'your Mac upload' }
    const bad = { kind: 'question', id: 'w3', noteId: '1135' }
    files[`${HOME}/.claude/burl-mod/seats/3604542.json`] = JSON.stringify({ ...seat(3604542, '216666348'), waits: [good, bad, text], waitsReadAt: 4000 })

    const rows = await readSeats(disk(files), HOME, 5000, none)

    expect(rows.get(3604542)?.seat.waits).toEqual([good, text])
    expect(rows.get(3604542)?.seat.waitsReadAt).toBe(4000)
  })

  test("drops a kill -9'd seat whose sessions file and per-pid file both remain", async () => {
    const files = live(3604542, '216666348')
    delete files['/proc/3604542/stat']
    const rows = await readSeats(disk({ ...files, ...live(7, '100') }), HOME, 5000, none)

    // The live neighbour is listed, so the empty answer for the dead one is
    // the rule at work, not a reader that lists nothing.
    expect([...rows.keys()]).toEqual([7])
  })

  test('drops a file whose pid was reused, by procStart against /proc field 22', async () => {
    const files = live(3604542, '216666348')
    files['/proc/3604542/stat'] = stat(3604542, '300000000')
    files[`${HOME}/.claude/sessions/3604542.json`] = JSON.stringify({ pid: 3604542, procStart: '300000000' })
    const rows = await readSeats(disk({ ...files, ...live(7, '100') }), HOME, 5000, none)

    expect([...rows.keys()]).toEqual([7])
  })

  test('drops a seat whose sessions file names another procStart, even when /proc agrees', async () => {
    const files = live(3604542, '216666348')
    files[`${HOME}/.claude/sessions/3604542.json`] = JSON.stringify({ pid: 3604542, procStart: '1' })
    const rows = await readSeats(disk(files), HOME, 5000, none)

    expect(rows.size).toBe(0)
  })

  test('keeps the last good row, with its age, when the file is truncated mid-write', async () => {
    const files = live(3604542, '216666348')
    const first = await readSeats(disk(files), HOME, 5000, none)
    const path = `${HOME}/.claude/burl-mod/seats/3604542.json`
    files[path] = (files[path] ?? '').slice(0, 30)
    const second = await readSeats(disk(files), HOME, 9000, first)

    expect(second.get(3604542)).toEqual({ seat: { ...seat(3604542, '216666348'), waits: [] }, readAt: 5000, isHeld: true })
  })

  test('lists nothing for a truncated file it never read whole', async () => {
    const files = live(3604542, '216666348')
    const path = `${HOME}/.claude/burl-mod/seats/3604542.json`
    files[path] = (files[path] ?? '').slice(0, 30)
    const rows = await readSeats(disk(files), HOME, 5000, none)

    expect(rows.size).toBe(0)
  })
})

// A session started with CLAUDE_CONFIG_DIR keeps its sessions entry under that
// folder, so the mod looks there and publishes its seat file beside it (836
// backlog). Unset or empty is `~/.claude`, as it always was.
describe('the Claude config folder', () => {
  test('moves the sessions and the seats folders under CLAUDE_CONFIG_DIR', () => {
    useConfigDir('/cfg/work')
    try {
      expect(sessionsDir(HOME)).toBe('/cfg/work/sessions')
      expect(seatsDir(HOME)).toBe('/cfg/work/burl-mod/seats')
    } finally {
      useConfigDir(undefined)
    }
  })

  test('is ~/.claude when unset or empty, and a later unset undoes an earlier set', () => {
    for (const unset of [undefined, '']) {
      useConfigDir('/cfg/work')
      useConfigDir(unset)

      expect(sessionsDir(HOME)).toBe('/home/t/.claude/sessions')
      expect(seatsDir(HOME)).toBe('/home/t/.claude/burl-mod/seats')
    }
  })

  test('lists a seat from the moved folders, and none from ~/.claude', async () => {
    const files = {
      '/cfg/work/burl-mod/seats/7.json': JSON.stringify(seat(7, '700')),
      '/cfg/work/sessions/7.json': JSON.stringify({ pid: 7, procStart: '700', sessionId: 'session-7' }),
      '/proc/7/stat': stat(7, '700'),
    }
    useConfigDir('/cfg/work')
    try {
      expect([...(await readSeats(disk(files), HOME, 5000, new Map())).keys()]).toEqual([7])
    } finally {
      useConfigDir(undefined)
    }

    expect([...(await readSeats(disk(files), HOME, 5000, new Map())).keys()]).toEqual([])
  })
})
