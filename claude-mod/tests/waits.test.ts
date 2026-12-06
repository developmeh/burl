import { describe, expect, test } from 'claude-code/testing'

import { bandRows, cellsOf } from '../hooks/band'
import { type Board, boardLines, textOf } from '../hooks/board'
import type { FleetRow } from '../hooks/fleet'
import type { SlotReading } from '../hooks/slots'
import { statusText } from '../hooks/todo'
import { type NoteAnswer, parseLink, survivors, type Wait, waitSection } from '../hooks/waits'
import { type WorkInput, workRows } from '../hooks/work'

const NOW = new Date('2026-11-05T14:12:00').getTime()
const MIN = 60_000
const text = (rows: { text: string }[][]) => rows.map(runs => runs.map(run => run.text).join(''))

// REVIEW 1135's items 9b and 10, and a free-text wait, as REVIEW 1142's
// frames draw them.
const NOTE_1135 = "REVIEW 2026-11-04 -- notifications: the bell's popup and the Updates view"
const Q9B: Wait = {
  kind: 'question',
  id: 'w1',
  noteId: 1135,
  stableId: '01a1aaf232787e6b8d517a3169f2932a',
  title: 'Item 9b: with tracking off, what happens to the bell and the open-questions filter?',
  noteTitle: NOTE_1135,
}
const Q10: Wait = {
  kind: 'question',
  id: 'w2',
  noteId: 1135,
  stableId: '01a1a723a29b798683f7d56ee48ff6ce',
  title: 'Item 10: how is the full view opened?',
  noteTitle: NOTE_1135,
}
const MAC: Wait = { kind: 'text', id: 'w3', text: 'your Mac upload of the 2.1.313 frame-stall rig' }

const LINES = [
  { done: true, text: 'Read plan 369, REVIEW 1135 and the bell code' },
  { done: true, text: 'Draw the popup and the Updates view from goldens' },
  { done: true, text: 'REVIEW 1135 for Paul, 12 items with questions' },
  { done: true, text: 'Redraw item 9 as 9b after his answer' },
  { done: false, text: 'Fold the rulings into plan 369 and its slices' },
  { done: false, text: 'Hand the slices to burl-coordinator' },
]
const SEAT: WorkInput = {
  owner: 'Paul',
  name: 'lane-updatesframes',
  pane: '9',
  lane: 'lane-updatesframes',
  todoTitle: 'TODO lane-updatesframes (2026-11-04)',
  slice: { title: 'PLAN -- notifications: the bell and the Updates view', noteId: 369, planId: 369 },
  count: { done: 4, total: 6, readAt: NOW - 2 * MIN },
  lines: LINES,
  now: NOW,
  staleSince: null,
}
const LINK_ROW = '  1135 REVIEW 2026-11-04 -- notifications: the bel~'

describe('/burl-work with waits (work-waits.svg)', () => {
  test('the section sits under the todo lines, above the footer, cell for cell', () => {
    const rows = text(workRows({ ...SEAT, waits: [Q9B, Q10, MAC] }, 51))

    expect(rows.slice(13)).toEqual([
      '-'.repeat(51),
      'waiting on Paul (3)',
      '? Item 9b: with tracking off, what happens to the',
      '  bell and the open-questions filter?',
      LINK_ROW,
      '? Item 10: how is the full view opened?',
      LINK_ROW,
      '- your Mac upload of the 2.1.313 frame-stall rig',
      '  free text; the lane removes it',
      '-'.repeat(51),
      'counts re-read after each turn; age is since read',
    ])
    // The dock is 24 rows at 117x30 (plan 836, S3), and this fills it.
    expect(rows).toHaveLength(24)
  })

  test("a question's link row is a hyperlink to the question, by note number and heading id", () => {
    const link = workRows({ ...SEAT, waits: [Q9B] }, 51)
      .flat()
      .find(run => 'href' in run && run.href !== undefined) as { href?: string; text: string } | undefined

    expect(link?.href).toBe('burl://note/1135#01a1aaf232787e6b8d517a3169f2932a')
    expect(link?.text).toBe('1135 REVIEW 2026-11-04 -- notifications: the bel~')
  })

  test('with nothing waiting the pane is as it is today (work-today.svg)', () => {
    expect(text(workRows({ ...SEAT, waits: [] }, 51))).toEqual(text(workRows(SEAT, 51)))
  })

  test('after item 9b is answered, two waits are left (work-clear-after.svg)', () => {
    const rows = text(workRows({ ...SEAT, waits: [Q10, MAC] }, 51))

    expect(rows.slice(13, 15)).toEqual(['-'.repeat(51), 'waiting on Paul (2)'])
    expect(rows).not.toContain('? Item 9b: with tracking off, what happens to the')
  })

  test('no row is wider than the dock, at 51 and at 48', () => {
    for (const cells of [51, 48]) {
      for (const row of text(workRows({ ...SEAT, waits: [Q9B, Q10, MAC] }, cells))) {
        expect(cellsOf(row)).toBeLessThanOrEqual(cells)
      }
    }
  })
})

