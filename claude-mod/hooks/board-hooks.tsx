// The fleet board's hooks: `/burl-fleet` opens it, a timer re-lists the
// sessions while it is open, and the coordinator's own turns re-read the
// bound notes (plan 836, slice S4). The board only shows; it never types
// into a pane or sends a session anything (Paul, review 841 item 4).

import type { EngineInterface, On, Timer } from 'claude-code'

import { type AnswerReading, boardLines, type Tone } from './board'
import { CALL_MARGIN_MS, callBurl, gate, waitOwnerOf } from './call'
import {
  countStaleSockets,
  type FirstTask,
  type FleetRow,
  NoteReadings,
  orderRows,
  readFleet,
  socketsDirOf,
} from './fleet'
import { type McpServer, readMcpServers } from './mcp'
import { type SeatIo, type SeatRow, seatsDir, useConfigDir } from './seats'
import { readSlots, type SlotReading, SLOTS_ABSENT, slotsDirOf } from './slots'
import { notesOf } from './waits'
import { readAnswer } from './wait-hooks'

const BOARD = 'burl-fleet'
// The AC gives a session 10 s to appear on the board or leave it, so the
// list is re-read at half that.
const LIST_MS = 5_000
// A hook's wait for its note reads, as register.tsx's READ_WAIT_MS. No read
// starts in the last CALL_MARGIN_MS of it (call.ts says why). At turn end
// the wait follows the seat's own read, up to 3 s, so the hook spends at
// most 6 s of its 10.
const READ_WAIT_MS = 3_000

// `$.fs` as the readers' disk. BURL_MOD_SEATS_DIR moves the seat files for
// a test run, as publish() writes them, so the board reads them there too.
function fsIo($: EngineInterface, home: string, seats: string | undefined): SeatIo {
  const moved = (path: string) =>
    seats !== undefined && path.startsWith(seatsDir(home)) ? seats + path.slice(seatsDir(home).length) : path

  return {
    list: async dir => {
      try {
        return (await $.fs.list(moved(dir))).map(entry => entry.name)
      } catch {
        return []
      }
    },
    read: async path => {
      try {
        return await $.fs.read(moved(path))
      } catch {
        return null
      }
    },
  }
}

const toneProps: Record<Tone, Record<string, unknown>> = {
  head: { bold: true },
  text: {},
  dim: { dimColor: true },
  self: { color: 'cyan' },
  good: { color: 'green' },
  // The frames' amber, fixed rather than named: it is the one color here
  // that must read as a warning on any theme.
  warn: { color: '#d7ba7d' },
  link: { color: '#4fc1ff', underline: true },
}

// The names in a directory, or null when it cannot be listed. The readers'
// disk (fsIo) answers an empty list instead, which the footer would read as
// no stale sockets.
async function namesIn($: EngineInterface, dir: string): Promise<string[] | null> {
  try {
    return (await $.fs.list(dir)).map(entry => entry.name)
  } catch {
    return null
  }
}

// Whether `dir` exists. A failed check reads as there, so a folder that
// cannot be looked at still says so on the board rather than vanishing.
async function isThere($: EngineInterface, dir: string): Promise<boolean> {
  try {
    return await $.fs.exists(dir)
  } catch {
    return true
  }
}

// Module variables, so a reload starts the board closed and empty; the next
// /burl-fleet fills it again.
let rows: FleetRow[] = []
let seats: ReadonlyMap<number, SeatRow> = new Map()
let staleSockets: number | null = 0
let slots: SlotReading | null = { checks: [], slots: [], unreadable: [] }
// Each listed session's burl-mcp servers, as last listed (REVIEW 1605).
let mcp: ReadonlyMap<number, readonly McpServer[]> = new Map()
let home = ''
let listedAt = 0
let ownPid: number | null = null
let listing: Timer | null = null
const notes = new NoteReadings()
// The questions every listed lane waits on, as the board last read them
// (slice S7), by note id.
const answers = new Map<number, AnswerReading>()

