require "./tasks"

module Burl
  # Where a view read a line: which note, which line of
  # `Blocks.split(body)`, and the exact bytes on it at the time.
  #
  # ## Why it is not `TaskWrite::Address` any more
  #
  # It was, and a type with **three consumers should not live inside
  # one of them**. `TaskWrite` writes through it, `Search.reresolve`
  # resolves through it, and `Burl::UI::Results::Row` carries it so a
  # click can jump — and on two of those three, naming a reader's
  # address after the *writer* is simply wrong. Moved on 2026-09-10
  # (#498), with no alias left behind: a rename that leaves both names
  # reachable has not renamed anything.
  #
  # ## `text` is here for readers as much as for writers
  #
  # `{note_id, line}` is the MCP tools' contract and goes stale the
  # moment a line is inserted above it, silently. `task_write.cr`
  # argues what that costs a *write* — a tick through a stale address
  # completes the wrong task, a quadrant drag rewrites the wrong
  # `ike:` pair. It costs a **read** the same thing one step earlier:
  # a search result held in the CONTEXT pane outlives plenty of edits,
  # and a click through a stale address opens the wrong line.
  #
  # So the third field is the guard, and it is what makes the address
  # self-checking rather than merely descriptive: whoever holds one
  # can ask `TaskWrite.locate` whether it still names what it named,
  # and get the same answer whether they meant to write or to jump.
  # That single rule is #498's other commit, and this shared home is
  # what that commit made obvious.
  record LineAddress, note_id : Int64, line : Int32, text : String do
    # The address `task` was read at.
    #
    # `text` is `Task#raw` — `todo.to_line` for a todotxt task —
    # which `Burl::Tasks` documents as byte-identical to the body's
    # own line until something changes a field.
    def self.of(task : Tasks::Task) : LineAddress
      new(task.note_id, task.line, task.raw)
    end
  end
end
