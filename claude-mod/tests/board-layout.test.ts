import { describe, expect, test } from 'claude-code/testing'

import { cellsOf } from '../hooks/band'
import { type Board, boardLines, NARROW_BELOW, textOf } from '../hooks/board'
import type { FleetRow, NoteReading } from '../hooks/fleet'
import { formatClock } from '../hooks/todo'

const NOW = 1_793_366_000_000

function row(pid: number, pane: string, name: string, status: string, note?: { id: number; lane: string }): FleetRow {
  return {
    pid,
    procStart: '1',
    sessionId: `s${pid}`,
    name,
    status,
    socketPath: `/run/cc-socks/${pid}.sock`,
    pane,
    seat:
      note === undefined
        ? null
        : {
            seat: {
              pid,
              procStart: '1',
              sessionId: `s${pid}`,
              model: 'claude-opus-5-5',
              binding: { noteId: note.id, title: `TODO ${note.lane} (2026-10-30)`, lane: note.lane },
              worktree: null,
              writtenAt: 0,
            },
            readAt: NOW,
            isHeld: false,
          },
  }
}

// board-narrow.svg's coordinator and one of its lanes, plus a session
// without the mod whose raw status no frame drew.
const FLEET = [
  row(8, '8', 'burl-p8-coordinator', 'idle'),
  row(2, '2', 'burl-p2-readonlyopen', 'busy', { id: 839, lane: 'lane-readonlyopen' }),
  row(9, '9', 'burl-p9-nomod', 'shell'),
]
// The coordinator's own mod publishes a seat file with no binding.
FLEET[0] = {
  ...FLEET[0]!,
  seat: {
    seat: { pid: 8, procStart: '1', sessionId: 's8', model: 'claude-opus-5-5', binding: null, worktree: null, writtenAt: 0 },
    readAt: NOW,
    isHeld: false,
  },
}

function board(over: Partial<Board> = {}, readings: Record<number, NoteReading> = {}, stale: Record<number, number> = {}): Board {
  return {
    rows: FLEET,
    ownPid: 8,
    readAt: NOW,
    staleSockets: 0,
    note: id => ({ reading: readings[id] ?? null, staleSince: stale[id] ?? null }),
    ...over,
  }
}

const READ: Record<number, NoteReading> = { 839: { done: 1, total: 7, next: 'red spec against master', readAt: NOW - 4_000 } }
const texts = (b: Board, width: number) => boardLines(b, width, NOW).map(textOf)

describe('the narrow board, below 104 columns', () => {
  test('draws a seat in two rows, cell for cell as board-narrow.svg', () => {
    const lines = texts(board({}, READ), 47)

    expect(lines.slice(2, 4)).toEqual([
      'burl-p8-coordinator     8 idle  opus-5.5',
      '  - no todo bound',
    ])
    expect(lines.slice(4, 6)).toEqual([
      'burl-p2-readonlyopen    2 busy  opus-5.5',
      '  lane-readonlyopen  839  #..... 1/7 4s',
    ])
  })

  test('shows a raw status as reported, and ? for the model of a session without the mod', () => {
    const lines = texts(board({}, READ), 52)

    expect(lines.slice(6, 8)).toEqual(['burl-p9-nomod           9 shell ?', '  - no todo bound'])
  })

  test('heads with the seat count, the busy count and the time of the list', () => {
    const [head, rule] = texts(board(), 52)

    expect(head).toBe(`FLEET 3 seats | 1 busy   ${formatClock(NOW).slice(0, 5)}`)
    expect(rule).toBe('-'.repeat(52))
  })

  test('says a count is stale since its last good read while its read is pending', () => {
    const lines = texts(board({}, READ, { 839: NOW - 4_000 }), 52)

    expect(lines[5]).toBe(`  lane-readonlyopen  839   1/7 stale since ${formatClock(NOW - 4_000)}`)
  })

  test('counts the stale sockets in one line, and says nothing when there are none', () => {
    expect(texts(board({ staleSockets: 4 }), 52).at(-1)).toBe('4 stale sockets, not listed')
    expect(texts(board({ staleSockets: 0 }), 52).some(line => line.includes('stale sockets'))).toBe(false)
  })

  test('keeps every line inside the dock', () => {
    for (const width of [46, 52, NARROW_BELOW - 1]) {
      for (const line of texts(board({ staleSockets: 4 }, READ, { 839: NOW }), width)) {
        expect(line.length).toBeLessThanOrEqual(width)
      }
    }
  })
})

describe('the wide board, from 104 columns', () => {
  test('switches layout at exactly 104 columns', () => {
    expect(texts(board(), 103)[2]).toContain('burl-p8-coordinator')
    expect(texts(board(), 104)[2]).toContain('SEAT')
  })

  test('draws one row per seat, and a lane its next line', () => {
    const lines = texts(board({}, READ), 104)

    expect(lines[4]).toBe(
      'burl-p2-readonlyopen      2 opus-5.5  busy        lane-readonlyopen  839   #...... 1/7 4s',
    )
    expect(lines[5]).toBe(`${' '.repeat(23)}next red spec against master`)
  })

  test('counts the unbound seats and the stale sockets in its footer', () => {
    const lines = texts(board({ staleSockets: 4 }, READ), 104)

    expect(lines.slice(-3)).toEqual([
      '2 seats have no todo bound: a seat binds by calling its bind_todo tool',
      '4 stale sockets, not listed',
      "read ~/.claude/sessions/*.json and each seat's published file; a count's age is since its read",
    ])
  })
})

test('a board with only this session says there are no other seats', () => {
  const lines = texts(board({ rows: [FLEET[0]!] }), 52)

  expect(lines).toContain('  No other seats.')
})

test('says it could not count the stale sockets when the directory could not be listed', () => {
  expect(texts(board({ staleSockets: null }), 52).at(-1)).toBe('stale sockets: ?')
  expect(texts(board({ staleSockets: null }, READ), 104)).toContain('stale sockets: ?')
})

describe('cells, not code units', () => {
  // Each CJK character is two cells wide and one UTF-16 unit long; the emoji
  // is two cells and two units, a surrogate pair.
  const wide = (name: string) => board({ rows: [{ ...FLEET[0]!, name }, FLEET[1]!] })

  test('a wide name is cut to its column, so the pane column stays put', () => {
    const lines = boardLines(wide('漢字漢字漢字漢字漢字漢字漢字'), 52, NOW)
    const name = lines[2]![0]!.text

    expect(cellsOf(name)).toBe(22)
    // Ten characters fill 20 cells, the ~ the 21st, and a pad space the 22nd.
    expect(name).toBe(`${'漢字'.repeat(5)}~ `)
    for (const line of lines) expect(cellsOf(textOf(line))).toBeLessThanOrEqual(52)
  })

  test('a name of emoji is cut between characters, never inside a surrogate pair', () => {
    const name = boardLines(wide('😀'.repeat(15)), 52, NOW)[2]![0]!.text

    expect(cellsOf(name)).toBe(22)
    expect(/[\ud800-\udbff](?![\udc00-\udfff])/.test(name)).toBe(false)
  })
})

// At 30 columns the seat row is longer than the dock, so how much room the
// wide name used decides where the rest of the row is cut.
test('a row after a wide name is cut at the dock in cells', () => {
  const lines = boardLines(board({ rows: [{ ...FLEET[0]!, name: '漢字'.repeat(7) }, FLEET[1]!] }), 30, NOW)

  for (const line of lines) expect(cellsOf(textOf(line))).toBeLessThanOrEqual(30)
})
