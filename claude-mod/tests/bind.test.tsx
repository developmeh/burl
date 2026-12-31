import { expect, mock, test, type TestBody } from 'claude-code/testing'
import type { On } from 'claude-code'

import { formatClock } from '../hooks/todo'
import { HookWindow } from './hook-window'

const HOME = '/home/t'
// Our fleet's launch environment: these specs are the fleet's behaviour,
// which the published mod must keep byte for byte.
const FLEET_ENV = { BURL_MCP_SERVER: 'burl-burl', BURL_OWNER: 'Paul' }
const PID = 4242
const START = 0

// `next` is the text of the first open line; `slice` the note's
// grandparent, which burl_ancestors names.
type Note = {
  title: string
  format: string
  open: number
  done: number
  worktree?: string
  next?: string
  slice?: string
  // The note's lines in order, for the work pane. When set, they give
  // burl_task_list its counts and rows in place of `open` and `done`.
  lines?: { text: string; done: boolean }[]
  // The most `limit` whose answer Claude Code passes on: a longer one comes
  // back as its refusal in words, as the engine does it.
  fits?: number
}

// burl_task_list's answer from a note's `lines`: each list's count, and its
// rows up to `limit`, the done rows only when `include_done` asks for them.
function listOf(lines: { text: string; done: boolean }[], args: Record<string, unknown>) {
  const rows = lines.map((line, at) => ({ text: line.text, line: at, done: line.done, pairs: {} }))
  const limit = Number(args.limit ?? 25)
  const open = rows.filter(row => !row.done)
  const done = rows.filter(row => row.done)

  return {
    open: { count: open.length, tasks: open.slice(0, limit), truncated: limit < open.length },
    done: {
      count: done.length,
      tasks: args.include_done === true ? done.slice(0, limit) : [],
      truncated: args.include_done === true ? limit < done.length : done.length > 0,
    },
  }
}

// burl-mcp as the mod sees it through `$.mcp.call`: answers burl_tree,
// burl_task_list and burl_ancestors from `notes`, and refuses an unknown
// id the way the real server does ("No note with id N", isError). `hold`
// keeps every later request (or one tool's) unanswered until `release`;
// `failOnce` answers a tool's next call with isError. Each call is reported to
// `hookWindow`, which lists the ones sent after their hook returned.
function stubBurl(on: On, notes: Record<number, Note>) {
  const sent: { tool: string; args: Record<string, unknown> }[] = []
  const hookWindow = new HookWindow()
  let isHolding = false
  let refusal: string | null = null
  // A tool whose calls wait for `release` while every other call is answered.
  let heldTool: string | null = null
  const failing = new Set<string>()
  let waiting: (() => void)[] = []
  on('mcp.call', async (_, e) => {
    sent.push({ tool: e.tool, args: e.args })
    hookWindow.arrived(e.tool)
    if (isHolding || e.tool === heldTool) await new Promise<void>(resolve => waiting.push(resolve))
    if (refusal !== null) throw new Error(refusal)
    if (failing.delete(e.tool)) {
      return { value: { content: [{ type: 'text', text: 'Busy' }], isError: true } }
    }
    const id = Number(e.tool === 'burl_task_list' ? e.args.note_id : e.args.id)
    const note = notes[id]
    if (note === undefined) {
      return { value: { content: [{ type: 'text', text: `No note with id ${id}` }], isError: true } }
    }
    if (e.tool === 'burl_task_list' && note.fits !== undefined && Number(e.args.limit) > note.fits) {
      const text = 'Error: result (2,316,551 characters across 1 line) exceeds maximum allowed tokens. Output has been saved to /x'
      return { value: { content: [{ type: 'text', text }], isError: false } }
    }
    const first = { text: note.next ?? 'An open line', pairs: note.worktree ? { worktree: note.worktree } : {} }
    const json =
      e.tool === 'burl_tree'
        ? { count: 1, notes: [{ id, title: note.title, format: note.format }] }
        : e.tool === 'burl_ancestors'
          ? {
              notes: [
                { id: 1, title: 'Work' },
                { id: 836, title: 'PLAN -- a burl mod' },
                { id: 847, title: note.slice ?? 'A slice' },
                { id: 848, title: 'LANES -- S9' },
                { id, title: note.title },
              ],
            }
          : note.lines !== undefined
            ? listOf(note.lines, e.args)
            : {
                open: { count: note.open, tasks: note.open > 0 ? [first] : [] },
                done: { count: note.done, tasks: [] },
              }

    return { value: { content: [{ type: 'text', text: JSON.stringify(json) }], isError: false } }
  })

  return {
    sent,
    hookWindow,
    refuse: (text: string) => {
      refusal = text
    },
    failOnce: (tool: string) => {
      failing.add(tool)
    },
    hold: (tool?: string) => {
      if (tool === undefined) isHolding = true
      else heldTool = tool
    },
    release: () => {
      isHolding = false
      heldTool = null
      const resolve = waiting
      waiting = []
      for (const one of resolve) one()
    },
  }
}

// A /proc/<pid>/stat line whose field 22 is `start`.
const stat = (pid: number, start: string) =>
  `${pid} (claude) S 1 ${pid} ${pid} 0 -1 4194560 1 2 3 4 5 6 7 8 20 0 12 0 ${start} 999 99`

// The rest of the engine the mod calls: its own sessions file and /proc
// entries (`/proc/self` is PID), the status line and the files it writes,
// each recorded for the test to read. `sessionFiles` adds other sessions'
// files, each `{ pid, sessionId, procStart }`, with no /proc entry (dead
// sessions) unless it says `live: true`. `files` is returned so a test can
// change the disk before the session starts.
type SessionFile = { pid: number; sessionId: string; procStart: string; live?: true }