async function list($: EngineInterface) {
  const found = await $.env.get('HOME')
  if (found === undefined) return
  useConfigDir(await $.env.get('CLAUDE_CONFIG_DIR'))
  home = found
  const io = fsIo($, home, await $.env.get('BURL_MOD_SEATS_DIR'))
  if (ownPid === null) {
    const stat = await io.read('/proc/self/stat')
    const pid = stat === null ? NaN : Number(stat.slice(0, stat.indexOf(' ')))
    ownPid = Number.isInteger(pid) && pid > 0 ? pid : null
  }
  const now = await $.clock.now()
  const read = await readFleet(io, home, now, seats)
  rows = orderRows(read.rows, ownPid)
  seats = read.seats
  const socketPath = rows.find(row => row.socketPath !== null)?.socketPath ?? null
  const dir = socketPath === null ? null : socketsDirOf(socketPath)
  staleSockets = countStaleSockets(dir === null ? null : await namesIn($, dir), read.livePids)
  const slotDir = await slotsDirOf($, home)
  slots = (await isThere($, slotDir)) ? await readSlots(io, home, await namesIn($, slotDir), slotDir) : SLOTS_ABSENT
  mcp = new Map(await Promise.all(rows.map(async row => [row.pid, await readMcpServers(io, row.pid)] as const)))
  listedAt = now
  $.ui.invalidate('ui.render')
}

// Inside a hook only: see NoteReadings.
async function readNotes($: EngineInterface) {
  const ids = [...new Set(rows.flatMap(row => row.seat?.seat.binding?.noteId ?? []))]
  if (ids.length === 0) return
  const deadline = (await $.clock.now()) + READ_WAIT_MS - CALL_MARGIN_MS
  const reads = notes.readEach(ids, () => $.clock.now(), deadline, async noteId => {
    const answer = await gate.run(await $.clock.now(), () =>
      callBurl($, 'burl_task_list', { note_id: noteId, limit: 1 }),
    )
    if ('busy' in answer) return 'busy'

    return answer.value.ok ? (answer.value.json as FirstTask) : null
  })
  // Then the questions each lane waits on, one note at a time, in what is
  // left of the window: a lane that is idle never reads its own, so without
  // this an answered question would stay on the board until it next works.
  const waited = async () => {
    await reads
    for (const noteId of notesOf(rows.flatMap(row => row.seat?.seat.waits ?? []))) {
      if ((await $.clock.now()) >= deadline) return
      const read = await gate.run(await $.clock.now(), () => readAnswer($, noteId))
      if ('busy' in read) return
      if (read.value !== null) answers.set(noteId, { answer: read.value, readAt: await $.clock.now() })
    }
  }
  await Promise.race([waited(), $.clock.sleep(READ_WAIT_MS)])
  $.ui.invalidate('ui.render')
}

// Called from register.tsx's session.start: the engine takes one unmatched
// hook per event from a mod, and register.tsx holds that one.
export async function boardStart($: EngineInterface) {
  await $.command.register({ name: BOARD, description: 'Opens the burl fleet board beside the chat' })
}

// Called from register.tsx's turn.complete, for the same reason. The
// coordinator's own turn is the only time the board re-reads notes.
export async function boardTurnEnd($: EngineInterface) {
  if (listing !== null) await readNotes($)
}

export function registerBoard(on: On) {
  on('command.run', { command: BOARD }, async $ => {
    await $.ui.open({ id: BOARD, title: 'burl fleet' })
    await list($)
    listing ??= $.clock.every(LIST_MS, () => void list($))
    await readNotes($)

    return { text: 'Opened the burl fleet board.' }
  })

  on('ui.close', async ($, e, next) => {
    if (e.id === BOARD) {
      listing?.cancel()
      listing = null
    }

    return next(e)
  })

  on('ui.render', { component: 'Pane', requestId: BOARD }, async ($, e) => {
    const { Box, Text, Link } = $.ui.resolve(e)
    const lines = boardLines(
      { rows, ownPid, readAt: listedAt, staleSockets, slots, home, note: id => notes.get(id), answers, mcp, owner: await waitOwnerOf($) },
      e.props.bodyColumns,
      await $.clock.now(),
    )

    return (
      <Box flexDirection="column">
        {lines.map(line => (
          <Text wrap="truncate">
            {line.length === 0
              ? ' '
              : line.map(segment => (
                  <Text {...toneProps[segment.tone]}>
                    {segment.href === undefined ? segment.text : <Link href={segment.href}>{segment.text}</Link>}
                  </Text>
                ))}
          </Text>
        ))}
      </Box>
    )
  })
}
