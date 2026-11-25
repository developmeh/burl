// The fleet board's lines, kept apart from the hooks so a spec can lay out
// a fleet at a fixed width and time. The layouts are REVIEW 841's frames:
// board-default.svg from 104 columns, board-narrow.svg below (Paul,
// 2026-10-30, "Narrow layout under 104"). The board draws its own cells in
// ASCII, because the box and bullet glyphs are East Asian Ambiguous width
// and can take two cells on some terminals. What it shows from a session,
// a name or a todo line, may be wide, so every width is counted in cells
// (band.ts, cellsOf).

import { cellsOf, cut } from './band'
import { type FleetRow, type NoteReading, shortModel } from './fleet'
import { compareVersions, isStale, type McpServer, newestVersion } from './mcp'
import { formatElapsed, type Holder, ownerOf, ranges, reservationText, type SlotReading, slotOf } from './slots'
import { formatAge, formatClock, waitingText } from './todo'
import { type NoteAnswer, notesOf, survivors, type Wait, waitRows } from './waits'

export const NARROW_BELOW = 104

// How a run of text is drawn: the header, ordinary text, dim text, the
// session reading the board, the green of busy and progress, the amber of a
// check slot that is held or a lane that is waiting, and a link. `href`
// makes a run a terminal hyperlink.
export type Tone = 'head' | 'text' | 'dim' | 'self' | 'good' | 'warn' | 'link'
export type Segment = { text: string; tone: Tone; href?: string }
export type Line = Segment[]

// The board's own read of a note's questions, at the coordinator's turn end.
export type AnswerReading = { answer: NoteAnswer; readAt: number }

export type Board = {
  rows: readonly FleetRow[]
  ownPid: number | null
  readAt: number
  // Null when the sockets directory could not be listed.
  staleSockets: number | null
  // The slot files as last read, and the home a `~/` worktree is under.
  slots: SlotReading | null
  home: string
  note: (noteId: number) => { reading: NoteReading | null; staleSince: number | null }
  // By note id; a question the board has read as answered or gone is not
  // drawn, though the lane has not read it yet (slice S7).
  answers?: ReadonlyMap<number, AnswerReading>
  // Who the waits are on, as waitOwnerOf reads it.
  owner: string
  // Each listed session's burl-mcp servers by pid (REVIEW 1605). Absent or empty
  // draws the board exactly as before the marker.
  mcp?: ReadonlyMap<number, readonly McpServer[]>
}

// Pads to `width`, or cuts to it with `~` as the last cell, as the frames do.
export function fit(text: string, width: number): string {
  const kept = cut(text, width)

  return kept + ' '.repeat(Math.max(0, width - cellsOf(kept)))
}

function bar(done: number, total: number, width: number): string {
  const filled = total <= 0 ? 0 : Math.min(width, Math.round((done / total) * width))

  return '#'.repeat(filled) + '.'.repeat(width - filled)
}

