// What the status line says about a bound todo note, kept apart from the
// hooks so a spec can drive it with fixed times.

// `TODO lane-467 (2026-10-18)` is shown as `lane-467`: the lane is the
// title less its `TODO ` and its trailing date, which every lane note
// carries by the Plans guidance's naming.
export function laneOf(title: string): string {
  const lane = title.replace(/^TODO\s+/, '').replace(/\s*\(\d{4}-\d{2}-\d{2}\)\s*$/, '')

  return lane === '' ? title : lane
}

export function formatAge(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000))
  if (seconds < 60) return `${seconds}s`
  const minutes = Math.floor(seconds / 60)
  if (minutes < 60) return `${minutes}m`

  return `${Math.floor(minutes / 60)}h`
}

// Local wall-clock time, HH:MM:SS, for "stale since". A clock time rather
// than an age, so it does not move while the read stays stuck.
export function formatClock(epochMs: number): string {
  const at = new Date(epochMs)
  const two = (n: number) => String(n).padStart(2, '0')

  return `${two(at.getHours())}:${two(at.getMinutes())}:${two(at.getSeconds())}`
}

export type Count = { done: number; total: number; readAt: number }

// What every surface says of a lane with waits bound (slice S7), `owner`
// being waitOwnerOf's answer.
export const waitingText = (count: number, owner: string) => `waiting on ${owner} (${count})`

// `<lane> <done>/<total> <age>`; `stale since <time>` replaces the age
// while a read has been pending past one tick (plan 836, slice S1). A lane
// waiting on anything adds ` | waiting on <owner> (N)` (slice S7).
export function statusText(
  lane: string,
  count: Count | null,
  now: number,
  staleSince: number | null,
  waiting: number,
  owner: string,
): string {
  const waits = waiting > 0 ? ` | ${waitingText(waiting, owner)}` : ''
  if (count === null) {
    return (staleSince === null ? `${lane} reading...` : `${lane} ?/? no read yet`) + waits
  }
  const tally = `${lane} ${count.done}/${count.total}`

  return (staleSince === null
    ? `${tally} ${formatAge(now - count.readAt)}`
    : `${tally} stale since ${formatClock(count.readAt)}`) + waits
}

// A todo line as the band's second row and the fleet board's `next` row
// show it: the text without its priority, its +tags or its key:value pairs,
// which are the line's metadata rather than what it asks for. `pairs` is
// the server's own reading of the line, so a word with a colon in it that
// is not a pair is kept.
export function nextLineOf(task: { text?: string; pairs?: Record<string, string> }): string {
  const pairs = task.pairs ?? {}

  return (task.text ?? '')
    .replace(/^\([A-Z]\)\s+/, '')
    .split(/\s+/)
    .filter(word => {
      if (/^\+\S/.test(word)) return false
      const colon = word.indexOf(':')
      return colon <= 0 || !Object.hasOwn(pairs, word.slice(0, colon))
    })
    .join(' ')
    .trim()
}

// The slice a lane's todo note works, as the band names it: the nearest
// note above it that is not a `LANES --` note. A TODO filed under
// `LANES -- <slice>` names that slice, and one filed directly under a plan
// names the plan. `path` is burl_ancestors' answer, root first, ending with
// the note itself; null for a note with nothing above it.
export function sliceOf(path: readonly { title: string }[]): string | null {
  return path[sliceIndex(path)]?.title ?? null
}

function sliceIndex(path: readonly { title: string }[]): number {
  return path.slice(0, -1).findLastIndex(note => !/^LANES --/.test(note.title))
}

// The slice as the work pane names it: its title and id, and the nearest
// `PLAN --` note at or above it. That is the slice itself for a TODO filed
// directly under a plan, and null for a slice under no plan.
export function sliceRefOf(
  path: readonly { id: number; title: string }[],
): { title: string; noteId: number; planId: number | null } | null {
  const at = sliceIndex(path)
  const slice = path[at]
  if (slice === undefined) return null
  const plan = path.slice(0, at + 1).findLast(note => /^PLAN --/.test(note.title))

  return { title: slice.title, noteId: slice.id, planId: plan?.id ?? null }
}
