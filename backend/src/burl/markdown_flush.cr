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
  # never writes; the UI's leave-the-editor pass, the UI's click on a
  # box (#522) and `burl-mcp`'s `burl_task_complete` are **three**
  # callers of the same rule, and a rule spelled at three call sites is
  # a rule that can disagree with itself about what a task line says
  # (`TaskDates` exists for that reason one ticket earlier).
  #
  # It said *two* until #522, and the third arriving is what moved the
  # adoption steps into `.stamp_adoption`: `#flush` and `.toggle` had
  # the identical four lines, which is the shape this paragraph exists
  # to forbid, appearing inside the module that forbids it.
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
  #
  # **And since #522 a *click on a box* is one of the edits**, which is
  # Paul's decision of 2026-09-12 (*"adopt on click is fine, ship it
  # that way"*) and is the same rule rather than a new one: `a891e5d8`
  # ruled adoption happens on edit and flush, and a click is an edit.
  # It is worth saying here because it is the cheapest edit there has
  # ever been — one press, no keyboard, and a date in somebody's
  # sentence — so "until each line is edited" now describes a much
  # larger set of moments than it did when it was written.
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
      # #584: the box is the done mark, and either mark reads as done
      # (`MarkdownTasks.meaning`).
      todo = MarkdownTasks.meaning(checked, text, on)

      if todo.creation_date.nil?
        return nil unless adopt
        todo = stamp_adoption(text, checked, on)
      end

      # A line stored in #292's form (`- [x] x <completed> <created>`) whose
      # two marks agree is left exactly as it is: it reads the same as the
      # new form, and a flush runs over every line of a note on every save,
      # so rewriting it here would migrate stored notes wholesale. It moves
      # to the new form when something writes that line (a tick, a reopen).
      # Adopted means dated: `- [x] x marks the spot` is prose still to be
      # adopted, and is not exempt.
      stored = Todotxt.parse_line(text)
      return nil if checked && stored.done && stored.creation_date && todo.done
      rebuilt = MarkdownTasks.compose(sentinel, todo)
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
      todo = MarkdownTasks.meaning(MarkdownTasks.checked?(raw) || false, text)
      return nil if todo.done == done
      todo = done ? todo.completed(on: on) : todo.reopened
      rebuilt = MarkdownTasks.compose(sentinel, todo)
      return nil unless rebuilt && rebuilt != raw
      rebuilt
    end

    # *raw* toggled by a click on its box — **the write behind #522**,
    # and the one entry point here that adopts a line it was handed
    # rather than one a caller had already decided to adopt.
    #
    # ## Adopting on a click is Paul's decision, 2026-09-12
    #
    # > *"adopt on click is fine, ship it that way"*
    #
    # It is recorded here rather than only on the ticket because this is
    # where it happens, and because the consequence is visible in
    # somebody's own text: clicking the box of a line burl has never
    # written rewrites it to carry a creation date and, once it is
    # done, a completion date and an `x` — characters the person did not
    # type, appearing from one click on a box.
    #
    # The argument for it is the one already in the tree rather than a
    # new policy. `a891e5d8` ruled that a markdown checkbox line adopts
    # **on edit and flush** and otherwise stays prose, and a click is an
    # edit. `#flush`'s *adopt* parameter is that rule for the editor;
    # this is the same rule for the gesture, which is why both go
    # through `.stamp_adoption` and neither spells it.
    #
    # ## The state that flips is the one the person clicked
    #
    # *checked* is cmark's reading of the box as the body holds it —
    # the same value `#flush` takes and the same one the renderer drew —
    # so `!checked` is what the click asked for, and that is the whole
    # of the intent this method has to honour.
    #
    # Adoption runs **first** and its legacy checkbox-to-text write is
    # what makes that sound. A prose `- [x] x marks the spot` has a
    # ticked box and a todo.txt half that says nothing about being done;
    # adopting brings the text up to the box, and only then does `!checked`
    # mean "un-tick this". Flipping before adopting would tick it instead
    # — the opposite of what was clicked — and no assertion about the
    # *box* alone could tell the two apart, because both end `[ ]`.
    #
    # Two dates and they are not the same date. *created* is ADR-0031
    # rule 2 and rule 3's creation date, which the caller derives from
    # the row's block id; *on* is today, the date the click completes
    # the task on. `#flush` needs only one because it never completes
    # anything on purpose — its `completed(on: on)` is the legacy
    # correction, dated where the line's own evidence puts it.
    #
    # Nil for a line with no sentinel, which for a line a caller got
    # from `MarkdownTasks.scan` cannot happen (see `Item#sentinel`). It
    # is deliberately *not* nil for "already in the state asked for" the
    # way `.set_done` is: a toggle has no such state, since the whole of
    # it is that the answer differs from the question.
    def self.toggle(raw : String, checked : Bool, on : String,
                    created : String) : String?
      parts = MarkdownTasks.split_sentinel(raw)
      return nil unless parts
      sentinel, text = parts
      todo = MarkdownTasks.meaning(checked, text)
      # **This guard is redundant and is kept anyway, which is measured
      # rather than assumed.** `TaskDates.stamp` opens with `return todo
      # if todo.creation_date`, so calling `.stamp_adoption` on an
      # already-adopted line changes nothing -- its second line is
      # gated on `!todo.done` and the flip below undoes a completion it
      # could add. Deleting this `if` leaves all 48 examples green; that
      # is a fact about the layer beneath, not about the coverage, and
      # writing an assertion for it would be writing one that cannot
      # fail. It stays because a reader meeting `.stamp_adoption`
      # unguarded would have to go and check.
      if todo.creation_date.nil?
        todo = stamp_adoption(text, checked, created)
        # **Adoption can refuse, and then the text is not ours to
        # write.** `TaskDates.stamp` declines to date a task after its
        # own completion, and an unadopted line whose todo.txt half
        # already parses done is exactly that: `- [x] x marks the spot`
        # is a sentence whose first word is a word, which is the line
        # `markdown-unadopted-item-drawn` exists to photograph and the
        # case #292's whole ruling protects.
        #
        # Falling through here would reach `#reopened` on it, and
        # `#reopened` strips a done marker -- so one click on a box
        # would delete the word `x` from somebody's prose. Measured,
        # not reasoned: before this branch the toggle returned
        # `- [ ] marks the spot` for that line.
        #
        # So a line adoption refused gets the *box* set from its own
        # text and nothing else, which is `#flush` on an adopted line
        # and is the one write that cannot lose a character. For
        # `- [ ] x marks the spot` that ticks the box; for the ticked
        # one it is already what the text says, so the answer is nil and
        # **the click does nothing**. That is a real limitation and it
        # is stated rather than left to be discovered: the only way to
        # make that box respond is to adopt by writing the date in front
        # of the text rather than through the parser, which is a change
        # to #292's adoption and to `#flush` with it, not a change here.
        if todo.creation_date.nil?
          prose = MarkdownTasks.compose(sentinel, todo)
          return nil unless prose && prose != raw
          return prose
        end
      end
      # **The wanted state is `!checked`, not `!todo.done`**, and the
      # difference is only visible on a line whose box and text
      # disagree — an adopted line written out of process and not yet
      # flushed, which `#flush` corrects on the next leave. There the
      # box is what is on screen and the box is what was clicked, so
      # asking the *text* to flip would leave the pixel the person
      # pressed looking exactly as it did. This way the box catches up,
      # which is `#flush`'s own answer for that line arriving one
      # gesture earlier.
      #
      # `#completed`/`#reopened` are then guarded on the state the text
      # is already in — `.set_done`'s `return nil if todo.done == done`
      # moved inside the branch, because this method must still write
      # the *box* in that case and must not restamp a completion date
      # to do it.
      wanted = !checked
      todo = if wanted
               todo.done ? todo : todo.completed(on: on)
             else
               todo.done ? todo.reopened : todo
             end
      rebuilt = MarkdownTasks.compose(sentinel, todo)
      return nil unless rebuilt && rebuilt != raw
      rebuilt
    end

    # *todo* adopted: burl's creation date on the line, and the box's
    # state carried into the text so the two agree.
    #
    # Extracted rather than written twice (#522). `#flush` has done this
    # since #292 and `.toggle` needs the identical thing, and this
    # module's whole reason for existing is that a rule spelled at two
    # call sites is a rule that can disagree with itself.
    #
    # ## It takes the raw text, and that is the whole of #522's second half
    #
    # **A leading `x` on a line burl has never written is prose, not a
    # marker**, and the parser cannot tell you which -- `x marks the
    # spot` parses `done` with the word eaten, and there is no
    # representation of *an open task whose text begins with x* that
    # keeps it, because the marker slot is position zero.
    #
    # Putting the creation date in front first moves the `x` out of that
    # slot, and then there is: `2026-09-02 x marks the spot` parses open,
    # dated, `text == "x marks the spot"`. Completing it from there gives
    # `x 2026-09-12 2026-09-02 x marks the spot`, which round-trips with
    # every character intact.
    #
    # So done-ness at adoption comes from **the box**, which is the only
    # thing that carries it for a line burl has not written, and the
    # text is opaque. That is not the box becoming authoritative in
    # general -- the module header's objection to that stands, and is
    # about the *steady state* of a line that already has a todo.txt
    # half to disagree with.
    #
    # ## This supersedes #284/#292's rule, on Paul's ruling of 2026-09-12
    #
    # > *"an x should be smart enough to insert the timestamps required
    # > for the parser ... an x in the note should before save insert
    # > the right date and the same when its clicked be x <date> <date>"*
    #
    # The retired rule was *"the parser is the only opinion, and there
    # is no guard on the `x`"*, asserted by
    # `markdown_flush_spec.cr`'s *"never touches the text, whatever the
    # parser makes of it"*, under which `- [ ] x marks the spot` adopted
    # to `- [x] x marks the spot` -- a ticked box on a line with no
    # dates, which is exactly the shape Paul's ruling forbids.
    #
    # **The parser is still the only opinion. It is now asked before the
    # write rather than allowed to misread what the write produced**,
    # and the example that asserted the old rule asserts this one under
    # its own name rather than being deleted.
    #
    # ## The order is ADR-0031 rule 1's, and it is load-bearing
    #
    # The creation date goes on *before* the completion, because
    # `#completed` writes a date into the slot in front of whatever is
    # there and `TaskDates.stamp` refuses to date a task after its own
    # completion.
    #
    # The reparse is checked rather than trusted: if `"#{on} #{text}"`
    # does not read back as itself with `on` in the creation slot,
    # nothing is adopted and the caller's refusal stands. A line that
    # already parses with a completion date takes `TaskDates.stamp`'s
    # arm instead and is the case `.restamp` exists for.
    private def self.stamp_adoption(text : String, checked : Bool,
                                    on : String) : Todotxt::TodoLine
      todo = Todotxt.parse_line(text)
      if todo.done && todo.completion_date.nil? && todo.creation_date.nil?
        dated = "#{on} #{text}"
        reparsed = Todotxt.parse_line(dated)
        todo = reparsed if reparsed.to_line == dated && reparsed.creation_date == on
      else
        todo = TaskDates.stamp(todo, on)
      end
      todo = todo.completed(on: on) if checked && !todo.done
      todo
    end

    # *raw* with a marker somebody just typed given the dates the
    # completed form requires, or nil when *raw* is not that line
    # (#522).
    #
    # The rule and its costs are `TaskDates.restamp_marker`'s. What is
    # decided **here** is the evidence, and it is one line of it:
    #
    #     return nil if checked
    #
    # ## Why an open box on a done line is evidence
    #
    # `#flush` reconciles an adopted line's two marks on every leave: since
    # #584 either one means done, and the line it writes carries the mark
    # in the box (`markdown-flush-either-mark` is the frame of it). So
    # **burl never leaves an open box over a line whose text says done**,
    # and a line saying *not done* in its box and *done* in its text is
    # one somebody has typed into since the last flush.
    #
    # That invariant is the load-bearing part of this method and it is a
    # property of a *different* method, so it is asserted rather than
    # relied on: `markdown_flush_spec.cr`'s *"every line it writes
    # leaves its box agreeing with its text"* goes red the day `#flush`
    # stops making them agree, which is the day this would start
    # repairing lines burl did write.
    #
    # ## It needs nothing from the editing session, which is the point
    #
    # The retired form asked `App#body_row_entry` for the row's text as
    # the session found it — proof rather than inference, and unavailable
    # one autosave after the keystroke, because that snapshot is keyed
    # by block id and `BodyBlocks.flush!` re-mints ids on every save.
    # This reads two fields of the line in front of it and is therefore
    # available whenever the corruption is.
    def self.restamp(raw : String, checked : Bool, on : String) : String?
      return nil if checked
      parts = MarkdownTasks.split_sentinel(raw)
      return nil unless parts
      sentinel, text = parts
      return nil unless repaired = TaskDates.restamp_marker(text, on)
      rebuilt = MarkdownTasks.compose(sentinel, Todotxt.parse_line(repaired))
      return nil unless rebuilt && rebuilt != raw
      rebuilt
    end
  end
end