const clockOf = (epochMs: number) => formatClock(epochMs).slice(0, 5)
const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`

// The count cells for a bound seat. While its read is pending, the bar is
// dropped to leave room for `stale since <time>`, which no frame draws.
function progress(board: Board, noteId: number, barWidth: number, now: number): Segment[] {
  const { reading, staleSince } = board.note(noteId)
  if (reading === null) {
    return [
      { text: '.'.repeat(barWidth), tone: 'dim' },
      { text: staleSince === null ? ' ?/?' : ' ?/? no read yet', tone: 'dim' },
    ]
  }
  const tally = { text: ` ${reading.done}/${reading.total}`, tone: 'text' as const }
  if (staleSince !== null) {
    return [tally, { text: ` stale since ${formatClock(staleSince)}`, tone: 'dim' }]
  }

  return [
    { text: bar(reading.done, reading.total, barWidth), tone: 'good' },
    tally,
    { text: ` ${formatAge(now - reading.readAt)}`, tone: 'dim' },
  ]
}

// Cuts a line's segments so the whole is at most `width` cells.
function clip(line: Line, width: number): Line {
  const out: Line = []
  let used = 0
  for (const segment of line) {
    const room = width - used
    if (room <= 0) break
    const text = cellsOf(segment.text) <= room ? segment.text : fit(segment.text, room)
    out.push({ ...segment, text })
    used += cellsOf(text)
  }

  return out
}

const stateTone = (status: string | null): Tone => (status === 'busy' ? 'good' : 'dim')

// The listed seat a holder belongs to (slots.ts, ownerOf), or null.
function ownerRowOf(board: Board, holder: Holder): FleetRow | null {
  const seats = board.rows.map(row => ({ pid: row.pid, worktree: row.seat?.seat.worktree ?? null }))
  const pid = ownerOf(holder, seats, board.home)

  return board.rows.find(row => row.pid === pid) ?? null
}

// The live check this seat holds, if any.
function checkOf(board: Board, row: FleetRow): Holder | null {
  return board.slots?.checks.find(check => ownerRowOf(board, check)?.pid === row.pid) ?? null
}

// The STATE cell: `CHECK 4:12` while the seat's own check holds a lock,
// as board-check.svg draws it, and otherwise the raw status.
function stateOf(board: Board, row: FleetRow, now: number): Segment {
  const check = checkOf(board, row)

  return check === null
    ? { text: row.status ?? '?', tone: stateTone(row.status) }
    : { text: `CHECK ${formatElapsed(now - check.since)}`, tone: 'warn' }
}

// Who a check holder is: the seat it belongs to, or else its directory's
// last name. A holder whose wrapper is gone is said to be gone,
// never named as live: its child may still hold the lock, but the line's
// pid no longer runs the wrapper that wrote it (burl-buildslot.sh says the
// same).
function checkText(board: Board, slots: SlotReading, check: Holder, now: number): string {
  const slot = slotOf(slots, check) ?? 'no slot yet'
  if (!check.isLive) return `check: holder gone, pid ${check.pid} (${slot})`
  const who = ownerRowOf(board, check)?.name ?? check.dir.slice(check.dir.lastIndexOf('/') + 1)

  return `check: ${who} ${formatElapsed(now - check.since)} (${slot})`
}

// The header's slot lines. board-narrow.svg draws `check: free | slots 1-4
// free` on one row, and board-check.svg a holder and the free slots on one.
// A row that would not fit, and every row past one holder, gets its own
// (Paul, 2026-10-30, two checks at once: "One row per check").
function slotLines(board: Board, width: number, now: number): Line[] {
  const reading = board.slots
  if (reading === null) return [clip([{ text: 'check: ? (cannot list ~/.claude/burl-slots)', tone: 'dim' }], width)]
  if (reading.isAbsent === true) return []
  // A reserved builder (plan 281, BOXONLY) gets its own warn row above the
  // check row: while it is held every box run pins its store and every
  // local run refuses, which is the first thing a lane needs to know.
  const reserved: Line[] = (reading.reservations ?? []).map(r => clip([{ text: reservationText(r, now), tone: 'warn' }], width))

  return [...reserved, ...checkLines(reading, width, now, board)]
}

function checkLines(reading: SlotReading, width: number, now: number, board: Board): Line[] {
  const free = reading.slots.flatMap(slot =>
    slot.holder === null && !reading.unreadable.includes(slot.lock) ? [Number(slot.lock.slice(4))] : [],
  )
  // A lock whose line does not parse is held by something unnamed: it is
  // said so, and never counted free.
  const unread: Segment[] = reading.unreadable.map(lock => ({ text: `${lock} held (line unreadable)`, tone: 'warn' }))
  const slots: Segment = {
    text: free.length === 0 ? 'no slot free' : `slots ${ranges(free)} free`,
    tone: 'dim',
  }
  const held: Segment[] = reading.checks.map(check => ({ text: checkText(board, reading, check, now), tone: 'warn' }))
  const checks: Segment[] = held.length + unread.length === 0 ? [{ text: 'check: free', tone: 'good' }] : [...held, ...unread]
  if (reading.slots.length === 0) return checks.map(check => clip([check], width))
  const [first] = checks
  if (checks.length === 1 && cellsOf(first.text) + 3 + cellsOf(slots.text) <= width) {
    return [[first, { text: ` | ${slots.text}`, tone: 'dim' }]]
  }

  return [...checks, slots].map(segment => clip([segment], width))
}

