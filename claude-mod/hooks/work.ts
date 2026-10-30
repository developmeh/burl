// The seat's work pane that `/burl-work` opens beside the chat (plan 836,
// slice S3), as the frames seat-default.svg, seat-empty.svg,
// seat-narrow.svg and seat-notodo.svg draw it (REVIEW 841). Rows are laid
// out in the pane's `bodyColumns` and cut with `~`; the pane is as tall as
// its list, and the engine scrolls it when that is taller than the dock.
//
// Glyphs are ASCII for the reason band.ts gives: `|`, `#`, `.`, `x`, `o`
// and `~` stand where the frames' generator maps a middle dot, squares,
// a tick, a circle and an ellipsis.

import { bar, cellsOf, cut, type Run } from './band'
import { type OwnSlot, slotText } from './slots'
import { type Count, formatAge, formatClock } from './todo'

export type WorkTone = 'head' | 'lane' | 'dim' | 'text' | 'bar' | 'warn'
export type WorkRun = Omit<Run, 'tone'> & { tone: WorkTone }

// The slice block under the header: the slice's title, then `plan P |
// note S`, or `plan P` alone when the slice is the plan itself.
export type SliceRef = { title: string; noteId: number; planId: number | null }

export type WorkLine = { done: boolean; text: string }

export type WorkInput = {
  // The session's name, as /rename set it; null when it has none.
  name: string | null
  // ZELLIJ_PANE_ID, null outside zellij.
  pane: string | null
  lane: string
  todoTitle: string
  slice: SliceRef | null
  count: Count | null
  // Every line of the bound note in note order, or null until read.
  lines: WorkLine[] | null
  now: number
  staleSince: number | null
  // The slot this seat's worktree holds, drawn as seat-check.svg's amber
  // row under the header; null when it holds none.
  ownSlot?: OwnSlot | null
}

export type UnboundInput = { name: string | null; pane: string | null }

// seat-notodo.svg's line about burl_task_*, held apart until Paul rules on
// it (plan 836, S3 review item 1): no such route binds a seat.
export const NOTODO_TASK_ROUTE: string | null = 'or works a TODO note with burl_task_*.'

const SEPARATOR = ' | '
const FOOTER = 'counts re-read after each turn; age is since read'
// seat-narrow.svg caps an open line at two rows where seat-default.svg
// gives it three. The 110-column dock is 48 wide, the 117-column one 51
// (measured, plan 836 S3), so the cap changes below 50.
const NARROW_BELOW = 50

// The longest start of `text` that fits in `cells`, cut at a word.
function words(text: string, cells: number): [string, string] {
  let line = ''
  const rest = text.split(' ')
  for (let word = rest[0]; word !== undefined; word = rest[0]) {
    const next = line === '' ? word : `${line} ${word}`
    if (cellsOf(next) > cells) break
    line = next
    rest.shift()
  }
  // A word longer than the row is broken inside it.
  const whole = rest[0]
  if (line === '' && whole !== undefined) {
    let taken = ''
    for (const glyph of whole) {
      if (cellsOf(taken + glyph) > cells) break
      taken += glyph
    }
    rest[0] = [...whole].slice([...taken].length).join('')
    line = taken
  }

  return [line, rest.join(' ')]
}

// Word-wraps `text` into at most `max` rows of `cells`; a text that does
// not fit ends its last row in `~`, as the generator's wrap() does.
export function wrap(text: string, cells: number, max: number): string[] {
  const rows: string[] = []
  let rest = text.trim()
  while (rest !== '' && rows.length < max) {
    const [line, after] = words(rest, cells)
    rows.push(line)
    rest = after
  }
  const last = rows.pop()
  if (last !== undefined) rows.push(rest === '' ? last : cellsOf(last) < cells ? `${last}~` : cut(`${last}~`, cells))

  return rows
}

function header(name: string | null, lane: string | null, pane: string | null): WorkRun[] {
  const runs: WorkRun[] = []
  const add = (text: string, tone: WorkTone) => {
    if (runs.length > 0) runs.push({ text: SEPARATOR, tone: 'dim' })
    runs.push({ text, tone })
  }
  if (name !== null) add(name, 'head')
  if (lane !== null) add(lane, 'lane')
  if (pane !== null) add(`pane ${pane}`, 'dim')

  return runs
}

