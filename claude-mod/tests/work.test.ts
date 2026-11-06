import { describe, expect, test } from 'claude-code/testing'

import { cellsOf } from '../hooks/band'
import { sliceRefOf } from '../hooks/todo'
import { unboundRows, type WorkInput, workRows, wrap } from '../hooks/work'

const text = (rows: { text: string }[][]) => rows.map(runs => runs.map(run => run.text).join(''))

// Note 831 as the seat frames draw it (REVIEW 841): three of six done, read
// 2 s ago, tags and pairs dropped.
const LINES = [
  { done: true, text: "Read the image-scale row, its keyboard verbs, the step constant and settings.cr's comment; read raygui's GuiSpinner and GuiValueBox for editMode false" },
  { done: true, text: 'Measure on a real display at ac839e92: spinner up and down, the keyboard verbs, from 50 and from 55; a click and typing in the value box' },
  { done: true, text: "One stepping function per the ruling (snap to the next 10 in the arrow's direction), used by the spinner and the verbs; spec on it" },
  { done: false, text: "Correct settings.cr's comment; real-display pass green; gates incl. burl-gl-primitives; full check; one commit with the #467 trailer; sha to burl-fb" },
  { done: false, text: 'burl-p5-467 (2026-10-29, for burl-35): rebase onto 53b9474e; lint, format, arch gates; predict movers + just goldens; real-display pass incl. no-input control; mutation red; full check via slot; squash; sha+tree+exit line to burl-35' },
  { done: false, text: 'Combined run, fold this note, handoff' },
]
const AT_831: WorkInput = {
  owner: 'Paul',
  name: 'burl-p5-467',
  pane: '5',
  lane: 'lane-467',
  todoTitle: 'TODO lane-467 (2026-10-18)',
  slice: { title: 'BUG 467 -- the image-scale spinner and its keyboard verbs step by the same 10', noteId: 829, planId: 285 },
  count: { done: 3, total: 6, readAt: 0 },
  lines: LINES,
  now: 2_000,
  staleSince: null,
}