function wrap(text: string, width: number, indent: string): string[] {
  const lines: string[] = []
  let line = indent
  for (const word of text.split(' ')) {
    if (line.length > indent.length && cellsOf(line) + 1 + cellsOf(word) > width) {
      lines.push(line)
      line = indent
    }
    line += line.length > indent.length ? ` ${word}` : word
  }
  lines.push(line)

  return lines
}

// Paul, 2026-10-30, "Count them": absent when there are none. A directory
// that could not be listed says so, rather than reading as none.
function staleLine(board: Board, width: number): Line[] {
  if (board.staleSockets === 0) return []
  const text =
    board.staleSockets === null ? 'stale sockets: ?' : `${board.staleSockets} stale sockets, not listed`

  return [clip([{ text, tone: 'dim' }], width)]
}

// A seat's waits as the board draws them: what it published, less any
// question the board has since read as answered or gone. Only a read at least
// as new as the seat's file counts: an older one cannot list a question the
// lane bound after it, and would hide it as gone (burl-support, L1).
function waitsOf(board: Board, row: FleetRow): Wait[] {
  const seat = row.seat?.seat
  const waits = seat?.waits ?? []
  const reads = [...(board.answers ?? new Map<number, AnswerReading>())]
  const answers = new Map(reads.flatMap(([id, read]) => (read.readAt >= (seat?.writtenAt ?? 0) ? [[id, read.answer] as const] : [])))

  return survivors(waits, answers)
}

// fleet-waits.svg's third row under a waiting seat; none when it waits on
// nothing.
function waitingLine(board: Board, row: FleetRow, indent: string): Line[] {
  const count = waitsOf(board, row).length

  return count === 0 ? [] : [[{ text: `${indent}${waitingText(count, board.owner)}`, tone: 'warn' }]]
}

// When a lane's waits were last read: by the lane, or by the board when it
// has read every one of the lane's notes since the seat's file was written,
// the reads waitsOf counts.
function waitsReadAt(board: Board, row: FleetRow): number {
  const seat = row.seat?.seat
  const own = seat?.waitsReadAt ?? seat?.writtenAt ?? 0
  const reads = notesOf(seat?.waits ?? []).map(id => board.answers?.get(id)?.readAt)
  if (reads.length === 0 || reads.some(at => at === undefined || at < (seat?.writtenAt ?? 0))) return own

  return Math.max(own, Math.min(...(reads as number[])))
}

// fleet-with-list.svg: every lane's waits under its name, pane and the age
// of their read; fleet-list-empty.svg when no lane waits on anything.
function waitList(board: Board, rows: readonly FleetRow[], width: number, now: number): Line[] {
  const waiting = rows.flatMap(row => {
    const waits = waitsOf(board, row)
    return waits.length === 0 ? [] : [{ row, waits }]
  })
  const total = waiting.reduce((sum, lane) => sum + lane.waits.length, 0)
  const lines: Line[] = [[{ text: '-'.repeat(width), tone: 'dim' }]]
  if (total === 0) {
    lines.push(
      clip([{ text: `WAITING ON ${board.owner.toUpperCase()} `, tone: 'head' }, { text: 'nothing', tone: 'text' }], width),
      clip([{ text: 'No lane has bound a wait.', tone: 'dim' }], width),
    )
    return lines
  }
  lines.push(
    clip([{ text: `WAITING ON ${board.owner.toUpperCase()} `, tone: 'head' }, { text: `${total} across ${plural(waiting.length, 'lane', 'lanes')}`, tone: 'text' }], width),
  )
  for (const { row, waits } of waiting) {
    const name = row.seat?.seat.binding?.lane ?? row.name ?? `pid ${row.pid}`
    const age = formatAge(now - waitsReadAt(board, row))
    lines.push([], clip([{ text: name, tone: 'self' }, { text: ` | pane ${row.pane ?? '?'} | read ${age} ago`, tone: 'dim' }], width))
    lines.push(...waitRows(waits, width).map(runs => clip(runs, width)))
  }

  return lines
}

// REVIEW 1605: where the marker's cell starts. Wide, it is the last 7 of the 104
// columns the frame draws (board-mcp-default.svg); narrow, it follows the model
// (board-mcp-narrow.svg).
const MCP_WIDE_AT = 93
const MCP_NARROW_AT = 40

type Mark = { cell: string }

