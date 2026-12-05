require "todotxt"
require "./blocks"
require "./line_address"
require "./notes"
require "./tasks"
require "./task_dates"
require "./ike"
require "./markdown_flush"
require "./markdown_tasks"

module Burl
  # One todo.txt line rewritten where it lives, addressed by what a view
  # *read* rather than by a buffer row (tickets #442 and #495).
  #
  # ## Who this is for
  #
  # `App#toggle_todo!` and `App#assign_matrix_task!` edit the note on
  # screen through its `TextEditor` buffer and `#flush_body!`, which is
  # right for the note on screen: the buffer is the one copy of that
  # text the person is looking at, and the flush merges it against the
  # snapshot it was loaded from. An aggregate is not that. The virtual
  # note (`Burl::UI::VirtualNote`) lists lines out of many notes, none
  # of which need be loaded, and #442's decision -- the aggregate takes
  # the tick and the quadrant drag -- means it writes to notes it holds
  # no buffer for.
  #
  # `burl-mcp`'s task tools have exactly this shape and solved it in
  # #356: read the note *with its hash*, rewrite one line of the split
  # body, and hand the result to `Notes#merge_body` against the blocks
  # that hash names, so a second writer's edit inside the window is
  # merged rather than overwritten. This is that recipe as a class the
  # UI can call, and deliberately nothing more -- `mcp/tools.cr`'s
  # `#task_complete` and `#merge_task_body` still carry their own copy,
  # and folding the two together is a ticket rather than a side effect
  # of this one.
  #
  # ## The address carries the text, and the text is the guard
  #
  # `{note_id, line}` is the MCP tools' contract and goes stale the
  # moment a line is inserted above it -- `mcp/tools.cr` says so at
  # length. A tick through a stale address completes the wrong task; a
  # quadrant drag through one rewrites the wrong task's `ike:` pair,
  # which is why #442 singled the drag out. So a `LineAddress` here is the
  # pair *plus the line as the view showed it*, and `#rewrite` refuses
  # to touch a line that no longer says that. What the person clicked
  # is what gets written, or nothing is.
  #
  # One tolerance, stated: a line that moved but is still the only line
  # in the note with that text is found by the text. Search's hits
  # re-resolve the same way (#491), and it is what makes "somebody
  # inserted a task above" a non-event rather than a refusal. Two lines
  # with the same text is the one case that cannot be re-resolved
  # honestly, and it is a refusal -- `Status::Stale` -- because either
  # guess would edit one the person did not point at.
  #
  # ## What it returns
  #
  # A `Result` rather than a boolean, because the caller has three
  # different things to do next: repaint on `written`, nothing on
  # `unchanged`, and *rescan* on `stale` -- the aggregate is now
  # provably showing a line the note does not have, and the honest
  # response is to rebuild it, not to retry.
  class TaskWrite
    enum Status
      # The line was rewritten and the note published.
      Written
      # The rewrite gave back the identical line, so nothing was
      # touched -- not the block's `stable_id`, not `updated_at`, not
      # the undo history of any open buffer.
      Unchanged
      # The address no longer names the line it was read from and the
      # text is not unique enough to find it again. Nothing was written;
      # the caller's view is stale and should be rebuilt.
      Stale
      # No such note, or a note whose format holds no todo.txt lines.
      Missing
    end

    # What happened, and to which line.
    #
    # `line` is where the write landed, which is the address's own line
    # unless the text was found elsewhere (see the header). `merge` is
    # `Notes#merge_body`'s answer when the note had a hash to merge
    # against, and nil when it did not -- the same fallback `burl-mcp`
    # takes, and the same meaning: "no base" has always meant the
    # unmerged write.
    record Result,
      status : Status,
      line : Int32? = nil,
      before : String? = nil,
      after : String? = nil,
      merge : Blocks::BufferMerge? = nil do
    end

    def initialize(@notes : Notes)
    end

    # Tick or un-tick the task at `address`, on exactly
    # `App#toggle_todo!`'s terms.
    #
    # ADR-0031 rule 1: a line burl completes carries both dates, and the
    # creation date comes from the block's own id when the line never
    # carried one (rule 3, `TaskDates.minted_on?`), falling back to
    # `today`. Reopening stamps nothing, for the reason `#toggle_todo!`
    # gives: a line burl completed already carries its creation date, so
    # the cycle is an identity, and a stamp on reopen would invent a
    # date for a legacy line.
    #
    # `today` is a parameter rather than a clock so a spec can pin it
    # and the UI can pass its `TODAY_OVERRIDE`.
    #
    # `infer_creation: false` stamps `today` and never reads the id --
    # `App::TODAY_OVERRIDE`'s rule, which ADR-0031's consequences spell
    # out: the render harness mints every block seconds before a
    # scenario runs, so an inferred date there is the real clock and a
    # committed expectation would expire at midnight.
    def complete(address : LineAddress, done : Bool, today : String,
                 infer_creation : Bool = true) : Result
      rewrite(address) do |todo, stable_id|
        if todo.done == done
          todo
        elsif done
          created = (infer_creation ? TaskDates.minted_on?(stable_id) : nil) || today
          TaskDates.stamp(todo, created).completed(on: today)
        else
          todo.reopened
        end
      end
    end

    # Put the task at `address` in `quadrant`, or take it out of the
    # matrix with nil -- `App#assign_matrix_task!` for a line that is
    # not in the buffer. `Ike.assign` is idempotent, so a drag that
    # ended where it started is `Status::Unchanged`.
    def assign(address : LineAddress, quadrant : String?) : Result
      rewrite(address) { |todo, _| Ike.assign(todo, quadrant) }
    end

    # Complete the task on the line whose identity is `stable_id` -- the
    # tick through an embed (plan note 188, Paul 2026-09-26: "Tick through
    # the embed"). An embed names a line by its id and knows nothing of
    # rows, so this is addressed by the id, and `shown` -- the line as the
    # card drew it -- is the guard, on `LineAddress`'s terms: what the
    # person clicked is what gets written, or nothing is.
    #
    # **Only ever completes.** Paul's ruling says "completes", and whether
    # unticking through an embed is allowed is not ruled, so a done line
    # is `Unchanged` and the caller draws its box inert.
    #
    # **Both task grammars.** A todotxt line is `#complete`'s edit. A
    # markdown checkbox line is `App#toggle_markdown_task!`'s -- the
    # restamp repair first, then `MarkdownFlush.toggle`, which adopts a
    # line burl has never written (Paul, 2026-09-12: "adopt on click is
    # fine") -- because a tick through an embed is the same gesture as a
    # tick in the source note, and must leave the same bytes.
    #
    # ## The base is the live rows, not `#blocks_at` a hash
    #
    # `#rewrite` resolves its base through the object store. This reads
    # the rows themselves, for two reasons. The line's identity is the
    # address here, and the rows are where identity lives now; and
    # `Notes#merge_body` maps ids **by index** into the base, so a
    # one-line rewrite over the rows it was computed from keeps every id,
    # the embedded line's included -- the embed that was ticked must not
    # go dangling for having been ticked. The window between this read
    # and the write is `#merge_body`'s to close: it merges against these
    # rows inside its own transaction, and a collision goes to the
    # write-conflict queue (`Side::Theirs`), as the TASKS overlay's does.
    #
    # `Missing`: no such line (the embed dangles), no such note, or a
    # line that is not a task in a format that has them -- a question's
    # option included (plan 308). `Stale`: the
    # line no longer reads `shown`. Neither writes anything.
    def complete_line(stable_id : String, shown : String, today : String,
                      infer_creation : Bool = true) : Result
      block = @notes.blocks.find(stable_id)
      return Result.new(Status::Missing) unless block
      note = @notes.find(block.note_id)
      return Result.new(Status::Missing) unless note

      base = @notes.blocks.of(note.id)
      row = base.index { |b| b.stable_id == stable_id }
      return Result.new(Status::Missing) unless row
      lines = base.map(&.text)
      before = lines[row]
      return Result.new(Status::Stale, row, before) unless before == shown

      created = (infer_creation ? TaskDates.minted_on?(stable_id) : nil) || today
      after = case note.format
              when Tasks::FORMAT
                todo = Todotxt.parse_line(before)
                todo.done ? before : TaskDates.stamp(todo, created).completed(on: today).to_line
              when Tasks::MARKDOWN_FORMAT
                body = Blocks.join(lines)
                item = MarkdownTasks.scan(body).find { |i| i.line == row }
                return Result.new(Status::Missing, row, before) unless item && item.raw == before
                # A question's option is its answer, not a task (plan 308):
                # refused, never stamped. Its heading is no checkbox, so it
                # was refused just above.
                return Result.new(Status::Missing, row, before) if Tasks.answer_lines(body).includes?(row)
                if item.checked
                  before
                else
                  MarkdownFlush.restamp(before, false, today) ||
                    MarkdownFlush.toggle(before, false, today, created)
                end
              end
      return Result.new(Status::Missing, row, before) unless after
      return Result.new(Status::Unchanged, row, before, before) if after == before

      lines[row] = after
      merge = begin
        @notes.merge_body(note.id, Blocks.join(lines), base)
      rescue Notes::LineCountChanged
        # One line rewritten in place cannot change the count; if it ever
        # does, nothing is written and the caller's view is rebuilt.
        return Result.new(Status::Stale, row, before)
      end
      Result.new(Status::Written, row, before, after, merge)
    end

    # The general form: the line at `address`, as a `TodoLine`, through
    # the block, and back into the note. The block also receives the
    # line's `blocks.stable_id` (nil when the note has never been
    # hashed and the base is unavailable), which is what `#complete`'s
    # creation date is read off.
    def rewrite(address : LineAddress, & : Todotxt::TodoLine, String? -> Todotxt::TodoLine) : Result
      pair = @notes.find_with_hash(address.note_id)
      return Result.new(Status::Missing) unless pair
      note, base_hash = pair
      return Result.new(Status::Missing) unless note.format == Tasks::FORMAT

      lines = Blocks.split(note.body)
      row = TaskWrite.locate(lines, address)
      return Result.new(Status::Stale) unless row

      # Resolved before the write for `mcp/tools.cr`'s reason: the base
      # blocks are what the merge compares against, and they are also
      # where the line's identity lives. A base the object store no
      # longer holds, or a database nothing has hashed, answers nil and
      # falls back to the plain write below. So does a base that does not
      # have one row per line of the body read with it: a note put in by
      # plain SQL has a body and no block rows, and a merge against those
      # rows would answer Stale for every tick (plan 430 backlog, "a due
      # todo.txt tick is skipped silently on a note with no block rows").
      blocks = base_blocks(address.note_id, base_hash)
      blocks = nil if blocks && blocks.size != lines.size
      stable_id = blocks ? blocks[row]?.try(&.stable_id) : nil

      before = lines[row]
      after = (yield Todotxt.parse_line(before), stable_id).to_line
      return Result.new(Status::Unchanged, row, before, before) if after == before

      lines[row] = after
      body = Blocks.join(lines)
      merge = if blocks
                begin
                  @notes.merge_body(address.note_id, body, blocks)
                rescue Notes::LineCountChanged
                  return Result.new(Status::Stale, row, before)
                end
              else
                @notes.set_body(address.note_id, body)
                nil
              end
      Result.new(Status::Written, row, before, after, merge)
    end

    # Adds `text` as the note's last line, merged against the version this
    # read like `#rewrite` (plan 430 slice 6: the next occurrence of a
    # recurring todo.txt line). A trailing blank line is taken over rather
    # than left above it.
    #
    # `stable_id` is the new line's id when the caller must choose it:
    # `TodoSchedule` gives two copies that write the same next line the
    # same id, so a drain sees one line. Nil mints a fresh id.
    def append(note_id : Int64, text : String, stable_id : String? = nil) : Result
      pair = @notes.find_with_hash(note_id)
      return Result.new(Status::Missing) unless pair
      note, base_hash = pair
      return Result.new(Status::Missing) unless note.format == Tasks::FORMAT
      lines = Blocks.split(note.body)
      read = lines.size
      blank = lines.last?.try(&.blank?) || false
      lines.pop if blank
      lines << text
      blocks = base_blocks(note_id, base_hash)
      merge = if blocks && blocks.size == read
                # The lines already there keep their ids, and the new one
                # takes `stable_id`, or a fresh one: the body gains a line,
                # which `#merge_body` refuses to align by index. A trailing
                # blank line is left unnamed, which deletes it. A second
                # writer's side, so a collision keeps the person's line (as
                # the MCP task tools do).
                kept = (blank ? blocks[0, blocks.size - 1] : blocks).map { |b| {b.stable_id.as(String?), b.text} }
                kept << {stable_id, text}
                @notes.merge_body_lines(note_id, kept, blocks, Blocks::Side::Theirs)
              else
                @notes.set_body(note_id, Blocks.join(lines))
                nil
              end
      Result.new(Status::Written, lines.size - 1, nil, text, merge)
    end

    # Which row of `lines` the address names now: its own line when the
    # text still matches, the one other line carrying that text when it
    # moved, nil when neither is true.
    #
    # **Public and a class method because `Search.reresolve` calls it**
    # (#498). The header above already promised that "search's hits
    # re-resolve the same way", and until this was shared that promise
    # was two implementations agreeing -- which they did not: search
    # took the *first* line carrying the text where this refuses on the
    # second, so a hit could jump the person to a row `#rewrite` would
    # then decline to tick. Two components each locally defensible,
    # disagreeing in a way neither one's own specs could see.
    #
    # Note 81 section 11 item 7 settles which of the two is right --
    # a moved hit "falls back to the note's top", the ambiguous case
    # included -- and this was already the side that obeyed it.
    #
    # It takes no state, so making it a class method costs nothing and
    # spares the caller a `TaskWrite` it has no other use for.
    def self.locate(lines : Array(String), address : LineAddress) : Int32?
      return address.line if lines[address.line]? == address.text
      found = nil.as(Int32?)
      lines.each_with_index do |line, index|
        next unless line == address.text
        return nil if found
        found = index
      end
      found
    end

    private def base_blocks(note_id : Int64, base_hash : String?) : Array(Blocks::Block)?
      return nil unless base_hash
      @notes.blocks_at(note_id, base_hash)
    rescue Notes::BaseMismatch
      nil
    end
  end
end
