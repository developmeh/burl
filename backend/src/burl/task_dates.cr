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