function stubEngine(on: On, env: Record<string, string> = {}, sessionFiles: SessionFile[] = []) {
  const statuses: (string | undefined)[] = []
  const written: Record<string, string> = {}
  const sessions = `${HOME}/.claude/sessions`
  const files: Record<string, string> = {
    [`/proc/${PID}/stat`]: stat(PID, '216666348'),
    '/proc/self/stat': stat(PID, '216666348'),
  }
  for (const { live, ...session } of [
    ...sessionFiles,
    { pid: PID, sessionId: 'session-1', procStart: '216666348' } as SessionFile,
  ]) {
    files[`${sessions}/${session.pid}.json`] = JSON.stringify(session)
    if (live) files[`/proc/${session.pid}/stat`] = stat(session.pid, session.procStart)
  }
  mock.env(on, { HOME, ...FLEET_ENV, ...env })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('tool.register', () => ({ value: { tool: 'mcp__burl__bind_todo' } }))
  on('command.register', () => ({ value: { command: 'burl-work' } }))
  // A spec sets `session.id` to stand for a /clear, which starts a new id.
  const session = { id: 'session-1' }
  on('session.id', () => ({ value: session.id }))
  const logs: { text: string; to: string }[] = []
  on('ui.log', (_, e) => {
    logs.push({ text: e.text, to: e.to })
    return { value: undefined }
  })
  on('session.model', () => ({ value: 'claude-opus-5-5' }))
  // Every directory the mod lists, so a spec can say what it never read.
  const listed: string[] = []
  on('fs.list', (_, e) => ({
    value: (listed.push(e.path), Object.keys(files))
      .filter(path => path.startsWith(`${e.path}/`))
      .map(path => ({ name: path.slice(e.path.length + 1), kind: 'file', size: 1, mtimeMs: 0, isLink: false })),
  }))
  // A spec sets `hold.ownEntry` to keep reads of this seat's own sessions
  // entry waiting, so that two lookups can be in flight at once.
  const hold: { ownEntry: Promise<void> | null } = { ownEntry: null }
  on('fs.read', async (_, e) => {
    if (hold.ownEntry !== null && e.path === `${sessions}/${PID}.json`) await hold.ownEntry
    const text = files[e.path]
    if (text !== undefined) return { value: text }
    throw new Error(`ENOENT ${e.path}`)
  })
  on('fs.write', (_, e) => {
    written[e.path] = e.text
    return { value: undefined }
  })
  // The mod's open panes, as $.ui.panes lists them: `/burl-work` opens one,
  // and a test closes it by hand by emptying the list. An opened pane is
  // listed unplaced until `place`, which a test calls after the command
  // returns: live, a read inside `/burl-work`'s own hook found its pane
  // not yet placed (lane-mod-s3, 2026-10-30, 110x31).
  const panes: { id: string; title: string; isShown: boolean; isFocused: boolean; isPlaced: boolean }[] = []
  const opened: Record<string, unknown>[] = []
  // A spec sets `open.isRefused` for an engine whose ui.open hook refuses,
  // and `open.waits` to the reason an unasked open waits undrawn.
  const open: { isRefused: boolean; waits: string | null } = { isRefused: false, waits: null }
  on('ui.open', (_, e) => {
    if (open.isRefused) throw new Error('refused')
    opened.push({ ...e })
    if (!panes.some(pane => pane.id === e.id)) {
      panes.push({ id: e.id, title: e.title ?? e.id, isShown: true, isFocused: false, isPlaced: false })
    }
    return { value: open.waits === null ? { isPlaced: true } : { isPlaced: false, reason: open.waits } }
  })
  on('ui.panes', () => ({ value: panes.map(pane => ({ ...pane })) }))
  // The engine's own band, drawn when the mod passes.
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)

    return <Text>engine</Text>
  })
  on('ui.status', (_, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })

  return { statuses, written, files, listed, panes, opened, open, session, logs, hold, place: () => panes.forEach(pane => (pane.isPlaced = true)), last: () => statuses.at(-1) }
}

const SCRATCH: Record<number, Note> = {
  50: {
    title: 'TODO lane-scratch (2026-10-29)',
    format: 'todotxt',
    open: 2,
    done: 1,
    worktree: '~/repos/burl-lane-scratch',
    next: '(B) Scratch line two +lane-scratch',
    slice: 'SLICE S9 -- a scratch slice',
  },
  836: { title: 'PLAN -- a burl mod', format: 'markdown', open: 0, done: 0 },
}

async function started(on: On) {
  const clock = mock.clock(on, { now: START })
  const notes = structuredClone(SCRATCH)
  const burl = stubBurl(on, notes)
  const engine = stubEngine(on)

  return { clock, burl, engine, notes }
}

// The clock is fake, so this test's time is the CPU it takes to boot the
// engine and load the mod, and it pays the file's cold load as the first
// test. That cost cannot be faked, so it gets 60 s instead of the kit's 5.
// The timeout belongs to whichever test is first in the file: a test added
// above this one takes the cold load, and needs the timeout moved to it.
// Measured 2026-10-30 on claude 2.1.312: 317 ms at load 11 on 14 cores,
// where the same test run warm took 169 ms; 11550-27631 ms pinned to one
// core beside 15 busy loops, where 5 s failed it. 60 s is twice the slowest.
test('bind_todo binds a todotxt note and the status line reads its count', { timeoutMs: 60_000 }, async ($, on) => {
  const { engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const bound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

  expect(bound.deny).toBeUndefined()
  expect(String(bound.result)).toContain('Bound to note 50')
  expect(engine.last()).toBe('lane-scratch 1/3 0s')
  const seat = JSON.parse(engine.written[`${HOME}/.claude/burl-mod/seats/${PID}.json`] ?? 'null')
  expect(seat).toMatchObject({
    pid: PID,
    procStart: '216666348',
    sessionId: 'session-1',
    model: 'claude-opus-5-5',
    binding: { noteId: 50, lane: 'lane-scratch' },
    worktree: '~/repos/burl-lane-scratch',
  })
})

test('bind_todo answers its own permission check with allow', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const verdict = await $.tool.check({ tool: 'mcp__burl__bind_todo', input: { note: 50 } })

  expect(verdict.decision).toBe('allow')
})

test('bind_todo 999999 says there is no such note and binds nothing', async ($, on) => {
  const { engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 999999 })

  expect(refused.deny).toBe('Note 999999 is not a todo note this seat can bind; nothing is bound.')
  expect(engine.statuses.filter(text => text !== undefined)).toEqual([])
})

// The bind runs without a prompt on an id the model picks, so it must not
// be a way to read a note: a refusal names neither the note's title, its
// format nor burl's own error text.
test('bind_todo 836 refuses a markdown note without saying what it is', async ($, on) => {
  const { engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 836 })

  expect(refused.deny).toBe('Note 836 is not a todo note this seat can bind; nothing is bound.')
  expect(engine.statuses.filter(text => text !== undefined)).toEqual([])
})

test('bind_todo on a missing note does not pass on what burl said', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 999999 })

  expect(refused.deny).not.toContain('No note with id')
})

test('a subagent cannot bind: its check is denied, and so is its call', async ($, on) => {
  const { engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const verdict = await $.tool.check({ tool: 'mcp__burl__bind_todo', input: { note: 50 }, agentId: 'a1' } as never)
  const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50, agentId: 'a1' } as never)

  expect((verdict as { decision?: string }).decision).toBe('deny')
  expect(refused.deny).toContain('a subagent cannot call it')
  expect(engine.statuses.filter(text => text !== undefined)).toEqual([])
})

test("a model-origin read of burl_tree or burl_task_list is not the mod's to allow", async ($, on) => {
  on('tool.check', () => ({ decision: 'ask' }))
  for (const tool of ['mcp__burl-burl__burl_tree', 'mcp__burl-burl__burl_task_list']) {
    const verdict = await $.tool.check({ tool, input: { id: 1 } } as never)
    expect((verdict as { decision?: string }).decision).toBe('ask')
  }
})

test('bind_todo off unbinds and clears the status line', async ($, on) => {
  const { engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

  const unbound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 'off' })

  expect(String(unbound.result)).toContain('Unbound')
  expect(engine.last()).toBeUndefined()
})

