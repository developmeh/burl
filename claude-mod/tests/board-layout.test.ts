import { describe, expect, test } from 'claude-code/testing'

import { cellsOf } from '../hooks/band'
import { type Board, boardLines, NARROW_BELOW, textOf } from '../hooks/board'
import type { FleetRow, NoteReading } from '../hooks/fleet'
import type { McpServer } from '../hooks/mcp'
import type { SlotReading } from '../hooks/slots'
import { formatClock } from '../hooks/todo'

const NOW = 1_793_366_000_000
// board-narrow.svg's slots: four, all free, and no check held.
const FREE: SlotReading = { checks: [], slots: [1, 2, 3, 4].map(n => ({ lock: `slot${n}`, holder: null })), unreadable: [] }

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
    owner: 'Paul',
    staleSockets: 0,
    slots: FREE,
    home: '/home/t',
    note: id => ({ reading: readings[id] ?? null, staleSince: stale[id] ?? null }),
    ...over,
  }
}

const READ: Record<number, NoteReading> = { 839: { done: 1, total: 7, next: 'red spec against master', readAt: NOW - 4_000 } }
const texts = (b: Board, width: number) => boardLines(b, width, NOW).map(textOf)

describe('the narrow board, below 104 columns', () => {
  test('draws a seat in two rows, cell for cell as board-narrow.svg', () => {
    const lines = texts(board({}, READ), 47)

    expect(lines.slice(3, 5)).toEqual([
      'burl-p8-coordinator     8 idle  opus-5.5',
      '  - no todo bound',
    ])
    expect(lines.slice(5, 7)).toEqual([
      'burl-p2-readonlyopen    2 busy  opus-5.5',
      '  lane-readonlyopen  839  #..... 1/7 4s',
    ])
  })

  test('shows a raw status as reported, and ? for the model of a session without the mod', () => {
    const lines = texts(board({}, READ), 52)

    expect(lines.slice(7, 9)).toEqual(['burl-p9-nomod           9 shell ?', '  - no todo bound'])
  })

  test('heads with the seat count, the busy count, the time of the list and the slots', () => {
    const [head, slots, rule] = texts(board(), 52)

    expect(head).toBe(`FLEET 3 seats | 1 busy   ${formatClock(NOW).slice(0, 5)}`)
    expect(slots).toBe('check: free | slots 1-4 free')
    expect(rule).toBe('-'.repeat(52))
  })

  test('says a count is stale since its last good read while its read is pending', () => {
    const lines = texts(board({}, READ, { 839: NOW - 4_000 }), 52)

    expect(lines[6]).toBe(`  lane-readonlyopen  839   1/7 stale since ${formatClock(NOW - 4_000)}`)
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
    expect(texts(board(), 103)[3]).toContain('burl-p8-coordinator')
    expect(texts(board(), 104)[3]).toContain('SEAT')
  })

  test('draws one row per seat, and a lane its next line', () => {
    const lines = texts(board({}, READ), 104)

    expect(lines[5]).toBe(
      'burl-p2-readonlyopen      2 opus-5.5  busy        lane-readonlyopen  839   #...... 1/7 4s',
    )
    expect(lines[6]).toBe(`${' '.repeat(23)}next red spec against master`)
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
    const name = lines[3]![0]!.text

    expect(cellsOf(name)).toBe(22)
    // Ten characters fill 20 cells, the ~ the 21st, and a pad space the 22nd.
    expect(name).toBe(`${'漢字'.repeat(5)}~ `)
    for (const line of lines) expect(cellsOf(textOf(line))).toBeLessThanOrEqual(52)
  })

  test('a name of emoji is cut between characters, never inside a surrogate pair', () => {
    const name = boardLines(wide('😀'.repeat(15)), 52, NOW)[3]![0]!.text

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

describe('the check slot (plan 836, slice S5)', () => {
  const AT = NOW - 252_000
  const holder = (lock: string, pid: number, dir: string, isLive = true) => ({
    lock,
    pid,
    kind: 'check',
    dir,
    since: AT,
    command: 'just check',
    start: null as string | null,
    isLive,
    ancestors: [] as number[],
    seatAncestors: [] as number[],
  })
  // burl-p2-readonlyopen bound with its worktree, as board-check.svg's
  // burl-p4-heldroot is.
  const IN_WORKTREE = [
    FLEET[0]!,
    { ...FLEET[1]!, seat: { ...FLEET[1]!.seat!, seat: { ...FLEET[1]!.seat!.seat, worktree: '~/repos/burl-lane-ro' } } },
    FLEET[2]!,
  ]
  // The first check holds slot4 and the second slot3: a check walks the
  // slots from the top down.
  const held = (...checks: ReturnType<typeof holder>[]): SlotReading => ({
    checks,
    slots: [1, 2, 3, 4].map(n => ({ lock: `slot${n}`, holder: checks[4 - n] ?? null })),
    unreadable: [],
  })

  test('names the seat whose worktree holds the check, its slot and elapsed time, and its STATE reads CHECK', () => {
    const lines = texts(board({ rows: IN_WORKTREE, slots: held(holder('check', 70, '/home/t/repos/burl-lane-ro')) }, READ), 52)

    expect(lines.slice(1, 3)).toEqual(['check: burl-p2-readonlyopen 4:12 (slot4)', 'slots 1-3 free'])
    expect(lines[6]).toBe('burl-p2-readonlyopen    2 CHECK 4:12 opus-5.5')
  })

  test('keeps a holder and the free slots on one row when they fit, as board-check.svg does', () => {
    const lines = texts(board({ rows: IN_WORKTREE, slots: held(holder('check', 70, '/home/t/repos/burl-lane-ro')) }, READ), 60)

    expect(lines[1]).toBe('check: burl-p2-readonlyopen 4:12 (slot4) | slots 1-3 free')
  })

  test('draws the amber of a held check, in the header and in STATE', () => {
    const lines = boardLines(board({ rows: IN_WORKTREE, slots: held(holder('check', 70, '/home/t/repos/burl-lane-ro')) }, READ), 52, NOW)

    expect(lines[1]![0]!.tone).toBe('warn')
    expect(lines[6]!.find(segment => segment.text.startsWith('CHECK'))?.tone).toBe('warn')
  })

  test('says the holder is gone when its wrapper is, and never shows CHECK for it', () => {
    const lines = texts(board({ rows: IN_WORKTREE, slots: held(holder('check', 70, '/home/t/repos/burl-lane-ro', false)) }, READ), 52)

    expect(lines[1]).toBe('check: holder gone, pid 70 (slot4) | slots 1-3 free')
    expect(lines.some(line => line.includes('CHECK'))).toBe(false)
    expect(lines.some(line => line.includes('burl-p2-readonlyopen 4:12'))).toBe(false)
  })

  test('names a check run outside any seat\'s worktree by its directory', () => {
    const lines = texts(board({ slots: held(holder('check', 71, '/home/t/repos/burl-combined-1030g')) }), 52)

    expect(lines[1]).toBe('check: burl-combined-1030g 4:12 (slot4)')
  })

  test('gives each of two check holders its own row, then the free slots', () => {
    const slots = held(holder('check', 70, '/home/t/repos/burl-lane-ro'), holder('check2', 71, '/home/t/repos/burl-combined-1030g'))
    const lines = texts(board({ rows: IN_WORKTREE, slots }, READ), 52)

    expect(lines.slice(1, 4)).toEqual([
      'check: burl-p2-readonlyopen 4:12 (slot4)',
      'check: burl-combined-1030g 4:12 (slot3)',
      'slots 1-2 free',
    ])
  })

  // A lane checks from its verify worktree, outside its own (Work guidance,
  // Verifying a change); its seat is found above the wrapper, not by path.
  test('names the seat that started a check from a verify worktree, and its STATE reads CHECK', () => {
    const check = { ...holder('check', 70, '/home/t/repos/burl-lane-ro-verify'), ancestors: [71, 2], seatAncestors: [2] }
    const lines = texts(board({ rows: IN_WORKTREE, slots: held(check) }, READ), 60)

    expect(lines[1]).toBe('check: burl-p2-readonlyopen 4:12 (slot4) | slots 1-3 free')
    expect(lines[5]).toBe('burl-p2-readonlyopen    2 CHECK 4:12 opus-5.5')
  })

  test('says a lock whose line it cannot read is held, and never counts it free', () => {
    const slots: SlotReading = { checks: [], slots: FREE.slots, unreadable: ['slot2'] }
    const lines = texts(board({ slots }), 52)

    expect(lines[1]).toBe('slot2 held (line unreadable) | slots 1,3-4 free')
    const check = texts(board({ slots: { ...FREE, unreadable: ['check'] } }), 52)[1]
    expect(check).toBe('check held (line unreadable) | slots 1-4 free')
  })

  // Short names, so the first holder and the free slots would fit on one
  // row: the second holder must still get its own (Paul, 2026-10-30: "One
  // row per check").
  test('gives the second holder its own row even when the first would share one', () => {
    const lines = texts(board({ slots: held(holder('check', 70, '/r/a'), holder('check2', 71, '/r/b')) }), 60)

    expect(lines.slice(1, 4)).toEqual(['check: a 4:12 (slot4)', 'check: b 4:12 (slot3)', 'slots 1-2 free'])
  })

  test('a check still waiting for a build slot says so', () => {
    const slots: SlotReading = { checks: [holder('check', 70, '/x/burl-lane-ro')], slots: FREE.slots, unreadable: [] }

    expect(texts(board({ slots }), 52)[1]).toBe('check: burl-lane-ro 4:12 (no slot yet)')
  })

  test('says it cannot tell when the slots directory could not be listed', () => {
    expect(texts(board({ slots: null }), 52)[1]).toBe('check: ? (cannot list ~/.claude/burl-slots)')
  })

  test('keeps every slot row inside the dock', () => {
    const slots = held(holder('check', 70, '/home/t/repos/burl-lane-ro'), holder('check2', 71, `/r/${'w'.repeat(80)}`))
    for (const width of [30, 46, 52, 104]) {
      for (const line of texts(board({ rows: IN_WORKTREE, slots }, READ), width)) {
        expect(cellsOf(line)).toBeLessThanOrEqual(width)
      }
    }
  })
})

// Plan 281, BOXONLY: one warn row per reserved builder, above the check row,
// as the coordinator approved the text frame (2026-11-19).
describe('reserved builders', () => {
  const reservation = (over: Record<string, unknown> = {}) => ({
    builder: 'desktop',
    owner: 'burl-mutation',
    reason: '#532 mutation run',
    start: NOW - (72 * 60_000),
    maxAgeMs: 8 * 3_600_000,
    problem: null as string | null,
    known: true as boolean | null,
    ...over,
  })
  const rows = (...reservations: ReturnType<typeof reservation>[]) => texts(board({ slots: { ...FREE, reservations } }), 100)

  test('names the builder, its holder, elapsed against the max age, and the reason, above the check row', () => {
    const lines = rows(reservation())

    expect(lines.slice(1, 3)).toEqual(['desktop RESERVED by burl-mutation, 1h12m of 8h: #532 mutation run', 'check: free | slots 1-4 free'])
  })

  test('past its max age it says every run refuses until released', () => {
    expect(rows(reservation({ start: NOW - (9 * 60 + 4) * 60_000 }))[1]).toBe(
      'desktop RESERVED by burl-mutation, 9h4m of 8h, PAST MAX AGE: every run refuses until released',
    )
  })

  test('an unreadable file says so and names the command that reads it', () => {
    expect(rows(reservation({ problem: 'no start time' }))[1]).toBe('desktop RESERVED (file unreadable): burl-route reservations')
  })

  test('a builder builders.toml no longer names shows as unknown, and the board still draws', () => {
    const lines = rows(reservation({ builder: 'oldbox', known: false }))

    expect(lines[1]).toBe('oldbox (unknown builder) RESERVED by burl-mutation, 1h12m of 8h: #532 mutation run')
    expect(lines[2]).toBe('check: free | slots 1-4 free')
  })

  test('no reservations, no row', () => {
    expect(texts(board({ slots: FREE }), 90)[1]).toBe('check: free | slots 1-4 free')
  })
})

describe('reserved builders, burl-support2 pass', () => {
  test('a start over a minute ahead says so, as Go refuses it', () => {
    const r = { builder: 'desktop', owner: 'burl-mutation', reason: 'x', start: NOW + 2 * 3_600_000, maxAgeMs: 3_600_000, problem: null, known: true }
    expect(texts(board({ slots: { ...FREE, reservations: [r] } }), 100)[1]).toBe(
      'desktop RESERVED by burl-mutation, STARTS IN THE FUTURE: every run refuses until released',
    )
  })
})

// The MCP marker (plan 836 S9, REVIEW 1605, answered as recommended): one
// amber cell on a seat's first row while one of its servers is older than the
// newest any listed seat runs, and nothing at all while every seat is current.
describe('the burl-mcp marker (REVIEW 1605)', () => {
  const server = (pid: number, version: string, role: McpServer['role'] = 'live'): McpServer => ({
    pid,
    binary: `/nix/store/h-burl-mcp-${version}/bin/burl-mcp`,
    version,
    notebook: '/n.burl',
    startedAt: String(pid),
    kind: 'srv',
    role,
  })
  // board-mcp-default.svg's shape: the coordinator on 1.74, one seat on 1.73
  // beside a superseded 1.72 (not counted), one on 1.72 three times over.
  const MCP = new Map<number, readonly McpServer[]>([
    [8, [server(80, '1.74.0')]],
    [2, [server(20, '1.73.0'), server(21, '1.72.0', 'superseded')]],
    [9, [server(90, '1.72.0'), server(91, '1.72.0'), server(92, '1.73.0')]],
  ])
  const WIDE = 104
  const cell = (line: string, at: number) => line.slice(at, at + 7).trimEnd()

  test('wide: one cell at column 93 of a stale seat, the MCP header over it, and a footer line', () => {
    const lines = texts(board({ mcp: MCP }, READ), WIDE)
    const head = lines.find(line => line.startsWith('SEAT '))!
    const coordinator = lines.find(line => line.startsWith('burl-p8-coordinator'))!
    const readonly = lines.find(line => line.startsWith('burl-p2-readonlyopen'))!
    const nomod = lines.find(line => line.startsWith('burl-p9-nomod'))!

    expect(cell(head, 93)).toBe('MCP')
    expect(cell(coordinator, 93)).toBe('')
    expect(cell(readonly, 93)).toBe('1.73 x1')
    expect(cell(nomod, 93)).toBe('1.72 x3')
    expect(lines.at(-1)).toBe('2 seats run an older burl-mcp (newest running 1.74): fleet-mcp.sh lists them; /mcp, Reconnect')
  })

  test('narrow: the same cell after the model on the first row, no header and no footer line', () => {
    const lines = texts(board({ mcp: MCP }, READ), 49)
    const readonly = lines.find(line => line.startsWith('burl-p2-readonlyopen'))!

    expect(cell(readonly, 40)).toBe('1.73 x1')
    expect(lines.some(line => line.includes('MCP') || line.includes('older burl-mcp'))).toBe(false)
  })

  test('draws exactly today\'s board when every seat is current, or the board has no reading', () => {
    const current = new Map<number, readonly McpServer[]>([[8, [server(80, '1.74.0')]], [2, [server(20, '1.74.0')]]])
    for (const width of [WIDE, 49]) {
      const today = texts(board({}, READ), width)

      expect(texts(board({ mcp: current }, READ), width)).toEqual(today)
      expect(texts(board({ mcp: new Map() }, READ), width)).toEqual(today)
    }
  })

  test('amber, like the frames, and the cell never makes a line wider than the dock', () => {
    const lines = boardLines(board({ mcp: MCP }, READ), WIDE, NOW)
    const cells = lines.flat().filter(segment => segment.text.trim() === '1.73 x1')

    expect(cells.map(segment => segment.tone)).toEqual(['warn'])
    for (const width of [WIDE, 49]) {
      for (const line of boardLines(board({ mcp: MCP }, READ), width, NOW)) expect(cellsOf(textOf(line))).toBeLessThanOrEqual(width)
    }
  })

  test('a seat\'s superseded and unversioned servers are never marked', () => {
    const odd = new Map<number, readonly McpServer[]>([
      [8, [server(80, '1.74.0')]],
      [2, [server(21, '1.70.0', 'superseded'), { ...server(22, '1.0.0'), version: null }]],
    ])

    expect(texts(board({ mcp: odd }, READ), WIDE)).toEqual(texts(board({}, READ), WIDE))
  })
})
