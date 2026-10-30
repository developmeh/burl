// Which of the mod's burl reads reached the engine after the hook that
// started them had returned. In a seat that asks before tools such a read is
// put to the person as a permission dialog, because the mod's own tool.check
// allows its reads only while one of its hooks runs (register.tsx,
// readWithin). The kit does not model that: under `claude plugin test` a late
// `$.mcp.call` still carries the mod as its `next.origin` and is answered
// like any other (measured 2026-10-30, Claude Code 2.1.312, with
// `void readNotes($)` in `/burl-fleet`'s hook).
//
// So a test raises each dispatch through `within`, and the burl stub reports
// every call it is sent through `arrived`. A call that arrives while no
// dispatch is open is late. The window closes when the test's await of the
// dispatch resumes, a step after the hook returned, so a call sent in that
// step reads as inside.
export class HookWindow {
  private open = 0
  readonly late: string[] = []

  // Arrow properties, so a test can take them off the window by name.
  within = async <T,>(dispatch: () => Promise<T>): Promise<T> => {
    ++this.open
    try {
      return await dispatch()
    } finally {
      --this.open
    }
  }

  arrived = (call: string) => {
    if (this.open === 0) this.late.push(call)
  }
}
