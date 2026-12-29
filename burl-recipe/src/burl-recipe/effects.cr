require "json"

module BurlRecipe
  # What a verb does, as a run keeps it (plan 430, RL3c1). These were the
  # backend's `Verbs::Refused`, `Change`, `Preview` and `Done`, moved here
  # word for word so the interpreter can carry them; the backend names them
  # through aliases, so every verb and tool reads as before.

  # A refusal a caller can act on: a missing argument, a note that does
  # not exist, a note already archived. The MCP turns it into a tool
  # failure with this message; the app shows it in the footer.
  class Refused < Exception
  end

  # What a step needs is not in the note, such as a table by its name. An
  # earlier step may be the one that puts it there, so a preview waits on
  # that step (`Run#place_written`).
  class NotThere < Refused
    # What an `or skip` step says it did not find, after "skipped: ".
    getter said : String

    def initialize(message : String, said : String? = nil)
      super(message)
      @said = said || message.chomp(".")
    end
  end

  # Lines of a note next to each other that a step replaces: those that go,
  # those that come, and the 0-based place of the first in the note as it was.
  record LineRun, line : Int32, went : Array(String), came : Array(String)

  # One change a preview predicts: `field` of note `note_id` goes from
  # `before` to `after`. Fields are `title`, `body`, `parent`,
  # `archived` and `attachment` (a filename leaving, arriving or
  # renamed), and `line`: one line of a body change given whole beside
  # it, `line` being its 0-based number, so a preview can show each
  # line a rewrite touches (plan 430, S1-1) and not only both bodies.
  # `created` and `created attachment` are a note a verb makes, which has
  # no id yet: `note_id` is the existing note it is made under, `before`
  # its path of titles from there, and `after` its body, or the
  # attachment's filename (plan 430, slice 1c). `source` is the note it
  # is copied from, so a preview can say what a new note copies (plan
  # 430, backlog (u)); nil for every other field. `runs` is a `body` change
  # as the lines that differ, `before` and `after` then being nil: a step in
  # a list makes one for each item, and whole notes would fill the memory.
  record Change, note_id : Int64, field : String, before : String?, after : String?,
    line : Int32? = nil, source : Int64? = nil, runs : Array(LineRun)? = nil do
    # A body change's lines that go, or the whole body's.
    def went : Array(String)
      runs.try(&.flat_map(&.went)) || (before || "").split('\n')
    end

    # A body change's lines that come, or the whole body's.
    def came : Array(String)
      runs.try(&.flat_map(&.came)) || (after || "").split('\n')
    end

    # The lines the change adds and takes out. A body given whole is cut
    # down to the run that differs; any other field is its new value and
    # its old one.
    def differing : {Array(String), Array(String)}
      return {[after].compact, [before].compact} unless field == "body"
      if changed = runs
        return {changed.flat_map(&.came), changed.flat_map(&.went)}
      end
      old = before.presence.try(&.split('\n')) || [] of String
      new = after.presence.try(&.split('\n')) || [] of String
      head = 0
      while head < old.size && head < new.size && old[head] == new[head]
        head += 1
      end
      tail = 0
      while tail < old.size - head && tail < new.size - head && old[-1 - tail] == new[-1 - tail]
        tail += 1
      end
      {new[head, new.size - head - tail], old[head, old.size - head - tail]}
    end
  end

  # What running a verb would change. `unpredicted` names, in words,
  # what the run also changes that the preview cannot say in advance,
  # so a preview never reads as complete when it is not. `kept` names
  # what the run looks at and deliberately leaves as it is, and why: a
  # done task task.move does not carry, say. `existing` is the note a
  # verb would have made, when that note is already there: a step with
  # nothing to do still binds it (plan 430, backlog (t)).
  record Preview, changes : Array(Change), unpredicted : Array(String),
    kept : Array(String) = [] of String, existing : Int64? = nil

  # What a verb's `#run` did: the note it acted on, and how to take it
  # back, as JSON a recipe run can keep (plan 430, slice 3).
  #
  # `undo` is `{"wrote": {"<note id>": "<its Merkle hash after the
  # write>"}, "data": {...}}`. `wrote` is how an undo knows nothing has
  # changed since (`Verbs.check!`); `data` is the verb's own and nobody
  # else reads it. It may hold `"touched"` beside them, like `wrote`: the
  # other notes whose hash the run changed, such as each note above one it
  # wrote. Only the undo of a whole run reads it (`Run#undo!`).
  #
  # `item` is the label of the item a set step ran this for (a row's first
  # cell), and nil for any other step (plan 430, RL4; ADR-0064, ruling 8).
  record Done, note : Int64, undo : JSON::Any, item : String? = nil do
    # Each note the run wrote, with its hash right after.
    def wrote : Hash(Int64, String)
      undo["wrote"].as_h.to_h { |id, hash| {id.to_i64, hash.as_s} }
    end

    # Each other note whose hash the run changed, with its hash right after.
    def touched : Hash(Int64, String)
      touched = undo["touched"]?.try(&.as_h?) || return {} of Int64 => String
      touched.to_h { |id, hash| {id.to_i64, hash.as_s} }
    end
  end
end
