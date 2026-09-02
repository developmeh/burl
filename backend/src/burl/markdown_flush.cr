require "todotxt"
require "./markdown_tasks"
require "./task_dates"

module Burl
  # #292's second half: **the checkbox mirrors the todo.txt `x`.**
  #
  # `MarkdownTasks` cuts a tasklist line in two (`- [ ] ` and a
  # standalone-valid todo.txt line) and deliberately has no `Todotxt`
  # dependency to parse the second half with. `Tasks::Task#sentinel_todo`
  # parses it and deliberately writes nothing. This is the writer: one
  # function that takes a checkbox line and gives back the line burl
  # would store for it, and one predicate that says whether burl has
  # ever stored that line before.
  #
  # Its own module rather than a method on either neighbour because it
  # is the only place in the codebase that knows both grammars *and*
  # writes. `MarkdownTasks` locates and never parses; `Tasks` parses and
  # never writes; the UI's leave-the-editor pass and `burl-mcp`'s
  # `burl_task_complete` are two callers of the same rule, and a rule
  # spelled at two call sites is a rule that can disagree with itself
  # about what a task line says (`TaskDates` exists for that reason one
  # ticket earlier).
  #
  # ## One direction, and one exception that runs once
  #
  # **Text to checkbox.** A line whose todo.txt half parses `done` gets
  # `[x]`; one that does not gets `[ ]`. There is no guard on the `x`
  # and no arbitration between the two sides, because there are not two
  # sides: the text after the sentinel is the task, and the box is a
  # rendering of what the text says. `- [ ] x marks the spot` parses
  # done, so it flushes to `- [x] x marks the spot` and **the text is
  # not touched** — nothing is lost and the odd reading is on screen for
  # whoever wrote it to fix.
  #
  # An earlier design made the box authoritative and needed a three-way
  # comparison against the buffer's base to decide which side had moved.
  # That is #283's `is_copy` shape — one fact stored on two sides, able
  # to disagree — and it is deliberately gone.
  #
  # **Adoption is the exception, and it runs the other way exactly
  # once.** A markdown note written before this grammar has ticked boxes
  # and no `x` in any line, so deriving done-ness from the text there
  # would silently un-complete every finished task in the file. The
  # first time burl writes such a line it writes the `x` *into* it
  # instead: checkbox to text once, text to checkbox forever after.
  #
  # ## The marker is the creation date, and nothing new is stored
  #
  # "Has burl written this line" has to be answerable from the line,
  # because the standing rule is that nothing about a row is kept
  # anywhere the row's own text cannot produce (ADR-0016's
  # no-second-encoding rule, ADR-0031's whole argument). ADR-0031
  # already stamps a creation date on every task line burl writes, so
  # the date *is* the marker:
  #
  #     - [ ] 2026-09-02 Call Mom +family     adopted -- burl wrote this
  #     - [ ] Call Mom +family                prose -- burl never touched it
  #
  # No schema change, no fifth `notes.format`, no adoption pass over a
  # file on open. The consequence is stated rather than hidden: **a note
  # you only ever read stays inert** — no projects, no due dates, no
  # filtering — until each line is edited, and a half-edited note is
  # half-adopted.
  module MarkdownFlush
    # Has burl written this markdown checkbox line?
    #
    # False for a line that is not a tasklist item's line at all, which
    # is the same answer for the same reason: there is no todo.txt half
    # to have stamped.
    #
    # Cheap enough to ask per row per leave — a regex match and one
    # `parse_line` — and asked rather than cached for the reason above:
    # a cache of it would be the second encoding the rule exists to
    # avoid.
    def self.adopted?(raw : String) : Bool
      parts = MarkdownTasks.split_sentinel(raw)
      return false unless parts
      !Todotxt.parse_line(parts[1]).creation_date.nil?
    end

    # *raw* with its checkbox set to what its text says, or nil when
    # that is the line it already is.
    #
    # *checked* is cmark's reading of the box as the body currently
    # holds it — the caller has one, because the caller found this line
    # by scanning for tasklist items, and re-deriving it here from
    # `CHECKBOX` would be this module deciding what a task is. *on* is
    # the date to stamp, which the caller chooses (ADR-0031 rule 2 and
    # rule 3: `now` for a line with no block id, the block's `UUID.v7`
    # timestamp for one that has).
    #
    # *adopt* is the caller's answer to "did this editing session write
    # this line". It gates the *first* write only:
    #
    #   * An **adopted** line — its text already carries a creation date
    #     — flushes whether or not it was touched. That is what corrects
    #     a box ticked by hand in the editor on the next leave, and it
    #     is not a rewrite of a line burl merely read: burl wrote that
    #     line, which is what the creation date says.
    #   * An **unadopted** line is left exactly alone unless *adopt*,
    #     and that is the whole of the ruling. A checkbox somebody else
    #     wrote stays prose: no vocabulary, no filtering, and above all
    #     no box derived from text that was never meant as todo.txt.
    #
    # Nil for a line with no sentinel, which for a line a caller got
    # from `MarkdownTasks.scan` cannot happen (see `Item#sentinel`), and
    # nil when the rewrite would be the line it was — so a caller can
    # use it directly as "is there anything to write here".
    def self.flush(raw : String, checked : Bool, on : String,
                   adopt : Bool = false) : String?
      parts = MarkdownTasks.split_sentinel(raw)
      return nil unless parts
      sentinel, text = parts
      todo = Todotxt.parse_line(text)

      if todo.creation_date.nil?
        return nil unless adopt
        # Adoption, in the order ADR-0031 rule 1 and `App#toggle_todo!`
        # both take: the creation date goes on *before* the completion,
        # because `#completed` writes a date into the slot in front of
        # whatever is there and `TaskDates.stamp` refuses to date a task
        # after its own completion.
        todo = TaskDates.stamp(todo, on)
        # The one write that runs checkbox-to-text, and only ever on
        # first contact: a legacy `- [x]` whose line says nothing about
        # being done. Without it the flush below would un-complete it.
        #
        # `on` for the completion date as well as the creation date,
        # because they come from the same place and there is nowhere
        # else to get one: ADR-0031's rule 3 inference off the block's
        # uuid, which for a task ticked and left alone is when it was
        # ticked. The alternative was stamping the day burl happened to
        # open the file, which is a worse answer to the same question.
        todo = todo.completed(on: on) if checked && !todo.done
      end

      rebuilt = MarkdownTasks.set_checked(sentinel + todo.to_line, todo.done)
      return nil unless rebuilt && rebuilt != raw
      rebuilt
    end

    # *raw* with its task set done or open, both sides together — the
    # write behind ticking an **adopted** markdown checkbox.
    #
    # `MarkdownTasks.set_checked` alone is the pre-#292 edit and is
    # still right for an unadopted line, whose box is all there is. On
    # an adopted line it would be half a write: `Tasks::Task#done` reads
    # the text there, so a box flipped without its `x` would report the
    # old state and the next flush would flip the box straight back.
    #
    # `#completed` and `#reopened` rather than a field assignment, for
    # `App#toggle_todo!`'s reason: the two transitions move the priority
    # slot as well as the marker, and doing that by hand at a call site
    # is how a completed line ends up spelled `x (A) 2026-08-23 …`,
    # which burl reads back perfectly and no other todo.txt tool does.
    #
    # Nil when the line has no sentinel or is already in the state
    # asked for — completing twice must not restamp the date.
    def self.set_done(raw : String, done : Bool, on : String) : String?
      parts = MarkdownTasks.split_sentinel(raw)
      return nil unless parts
      sentinel, text = parts
      todo = Todotxt.parse_line(text)
      return nil if todo.done == done
      todo = done ? todo.completed(on: on) : todo.reopened
      rebuilt = MarkdownTasks.set_checked(sentinel + todo.to_line, todo.done)
      return nil unless rebuilt && rebuilt != raw
      rebuilt
    end
  end
end
