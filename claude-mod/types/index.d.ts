// The seat's binding to its todo note: which note, read off burl when the
// model called bind_todo, and the worktree its builds run in.
export type Binding = {
  noteId: number
  title: string
  lane: string
  worktree: string | null
  boundAt: number
}

declare module 'claude-code' {
  interface PluginState {
    burl: { binding: Shaped<Binding | null> }
  }
}
