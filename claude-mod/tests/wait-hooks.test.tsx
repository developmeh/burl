import { expect, mock, test, type TestBody } from 'claude-code/testing'
import type { On } from 'claude-code'

import { HookWindow } from './hook-window'

// A lane's waits through its hooks (plan 836, slice S7): wait_on and
// wait_off, the turn-end read that drops an answered or deleted question,
// and the fleet board's own read of them at the coordinator's turn end.

const HOME = '/home/t'
// Our fleet's launch environment: these specs are the fleet's behaviour,
// which the published mod must keep byte for byte.
const FLEET_ENV = { BURL_MCP_SERVER: 'burl-burl', BURL_OWNER: 'Paul' }
const PID = 4242
const SEATS = `${HOME}/.claude/burl-mod/seats`
const Q = (n: number) => `${String(n).padStart(2, '0')}a1aaf232787e6b8d517a3169f2932a`.slice(0, 32)
test('a link whose note is found and holds no such question is refused, by stable id or by number', async ($, on) => {
  const { engine } = await bound($, on)

  const byStableId = await waitOn($, { question: `burl://note/${SID(1135)}#${Q(9)}` })
  const byNumber = await waitOn($, { question: `burl://note/1135#${Q(9)}` })

  expect(byStableId.deny).toBe('(ERROR) Provided stable id for note is not an open answerable.')
  expect(byNumber.deny).toBe('Note 1135 has no question that link names; nothing is waiting.')
  expect(engine.seat()?.waits ?? []).toEqual([])
})

// A note's own stable id, as burl_note_read's `link` names it.
const SID = (n: number) => `${String(n).padStart(4, '0')}b1aaf232787e6b8d517a3169f2932a`.slice(0, 32)

type Question = { stable_id: string; title: string; answered: boolean; state?: string }
// `parents` puts a note under another, so a search under the parent finds the
// child first; `empty` notes exist and hold no question.
type Burl = {
  questions: Record<number, { title: string; questions: Question[] }>
  gone: Set<number>
  archived: Set<number>
  parents?: Record<number, number>
  empty?: Set<number>
}

// burl-mcp as the lane's mod sees it: note 50 is its todo note (two open
// lines, one done), and `questions` the markdown notes it can wait on. A
// note in `gone` answers as a deleted one does. `refuse` makes the calls of
// one tool (or of every tool, given none) fail the way an unreachable server
// does; `failWith` answers one tool's calls with burl's error `text`.
function stubBurl(on: On, burl: Burl) {
  const sent: { tool: string; args: Record<string, unknown> }[] = []
  const hookWindow = new HookWindow()
  let refusal: { text: string; tool: string | null } | null = null
  let failure: { text: string; tool: string } | null = null
  on('mcp.call', (_, e) => {
    sent.push({ tool: e.tool, args: e.args })
    hookWindow.arrived(e.tool)
    if (refusal !== null && (refusal.tool === null || refusal.tool === e.tool)) throw new Error(refusal.text)
    if (failure !== null && failure.tool === e.tool) {
      return { value: { content: [{ type: 'text', text: failure.text }], isError: true } }
    }
    const id = Number(e.tool === 'burl_tree' || e.tool === 'burl_ancestors' || e.tool === 'burl_note_read' ? e.args.id : e.args.note_id)
    const answer = (json: unknown) => ({ value: { content: [{ type: 'text', text: JSON.stringify(json) }], isError: false } })
    if (e.tool === 'burl_note_read') {
      if (burl.gone.has(id) || burl.questions[id] === undefined) {
        return { value: { content: [{ type: 'text', text: `No note with id ${id}` }], isError: true } }
      }
      return answer({ id, title: burl.questions[id]!.title, archived: burl.archived.has(id), body: '', next: null })
    }
    if (e.tool === 'burl_question_answers') {
      const note = burl.questions[id]
      if (burl.gone.has(id) || note === undefined) {
        return { value: { content: [{ type: 'text', text: `No note with id ${id}` }], isError: true } }
      }
      return answer({ note_id: id, title: note.title, questions: note.questions })
    }
    if (e.tool === 'burl_tree') return answer({ count: 1, notes: [{ id, title: 'TODO lane-scratch (2026-11-05)', format: 'todotxt' }] })
    if (e.tool === 'burl_ancestors' && burl.questions[id] !== undefined) {
      const path = [id]
      while (burl.parents?.[path[0]!] !== undefined) path.unshift(burl.parents[path[0]!]!)
      return answer({ notes: [{ id: 836, title: 'PLAN -- a burl mod', stable_id: SID(836) }, ...path.map(at => ({ id: at, title: burl.questions[at]!.title, stable_id: SID(at) }))] })
    }
    if (e.tool === 'burl_ancestors') return answer({ notes: [{ id: 836, title: 'PLAN -- a burl mod' }, { id, title: 'TODO lane-scratch (2026-11-05)' }] })
    // A search under one note for question headings, as the mod's lookup of
    // a note's number by its stable id asks it: the note's children first,
    // then the note, each only while it holds a question and is not archived
    // or deleted. A stable id no note has is skipped as missing, as burl does.
    if (e.tool === 'burl_search_query') {
      const sid = String((e.args.in as string[])[0]).slice(1)
      const known = [...Object.keys(burl.questions).map(Number), ...(burl.empty ?? [])]
      const root = known.find(at => SID(at) === sid)
      if (root === undefined) return answer({ notes: { count: 0, notes: [] }, skipped: [{ stable_id: sid, exclude: false, reason: 'missing' }] })
      const under = (at: number): number[] => [
        ...Object.entries(burl.parents ?? {}).filter(([, parent]) => parent === at).flatMap(([child]) => under(Number(child))),
        at,
      ]
      const hits = under(root).filter(at => burl.questions[at] !== undefined && !burl.gone.has(at) && !burl.archived.has(at))
      return answer({ notes: { count: hits.length, notes: hits.slice(0, Number(e.args.limit ?? 25)).map(at => ({ id: at })) }, skipped: [] })
    }

    return answer({ open: { count: 2, tasks: [{ text: 'Line two', line: 1 }] }, done: { count: 1, tasks: [] } })
  })

  return {
    sent,
    hookWindow,
    refuse: (text: string | null, tool: string | null = null) => {
      refusal = text === null ? null : { text, tool }
    },
    failWith: (text: string | null, tool = 'burl_question_answers') => {
      failure = text === null ? null : { text, tool }
    },
  }
}