// The end of a main-loop turn, as the engine raises it; the mod reads the
// count there. `within`, when given, is the HookWindow the dispatch is
// raised through.
async function endTurn(
  $: Parameters<TestBody>[0],
  clock: ReturnType<typeof mock.clock>,
  within: HookWindow['within'] = dispatch => dispatch(),
) {
  const ended = within(() => $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't' } as never))
  // The hook waits at most 3 s on the mock clock for its read.
  await clock.advance(3_000)
  await ended
}

test('one read in flight: a held read is never joined by another, and the next one follows its answer', async ($, on) => {
  const { clock, burl, engine, notes } = await started(on)
  on('turn.complete', () => ({ text: '' }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const afterBind = burl.sent.length

  burl.hold()
  await endTurn($, clock)
  expect(burl.sent.length).toBe(afterBind + 1)

  // A tick, a second turn's end and a bind while the stub holds the first
  // read: none of them sends.
  await clock.advance(10_000)
  await endTurn($, clock)
  const busy = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  expect(busy.deny).toContain('still answering')
  expect(burl.sent.length).toBe(afterBind + 1)
  expect(engine.last()).toBe(`lane-scratch 1/3 stale since ${formatClock(START)}`)

  // Liveness control: the stub answers, and the next turn's end sends
  // exactly one more read and the age starts again from that answer.
  notes[50] = { ...notes[50]!, open: 1, done: 2 }
  burl.release()
  await clock.settle()
  await endTurn($, clock)
  expect(burl.sent.length).toBe(afterBind + 2)
  expect(engine.last()).toBe('lane-scratch 2/3 0s')
})

test('the timer never reads, and the age grows on its ticks while the seat is idle', async ($, on) => {
  const { clock, burl, engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const afterBind = burl.sent.length

  await clock.advance(10_000)
  await clock.advance(10_000)
  await clock.advance(10_000)
  await clock.advance(30_000)

  expect(burl.sent.length).toBe(afterBind)
  expect(engine.last()).toBe('lane-scratch 1/3 1m')
})

test('a read that fails keeps the count and marks it stale since the last good read', async ($, on) => {
  const { clock, burl, engine } = await started(on)
  on('turn.complete', () => ({ text: '' }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  await clock.advance(20_000)

  // What the engine answers a read it refused: measured in a seat that
  // asks before tools, for a read started outside the mod's hooks.
  burl.refuse("Claude requested permissions to use mcp__burl-burl__burl_task_list, but you haven't granted it yet.")
  await endTurn($, clock)

  expect(engine.last()).toBe(`lane-scratch 1/3 stale since ${formatClock(START)}`)
})

test('bind_todo says the server was not reached, rather than that the note is missing', async ($, on) => {
  mock.clock(on, { now: START })
  stubEngine(on)
  on('mcp.call', () => {
    throw new Error('no connected MCP tool "burl_tree" on a server named "burl-burl"')
  })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 853 })

  // Plan 2270 SEAT-BIND: the fix first, said once, and no blind "try again".
  expect(refused.deny).toBe(
    'The burl MCP server is not connected in this session: reconnect it with /mcp, then retry. /mcp lists it as burl-burl. Nothing is bound.',
  )
  expect(refused.deny).not.toContain('There is no note')
})

test('BURL_MOD_SEATS_DIR moves the seat file, and nothing is written where the board reads', async ($, on) => {
  mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on, { BURL_MOD_SEATS_DIR: '/tmp/seats' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(Object.keys(engine.written)).toEqual([`/tmp/seats/${PID}.json`])
})

test('a bind whose read is held past 5 s is refused, and its late answer binds nothing', async ($, on) => {
  const { clock, burl, engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  burl.hold()
  const pending = $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  await clock.advance(5_000)
  const refused = await pending
  burl.release()
  await clock.settle()

  expect(refused.deny).toContain('did not answer within 5 s')
  expect(engine.statuses.filter(text => text !== undefined)).toEqual([])
})

test('an answer that arrives after a later bind_todo off is dropped', async ($, on) => {
  const { clock, burl, engine } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  burl.hold()
  const pending = $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  await clock.settle()
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 'off' })
  burl.release()
  const replaced = await pending

  expect(replaced.deny).toContain('A later bind_todo call replaced this one')
  expect(engine.last()).toBeUndefined()
})

test('a bind that finds a read held over 30 s says to reload the mod', async ($, on) => {
  const { clock, burl } = await started(on)
  on('turn.complete', () => ({ text: '' }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

  burl.hold()
  await endTurn($, clock)
  await clock.advance(30_000)
  const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

  expect(refused.deny).toBe(
    `An earlier call has not returned since ${formatClock(START)}; reload the mod. Nothing is bound.`,
  )
})

test("the seat file is written for the live pid, not a dead session's file with the same id", async ($, on) => {
  mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on, {}, [{ pid: 1111, sessionId: 'session-1', procStart: '1' }])
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(Object.keys(engine.written)).toEqual([`${HOME}/.claude/burl-mod/seats/${PID}.json`])
})

// BUG SEATRESUME (plan 836): `claude --resume <id>` keeps the id, so a
// second live process can carry this seat's session id. Its entry is
// listed first here, the order in which a search by id would take it.
test('a seat resumed on an id another live process holds publishes under its own pid only', async ($, on) => {
  mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on, {}, [{ pid: 1111, sessionId: 'session-1', procStart: '1', live: true }])
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(Object.keys(engine.written)).toEqual([`${HOME}/.claude/burl-mod/seats/${PID}.json`])
  const seat = JSON.parse(engine.written[`${HOME}/.claude/burl-mod/seats/${PID}.json`] ?? 'null')
  expect(seat).toMatchObject({ pid: PID, procStart: '216666348', sessionId: 'session-1', binding: null })
})

test('a seat whose own sessions entry names another session publishes nothing', async ($, on) => {
  mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on)
  engine.files[`${HOME}/.claude/sessions/${PID}.json`] = JSON.stringify({
    pid: PID,
    sessionId: 'session-other',
    procStart: '216666348',
  })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(engine.written).toEqual({})
})

// A sessions file left by a dead claude whose pid this one reused can carry
// this session's id (a resume keeps it) with the dead process's start time.
test('a seat whose own sessions entry has another start time publishes nothing', async ($, on) => {
  mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on)
  engine.files[`${HOME}/.claude/sessions/${PID}.json`] = JSON.stringify({
    pid: PID,
    sessionId: 'session-1',
    procStart: '1',
  })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(engine.written).toEqual({})
})

test('a seat that could not publish at start publishes on the tick after its sessions entry names it', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on)
  const own = `${HOME}/.claude/sessions/${PID}.json`
  engine.files[own] = JSON.stringify({ pid: PID, sessionId: 'session-other', procStart: '216666348' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  expect(engine.written).toEqual({})

  engine.files[own] = JSON.stringify({ pid: PID, sessionId: 'session-1', procStart: '216666348' })
  await clock.advance(10_000)

  expect(Object.keys(engine.written)).toEqual([`${HOME}/.claude/burl-mod/seats/${PID}.json`])
})

// A seat that loads the mod and never finds its own sessions entry says so
// once, in its transcript, after 30 s of failed lookups (plan 836).
const NOT_PUBLISHING = 'this seat is not publishing to the fleet board'

test('a seat that never finds its sessions entry says so once, after 30 s, naming the missing file', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on)
  delete engine.files[`${HOME}/.claude/sessions/${PID}.json`]
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  await clock.advance(20_000)
  expect(engine.logs).toEqual([])

  await clock.advance(10_000)
  expect(engine.logs).toEqual([
    { text: `${NOT_PUBLISHING} (no ${HOME}/.claude/sessions/${PID}.json after 30 s)`, to: 'transcript' },
  ])

  await clock.advance(60_000)
  expect(engine.logs).toHaveLength(1)
  expect(engine.written).toEqual({})
})

