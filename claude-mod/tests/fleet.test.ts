import { describe, expect, test } from 'claude-code/testing'

import {
  countStaleSockets,
  type FirstTask,
  type FleetRow,
  NoteReadings,
  orderRows,
  paneOf,
  readFleet,
  shortModel,
  socketsDirOf,
} from '../hooks/fleet'
import type { SeatFile, SeatIo, SeatRow } from '../hooks/seats'

const HOME = '/home/t'

const stat = (pid: number, start: string) =>
  `${pid} (claude) S 1 ${pid} ${pid} 0 -1 4194560 1 2 3 4 5 6 7 8 20 0 12 0 ${start} 999 99`

const environ = (pane: string) => `HOME=/home/t\0ZELLIJ_PANE_ID=${pane}\0TERM=xterm\0`

const seatFile = (pid: number, procStart: string, sessionId = `session-${pid}`): SeatFile => ({
  pid,
  procStart,
  sessionId,
  model: 'claude-opus-5-5',
  binding: { noteId: 891, title: 'TODO lane-mod-s4 (2026-10-30)', lane: 'lane-mod-s4' },
  worktree: '~/repos/burl-lane-mod-s4',
  writtenAt: 1000,
})

function disk(files: Record<string, string>): SeatIo {
  return {
    list: async dir =>
      Object.keys(files)
        .filter(path => path.startsWith(`${dir}/`))
        .map(path => path.slice(dir.length + 1)),
    read: async path => files[path] ?? null,
  }
}

// A live session as Claude Code leaves it, without the mod: its sessions
// file, its /proc stat and its environment.
const session = (pid: number, start: string, pane: string, name = `seat-${pid}`) => ({
  [`${HOME}/.claude/sessions/${pid}.json`]: JSON.stringify({
    pid,
    procStart: start,
    sessionId: `session-${pid}`,
    name,
    status: 'busy',
    entrypoint: 'cli',
  }),
  [`/proc/${pid}/stat`]: stat(pid, start),
  [`/proc/${pid}/environ`]: environ(pane),
})

// The same session with the mod running in it: its per-pid file as well.
const modSession = (pid: number, start: string, pane: string) => ({
  ...session(pid, start, pane),
  [`${HOME}/.claude/burl-mod/seats/${pid}.json`]: JSON.stringify(seatFile(pid, start)),
})

const none: ReadonlyMap<number, SeatRow> = new Map()
const pids = (rows: readonly FleetRow[]) => rows.map(row => row.pid)

