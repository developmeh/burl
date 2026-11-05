// The seat's binding to its todo note: which note, read off burl when the
// model called bind_todo, and the worktree its builds run in.
export type Binding = {
  noteId: number
  title: string
  lane: string
  worktree: string | null
  boundAt: number
}

// What a lane is waiting on (slice S7): a burl question it bound by link, or
// a free-text reason. `id` is the `w<n>` wait_on answered with.
export type QuestionWait = {
  kind: 'question'
  id: string
  noteId: number
  // The question's heading line, as burl_question_ask's `ask.stable_id`.
  stableId: string
  title: string
  noteTitle: string
}
export type TextWait = { kind: 'text'; id: string; text: string }
export type Wait = QuestionWait | TextWait

// The waits a session holds, and the number the next one is given; `w<n>`
// is never reused within a session, so a stale id cannot name a new wait.
export type Waits = { waits: Wait[]; nextId: number }

declare module 'claude-code' {
  interface PluginState {
    burl: { binding: Shaped<Binding | null>; waits: Shaped<Waits> }
  }
}
