// Who holds the build and check slots (plan 836, slice S5), read off the
// lines `~/.claude/burl-buildslot.sh` writes into its lock files. The board
// names the check holder in its header, and a seat whose own check runs
// shows it in its work pane.
//
// The reader never takes or waits on a lock: it only reads the lines. A
// holder writes its line after it wins a lock and empties it when it ends,
// so an empty file is a free slot. The one line that outlives its holder
// is a wrapper killed while its child keeps the fd: the line then names a
// dead pid, while the lock may still be held by the child, and that pid can
// later be reused by another wrapper. So a holder is live only while
// `/proc/<pid>/cmdline` still names the wrapper and `/proc/<pid>/stat` still
// carries the start time the line ends with, never because a line names it.
//
// A holder belongs to the seat it was started from, found by walking its
// parents up to that seat's claude process, or by the CLAUDE_PID it
// inherited when it was launched detached: a lane checks from a verify
// worktree whose path is not its own (Work guidance, Verifying a change),
// and a coordinator's combined check runs from a directory no seat binds.
// Measured 2026-10-30: wrapper 4084019, then `bash -c` 4084012, then
// `claude -n burl-coordinator` 2144930. A holder with no seat above it, one
// started from a person's own shell, falls back to the longest bound
// worktree that holds its directory.

import type { EngineInterface } from 'claude-code'

import { type SeatIo, sessionsDir, startTimeOf } from './seats'

export const slotsDir = (home: string) => `${home}/.claude/burl-slots`

// The folder the slots are read from: BURL_MOD_SLOTS_DIR when it is set, so
// a wrapper of someone else's can be read, and this machine's otherwise.
export async function slotsDirOf($: EngineInterface, home: string): Promise<string> {
  const named = (await $.env.get('BURL_MOD_SLOTS_DIR'))?.trim()

  return named === undefined || named === '' ? slotsDir(home) : named
}

export type Holder = {
  // The lock file's name: `check`, `check2`, `boxcheck1`, `deskcheck1`, `slot4`.
  lock: string
  pid: number
  // `check` in a check or box check lock; `build` or `check` in a slot.
  kind: string
  dir: string
  // When the holder won the lock, in epoch ms.
  since: number
  command: string
  // The wrapper's start time, field 22 of its /proc stat, from the line's
  // `start=`. Null on a line from a wrapper older than the field, whose
  // reused pid only its cmdline can give away.
  start: string | null
  // False when the pid is gone, or is now some other process.
  isLive: boolean
  // The holder's parent pids, nearest first, and those of them that are
  // live sessions started with `claude`. Both empty for a holder not live.
  ancestors: number[]
  seatAncestors: number[]
}

export type SlotReading = {
  // The check locks with a line, in order: `check`, `check2`, then the box
  // check locks, `boxcheck1` first, then the desktop's, `deskcheck1` first.
  checks: Holder[]
  // Every slot file, `slot1` first; `holder` is null for an empty one.
  slots: { lock: string; holder: Holder | null }[]
  // Locks whose line is there but does not parse. Such a lock is held by
  // something the reader cannot name, so it is never counted free.
  unreadable: string[]
  // Reserved builders (plan 281, BOXONLY), one board row each. Absent is none.
  reservations?: Reservation[]
  // True when the folder does not exist: a machine with no
  // burl-buildslot.sh, whose board draws no slot line (REVIEW 1166 item 5).
  isAbsent?: true
}

export const SLOTS_ABSENT: SlotReading = { checks: [], slots: [], unreadable: [], isAbsent: true }

// `burl-buildslot.sh` writes `date -Is`, which carries its offset.
const AT = String.raw`(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d)`
const CHECK_LINE = new RegExp(String.raw`^check (\d+) in (.+?) at ${AT}: (.*)$`)
const SLOT_LINE = new RegExp(String.raw`^(\d+) (\S+) in (.+?) at ${AT}: (.*)$`)
// The command runs to the last ` start=`; fields the wrapper adds later go
// after it.
const START = /^(.*) start=(\d+)(?: .*)?$/

function splitStart(rest: string): { command: string; start: string | null } {
  const match = START.exec(rest)

  return match === null ? { command: rest, start: null } : { command: match[1], start: match[2] }
}

