// What a lane is waiting on (plan 836, slice S7): the burl questions it
// binds by link and the free-text reasons it gives, kept apart from the
// hooks so a spec can lay them out at a fixed width. The frames are
// REVIEW 1142's work-waits.svg, band-waits.svg, status-waits.svg,
// fleet-waits.svg and fleet-with-list.svg.
//
// A wait lives in the session's state, as the todo binding does, so a
// /clear or a restart drops it (Paul, 1142 item 6). A question drops when
// it is answered, and when its note or its heading is gone (item 4); a
// free-text wait stays until the lane removes it. Every wait counts in
// "waiting on Paul (N)" (item 5).

import { cut, wrap } from './band'
import type { QuestionWait, TextWait, Wait, Waits } from '../types'
import { waitingText } from './todo'

// The types are the contract's, in types/index.d.ts, beside Binding.
export type { QuestionWait, TextWait, Wait, Waits }

export const NO_WAITS: Waits = { waits: [], nextId: 1 }

export const linkOf = (wait: QuestionWait) => `burl://note/${wait.noteId}#${wait.stableId}`

// A question link as wait_on takes it: `burl://note/<note>` or
// `burl://note/<note>#<heading id>`, the note by its number or by its
// 32-character stable id. The stable-id form is the one burl_question_ask
// and burl_note_read give as `link`, so it is the one agents copy (plan 2270,
// SEAT-WAITS: 44 refusals in 34 sessions when it was refused). It comes back
// as `noteStableId`, for the caller to look the number up from burl, since
// burl_question_answers takes the number.
export type ParsedLink =
  | { noteId: number; stableId: string | null }
  | { noteStableId: string; stableId: string | null }
  | { refusal: string }

const HEX32 = /^[0-9a-f]{32}$/
const SAFE = String(Number.MAX_SAFE_INTEGER)

export function parseLink(link: string): ParsedLink {
  const match = /^burl:\/\/note\/([^#/]+)(?:#(.*))?$/.exec(link)
  if (match === null) return { refusal: `${JSON.stringify(link)} is not a burl://note/ link.` }
  const [, note, line] = match
  if (line !== undefined && !HEX32.test(line)) {
    return { refusal: `${JSON.stringify(link)} names a line that is not a question's heading id.` }
  }
  if (HEX32.test(note ?? '')) return { noteStableId: note as string, stableId: line ?? null }
  if (!/^\d+$/.test(note ?? '') || Number(note) <= 0) {
    return { refusal: `${JSON.stringify(link)} does not name a note by its number.` }
  }
  // Compared as digits, before any conversion: past 2^53 a number rounds to
  // another note, and burl-mcp refuses the request whole, leaving the call
  // with no answer (burl-support, M2).
  const digits = (note ?? '').replace(/^0+/, '')
  if (digits.length > SAFE.length || (digits.length === SAFE.length && digits > SAFE)) {
    return { refusal: `${JSON.stringify(link)} names a note number too large to be one.` }
  }

  return { noteId: Number(note), stableId: line ?? null }
}

// burl_question_answers, as far as the mod reads it.
export type QuestionList = {
  title: string
  questions: { stable_id?: string | null; title: string; answered: boolean; state?: string }[]
}

// A question nobody will answer here: answered, or closed as stale (plan
// 1303). `state` is read when burl sends it; a burl-mcp older than plan 1303
// sends only `answered`, and a stale heading is no question to it at all.
export const closed = (question: { answered: boolean; state?: string }) =>
  question.answered || question.state === 'stale'

// One note's read: its questions, `gone` when burl says there is no such
// note, or null when the read failed for any other reason and says nothing.
export type NoteAnswer = QuestionList | 'gone' | null

// burl-mcp's answer for a deleted note (`MCP::Tools#fetch`).
export const isGone = (text: string) => /^No note with id \d+$/.test(text.trim())

// The waits a read leaves: a question stays while its note answered and
// still holds it open -- not answered, not closed as stale -- or while its
// note's read failed; a free-text wait always stays.
export function survivors(waits: readonly Wait[], answers: ReadonlyMap<number, NoteAnswer>): Wait[] {
  return waits.filter(wait => {
    if (wait.kind === 'text') return true
    const answer = answers.get(wait.noteId)
    if (answer === undefined || answer === null) return true
    if (answer === 'gone') return false
    const question = answer.questions.find(one => one.stable_id === wait.stableId)

    return question !== undefined && !closed(question)
  })
}

// The note ids a set of waits needs read, each once.
export const notesOf = (waits: readonly Wait[]) => [
  ...new Set(waits.flatMap(wait => (wait.kind === 'question' ? [wait.noteId] : []))),
]

// A title, a note title or a reason as it may be drawn: a control character,
// ESC and newlines among them, is a space, so text from a note or from
// another seat's file cannot move the cursor or colour the terminal.
export const plain = (text: string) => text.replace(/[\u0000-\u001f\u007f-\u009f]/g, ' ')

// A run of a wait's rows. `href` makes the run a terminal hyperlink.
export type WaitTone = 'text' | 'dim' | 'warn' | 'link'
export type WaitRun = { text: string; tone: WaitTone; href?: string }

// Each wait as work-waits.svg draws it: a question's title on up to two
// rows under `? `, then its note's number and title as the link; a
// free-text wait's text under `- `, then a dim line saying the lane removes
// it.
export function waitRows(waits: readonly Wait[], cells: number): WaitRun[][] {
  const rows: WaitRun[][] = []
  for (const wait of waits) {
    const isQuestion = wait.kind === 'question'
    const [first, ...more] = wrap(plain(isQuestion ? wait.title : wait.text), cells - 2, 2)
    rows.push([{ text: isQuestion ? '? ' : '- ', tone: 'warn' }, { text: first ?? '', tone: 'text' }])
    for (const row of more) rows.push([{ text: `  ${row}`, tone: 'text' }])
    if (isQuestion) {
      rows.push([
        { text: '  ', tone: 'dim' },
        { text: cut(`${wait.noteId} ${plain(wait.noteTitle)}`, cells - 2), tone: 'link', href: linkOf(wait) },
      ])
    } else {
      rows.push([{ text: cut('  free text; the lane removes it', cells), tone: 'dim' }])
    }
  }

  return rows
}

// The `/burl-work` section under the todo lines: a rule, the count, the
// waits. Nothing at all when nothing waits, so the pane is as it was.
export function waitSection(waits: readonly Wait[], cells: number, owner: string): WaitRun[][] {
  if (waits.length === 0) return []

  return [[{ text: '-'.repeat(cells), tone: 'dim' }], [{ text: waitingText(waits.length, owner), tone: 'warn' }], ...waitRows(waits, cells)]
}

// The wait list a seat publishes for the fleet board, and when the seat
// last read its questions.
export type PublishedWaits = { waits: Wait[]; readAt: number }

export function parseWaits(value: unknown): Wait[] {
  if (!Array.isArray(value)) return []

  return value.filter((wait): wait is Wait => {
    const one = wait as Partial<QuestionWait & TextWait>
    if (typeof one.id !== 'string') return false
    if (one.kind === 'text') return typeof one.text === 'string'

    return (
      one.kind === 'question' &&
      typeof one.noteId === 'number' &&
      typeof one.stableId === 'string' &&
      typeof one.title === 'string' &&
      typeof one.noteTitle === 'string'
    )
  })
}