// Cuts the row to `cells`. A row that loses anything ends in `~`, and never
// on a separator, so a header that drops its pane says so.
function fitRow(runs: WorkRun[], cells: number): WorkRun[] {
  const kept: WorkRun[] = []
  let room = cells
  for (const run of runs) {
    if (cellsOf(run.text) <= room) {
      kept.push(run)
      room -= cellsOf(run.text)
      continue
    }
    if (room > 0) kept.push({ ...run, text: cut(run.text, room) })
    while (kept.at(-1)?.text === SEPARATOR) kept.pop()
    const last = kept.at(-1)
    if (last !== undefined && !last.text.endsWith('~')) {
      const width = kept.reduce((sum, one) => sum + cellsOf(one.text), 0)
      // The `~` takes a free cell, or the last cell of the last run.
      kept[kept.length - 1] = { ...last, text: width < cells ? `${last.text}~` : cut(`${last.text}~`, cellsOf(last.text)) }
    }
    break
  }

  return kept
}

export function workRows(input: WorkInput, cells: number): WorkRun[][] {
  const { count, lines, slice } = input
  const rule: WorkRun[] = [{ text: '-'.repeat(cells), tone: 'dim' }]
  const rows: WorkRun[][] = [fitRow(header(input.name, input.lane, input.pane), cells)]
  const own = input.ownSlot ?? null
  if (own !== null) {
    rows.push([{ text: cut(slotText(own, input.now), cells), tone: 'warn' }])
  }
  rows.push([])
  if (slice !== null) {
    for (const line of wrap(slice.title, cells, 3)) rows.push([{ text: line, tone: 'text' }])
    const where = slice.planId === slice.noteId ? `plan ${slice.planId}` : slice.planId === null ? `note ${slice.noteId}` : `plan ${slice.planId} | note ${slice.noteId}`
    rows.push([{ text: cut(where, cells), tone: 'dim' }])
  }
  rows.push(rule)
  if (count === null || lines === null) {
    rows.push([{ text: cut(`reading ${input.todoTitle}...`, cells), tone: 'dim' }])
  } else {
    const age = input.staleSince === null ? formatAge(input.now - count.readAt) : `stale since ${formatClock(input.staleSince)}`
    const isEmpty = count.total === 0
    const tail: WorkRun[] = [
      { text: bar(count.done, count.total), tone: isEmpty ? 'dim' : 'bar' },
      { text: ` ${count.done}/${count.total}`, tone: isEmpty ? 'dim' : 'text' },
      { text: ` ${age}`, tone: 'dim' },
    ]
    // The title takes what the count leaves, less one cell at the end, as
    // the frames leave it, and keeps a space before the bar.
    const tailCells = tail.reduce((sum, run) => sum + cellsOf(run.text), 0)
    const room = Math.max(cells - tailCells - 1, 1)
    const title = cut(input.todoTitle, room - 1)
    rows.push(fitRow([{ text: title + ' '.repeat(room - cellsOf(title)), tone: 'text' }, ...tail], cells))
    if (isEmpty) {
      rows.push([], [{ text: 'No lines yet. The coordinator writes the', tone: 'dim' }], [
        { text: "slice's steps here at dispatch.", tone: 'dim' },
      ])
    }
    const openRows = cells < NARROW_BELOW ? 2 : 3
    for (const line of lines) {
      if (line.done) {
        rows.push([{ text: 'x ', tone: 'bar' }, { text: wrap(line.text, cells - 2, 1)[0] ?? '', tone: 'dim' }])
        continue
      }
      const [first, ...more] = wrap(line.text, cells - 2, openRows)
      rows.push([{ text: 'o ', tone: 'lane' }, { text: first ?? '', tone: 'text' }])
      for (const row of more) rows.push([{ text: `  ${row}`, tone: 'text' }])
    }
  }
  rows.push(rule, [{ text: cut(FOOTER, cells), tone: 'dim' }])

  return rows
}

// seat-notodo.svg: a seat with no todo note bound.
export function unboundRows(input: UnboundInput, cells: number): WorkRun[][] {
  const said: [string, WorkTone][] = [
    ['No todo note is bound to this session.', 'warn'],
    ['', 'dim'],
    ['It binds when its model calls the tool', 'text'],
    ['  bind_todo <note id>', 'lane'],
    ...(NOTODO_TASK_ROUTE === null ? [] : [[NOTODO_TASK_ROUTE, 'text'] as [string, WorkTone]]),
    ['', 'dim'],
    ["The coordinator's brief names the note.", 'dim'],
    ['A support seat has none, by design.', 'dim'],
  ]

  return [
    fitRow(header(input.name, null, input.pane), cells),
    [],
    ...said.map(([text, tone]) => (text === '' ? [] : [{ text: cut(text, cells), tone }])),
  ]
}
