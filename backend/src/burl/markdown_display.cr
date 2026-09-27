require "todotxt"
require "./markdown_tasks"

module Burl
  # #309's answer: **what a reader sees of an adopted markdown checkbox
  # line**, as a run of characters the reading view leaves undrawn.
  #
  # The fourth member of a set that is otherwise complete.
  # `MarkdownTasks` locates a checkbox line and refuses to parse it;
  # `Tasks::Task` parses it and refuses to write; `MarkdownFlush` writes
  # it. None of them has anything to say about *drawing* it, and after
  # #292 that gap was visible on screen: an adopted item read back as
  #
  #     - [x] x 2026-09-03 2026-09-02 Call Mom @phone +family
  #
  # in the markdown reading view, where `app_todotxt.cr`'s view of the
  # identical task draws a box, no marker and no dates at all.
  #
  # ## Why suppression rather than the status quo
  #
  # ADR-0031's Consequences already decided this for burl as a whole:
  # "The reading view does not draw the creation date (#286 declined to
  # label it), so this is visible in the editing view and in the file,
  # and nowhere else." That sentence was written about `#todotxt_lines`
  # because at the time there was only one producer of a task. #292 made
  # a second one, and the second one was simply not yet obeying the rule
  # the first one already did. This module is that rule, applied where
  # it had not reached -- not a new policy.
  #
  # The `x` is the sharper half of the same argument. ADR-0031's
  # markdown section says the checkbox *is* a rendering of the marker:
  # "the box is a rendering of what the line already says", derived one
  # way, text to checkbox. A view that draws the box **and** the word
  # `x` draws one fact twice, and the second copy reads as the first
  # word of a sentence.
  #
  # ## And why the tags are deliberately *not* coloured
  #
  # The obvious other half of "draw it the way `#todotxt_lines` does" is
  # to colour `+project`, `@context` and `key:value`, and that is
  # declined on its own merits rather than on cost.
  #
  # Suppression makes an adopted item look like the unadopted item next
  # to it, which is what a reader wants: both are `- [x] Call Mom` and
  # the difference between them -- whether burl has ever written the
  # line -- is bookkeeping the reader did not ask about. Colouring does
  # the opposite. It would paint `+family` blue on the adopted line and
  # leave it grey on the line below, inside one list, with nothing on
  # screen to explain which is which. A markdown note is also mostly
  # *not* tasks: `+family` in the paragraph above the list would stay
  # prose, so the colour would be claiming that a word means one thing
  # in one block and another thing three lines up.
  #
  # `#todotxt_lines` has neither problem, because every line of a
  # todotxt note is a task and every one of them is adopted.
  #
  # ## Nothing here writes, and nothing here is stored
  #
  # A projection over text the buffer keeps exactly as it is -- the same
  # standing that `BodyDisplay` has for a bound link's id (ADR-0016 part
  # 8), and the same boundary ADR-0031 rule 4 draws: burl never rewrites
  # a line it merely read, and a rendering change must not become a
  # writing change. `markdown-adopted-item-drawn` asserts `body_text`
  # for exactly that reason.
  module MarkdownDisplay
    # A run of `raw`'s **todo.txt half** that the reading view does not
    # draw: where it starts, counted in characters after the sentinel,
    # and the characters themselves.
    #
    # The run is carried rather than only its length because the caller
    # applying it is looking at cmark's item text, not at `raw` -- see
    # `.hidden`'s last paragraph.
    record Hidden, at : Int32, run : String do
      def size : Int32
        run.size
      end
    end

    # What the reading view suppresses from *raw*, or nil when it
    # suppresses nothing.
    #
    # Nil in three cases, and they are three different sentences:
    #
    #   * **no sentinel** -- not a checkbox line at all, so there is no
    #     todo.txt half to read;
    #   * **not adopted** -- no creation date behind the sentinel, so by
    #     #292's ruling this line is prose with a box on it and every
    #     character of it is somebody's own words. `- [x] x marks the
    #     spot` is the case that makes this mandatory rather than
    #     tidy: burl has never written that line, `x marks the spot` is
    #     a sentence, and suppressing its first word would be the view
    #     inventing a task;
    #   * **nothing to hide** -- an adopted line whose structural
    #     tokens are all there is.
    #
    # ## One contiguous run, verified rather than assumed
    #
    # The suppressed form is built by the shard, not by a regex: the
    # same `TodoLine` the rest of burl reads, with its marker,
    # completion date and creation date cleared, re-emitted by
    # `#to_line`. So "what is a date" is answered in exactly one place
    # in this codebase, and a line the parser does not read as dated
    # loses nothing.
    #
    # `#copy_with` rather than `#reopened`, and the difference matters.
    # `#reopened` is a *write*: it moves the priority slot back to
    # leading and deletes a `pri:A` token out of the middle of the
    # sentence when the line carries one. Both are right for un-ticking
    # a task and wrong for looking at one -- this must not remove a word
    # the person wrote.
    #
    # The result is then required to be *raw's todo.txt half with one
    # contiguous run deleted*, and refused if it is not. That keeps the
    # answer applicable to a string the caller measured somewhere else:
    # a markdown renderer is holding cmark's item text, which is the
    # same characters only where markdown has nothing to say about them.
    # A caller checks `run` against what it holds and draws the line
    # untouched when it does not match, which is
    # `#flush_markdown_tasks!`'s `source == item.raw` refusal one file
    # over, for its reason -- the one thing worse than not hiding a date
    # is hiding the wrong characters.
    def self.hidden(raw : String) : Hidden?
      parts = MarkdownTasks.split_sentinel(raw)
      return nil unless parts
      text = parts[1]
      # #292's marker, read the one way it is read everywhere else -- with
      # the box, which since #584 is the done mark, so both dates of
      # `- [x] 2026-09-03 2026-09-02 Call Mom` are hidden.
      todo = MarkdownTasks.meaning(MarkdownTasks.checked?(raw) || false, text)
      return nil if todo.creation_date.nil?
      shown = todo.copy_with(done: false, completion_date: nil,
        creation_date: nil).to_line
      size = text.size - shown.size
      return nil unless size > 0
      # The maximal common prefix, which is where a single-run deletion
      # can always be taken from when there is one at all: deleting
      # "ab" from "xabab" and deleting it from position 3 give the same
      # "xab". The rebuild below is what says there was one.
      at = 0
      while at < shown.size && text[at] == shown[at]
        at += 1
      end
      return nil unless text[0, at] + text[(at + size)..] == shown
      Hidden.new(at: at, run: text[at, size])
    end
  end
end
