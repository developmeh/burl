require "todotxt"

module Burl
  # The Eisenhower quadrant a todo.txt task is in, and the whole of what
  # burl knows about it (ticket #325).
  #
  # ## The key is `ike:`, after "I Like Ike"
  #
  # Dwight Eisenhower's 1952 campaign slogan, and it is the key *and*
  # the mnemonic in one: the slogan tells you what the key is called and
  # the key tells you which matrix this is. A line reads
  #
  #     (A) Ship the release due:2026-09-04 ike:do
  #     (A) Write the ADR ike:schedule
  #     (C) Answer the survey ike:delegate
  #     (C) Tidy the bench dir ike:drop
  #
  # and the *values* carry the meaning, which is the property that makes
  # a three-letter key affordable. `ike:schedule` reads perfectly well
  # without knowing who Ike was, in a way `ike:2` would not -- so the
  # key is only a namespace, and it fits burl's existing family on
  # length beside `due`, `rec`, `id` and `tkt`.
  #
  # Rejected, with reasons, so they are not re-proposed: `q:`, because a
  # single letter is the most likely key some other todo.txt tool has
  # already claimed; `quad:`, the runner-up and a real candidate, since
  # "quadrant" is the term both Eisenhower's matrix and Covey's Time
  # Management Matrix use, lost on length; `eis:`, undecodable in a raw
  # file. The accepted cost is that `ike:` means nothing to somebody
  # else reading the text -- which is a person who would ask, and one
  # line of documentation answers it. ADR-0034 is that line.
  #
  # ## `drop`, not `delete`
  #
  # Eisenhower's fourth quadrant is canonically *Delete*, and burl has
  # real delete verbs -- `burl_note_delete`, `burl_task_delete`,
  # `Notes#delete` -- so a value spelled `delete` sitting beside them
  # would be ambiguous in review and in conversation. `drop` means the
  # same thing and cannot be confused with an operation.
  #
  # ## The pair IS the quadrant
  #
  # Not derived from `priority` and `due:` with the pair as an override.
  # That was proposed and rejected: two encodings that can disagree is
  # the failure #291 was careful to avoid, and one of them would have to
  # win silently. So `#of` reads one token and nothing else, and
  # **priority and `due:` stay independent** -- `(A) ... ike:drop` is
  # not a contradiction, because priority is ordering and the quadrant
  # is triage. Nothing here syncs them and nothing should be added that
  # does.
  #
  # ## Where this module is, and where it deliberately is not
  #
  # In `burl-backend` rather than in the `todotxt` shard, because this
  # is burl's vocabulary and not the format's: todo.txt says a line may
  # carry `key:value` pairs and says nothing whatever about what any key
  # means. The shard stays the grammar and this is one application of
  # it -- the same division `Burl::TaskDates` already keeps for `due:`.
  #
  # Not in `ui/` either, even though the matrix is drawn there, for the
  # reason `Burl::Tasks` is not: reading a quadrant off a line is a
  # question `burl-mcp` can be asked as easily as a renderer can, and
  # the answer must not be able to differ between them.
  module Ike
    # The pair's key. One place, because the reader, the writer and the
    # documentation all have to agree byte for byte about it.
    KEY = "ike"

    # The four actions, in Eisenhower's own order: do it, schedule it,
    # delegate it, drop it. That order is not decoration -- it is what
    # `#index` reports and what the matrix lays out, reading urgent to
    # not-urgent left to right and important to not-important top to
    # bottom, which is the arrangement every drawing of this matrix
    # since 1954 has used.
    DO       = "do"
    SCHEDULE = "schedule"
    DELEGATE = "delegate"
    DROP     = "drop"

    # The set, in that order, and the only place it is written down.
    # Anything enumerating quadrants derives from this: a fifth would be
    # a decision rather than a copy somebody forgot to update.
    QUADRANTS = [DO, SCHEDULE, DELEGATE, DROP]

    # Which quadrant this line is in, or `nil` for a line that carries
    # no `ike:` pair -- or carries one this build does not recognise.
    #
    # **Unrecognised is the same answer as absent, deliberately.**
    # `ike:someday` is a value somebody's other tool could write, and a
    # matrix with a fifth quadrant nobody chose is worse than a task
    # that simply is not drawn. The text keeps whatever it said; the
    # view declines to place it. That is the same tolerance
    # `#todo_priority_options` shows a `(F)` -- burl reports what the
    # line holds and never rewrites it to fit a list.
    def self.of(todo : Todotxt::TodoLine) : String?
      value = todo.pairs[KEY]?
      return nil unless value
      QUADRANTS.includes?(value) ? value : nil
    end

    # :ditto:
    def self.of(line : String) : String?
      of(Todotxt.parse_line(line))
    end

    # Where in `QUADRANTS` this line sits, or `nil` for an unassigned
    # one. The index rather than the string, for the caller that is
    # about to put it in a grid.
    def self.index(todo : Todotxt::TodoLine) : Int32?
      value = of(todo)
      value ? QUADRANTS.index(value) : nil
    end

    # Is this a value the matrix can place?
    def self.quadrant?(value : String?) : Bool
      !!value && QUADRANTS.includes?(value)
    end

    # This line moved into `quadrant`, or taken out of the matrix
    # entirely when `quadrant` is `nil`.
    #
    # `TodoLine#with_pair` does the work, which means removal takes
    # *every* `ike:` token off the line rather than the first -- its
    # documented contract, and the right one here: a line somehow
    # carrying two quadrants is in none of them as far as `#of` is
    # concerned, and half-clearing it would leave that true.
    #
    # An unknown value is refused rather than written. This is the one
    # place burl produces the token, so it is the one place that can
    # keep `#of`'s tolerance from becoming a way to *create* a fifth
    # quadrant by accident -- reading somebody else's `ike:someday` and
    # writing burl's own are different acts, and only the second is this
    # module's responsibility.
    def self.assign(todo : Todotxt::TodoLine, quadrant : String?) : Todotxt::TodoLine
      if quadrant && !quadrant?(quadrant)
        raise ArgumentError.new("burl: #{quadrant.inspect} is not an Eisenhower quadrant")
      end
      todo.with_pair(KEY, quadrant)
    end

    # What a quadrant is called on screen: the value in capitals, which
    # is what every other label in the CONTEXT column is.
    #
    # A method rather than a second list beside `QUADRANTS`, for
    # `TODO_PRIORITY_LABELS`' reason one shard up: a label that *is* its
    # value derived from the value makes the drift unrepresentable
    # rather than merely detected. The day a quadrant needs a label its
    # value does not contain is the day this stops being derivable, and
    # that day should be a decision.
    def self.label(quadrant : String) : String
      quadrant.upcase
    end
  end
end
