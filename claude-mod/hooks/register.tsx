import { atom, read, update } from 'claude-code'
import type { EngineInterface, McpToolResult, Register } from 'claude-code'

import type { Binding } from '../types'
import { bandRows, type Tone } from './band'
import { OneInFlight } from './gate'
import { type SeatFile, seatsDir, sessionsDir, startTimeOf } from './seats'
import { type Count, formatClock, laneOf, nextLineOf, sliceOf, statusText } from './todo'

// The seat's own burl-mcp on burl.burl, as /mcp names it in every seat here
// (NOTE 840). The mod reads burl only through it (plan 836, Decisions).
const SERVER = 'burl-burl'
const BIND = 'bind_todo'
const BIND_TOOL = 'mcp__burl__bind_todo'
const TICK_MS = 10_000
// How long a hook waits for its read before going on without it. A hook has
// 10 s of its own time, and a wait on the clock spends it.
const READ_WAIT_MS = 3_000
// The bind makes two reads in a row, so it waits longer, still well inside
// the hook's 10 s.
const BIND_WAIT_MS = 5_000
// A read that makes a second call starts it only this long before its
// hook's wait ends or sooner. A call started after the hook returned is put
// to the person as a permission dialog in a seat that asks before tools
// (measured by burl-support, 2026-10-30, with burl_ancestors after a slow
// list), so a late second call is left to the next read instead.
const CALL_MARGIN_MS = 250
// A call held this long is taken as one that will never return: only a
// reload of the mod clears the gate then.
const STUCK_MS = 30_000
const WORK_PANE = 'burl-work'
// The band's colours, as the frames draw them. Every run has its own,
// because the fill is fixed: the theme's text colour is dark on a light
// theme, and would vanish on it.
const TONES: Record<Tone, { color: string; weight?: 'bold' }> = {
  lane: { color: '#4fc1ff', weight: 'bold' },
  dim: { color: '#7a7a7a' },
  text: { color: '#d4d4d4' },
  bar: { color: '#6a9955' },
}
const BAND_BORDER = '#569cd6'
const BAND_FILL = '#202a33'
const SUBAGENT_DENY = 'bind_todo binds the seat itself; a subagent cannot call it. Nothing is bound.'

const binding = atom({ plugin: 'burl', key: 'binding' } as const, null, {
  shape: 'binding-1',
})

// Module variables start over on a reload; the next read fills them again.
const gate = new OneInFlight()
let count: Count | null = null
// The first open line, as the band shows it; null when every line is done.
let nextLine: string | null = null
// The slice the bound note works, read apart from the bind so that a slow
// read cannot fail it. `noteId` says which note it was read for; `title`
// is null for a note with none. Null until read.
let slice: { noteId: number; title: string | null } | null = null
let isStale = false
let published: { sessionId: string; pid: number; procStart: string } | null = null
// Counts the binds that got the gate, and every `off`. A bind's answer is
// kept only if neither came after it, so a slow answer cannot undo a newer
// one. A bind refused before the gate does not count: it changed nothing.
let bindGeneration = 0

type Answer =
  | { ok: true; json: unknown }
  | { ok: false; text: string; isUnreachable?: true }

function textOf(result: McpToolResult): string {
  return result.content
    .map(block => (block.type === 'text' ? block.text : ''))
    .join('')
}

async function callBurl(
  $: EngineInterface,
  tool: string,
  args: Record<string, unknown>,
): Promise<Answer> {
  // A call the engine refuses (the server not connected yet, or a
  // permission) rejects; it is answered here so no caller is left with a
  // rejection, and a refusal to bind can say the server was not reached
  // rather than that the note is missing.
  let result: McpToolResult
  try {
    result = await $.mcp.call(SERVER, tool, args)
  } catch (error) {
    return { ok: false, text: String(error), isUnreachable: true }
  }
  const text = textOf(result)
  if (result.isError) return { ok: false, text }
  try {
    return { ok: true, json: JSON.parse(text) }
  } catch {
    return { ok: false, text: `${tool} answered something that is not JSON: ${text.slice(0, 200)}` }
  }
}

