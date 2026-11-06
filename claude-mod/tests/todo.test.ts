import { describe, expect, test } from 'claude-code/testing'

import { formatClock, laneOf, statusText } from '../hooks/todo'

describe('laneOf', () => {
  test('drops the TODO and the date', () => {
    expect(laneOf('TODO lane-scratch (2026-10-29)')).toBe('lane-scratch')
  })

  test('keeps a title with neither', () => {
    expect(laneOf('Groceries')).toBe('Groceries')
  })
})

describe('statusText', () => {
  const count = { done: 1, total: 3, readAt: 60_000 }

  test('reads <lane> <done>/<total> <age>', () => {
    expect(statusText('lane-scratch', count, 60_000 + 95_000, null, 0, 'Paul')).toBe('lane-scratch 1/3 1m')
  })

  test('reads stale since the last good read while one is pending', () => {
    expect(statusText('lane-scratch', count, 200_000, 70_000, 0, 'Paul')).toBe(
      `lane-scratch 1/3 stale since ${formatClock(60_000)}`,
    )
  })
})
