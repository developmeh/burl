import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { Binding } from '../types'
import { bandRows, type Tone } from './band'
import { boardStart, boardTurnEnd, registerBoard } from './board-hooks'
import { type Answer, callBurl, gate, isInTime, isOwnTool, notConnected, onAnyServer, READS, serverOf, waitOwnerOf, WRITES } from './call'
import { homeDir, type SeatFile, seatsDir, sessionsDir, startTimeOf } from './seats'
import { notebookPathOf, notebookTailOf, sayIfBothSet, unservedRowsOf, unservedStatusOf } from './notebook'
import { type OwnSlot, ownSlot, readSlots, slotsDirOf } from './slots'
import { type Count, formatClock, laneOf, nextLineOf, sliceOf, sliceRefOf, statusText } from './todo'
import {
  clearWaits,
  currentWaits,
  readOwnWaits,
  registerWaitTools,
  waitOff,
  waitOn,
  waitsReadAt,
} from './wait-hooks'
import { type SliceRef, unboundRows, type WorkLine, type WorkTone, workRows } from './work'

const BIND = 'bind_todo'
const BIND_TOOL = 'mcp__burl__bind_todo'
const TICK_MS = 10_000
// How long a hook waits for its read before going on without it. A hook has
// 10 s of its own time, and a wait on the clock spends it.
const READ_WAIT_MS = 3_000
// The bind makes two reads in a row, so it waits longer, still well inside
// the hook's 10 s.
const BIND_WAIT_MS = 5_000
// A call held this long is taken as one that will never return: only a
// reload of the mod clears the gate then.
const STUCK_MS = 30_000
const WORK_PANE = 'burl-work'
// How often a seat re-reads the slot files for its own check. S5's AC gives
// the amber row 10 s to appear and to clear, and TICK_MS is all of that.
const SLOT_MS = 5_000
// How long a seat's lookups of its own sessions entry may fail before it
// says so. A file caught mid-write fails one read and passes the next, so a
// first failure alone says nothing (plan 836, coordinator's ruling).
const NOT_FOUND_MS = 30_000
// The band's colours, as the frames draw them. Every run has its own,
// because the fill is fixed: the theme's text colour is dark on a light
// theme, and would vanish on it.
const TONES: Record<Tone, { color: string; weight?: 'bold' }> = {
  lane: { color: '#4fc1ff', weight: 'bold' },
  dim: { color: '#7a7a7a' },
  text: { color: '#d4d4d4' },
  bar: { color: '#6a9955' },
  warn: { color: '#d7ba7d' },
}
const BAND_BORDER = '#569cd6'
const BAND_FILL = '#202a33'
// The work pane's colours and fill, as seat-default.svg draws them; fixed
// for the band's reason.
const WORK_TONES: Record<WorkTone, { color: string; weight?: 'bold' }> = {
  head: { color: '#ffffff', weight: 'bold' },
  lane: { color: '#4fc1ff' },
  dim: { color: '#7a7a7a' },
  text: { color: '#d4d4d4' },
  bar: { color: '#6a9955' },
  warn: { color: '#d7ba7d' },
  link: { color: '#4fc1ff' },
}
const WORK_FILL = '#252526'
const WORK_OPEN = { id: WORK_PANE, title: 'burl work', backgroundColor: WORK_FILL }
const SUBAGENT_DENY = 'bind_todo binds the seat itself; a subagent cannot call it. Nothing is bound.'
const WAIT_SUBAGENT_DENY = 'A wait is the seat\'s own; a subagent cannot bind or remove one. Nothing changed.'

const binding = atom({ plugin: 'burl', key: 'binding' } as const, null, {
  shape: 'binding-1',
})