const stat = (pid: number, start: string) =>
  `${pid} (claude) S 1 ${pid} ${pid} 0 -1 4194560 1 2 3 4 5 6 7 8 20 0 12 0 ${start} 999 99`

function stubEngine(on: On, extra: Record<string, string> = {}, env: Record<string, string> = FLEET_ENV) {
  const statuses: (string | undefined)[] = []
  const written: Record<string, string> = {}
  const files: Record<string, string> = {
    '/proc/self/stat': stat(PID, '7'),
    [`/proc/${PID}/stat`]: stat(PID, '7'),
    [`${HOME}/.claude/sessions/${PID}.json`]: JSON.stringify({ pid: PID, sessionId: 'session-1', procStart: '7', name: 'coordinator', status: 'idle', entrypoint: 'cli' }),
    ...extra,
  }
  mock.env(on, { HOME, ...env })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('tool.register', (_, e) => ({ value: { tool: `mcp__burl__${e.name}` } }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('session.id', () => ({ value: 'session-1' }))
  on('session.model', () => ({ value: 'claude-opus-5-5' }))
  on('ui.log', () => ({ value: undefined }))
  on('fs.list', (_, e) => ({
    value: Object.keys(files)
      .filter(path => path.startsWith(`${e.path}/`))
      .map(path => ({ name: path.slice(e.path.length + 1), kind: 'file', size: 1, mtimeMs: 0, isLink: false })),
  }))
  on('fs.read', (_, e) => {
    const text = written[e.path] ?? files[e.path]
    if (text !== undefined) return { value: text }
    throw new Error(`ENOENT ${e.path}`)
  })
  on('fs.write', (_, e) => {
    written[e.path] = e.text
    return { value: undefined }
  })
  on('ui.panes', () => ({ value: [] }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.status', (_, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })
  on('turn.complete', () => ({ text: '' }))

  return { statuses, written, last: () => statuses.at(-1), seat: () => JSON.parse(written[`${SEATS}/${PID}.json`] ?? 'null') }
}

const REVIEW = 'REVIEW 2026-11-04 -- notifications'

// Note 1135 holds three questions, the second already answered; note 1142
// holds one.
function questions(): Burl {
  return {
    questions: {
      1135: {
        title: REVIEW,
        questions: [
          { stable_id: Q(1), title: 'Item 9b: with tracking off, what happens?', answered: false },
          { stable_id: Q(2), title: 'Item 9: what do the bell and the view do?', answered: true },
          { stable_id: Q(3), title: 'Item 10: how is the full view opened?', answered: false },
        ],
      },
      1142: { title: 'REVIEW 2026-11-05 -- waits', questions: [{ stable_id: Q(4), title: 'Item 3: where does the list live?', answered: false }] },
    },
    gone: new Set(),
    archived: new Set(),
  }
}

async function bound($: Parameters<TestBody>[0], on: On, { bind = true, env = FLEET_ENV as Record<string, string> } = {}) {
  const clock = mock.clock(on, { now: 0 })
  const notes = questions()
  const burl = stubBurl(on, notes)
  const engine = stubEngine(on, {}, env)
  await burl.hookWindow.within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true }))
  await clock.settle()
  if (bind) await burl.hookWindow.within(() => $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 }))
  await clock.settle()

  return { clock, burl, engine, notes }
}