// `bind_todo off` publishes too. Started at 29 s, its lookup is still held
// when the 30 s tick starts another, so both fail past the wait at once
// (burl-support, D1).
test('two lookups that fail at once past 30 s say it once', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on)
  delete engine.files[`${HOME}/.claude/sessions/${PID}.json`]
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.advance(29_000)

  let release = () => {}
  engine.hold.ownEntry = new Promise<void>(resolve => (release = resolve))
  const off = $.tool.call({ tool: 'mcp__burl__bind_todo', note: 'off' })
  await clock.advance(1_000)
  engine.hold.ownEntry = null
  release()
  await off
  await clock.advance(1)

  expect(engine.logs).toHaveLength(1)
})

for (const [entry, why] of [
  [{ pid: PID, sessionId: 'session-other', procStart: '216666348' }, 'names another session'],
  [{ pid: PID, sessionId: 'session-1', procStart: '1' }, 'has another start time'],
  ['{"pid": 42', 'did not parse'],
] as const) {
  test(`a seat whose sessions entry ${why} says that, after 30 s`, async ($, on) => {
    const clock = mock.clock(on, { now: START })
    stubBurl(on, structuredClone(SCRATCH))
    const engine = stubEngine(on)
    const own = `${HOME}/.claude/sessions/${PID}.json`
    engine.files[own] = typeof entry === 'string' ? entry : JSON.stringify(entry)
    await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
    await clock.advance(30_000)

    expect(engine.logs.map(log => log.text)).toEqual([`${NOT_PUBLISHING} (${own} ${why} after 30 s)`])
  })
}

test('a seat that finds its sessions entry on a later tick never says it is not publishing', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on)
  const own = `${HOME}/.claude/sessions/${PID}.json`
  engine.files[own] = JSON.stringify({ pid: PID, sessionId: 'session-other', procStart: '216666348' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.advance(20_000)

  engine.files[own] = JSON.stringify({ pid: PID, sessionId: 'session-1', procStart: '216666348' })
  await clock.advance(60_000)

  expect(engine.logs).toEqual([])
  expect(Object.keys(engine.written)).toEqual([`${HOME}/.claude/burl-mod/seats/${PID}.json`])
})

// After a /clear the session id changes, and the entry still names the old
// one until claude rewrites it. A seat that has published once has shown
// the board it is there, so it says nothing however long that takes.
test('a seat that has published once never says it is not publishing, though later lookups fail', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  stubBurl(on, structuredClone(SCRATCH))
  const engine = stubEngine(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  expect(Object.keys(engine.written)).toEqual([`${HOME}/.claude/burl-mod/seats/${PID}.json`])

  engine.session.id = 'session-2'
  await clock.advance(60_000)

  expect(engine.logs).toEqual([])
})

// A second bind refused before it reached burl changed nothing, so the
// first, held bind still binds when its answer comes.
for (const second of [50, 'abc'] as const) {
  test(`a held bind still binds after a refused second bind_todo ${second}`, async ($, on) => {
    const { clock, burl, engine } = await started(on)
    await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

    burl.hold()
    const pending = $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
    await clock.settle()
    const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: second })
    burl.release()
    const bound = await pending

    expect(refused.deny).toBeDefined()
    expect(bound.deny).toBeUndefined()
    expect(engine.last()).toBe('lane-scratch 1/3 0s')
  })
}

// The band above the prompt (plan 836, slice S2), mounted as the terminal
// draws it. `columns` is the band's bodyColumns: the terminal's less five.
async function band($: Parameters<TestBody>[0], columns = 112, hasSurvey = false) {
  const ui = await $.ui.mount({
    plugin: 'burl',
    surface: 'terminal',
    component: 'AbovePrompt',
    props: { hasSurvey, isWorking: false, maxRows: 8, bodyColumns: columns, scroll: { offset: 0, bodyRows: 7 }, view: {} },
  })
  const rows = async () => [(await ui.find({ key: 'band-0' }))?.text, (await ui.find({ key: 'band-1' }))?.text]
  const engine = async () => (await ui.find({ type: 'Text', text: /^engine$/ })) !== undefined

  return { ui, rows, engine }
}

test('an unbound seat shows no band', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const { ui, rows, engine } = await band($)

  expect(await rows()).toEqual([undefined, undefined])
  expect(await engine()).toBe(true)
  await ui.unmount()
})

test('a bound seat shows its lane, slice, count and next line in two rows', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const { ui, rows } = await band($)

  expect(await rows()).toEqual(['lane-scratch | SLICE S9 -- a scratch slice ##.... 1/3 0s', 'next Scratch line two'])
  await ui.unmount()
})

test('a line ticked in burl changes the count and the next line by the end of the next turn', async ($, on) => {
  const { clock, notes } = await started(on)
  on('turn.complete', () => ({ text: '' }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const { ui, rows } = await band($)

  Object.assign(notes[50] ?? {}, { open: 1, done: 2, next: 'Scratch line three +lane-scratch' })
  await endTurn($, clock)

  expect(await rows()).toEqual(['lane-scratch | SLICE S9 -- a scratch slice ####.. 2/3 0s', 'next Scratch line three'])
  Object.assign(notes[50] ?? {}, { open: 0, done: 3 })
  await endTurn($, clock)

  expect((await rows())[1]).toBe('next (none)')
  await ui.unmount()
})

test('bind_todo off takes the band away', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const { ui, rows, engine } = await band($)
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 'off' })

  expect(await rows()).toEqual([undefined, undefined])
  expect(await engine()).toBe(true)
  await ui.unmount()
})

test('the band yields to a survey', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const { ui, rows, engine } = await band($, 112, true)

  expect(await rows()).toEqual([undefined, undefined])
  expect(await engine()).toBe(true)
  await ui.unmount()
})

test('the band is boxed, so its rows are cut two columns inside its width', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const { ui, rows } = await band($, 20)

  expect(await rows()).toEqual(['lane-scratch | ~ ~', 'next Scratch line~'])
  expect((await ui.find({ key: 'band-box' }))?.props).toMatchObject({ borderStyle: 'single' })
  await ui.unmount()
})