describe('readFleet', () => {
  test('lists every live session once, with its name, state and pane', async () => {
    const { rows } = await readFleet(
      disk({ ...session(10, '100', '0', 'burl-coordinator'), ...session(11, '101', '7') }),
      HOME,
      5000,
      none,
    )

    expect(rows.map(({ pid, name, status, pane }) => ({ pid, name, status, pane }))).toEqual([
      { pid: 10, name: 'burl-coordinator', status: 'busy', pane: '0' },
      { pid: 11, name: 'seat-11', status: 'busy', pane: '7' },
    ])
  })

  test('lists a session without the mod with no seat, so its model reads ?', async () => {
    const { rows } = await readFleet(disk({ ...session(10, '100', '0'), ...modSession(11, '101', '7') }), HOME, 5000, none)

    expect(rows.map(row => [row.pid, row.seat?.seat.model ?? null])).toEqual([
      [10, null],
      [11, 'claude-opus-5-5'],
    ])
  })

  test("drops a kill -9'd session whose sessions file and seat file both remain", async () => {
    const files: Record<string, string> = { ...modSession(10, '100', '0'), ...session(11, '101', '7') }
    delete files['/proc/10/stat']
    delete files['/proc/10/environ']
    const { rows } = await readFleet(disk(files), HOME, 5000, none)

    // The live neighbour is listed, so the dead one's absence is the rule
    // at work, not a reader that lists nothing.
    expect(pids(rows)).toEqual([11])
  })

  test('drops a session whose pid was reused, by procStart against /proc field 22', async () => {
    const files: Record<string, string> = { ...session(10, '100', '0'), ...session(11, '101', '7') }
    files['/proc/10/stat'] = stat(10, '999')
    const { rows } = await readFleet(disk(files), HOME, 5000, none)

    expect(pids(rows)).toEqual([11])
  })

  test('lists nothing for a seat file or a socket with no sessions file', async () => {
    const files: Record<string, string> = { ...modSession(10, '100', '0'), ...session(11, '101', '7') }
    delete files[`${HOME}/.claude/sessions/10.json`]
    files['/run/user/1000/cc-socks/1609777.sock'] = ''
    const { rows } = await readFleet(disk(files), HOME, 5000, none)

    expect(pids(rows)).toEqual([11])
  })

  test('drops a sessions file that names another pid than its own', async () => {
    const files: Record<string, string> = { ...session(10, '100', '0'), ...session(11, '101', '7') }
    // 10.json names pid 11, with pid 10's own start time, so only the pid
    // check can drop it.
    files[`${HOME}/.claude/sessions/10.json`] = JSON.stringify({ pid: 11, procStart: '100', sessionId: 'session-11', entrypoint: 'cli' })
    const { rows } = await readFleet(disk(files), HOME, 5000, none)

    expect(pids(rows)).toEqual([11])
  })

  test('lists a claude -p run nowhere, and a session with no entrypoint nowhere either', async () => {
    const files: Record<string, string> = { ...session(10, '100', '0'), ...session(11, '101', '0'), ...session(12, '102', '7') }
    const sdk = JSON.parse(files[`${HOME}/.claude/sessions/11.json`] ?? '{}') as Record<string, unknown>
    files[`${HOME}/.claude/sessions/11.json`] = JSON.stringify({ ...sdk, kind: 'interactive', entrypoint: 'sdk-cli' })
    const bare = JSON.parse(files[`${HOME}/.claude/sessions/12.json`] ?? '{}') as Record<string, unknown>
    delete bare.entrypoint
    files[`${HOME}/.claude/sessions/12.json`] = JSON.stringify(bare)
    const { rows, livePids } = await readFleet(disk(files), HOME, 5000, none)

    expect(pids(rows)).toEqual([10])
    // Still live, so its socket is not stale.
    expect([...livePids].sort()).toEqual([10, 11, 12])
  })

  test('counts a socket as stale only when no live session has its pid, seat or not', async () => {
    const files: Record<string, string> = { ...session(10, '100', '0'), ...session(11, '101', '0') }
    const sdk = JSON.parse(files[`${HOME}/.claude/sessions/11.json`] ?? '{}') as Record<string, unknown>
    files[`${HOME}/.claude/sessions/11.json`] = JSON.stringify({ ...sdk, entrypoint: 'sdk-cli' })
    const { livePids } = await readFleet(disk(files), HOME, 5000, none)
    const names = ['10.sock', '11.sock', '1609777.sock', '71037.sock', '10.abc.key']

    expect(countStaleSockets(names, livePids)).toBe(2)
  })

  test('counts nothing, and says so, when the sockets directory could not be listed', () => {
    expect(countStaleSockets(null, new Set([10]))).toBe(null)
  })

  test('takes the sockets directory from a session socket path', () => {
    expect(socketsDirOf('/run/user/1000/cc-socks/2144930.sock')).toBe('/run/user/1000/cc-socks')
  })

  test('shows no seat for a seat file written under an earlier session id', async () => {
    const files: Record<string, string> = modSession(10, '100', '0')
    files[`${HOME}/.claude/burl-mod/seats/10.json`] = JSON.stringify(seatFile(10, '100', 'before-clear'))
    const { rows } = await readFleet(disk(files), HOME, 5000, none)

    expect(rows.map(row => [row.pid, row.seat])).toEqual([[10, null]])
  })

  test('reads the pane as null when the environment cannot be read', async () => {
    const files: Record<string, string> = session(10, '100', '0')
    delete files['/proc/10/environ']
    const { rows } = await readFleet(disk(files), HOME, 5000, none)

    expect(rows.map(row => [row.pid, row.pane])).toEqual([[10, null]])
  })
})