// Module variables start over on a reload; the next read fills them again.
let count: Count | null = null
// The first open line, as the band shows it; null when every line is done.
let nextLine: string | null = null
// The slice the bound note works, read apart from the bind so that a slow
// read cannot fail it. `noteId` says which note it was read for; `title`
// and `ref` are null for a note with none. Null until read.
let slice: { noteId: number; title: string | null; ref: SliceRef | null } | null = null
// Every line of the bound note, for the work pane. Read only while the pane
// is placed, so a seat with it closed reads one line, and holds the gate
// the fleet board shares no longer than it did (lane-mod-s4). Null when
// the last read was not a full one.
let lines: WorkLine[] | null = null
// The session's name, for the pane's header; read when the pane opens and
// on each tick while it is up, since /rename can change it.
let seatName: string | null = null
let isStale = false
let published: { sessionId: string; pid: number; procStart: string } | null = null
// When this seat's lookups of its own sessions entry began failing, whether
// one has ever succeeded, and whether the seat has said it is not
// publishing. Once a lookup succeeds, the seat never says it.
let notFoundSince: number | null = null
let hasFound = false
let hasSaidNotFound = false
// The slot this seat's worktree holds, as last read; null for none.
let heldSlot: OwnSlot | null = null
// Counts the binds that got the gate, and every `off`. A bind's answer is
// kept only if neither came after it, so a slow answer cannot undo a newer
// one. A bind refused before the gate does not count: it changed nothing.
let bindGeneration = 0

type Task = { text?: string; pairs?: Record<string, string>; line?: number; done?: boolean }
type TaskList = {
  open: { count: number; tasks: Task[]; truncated?: boolean }
  done: { count: number; tasks: Task[]; truncated?: boolean }
}

// The band's second row: the first open line, or null when none is open.
// A list read with a `limit` still lists the first open line first.
function nextOf(list: TaskList): string | null {
  const first = list.open.tasks[0]

  return list.open.count === 0 || first === undefined ? null : nextLineOf(first)
}

// The work pane's lines: open and done merged back into the note's order,
// each shown as the band shows its next line. A list read as a first page has
// nothing past its last task, so the lines stop there and show no gap.
function linesOf(list: TaskList): WorkLine[] {
  const end = Math.min(...[list.open, list.done].filter(one => one.truncated).map(one => one.tasks.at(-1)?.line ?? 0))

  return [...list.open.tasks.map(task => ({ task, done: false })), ...list.done.tasks.map(task => ({ task, done: true }))]
    .filter(({ task }) => (task.line ?? 0) <= end)
    .sort((a, b) => (a.task.line ?? 0) - (b.task.line ?? 0))
    .map(({ task, done }) => ({ done, text: nextLineOf(task) }))
}

// Whether the work pane is drawn now. The engine's record rather than a
// flag of the module's, so a pane closed by hand, or one that outlived a
// reload, reads right without a ui.close hook (board-hooks.tsx holds the
// mod's one).
async function isPaneUp($: EngineInterface) {
  return (await $.ui.panes()).some(pane => pane.id === WORK_PANE && pane.isPlaced)
}

// Claude Code gives a mod's call an error in words in place of an answer too
// long for it (measured on 2.1.354: 74,388 characters arrive, 106,150 do not;
// a person can set the limit).
const TOO_LONG = /exceeds maximum allowed tokens/
// How many tasks of each list a full read asks for: every one, then a first
// page, smaller until the answer arrives.
const PAGE_SIZES = [2000, 60, 25, 8, 1] as const
// The note whose full read was too long, and the step it has got to, so the
// next read does not ask for what was already too long.
let paged: { noteId: number; step: number } | null = null

// Every line of a note, open and done, or its first page. A further try is
// sent only while there is time inside the hook (CALL_MARGIN_MS).
async function readLines($: EngineInterface, noteId: number, deadline: number): Promise<Answer> {
  let step = paged?.noteId === noteId ? paged.step : 0
  for (;;) {
    const list = await callBurl($, 'burl_task_list', { note_id: noteId, include_done: true, limit: PAGE_SIZES[step] })
    if (list.ok || !TOO_LONG.test(list.text) || step === PAGE_SIZES.length - 1) return list
    step += 1
    paged = { noteId, step }
    if (!(await isInTime($, deadline))) return list
  }
}

