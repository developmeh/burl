import { describe, expect, test } from 'claude-code/testing'

import { type BandInput, bandRows, bar, cellsOf, cut } from '../hooks/band'
import { nextLineOf, sliceOf } from '../hooks/todo'

const text = (runs: { text: string }[]) => runs.map(run => run.text).join('')
const cells = (runs: { text: string }[]) => cellsOf(text(runs))

// Note 831 as seat-band.svg draws it (REVIEW 841): three of six done, the
// fourth line next, read 2 s ago.
const SLICE = 'BUG 467 -- the image-scale spinner and its keyboard verbs step by the same 10'
const LINE =
  "Correct settings.cr's comment; real-display pass green; gates incl. burl-gl-primitives; full check; one commit with the #467 trailer; sha to burl-fb"
const AT_831: BandInput = {
  owner: 'Paul',
  lane: 'lane-467',
  slice: SLICE,
  count: { done: 3, total: 6, readAt: 0 },
  next: LINE,
  now: 2_000,
  staleSince: null,
}

describe('bandRows', () => {
  // 117 columns less the engine's five for its [-].
  test('reads as seat-band.svg in a 117-column seat', () => {
    const [first, second] = bandRows(AT_831, 112)

    expect(text(first)).toBe(`lane-467 | ${SLICE} ###... 3/6 2s`)
    expect(text(second)).toBe(`next ${LINE.slice(0, 106)}~`)
    expect([...text(second)]).toHaveLength(112)
  })

  test('reads next (none) when every line is done, as seat-band-alldone.svg', () => {
    const [first, second] = bandRows({ ...AT_831, count: { done: 6, total: 6, readAt: 0 }, next: null }, 112)

    expect(text(first)).toBe(`lane-467 | ${SLICE} ###### 6/6 2s`)
    expect(text(second)).toBe('next (none)')
  })

  // An 80-column pane gives the band 75.
  test('stays two rows at 80 columns, each cut with ~ to fit', () => {
    const [first, second] = bandRows(AT_831, 75)

    expect(text(first)).toBe(`lane-467 | ${SLICE.slice(0, 49)}~ ###... 3/6 2s`)
    expect([...text(first)]).toHaveLength(75)
    expect(text(second)).toBe(`next ${LINE.slice(0, 69)}~`)
    expect([...text(second)]).toHaveLength(75)
  })

  test('never draws a row wider than the band, however narrow', () => {
    for (const cells of [1, 5, 12, 20, 30]) {
      for (const row of bandRows(AT_831, cells)) {
        expect([...text(row)].length).toBeLessThanOrEqual(cells)
        expect(text(row)).toContain('~')
      }
    }
  })

  test('says stale since the last good read in place of the age', () => {
    const [first] = bandRows({ ...AT_831, staleSince: 0 }, 112)

    expect(text(first)).toMatch(/ 3\/6 stale since \d\d:\d\d:\d\d$/)
  })

  test('names no slice for a TODO without a grandparent', () => {
    const [first] = bandRows({ ...AT_831, slice: null }, 112)

    expect(text(first)).toBe('lane-467 ###... 3/6 2s')
  })
})

describe('bar', () => {
  test('fills one # per sixth done, rounded', () => {
    expect([bar(0, 6), bar(3, 6), bar(6, 6), bar(1, 3), bar(0, 0)]).toEqual([
      '......',
      '###...',
      '######',
      '##....',
      '......',
    ])
  })
})

describe('cut', () => {
  test('leaves a text that fits, and ends a cut one with ~', () => {
    expect([cut('abc', 3), cut('abcd', 3), cut('abc', 0)]).toEqual(['abc', 'ab~', ''])
  })
})

describe('nextLineOf', () => {
  test('drops the priority, the +tags and the key:value pairs', () => {
    const task = {
      text: "(B) Correct settings.cr's comment; full check +lane-467 commit:5ae24ad7 due:2026-11-01",
      pairs: { commit: '5ae24ad7', due: '2026-11-01' },
    }

    expect(nextLineOf(task)).toBe("Correct settings.cr's comment; full check")
  })

  test('keeps a word with a colon that the server did not read as a pair', () => {
    expect(nextLineOf({ text: 'Read note:12 first +lane-x', pairs: {} })).toBe('Read note:12 first')
  })
})

describe('cellsOf', () => {
  test('counts a wide character or an emoji as two cells and a combining mark as none', () => {
    expect([cellsOf('abc'), cellsOf('漢字'), cellsOf('ｱＡ'), cellsOf('é'), cellsOf('🙂'), cellsOf('·…')]).toEqual([
      3, 4, 3, 1, 2, 2,
    ])
  })

  // Widths as tmux 3.6a draws them (burl-support's ruler, 2026-10-30).
  test('counts a narrow character made an emoji by U+FE0F as two cells', () => {
    expect([cellsOf('⚠'), cellsOf('⚠️'), cellsOf('❤️ x'), cellsOf('\u{1f389}️')]).toEqual([
      1, 2, 4, 2,
    ])
  })
})

describe('bandRows in wide characters', () => {
  // burl-support's break pass: a CJK lane and slice lost the count and age
  // to the engine's own cut when widths were counted in characters.
  const WIDE: BandInput = { ...AT_831, lane: '漢字レーン', slice: '漢字'.repeat(40), next: '漢字'.repeat(40) }

  test('keeps the count and age when the slice holds warning signs written with U+FE0F', () => {
    const [first] = bandRows({ ...AT_831, slice: `SLICE ${'⚠️ '.repeat(40)}` }, 112)

    expect(cells(first)).toBeLessThanOrEqual(112)
    expect(text(first)).toMatch(/~ ###\.\.\. 3\/6 2s$/)
  })

  for (const width of [112, 73]) {
    test(`keeps the count and age at ${width} cells, the slice giving up its room`, () => {
      const [first, second] = bandRows(WIDE, width)

      expect(cells(first)).toBeLessThanOrEqual(width)
      expect(text(first)).toMatch(/~ ###\.\.\. 3\/6 2s$/)
      expect(cells(second)).toBeLessThanOrEqual(width)
      expect(text(second)).toMatch(/~$/)
    })
  }
})

describe('sliceOf', () => {
  test('names the note above a LANES note, or the plan a TODO sits directly under', () => {
    const t = (...titles: string[]) => titles.map(title => ({ title }))

    expect([
      sliceOf(t('Work', 'Plans', 'Active', 'PLAN x', 'BUG y', 'LANES -- y', 'TODO lane-y')),
      sliceOf(t('Work', 'Plans', 'Active', 'PLAN x', 'TODO lane-x')),
      sliceOf(t('TODO lane-root')),
    ]).toEqual(['BUG y', 'PLAN x', null])
  })
})

describe('nextLineOf on a word that names an Object member', () => {
  test('keeps it, since the server read no such pair', () => {
    expect(nextLineOf({ text: 'Fix constructor:a:b now', pairs: {} })).toBe('Fix constructor:a:b now')
  })
})