// A box check is a whole check whose every derivation builds on the build
// box (plan 281, BUILDBOX). It holds one `boxcheck<n>` lock and no slot
// here, and writes the same line as a `check` lock.
const isBoxCheck = (lock: string) => lock.startsWith('boxcheck')
// A desktop check is the same on the desktop builder (plan 281, DESKBOX):
// a `deskcheck<n>` lock from the desktop's own pool, no slot here.
const isDeskCheck = (lock: string) => lock.startsWith('deskcheck')
const isRemoteCheck = (lock: string) => isBoxCheck(lock) || isDeskCheck(lock)
const isCheckLock = (lock: string) => lock.startsWith('check') || isRemoteCheck(lock)

// One lock file's line, or null for an empty file or one it cannot read.
export function parseLine(
  lock: string,
  text: string | null,
): Omit<Holder, 'isLive' | 'ancestors' | 'seatAncestors'> | null {
  const line = text?.split('\n')[0] ?? ''
  if (isCheckLock(lock)) {
    const match = CHECK_LINE.exec(line)
    if (match === null) return null
    const since = Date.parse(match[3])

    return Number.isNaN(since)
      ? null
      : { lock, pid: Number(match[1]), kind: 'check', dir: match[2], since, ...splitStart(match[4]) }
  }
  const match = SLOT_LINE.exec(line)
  if (match === null) return null
  const since = Date.parse(match[4])

  return Number.isNaN(since)
    ? null
    : { lock, pid: Number(match[1]), kind: match[2], dir: match[3], since, ...splitStart(match[5]) }
}

// Box check locks sort after the local ones, so `check` stays first, and
// desktop check locks after those.
const lockOrder = (name: string) =>
  (isDeskCheck(name) ? 2000 : isBoxCheck(name) ? 1000 : 0) + Number(/\d+$/.exec(name)?.[0] ?? 1)

// How far up the parent chain a holder is followed. A seat's check is two
// hops below its claude process (measured, above); the bound keeps a chain
// that loops, which a fake /proc can, from running on.
export const MAX_HOPS = 32

// Field 4 of /proc/<pid>/stat, counted from the last `)` as startTimeOf does.
function parentOf(stat: string): number | null {
  const close = stat.lastIndexOf(')')
  const ppid = close < 0 ? NaN : Number(stat.slice(close + 2).split(' ')[1])

  return Number.isInteger(ppid) && ppid > 0 ? ppid : null
}

// A pid is a seat while its sessions file names it, was started with
// `claude`, and carries the start time /proc gives it, as fleet.ts lists.
async function isSeat(io: SeatIo, home: string, pid: number, stat: string): Promise<boolean> {
  const text = await io.read(`${sessionsDir(home)}/${pid}.json`)
  if (text === null) return false
  try {
    const session = JSON.parse(text) as { pid?: unknown; procStart?: unknown; entrypoint?: unknown }

    return session.pid === pid && session.entrypoint === 'cli' && String(session.procStart) === startTimeOf(stat)
  } catch {
    return false
  }
}

async function lineageOf(io: SeatIo, home: string, pid: number) {
  const ancestors: number[] = []
  const seatAncestors: number[] = []
  let stat = await io.read(`/proc/${pid}/stat`)
  for (let hop = 0; hop < MAX_HOPS && stat !== null; hop++) {
    const parent = parentOf(stat)
    if (parent === null || parent === 1) break
    stat = await io.read(`/proc/${parent}/stat`)
    ancestors.push(parent)
    if (stat !== null && (await isSeat(io, home, parent, stat))) seatAncestors.push(parent)
  }
  // A check launched detached (setsid, nohup, a backgrounded subshell) is
  // reparented to systemd --user and has no seat above it. Claude Code
  // exports CLAUDE_PID to every child, and the environment survives the
  // detach (burl-support, 2026-10-30: a probe with ppid 1806 still read
  // CLAUDE_PID=2147299). The pid it names counts as a seat above the holder
  // only if it passes the same test, so a stale or forged value claims
  // nothing.
  if (seatAncestors.length === 0) {
    const named = /(?:^|\0)CLAUDE_PID=(\d+)(?:\0|$)/.exec((await io.read(`/proc/${pid}/environ`)) ?? '')
    const claude = named === null ? null : Number(named[1])
    const claudeStat = claude === null ? null : await io.read(`/proc/${claude}/stat`)
    if (claude !== null && claudeStat !== null && (await isSeat(io, home, claude, claudeStat))) {
      ancestors.push(claude)
      seatAncestors.push(claude)
    }
  }

  return { ancestors, seatAncestors }
}