async function readName($: EngineInterface) {
  const home = await homeDir($)
  if (home === undefined || published === null) return
  try {
    const session = JSON.parse(await $.fs.read(`${sessionsDir(home)}/${published.pid}.json`)) as { name?: unknown }
    seatName = typeof session.name === 'string' && session.name !== '' ? session.name : null
  } catch {
    // Caught mid-write; the next tick reads it again.
  }
}

// Reads the note's slice. Only a call to run inside the gate; a failed
// read leaves it unread, and the next read tries again.
async function readSlice($: EngineInterface, noteId: number) {
  const path = await callBurl($, 'burl_ancestors', { id: noteId })
  if (!path.ok) return
  const notes = (path.json as { notes?: { id: number; title: string }[] }).notes ?? []
  slice = { noteId, title: sliceOf(notes), ref: sliceRefOf(notes) }
}

async function show($: EngineInterface) {
  const bound = await read($, binding)
  if (bound === null) {
    $.ui.status(await unservedStatusOf($))
    $.ui.invalidate('ui.render')
    return
  }
  const now = await $.clock.now()
  const waiting = (await currentWaits($)).length
  $.ui.status(statusText(bound.lane, count, now, isStale ? (count?.readAt ?? now) : null, waiting, await waitOwnerOf($)) + (await notebookTailOf($)))
  $.ui.invalidate('ui.render')
}

// Reads the bound note's counts, unless a read is already in flight, and
// the slice while it is unread, if there is still time inside the hook.
// `isFull` reads every line for the pane; left out, the pane's own state
// decides.
async function refresh($: EngineInterface, deadline: number, isFull?: boolean) {
  const bound = await read($, binding)
  if (bound === null) return
  const sent = await $.clock.now()
  isFull ??= await isPaneUp($)
  const answer = await gate.run(sent, async () => {
    // The full read the pane needs, or the one line the band and status need.
    const list =
      isFull === true
        ? await readLines($, bound.noteId, deadline)
        : await callBurl($, 'burl_task_list', { note_id: bound.noteId, limit: 1 })
    if (list.ok && slice?.noteId !== bound.noteId && (await isInTime($, deadline))) {
      await readSlice($, bound.noteId)
    }
    // The questions the lane waits on, after its count, while there is time.
    const dropped = list.ok && (await isInTime($, deadline)) ? await readOwnWaits($, deadline) : false

    return { list, dropped }
  })
  if ('busy' in answer) {
    isStale = true
    return show($)
  }
  // A read that failed keeps the last count, marked stale, so the line
  // never shows an old count as if it were current.
  const { list: listed, dropped } = answer.value
  isStale = !listed.ok
  if (listed.ok) {
    const list = listed.json as TaskList
    const done = list.done.count
    count = { done, total: list.open.count + done, readAt: await $.clock.now() }
    nextLine = nextOf(list)
    lines = isFull ? linesOf(list) : null
  }
  await show($)
  if (dropped) await publish($)
}

// Reads from inside one of the mod's hooks, and only there. The engine puts
// a $.mcp.call to the session's permission check, and the mod's own
// tool.check hook answers it only while one of the mod's hooks is running.
// A read started from a timer or left running after its hook returned is
// refused in a seat that asks before tools, or put to the person as a
// dialog (measured 2026-10-29, Claude Code 2.1.312). The read may outlast
// the wait; the gate still holds it, and the next read is turned away.
async function readWithin($: EngineInterface, isFull?: boolean) {
  const deadline = (await $.clock.now()) + READ_WAIT_MS
  await Promise.race([refresh($, deadline, isFull), $.clock.sleep(READ_WAIT_MS)])
}