const waitOn = ($: Parameters<TestBody>[0], args: Record<string, unknown>) => $.tool.call({ tool: 'mcp__burl__wait_on', ...args } as never)
const waitOff = ($: Parameters<TestBody>[0], wait: string) => $.tool.call({ tool: 'mcp__burl__wait_off', wait } as never)

async function endTurn($: Parameters<TestBody>[0], clock: ReturnType<typeof mock.clock>, within: HookWindow['within']) {
  const ended = within(() => $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't' } as never))
  await clock.advance(3_000)
  await ended
  await clock.settle()
}

// The first test pays the file's cold load (bind.test.tsx says why 60 s).
test('wait_on a question binds it: the status line and the seat file say so', { timeoutMs: 60_000 }, async ($, on) => {
  const { engine } = await bound($, on)

  const answer = await waitOn($, { question: `burl://note/1135#${Q(1)}` })

  expect(answer.deny).toBeUndefined()
  expect(String(answer.result)).toBe('Waiting on Paul (1): w1 Item 9b: with tracking off, what happens?')
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (1)')
  expect(engine.seat().waits).toEqual([
    { kind: 'question', id: 'w1', noteId: 1135, stableId: Q(1), title: 'Item 9b: with tracking off, what happens?', noteTitle: REVIEW },
  ])
})

test('a whole-note link binds every question in it that is unanswered now, and only those', async ($, on) => {
  const { engine } = await bound($, on)

  await waitOn($, { question: 'burl://note/1135' })

  expect(engine.seat().waits.map((wait: { id: string; stableId: string }) => [wait.id, wait.stableId])).toEqual([
    ['w1', Q(1)],
    ['w2', Q(3)],
  ])
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (2)')
})

test('binding a question already bound adds nothing', async ($, on) => {
  const { engine } = await bound($, on)
  await waitOn($, { question: `burl://note/1135#${Q(1)}` })

  const again = await waitOn($, { question: 'burl://note/1135' })

  expect(String(again.result)).toContain('w2 Item 10')
  expect(engine.seat().waits).toHaveLength(2)
})

test('a free-text reason binds and counts', async ($, on) => {
  const { engine } = await bound($, on)

  await waitOn($, { reason: 'your Mac upload of the 2.1.313 frame-stall rig' })

  expect(engine.seat().waits).toEqual([{ kind: 'text', id: 'w1', text: 'your Mac upload of the 2.1.313 frame-stall rig' }])
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (1)')
})

// Plan 2270, SEAT-WAITS: the stable-id link, as burl_question_ask and
// burl_note_read give it, binds what the numeric link binds.
test('a question link that names its note by stable id binds it, under the note number', async ($, on) => {
  const { engine } = await bound($, on)

  const answer = await waitOn($, { question: `burl://note/${SID(1135)}#${Q(1)}` })

  expect(answer.deny).toBeUndefined()
  expect(String(answer.result)).toBe('Waiting on Paul (1): w1 Item 9b: with tracking off, what happens?')
  expect(engine.seat().waits).toEqual([
    { kind: 'question', id: 'w1', noteId: 1135, stableId: Q(1), title: 'Item 9b: with tracking off, what happens?', noteTitle: REVIEW },
  ])
})

test('a whole note named by stable id binds its open questions, and not a question of a note below it', async ($, on) => {
  const { engine, notes } = await bound($, on)
  // A note below 1142 with a question of its own, which a search under 1142
  // finds first: the number is still 1142's.
  notes.questions[1143] = { title: 'REVIEW 2026-11-06 -- below', questions: [{ stable_id: Q(5), title: 'Item 1: below', answered: false }] }
  notes.parents = { 1143: 1142 }

  await waitOn($, { question: `burl://note/${SID(1135)}` })
  await waitOn($, { question: `burl://note/${SID(1142)}` })

  expect(engine.seat().waits.map((wait: { id: string; noteId: number; stableId: string }) => [wait.id, wait.noteId, wait.stableId])).toEqual([
    ['w1', 1135, Q(1)],
    ['w2', 1135, Q(3)],
    ['w3', 1142, Q(4)],
  ])
})