// Whether the pid still carries the start time its line was written with.
// A line with no `start=` passes, as every line did before the field.
async function isWriter(io: SeatIo, line: { pid: number; start: string | null }): Promise<boolean> {
  if (line.start === null) return true
  const stat = await io.read(`/proc/${line.pid}/stat`)

  return stat !== null && startTimeOf(stat) === line.start
}

// `names` is the slots directory's listing, or null when it could not be
// listed: that answers null, so it never reads as every slot free.
export async function readSlots(
  io: SeatIo,
  home: string,
  names: readonly string[] | null,
  dir = slotsDir(home),
): Promise<SlotReading | null> {
  if (names === null) return null
  const checks: Holder[] = []
  const slots: SlotReading['slots'] = []
  const unreadable: string[] = []
  const sorted = names
    .filter(name => /^(check\d*|boxcheck\d+|deskcheck\d+|slot\d+)$/.test(name))
    .sort((a, b) => lockOrder(a) - lockOrder(b))
  for (const lock of sorted) {
    const text = await io.read(`${dir}/${lock}`)
    const line = parseLine(lock, text)
    if (line === null && (text ?? '').trim() !== '') unreadable.push(lock)
    const cmdline = line === null ? null : await io.read(`/proc/${line.pid}/cmdline`)
    const isNamed = line !== null && cmdline !== null && cmdline.includes('burl-buildslot')
    const lineage = line !== null && isNamed ? await lineageOf(io, home, line.pid) : null
    // The start time is read after the parents and the environ, not before:
    // the pid can be reused while they are read, and what they gave would
    // then be another process's.
    const isLive = line !== null && lineage !== null && (await isWriter(io, line))
    const holder =
      line === null ? null : { ...line, isLive, ...(isLive && lineage !== null ? lineage : { ancestors: [], seatAncestors: [] }) }
    if (isCheckLock(lock)) {
      if (holder !== null) checks.push(holder)
    } else {
      slots.push({ lock, holder })
    }
  }

  return { checks, slots, unreadable, reservations: await readReservations(io, home, names, dir) }
}

// A seat as the owner rule needs it: its claude pid and its bound worktree.
export type SeatPlace = { pid: number; worktree: string | null }

// Which of `seats` a live holder belongs to: the nearest seat above it in
// its parent chain, or named by its CLAUDE_PID; else, when no seat at all is above it, the one whose
// worktree holds its directory, the longest such worktree winning, so a
// worktree nested inside another bound one is claimed once. Null for a
// holder that is not live, or whose seat is not among `seats`.
export function ownerOf(holder: Holder, seats: readonly SeatPlace[], home: string): number | null {
  if (!holder.isLive) return null
  // The nearest seat above decides, listed or not, so a seat asking only
  // about itself agrees with the board about a check started under a
  // nearer seat.
  for (const pid of holder.ancestors) {
    if (seats.some(seat => seat.pid === pid)) return pid
    if (holder.seatAncestors.includes(pid)) return null
  }
  if (holder.seatAncestors.length > 0) return null
  const rootOf = (worktree: string) => (worktree.startsWith('~/') ? home + worktree.slice(1) : worktree).replace(/\/+$/, '')
  const holding = seats
    .filter(seat => seat.worktree !== null && isInWorktree(holder.dir, seat.worktree, home))
    .sort((a, b) => rootOf(b.worktree as string).length - rootOf(a.worktree as string).length)

  return holding[0]?.pid ?? null
}

// The slot a check holder's build runs in, once it has won one. A box or
// desktop check never takes a slot here, so its own lock is where it runs.
export function slotOf(reading: SlotReading, check: Holder): string | null {
  if (isRemoteCheck(check.lock)) return check.lock
  return reading.slots.find(slot => slot.holder?.pid === check.pid)?.lock ?? null
}