// This seat's own pid and start time. A mod is told no pid, and `$.fs` runs
// in the claude process, so /proc/self is this seat. The session id cannot
// find it: `claude --resume <id>` keeps the id, and claude lets a second
// process resume an id that is still live, so two live entries in
// `~/.claude/sessions` can carry it (BUG SEATRESUME, plan 836). The entry
// for this pid must still name this session and start time, so a read that
// was not claude's own publishes nothing. A failed lookup gives the step
// that failed, in words for the line `sayNotFound` writes; the next tick
// tries again.
async function ownSession(
  $: EngineInterface,
  home: string,
  sessionId: string,
): Promise<{ pid: number; procStart: string } | { why: string }> {
  let stat: string
  try {
    stat = await $.fs.read('/proc/self/stat')
  } catch {
    return { why: '/proc/self/stat could not be read' }
  }
  const pid = Number(stat.slice(0, stat.indexOf(' ')))
  const procStart = startTimeOf(stat)
  if (!Number.isInteger(pid) || pid <= 0 || procStart === null) {
    return { why: '/proc/self/stat gave no pid and start time' }
  }
  const file = `${sessionsDir(home)}/${pid}.json`
  let text: string
  try {
    text = await $.fs.read(file)
  } catch {
    return { why: `no ${file}` }
  }
  let session: { sessionId?: unknown; procStart?: unknown }
  try {
    session = JSON.parse(text) as typeof session
  } catch {
    return { why: `${file} did not parse` }
  }
  if (session.sessionId !== sessionId) return { why: `${file} names another session` }
  if (String(session.procStart) !== procStart) return { why: `${file} has another start time` }

  return { pid, procStart }
}

// Writes one line to the seat's transcript, once, when this seat has never
// found its own sessions entry and has failed to for NOT_FOUND_MS. Without
// it, a mod that loads but cannot publish looks the same on the fleet board
// as a seat with no mod. The engine leads the line with the plugin's name,
// so it reads "burl: this seat is not publishing ..." (measured live,
// 2026-10-30, Claude Code 2.1.312). The guard comes after the clock read,
// with no wait between it and the flag: two publishes can fail at once,
// and a check made before the wait let both write the line.
async function sayNotFound($: EngineInterface, why: string) {
  const now = await $.clock.now()
  if (hasFound || hasSaidNotFound) return
  notFoundSince ??= now
  if (now - notFoundSince < NOT_FOUND_MS) return
  hasSaidNotFound = true
  $.ui.log(`this seat is not publishing to the fleet board (${why} after ${NOT_FOUND_MS / 1000} s)`)
}

// Writes this seat's per-pid file. Called at start, on every bind, and on a
// tick that finds the session id changed (a /clear starts a new one with no
// `session.start`).
async function publish($: EngineInterface) {
  const home = await homeDir($)
  if (home === undefined) return
  const sessionId = await $.session.id()
  const own =
    published?.sessionId === sessionId ? published : await ownSession($, home, sessionId)
  if ('why' in own) return await sayNotFound($, own.why)
  hasFound = true
  published = { sessionId, pid: own.pid, procStart: own.procStart }
  const bound = await read($, binding)
  const seat: SeatFile = {
    pid: own.pid,
    procStart: own.procStart,
    sessionId,
    model: await $.session.model(),
    binding: bound && { noteId: bound.noteId, title: bound.title, lane: bound.lane },
    worktree: bound?.worktree ?? null,
    writtenAt: await $.clock.now(),
    waits: await currentWaits($),
    waitsReadAt: waitsReadAt() ?? undefined,
  }
  // BURL_MOD_SEATS_DIR moves the file for a test run, so a scratch session
  // does not leave its file where the fleet board reads.
  const dir = (await $.env.get('BURL_MOD_SEATS_DIR')) ?? seatsDir(home)
  await $.fs.write(`${dir}/${own.pid}.json`, `${JSON.stringify(seat)}\n`)
}