test('a stable id no note has, and a note with no question, are refused, and nothing waits', async ($, on) => {
  const { engine, notes } = await bound($, on)
  notes.empty = new Set([1144])

  const missing = await waitOn($, { question: `burl://note/${SID(9999)}#${Q(1)}` })
  const empty = await waitOn($, { question: `burl://note/${SID(1144)}` })
  const answered = await waitOn($, { question: `burl://note/${SID(1135)}#${Q(2)}` })

  expect(missing.deny).toBe('(ERROR) Provided stable id for note does not exist.')
  expect(empty.deny).toBe('Provided stable id for note has no remaining open answerables; nothing is waiting.')
  expect(answered.deny).toBe('That question is answered already; nothing is waiting.')
  expect(engine.seat()?.waits ?? []).toEqual([])
  expect(engine.last()).toBe('lane-scratch 1/3 0s')
})

// Plan 2270 SEAT-BIND: with the burl MCP not connected, wait_on and
// wait_off say how to fix it first, once, and nothing changes.
test('wait_on and wait_off with the burl MCP not connected say to reconnect it with /mcp', async ($, on) => {
  const { burl, engine } = await bound($, on)
  await waitOn($, { question: `burl://note/1135#${Q(1)}` })
  burl.refuse('no connected MCP tool "burl_note_read" on a server named "burl-burl"')

  const on2 = await waitOn($, { question: `burl://note/1142#${Q(4)}` })
  const off = await waitOff($, `burl://note/${SID(1135)}`)

  expect(on2.deny).toBe(
    '(ERROR) The burl MCP server is not connected in this session: reconnect it with /mcp, then retry. /mcp lists it as burl-burl.',
  )
  expect(off.deny).toBe(
    '(ERROR) The burl MCP server is not connected in this session: reconnect it with /mcp, then retry. /mcp lists it as burl-burl.',
  )
  expect(engine.seat().waits.map((wait: { id: string }) => wait.id)).toEqual(['w1'])
})

test('a stable-id link whose line is not a heading id is refused, and burl is not asked', async ($, on) => {
  const { burl } = await bound($, on)
  const before = burl.sent.length

  const refused = await waitOn($, { question: `burl://note/${SID(1135)}#L4` })

  expect(refused.deny).toContain('names a line that is not a question\'s heading id')
  expect(burl.sent.length).toBe(before)
})

test('wait_off takes the stable-id links too: one question by its heading, a whole note by its number', async ($, on) => {
  const { engine } = await bound($, on)
  await waitOn($, { question: 'burl://note/1135' })
  await waitOn($, { question: 'burl://note/1142' })

  const one = await waitOff($, `burl://note/${SID(1135)}#${Q(1)}`)
  expect(String(one.result)).toContain('Removed 1.')
  expect(engine.seat().waits.map((wait: { id: string }) => wait.id)).toEqual(['w2', 'w3'])
  const note = await waitOff($, `burl://note/${SID(1135)}`)

  expect(String(note.result)).toBe('Removed 1. Waiting on Paul (1): w3 Item 3: where does the list live?')
})

test('wait_off "all" with nothing waiting says so, and is not refused', async ($, on) => {
  const { engine } = await bound($, on)

  const all = await waitOff($, 'all')

  expect(all.deny).toBeUndefined()
  expect(String(all.result)).toBe('Removed 0. Nothing is waiting now.')
  expect(engine.last()).toBe('lane-scratch 1/3 0s')
})

test('an answered question, a missing heading and a missing note are refused without naming the note', async ($, on) => {
  const { engine } = await bound($, on)

  const answered = await waitOn($, { question: `burl://note/1135#${Q(2)}` })
  const heading = await waitOn($, { question: `burl://note/1135#${Q(9)}` })
  const missing = await waitOn($, { question: 'burl://note/999999' })

  expect(answered.deny).toBe('That question is answered already; nothing is waiting.')
  expect(heading.deny).toBe('Note 1135 has no question that link names; nothing is waiting.')
  expect(missing.deny).toBe('(ERROR) Note 999999 does not exist.')
  expect(engine.last()).toBe('lane-scratch 1/3 0s')
})

test('a note that could not be looked up is said so, by number and by stable id', async ($, on) => {
  const { burl, engine } = await bound($, on)
  const looked = '(ERROR) The note could not be looked up. Try again.'

  burl.failWith('Busy', 'burl_question_answers')
  expect((await waitOn($, { question: `burl://note/1135#${Q(1)}` })).deny).toBe(looked)
  expect((await waitOn($, { question: `burl://note/${SID(1135)}` })).deny).toBe(looked)
  burl.failWith('Busy', 'burl_search_query')
  expect((await waitOn($, { question: `burl://note/${SID(1135)}` })).deny).toBe(looked)
  burl.failWith('Busy', 'burl_ancestors')
  expect((await waitOn($, { question: `burl://note/${SID(1135)}` })).deny).toBe(looked)
  expect((await waitOff($, `burl://note/${SID(1135)}`)).deny).toBe(looked)
  expect(engine.seat()?.waits ?? []).toEqual([])
})