// burl-support's break pass: the slice was a third call inside the bind's
// 5 s, so a slow one failed a bind whose count had already come back.
test('a slice read held past its wait binds anyway, and the band names the slice once it comes', async ($, on) => {
  const { clock, burl } = await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  burl.hold('burl_ancestors')
  const pending = $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  await clock.advance(3_000)
  const bound = await pending
  const { ui, rows } = await band($)

  expect(bound.deny).toBeUndefined()
  expect((await rows())[0]).toBe('lane-scratch ##.... 1/3 3s')
  burl.release()
  await clock.settle()

  expect((await rows())[0]).toBe('lane-scratch | SLICE S9 -- a scratch slice ##.... 1/3 3s')
  await ui.unmount()
})

// The fill is fixed, so a run left in the theme's colour would be dark on
// dark under a light theme.
test('every run of the band has a colour of its own', async ($, on) => {
  await started(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const { ui } = await band($)
  // The band's own runs only. From Claude Code 2.1.323 the band is one row
  // per plugin, and a mount holds the test kit's stand-in for the engine's
  // own node beside burl's row: an uncoloured Text reading `engine`, the one
  // `band()`'s `engine` looks for. 2.1.312, which checks.claude-mod pins,
  // drew burl's row alone (plan 281 BANDCOLOUR).
  const texts = (await ui.findAll({ type: 'Text' })).filter(element => !/^engine$/.test(element.text ?? ''))

  expect(texts.length).toBeGreaterThan(4)
  for (const element of texts) expect(typeof element.props.color).toBe('string')
  await ui.unmount()
})

// A call started after its hook has returned is put to the person as a
// permission dialog in a seat that asks before tools (burl-support, measured
// with burl_ancestors after a slow list). So a read whose first call outlasts
// the hook's wait starts no second one; the arm where it answers in time is
// the control.
for (const isSlow of [false, true]) {
  test(`a turn-end read whose count ${isSlow ? 'outlasts' : 'answers inside'} its wait ${isSlow ? 'starts no' : 'reads the unread'} slice`, async ($, on) => {
    const { clock, burl } = await started(on)
    on('turn.complete', () => ({ text: '' }))
    const { within, late } = burl.hookWindow
    await within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true }))
    burl.failOnce('burl_ancestors')
    await within(() => $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 }))
    const before = burl.sent.length

    if (isSlow) burl.hold('burl_task_list')
    await endTurn($, clock, within)
    burl.release()
    await clock.settle()

    expect(late).toEqual([])
    expect(burl.sent.slice(before).map(call => call.tool)).toEqual(
      isSlow ? ['burl_task_list'] : ['burl_task_list', 'burl_ancestors'],
    )
  })
}

// The arms above release the held count after the whole wait, so they pin
// the deadline but not CALL_MARGIN_MS. Here the count answers at 2.8 s:
// inside the hook's 3 s, but past its last 250 ms, so the slice is left to
// the next read.
test('a turn-end count that answers at 2.8 s starts no slice read', async ($, on) => {
  const { clock, burl } = await started(on)
  on('turn.complete', () => ({ text: '' }))
  const { within, late } = burl.hookWindow
  await within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true }))
  burl.failOnce('burl_ancestors')
  await within(() => $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 }))
  const before = burl.sent.length

  burl.hold('burl_task_list')
  const ended = within(() => $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't' } as never))
  await clock.advance(2_800)
  burl.release()
  await clock.settle()
  await clock.advance(200)
  await ended
  await clock.settle()

  expect(late).toEqual([])
  expect(burl.sent.slice(before).map(call => call.tool)).toEqual(['burl_task_list'])
})

// The slice read a turn's end starts holds the gate until it answers, as the
// count does, so a held one is never joined by the next turn's read. The
// answer is the liveness control: the turn after it reads again.
test('a turn-end slice read that is held keeps the next turn from reading', async ($, on) => {
  const { clock, burl } = await started(on)
  on('turn.complete', () => ({ text: '' }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  burl.failOnce('burl_ancestors')
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  const before = burl.sent.length
  const tools = () => burl.sent.slice(before).map(call => call.tool)

  burl.hold('burl_ancestors')
  await endTurn($, clock)
  await endTurn($, clock)
  expect(tools()).toEqual(['burl_task_list', 'burl_ancestors'])

  burl.release()
  await clock.settle()
  await endTurn($, clock)
  expect(tools()).toEqual(['burl_task_list', 'burl_ancestors', 'burl_task_list'])
})

test('a bind whose first read outlasts its wait starts no second read', async ($, on) => {
  const { clock, burl } = await started(on)
  const { within, late } = burl.hookWindow
  await within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true }))
  burl.hold('burl_tree')
  const pending = within(() => $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 }))
  await clock.advance(5_000)

  expect((await pending).deny).toContain('did not answer within 5 s')
  burl.release()
  await clock.settle()

  expect(late).toEqual([])
  expect(burl.sent.map(call => call.tool)).toEqual(['burl_tree'])
})

// The work pane (plan 836, slice S3). Note 60 holds the lines of note 831 as
// seat-default.svg draws them (REVIEW 841), tags and pairs already dropped;
// note 61 is a bound TODO with no lines, as seat-empty.svg draws it.
const LINES_831 = [
  { done: true, text: "Read the image-scale row, its keyboard verbs, the step constant and settings.cr's comment; read raygui's GuiSpinner and GuiValueBox for editMode false" },
  { done: true, text: 'Measure on a real display at ac839e92: spinner up and down, the keyboard verbs, from 50 and from 55; a click and typing in the value box' },
  { done: true, text: "One stepping function per the ruling (snap to the next 10 in the arrow's direction), used by the spinner and the verbs; spec on it" },
  { done: false, text: "Correct settings.cr's comment; real-display pass green; gates incl. burl-gl-primitives; full check; one commit with the #467 trailer; sha to burl-fb" },
  { done: false, text: 'burl-p5-467 (2026-10-29, for burl-35): rebase onto 53b9474e; lint, format, arch gates; predict movers + just goldens; real-display pass incl. no-input control; mutation red; full check via slot; squash; sha+tree+exit line to burl-35' },
  { done: false, text: 'Combined run, fold this note, handoff' },
]
const SLICE_467 = 'BUG 467 -- the image-scale spinner and its keyboard verbs step by the same 10'
const PANE_NOTES: Record<number, Note> = {
  60: { title: 'TODO lane-467 (2026-10-18)', format: 'todotxt', open: 0, done: 0, slice: SLICE_467, lines: LINES_831 },
  61: { title: 'TODO lane-467 (2026-10-29)', format: 'todotxt', open: 0, done: 0, slice: SLICE_467, lines: [] },
}

// `/burl-work` as the person types it, and the engine placing its pane.
async function openWork($: Parameters<TestBody>[0], engine: { place: () => void }) {
  await $.command.run({ command: 'burl-work', args: '' } as never)
  engine.place()
}