// Reads the slot files for this seat's own build or check, while its work
// pane is up: the band never shows it (Paul, 2026-10-30, "/burl-work pane
// only"). Only $.fs, which a timer may use (plan 836, Measured by S1);
// it takes no lock.
async function readOwnSlot($: EngineInterface) {
  const bound = await read($, binding)
  const ownPid = published?.pid ?? null
  const isShown = bound !== null && ownPid !== null && (await isPaneUp($))
  const home = await homeDir($)
  let found: OwnSlot | null = null
  if (isShown && ownPid !== null && home !== undefined) {
    const io = {
      list: async (dir: string) => (await $.fs.list(dir)).map(entry => entry.name),
      read: async (path: string) => {
        try {
          return await $.fs.read(path)
        } catch {
          return null
        }
      },
    }
    let names: string[] | null = null
    try {
      names = await io.list(await slotsDirOf($, home))
    } catch {
      names = null
    }
    found = ownSlot(await readSlots(io, home, names, await slotsDirOf($, home)), ownPid, bound.worktree, home)
  }
  // A held slot redraws every read, for its elapsed time.
  if (found === null && heldSlot === null) return
  heldSlot = found
  $.ui.invalidate('ui.render')
}

// Redraws the age, and marks the count stale once a read has been held for
// a whole tick. It never reads: a timer runs outside every hook (readWithin).
async function tick($: EngineInterface) {
  if ((await $.session.id()) !== published?.sessionId) await publish($)
  const since = gate.since
  if (since !== null && (await $.clock.now()) - since >= TICK_MS) isStale = true
  if (await isPaneUp($)) await readName($)
  await show($)
}

// After a lane's waits change: redraws, and republishes so the board sees
// the change at its next listing (slice S7).
async function changed($: EngineInterface) {
  await show($)
  await publish($)
}

// Opens the work pane for a bind to a note the seat was not bound to (Paul,
// 2026-11-05: "Mod opens it on bind"). Nothing else opens it, so a pane the
// person closed stays closed until the next such bind. A pane already open,
// drawn or waiting, is left as it is. The open is unasked, so the engine
// draws it from 110 columns once anyone has opened the pane, and from 144
// before; below that it waits until the terminal widens or /burl-work, and
// the bind's answer says so. A person's close takes the pane off the
// engine's once-opened list, for every seat (measured 2026-11-05, Claude
// Code 2.1.312). An open a ui.open hook refuses leaves the bind standing.
async function openOnBind($: EngineInterface): Promise<string> {
  if ((await $.ui.panes()).some(pane => pane.id === WORK_PANE)) return ''
  try {
    const opened = await $.ui.open(WORK_OPEN)
    await readName($)
    return opened.isPlaced ? '' : ` The work pane waits (${opened.reason}); type /burl-work to show it.`
  } catch {
    return ''
  }
}

type BindArgs = { note?: unknown; worktree?: unknown }

