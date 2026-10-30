// The sessions the fleet board lists (plan 836, slice S4), read off Claude
// Code's own `~/.claude/sessions/<pid>.json` and joined to the per-pid file
// each seat with the mod publishes (`seats.ts`).
//
// A session is listed only while its sessions file carries a `procStart`
// that field 22 of `/proc/<pid>/stat` equals: a killed session leaves its
// file behind, and a reused pid has another start time. Nothing here reads
// `cc-socks`, because a socket file outlives its process and its name is
// only a claim.

import { readSeats, type SeatIo, type SeatRow, sessionsDir, startTimeOf } from './seats'
import { nextLineOf } from './todo'

export type FleetRow = {
  pid: number
  procStart: string
  sessionId: string
  name: string | null
  status: string | null
  // Where its peer socket is, from `messagingSocketPath`.
  socketPath: string | null
  // `ZELLIJ_PANE_ID` from the process's environment, or null when it has
  // none or cannot be read.
  pane: string | null
  // The seat's published file, or null for a session without the mod, or
  // one whose file describes an earlier session id (before a /clear).
  seat: SeatRow | null
}

type SessionFile = {
  pid?: unknown
  procStart?: unknown
  sessionId?: unknown
  name?: unknown
  status?: unknown
  messagingSocketPath?: unknown
  entrypoint?: unknown
}

const stringOr = (value: unknown, fallback: string | null) =>
  typeof value === 'string' && value !== '' ? value : fallback

function parseSession(pid: number, text: string | null) {
  if (text === null) return null
  try {
    const session = JSON.parse(text) as SessionFile
    const procStart =
      typeof session.procStart === 'string' || typeof session.procStart === 'number'
        ? String(session.procStart)
        : null
    const sessionId = stringOr(session.sessionId, null)
    if (session.pid !== pid || procStart === null || sessionId === null) return null

    return {
      // A seat is a session someone started with `claude`. A `claude -p` run
      // (`sdk-cli`) writes a sessions file too, under its parent's pane, and
      // its `kind` reads `interactive` just the same (burl-support, 2026-10-30).
      isSeat: session.entrypoint === 'cli',
      procStart,
      sessionId,
      name: stringOr(session.name, null),
      status: stringOr(session.status, null),
      socketPath: stringOr(session.messagingSocketPath, null),
    }
  } catch {
    return null
  }
}

// `/proc/<pid>/environ` is NUL-separated `KEY=value` entries.
export function paneOf(environ: string | null): string | null {
  if (environ === null) return null
  const entry = environ.split('\0').find(pair => pair.startsWith('ZELLIJ_PANE_ID='))

  return entry === undefined ? null : entry.slice('ZELLIJ_PANE_ID='.length)
}

export async function readFleet(
  io: SeatIo,
  home: string,
  now: number,
  previous: ReadonlyMap<number, SeatRow>,
): Promise<{ rows: FleetRow[]; seats: Map<number, SeatRow>; livePids: Set<number> }> {
  const seats = await readSeats(io, home, now, previous)
  const rows: FleetRow[] = []
  // Every live session, a seat or not, so its socket is never counted stale.
  const livePids = new Set<number>()
  for (const file of await io.list(sessionsDir(home))) {
    const match = /^(\d+)\.json$/.exec(file)
    if (match === null) continue
    const pid = Number(match[1])
    const session = parseSession(pid, await io.read(`${sessionsDir(home)}/${file}`))
    if (session === null) continue
    const stat = await io.read(`/proc/${pid}/stat`)
    if (stat === null || startTimeOf(stat) !== session.procStart) continue
    livePids.add(pid)
    const { isSeat, ...listed } = session
    if (!isSeat) continue
    const seat = seats.get(pid)
    rows.push({
      pid,
      ...listed,
      pane: paneOf(await io.read(`/proc/${pid}/environ`)),
      seat: seat !== undefined && seat.seat.sessionId === session.sessionId ? seat : null,
    })
  }

  return { rows, seats, livePids }
}

