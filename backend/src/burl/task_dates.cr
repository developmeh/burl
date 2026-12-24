require "todotxt"

module Burl
  # ADR-0031, in one place: **burl retains a creation date on every task
  # line it writes.**
  #
  # The `todotxt` shard deliberately picks no dates — the format makes
  # the creation date optional, `#completed` adds nothing a line did not
  # already carry, and a library whose contract is
  # `parse_line(s).to_line == s` is right to leave it there. This module
  # is the other half: burl's own policy, sitting on top of a conforming
  # reader, and it lives in `backend/` rather than beside either caller
  # because there are two of them. `burl-mcp`'s `burl_task_create` and
  # the UI's body editor both write task lines, and a policy spelled
  # twice is a policy that can disagree with itself about a date.
  #
  # It is three functions and no state on purpose. Nothing here decides
  # *when* a line is written — that is the caller's gesture, and the
  # boundaries in rule 4 of the ADR (never on a read, never on a
  # whole-body replace) are properties of which call sites exist, not of
  # anything this module could check.
  module TaskDates
    # The date to stamp for a task being written now.
    #
    # `Time.local`, not `Time.utc`, and the same choice
    # `App#toggle_todo!` already makes about the completion date: a task
    # typed at 11pm was created today, in the timezone of the person who
    # typed it. A creation date that disagreed with the completion date
    # of the same line about which day it is would be worse than either.
    def self.today(now : Time = Time.local) : String
      now.to_s("%Y-%m-%d")
    end

    # *todo* ticked or unticked, the one way burl does it: a completed line
    # carries both dates (ADR-0031 rule 1), and opening it again takes the
    # completion date and leaves the creation date. A line that is already
    # *done* comes back as it is.
    #
    # *created* is the date for a line that has none, and each caller says
    # where it comes from: a gesture on a known line reads its id (rule 3,
    # `.minted_on?`); the MCP task tools pass *on*, since rule 3 does not
    # bind them.
    def self.tick(todo : Todotxt::TodoLine, done : Bool, on : String, created : String) : Todotxt::TodoLine
      return todo if todo.done == done
      return todo.reopened unless done
      stamp(todo, created).completed(on: on)
    end

    # *todo* with *on* as its creation date, or *todo* unchanged.
    #
    # Unchanged in two cases, and the second is the interesting one:
    #
    #   * **It already has one.** A caller's date wins over burl's
    #     clock — the whole rule is that a task keeps the date it was
    #     created on, and a line arriving with one has already answered
    #     the question.
    #   * **The stamp would not read back.** todo.txt gives a completed
    #     line two date slots in a fixed order, completion first, so a
    #     line that says `x Buy milk` — done, with no completion date,
    #     which the format permits and files contain — would emit
    #     `x 2026-09-02 Buy milk` and parse back as a *completion* date.
    #     The line would round-trip through `#to_line` and mean
    #     something else the next time anything read it. Rather than
    #     special-casing that shape, this asks the parser: a stamp is
    #     kept only when reading the result back agrees that *on* is the
    #     creation date.
    #
    # The check is a reparse rather than a rule about `done` and
    # `completion_date` because the parser is the definition of what a
    # line means, and a second copy of its date grammar here is exactly
    # the kind of agreement that rots. It costs one `parse_line` per
    # task burl writes, which is the same order as the parse the caller
    # already did to have a `TodoLine` at all.
    #
    # ## And it will not date a task after its own completion
    #
    # The third refusal, and it is the one a spec found rather than a
    # design: pasting `x 2026-08-22 Email the list` into a note and
    # leaving the editor produced `x 2026-08-22 2026-08-23 Email the
    # list` — a task claiming to have been created the day *after* it
    # was finished. Nothing downstream rejects that; it simply reads as
    # nonsense to whoever looks at the file next.
    #
    # It is a fact about the line rather than a policy, which is why it
    # belongs here and not at a call site: no clock is consulted, the
    # two dates the line already carries decide it, and a caller
    # obeying ADR-0031's rule 1 can never trip it (a task completed
    # *now* is completed on or after the day anything here would stamp).
    # What it costs is that a completed task from before this rule
    # keeps no creation date at all — which is right. burl does not know
    # when that task was made, today is provably not the answer, and a
    # date that is merely present is worse than an absent one.
    #
    # A lexicographic comparison, which is exact for `YYYY-MM-DD` and
    # is deliberately not made safe against the malformed dates the
    # reader accepts (`2026-13-45` parses, because files contain it).
    # Those compare as strings too; the worst they produce is a refused
    # stamp, which is the side to fail on.
    def self.stamp(todo : Todotxt::TodoLine, on : String) : Todotxt::TodoLine
      return todo if todo.creation_date
      return todo if (finished = todo.completion_date) && on > finished
      stamped = todo.with_creation_date(on)
      Todotxt.parse_line(stamped.to_line).creation_date == on ? stamped : todo
    end

    # *current* repaired, when a person has just typed an `x` marker
    # onto a line burl had already dated — or nil when the line is not
    # that (#522).
    #
    # ## The corruption this exists for
    #
    # Measured, on a markdown checkbox line burl wrote itself:
    #
    #     - [ ] 2026-08-22 Call Mom      adopted, open, created 2026-08-22
    #       type "x "
    #     - [ ] x 2026-08-22 Call Mom    done=true completion=2026-08-22 creation=nil
    #
    # todo.txt puts the **completion** date in the first slot after the
    # marker, so the person's creation date silently becomes a
    # completion date, the task claims it was finished on the day it was
    # made and was never made, and `Tasks::Task#adopted?` — which asks
    # for a creation date — starts answering **false**. Every todo.txt
    # filter and the whole vocabulary gate on that predicate, so the
    # task drops out of search and out of the aggregate as well.
    #
    # `.stamp` cannot fix it and must not: it sees a completed task
    # whose completion predates today and refuses, which is the right
    # answer to the question it is asked. *Which slot a date is in* is a
    # different question.
    #
    # Paul's ruling of 2026-09-12 is that a marker must carry the dates
    # the parser requires — `x <completion> <creation> text`. This is
    # the half of it that is about a date already on the line.
    #
    # ## The evidence is the caller's, and it is a contradiction
    #
    # **This method reads only the line. The caller supplies the one
    # fact that makes the reading sound: that the checkbox says
    # *open*.** `MarkdownFlush.restamp` is the caller and its comment
    # carries the argument; the short version is that burl never writes
    # a line whose box disagrees with its text, so a line saying both
    # *not done* and *done* is one somebody has just typed into.
    #
    # An earlier form of this took the editing session's entry snapshot
    # and compared the line to its former self, which was **proof**
    # rather than inference. It was retired on a measurement: that
    # snapshot is keyed by block id, `BodyBlocks.flush!` re-mints ids on
    # every autosave, and the evidence therefore expired one debounce
    # after the keystroke. A repair that is right and usually absent is
    # indistinguishable from no repair at all.
    #
    # ## What the person pays, stated as a person would meet it
    #
    # Somebody who types `x 2026-08-22 Call Mom` into an **open** box
    # *meaning* "I finished this on the 22nd" has that date moved to the
    # creation slot and today stamped as the completion. That is a
    # reassignment, not a loss: both dates are still on the line, the
    # line is valid todo.txt, and it is visible in the note. The
    # alternative is the task silently losing `adopted?` and every
    # filter with it, which is neither visible nor recoverable by
    # reading.
    #
    # ## And it is not the whole of the defect
    #
    # A corruption that has already **reached the file** has been
    # through a leave pass, which set the box from the text — so it
    # reads `- [x] x 2026-08-22 Call Mom`, the contradiction is gone,
    # and this correctly does not repair it. A line that arrived broken
    # from another writer or another tool is not repaired either, for
    # the same reason and rightly: nothing distinguishes it from one
    # somebody meant.
    #
    # So the window closes on a **flush** rather than on a clock, which
    # is the opposite shape to the snapshot form's and is the reason
    # this one is worth having: every corruption is live in the session
    # that types it, and that is when this fires.
    def self.restamp_marker(current : String, on : String) : String?
      todo = Todotxt.parse_line(current)
      return nil unless todo.done
      return nil unless displaced = todo.completion_date
      return nil unless todo.creation_date.nil?
      # The marker and the whitespace after it, which is the whole of
      # what a person typing `x ` adds. Anchored, so a line whose *text*
      # begins with an x is not mistaken for one whose marker does --
      # that distinction is the reason #522 exists.
      return nil unless /\Ax[ \t]+/.match(current)
      # The lone date put back where it came from, then the completion
      # ADR-0031 rule 1 asks for. `#reopened` first because the date has
      # to leave the completion slot before `.stamp` will write the
      # creation slot -- and `#completed` rather than a field assignment
      # for `App#toggle_todo!`'s reason: the transitions move the
      # priority too, and doing it by hand is how a line ends up spelled
      # `x (A) 2026-08-23 ...`, which burl reads back perfectly and no
      # other todo.txt tool does.
      reopened = todo.reopened
      return nil unless reopened.creation_date.nil?
      TaskDates.stamp(reopened, displaced).completed(on: on).to_line
    end

    # The day a `blocks.stable_id` was minted, or nil for an id that
    # cannot answer.
    #
    # ADR-0031's rule 3: a task line burl has seen before but that
    # carries no creation date takes the timestamp out of its own block
    # id. `Blocks.new_stable_id` is `UUID.v7.hexstring`, and a v7's
    # first 48 bits are the milliseconds since the epoch at which it was
    # generated — so the id already holds the answer and nothing has to
    # be stored a second time (ADR-0016's rule: a fact stored twice is a
    # fact that can disagree with itself).
    #
    # **What it dates is the block's last text change, not the task's
    # birth.** `Blocks#replace_all` re-mints `stable_id` on every edit
    # ("a changed line becomes a different block in the same slot",
    # `blocks.cr`), so this is exact for a task typed and never touched
    # and is the last edit otherwise. That is wrong but bounded, and
    # strictly better than stamping today on a task from three weeks
    # ago — which is the only other answer available.
    #
    # Every guard here has a real caller behind it rather than being
    # defensive spelling. `nil` is a buffer line burl has never stored
    # (`TextEditor#line_id`'s own answer for one). A wrong length or a
    # version nibble that is not `7` is `LinkIdentity`'s derived
    # namespace, `virtual:1:<hash>`, which is a hash of a title and
    # carries no time at all — reading its first twelve characters as a
    # millisecond count would produce a confident date from nothing.
    def self.minted_on?(stable_id : String?) : String?
      return nil unless stable_id && stable_id.size == 32
      return nil unless stable_id[12] == '7'
      return nil unless ms = stable_id[0, 12].to_i64?(16)
      Time.unix_ms(ms).to_local.to_s("%Y-%m-%d")
    end
  end
end