async function bind($: EngineInterface, args: BindArgs): Promise<{ result: string } | { deny: string }> {
  if (args.note === 'off') {
    ++bindGeneration
    await update($, binding, () => null)
    await clearWaits($)
    count = null
    nextLine = null
    lines = null
    slice = null
    isStale = false
    await show($)
    await publish($)
    return { result: 'Unbound: this seat shows no todo note now.' }
  }
  const noteId = Number(args.note)
  if (!Number.isInteger(noteId) || noteId <= 0) {
    return { deny: `note must be a note id or "off", not ${JSON.stringify(args.note)}. Nothing is bound.` }
  }
  // The bind runs without a prompt on any id the model picks, so a refusal
  // tells it nothing about the note: not its title, its format or burl's
  // own text. Only a todo note that binds is named.
  const notTodo = `Note ${noteId} is not a todo note this seat can bind; nothing is bound.`
  type Read = { refusal: string } | { note: { title: string; format: string }; list: TaskList }
  const server = await serverOf($)
  const late = `${server} did not answer within ${BIND_WAIT_MS / 1000} s. Nothing is bound; try again shortly.`
  let generation = 0
  const started = await $.clock.now()
  const reading = gate.run(started, async (): Promise<Read> => {
    generation = ++bindGeneration
    const tree = await callBurl($, 'burl_tree', { id: noteId, depth: 0 })
    if (!tree.ok && tree.isUnreachable) {
      return { refusal: notConnected(server, 'Nothing is bound.') }
    }
    const note = tree.ok ? (tree.json as { notes: { title: string; format: string }[] }).notes[0] : undefined
    if (note === undefined || note.format !== 'todotxt') return { refusal: notTodo }
    if (!(await isInTime($, started + BIND_WAIT_MS))) return { refusal: late }
    paged = null
    const list = await readLines($, noteId, started + BIND_WAIT_MS)
    if (!list.ok) return { refusal: `burl could not list note ${noteId}'s tasks. Nothing is bound.` }

    return { note, list: list.json as TaskList }
  })
  // The read may outlast the wait; the gate holds it until it returns, and
  // its answer is dropped.
  const answer = await Promise.race([reading, $.clock.sleep(BIND_WAIT_MS).then(() => 'late' as const)])
  if (answer === 'late') return { deny: late }
  if ('busy' in answer) {
    if ((await $.clock.now()) - answer.busy >= STUCK_MS) {
      return { deny: `An earlier call has not returned since ${formatClock(answer.busy)}; reload the mod. Nothing is bound.` }
    }
    return { deny: `${server} is still answering an earlier call from this mod. Nothing is bound; try again shortly.` }
  }
  if ('refusal' in answer.value) return { deny: answer.value.refusal }
  if (generation !== bindGeneration) return { deny: 'A later bind_todo call replaced this one. Nothing is bound by it.' }
  const { note, list } = answer.value
  const tasks = [...list.open.tasks, ...list.done.tasks]
  const named = typeof args.worktree === 'string' && args.worktree !== '' ? args.worktree : null
  const worktree = named ?? tasks.find(task => task.pairs?.worktree)?.pairs?.worktree ?? null
  const now = await $.clock.now()
  const bound: Binding = { noteId, title: note.title, lane: laneOf(note.title), worktree, boundAt: now }
  // Waits belong to the unit, so binding another todo note clears them;
  // binding the same one again keeps them (burl-coordinator, 2026-11-05).
  const isNewNote = (await read($, binding))?.noteId !== noteId
  if (isNewNote) await clearWaits($)
  await update($, binding, () => bound)
  count = { done: list.done.count, total: list.open.count + list.done.count, readAt: now }
  nextLine = nextOf(list)
  lines = linesOf(list)
  isStale = false
  await show($)
  await publish($)
  const waits = isNewNote ? await openOnBind($) : ''
  // The slice is read after the bind, in a wait of its own, so the bind
  // stands however slow it is; a turn's end reads it if this one is late.
  await Promise.race([
    gate.run(now, () => readSlice($, noteId)).then(() => show($)),
    $.clock.sleep(READ_WAIT_MS),
  ])

  return {
    result:
      `Bound to note ${noteId}, ${note.title}: ${count.done}/${count.total} done` +
      (worktree === null ? ', no worktree.' : `, worktree ${worktree}.`) +
      waits,
  }
}