// A session named burl-p5-467 in zellij pane 5, as the frames' seat is.
async function paneSeat(on: On, env: Record<string, string> = {}) {
  const clock = mock.clock(on, { now: START })
  const burl = stubBurl(on, { ...structuredClone(SCRATCH), ...structuredClone(PANE_NOTES) })
  const engine = stubEngine(on, { ZELLIJ_PANE_ID: '5', ...env })
  on('turn.complete', () => ({ text: '' }))
  const own = `${HOME}/.claude/sessions/${PID}.json`
  engine.files[own] = JSON.stringify({ ...JSON.parse(engine.files[own] ?? '{}'), name: 'burl-p5-467' })

  return { clock, burl, engine }
}

// The pane mounted as a dock `columns` cells wide, and its rows' text.
async function workPane($: Parameters<TestBody>[0], columns: number) {
  const ui = await $.ui.mount({
    plugin: 'burl',
    surface: 'terminal',
    component: 'Pane',
    requestId: 'burl-work',
    props: { isFocused: false, bodyColumns: columns, placement: 'dock', scroll: { offset: 0, bodyRows: 24 }, view: {} },
  } as never)
  const rows: string[] = []
  for (let row = 0; ; ++row) {
    const found = await ui.find({ key: `work-${row}` })
    if (found === undefined) break
    rows.push(found.text === ' ' ? '' : found.text)
  }
  await ui.unmount()

  return rows
}

const RULE_50 = '-'.repeat(50)

// The bind opens the pane (Paul, 2026-11-05: "Mod opens it on bind"); the
// start of a session still opens none.
test('the start of a session opens no pane, and a bind opens the work pane once', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await endTurn($, clock)
  expect(engine.opened).toEqual([])

  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  await clock.advance(10_000)
  await endTurn($, clock)

  expect(engine.opened).toEqual([{ id: 'burl-work', title: 'burl work', backgroundColor: '#252526' }])
})

test('a bind leaves a pane the person already opened as it is', async ($, on) => {
  const { engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await openWork($, engine)

  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })

  expect(engine.opened.length).toBe(1)
})

// A close by the person takes the pane off the engine's list, which is the
// only record the mod reads; the stub's empty list stands for it.
test('a pane closed by hand stays closed through ticks, turns and a rebind, and a new bind opens it', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  engine.place()
  engine.panes.length = 0

  await clock.advance(10_000)
  await clock.advance(10_000)
  await endTurn($, clock)
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  expect(engine.opened.length).toBe(1)

  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 61 })
  expect(engine.opened.length).toBe(2)
})

test('a bind stands when the open is refused', async ($, on) => {
  const { engine } = await paneSeat(on)
  engine.open.isRefused = true
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const bound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })

  expect(String(bound.result)).toContain('Bound to note 60')
  expect(engine.last()).toMatch(/^lane-467 3\/6/)
})

// Live, after a close by hand, at 117 columns (2026-11-05, Claude Code
// 2.1.312); the reason is the engine's own words.
const WAITS = 'unasked below 144 columns (117 now): placed when the person opens it, or when the terminal is widened to 144 columns'

test('a bind whose pane waits undrawn says why and how to show it, and one drawn says nothing', async ($, on) => {
  const { engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const drawn = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  engine.panes.length = 0
  engine.open.waits = WAITS

  const waiting = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 61 })

  expect(String(drawn.result)).not.toContain('work pane')
  expect(String(waiting.result)).toEndWith(`no worktree. The work pane waits (${WAITS}); type /burl-work to show it.`)
})

test('bind_todo off opens nothing, and neither does a subagent bind', async ($, on) => {
  const { engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 'off' })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60, agentId: 'a1' } as never)

  expect(engine.opened).toEqual([])
})

test('a bound pane reads as seat-default.svg in a dock 50 cells wide', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  await openWork($, engine)
  await clock.advance(2_000)

  expect(await workPane($, 50)).toEqual([
    'burl-p5-467 | lane-467 | pane 5',
    '',
    'BUG 467 -- the image-scale spinner and its',
    'keyboard verbs step by the same 10',
    'plan 836 | note 847',
    RULE_50,
    'TODO lane-467 (2026-10-18)          ###... 3/6 2s',
    'x Read the image-scale row, its keyboard verbs,~',
    'x Measure on a real display at ac839e92: spinner~',
    'x One stepping function per the ruling (snap to~',
    "o Correct settings.cr's comment; real-display pass",
    '  green; gates incl. burl-gl-primitives; full',
    '  check; one commit with the #467 trailer; sha to~',
    'o burl-p5-467 (2026-10-29, for burl-35): rebase',
    '  onto 53b9474e; lint, format, arch gates; predict',
    '  movers + just goldens; real-display pass incl.~',
    'o Combined run, fold this note, handoff',
    RULE_50,
    'counts re-read after each turn; age is since read',
  ])
})

test('a pane bound to a TODO with no lines reads as seat-empty.svg', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 61 })
  await openWork($, engine)
  await clock.advance(2_000)

  expect(await workPane($, 50)).toEqual([
    'burl-p5-467 | lane-467 | pane 5',
    '',
    'BUG 467 -- the image-scale spinner and its',
    'keyboard verbs step by the same 10',
    'plan 836 | note 847',
    RULE_50,
    'TODO lane-467 (2026-10-29)          ...... 0/0 2s',
    '',
    'No lines yet. The coordinator writes the',
    "slice's steps here at dispatch.",
    RULE_50,
    'counts re-read after each turn; age is since read',
  ])
})

test('an unbound pane reads as seat-notodo.svg', async ($, on) => {
  const { engine } = await paneSeat(on)
  engine.files[`${HOME}/.claude/sessions/${PID}.json`] = JSON.stringify({
    pid: PID,
    sessionId: 'session-1',
    procStart: '216666348',
    name: 'burl-p0-support',
  })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await openWork($, engine)

  expect((await workPane($, 50)).slice(0, 4)).toEqual([
    'burl-p0-support | pane 5',
    '',
    'No todo note is bound to this session.',
    '',
  ])
})