// `1.73` for `1.73.0`; the whole version when the short form would hide the
// difference from the reference.
function shortVersion(version: string, reference: string): string {
  const short = (v: string) => v.split('.').slice(0, 2).join('.')

  return short(version) === short(reference) ? version : short(version)
}

// A seat's marker: its oldest stale server and how many are stale. Each
// seat is held against the newest version any listed seat runs, a superseded
// server not counting on either side (mcp.ts, isStale). Null while nothing is
// stale, so the quiet fleet draws as it always has.
function marksOf(board: Board): { reference: string; marks: Map<number, Mark> } | null {
  const live = [...(board.mcp ?? new Map<number, readonly McpServer[]>()).values()].flat().filter(server => server.role !== 'superseded')
  const reference = newestVersion(live)
  if (reference === null) return null
  const marks = new Map<number, Mark>()
  for (const row of board.rows) {
    const stale = (board.mcp?.get(row.pid) ?? []).filter(server => isStale(server, reference))
    if (stale.length === 0) continue
    const oldest = stale.reduce((a, b) => ((compareVersions(b.version, a.version) ?? 0) < 0 ? b : a))
    marks.set(row.pid, { cell: `${shortVersion(oldest.version as string, reference)} x${stale.length}` })
  }

  return marks.size === 0 ? null : { reference, marks }
}

function footerText(seats: number, reference: string): string {
  const who = seats === 1 ? '1 seat runs' : `${seats} seats run`

  return `${who} an older burl-mcp (newest running ${reference.split('.').slice(0, 2).join('.')}): fleet-mcp.sh lists them; /mcp, Reconnect`
}

function withMark(line: Line, mark: Mark | undefined): Line {
  return mark === undefined ? line : endWith(line, MCP_NARROW_AT, mark.cell, 'warn')
}

// `line` cut to `at` cells, padded to it, and ended with `text` in `tone`.
function endWith(line: Line, at: number, text: string, tone: Tone): Line {
  const kept = clip(line, at)
  const used = kept.reduce((sum, segment) => sum + cellsOf(segment.text), 0)

  return [...kept, { text: ' '.repeat(at - used) + text, tone }]
}

const EMPTY = [
  'No other seats.',
  'A seat appears here when its session starts, whether or not the mod runs in it.',
]

function wide(board: Board, rows: FleetRow[], width: number, now: number): Line[] {
  const marked = marksOf(board)
  const busy = rows.filter(row => row.status === 'busy').length
  const idle = rows.filter(row => row.status === 'idle').length
  const counts = `${plural(rows.length, 'seat', 'seats')} | ${busy} busy | ${idle} idle`
  const lines: Line[] = [
    [
      { text: 'FLEET  ', tone: 'head' },
      { text: fit(counts, width - 7 - 5), tone: 'text' },
      { text: clockOf(board.readAt), tone: 'dim' },
    ],
    ...slotLines(board, width, now),
    [],
    marked === null
      ? [{ text: 'SEAT                   PANE MODEL     STATE       LANE               TODO  PROGRESS', tone: 'dim' }]
      : endWith([{ text: 'SEAT                   PANE MODEL     STATE       LANE               TODO  PROGRESS', tone: 'dim' }], MCP_WIDE_AT, 'MCP', 'dim'),
  ]
  for (const row of rows) {
    const binding = row.seat?.seat.binding ?? null
    const state = stateOf(board, row, now)
    const head: Line = [
      { text: fit(row.name ?? `pid ${row.pid}`, 23), tone: row.pid === board.ownPid ? 'self' : 'text' },
      { text: `${(row.pane ?? '?').padStart(4)} `, tone: 'text' },
      { text: fit(row.seat === null ? '?' : shortModel(row.seat.seat.model), 10), tone: 'text' },
      { ...state, text: fit(state.text, 12) },
    ]
    const mark = marked?.marks.get(row.pid)
    const first = (line: Line) => clip(mark === undefined ? line : endWith(line, MCP_WIDE_AT, mark.cell, 'warn'), width)
    if (binding === null) {
      lines.push(first([...head, { text: '- no todo bound', tone: 'dim' }]))
      continue
    }
    lines.push(
      first([
        ...head,
        { text: fit(binding.lane, 19), tone: 'text' },
        { text: fit(String(binding.noteId), 6), tone: 'text' },
        ...progress(board, binding.noteId, 7, now),
      ]),
    )
    const next = board.note(binding.noteId).reading?.next
    if (next !== undefined && next !== null) {
      lines.push(clip([{ text: `${' '.repeat(23)}next `, tone: 'dim' }, { text: next, tone: 'dim' }], width))
    }
    lines.push(...waitingLine(board, row, ' '.repeat(23)))
  }
  if (rows.length <= 1) {
    lines.push([], [], ...EMPTY.flatMap(text => wrap(text, width, '  ')).map(text => [{ text, tone: 'dim' as const }]))
    const stale = staleLine(board, width)
    if (stale.length > 0) lines.push([], ...stale)

    return lines
  }
  lines.push(...waitList(board, rows, width, now))
  const unbound = rows.filter(row => row.seat?.seat.binding == null).length
  lines.push([], [{ text: '-'.repeat(width), tone: 'dim' }])
  if (unbound > 0) {
    const verb = unbound === 1 ? 'seat has' : 'seats have'
    lines.push(clip([{ text: `${unbound} ${verb} no todo bound: a seat binds by calling its bind_todo tool`, tone: 'dim' }], width))
  }
  lines.push(...staleLine(board, width))
  lines.push(
    clip(
      [{ text: "read ~/.claude/sessions/*.json and each seat's published file; a count's age is since its read", tone: 'dim' }],
      width,
    ),
  )
  if (marked !== null) lines.push(clip([{ text: footerText(marked.marks.size, marked.reference), tone: 'warn' }], width))

  return lines
}