describe('the status line and the band (status-waits.svg, band-waits.svg)', () => {
  test('the status line ends with the count of waits, and has none when nothing waits', () => {
    expect(statusText('lane-updatesframes', SEAT.count, NOW, null, 3, 'Paul')).toBe('lane-updatesframes 4/6 2m | waiting on Paul (3)')
    expect(statusText('lane-updatesframes', SEAT.count, NOW, null, 0, 'Paul')).toBe('lane-updatesframes 4/6 2m')
  })

  test('a stale count still says what the lane is waiting on', () => {
    expect(statusText('lane-x', SEAT.count, NOW, NOW - MIN, 1, 'Paul')).toMatch(/^lane-x 4\/6 stale since \d\d:\d\d:\d\d \| waiting on Paul \(1\)$/)
  })

  test("the band's row 1 ends with it in amber, and the slice gives up the room", () => {
    const [first] = bandRows(
      { lane: 'lane-updatesframes', slice: SEAT.slice!.title, count: SEAT.count!, next: 'x', now: NOW, staleSince: null, waiting: 3, owner: 'Paul' },
      110,
    )

    expect(text([first])).toEqual([
      'lane-updatesframes | PLAN -- notifications: the bell and the Updates view ####.. 4/6 2m | waiting on Paul (3)',
    ])
    expect(first.at(-1)).toEqual({ text: ' | waiting on Paul (3)', tone: 'warn' })
  })

  test('the band with nothing waiting is the band of today', () => {
    const input = { lane: 'lane-x', slice: 'A slice', count: SEAT.count!, next: null, now: NOW, staleSince: null, owner: 'Paul' }

    expect(bandRows({ ...input, waiting: 0 }, 110)).toEqual(bandRows(input, 110))
  })
})

describe('wait_on links', () => {
  test('a question by note number and heading id, and a whole note by number', () => {
    expect(parseLink('burl://note/1135#01a1aaf232787e6b8d517a3169f2932a')).toEqual({
      noteId: 1135,
      stableId: '01a1aaf232787e6b8d517a3169f2932a',
    })
    expect(parseLink('burl://note/1135')).toEqual({ noteId: 1135, stableId: null })
  })

  // Plan 2270, SEAT-WAITS: the form burl_question_ask and burl_note_read give.
  test('a question and a whole note named by the note stable id', () => {
    expect(parseLink('burl://note/01a1aafdbc857572853b65113916d887#01a1ab018ca5782a819dc99bed915afb')).toEqual({
      noteStableId: '01a1aafdbc857572853b65113916d887',
      stableId: '01a1ab018ca5782a819dc99bed915afb',
    })
    expect(parseLink('burl://note/01a1aafdbc857572853b65113916d887')).toEqual({
      noteStableId: '01a1aafdbc857572853b65113916d887',
      stableId: null,
    })
  })

  test('a line number, a path or another scheme is refused, by number or by stable id', () => {
    for (const link of [
      'burl://note/1135#L4',
      'burl://note/1135/line/4',
      'https://example.com',
      'burl://note/0',
      'burl://note/01a1aafdbc857572853b65113916d887#L4',
      'burl://note/01a1aafdbc857572853b65113916d887/line/4',
      'burl://note/01A1AAFDBC857572853B65113916D887',
      'burl://note/01a1aafdbc857572853b65113916d88',
    ]) {
      expect('refusal' in parseLink(link)).toBe(true)
    }
  })
})