type Task = { text?: string; pairs?: Record<string, string> }
type TaskList = {
  open: { count: number; tasks: Task[] }
  done: { count: number; tasks: Task[] }
}

// The band's second row: the first open line, or null when none is open.
// A list read with a `limit` still lists the first open line first.
function nextOf(list: TaskList): string | null {
  const first = list.open.tasks[0]

  return list.open.count === 0 || first === undefined ? null : nextLineOf(first)
}

// Reads the note's slice. Only a call to run inside the gate; a failed
// read leaves it unread, and the next read tries again.
async function readSlice($: EngineInterface, noteId: number) {
  const path = await callBurl($, 'burl_ancestors', { id: noteId })
  if (!path.ok) return
  slice = { noteId, title: sliceOf((path.json as { notes?: { title: string }[] }).notes ?? []) }
}

// Whether a further call can still start inside the hook whose wait ends
// at `deadline` (CALL_MARGIN_MS).
async function isInTime($: EngineInterface, deadline: number) {
  return (await $.clock.now()) < deadline - CALL_MARGIN_MS
}

async function show($: EngineInterface) {
  const bound = await read($, binding)
  if (bound === null) {
    $.ui.status(undefined)
    $.ui.invalidate('ui.render')
    return
  }
  const now = await $.clock.now()
  $.ui.status(statusText(bound.lane, count, now, isStale ? (count?.readAt ?? now) : null))
  $.ui.invalidate('ui.render')
}

// Reads the bound note's counts, unless a read is already in flight, and
// the slice while it is unread, if there is still time inside the hook.
async function refresh($: EngineInterface, deadline: number) {
  const bound = await read($, binding)
  if (bound === null) return
  const sent = await $.clock.now()
  const answer = await gate.run(sent, async () => {
    const list = await callBurl($, 'burl_task_list', { note_id: bound.noteId, limit: 1 })
    if (list.ok && slice?.noteId !== bound.noteId && (await isInTime($, deadline))) {
      await readSlice($, bound.noteId)
    }

    return list
  })
  if ('busy' in answer) {
    isStale = true
    return show($)
  }
  // A read that failed keeps the last count, marked stale, so the line
  // never shows an old count as if it were current.
  isStale = !answer.value.ok
  if (answer.value.ok) {
    const list = answer.value.json as TaskList
    const done = list.done.count
    count = { done, total: list.open.count + done, readAt: await $.clock.now() }
    nextLine = nextOf(list)
  }
  await show($)
}

// Reads from inside one of the mod's hooks, and only there. The engine puts
// a $.mcp.call to the session's permission check, and the mod's own
// tool.check hook answers it only while one of the mod's hooks is running.
// A read started from a timer or left running after its hook returned is
// refused in a seat that asks before tools, or put to the person as a
// dialog (measured 2026-10-29, Claude Code 2.1.312). The read may outlast
// the wait; the gate still holds it, and the next read is turned away.
async function readWithin($: EngineInterface) {
  const deadline = (await $.clock.now()) + READ_WAIT_MS
  await Promise.race([refresh($, deadline), $.clock.sleep(READ_WAIT_MS)])
}

// This seat's own pid and start time. A mod is told no pid, and `$.fs` runs
// in the claude process, so /proc/self is this seat. The session id cannot
// find it: `claude --resume <id>` keeps the id, and claude lets a second
// process resume an id that is still live, so two live entries in
// `~/.claude/sessions` can carry it (BUG SEATRESUME, plan 836). The entry
// for this pid must still name this session and start time, so a read that
// was not claude's own publishes nothing.
async function ownSession($: EngineInterface, home: string, sessionId: string) {
  try {
    const stat = await $.fs.read('/proc/self/stat')
    const pid = Number(stat.slice(0, stat.indexOf(' ')))
    const procStart = startTimeOf(stat)
    if (!Number.isInteger(pid) || pid <= 0 || procStart === null) return null
    const session = JSON.parse(await $.fs.read(`${sessionsDir(home)}/${pid}.json`)) as {
      sessionId?: unknown
      procStart?: unknown
    }
    if (session.sessionId !== sessionId || String(session.procStart) !== procStart) return null

    return { pid, procStart }
  } catch {
    // No sessions file for this pid, or one caught mid-write; the next tick
    // tries again.
    return null
  }
}