function narrow(board: Board, rows: FleetRow[], width: number, now: number): Line[] {
  const marked = marksOf(board)
  const busy = rows.filter(row => row.status === 'busy').length
  // Wide enough for the longest status and a space, so the model column
  // lines up when a raw status is longer than busy or idle.
  const states = new Map(rows.map(row => [row.pid, stateOf(board, row, now)]))
  const stateWidth = Math.max(5, ...[...states.values()].map(state => cellsOf(state.text) + 1))
  const lines: Line[] = [
    clip(
      [
        { text: 'FLEET ', tone: 'head' },
        { text: `${plural(rows.length, 'seat', 'seats')} | ${busy} busy`, tone: 'text' },
        { text: `   ${clockOf(board.readAt)}`, tone: 'dim' },
      ],
      width,
    ),
    ...slotLines(board, width, now),
    [{ text: '-'.repeat(width), tone: 'dim' }],
  ]
  for (const row of rows) {
    const state = states.get(row.pid) as Segment
    lines.push(
      clip(
        withMark(
          [
          { text: fit(row.name ?? `pid ${row.pid}`, 22), tone: row.pid === board.ownPid ? 'self' : 'text' },
          { text: `${(row.pane ?? '?').padStart(3)} `, tone: 'text' },
          { text: fit(state.text, stateWidth), tone: state.tone },
          { text: row.seat === null ? '?' : shortModel(row.seat.seat.model), tone: 'dim' },
          ],
          marked?.marks.get(row.pid),
        ),
        width,
      ),
    )
    const binding = row.seat?.seat.binding ?? null
    lines.push(
      binding === null
        ? [{ text: '  - no todo bound', tone: 'dim' }]
        : clip(
            [
              { text: `  ${fit(binding.lane, 19)}`, tone: 'text' },
              { text: fit(String(binding.noteId), 5), tone: 'dim' },
              ...progress(board, binding.noteId, 6, now),
            ],
            width,
          ),
    )
    lines.push(...waitingLine(board, row, '  '))
  }
  if (rows.length <= 1) {
    lines.push([], ...EMPTY.flatMap(text => wrap(text, width, '  ')).map(text => [{ text, tone: 'dim' as const }]))
  } else {
    lines.push(...waitList(board, rows, width, now))
  }
  const stale = staleLine(board, width)
  if (stale.length > 0) lines.push([], ...stale)

  return lines
}

export function boardLines(board: Board, width: number, now: number): Line[] {
  const rows = [...board.rows]

  return width < NARROW_BELOW ? narrow(board, rows, width, now) : wide(board, rows, width, now)
}

// A line as plain text, for specs and for counting cells.
export const textOf = (line: Line) => line.map(segment => segment.text).join('')