// The cc-socks files named for a pid with no live session: a killed
// session leaves its socket behind (Paul, 2026-10-30: the footer counts
// them). A pid that is alive again under another process is still stale,
// which is why this compares against the live sessions and not /proc.
// Null when the directory could not be listed.
export function countStaleSockets(names: readonly string[] | null, livePids: ReadonlySet<number>): number | null {
  if (names === null) return null

  return names.filter(name => {
    const match = /^(\d+)\.sock$/.exec(name)

    return match !== null && !livePids.has(Number(match[1]))
  }).length
}

// The directory a session's `messagingSocketPath` is in, where every
// session's socket is.
export function socketsDirOf(socketPath: string): string | null {
  const slash = socketPath.lastIndexOf('/')

  return slash > 0 ? socketPath.slice(0, slash) : null
}

// The board's order, as the frames draw it: the session reading the board
// first, then by pane number, then by pid for sessions with no pane.
export function orderRows(rows: readonly FleetRow[], ownPid: number | null): FleetRow[] {
  const paneNumber = (row: FleetRow) =>
    row.pane !== null && /^\d+$/.test(row.pane) ? Number(row.pane) : Number.POSITIVE_INFINITY

  return [...rows].sort(
    (a, b) =>
      Number(b.pid === ownPid) - Number(a.pid === ownPid) ||
      paneNumber(a) - paneNumber(b) ||
      a.pid - b.pid,
  )
}

// One bound note's counts and first open line, as last read.
export type NoteReading = { done: number; total: number; next: string | null; readAt: number }

// What `burl_task_list` with `limit: 1` answers, as far as the board reads it.
export type FirstTask = {
  open: { count: number; tasks: { text?: string; pairs?: Record<string, string> }[] }
  done: { count: number }
}

// One note's read: its list, null when burl refused or failed, or `busy`
// when the gate held another call and nothing was sent.
export type NoteRead = (noteId: number) => Promise<FirstTask | null | 'busy'>

// The coordinator's mod reads each bound seat's note during its own turns
// only: a read started outside one of the mod's hooks is put to the person
// as a permission dialog, or refused (plan 836, Measured by slice S1). So a
// count is as old as the coordinator's last turn, and the board says so.
export class NoteReadings {
  private readings = new Map<number, NoteReading>()
  // When an unanswered read of the note began; its count is stale until a
  // read answers.
  private pending = new Map<number, number>()

  get(noteId: number): { reading: NoteReading | null; staleSince: number | null } {
    const reading = this.readings.get(noteId) ?? null
    const since = this.pending.get(noteId)

    return { reading, staleSince: since === undefined ? null : (reading?.readAt ?? since) }
  }

  // Reads the notes one at a time until `deadline`. A note not reached by
  // then stays as it was, marked stale: a read sent after the hook returns
  // would meet the permission check with no hook to answer it.
  async readEach(
    noteIds: readonly number[],
    now: () => Promise<number>,
    deadline: number,
    read: NoteRead,
  ): Promise<void> {
    const started = await now()
    for (const id of noteIds) if (!this.pending.has(id)) this.pending.set(id, started)
    for (const id of noteIds) {
      if ((await now()) >= deadline) return
      const list = await read(id)
      if (list === 'busy') return
      if (list === null) continue
      const first = list.open.tasks[0]
      this.readings.set(id, {
        done: list.done.count,
        total: list.open.count + list.done.count,
        next: first === undefined ? null : nextLineOf(first),
        readAt: await now(),
      })
      this.pending.delete(id)
    }
  }
}

// `claude-opus-5-5` is drawn `opus-5.5`; a model id in another spelling is
// drawn as it is.
export function shortModel(model: string): string {
  return model.replace(/^claude-/, '').replace(/-(\d+)-(\d+)\b/, '-$1.$2')
}