test('wait_on with no todo note bound is refused', async ($, on) => {
  const { engine } = await bound($, on, { bind: false })

  const refused = await waitOn($, { reason: 'your Mac upload' })

  expect(refused.deny).toBe('Bind your todo note with bind_todo first; nothing is waiting.')
  expect(engine.statuses.filter(text => text !== undefined)).toEqual([])
})

test('wait_on given both a question and a reason, or neither, is refused', async ($, on) => {
  await bound($, on)

  for (const args of [{ question: 'burl://note/1135', reason: 'x' }, {}]) {
    expect((await waitOn($, args)).deny).toContain('one of the two')
  }
})

// Paul answers item 9b in burl. The control is the same read before he
// does: the wait stays.
test("an answered question drops at the lane's next turn end, and the seat file follows", async ($, on) => {
  const { clock, burl, engine, notes } = await bound($, on)
  await burl.hookWindow.within(() => waitOn($, { question: 'burl://note/1135' }))

  await endTurn($, clock, burl.hookWindow.within)
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (2)')

  notes.questions[1135]!.questions[0]!.answered = true
  await endTurn($, clock, burl.hookWindow.within)

  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (1)')
  expect(engine.seat().waits.map((wait: { id: string }) => wait.id)).toEqual(['w2'])
  expect(burl.hookWindow.late).toEqual([])
})

// Plan 1303, slice 4: burl_question_answers says `state: "stale"` for a
// question closed without an answer, and `answered` stays false. A wait on
// it ends as an answered one's does.
test("a question closed as stale drops at the lane's next turn end, as an answered one does", async ($, on) => {
  const { clock, burl, engine, notes } = await bound($, on)
  await burl.hookWindow.within(() => waitOn($, { question: 'burl://note/1135' }))

  await endTurn($, clock, burl.hookWindow.within)
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (2)')

  notes.questions[1135]!.questions[0]!.state = 'stale'
  await endTurn($, clock, burl.hookWindow.within)

  expect(notes.questions[1135]!.questions[0]!.answered).toBe(false)
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (1)')
  expect(engine.seat().waits.map((wait: { id: string }) => wait.id)).toEqual(['w2'])
})

test('wait_on refuses a question closed as stale, and a note whose questions are all answered or stale', async ($, on) => {
  const { engine, notes } = await bound($, on)
  notes.questions[1135]!.questions[0]!.state = 'stale'

  const one = await waitOn($, { question: `burl://note/1135#${Q(1)}` })
  expect(one.deny).toBe('That question was closed as stale; nothing is waiting.')

  // The control: the note's other open question still binds.
  const rest = await waitOn($, { question: 'burl://note/1135' })
  expect(rest.deny).toBeUndefined()
  expect(engine.seat().waits.map((wait: { stableId: string }) => wait.stableId)).toEqual([Q(3)])

  notes.questions[1142]!.questions[0]!.state = 'stale'
  const all = await waitOn($, { question: 'burl://note/1142' })
  expect(all.deny).toBe('Every question in note 1142 is answered or closed as stale; nothing is waiting.')
})

test("a deleted note's questions drop as if answered, and a failed read drops nothing", async ($, on) => {
  const { clock, burl, engine, notes } = await bound($, on)
  await waitOn($, { question: 'burl://note/1135' })
  await waitOn($, { question: 'burl://note/1142' })

  // Only the question reads fail; the count read before them answers, so
  // each arm is sure to reach them, and says so by the reads it sent.
  const questionReads = () => burl.sent.filter(call => call.tool === 'burl_question_answers').length
  burl.refuse("Claude requested permissions to use mcp__burl-burl__burl_question_answers, but you haven't granted it yet.", 'burl_question_answers')
  let before = questionReads()
  await endTurn($, clock, burl.hookWindow.within)
  expect(questionReads()).toBeGreaterThan(before)
  expect(engine.seat().waits).toHaveLength(3)

  burl.refuse(null)
  burl.failWith('Busy')
  before = questionReads()
  await endTurn($, clock, burl.hookWindow.within)
  expect(questionReads()).toBeGreaterThan(before)
  expect(engine.seat().waits).toHaveLength(3)

  burl.failWith(null)
  notes.gone.add(1135)
  await endTurn($, clock, burl.hookWindow.within)

  expect(engine.seat().waits.map((wait: { noteId: number }) => wait.noteId)).toEqual([1142])
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (1)')
})