describe('paneOf', () => {
  test('reads ZELLIJ_PANE_ID out of a NUL-separated environment', () => {
    expect(paneOf(environ('11'))).toBe('11')
  })

  test('answers null when the variable is not there', () => {
    expect(paneOf('HOME=/home/t\0')).toBe(null)
  })
})

describe('orderRows', () => {
  const row = (pid: number, pane: string | null): FleetRow => ({
    pid,
    procStart: '1',
    sessionId: `s${pid}`,
    name: null,
    status: null,
    socketPath: null,
    pane,
    seat: null,
  })

  test('puts the reading session first, then panes in number order, then sessions with none', () => {
    const rows = [row(1, null), row(2, '10'), row(3, '9'), row(4, '6'), row(5, '0')]

    expect(pids(orderRows(rows, 4))).toEqual([4, 5, 3, 2, 1])
  })
})

describe('shortModel', () => {
  test('draws claude-opus-5-5 as opus-5.5', () => {
    expect(shortModel('claude-opus-5-5')).toBe('opus-5.5')
  })

  test('leaves an id in another spelling as it is', () => {
    expect(shortModel('gpt-x')).toBe('gpt-x')
  })
})

describe('NoteReadings', () => {
  const list = (done: number, open: number, text?: string): FirstTask => ({
    open: { count: open, tasks: text === undefined ? [] : [{ text }] },
    done: { count: done },
  })

  // A clock that moves 100 ms each time it is read.
  function clock(start: number) {
    let at = start - 100

    return async () => (at += 100)
  }

  test('reads each note once, with its count, next line and time', async () => {
    const notes = new NoteReadings()
    const sent: number[] = []
    await notes.readEach([831, 839], clock(1000), 9000, async id => {
      sent.push(id)
      return id === 831
        ? { open: { count: 3, tasks: [{ text: '(B) Correct the comment +lane-467 worktree:~/x', pairs: { worktree: '~/x' } }] }, done: { count: 3 } }
        : list(1, 6, 'red spec')
    })

    expect(sent).toEqual([831, 839])
    expect(notes.get(831)).toEqual({
      reading: { done: 3, total: 6, next: 'Correct the comment', readAt: 1200 },
      staleSince: null,
    })
    expect(notes.get(839).reading?.next).toBe('red spec')
  })

  test('sends nothing past the deadline, and marks what it did not reach stale', async () => {
    const notes = new NoteReadings()
    const sent: number[] = []
    await notes.readEach([831, 839], clock(1000), 1250, async id => {
      sent.push(id)
      return list(0, 1, 'x')
    })

    expect(sent).toEqual([831])
    expect(notes.get(839)).toEqual({ reading: null, staleSince: 1000 })
  })

  test('keeps the last count, stale since its read, while the gate is busy', async () => {
    const notes = new NoteReadings()
    await notes.readEach([831], clock(1000), 9000, async () => list(3, 3, 'x'))
    await notes.readEach([831], clock(5000), 9000, async () => 'busy')

    expect(notes.get(831)).toEqual({
      reading: { done: 3, total: 6, next: 'x', readAt: 1200 },
      staleSince: 1200,
    })
  })

  test('clears the stale mark when a later read answers', async () => {
    const notes = new NoteReadings()
    await notes.readEach([831], clock(1000), 9000, async () => null)
    await notes.readEach([831], clock(5000), 9000, async () => list(4, 2))

    expect(notes.get(831)).toEqual({ reading: { done: 4, total: 6, next: null, readAt: 5200 }, staleSince: null })
  })
})