describe('which waits a read leaves', () => {
  const answers = (answer: NoteAnswer) => new Map<number, NoteAnswer>([[1135, answer]])
  const unanswered = (...ids: string[]) => ({
    title: NOTE_1135,
    questions: [Q9B, Q10].map(q => ({ stable_id: (q as { stableId: string }).stableId, title: '', answered: !ids.includes((q as { stableId: string }).stableId) })),
  })

  test('an answered question drops; an unanswered one and a free-text wait stay', () => {
    const left = survivors([Q9B, Q10, MAC], answers(unanswered((Q10 as { stableId: string }).stableId)))

    expect(left.map(wait => wait.id)).toEqual(['w2', 'w3'])
  })

  // Plan 1303, slice 4: `state: "stale"` with `answered: false`. The control
  // is the same read without the state, which an older burl-mcp sends.
  test('a question closed as stale drops; without a state it stays, as an older burl sends it', () => {
    const q10 = (Q10 as { stableId: string }).stableId
    const read = (state?: string) =>
      answers({ title: NOTE_1135, questions: [{ stable_id: q10, title: '', answered: false, ...(state ? { state } : {}) }] })

    expect(survivors([Q10], read('stale'))).toEqual([])
    expect(survivors([Q10], read()).map(wait => wait.id)).toEqual(['w2'])
    expect(survivors([Q10], read('unanswered')).map(wait => wait.id)).toEqual(['w2'])
  })

  test('a deleted note drops its questions, as if answered (work-gone-dropped.svg)', () => {
    expect(survivors([Q9B, Q10, MAC], answers('gone')).map(wait => wait.id)).toEqual(['w3'])
  })

  test('a heading removed from its note drops that question', () => {
    const left = survivors([Q9B, Q10], answers({ title: NOTE_1135, questions: [{ stable_id: (Q10 as { stableId: string }).stableId, title: '', answered: false }] }))

    expect(left.map(wait => wait.id)).toEqual(['w2'])
  })

  test('a read that failed, or a note not read, drops nothing', () => {
    expect(survivors([Q9B, Q10], answers(null))).toHaveLength(2)
    expect(survivors([Q9B, Q10], new Map())).toHaveLength(2)
  })
})

// The fleet board as the coordinator's 52-cell dock draws it (fleet-waits.svg,
// fleet-with-list.svg, fleet-list-empty.svg).
const FREE: SlotReading = { checks: [], slots: [1, 2, 3, 4].map(n => ({ lock: `slot${n}`, holder: null })), unreadable: [] }

function seat(pid: number, pane: string, name: string, status: string, note: number | null, waits: Wait[] = []): FleetRow {
  return {
    pid,
    procStart: '1',
    sessionId: `s${pid}`,
    name,
    status,
    socketPath: null,
    pane,
    seat: {
      seat: {
        pid,
        procStart: '1',
        sessionId: `s${pid}`,
        model: 'claude-opus-5-5',
        binding: note === null ? null : { noteId: note, title: `TODO ${name} (2026-11-05)`, lane: name },
        worktree: null,
        writtenAt: 0,
        waits,
        waitsReadAt: NOW - 2 * MIN,
      },
      readAt: NOW,
      isHeld: false,
    },
  }
}

const Q1142: Wait = {
  kind: 'question',
  id: 'w1',
  noteId: 1142,
  stableId: '01a1ab01e2de7689856b8062d38d9206',
  title: 'Where does the combined waiting list live?',
  noteTitle: 'REVIEW 2026-11-05 -- a lane shows what it is waiting on: /burl-work, the status line, /burl-fleet and the combined list',
}
const READINGS: Record<number, { done: number; total: number; next: string; readAt: number }> = {
  1131: { done: 4, total: 6, next: 'Fold the rulings', readAt: NOW - 2 * MIN },
  1137: { done: 2, total: 5, next: 'Quote the grammar', readAt: NOW - MIN },
  1138: { done: 1, total: 4, next: 'Drain the fixture', readAt: NOW - MIN },
  1139: { done: 4, total: 6, next: 'REVIEW note', readAt: NOW - 3 * MIN },
}