test('a free-text wait stays through a turn end until wait_off removes it by id', async ($, on) => {
  const { clock, burl, engine } = await bound($, on)
  await waitOn($, { reason: 'your Mac upload' })
  await waitOn($, { question: `burl://note/1142#${Q(4)}` })

  await endTurn($, clock, burl.hookWindow.within)
  expect(engine.seat().waits).toHaveLength(2)

  const removed = await waitOff($, 'w1')

  expect(String(removed.result)).toBe('Removed 1. Waiting on Paul (1): w2 Item 3: where does the list live?')
  expect(engine.last()).toBe('lane-scratch 1/3 3s | waiting on Paul (1)')
})

test('wait_off by link, by a whole note, and all', async ($, on) => {
  const { engine } = await bound($, on)
  await waitOn($, { question: 'burl://note/1135' })
  await waitOn($, { question: 'burl://note/1142' })
  await waitOn($, { reason: 'your Mac upload' })

  await waitOff($, `burl://note/1135#${Q(1)}`)
  expect(engine.seat().waits.map((wait: { id: string }) => wait.id)).toEqual(['w2', 'w3', 'w4'])
  await waitOff($, 'burl://note/1135')
  expect(engine.seat().waits.map((wait: { id: string }) => wait.id)).toEqual(['w3', 'w4'])
  const all = await waitOff($, 'all')

  expect(String(all.result)).toBe('Removed 2. Nothing is waiting now.')
  expect(engine.last()).toBe('lane-scratch 1/3 0s')
})

test('wait_off of a wait that is not bound is refused, and changes nothing', async ($, on) => {
  const { engine } = await bound($, on)
  await waitOn($, { reason: 'your Mac upload' })

  expect((await waitOff($, 'w7')).deny).toContain('No wait is named "w7"')
  expect((await waitOff($, 'nonsense')).deny).toContain('w<n> id, a question link or "all"')
  expect(engine.seat().waits).toHaveLength(1)
})

test("a removed wait's id is never given to the next one", async ($, on) => {
  const { engine } = await bound($, on)
  await waitOn($, { reason: 'one' })
  await waitOff($, 'w1')

  await waitOn($, { reason: 'two' })

  expect(engine.seat().waits).toEqual([{ kind: 'text', id: 'w2', text: 'two' }])
})

test('bind_todo off clears the waits with the binding', async ($, on) => {
  const { engine } = await bound($, on)
  await waitOn($, { reason: 'your Mac upload' })

  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 'off' })
  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

  expect(engine.seat().waits).toEqual([])
  expect(engine.last()).toBe('lane-scratch 1/3 0s')
})

test('wait_on and wait_off answer their own checks with allow, and a subagent is denied both', async ($, on) => {
  const { engine } = await bound($, on)

  for (const tool of ['mcp__burl__wait_on', 'mcp__burl__wait_off']) {
    expect(((await $.tool.check({ tool, input: {} } as never)) as { decision?: string }).decision).toBe('allow')
    expect(((await $.tool.check({ tool, input: {}, agentId: 'a1' } as never)) as { decision?: string }).decision).toBe('deny')
  }
  const refused = await $.tool.call({ tool: 'mcp__burl__wait_on', reason: 'x', agentId: 'a1' } as never)

  expect(refused.deny).toContain('a subagent cannot')
  expect(engine.seat().waits).toEqual([])
})

test("the mod's own read of burl_question_answers is allowed; the model's is not the mod's to allow", async ($, on) => {
  on('tool.check', () => ({ decision: 'ask' }))

  const verdict = await $.tool.check({ tool: 'mcp__burl-burl__burl_question_answers', input: { note_id: 1 } } as never)

  expect((verdict as { decision?: string }).decision).toBe('ask')
})

test('the turn-end read sends its question reads before its hook returns, after the count', async ($, on) => {
  const { clock, burl } = await bound($, on)
  await burl.hookWindow.within(() => waitOn($, { question: 'burl://note/1135' }))
  await burl.hookWindow.within(() => waitOn($, { question: 'burl://note/1142' }))
  const before = burl.sent.length

  await endTurn($, clock, burl.hookWindow.within)

  expect(burl.sent.slice(before).map(call => call.tool)).toEqual(['burl_task_list', 'burl_note_read', 'burl_question_answers', 'burl_note_read', 'burl_question_answers'])
  expect(burl.hookWindow.late).toEqual([])
})