test('the pane reads every line while it is up, and one line again once it is closed by hand', async ($, on) => {
  const { clock, burl, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  const lists = () => burl.sent.filter(call => call.tool === 'burl_task_list').map(call => call.args)

  await endTurn($, clock)
  expect(lists().at(-1)).toEqual({ note_id: 60, limit: 1 })
  await openWork($, engine)
  expect(lists().at(-1)).toEqual({ note_id: 60, include_done: true, limit: 2000 })
  await endTurn($, clock)
  expect(lists().at(-1)).toEqual({ note_id: 60, include_done: true, limit: 2000 })

  engine.panes.length = 0
  await endTurn($, clock)
  expect(lists().at(-1)).toEqual({ note_id: 60, limit: 1 })
})

test('the band gives way while the pane is up, and closing it by hand brings the band back', async ($, on) => {
  const { engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  const shown = async () => (await (await band($)).rows())[0]

  expect(await shown()).toMatch(/^lane-467 \| BUG 467/)
  await openWork($, engine)
  expect(await shown()).toBeUndefined()

  engine.panes.length = 0
  expect(await shown()).toMatch(/^lane-467 \| BUG 467/)
})

// Live at 110x31, a seat that bound, ended a turn with the pane closed and
// then typed /burl-work showed "reading" until its next turn ended: the
// read inside the command's own hook found the pane not yet placed, and
// read one line (lane-mod-s3, 2026-10-30).
test('/burl-work opened after a turn shows every line at once, without waiting for the next turn', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  await endTurn($, clock)
  await openWork($, engine)

  const rows = await workPane($, 50)
  expect(rows.filter(row => /^[xo] /.test(row)).length).toBe(6)
})

// burl-support's break pass: a /rename reaches the open pane's header on the
// next tick, which reads the session's name while the pane is up.
test('a session renamed while the pane is up shows its new name by the next tick', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  await openWork($, engine)
  const own = `${HOME}/.claude/sessions/${PID}.json`
  engine.files[own] = JSON.stringify({ ...JSON.parse(engine.files[own] ?? '{}'), name: 'burl-renamed' })

  expect((await workPane($, 50))[0]).toBe('burl-p5-467 | lane-467 | pane 5')
  await clock.advance(10_000)
  await clock.settle()
  expect((await workPane($, 50))[0]).toBe('burl-renamed | lane-467 | pane 5')
})

// S5's AC in the seat, on a fake disk: a check from the bound worktree shows
// as the pane's amber row within one 5 s read, and goes within one read of
// its lines being emptied. The pane before the check is the control.
test('the pane shows this seat\'s own check as an amber row, and clears it when the check ends', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60, worktree: '~/repos/burl-lane-467' })
  await openWork($, engine)
  await clock.advance(2_000)
  expect((await workPane($, 50))[1]).toBe('')

  const lane = `${HOME}/repos/burl-lane-467`
  const at = `${new Date(START + 2_000).toISOString().slice(0, 19)}+00:00`
  engine.files[`${HOME}/.claude/burl-slots/check`] = `check 9100 in ${lane} at ${at}: just check\n`
  engine.files[`${HOME}/.claude/burl-slots/slot4`] = `9100 check in ${lane} at ${at}: just check\n`
  engine.files['/proc/9100/cmdline'] = `bash\0${HOME}/.claude/burl-buildslot.sh\0just\0check\0`
  await clock.advance(5_000)
  expect((await workPane($, 50))[1]).toMatch(/^> full check \| slot4 \| 0:0\d \| just check$/)

  engine.files[`${HOME}/.claude/burl-slots/check`] = ''
  engine.files[`${HOME}/.claude/burl-slots/slot4`] = ''
  await clock.advance(5_000)
  expect((await workPane($, 50))[1]).toBe('')
})

// The seat's 5 s slot read runs only while its work pane is up, the one
// place that shows its result (Paul, 2026-10-30: "/burl-work pane only").
// Bound, with the pane never opened and this seat's check running, it lists
// nothing. The open pane, in the test above, is the control.
test('the slot read stays idle while the work pane is closed', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60, worktree: '~/repos/burl-lane-467' })
  const lane = `${HOME}/repos/burl-lane-467`
  engine.files[`${HOME}/.claude/burl-slots/check`] = `check 9100 in ${lane} at 1970-01-01T00:00:00+00:00: just check\n`
  engine.files['/proc/9100/cmdline'] = `bash\0${HOME}/.claude/burl-buildslot.sh\0`
  await clock.advance(15_000)

  expect(engine.listed.filter(path => path.endsWith('/burl-slots'))).toEqual([])
})

// Every hook that reads burl starts its reads before it returns: a read sent
// after its hook has returned is put to the person as a permission dialog in
// a seat that asks before tools (hook-window.ts). One arm per hook. Each arm
// also checks that its hook did read, so an arm cannot pass by reading
// nothing. A session start reads only for a seat already bound, as one is
// after a reload. An arm passes `within` its dispatch and nothing else: a
// clock advanced inside the window holds it open after the hook returns,
// and a late read sent then reads as inside.
const READERS: {
  hook: string
  reads: string[]
  run: ($: Parameters<TestBody>[0], within: HookWindow['within']) => Promise<unknown>
}[] = [
  {
    hook: 'session.start',
    reads: ['burl_task_list'],
    run: ($, within) => within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })),
  },
  {
    hook: 'bind_todo',
    reads: ['burl_tree', 'burl_task_list', 'burl_ancestors'],
    run: async ($, within) => {
      await within(() => $.tool.call({ tool: 'mcp__burl__bind_todo', note: 'off' }))
      await within(() => $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 }))
    },
  },
  {
    hook: 'burl_task_complete',
    reads: ['burl_task_list'],
    run: ($, within) => within(() => $.tool.call({ tool: 'mcp__burl-burl__burl_task_complete', note_id: 50, line: 0 } as never)),
  },
  {
    hook: 'burl_task_edit',
    reads: ['burl_task_list'],
    run: ($, within) => within(() => $.tool.call({ tool: 'mcp__burl-burl__burl_task_edit', note_id: 50, line: 0, text: 'An edit' } as never)),
  },
  {
    hook: 'turn.complete',
    reads: ['burl_task_list'],
    run: ($, within) => within(() => $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't' } as never)),
  },
  {
    hook: '/burl-work',
    reads: ['burl_task_list'],
    run: ($, within) => within(() => $.command.run({ command: 'burl-work', args: '' } as never)),
  },
]

for (const { hook, reads, run } of READERS) {
  test(`${hook} sends every read before its hook returns`, async ($, on) => {
    const { clock, burl } = await paneSeat(on)
    for (const tool of ['mcp__burl-burl__burl_task_complete', 'mcp__burl-burl__burl_task_edit']) {
      on('tool.call', { tool }, () => ({ result: 'ok' }) as never)
    }
    const { within, late } = burl.hookWindow
    await within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true }))
    await within(() => $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 }))
    await clock.settle()
    const before = burl.sent.length

    await run($, within)
    await clock.settle()

    expect(burl.sent.slice(before).map(call => call.tool)).toEqual(reads)
    expect(late).toEqual([])
  })
}

// BURL_MOD_SLOTS_DIR moves the folder the seat reads its own check from, as
// it moves the board's (REVIEW 1166 item 5).
test("BURL_MOD_SLOTS_DIR moves the folder the pane reads this seat's own check from", async ($, on) => {
  const { clock, engine } = await paneSeat(on, { BURL_MOD_SLOTS_DIR: '/srv/slots' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60, worktree: '~/repos/burl-lane-467' })
  await openWork($, engine)
  const lane = `${HOME}/repos/burl-lane-467`
  const at = `${new Date(START).toISOString().slice(0, 19)}+00:00`
  engine.files['/srv/slots/check'] = `check 9100 in ${lane} at ${at}: just check\n`
  engine.files['/srv/slots/slot4'] = `9100 check in ${lane} at ${at}: just check\n`
  engine.files['/proc/9100/cmdline'] = `bash\0${HOME}/.claude/burl-buildslot.sh\0just\0check\0`
  await clock.advance(5_000)

  expect((await workPane($, 50))[1]).toMatch(/^> full check \| slot4 \| /)
})

