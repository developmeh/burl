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

// `<lane> <done>/<total> <age>`; `stale since <time>` replaces the age
// while a read has been pending past one tick (plan 836, slice S1).
export function statusText(
  lane: string,
  count: Count | null,
  now: number,
  staleSince: number | null,
): string {
  if (count === null) {
    return staleSince === null ? `${lane} reading...` : `${lane} ?/? no read yet`
  }
  const tally = `${lane} ${count.done}/${count.total}`

  return staleSince === null
    ? `${tally} ${formatAge(now - count.readAt)}`
    : `${tally} stale since ${formatClock(count.readAt)}`
}