test('with nothing waiting, a turn end sends only the count read', async ($, on) => {
  const { clock, burl } = await bound($, on)
  const before = burl.sent.length

  await endTurn($, clock, burl.hookWindow.within)

  expect(burl.sent.slice(before).map(call => call.tool)).toEqual(['burl_task_list'])
})

// The coordinator's board: lane 5001 has published two waits on note 1135.
// Paul answers one; the lane is idle and never reads it, so only the board's
// own turn-end read can drop it.
test("the board drops a question it read as answered at the coordinator's turn end, with no turn in the lane", async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const notes = questions()
  const burl = stubBurl(on, notes)
  const lane = 5001
  const files: Record<string, string> = {
    [`${HOME}/.claude/sessions/${lane}.json`]: JSON.stringify({ pid: lane, procStart: '1', sessionId: 's5001', name: 'lane-x', status: 'idle', entrypoint: 'cli' }),
    [`/proc/${lane}/stat`]: stat(lane, '1'),
    [`/proc/${lane}/environ`]: 'ZELLIJ_PANE_ID=9\0',
    [`${SEATS}/${lane}.json`]: JSON.stringify({
      pid: lane,
      procStart: '1',
      sessionId: 's5001',
      model: 'claude-opus-5-5',
      binding: { noteId: 1131, title: 'TODO lane-x (2026-11-05)', lane: 'lane-x' },
      worktree: null,
      writtenAt: 0,
      waits: [
        { kind: 'question', id: 'w1', noteId: 1135, stableId: Q(1), title: 'Item 9b', noteTitle: REVIEW },
        { kind: 'question', id: 'w2', noteId: 1135, stableId: Q(3), title: 'Item 10', noteTitle: REVIEW },
      ],
      waitsReadAt: 0,
    }),
  }
  stubEngine(on, files)
  await burl.hookWindow.within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true }))
  await burl.hookWindow.within(() => $.command.run({ command: 'burl-fleet', args: '' } as never))
  await clock.advance(3_000)
  await clock.settle()
  expect(await boardText($)).toContain('  waiting on Paul (2)')

  notes.questions[1135]!.questions[0]!.answered = true
  await endTurn($, clock, burl.hookWindow.within)

  const texts = await boardText($)
  expect(texts).toContain('  waiting on Paul (1)')
  expect(texts).toContain('WAITING ON PAUL 1 across 1 lane')
  expect(texts.some(text => text.startsWith('? Item 9b'))).toBe(false)
  expect(burl.hookWindow.late).toEqual([])
})

// burl-support's break pass on 78841c24 (M1), and burl-coordinator's ruling on
// a rebind. An archived note is read-only, so its questions can never be
// answered: its waits drop as a deleted note's do. The control is a note
// archived and then restored, whose wait stays.
test("a wait on an archived note drops at the next turn end; one unarchived again stays", async ($, on) => {
  const { clock, burl, engine, notes } = await bound($, on)
  await burl.hookWindow.within(() => waitOn($, { question: `burl://note/1135#${Q(1)}` }))
  await burl.hookWindow.within(() => waitOn($, { question: `burl://note/1142#${Q(4)}` }))

  notes.archived.add(1142)
  notes.archived.add(1135)
  notes.archived.delete(1135)
  await endTurn($, clock, burl.hookWindow.within)

  expect(engine.seat().waits.map((wait: { noteId: number }) => wait.noteId)).toEqual([1135])
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Paul (1)')
  expect(burl.hookWindow.late).toEqual([])
})

test('wait_on refuses a question in an archived note', async ($, on) => {
  const { engine, notes } = await bound($, on)
  notes.archived.add(1142)

  const refused = await waitOn($, { question: `burl://note/1142#${Q(4)}` })

  expect(refused.deny).toBe('Note 1142 has no question that can still be answered; nothing is waiting.')
  expect(engine.seat().waits).toEqual([])
})

test('binding a different todo note clears the waits; binding the same one again keeps them', async ($, on) => {
  const { engine } = await bound($, on)
  await waitOn($, { reason: 'the Mac upload' })

  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
  expect(engine.seat().waits).toHaveLength(1)

  await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 51 })
  expect(engine.seat().waits).toEqual([])
  expect(engine.last()).toBe('lane-scratch 1/3 0s')
})

async function boardText($: Parameters<TestBody>[0]) {
  const ui = await $.ui.mount({
    plugin: 'burl',
    surface: 'terminal',
    component: 'Pane',
    requestId: 'burl-fleet',
    props: { title: 'burl fleet', isFocused: false, bodyColumns: 52, placement: 'dock', scroll: { offset: 0, bodyRows: 58 }, view: {} },
  } as never)
  const texts = (await ui.findAll({ type: 'Text' })).map(node => node.text ?? '')
  await ui.unmount()

  return texts
}

