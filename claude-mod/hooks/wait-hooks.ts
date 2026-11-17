// The lane's own waits (plan 836, slice S7): the wait_on and wait_off tools
// a lane calls, and the read of its questions at each turn's end. The board's
// read of every lane's questions is in board-hooks.tsx.
//
// The waits are kept in the session's state, as the todo binding is, so a
// /clear or a restart drops them (Paul, REVIEW 1142 item 6). A lane binds
// waits only while it has a todo note bound: no frame draws a lane that
// waits with nothing bound, and bind_todo off clears them.

import { atom, read, update } from 'claude-code'
import type { EngineInterface } from 'claude-code'

import { callBurl, gate, isInTime, serverOf, waitOwnerOf } from './call'
import { cut } from './band'
import { formatClock } from './todo'
import {
  closed,
  isGone,
  NO_WAITS,
  type NoteAnswer,
  notesOf,
  parseLink,
  plain,
  type QuestionList,
  type QuestionWait,
  survivors,
  type Wait,
} from './waits'

export const WAIT_ON = 'wait_on'
export const WAIT_OFF = 'wait_off'

// How long wait_on waits for burl, as bind_todo does: well inside the
// hook's own 10 s.
const WAIT_MS = 5_000
// A reason longer than this is cut: it is a line on a status board, not a
// note.
const REASON_CELLS = 200
// How much of a question's title wait_on's answer repeats.
const TITLE_CELLS = 60

export const waitsAtom = atom({ plugin: 'burl', key: 'waits' } as const, NO_WAITS, { shape: 'waits-1' })

// When this seat's questions were last read, for the board's "read 2m ago".
// A module variable, so a reload starts it over; the next read sets it.
let readAt: number | null = null
export const waitsReadAt = () => readAt

export async function currentWaits($: EngineInterface): Promise<Wait[]> {
  return (await read($, waitsAtom)).waits
}

export async function registerWaitTools($: EngineInterface) {
  const server = await serverOf($)
  await $.tool.register({
    name: WAIT_ON,
    description:
      'Says this lane is waiting on someone (BURL_OWNER, or the person using this session), so its status line, band, /burl-work and the fleet board show it. ' +
      'question: a burl question as burl://note/<note_id>#<stable_id> (burl_question_ask\'s ask.note_id and ' +
      'ask.stable_id), or burl://note/<note_id> for every question in that note still open now. ' +
      `An answered question, one closed as stale, or one whose note is deleted, drops by itself; it is read from ${server}. ` +
      'reason: free text instead, such as "your Mac upload"; it stays until wait_off removes it. ' +
      'Waits last until a /clear or a restart: list them in your handoff. Needs a todo note bound with bind_todo.',
    inputSchema: {
      type: 'object',
      properties: {
        question: { type: 'string', description: 'burl://note/<note_id>#<stable_id>, or burl://note/<note_id>' },
        reason: { type: 'string', description: 'What else the lane waits for, in a few words' },
      },
    },
    isDeferred: false,
  })
  await $.tool.register({
    name: WAIT_OFF,
    description:
      'Removes waits wait_on bound. wait: the w<n> id wait_on answered with, a question link it was given, or "all".',
    inputSchema: {
      type: 'object',
      properties: { wait: { type: 'string', description: 'w<n>, a burl://note/ link, or "all"' } },
      required: ['wait'],
    },
    isDeferred: false,
  })
}

// One note's questions, or why there are none to wait on: the note is
// deleted, or archived and so read-only, which leaves its questions
// unanswerable (burl-support, M1); or the read failed, unreachable or not.
// burl_question_answers does not say a note is archived, so a one-line
// burl_note_read asks first. Only inside the gate.
type NoteRead =
  | { kind: 'list'; list: QuestionList }
  | { kind: 'gone' | 'archived' | 'failed' }
  | { kind: 'unreachable'; text: string }