export const register: Register = on => {
  registerBoard(on)

  on('session.start', async ($, e, next) => {
    await $.tool.register({
      name: BIND,
      description:
        `Binds this session to its todo note in the notebook ${await serverOf($)} serves, so the status line` +
        " shows the note's done/total count and the fleet board lists it. " +
        'Call it once, with the TODO note id your brief names. note: the id, or "off" to unbind. ' +
        "worktree: optional; defaults to the note's worktree: pair.",
      inputSchema: {
        type: 'object',
        properties: {
          note: { type: ['integer', 'string'], description: 'The todotxt note id, or "off".' },
          worktree: { type: 'string', description: "The worktree this seat builds in; defaults to the note's worktree: pair." },
        },
        required: ['note'],
      },
      isDeferred: false,
    })
    await registerWaitTools($)
    await $.command.register({
      name: WORK_PANE,
      description: 'Opens the burl work pane beside the chat',
    })
    await boardStart($)
    await sayIfBothSet($)
    await publish($)
    await readWithin($)
    $.clock.every(TICK_MS, () => tick($))
    $.clock.every(SLOT_MS, () => readOwnSlot($))

    return next(e)
  })

  // The bind is the seat's own act on its own display, so a seat that asks
  // before tools must not stop for a person here (plan 836, Paul's ruling 2).
  // A subagent is not the seat, and binds nothing.
  on('tool.check', { tool: BIND_TOOL }, ($, e) =>
    e.agentId === undefined ? { decision: 'allow' } : { decision: 'deny', reason: SUBAGENT_DENY },
  )

  // wait_on and wait_off, for the same reason: the lane's own display.
  on('tool.check', { tool: 'mcp__burl__wait_on' }, ($, e) =>
    e.agentId === undefined ? { decision: 'allow' } : { decision: 'deny', reason: WAIT_SUBAGENT_DENY },
  )
  on('tool.check', { tool: 'mcp__burl__wait_off' }, ($, e) =>
    e.agentId === undefined ? { decision: 'allow' } : { decision: 'deny', reason: WAIT_SUBAGENT_DENY },
  )

  // The mod's own reads of the seat's notebook are allowed for the same
  // reason: $.mcp.call is put to the session's permission check like the
  // model's own call (measured 2026-10-29 under claude -p in default mode:
  // "you haven't granted it yet"). Only calls this plugin raised, and only
  // the read-only tools READS names (call.ts) on the seat's own server; the
  // model's own calls go on to the engine.
  on('tool.check', { tool: onAnyServer(READS) }, async ($, e, next) =>
    next.origin.plugin === $.plugin.name && isOwnTool(await serverOf($), e.tool, READS)
      ? { decision: 'allow' }
      : next(e),
  )

  on('tool.call', { tool: BIND_TOOL }, ($, e) =>
    e.agentId !== undefined
      ? { deny: SUBAGENT_DENY }
      : bind($, e as unknown as BindArgs).catch((error: unknown) => ({
          deny: `bind_todo failed inside the burl mod: ${String(error)}. Nothing is bound.`,
        })),
  ).catch(
    ($, e, next) =>
      next.called ? next(e) : { deny: 'bind_todo failed inside the burl mod. Nothing is bound.' },
  )

  // The lane's waits (slice S7).
  on('tool.call', { tool: 'mcp__burl__wait_on' }, async ($, e) =>
    e.agentId !== undefined
      ? { deny: WAIT_SUBAGENT_DENY }
      : waitOn($, e as never, (await read($, binding)) !== null, () => changed($)),
  ).catch(($, e, next) => (next.called ? next(e) : { deny: 'wait_on failed inside the burl mod. Nothing is waiting.' }))
  on('tool.call', { tool: 'mcp__burl__wait_off' }, async ($, e) =>
    e.agentId !== undefined ? { deny: WAIT_SUBAGENT_DENY } : waitOff($, e as never, () => changed($)),
  ).catch(($, e, next) => (next.called ? next(e) : { deny: 'wait_off failed inside the burl mod. Nothing changed.' }))

  // A write to another notebook's server leaves the bound note's count as
  // it was, so only the seat's own is read after.
  on('tool.call', { tool: onAnyServer(WRITES) }, async ($, e, next) => {
    const ran = await next(e)
    if (isOwnTool(await serverOf($), e.tool, WRITES)) await readWithin($)

    return ran
  })

  on('turn.complete', async ($, e, next) => {
    const done = await next(e)
    if (e.agentId === undefined) {
      await readWithin($)
      await boardTurnEnd($)
    }

    return done
  })

  // The band above the prompt: a bound seat's lane, slice, count and next
  // line (frames seat-band.svg, seat-band-alldone.svg). An unbound seat, or
  // one whose count is not read yet, passes and draws none; so does a band
  // a survey holds, and one whose work pane is up, which shows the same and
  // more (plan 836, Paul's ruling 3: closing the pane brings the band back).
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const bound = await read($, binding)
    if (bound === null || count === null || e.props.hasSurvey || (await isPaneUp($))) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    const now = await $.clock.now()
    const rows = bandRows(
      {
        lane: bound.lane,
        slice: slice?.noteId === bound.noteId ? slice.title : null,
        count,
        next: nextLine,
        now,
        staleSince: isStale ? count.readAt : null,
        waiting: (await currentWaits($)).length, owner: await waitOwnerOf($),
      },
      // The frames box the band, so its rows have the band's width less
      // the two border columns.
      e.props.bodyColumns - 2,
    )

    return (
      <Box key="band-box" flexDirection="column" borderStyle="single" borderColor={BAND_BORDER} backgroundColor={BAND_FILL}>
        {rows.map((runs, row) => (
          <Box key={`band-${row}`}>
            <Text wrap="truncate-end" color={TONES.text.color}>
              {runs.map(run => (
                <Text {...TONES[run.tone]}>{run.text}</Text>
              ))}
            </Text>
          </Box>
        ))}
      </Box>
    )
  })

  // Opens the pane in answer to the person's own command; a bind opens it
  // too (openOnBind), and a session's start never does: the engine's
  // 110-column floor is kept per mod and pane id, so an open at start would
  // bring the pane back in every seat (plan 836, S3). The full list is read
  // now, inside this hook, and by what the open answered: $.ui.panes() can
  // list the pane as not yet placed until the hook returns (measured
  // 2026-10-30 at 110x31).
  on('command.run', { command: WORK_PANE }, async $ => {
    const opened = await $.ui.open(WORK_OPEN)
    await readName($)
    await readWithin($, opened.isPlaced)

    return { text: opened.isPlaced ? 'Opened the burl work pane.' : `The burl work pane is not shown: ${opened.reason}.` }
  })

  // The work pane (frames seat-default.svg, seat-empty.svg, seat-narrow.svg,
  // seat-notodo.svg). The engine scrolls it when it is taller than the dock.
  on('ui.render', { component: 'Pane', requestId: WORK_PANE }, async ($, e) => {
    const { Box, Text, Link } = $.ui.resolve(e)
    const bound = await read($, binding)
    const pane = (await $.env.get('ZELLIJ_PANE_ID')) ?? null
    const cells = e.props.bodyColumns
    const rows =
      bound === null
        ? unboundRows({ name: seatName, pane, unserved: await unservedRowsOf($) }, cells)
        : workRows(
            {
              name: seatName,
              pane,
              lane: bound.lane,
              todoTitle: bound.title,
              slice: slice?.noteId === bound.noteId ? slice.ref : null,
              count,
              lines,
              now: await $.clock.now(),
              staleSince: isStale && count !== null ? count.readAt : null,
              ownSlot: heldSlot,
              waits: await currentWaits($), owner: await waitOwnerOf($), notebook: await notebookPathOf($),
            },
            cells,
          )

    return (
      <Box key="work" flexDirection="column">
        {rows.map((runs, row) => (
          <Box key={`work-${row}`}>
            <Text wrap="truncate-end" color={WORK_TONES.text.color}>
              {runs.length === 0
                ? ' '
                : runs.map(run => (
                    <Text {...WORK_TONES[run.tone]}>
                      {run.href === undefined ? run.text : <Link href={run.href}>{run.text}</Link>}
                    </Text>
                  ))}
            </Text>
          </Box>
        ))}
      </Box>
    )
  })
}