function fleet(waitsOf: Record<string, Wait[]>, answers = new Map<number, { answer: NoteAnswer; readAt: number }>()): Board {
  const rows = [
    seat(2144930, '0', 'burl-coordinator', 'idle', null),
    seat(2150001, '1', 'burl-support', 'idle', null),
    seat(2150009, '9', 'lane-updatesframes', 'idle', 1131, waitsOf['lane-updatesframes']),
    seat(2150010, '10', 'lane-searchquote', 'busy', 1137),
    seat(2150011, '11', 'lane-attachdrain', 'busy', 1138),
    seat(2150088, '88', 'lane-modwaits', 'idle', 1139, waitsOf['lane-modwaits']),
  ]

  return {
    rows,
    ownPid: 2144930,
    readAt: NOW,
    owner: 'Paul',
    staleSockets: 0,
    slots: FREE,
    home: '/home/t',
    note: id => ({ reading: READINGS[id] ?? null, staleSince: null }),
    answers,
  }
}

const WAITING = { 'lane-updatesframes': [Q9B, MAC], 'lane-modwaits': [Q1142] }

describe('/burl-fleet with waits', () => {
  test('a waiting seat has a third row, and the list follows the seats, cell for cell', () => {
    const lines = boardLines(fleet(WAITING), 52, NOW).map(textOf)

    expect(lines).toEqual([
      'FLEET 6 seats | 2 busy   14:12',
      'check: free | slots 1-4 free',
      '-'.repeat(52),
      'burl-coordinator        0 idle opus-5.5',
      '  - no todo bound',
      'burl-support            1 idle opus-5.5',
      '  - no todo bound',
      'lane-updatesframes      9 idle opus-5.5',
      '  lane-updatesframes 1131 ####.. 4/6 2m',
      '  waiting on Paul (2)',
      'lane-searchquote       10 busy opus-5.5',
      '  lane-searchquote   1137 ##.... 2/5 1m',
      'lane-attachdrain       11 busy opus-5.5',
      '  lane-attachdrain   1138 ##.... 1/4 1m',
      'lane-modwaits          88 idle opus-5.5',
      '  lane-modwaits      1139 ####.. 4/6 3m',
      '  waiting on Paul (1)',
      '-'.repeat(52),
      'WAITING ON PAUL 3 across 2 lanes',
      '',
      'lane-updatesframes | pane 9 | read 2m ago',
      '? Item 9b: with tracking off, what happens to the',
      '  bell and the open-questions filter?',
      '  1135 REVIEW 2026-11-04 -- notifications: the bell~',
      '- your Mac upload of the 2.1.313 frame-stall rig',
      '  free text; the lane removes it',
      '',
      'lane-modwaits | pane 88 | read 2m ago',
      '? Where does the combined waiting list live?',
      '  1142 REVIEW 2026-11-05 -- a lane shows what it is~',
    ])
  })

  test('with nothing waiting the list says so (fleet-list-empty.svg)', () => {
    const lines = boardLines(fleet({}), 52, NOW).map(textOf)

    expect(lines.slice(-3)).toEqual(['-'.repeat(52), 'WAITING ON PAUL nothing', 'No lane has bound a wait.'])
    expect(lines.filter(line => line.includes('waiting on Paul'))).toEqual([])
  })

  // REVIEW 1166 item 1: someone with no BURL_OWNER reads "you" in capitals.
  test('names the owner it is given in the heading, with nothing waiting and with waits', () => {
    expect(boardLines({ ...fleet({}), owner: 'you' }, 52, NOW).map(textOf)).toContain('WAITING ON YOU nothing')
    expect(boardLines({ ...fleet(WAITING), owner: 'you' }, 52, NOW).map(textOf).some(line => line.startsWith('WAITING ON YOU 3 across'))).toBe(true)
  })

  test("the board's own read of an answered question drops it before the lane reads again", () => {
    const answers = new Map([[1135, { answer: { title: NOTE_1135, questions: [{ stable_id: (Q9B as { stableId: string }).stableId, title: '', answered: true }] } as NoteAnswer, readAt: NOW - 30_000 }]])
    const lines = boardLines(fleet(WAITING, answers), 52, NOW).map(textOf)

    expect(lines).toContain('  waiting on Paul (1)')
    expect(lines).toContain('WAITING ON PAUL 2 across 2 lanes')
    expect(lines).not.toContain('? Item 9b: with tracking off, what happens to the')
    // Its read is newer than the lane's, so the lane's age is the board's.
    expect(lines).toContain('lane-updatesframes | pane 9 | read 30s ago')
  })

  test('a lane whose every wait is answered leaves the list, and its third row goes', () => {
    const answers = new Map([[1142, { answer: 'gone' as NoteAnswer, readAt: NOW }]])
    const lines = boardLines(fleet({ 'lane-modwaits': [Q1142] }, answers), 52, NOW).map(textOf)

    expect(lines.slice(-2)).toEqual(['WAITING ON PAUL nothing', 'No lane has bound a wait.'])
  })

  test('no line of the board is wider than its dock', () => {
    for (const line of boardLines(fleet(WAITING), 52, NOW).map(textOf)) expect(cellsOf(line)).toBeLessThanOrEqual(52)
  })

  test('the wide layout gives a waiting seat the same row, and the same list', () => {
    const lines = boardLines(fleet(WAITING), 120, NOW).map(textOf)

    expect(lines.filter(line => line.trim() === 'waiting on Paul (2)')).toHaveLength(1)
    expect(lines).toContain('WAITING ON PAUL 3 across 2 lanes')
  })
})