// Whether a holder's directory is the worktree, or inside it. A `worktree:`
// pair may be written with `~`.
export function isInWorktree(dir: string, worktree: string, home: string): boolean {
  const root = (worktree.startsWith('~/') ? home + worktree.slice(1) : worktree).replace(/\/+$/, '')

  return root !== '' && (dir === root || dir.startsWith(`${root}/`))
}

// `4:12`, as the frames draw it; `1:04:12` past the hour.
export function formatElapsed(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000))
  const two = (n: number) => String(n).padStart(2, '0')
  const hours = Math.floor(seconds / 3600)
  const minutes = Math.floor(seconds / 60) % 60

  return hours > 0 ? `${hours}:${two(minutes)}:${two(seconds % 60)}` : `${minutes}:${two(seconds % 60)}`
}

// `1-3`, or `1,3-4` when a slot in the middle is held.
export function ranges(numbers: readonly number[]): string {
  const runs: string[] = []
  let start: number | null = null
  let last: number | null = null
  for (const n of [...numbers].sort((a, b) => a - b)) {
    if (last !== null && n === last + 1) {
      last = n
      continue
    }
    if (start !== null) runs.push(start === last ? `${start}` : `${start}-${last}`)
    start = n
    last = n
  }
  if (start !== null) runs.push(start === last ? `${start}` : `${start}-${last}`)

  return runs.join(',')
}

// What a seat's own work pane says about the slot it holds, as
// seat-check.svg's amber row does: `> full check | slot4 | 4:12 | just
// check`. A check is shown before a build. Only a live holder is: a gone
// one is the board's to report. The seat knows only itself, so a holder
// with no seat above it is claimed by path without the longest-worktree
// rule the board applies.
export type OwnSlot = { label: string; lock: string | null; since: number; command: string }

export function ownSlot(
  reading: SlotReading | null,
  ownPid: number,
  worktree: string | null,
  home: string,
): OwnSlot | null {
  if (reading === null) return null
  const self = [{ pid: ownPid, worktree }]
  const isOwn = (holder: Holder) => ownerOf(holder, self, home) === ownPid
  const check = reading.checks.find(isOwn)
  if (check !== undefined) {
    return { label: 'full check', lock: slotOf(reading, check), since: check.since, command: check.command }
  }
  const build = reading.slots.find(slot => slot.holder !== null && isOwn(slot.holder))?.holder ?? null

  return build === null ? null : { label: build.kind, lock: build.lock, since: build.since, command: build.command }
}

// The amber row's text: `> full check | slot4 | 4:12 | just check`.
export function slotText(own: OwnSlot, now: number): string {
  return [`> ${own.label}`, own.lock ?? 'no slot yet', formatElapsed(now - own.since), own.command].join(' | ')
}

// A builder held for one run's exclusive use (plan 281, BOXONLY): the file
// `burl-route reserve` writes as `reserved-<builder>` in the slot folder,
// lines of `owner: `, `reason: `, `start: ` (RFC 3339) and `max_age: ` (a
// Go duration such as 8h0m0s). `problem` is set when the file does not
// read as one; it is still a reservation, and every run refuses on it.
// `known` is whether builders.toml names the builder, null when that file
// could not be read.
export type Reservation = {
  builder: string
  owner: string
  reason: string
  start: number
  maxAgeMs: number
  problem: string | null
  known: boolean | null
}

const GO_UNIT_MS: Record<string, number> = { h: 3_600_000, m: 60_000, s: 1000, ms: 1, us: 0.001, µs: 0.001, ns: 0.000001 }

// A Go time.Duration's String(): `8h0m0s`, `90m0s`, `1h30m0s`. NaN when
// it is not one.
export function parseGoDuration(text: string): number {
  const parts = [...text.matchAll(/(\d+(?:\.\d+)?)(ms|us|µs|ns|h|m|s)/g)]
  if (parts.length === 0 || parts.map(p => p[0]).join('') !== text) return Number.NaN
  return parts.reduce((sum, [, n, unit]) => sum + Number(n) * GO_UNIT_MS[unit], 0)
}