// Writes this seat's per-pid file. Called at start, on every bind, and on a
// tick that finds the session id changed (a /clear starts a new one with no
// `session.start`).
async function publish($: EngineInterface) {
  const home = await $.env.get('HOME')
  if (home === undefined) return
  const sessionId = await $.session.id()
  const own =
    published?.sessionId === sessionId ? published : await ownSession($, home, sessionId)
  if (own === null) return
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
  }
  // BURL_MOD_SEATS_DIR moves the file for a test run, so a scratch session
  // does not leave its file where the fleet board reads.
  const dir = (await $.env.get('BURL_MOD_SEATS_DIR')) ?? seatsDir(home)
  await $.fs.write(`${dir}/${own.pid}.json`, `${JSON.stringify(seat)}\n`)
}

// Redraws the age, and marks the count stale once a read has been held for
// a whole tick. It never reads: a timer runs outside every hook (readWithin).
async function tick($: EngineInterface) {
  if ((await $.session.id()) !== published?.sessionId) await publish($)
  const since = gate.since
  if (since !== null && (await $.clock.now()) - since >= TICK_MS) isStale = true
  await show($)
}

type BindArgs = { note?: unknown; worktree?: unknown }

async function bind($: EngineInterface, args: BindArgs): Promise<{ result: string } | { deny: string }> {
  if (args.note === 'off') {
    ++bindGeneration
    await update($, binding, () => null)
    count = null
    nextLine = null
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
  const late = `${SERVER} did not answer within ${BIND_WAIT_MS / 1000} s. Nothing is bound; try again shortly.`
  let generation = 0
  const started = await $.clock.now()
  const read = gate.run(started, async (): Promise<Read> => {
    generation = ++bindGeneration
    const tree = await callBurl($, 'burl_tree', { id: noteId, depth: 0 })
    if (!tree.ok && tree.isUnreachable) {
      return { refusal: `${SERVER} could not be reached (${tree.text}). Nothing is bound; try again once it is connected.` }
    }
    const note = tree.ok ? (tree.json as { notes: { title: string; format: string }[] }).notes[0] : undefined
    if (note === undefined || note.format !== 'todotxt') return { refusal: notTodo }
    if (!(await isInTime($, started + BIND_WAIT_MS))) return { refusal: late }
    const list = await callBurl($, 'burl_task_list', {
      note_id: noteId,
      include_done: true,
      limit: 2000,
    })
    if (!list.ok) return { refusal: `burl could not list note ${noteId}'s tasks. Nothing is bound.` }

    return { note, list: list.json as TaskList }
  })
  // The read may outlast the wait; the gate holds it until it returns, and
  // its answer is dropped.
  const answer = await Promise.race([read, $.clock.sleep(BIND_WAIT_MS).then(() => 'late' as const)])
  if (answer === 'late') return { deny: late }
  if ('busy' in answer) {
    if ((await $.clock.now()) - answer.busy >= STUCK_MS) {
      return { deny: `An earlier call has not returned since ${formatClock(answer.busy)}; reload the mod. Nothing is bound.` }
    }
    return { deny: `${SERVER} is still answering an earlier call from this mod. Nothing is bound; try again shortly.` }
  }
  if ('refusal' in answer.value) return { deny: answer.value.refusal }
  if (generation !== bindGeneration) return { deny: 'A later bind_todo call replaced this one. Nothing is bound by it.' }
  const { note, list } = answer.value
  const tasks = [...list.open.tasks, ...list.done.tasks]
  const named = typeof args.worktree === 'string' && args.worktree !== '' ? args.worktree : null
  const worktree = named ?? tasks.find(task => task.pairs?.worktree)?.pairs?.worktree ?? null
  const now = await $.clock.now()
  const bound: Binding = { noteId, title: note.title, lane: laneOf(note.title), worktree, boundAt: now }
  await update($, binding, () => bound)
  count = { done: list.done.count, total: list.open.count + list.done.count, readAt: now }
  nextLine = nextOf(list)
  isStale = false
  await show($)
  await publish($)
  // The slice is read after the bind, in a wait of its own, so the bind
  // stands however slow it is; a turn's end reads it if this one is late.
  await Promise.race([
    gate.run(now, () => readSlice($, noteId)).then(() => show($)),
    $.clock.sleep(READ_WAIT_MS),
  ])

  return {
    result:
      `Bound to note ${noteId}, ${note.title}: ${count.done}/${count.total} done` +
      (worktree === null ? ', no worktree.' : `, worktree ${worktree}.`),
  }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.tool.register({
      name: BIND,
      description:
        "Binds this session to its todo note in burl.burl, so the status line shows the note's done/total count and the fleet board lists it. " +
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
    await $.command.register({
      name: WORK_PANE,
      description: 'Opens the burl work pane beside the chat',
    })
    await publish($)
    await readWithin($)
    $.clock.every(TICK_MS, () => tick($))

    return next(e)
  })

  // The bind is the seat's own act on its own display, so a seat that asks
  // before tools must not stop for a person here (plan 836, Paul's ruling 2).
  // A subagent is not the seat, and binds nothing.
  on('tool.check', { tool: BIND_TOOL }, ($, e) =>
    e.agentId === undefined ? { decision: 'allow' } : { decision: 'deny', reason: SUBAGENT_DENY },
  )

  // The mod's own reads of the seat's notebook are allowed for the same
  // reason: $.mcp.call is put to the session's permission check like the
  // model's own call (measured 2026-10-29 under claude -p in default mode:
  // "you haven't granted it yet"). Only calls this plugin raised, and only
  // these three read-only tools; the model's own calls go on to the engine.
  for (const tool of [
    'mcp__burl-burl__burl_tree',
    'mcp__burl-burl__burl_task_list',
    'mcp__burl-burl__burl_ancestors',
  ] as const) {
    on('tool.check', { tool }, ($, e, next) =>
      next.origin.plugin === $.plugin.name ? { decision: 'allow' } : next(e),
    )
  }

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

  for (const tool of ['mcp__burl-burl__burl_task_complete', 'mcp__burl-burl__burl_task_edit'] as const) {
    on('tool.call', { tool }, async ($, e, next) => {
      const ran = await next(e)
      await readWithin($)

      return ran
    })
  }

  on('turn.complete', async ($, e, next) => {
    const done = await next(e)
    if (e.agentId === undefined) await readWithin($)

    return done
  })

  // The band above the prompt: a bound seat's lane, slice, count and next
  // line (frames seat-band.svg, seat-band-alldone.svg). An unbound seat, or
  // one whose count is not read yet, passes and draws none; so does a band
  // a survey holds.
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const bound = await read($, binding)
    if (bound === null || count === null || e.props.hasSurvey) return next(e)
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

  on('command.run', { command: WORK_PANE }, async $ => {
    await $.ui.open({ id: WORK_PANE, title: 'burl work' })

    return { text: 'Opened the burl work pane.' }
  })

  // One line of the dock's own measurements, until slice S3 draws the pane.
  on('ui.render', { component: 'Pane', requestId: WORK_PANE }, ($, e) => {
    const { Text } = $.ui.resolve(e)
    const { bodyColumns, placement, scroll } = e.props

    return (
      <Text>
        bodyRows {scroll.bodyRows} bodyColumns {bodyColumns} {placement} viewport{' '}
        {e.viewport ? `${e.viewport.rows}x${e.viewport.columns}` : 'unmeasured'}
      </Text>
    )
  })
}