describe('workRows', () => {
  // seat-narrow.svg draws the dock 47 cells inside, at 110 columns.
  test('reads as seat-narrow.svg, cell for cell, with open lines capped at two rows', () => {
    expect(text(workRows(AT_831, 47))).toEqual([
      'burl-p5-467 | lane-467 | pane 5',
      '',
      'BUG 467 -- the image-scale spinner and its',
      'keyboard verbs step by the same 10',
      'plan 285 | note 829',
      '-'.repeat(47),
      'TODO lane-467 (2026-10-18)       ###... 3/6 2s',
      'x Read the image-scale row, its keyboard verbs~',
      'x Measure on a real display at ac839e92:~',
      'x One stepping function per the ruling (snap t~',
      "o Correct settings.cr's comment; real-display",
      '  pass green; gates incl. burl-gl-primitives;~',
      'o burl-p5-467 (2026-10-29, for burl-35): rebase',
      '  onto 53b9474e; lint, format, arch gates;~',
      'o Combined run, fold this note, handoff',
      '-'.repeat(47),
      'counts re-read after each turn; age is since r~',
    ])
  })

  // The dock measured 51 cells at 117 columns and 48 at 110 (plan 836, S3).
  test('keeps every row inside the dock at the measured widths and narrower', () => {
    for (const cells of [51, 48, 30, 12]) {
      for (const row of text(workRows({ ...AT_831, todoTitle: '漢字'.repeat(30) }, cells))) {
        expect(cellsOf(row)).toBeLessThanOrEqual(cells)
      }
    }
  })

  test('gives an open line three rows from 50 cells and two below', () => {
    const rowsOf = (cells: number) => text(workRows({ ...AT_831, lines: LINES.slice(4, 5) }, cells)).filter(row => /^(o | {2})/.test(row))

    expect([rowsOf(51).length, rowsOf(50).length, rowsOf(49).length]).toEqual([3, 3, 2])
  })

  test('says stale since the last good read in place of the age', () => {
    const todo = text(workRows({ ...AT_831, staleSince: 0 }, 51))[6]

    expect(todo).toMatch(/ 3\/6 stale since \d\d:\d\d:\d\d$/)
  })

  test('says reading in place of the count and lines before the first read', () => {
    const rows = text(workRows({ ...AT_831, count: null, lines: null }, 51))

    expect(rows.slice(5, 7)).toEqual(['-'.repeat(51), 'reading TODO lane-467 (2026-10-18)...'])
    expect(rows.some(row => row.startsWith('o '))).toBe(false)
  })

  test('marks every line done, and nothing else, when all are done', () => {
    const rows = text(workRows({ ...AT_831, count: { done: 6, total: 6, readAt: 0 }, lines: LINES.map(line => ({ ...line, done: true })) }, 51))

    expect(rows.filter(row => row.startsWith('x ')).length).toBe(6)
    expect(rows[6]).toMatch(/###### 6\/6 2s$/)
  })

  test('drops the slice block for a TODO with no slice, and names a plan alone when the slice is the plan', () => {
    const none = text(workRows({ ...AT_831, slice: null }, 51))
    const plan = text(workRows({ ...AT_831, slice: { title: 'PLAN -- a burl mod', noteId: 836, planId: 836 } }, 51))

    expect(none.slice(0, 3)).toEqual(['burl-p5-467 | lane-467 | pane 5', '', '-'.repeat(51)])
    expect(plan.slice(2, 4)).toEqual(['PLAN -- a burl mod', 'plan 836'])
  })

  // Live at 110x31: a title exactly as long as its room ran into the bar.
  test('keeps a space between the TODO title and the bar when the title fills its room', () => {
    const row = text(workRows({ ...AT_831, todoTitle: 'TODO lane-scratch-s3 (2026-10-30)', count: { done: 2, total: 3, readAt: 0 }, now: 12_000 }, 48))[6]

    expect(row).toBe('TODO lane-scratch-s3 (2026-10-3~ ####.. 2/3 12s')
  })

  // burl-support's break pass (H1): a header that filled its room dropped
  // the pane with no mark, and could end on a bare separator.
  test('ends a header that does not fit in ~, never on a separator', () => {
    const lane = 'lane-stub-with-a-rather-long-todo-title'
    const header = (name: string, cells: number) => text(workRows({ ...AT_831, name, lane, pane: '1' }, cells))[0]

    expect(header('cwd-37', 51)).toBe(`cwd-37 | ${lane}~`)
    expect(header('cwd-6a', 48)).toBe(`cwd-6a | ${lane.slice(0, -1)}~`)
  })

  test('leaves the name and the pane out of the header when the seat has neither', () => {
    expect(text(workRows({ ...AT_831, name: null, pane: null }, 51))[0]).toBe('lane-467')
  })
})

describe('unboundRows', () => {
  // Less the frame's line about burl_task_*, which Paul ruled dropped (plan
  // 836, S3 review item 1): nothing but bind_todo binds a seat.
  // REVIEW 1166 item 4: the coordinator and support-seat lines are gone,
  // for everyone, as work-stranger-unbound.svg draws it.
  test('reads as work-stranger-unbound.svg, without the burl_task_* line', () => {
    expect(text(unboundRows({ name: 'burl-p0-support', pane: '0' }, 50))).toEqual([
      'burl-p0-support | pane 0',
      '',
      'No todo note is bound to this session.',
      '',
      'It binds when its model calls the tool',
      '  bind_todo <note id>',
      '',
      'Ask the model to call it with the id of a',
      'todo.txt note in your notebook.',
    ])
  })
})

describe('wrap', () => {
  test('breaks a word longer than the row inside it, and ends a cut text in ~', () => {
    expect(wrap('abcdefghij klm', 4, 2)).toEqual(['abcd', 'efg~'])
    expect(wrap('ab cd', 5, 1)).toEqual(['ab cd'])
    expect(wrap('ab cd ef', 5, 1)).toEqual(['ab c~'])
  })
})

describe('sliceRefOf', () => {
  const path = (...titles: string[]) => titles.map((title, id) => ({ id, title }))

  test('names the slice above the LANES note and the plan above it', () => {
    expect(sliceRefOf(path('Work', 'PLAN -- x', 'BUG y', 'LANES -- y', 'TODO lane-y'))).toEqual({ title: 'BUG y', noteId: 2, planId: 1 })
  })

  test('names a plan as its own slice for a TODO filed under it, and no plan where none is above', () => {
    expect(sliceRefOf(path('Work', 'PLAN -- x', 'TODO lane-x'))).toEqual({ title: 'PLAN -- x', noteId: 1, planId: 1 })
    expect(sliceRefOf(path('Work', 'BUG y', 'TODO lane-y'))).toEqual({ title: 'BUG y', noteId: 1, planId: null })
    expect(sliceRefOf(path('TODO lane-root'))).toBeNull()
  })
})

// seat-check.svg: the seat's own check holds slot4, 4:12 in.
describe('the amber row (plan 836, slice S5)', () => {
  const CHECKING: WorkInput = {
    ...AT_831,
    now: 252_000,
    ownSlot: { label: 'full check', lock: 'slot4', since: 0, command: 'just check' },
  }

  test('sits under the header and over the slice, as seat-check.svg draws it', () => {
    expect(text(workRows(CHECKING, 50)).slice(0, 4)).toEqual([
      'burl-p5-467 | lane-467 | pane 5',
      '> full check | slot4 | 4:12 | just check',
      '',
      'BUG 467 -- the image-scale spinner and its',
    ])
    expect(workRows(CHECKING, 50)[1]?.[0]?.tone).toBe('warn')
  })

  test('is cut with ~ in a narrow dock', () => {
    const row = text(workRows(CHECKING, 30))[1]

    expect(row).toBe('> full check | slot4 | 4:12 |~')
    expect(cellsOf(row ?? '')).toBe(30)
  })

  test('is absent when the seat holds no slot', () => {
    expect(text(workRows({ ...CHECKING, ownSlot: null }, 50))[1]).toBe('')
  })
})