// A start time as Go's time.Parse(time.RFC3339, ...) takes it, and NaN for
// anything Go refuses: `T` and `Z` as written, an offset that is always
// present, fields in range, fractional seconds allowed. Date.parse takes
// far more (a bare date, a space for the T, no offset), and the board
// must not show "held" for a file every run refuses as unreadable
// (burl-support2, BOXONLY pass).
export function parseRfc3339(text: string): number {
  const m = /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(\.\d+)?(Z|([+-])(\d\d):(\d\d))$/.exec(text)
  if (m === null) return Number.NaN
  const [, y, mo, d, h, mi, s, , , , oh, om] = m
  const days = new Date(Date.UTC(Number(y), Number(mo), 0)).getUTCDate()
  if (+mo < 1 || +mo > 12 || +d < 1 || +d > days || +h > 23 || +mi > 59 || +s > 59) return Number.NaN
  if (oh !== undefined && (+oh > 23 || +om > 59)) return Number.NaN

  return Date.parse(text)
}

export function parseReservation(builder: string, text: string | null, known: boolean | null): Reservation {
  const fields = new Map<string, string>()
  for (const line of (text ?? '').split('\n')) {
    const at = line.indexOf(': ')
    if (at > 0) fields.set(line.slice(0, at), line.slice(at + 2))
  }
  const owner = fields.get('owner') ?? ''
  const reason = fields.get('reason') ?? ''
  const start = parseRfc3339(fields.get('start') ?? '')
  const maxAgeMs = parseGoDuration(fields.get('max_age') ?? '')
  const problem =
    builder === '' ? 'it names no builder'
    : text === null ? 'unreadable'
    : Number.isNaN(start) ? 'no start time'
    : !(maxAgeMs > 0) ? 'no max age'
    : owner === '' || reason === '' ? 'no owner or no reason'
    : null

  return { builder, owner, reason, start, maxAgeMs, problem, known }
}

// The builder names builders.toml lists, or null when it cannot be read.
export function builderNames(toml: string | null): Set<string> | null {
  if (toml === null) return null

  return new Set([...toml.matchAll(/^\s*name\s*=\s*"([^"]+)"/gm)].map(m => m[1]))
}

export async function readReservations(
  io: SeatIo,
  home: string,
  names: readonly string[],
  dir: string,
): Promise<Reservation[]> {
  const files = names.filter(name => name.startsWith('reserved-')).sort()
  if (files.length === 0) return []
  const known = builderNames(await io.read(`${home}/.config/burl/builders.toml`))
  const out: Reservation[] = []
  for (const file of files) {
    const builder = file.slice('reserved-'.length)
    out.push(parseReservation(builder, await io.read(`${dir}/${file}`), known === null ? null : known.has(builder)))
  }

  return out
}

// `1h12m`, `45m`, `8h`: the reservation row's short form of a span.
export function hoursMinutes(ms: number): string {
  const minutes = Math.max(0, Math.floor(ms / 60_000))
  const h = Math.floor(minutes / 60)
  const m = minutes % 60

  return h === 0 ? `${m}m` : m === 0 ? `${h}h` : `${h}h${m}m`
}

// One reservation as the board's row says it (REVIEW, coordinator
// 2026-11-19: elapsed against the max age, PAST MAX AGE past it, the
// unreadable form, and "(unknown builder)" for a name builders.toml lacks).
export function reservationText(r: Reservation, now: number): string {
  const name = r.known === false ? `${r.builder} (unknown builder)` : r.builder
  if (r.problem !== null) return `${name} RESERVED (file unreadable): burl-route reservations`
  // As Go's Future: a start over a minute ahead never expires, so every run
  // refuses on it.
  if (r.start > now + 60_000) return `${name} RESERVED by ${r.owner}, STARTS IN THE FUTURE: every run refuses until released`
  const elapsed = now - r.start
  const span = `${hoursMinutes(elapsed)} of ${hoursMinutes(r.maxAgeMs)}`
  if (elapsed > r.maxAgeMs) return `${name} RESERVED by ${r.owner}, ${span}, PAST MAX AGE: every run refuses until released`

  return `${name} RESERVED by ${r.owner}, ${span}: ${r.reason}`
}