// The launcher's hand-off as /proc shows it to the mod: this claude process's
// thread 100 has one child, the launcher, carrying the two variables.
function handOff(files: Record<string, string>, state: string, notebook: string) {
  files['/proc/self/task/100'] = ''
  files['/proc/self/task/100/children'] = '7002 '
  files['/proc/7002/environ'] = `PATH=/usr/bin\0BURL_MOD_NOTEBOOK_STATE=${state}\0BURL_MOD_NOTEBOOK=${notebook}\0`
}

// REVIEW 1166 item 2: a stranger's status line ends with the file's name,
// and /burl-work names its path under the header.
test('a bound session served a notebook names it on the status line and in /burl-work', async ($, on) => {
  const { clock, engine } = await paneSeat(on, { BURL_MCP_SERVER: '', BURL_OWNER: '' })
  handOff(engine.files, 'served', `${HOME}/code/acme-app/project.burl`)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  await openWork($, engine)
  await clock.advance(2_000)

  expect(engine.last()).toMatch(/ \| project\.burl$/)
  expect((await workPane($, 50))[1]).toBe('notebook ~/code/acme-app/project.burl')
})

// The fleet's control: a seat with BURL_MCP_SERVER set is handed "aside", and
// its status line and pane are today's, with no notebook named.
test('a fleet seat names no notebook', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  handOff(engine.files, 'aside', '')
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 60 })
  await openWork($, engine)
  await clock.advance(2_000)

  expect(engine.last()).not.toContain('burl')
  expect((await workPane($, 50)).some(row => row.startsWith('notebook '))).toBe(false)
})

// REVIEW 1166 item 3: with no notebook served, the status line says why even
// with nothing bound, and the unbound /burl-work says what to do. The status line
// is redrawn at each 10 s tick, so the first one says it.
test('an unbound session served no notebook says why on the status line and in /burl-work', async ($, on) => {
  const { clock, engine } = await paneSeat(on, { BURL_MCP_SERVER: '', BURL_OWNER: '' })
  handOff(engine.files, 'none', `${HOME}/code/acme-app/project.burl`)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.command.run({ command: 'burl-work', args: '' } as never)
  engine.place()
  await clock.advance(10_000)

  expect(engine.last()).toBe('no notebook found; create one with: burl-backend create project.burl')
  const rows = await workPane($, 51)
  expect(rows.slice(2, 4)).toEqual(['No notebook found from ~/code/acme-app.', ''])
  expect(rows).toContain('  burl-backend create project.burl')
})

test('an unbound fleet seat keeps a blank status line', async ($, on) => {
  const { clock, engine } = await paneSeat(on)
  handOff(engine.files, 'aside', '')
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.advance(10_000)

  expect(engine.last()).toBeUndefined()
})

// burl-coordinator's ruling on the discovery order: BURL_MCP_SERVER wins over
// BURL_NOTEBOOK, and a session given both says so once, naming both.
test('a session given both BURL_MCP_SERVER and BURL_NOTEBOOK says which it reads through, once', async ($, on) => {
  const { engine } = await paneSeat(on, { BURL_MCP_SERVER: 'burl-burl', BURL_NOTEBOOK: '~/notes/team.burl' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(engine.logs.map(log => log.text).filter(text => text.includes('BURL_NOTEBOOK'))).toEqual([
    'BURL_MCP_SERVER=burl-burl and BURL_NOTEBOOK=~/notes/team.burl are both set: reading through burl-burl, and BURL_NOTEBOOK is not used',
  ])
})

test('a session given only one of them logs nothing about either', async ($, on) => {
  const { engine } = await paneSeat(on, { BURL_MCP_SERVER: 'burl-burl' })
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  expect(engine.logs.some(log => log.text.includes('BURL_NOTEBOOK'))).toBe(false)
})

// F2 through the hooks: the status line names BURL_NOTEBOOK when the file
// that is not a notebook came from it, and the file alone when the search
// found it.
test('a file that is not a notebook is named on the status line, with BURL_NOTEBOOK when it came from there', async ($, on) => {
  const { clock, engine } = await paneSeat(on, { BURL_MCP_SERVER: '', BURL_NOTEBOOK: `${HOME}/notes.txt` })
  handOff(engine.files, 'not-a-notebook', `${HOME}/notes.txt`)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.advance(10_000)

  expect(engine.last()).toBe('BURL_NOTEBOOK names ~/notes.txt, which is not a burl notebook')
})

test('a file the search found that is not a notebook is named alone', async ($, on) => {
  const { clock, engine } = await paneSeat(on, { BURL_MCP_SERVER: '' })
  handOff(engine.files, 'not-a-notebook', `${HOME}/code/project.burl`)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.advance(10_000)

  expect(engine.last()).toBe('~/code/project.burl is not a burl notebook')
})

// A note whose every line is more than Claude Code passes to a mod was
// refused as one burl could not list (note 1357, 2026-12-30).
test('a note too long to list whole binds on a first page, and the next full read asks for that page', async ($, on) => {
  mock.clock(on, { now: START })
  const lines = Array.from({ length: 100 }, (_, at) => ({ text: `line ${at}`, done: at % 10 === 0 }))
  const burl = stubBurl(on, { 70: { title: 'TODO lane-long', format: 'todotxt', open: 0, done: 0, lines, fits: 30 } })
  stubEngine(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  const bound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 70 })

  expect(JSON.stringify(bound)).toContain('10/100 done')
  const limits = () => burl.sent.filter(call => call.tool === 'burl_task_list').map(call => call.args.limit)
  expect(limits()).toEqual([2000, 60, 25])
})
// The pane stops where the open list's page does, so a ticked line past it is
// not drawn over a gap; and a read with the pane up asks for that page at once.
test('the pane of a note too long to list whole shows its first page, with no gap', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const lines = Array.from({ length: 100 }, (_, at) => ({ text: `line ${at}`, done: at % 10 === 0 }))
  const burl = stubBurl(on, { 70: { title: 'TODO lane-long', format: 'todotxt', open: 0, done: 0, lines, fits: 30 } })
  const engine = stubEngine(on)
  on('turn.complete', () => ({ text: '' }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 70 })

  await openWork($, engine)
  const drawn = (await workPane($, 50)).join('\n')
  expect(drawn).toContain('line 27')
  expect(drawn).not.toContain('line 30')
  // Lines 0 to 27 are drawn, and the pane says how many are not.
  expect(drawn).toContain('72 more lines')

  const before = burl.sent.length
  await endTurn($, clock)
  const asked = burl.sent.slice(before).filter(call => call.tool === 'burl_task_list').map(call => call.args.limit)
  expect(asked).toEqual([25])
})
