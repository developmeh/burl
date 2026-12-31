// Reading the bound note's lines: the whole list, or its first page when
// the answer is too long for a mod's call, and what the band and the work
// pane show of it.

import type { EngineInterface } from 'claude-code'

import { type Answer, callBurl, isInTime } from './call'
import { nextLineOf } from './todo'
import type { WorkLine } from './work'

export type Task = { text?: string; pairs?: Record<string, string>; line?: number; done?: boolean }
export type TaskList = {
  open: { count: number; tasks: Task[]; truncated?: boolean }
  done: { count: number; tasks: Task[]; truncated?: boolean }
}

// The band's second row: the first open line, or null when none is open.
// A list read with a `limit` still lists the first open line first.
export function nextOf(list: TaskList): string | null {
  const first = list.open.tasks[0]

  return list.open.count === 0 || first === undefined ? null : nextLineOf(first)
}

// The work pane's lines: open and done merged back into the note's order,
// each shown as the band shows its next line. A list read as a first page has
// nothing past its last task, so the lines stop there and show no gap.
export function linesOf(list: TaskList): WorkLine[] {
  const end = Math.min(...[list.open, list.done].filter(one => one.truncated).map(one => one.tasks.at(-1)?.line ?? 0))

  return [...list.open.tasks.map(task => ({ task, done: false })), ...list.done.tasks.map(task => ({ task, done: true }))]
    .filter(({ task }) => (task.line ?? 0) <= end)
    .sort((a, b) => (a.task.line ?? 0) - (b.task.line ?? 0))
    .map(({ task, done }) => ({ done, text: nextLineOf(task) }))
}

// Claude Code gives a mod's call an error in words in place of an answer too
// long for it (measured on 2.1.354: 74,388 characters arrive, 106,150 do not;
// a person can set the limit).
const TOO_LONG = /exceeds maximum allowed tokens/
// How many tasks of each list a full read asks for: every one, then a first
// page, smaller until the answer arrives.
const PAGE_SIZES = [2000, 60, 25, 8, 1] as const
// The note whose full read was too long, and the step it has got to, so the
// next read does not ask for what was already too long.
let paged: { noteId: number; step: number } | null = null

// Every line of a note, open and done, or its first page. A further try is
// sent only while there is time inside the hook (CALL_MARGIN_MS).
export async function readLines($: EngineInterface, noteId: number, deadline: number): Promise<Answer> {
  let step = paged?.noteId === noteId ? paged.step : 0
  for (;;) {
    const list = await callBurl($, 'burl_task_list', { note_id: noteId, include_done: true, limit: PAGE_SIZES[step] })
    if (list.ok || !TOO_LONG.test(list.text) || step === PAGE_SIZES.length - 1) return list
    step += 1
    paged = { noteId, step }
    if (!(await isInTime($, deadline))) return list
  }
}

// A bind reads its note from the top: nothing remembered from the last one.
export function forgetPaging() {
  paged = null
}
