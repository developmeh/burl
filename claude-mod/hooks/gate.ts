// At most one of the mod's calls to a burl-mcp server is in flight.
// burl-mcp reads one request at a time (backend/src/burl/mcp/server.cr,
// `run`), and `$.mcp.call` takes no timeout, so a call that never returns
// would otherwise have every later tick queue another behind it. A caller
// that finds the gate held is turned away, not queued.
export class OneInFlight {
  private pendingSince: number | null = null

  // When the call now in flight was sent, or null when none is.
  get since(): number | null {
    return this.pendingSince
  }

  // Runs `call` unless one is already in flight, in which case it answers
  // `{ busy: since }` without calling.
  async run<T>(
    now: number,
    call: () => Promise<T>,
  ): Promise<{ value: T } | { busy: number }> {
    if (this.pendingSince !== null) return { busy: this.pendingSince }
    this.pendingSince = now
    try {
      return { value: await call() }
    } finally {
      this.pendingSince = null
    }
  }
}