async function readNote($: EngineInterface, noteId: number): Promise<NoteRead> {
  const note = await callBurl($, 'burl_note_read', { id: noteId, limit: 1, blocks: false })
  const failed = (answer: Exclude<typeof note, { ok: true }>): NoteRead =>
    answer.isUnreachable ? { kind: 'unreachable', text: answer.text } : isGone(answer.text) ? { kind: 'gone' } : { kind: 'failed' }
  if (!note.ok) return failed(note)
  if ((note.json as { archived?: unknown }).archived === true) return { kind: 'archived' }
  const answer = await callBurl($, 'burl_question_answers', { note_id: noteId })

  return answer.ok ? { kind: 'list', list: answer.json as QuestionList } : failed(answer)
}

// One note's questions as a read of waits takes them: an archived note is
// gone, as a deleted one is, and a failed read says nothing.
export async function readAnswer($: EngineInterface, noteId: number): Promise<NoteAnswer> {
  const got = await readNote($, noteId)

  return got.kind === 'list' ? got.list : got.kind === 'gone' || got.kind === 'archived' ? 'gone' : null
}

// The waits wait_on's answer lists, each with its id.
function said(waits: readonly Wait[], owner: string): string {
  if (waits.length === 0) return 'Nothing is waiting now.'
  const each = waits.map(wait => `${wait.id} ${cut(plain(wait.kind === 'question' ? wait.title : wait.text), TITLE_CELLS)}`)

  return `Waiting on ${owner} (${waits.length}): ${each.join(' | ')}`
}

type Change = { result: string } | { deny: string }

// Binds the waits wait_on's arguments name, after reading the questions
// from burl inside the gate. A refusal names nothing of the note: the call
// runs without a prompt on whatever link the model sends, as bind_todo does.
export async function waitOn(
  $: EngineInterface,
  args: { question?: unknown; reason?: unknown },
  isBound: boolean,
  afterChange: () => Promise<void>,
): Promise<Change> {
  if (!isBound) return { deny: 'Bind your todo note with bind_todo first; nothing is waiting.' }
  const hasQuestion = typeof args.question === 'string' && args.question !== ''
  const reason = typeof args.reason === 'string' ? args.reason.trim() : ''
  if (hasQuestion === (reason !== '')) return { deny: 'Give wait_on a question link or a reason, one of the two; nothing is waiting.' }
  if (reason !== '') {
    await update($, waitsAtom, ({ waits, nextId }) => ({
      waits: [...waits, { kind: 'text', id: `w${nextId}`, text: cut(reason, REASON_CELLS) }],
      nextId: nextId + 1,
    }))
    await afterChange()
    return { result: said(await currentWaits($), await waitOwnerOf($)) }
  }
  const parsed = parseLink(args.question as string)
  if ('refusal' in parsed) return { deny: `${parsed.refusal} Nothing is waiting.` }
  const server = await serverOf($)
  const started = await $.clock.now()
  const late = `${server} did not answer within ${WAIT_MS / 1000} s. Nothing is waiting; try again shortly.`
  const reading = gate.run(started, () => readNote($, parsed.noteId))
  const answer = await Promise.race([reading, $.clock.sleep(WAIT_MS).then(() => 'late' as const)])
  if (answer === 'late') return { deny: late }
  if ('busy' in answer) {
    return { deny: `${server} is still answering an earlier call from this mod since ${formatClock(answer.busy)}. Nothing is waiting; try again shortly.` }
  }
  const got = answer.value
  if (got.kind === 'unreachable') {
    return { deny: `${server} could not be reached (${got.text}). Nothing is waiting; try again once it is connected.` }
  }
  if (got.kind === 'archived') return { deny: `Note ${parsed.noteId} has no question that can still be answered; nothing is waiting.` }
  if (got.kind !== 'list') return { deny: `Note ${parsed.noteId} has no question that link names; nothing is waiting.` }
  const list = got.list
  const bound = new Set((await currentWaits($)).flatMap(wait => (wait.kind === 'question' ? [wait.stableId] : [])))
  const named = list.questions.filter(q => q.stable_id && (parsed.stableId === null || q.stable_id === parsed.stableId))
  if (named.length === 0) return { deny: `Note ${parsed.noteId} has no question that link names; nothing is waiting.` }
  const open = named.filter(q => !closed(q))
  if (open.length === 0) {
    if (parsed.stableId === null) {
      return { deny: `Every question in note ${parsed.noteId} is answered or closed as stale; nothing is waiting.` }
    }
    return {
      deny: named.some(q => q.state === 'stale')
        ? 'That question was closed as stale; nothing is waiting.'
        : 'That question is answered already; nothing is waiting.',
    }
  }
  const fresh = open.filter(q => !bound.has(q.stable_id as string))
  if (fresh.length === 0) return { result: `Already waiting on that. ${said(await currentWaits($), await waitOwnerOf($))}` }
  const now = await $.clock.now()
  await update($, waitsAtom, ({ waits, nextId }) => ({
    waits: [
      ...waits,
      ...fresh.map(
        (q, at): QuestionWait => ({
          kind: 'question',
          id: `w${nextId + at}`,
          noteId: parsed.noteId,
          stableId: q.stable_id as string,
          title: q.title,
          noteTitle: list.title,
        }),
      ),
    ],
    nextId: nextId + fresh.length,
  }))
  readAt = now
  await afterChange()

  return { result: said(await currentWaits($), await waitOwnerOf($)) }
}

