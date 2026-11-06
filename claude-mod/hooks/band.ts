// The band above the prompt for a bound seat (plan 836, slice S2), as the
// frames seat-band.svg and seat-band-alldone.svg draw it (REVIEW 841): two
// rows, laid out in the cells the engine gives the band and cut with `~`,
// never wrapped, so the band stays two rows at any width.
//
// Every glyph is ASCII. The frames' generator draws `|`, `#`, `.` and `~`
// where a middle dot, squares and an ellipsis would go, because those are
// East Asian Ambiguous width and a terminal may draw them two cells wide.
//
// A note's own text need not be ASCII, so every width here is counted in
// cells (`cellsOf`). Counted in characters, a CJK title would fill twice
// the room it was given, and the engine's own cut would then take the
// count and age off the end of the row (measured by burl-support).

import { type Count, formatAge, formatClock, waitingText } from './todo'

// How the frames colour each run of a row.
export type Tone = 'lane' | 'dim' | 'text' | 'bar' | 'warn'
export type Run = { text: string; tone: Tone }

export type BandInput = {
  lane: string
  // The slice the TODO works, as `sliceOf` reads it; null when it has none
  // or it is not read yet.
  slice: string | null
  count: Count
  // The first open line as `nextLineOf` shows it; null when none is open.
  next: string | null
  now: number
  staleSince: number | null
  // How many waits the lane has bound; row 1 ends with them in amber, and
  // the slice gives up its room first (slice S7, band-waits.svg).
  waiting?: number
  // Who the waits are on, as waitOwnerOf reads it.
  owner: string
}

const BAR_CELLS = 6

// Cells a terminal gives one character: two for East Asian Wide and
// Fullwidth characters and emoji, none for a combining mark, one otherwise.
// The ranges are the Unicode blocks that are wide throughout; a terminal
// that disagrees about a rarer one is off by a cell, not by a row.
const WIDE =
  /[\u1100-\u115f\u2e80-\u303e\u3041-\u33ff\u3400-\u4dbf\u4e00-\u9fff\ua000-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe4f\uff00-\uff60\uffe0-\uffe6\u{1f300}-\u{1f64f}\u{1f900}-\u{1f9ff}\u{20000}-\u{3fffd}]|\p{Emoji_Presentation}/u
const ZERO = /\p{Mn}|\p{Me}|\u200d|[\ufe00-\ufe0f]/u

// A narrow character followed by U+FE0F, variation selector 16, is drawn as
// an emoji, two cells wide (U+26A0 U+FE0F, the warning sign, is one).
export function cellsOf(text: string): number {
  let cells = 0
  let previous = 0
  for (const glyph of text) {
    const width = glyph === '\ufe0f' ? (previous === 1 ? 1 : 0) : ZERO.test(glyph) ? 0 : WIDE.test(glyph) ? 2 : 1
    cells += width
    previous = glyph === '\ufe0f' ? 2 : width
  }

  return cells
}

// The longest start of `text` that fits in `cells`.
function take(text: string, cells: number): string {
  let kept = ''
  let used = 0
  for (const glyph of text) {
    // Measured with what comes before it: a variation selector widens the
    // character it follows.
    const width = cellsOf(kept + glyph) - used
    if (used + width > cells) break
    kept += glyph
    used += width
  }

  return kept
}

// The text cut to `cells`, its last cell a `~` when anything was dropped.
export function cut(text: string, cells: number): string {
  if (cellsOf(text) <= cells) return text
  if (cells <= 0) return ''

  return `${take(text, cells - 1)}~`
}

// The progress bar: one `#` per sixth done, rounded, the rest `.`.
export function bar(done: number, total: number): string {
  const filled = total === 0 ? 0 : Math.round((done * BAR_CELLS) / total)

  return '#'.repeat(filled) + '.'.repeat(BAR_CELLS - filled)
}

function width(runs: Run[]): number {
  return runs.reduce((cells, run) => cells + cellsOf(run.text), 0)
}

// Cuts a row at `cells`, whichever runs that takes off its end; the last
// cell kept is a `~`, in the tone of the run it ends.
function fit(runs: Run[], cells: number): Run[] {
  if (width(runs) <= cells) return runs
  const kept: Run[] = []
  let room = cells - 1
  for (const run of runs) {
    if (room <= 0) break
    const text = take(run.text, room)
    kept.push({ ...run, text })
    room -= cellsOf(text)
    // A wide character that did not fit leaves a cell the `~` takes.
    if (text !== run.text) break
  }
  const last = kept.at(-1)
  if (last !== undefined) last.text += '~'
  else if (cells > 0) kept.push({ text: '~', tone: 'dim' })

  return kept
}

// The two rows at `cells` wide. The slice and the next line give up their
// room first; a row still too wide after that is cut at its end.
export function bandRows(input: BandInput, cells: number): [Run[], Run[]] {
  const { lane, slice, count, next, now, staleSince } = input
  const age = staleSince === null ? formatAge(now - count.readAt) : `stale since ${formatClock(count.readAt)}`
  const tail: Run[] = [
    { text: bar(count.done, count.total), tone: 'bar' },
    { text: ` ${count.done}/${count.total}`, tone: 'text' },
    { text: ` ${age}`, tone: 'dim' },
  ]
  if ((input.waiting ?? 0) > 0) tail.push({ text: ` | ${waitingText(input.waiting ?? 0, input.owner)}`, tone: 'warn' })
  const head: Run[] = [{ text: lane, tone: 'lane' }]
  if (slice !== null) {
    const room = cells - cellsOf(lane) - 3 - 1 - width(tail)
    head.push({ text: ' | ', tone: 'dim' }, { text: `${cut(slice, Math.max(room, 1))} `, tone: 'text' })
  } else {
    head.push({ text: ' ', tone: 'text' })
  }
  const first = fit([...head, ...tail], cells)
  const second: Run[] =
    next === null
      ? [{ text: 'next ', tone: 'dim' }, { text: '(none)', tone: 'dim' }]
      : [{ text: 'next ', tone: 'dim' }, { text: next, tone: 'text' }]

  return [first, fit(second, cells)]
}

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