// Someone who is not us (Paul's ruling D1, REVIEW 1166 item 1): with no
// BURL_OWNER, every surface says "you"; BURL_OWNER names someone else.
test('with no BURL_OWNER, the answer and the status line say "waiting on you"', async ($, on) => {
  const { engine } = await bound($, on, { env: {} })

  const answer = await waitOn($, { question: `burl://note/1135#${Q(1)}` })

  expect(String(answer.result)).toBe('Waiting on you (1): w1 Item 9b: with tracking off, what happens?')
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on you (1)')
})

test('BURL_OWNER names whoever the lane waits on, without its surrounding whitespace', async ($, on) => {
  const { engine } = await bound($, on, { env: { BURL_OWNER: ' Sam\n' } })

  const answer = await waitOn($, { question: `burl://note/1135#${Q(1)}` })

  expect(String(answer.result)).toBe('Waiting on Sam (1): w1 Item 9b: with tracking off, what happens?')
  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on Sam (1)')
})

test('a blank BURL_OWNER counts as unset', async ($, on) => {
  const { engine } = await bound($, on, { env: { BURL_OWNER: '  ' } })

  await waitOn($, { question: `burl://note/1135#${Q(1)}` })

  expect(engine.last()).toBe('lane-scratch 1/3 0s | waiting on you (1)')
})

// The board reads BURL_OWNER in the coordinator's own session: with none, its
// rows and its list heading say "you" (REVIEW 1166 item 1).
test('with no BURL_OWNER, the board says "waiting on you" and WAITING ON YOU', async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const notes = questions()
  const burl = stubBurl(on, notes)
  const lane = 5001
  const files: Record<string, string> = {
    [`${HOME}/.claude/sessions/${lane}.json`]: JSON.stringify({ pid: lane, procStart: '1', sessionId: 's5001', name: 'lane-x', status: 'idle', entrypoint: 'cli' }),
    [`/proc/${lane}/stat`]: stat(lane, '1'),
    [`/proc/${lane}/environ`]: 'ZELLIJ_PANE_ID=9\0',
    [`${SEATS}/${lane}.json`]: JSON.stringify({
      pid: lane,
      procStart: '1',
      sessionId: 's5001',
      model: 'claude-opus-5-5',
      binding: { noteId: 1131, title: 'TODO lane-x (2026-11-05)', lane: 'lane-x' },
      worktree: null,
      writtenAt: 0,
      waits: [
        { kind: 'question', id: 'w1', noteId: 1135, stableId: Q(1), title: 'Item 9b', noteTitle: REVIEW },
        { kind: 'question', id: 'w2', noteId: 1135, stableId: Q(3), title: 'Item 10', noteTitle: REVIEW },
      ],
      waitsReadAt: 0,
    }),
  }
  stubEngine(on, files, {})
  await burl.hookWindow.within(() => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true }))
  await burl.hookWindow.within(() => $.command.run({ command: 'burl-fleet', args: '' } as never))
  await clock.advance(3_000)
  await clock.settle()
  const board = await boardText($)
  expect(board).toContain('  waiting on you (2)')
  expect(board).toContain('WAITING ON YOU 2 across 1 lane')
  expect(board.some(text => /paul/i.test(text))).toBe(false)
})

// The band and /burl-work read BURL_OWNER as the status line does.
test('with no BURL_OWNER, the band and /burl-work say "waiting on you"', async ($, on) => {
  await bound($, on, { env: {} })
  await waitOn($, { question: `burl://note/1135#${Q(1)}` })

  const band = await $.ui.mount({
    plugin: 'burl',
    surface: 'terminal',
    component: 'AbovePrompt',
    props: { hasSurvey: false, isWorking: false, maxRows: 8, bodyColumns: 112, scroll: { offset: 0, bodyRows: 7 }, view: {} },
  })
  expect((await band.find({ key: 'band-0' }))?.text).toEndWith('| waiting on you (1)')
  await band.unmount()
  const work = await $.ui.mount({
    plugin: 'burl',
    surface: 'terminal',
    component: 'Pane',
    requestId: 'burl-work',
    props: { isFocused: false, bodyColumns: 51, placement: 'dock', scroll: { offset: 0, bodyRows: 24 }, view: {} },
  } as never)
  const texts = (await work.findAll({ type: 'Text' })).map(node => node.text ?? '')
  await work.unmount()
  expect(texts).toContain('waiting on you (1)')
  expect(texts.some(text => /paul/i.test(text))).toBe(false)
})