// burl-support's break pass on 78841c24 (M2, L1, SP3), and burl-coordinator's
// rulings on it.
describe('after the break pass', () => {
  test('a note number above the largest safe integer is refused before it is converted (M2)', () => {
    expect(parseLink(`burl://note/${Number.MAX_SAFE_INTEGER}`)).toEqual({ noteId: Number.MAX_SAFE_INTEGER, stableId: null })
    for (const note of ['9007199254740992', '9007199254740993', '100000000000000000000']) {
      const parsed = parseLink(`burl://note/${note}#${'0'.repeat(32)}`)
      expect('refusal' in parsed && parsed.refusal).toContain('too large')
    }
  })

  // SP6: the board read note 1135 before the lane bound a question asked into
  // it later. That read does not list the question, and must not hide it.
  // The control is a read taken after the seat published: it does hide a
  // question it reads as gone.
  test("a board read older than the seat's file does not drop a question it does not list (L1)", () => {
    const old = new Map([[1135, { answer: { title: NOTE_1135, questions: [] } as NoteAnswer, readAt: NOW - 3 * MIN }]])
    const newer = new Map([[1135, { answer: { title: NOTE_1135, questions: [] } as NoteAnswer, readAt: NOW - MIN }]])
    const published = (answers: Map<number, { answer: NoteAnswer; readAt: number }>) => {
      const board = fleet({ 'lane-updatesframes': [Q9B] }, answers)
      const rows = board.rows.map(row =>
        row.name === 'lane-updatesframes' && row.seat ? { ...row, seat: { ...row.seat, seat: { ...row.seat.seat, writtenAt: NOW - 2 * MIN } } } : row,
      )
      return boardLines({ ...board, rows }, 52, NOW).map(textOf)
    }

    expect(published(old)).toContain('  waiting on Paul (1)')
    expect(published(newer)).not.toContain('  waiting on Paul (1)')
  })

  // SP3: a newline, a tab and an escape sequence passed through raw.
  test('control characters in a title, a note title or a reason are drawn as spaces', () => {
    const raw: Wait[] = [
      { ...(Q9B as Extract<Wait, { kind: 'question' }>), title: 'Item\n9b\twith \u001b[31mred\u001b[0m', noteTitle: 'REVIEW\r\nX\u0007' },
      { kind: 'text', id: 'w9', text: 'the\nMac\u009bupload' },
    ]
    const rows = text(waitSection(raw, 51, 'Paul'))

    for (const row of rows) expect(row).not.toMatch(/[\u0000-\u001f\u007f-\u009f]/)
    expect(rows).toContain('? Item 9b with  [31mred [0m')
    expect(rows).toContain('- the Mac upload')
  })
})