// Removes the waits wait_off names: an id, a link (a note's link removes
// every question of that note), or all of them.
export async function waitOff($: EngineInterface, args: { wait?: unknown }, afterChange: () => Promise<void>): Promise<Change> {
  const name = typeof args.wait === 'string' ? args.wait.trim() : ''
  const { waits } = await read($, waitsAtom)
  let keep: (wait: Wait) => boolean
  if (name === 'all') {
    keep = () => false
  } else if (/^w\d+$/.test(name)) {
    keep = wait => wait.id !== name
  } else {
    const parsed = parseLink(name)
    if ('refusal' in parsed) return { deny: `wait takes a w<n> id, a question link or "all", not ${JSON.stringify(args.wait)}. Nothing removed.` }
    keep = wait =>
      wait.kind !== 'question' || wait.noteId !== parsed.noteId || (parsed.stableId !== null && wait.stableId !== parsed.stableId)
  }
  const left = waits.filter(keep)
  if (left.length === waits.length) return { deny: `No wait is named ${JSON.stringify(name)}. ${said(waits, await waitOwnerOf($))}` }
  await update($, waitsAtom, state => ({ ...state, waits: state.waits.filter(keep) }))
  await afterChange()

  return { result: `Removed ${waits.length - left.length}. ${said(await currentWaits($), await waitOwnerOf($))}` }
}

export async function clearWaits($: EngineInterface) {
  await update($, waitsAtom, state => ({ ...state, waits: [] }))
  readAt = null
}

// Reads this seat's questions inside the gate, one note at a time, until
// `deadline`, and drops what is answered or gone. A note not reached keeps
// its waits. Answers true when a wait dropped. Only inside a gate.run.
export async function readOwnWaits($: EngineInterface, deadline: number): Promise<boolean> {
  const waits = await currentWaits($)
  const answers = new Map<number, NoteAnswer>()
  const notes = notesOf(waits)
  for (const noteId of notes) {
    if (!(await isInTime($, deadline))) break
    answers.set(noteId, await readAnswer($, noteId))
  }
  if (notes.length > 0 && answers.size === notes.length && [...answers.values()].every(answer => answer !== null)) {
    readAt = await $.clock.now()
  }
  const left = survivors(waits, answers)
  if (left.length === waits.length) return false
  const kept = new Set(left.map(wait => wait.id))
  await update($, waitsAtom, state => ({ ...state, waits: state.waits.filter(wait => kept.has(wait.id)) }))

  return true
}
