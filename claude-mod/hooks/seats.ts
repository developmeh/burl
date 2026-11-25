// The per-pid file a seat publishes, and the reader that decides which of
// those files name a live seat. The fleet board (plan 836, slice S4) lists
// what `readSeats` returns.
//
// `$.fs` can neither delete nor rename, so a seat's file outlives it and a
// write can be read half done. Both are the reader's to handle: a file only
// counts while Claude Code's own `sessions/<pid>.json` carries the same
// `procStart`, and field 22 of `/proc/<pid>/stat` (the process's start time)
// equals it too.

import { parseWaits, type Wait } from './waits'

export type SeatFile = {
  pid: number
  procStart: string
  sessionId: string
  model: string
  binding: { noteId: number; title: string; lane: string } | null
  worktree: string | null
  writtenAt: number
  // What the seat is waiting on, and when it last read its questions
  // (slice S7). Absent in a file from a mod older than S7.
  waits?: Wait[]
  waitsReadAt?: number
}

// The files `readSeats` touches, so a spec can stand in for the disk. `read`
// answers null for a file that is not there.
export type SeatIo = {
  list: (dir: string) => Promise<string[]>
  read: (path: string) => Promise<string | null>
}

// A listed seat. `isHeld` says the file failed to parse this time, and the
// row is the last good reading, as old as `readAt` says.
export type SeatRow = { seat: SeatFile; readAt: number; isHeld: boolean }

// Where Claude Code keeps its state: `CLAUDE_CONFIG_DIR` when the session has one,
// else `~/.claude`. The hooks that read `HOME` hand the variable here, so the
// sessions entry and the seat file are looked for under the same folder. The
// build slots stay under `~/.claude`: burl-buildslot.sh writes them there.
let configDir: string | null = null
export const useConfigDir = (dir: string | undefined) => {
  configDir = dir === undefined || dir === '' ? null : dir
}

// `HOME`, after pointing the seat paths at `CLAUDE_CONFIG_DIR`: the one call the hooks that read `HOME` make.
export async function homeDir($: { env: { get(name: string): Promise<string | undefined> } }) {
  const home = await $.env.get('HOME')
  useConfigDir(await $.env.get('CLAUDE_CONFIG_DIR'))
  return home
}

const claudeDir = (home: string) => configDir ?? `${home}/.claude`

export const seatsDir = (home: string) => `${claudeDir(home)}/burl-mod/seats`
export const sessionsDir = (home: string) => `${claudeDir(home)}/sessions`

// Field 22 of /proc/<pid>/stat, the start time in clock ticks since boot.
// The second field is the command name in parentheses and may itself hold
// spaces or parentheses, so fields are counted from the last `)`: field 3
// is the first after it.
export function startTimeOf(stat: string): string | null {
  const close = stat.lastIndexOf(')')
  if (close < 0) return null
  const field = stat.slice(close + 2).split(' ')[22 - 3]

  return field === undefined || field === '' ? null : field
}

export function parseSeat(text: string): SeatFile | null {
  try {
    const seat = JSON.parse(text) as Partial<SeatFile>
    const isWhole =
      typeof seat.pid === 'number' &&
      typeof seat.procStart === 'string' &&
      typeof seat.sessionId === 'string' &&
      typeof seat.writtenAt === 'number'

    // Another seat's file: a wait it does not spell as a wait is left out,
    // rather than drawn half.
    return isWhole ? { ...(seat as SeatFile), waits: parseWaits(seat.waits) } : null
  } catch {
    return null
  }
}

// Claude Code's `sessions/<pid>.json` stores `procStart` as a string; a
// number is accepted too, so a change of that spelling does not drop every
// seat.
function procStartOfSession(text: string | null): string | null {
  if (text === null) return null
  try {
    const procStart = (JSON.parse(text) as { procStart?: unknown }).procStart

    return typeof procStart === 'string' || typeof procStart === 'number'
      ? String(procStart)
      : null
  } catch {
    return null
  }
}

async function isLive(io: SeatIo, home: string, pid: number, procStart: string) {
  const session = await io.read(`${sessionsDir(home)}/${pid}.json`)
  if (procStartOfSession(session) !== procStart) return false
  const stat = await io.read(`/proc/${pid}/stat`)

  return stat !== null && startTimeOf(stat) === procStart
}

export async function readSeats(
  io: SeatIo,
  home: string,
  now: number,
  previous: ReadonlyMap<number, SeatRow>,
): Promise<Map<number, SeatRow>> {
  const rows = new Map<number, SeatRow>()
  for (const name of await io.list(seatsDir(home))) {
    const match = /^(\d+)\.json$/.exec(name)
    if (match === null) continue
    const pid = Number(match[1])
    const text = await io.read(`${seatsDir(home)}/${name}`)
    const seat = text === null ? null : parseSeat(text)
    const held = previous.get(pid)
    const row: SeatRow | undefined =
      seat !== null && seat.pid === pid
        ? { seat, readAt: now, isHeld: false }
        : held && { ...held, isHeld: true }
    if (row === undefined) continue
    if (await isLive(io, home, pid, row.seat.procStart)) rows.set(pid, row)
  }

  return rows
}
