# The write tools: everything that changes a note, a body, a name
# or a place in the tree.
#
# Every one of these merges against the revision it was given rather
# than overwriting it, which is what `base` is for and why a response
# carries `merge`. The rule that keeps them honest is in `Notes`:
# a tool here is a thin argument-shaped wrapper over a method the
# UI already calls, so `links` rows and ADR-0006 traversal stay
# maintained by one implementation.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 1142-1692 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/writes.cr | tail -1)
#     git log -L 1142,1692:backend/src/burl/mcp/tools.cr "$split^"
#
# **The commit is derived rather than written down.** A sha in a
# comment is a fact about the world, and a rebase expires it
# silently with nothing red: this branch cited one, was rebased
# once before it landed, and the sha it quoted stopped being on
# any branch. Deriving it from the file's own creation commit
# cannot go stale that way.
#
# Per line, `git blame -C -C` on this file reaches those commits
# directly. Plain `blame` credits the split, and `git log --follow`
# is the wrong instrument here -- a split is not a rename, and it
# was already losing 7 of tools.cr's 60 commits before one was made.

module Burl
  module MCP
    class Tools
      # Keep a search as a view (#540), and it is the only tool here
      # that writes a note nobody can select.
      #
      # ## The boundary is a reason, and a reason cannot be enforced
      #
      # Paul: *"the mcp can create saved queries but its default should
      # be just to execute queries it knows. making saved queries should
      # be to support a user request when it needs a slice it can write
      # its own query at execution time and its not stored."*
      #
      # So `burl_search_query` is the default and this is the exception,
      # and the exception is about **why the call is made** rather than
      # about what it can reach. Nothing in a tool surface can check
      # that: the arguments of a view somebody asked for and a view an
      # assistant invented for its own convenience are identical.
      #
      # What is here instead is a sentence -- in this tool's
      # description and in the server `INSTRUCTIONS` -- and
      # `mcp_spec.cr` asserting the sentence is still there. **That is
      # weaker than a mechanism and it is the strongest thing
      # available**, and the contrast is worth stating because the
      # *other* boundary this tool sits beside has one: a view's format
      # cannot be reached through `burl_note_set_format`, because
      # `FORMAT_ENUM` is `Note::FORMATS`, `VIEW_FORMAT` is deliberately
      # outside it, and `formats_spec.cr` fails if the published enum
      # stops equalling that list. Format is enforced; reason is
      # asserted. Do not read the second as the first.
      #
      # ## One function mints a view, and this is not it
      #
      # `SmartView.create!` is, and `app_search.cr`'s `#keep_search!`
      # calls the same one. Root, `VIEW_FORMAT`, the query's clauses,
      # the query's default title -- so an unnamed save through this
      # tool and an unnamed save from the drawer produce the identical
      # note rather than two that match today. #510 is what happens
      # when two doors onto one thing disagree.
      #
      # What this adds over that call is the argument surface
      # (`#build_query`, the same grammar `burl_search_query` takes) and
      # the two refusals below.
      private def view_create(args : JSON::Any) : String
        title = arg_s?(args, "title")
        # An explicit empty title is a caller asking for an untitled
        # note, which is a row nobody can name in a tree that shows it
        # by name. Omitting `title` is how you ask for the default, and
        # saying so is cheaper than letting them find the blank row.
        if title && title.blank?
          raise ToolFailure.new(
            "title must not be blank -- omit it entirely to use the search's own name, " \
            "which is what burl does when somebody keeps a search from the drawer.")
        end

        query = build_query(args)
        # `#keep_search!` refuses the same thing from the other side --
        # "a query that has not run keeps nothing" -- and here it is the
        # sharper refusal of the two: a stored view that asks nothing
        # answers nothing every time it is opened, forever, and looks
        # like a filter that stopped working rather than one that was
        # never written.
        unless query.runnable?
          raise ToolFailure.new(
            "A view needs something to look for: pass find, or at least one tag, pair, " \
            "prio or group term. kind, in, case, match and lines narrow a search and are " \
            "not one, so a view holding only those would answer nothing every time it is " \
            "opened.")
        end

        note = SmartView.create!(@notes, query, title)

        JSON.build do |json|
          json.object do
            json.field "id", note.id
            json.field "title", note.title
            json.field "parent_id", note.parent_id
            json.field "format", note.format
            # The clauses actually written, which is not always the
            # clauses asked for: a group with no terms is a row nobody
            # filled and does not survive a save (`SmartView.serialize`
            # argues that at length). Reported rather than silently
            # different.
            json.field "query" do
              json.array { SmartView.serialize(query).each { |line| json.string(line) } }
            end
          end
        end
      end

      private def note_create(args : JSON::Any) : String
        parent_id = arg_i64?(args, "parent_id")
        fetch(parent_id) if parent_id
        format = arg_s?(args, "format") || "markdown"
        check_format(format)

        note = @notes.create(parent_id, arg_s(args, "title"),
          body: arg_s?(args, "body") || "", format: format,
          extension: arg_s?(args, "extension"))
        write_result(note)
      end

      # Ticket #297, widened by #407 and #443. Two decisions behind one
      # tool: what this write is based on (`base` or `force`), and which
      # lines it means (`body` or `lines`).
      #
      # ## `base` or `force`, never neither, never both (#407)
      #
      # `base` merges, exactly as it always has -- see `Notes#merge_body`
      # for why a three-way merge through `Blocks#merge_buffer` is the
      # answer rather than a compare-and-swap. `force: true` is the
      # unconditional overwrite `base`'s absence used to mean silently:
      # last-writer-wins, whatever the owner or another assistant wrote
      # since the caller last read this note is gone. Naming it is the
      # whole of #407 -- a caller now has to *say* it means that, rather
      # than get it by omitting an argument nothing warned it was
      # significant. A base the store no longer holds is refused, never
      # quietly downgraded to the forced write.
      #
      # ## `body` or `lines`, never neither, never both (#443)
      #
      # `body` is the original whole-string write and is unchanged in
      # every way, `base` included -- `Notes#merge_body` still derives
      # ids from `base` **by index**, which mislabels every line after a
      # mid-note insertion or deletion (see the ticket; `Notes#merge_body`'s
      # own comment argues why that rule is sound for a whole-body caller
      # with no better information, and it is *not* sound once the caller
      # can give better information). `lines` is that better information:
      # `[{stable_id, text}]`, one entry per line, `stable_id` from a
      # previous `burl_note_read`'s own `blocks` field. A `nil` (omitted)
      # `stable_id` always means a new line -- **never** matched against
      # existing text, even identical text elsewhere in the note. Text
      # matching was considered and rejected (ADR-0016 part 3, "a wrong
      # guess still produces plausible blocks and fails silently"); the
      # rule that survives is the one `Blocks#reconcile` already has,
      # exposed rather than reinvented: a caller that wants a line kept
      # sends its id, and one that doesn't gets a new block.
      #
      # `lines`' ids are checked against `#known_block_ids` before
      # either `Notes` method below ever sees them -- see that method
      # for why an MCP caller needs a narrower rule than the editor
      # `Blocks#merge_buffer` was written for.
      private def note_set_body(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)

        body = arg_s?(args, "body")
        lines = arg_lines?(args, "lines")
        if body.nil? == lines.nil?
          raise ToolFailure.new(
            body ? "Pass exactly one of body or lines, not both." : "burl_note_set_body needs either body (a whole string) or lines " \
                                                                    "(an array of {stable_id, text} -- read the note first with " \
                                                                    "burl_note_read and its blocks field has the ids).")
        end

        base = arg_s?(args, "base")
        force = arg_b?(args, "force") || false
        if base.nil? == !force
          raise ToolFailure.new(
            base ? "Pass exactly one of base or force, not both." : "burl_note_set_body needs either base (the hash burl_note_read " \
                                                                    "returned for the version you edited, so the write is merged) or " \
                                                                    "force: true (an explicit, unconditional overwrite of whatever the " \
                                                                    "owner or another assistant wrote since). Read the note again with " \
                                                                    "burl_note_read and send that read's hash as base, or pass force: " \
                                                                    "true if you mean to discard concurrent writes on purpose.")
        end

        merge = base ? merge_against_base(id, base, lines) : nil

        unless merge
          if lines
            check_known_block_ids!(lines, @notes.blocks.of(id).map(&.stable_id))
            @notes.set_body_lines(id, lines)
          else
            @notes.set_body(id, body.not_nil!)
          end
        end

        write_result(fetch(id), base, merge)
      end

      # **Resolve the base and merge against it, or refuse.** Pulled out
      # of `#note_set_body` because `checks.burl-shape` refused that def
      # at over sixty branching code lines once #548 added the guard
      # below -- and the answer was splitting rather than raising the
      # baseline, for `Migrate.to_v21`'s reason the same day: raising a
      # baseline says "this def is allowed to be this big", where the
      # split says what the parts are.
      #
      # One concept, and it is the whole of what can go wrong between
      # "the caller named a version" and "the merge ran": the hash is
      # not a hash, the base is not this note's, the base has been
      # compacted, the caller sent a body where a base needs ids, or the
      # ids are not the base's.
      private def merge_against_base(id : Int64, base : String,
                                     lines : Array({String?, String})?) : Blocks::BufferMerge
        check_hash(base)
        # **A base-relative write carries ids, and body mode cannot**
        # (#548, ruled by Paul 2026-09-14).
        #
        # `#merge_body` assigns a stable id to each of the caller's
        # lines **by position** against the base
        # (`notes.cr:830`), so the premise it needs is "line i of
        # this body is base's block i". That holds only when the
        # base is the exact version the body was derived from. A
        # base that is merely *real and older* -- the same note, an
        # earlier version, which `#blocks_at` accepts by design --
        # shifts every identity after the first difference, and the
        # three-way merge then does its correct work on wrong ids:
        # a duplicated line, `conflicts: 0`, and in the
        # owner-also-edited variant a #338 gutter mark showing the
        # owner their own line as this caller's proposal.
        #
        # **This does not guard the id invention; it removes the
        # only path that reaches it.** The two options that were
        # priced first both failed on the same axis. A block-count
        # refusal fires where it has no standing -- on every
        # ordinary append, and at `merge_buffer` on every concurrent
        # foreign insert including the editor's own flush -- and
        # still misses a same-count stale base. A per-process memory
        # of the newest hash handed out is one writer's private view
        # of a shared file; Paul's objection is the model rather
        # than the cost: *"i dont wanna rember because there can be
        # multipe writers"*.
        #
        # **Nothing new fires anywhere.** Appending a line is fine,
        # a concurrent foreign write is fine, and every caller whose
        # base is its own read inside one transaction --
        # `task_write.cr`, `#merge_task_body`, the editor's flush --
        # is untouched, which is why `Notes#merge_body` stays.
        #
        # Refused on the arguments before the store is consulted:
        # this is a property of the request, and a caller who sent
        # both a body and a compacted base should hear the half it
        # can act on.
        unless lines
          raise ToolFailure.new(
            "base was given with body, and a base-relative write has to say which line " \
            "is which -- so this write was NOT applied. Body mode assigns block " \
            "identities by position against the base, which is only correct when the " \
            "base is the exact version your body came from; an older hash you still " \
            "hold silently moves every line's identity after the first difference. " \
            "Send lines instead of body: pair the ids in burl_note_read's blocks with " \
            "the lines of the body it returned, in order, one entry per line, and pass " \
            "stable_id null for a line you are adding. If you mean to replace the " \
            "note wholesale and accept losing any concurrent writer's changes, omit " \
            "base.")
        end
        base_blocks =
          begin
            @notes.blocks_at(id, base)
          rescue ex : Notes::BaseMismatch
            raise ToolFailure.new(ex.message.to_s)
          end
        unless base_blocks
          raise ToolFailure.new(
            "base #{base} is no longer in this database's object store, so the merge " \
            "has no base to work from and this write was NOT applied. That version was " \
            "freed by a compaction. Read the note again with burl_note_read, re-apply " \
            "your change to the body it returns, and send that read's hash as base.")
        end
        check_known_block_ids!(lines, base_blocks.map(&.stable_id))
        @notes.merge_body_lines(id, lines, base_blocks, Blocks::Side::Theirs)
      end

      # One line of a note, named by its id and replaced (#511).
      #
      # ## Why this exists when `burl_note_set_body` can already do it
      #
      # It can, and the cost is entirely on the caller's side of the
      # wire. To change one line through `lines`, a caller has to send
      # *every* line back — each with its 32-character id — so a
      # one-line edit to a long note is an argument list the size of the
      # note and then some. #511 measured the shape and found the
      # surface was teaching the more expensive habit: the `lines` form
      # the tool descriptions steer careful writers toward is larger
      # over the wire than the whole-body form it is safer than.
      #
      # **The server is not what this saves.** #511 timed these writes
      # and every one finishes in well under a tenth of a second; the
      # reconstitution below is the same work `burl_note_set_body` does
      # and is not worth avoiding. What it saves is the caller emitting
      # the note to change a line of it, which is the part measured in
      # minutes rather than milliseconds. So this deliberately does the
      # expensive-looking thing — read the note's blocks, substitute one,
      # hand the whole array to the same merge — because the expensive
      # part was never there.
      #
      # ## It is `burl_note_set_body`'s rules, not new ones
      #
      # `base` or `force`, exactly one, with the identical refusals and
      # the identical message when a base has been compacted away: a
      # caller that has learned one of these tools has learned both, and
      # a second policy for the same question is how two surfaces come
      # to disagree. `base` resolves to the blocks the caller *saw* and
      # the substitution is made against those, so this is the same
      # three-way merge with the same `Side::Theirs` rule — a collision
      # leaves the line as the person at the screen has it and queues
      # this side's version for them.
      #
      # The one rule of its own is that `stable_id` has to name a line
      # of the version being edited. `burl_note_set_body` can refuse an
      # unknown id among many known ones; here the id *is* the request,
      # so an id this note does not carry is the whole thing being
      # wrong, and guessing which line was meant is not available.
      private def note_set_line(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        stable_id = arg_s(args, "stable_id")
        text = arg_s(args, "text")

        # `#task_edit`'s rule, for the same reason it gives: one line is
        # one line, and a newline here would make two without the caller
        # ever choosing what either of them says.
        if text.includes?('\n')
          raise ToolFailure.new(
            "text must be one line — this tool replaces a single line of the note, and " \
            "a newline in it would create a second line without you saying what it is. " \
            "Use burl_note_insert_lines to add lines, or burl_note_replace_lines to replace several.")
        end

        base = arg_s?(args, "base")
        force = arg_b?(args, "force") || false
        if base.nil? == !force
          raise ToolFailure.new(
            base ? "Pass exactly one of base or force, not both." : "burl_note_set_line needs either base (the hash burl_note_read " \
                                                                    "returned for the version you read this line's stable_id from, so " \
                                                                    "the write is merged) or force: true (an explicit, unconditional " \
                                                                    "overwrite of whatever the owner or another assistant wrote since). " \
                                                                    "Read the note again with burl_note_read and send that read's hash " \
                                                                    "as base, or pass force: true if you mean to discard concurrent " \
                                                                    "writes on purpose.")
        end

        merge =
          if base
            check_hash(base)
            base_blocks =
              begin
                @notes.blocks_at(id, base)
              rescue ex : Notes::BaseMismatch
                raise ToolFailure.new(ex.message.to_s)
              end
            unless base_blocks
              raise ToolFailure.new(
                "base #{base} is no longer in this database's object store, so the merge " \
                "has no base to work from and this write was NOT applied. That version was " \
                "freed by a compaction. Read the note again with burl_note_read, find the " \
                "line you meant in that read's blocks, and send that read's hash as base.")
            end
            @notes.merge_body_lines(id, line_substitution(base_blocks, stable_id, text),
              base_blocks, Blocks::Side::Theirs)
          end

        unless merge
          @notes.set_body_lines(id, line_substitution(@notes.blocks.of(id), stable_id, text))
        end

        write_result(fetch(id), base, merge)
      end

      # Every line of `blocks`, with the one named by `stable_id`
      # carrying `text` instead of its own.
      #
      # Every id is passed through, which is the point: a line this edit
      # does not name has to arrive at the merge *as itself* rather than
      # as a new line, or a one-line change would re-mint the note.
      private def line_substitution(blocks : Array(Blocks::Block), stable_id : String,
                                    text : String) : Array({String?, String})
        found = false
        lines = blocks.map do |block|
          if block.stable_id == stable_id
            found = true
            {block.stable_id.as(String?), text}
          else
            {block.stable_id.as(String?), block.text}
          end
        end

        unless found
          raise ToolFailure.new(
            "stable_id #{stable_id} is not a line of this note. Ids are globally unique, " \
            "so one from a different note's burl_note_read reaches here and is refused " \
            "rather than guessed at. Read this note with burl_note_read and take the id " \
            "from its blocks field.")
        end

        lines
      end

      # Lines added after one line, named by its id, or at the top
      # (plan 409, slice 1).
      #
      # `#note_set_line`'s shape exactly: the caller sends only what it
      # adds, and the server spells the rest of the note out of the
      # blocks the caller read and hands the whole list to the same
      # merge. The new lines carry no id, so the merge inserts them; every
      # other line arrives as itself.
      #
      # **One rule of its own: the anchor must still be in the note.** A
      # base-relative merge adopts a foreign deletion of an untouched
      # line (`Blocks#merge_buffer`, "Gone from the table"), and the new
      # lines, having no id, would land where the anchor used to be. That
      # is a place the caller never chose, so it is refused, naming the
      # line, with nothing written (plan 409's AC 3). A line re-minted by
      # a whole-body writer since the read is refused the same way: its
      # id is gone, and which line inherits its place is the merge's
      # guess, not the caller's.
      #
      # The check is `require_line`, made by the write transaction on its
      # own read (`Notes#require!`). It was a read here first, before the
      # merge opened its transaction, and a deletion landing between the
      # two gave exactly the failure the check exists to refuse
      # (burl-ff, 2026-10-14).
      #
      # Inserting into an empty note replaces its one empty line rather
      # than leaving it under the new ones: `""` is stored as one empty
      # block, and `["x", "y"]` into it is `"x\ny"`, not `"x\ny\n"`.
      #
      # `under` (plan 409 slice 3) names a markdown heading instead of a
      # line, and the lines go at the END of its section: after the
      # section's last line that is not blank, so the blank line that
      # separates it from the next heading stays where it was. The section
      # is found in the blocks the edit is made against -- the read's,
      # under `base` -- and that line is then the anchor, refused if gone
      # as `after` is. A heading that is missing or ambiguous is refused
      # before anything is written (`#resolve_section`).
      private def note_insert_lines(args : JSON::Any) : String
        id = arg_i64(args, "id")
        note = fetch(id)
        after = arg_s?(args, "after")
        under = arg_s?(args, "under")
        if after && under
          raise ToolFailure.new("Pass after or under, not both: after names the line to insert below, " \
                                "under a heading whose section the lines go at the end of.")
        end
        texts = arg_one_line_texts(args, "lines", "burl_note_insert_lines", allow_empty: false)
        edit_lines(args, id, "burl_note_insert_lines") do |blocks, forced|
          anchor = under ? section_end(note, blocks, under) : after
          at = anchor ? blocks.index { |block| block.stable_id == anchor } : -1
          raise ToolFailure.new(unknown_line(anchor.not_nil!, forced)) unless at
          lines = blocks.map { |block| {block.stable_id.as(String?), block.text} }
          lines.insert_all(at + 1, texts.map { |text| {nil.as(String?), text} })
          empty = blocks.size == 1 && blocks[0].text.empty?
          {empty ? lines.reject { |line| line[0] == blocks[0].stable_id } : lines, anchor}
        end
      end

      # The id of the last line of `under`'s section that is not blank: the
      # heading's own line when the section is otherwise empty.
      private def section_end(note : Note, blocks : Array(Blocks::Block), under : String) : String
        section = resolve_section(note, blocks, under, "under")
        last = (section.first..section.last).reverse_each.find { |i| !blocks[i].text.blank? } || section.first
        blocks[last].stable_id
      end

      # A run of lines, `from` to `to` inclusive, replaced by `lines`;
      # none deletes the run (plan 409, slice 2).
      #
      # The replacements are new lines and the run's lines are not named,
      # so to the merge this is a deletion and an insertion: a line in
      # the run that somebody else edited since the read outlives its
      # deletion (deletion loses to edit, `Blocks#merge_buffer`), and a
      # line outside the run is untouched. Reusing the run's ids for the
      # first replacements was the alternative, and it would have Diff3'd
      # a stranger's edit into text the caller wrote to replace it.
      private def note_replace_lines(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        from = arg_s(args, "from")
        to = arg_s(args, "to")
        texts = arg_one_line_texts(args, "lines", "burl_note_replace_lines", allow_empty: true)
        edit_lines(args, id, "burl_note_replace_lines") do |blocks, forced|
          first = blocks.index { |block| block.stable_id == from } || raise ToolFailure.new(unknown_line(from, forced))
          last = blocks.index { |block| block.stable_id == to } || raise ToolFailure.new(unknown_line(to, forced))
          if last < first
            raise ToolFailure.new(
              "to (#{to}) comes before from (#{from}) in this note, so the run is empty " \
              "and nothing was replaced. from is the run's first line and to its last; " \
              "pass the same id as both to replace one line.")
          end
          lines = blocks.map { |block| {block.stable_id.as(String?), block.text} }
          lines[first..last] = texts.map { |text| {nil.as(String?), text} }
          {lines, nil}
        end
      end

      # `base` or `force`, the blocks the edit is made against, and the
      # write: `#note_set_line`'s steps, for the tools that change how
      # many lines a note has. The block turns the blocks the caller read
      # (or, under `force`, the note's current blocks) into the note's
      # whole new line list; its second argument says which it was given.
      # The block also names the line the edit is anchored to, or nil: it is
      # refused inside the write if that line is gone. From the block
      # because `under` finds its anchor in the blocks the block is given.
      private def edit_lines(args : JSON::Any, id : Int64, tool : String,
                             & : Array(Blocks::Block), Bool -> {Array({String?, String}), String?}) : String
        base = arg_s?(args, "base")
        force = arg_b?(args, "force") || false
        if base.nil? == !force
          raise ToolFailure.new(
            base ? "Pass exactly one of base or force, not both." : "#{tool} needs either base (the hash burl_note_read " \
                                                                    "returned for the version you read these lines' ids from, so the " \
                                                                    "write is merged) or force: true (an explicit, unconditional " \
                                                                    "overwrite of whatever the owner or another assistant wrote since). " \
                                                                    "Read the note again with burl_note_read and send that read's hash " \
                                                                    "as base, or pass force: true if you mean to discard concurrent " \
                                                                    "writes on purpose.")
        end

        merge =
          begin
            if base
              check_hash(base)
              base_blocks =
                begin
                  @notes.blocks_at(id, base)
                rescue ex : Notes::BaseMismatch
                  raise ToolFailure.new(ex.message.to_s)
                end
              unless base_blocks
                raise ToolFailure.new(
                  "base #{base} is no longer in this database's object store, so the merge " \
                  "has no base to work from and this write was NOT applied. That version was " \
                  "freed by a compaction. Read the note again with burl_note_read, find the " \
                  "lines you meant in that read's blocks, and send that read's hash as base.")
              end
              lines, require_line = yield(base_blocks, false)
              @notes.merge_body_lines(id, lines, base_blocks, Blocks::Side::Theirs, require_line: require_line)
            else
              lines, require_line = yield(@notes.blocks.of(id), true)
              @notes.set_body_lines(id, lines, require_line: require_line)
              nil
            end
          rescue ex : Notes::LineGone
            raise ToolFailure.new(line_gone(ex.stable_id))
          end

        write_result(fetch(id), base, merge)
      end

      # `key` as an array of single lines. The rule is `#note_set_line`'s:
      # a newline would make a line nobody chose to write.
      private def arg_one_line_texts(args : JSON::Any, key : String, tool : String,
                                     allow_empty : Bool) : Array(String)
        texts = arg_strings?(args, key) || raise ToolFailure.new("#{tool} needs #{key}, an array of strings, one per line.")
        if texts.empty? && !allow_empty
          raise ToolFailure.new("#{key} is empty, so there is nothing to insert. Send one string per line to add.")
        end
        if texts.any?(&.includes?('\n'))
          raise ToolFailure.new(
            "Each entry in #{key} must be one line -- a newline in one would create a line " \
            "you did not send as its own entry. Split it into one string per line.")
        end
        texts
      end

      # An id the blocks the edit was made against do not hold. Under
      # `force` those are the note's current blocks, and there is no read
      # version to speak of (burl-ff's X3).
      private def unknown_line(stable_id : String, forced : Bool) : String
        return line_gone(stable_id) if forced
        "#{stable_id} is not a line of the version you read. Ids are globally unique, so one " \
        "from a different note's burl_note_read, or from a later read sent with an older " \
        "base, reaches here and is refused rather than guessed at. Read this note with " \
        "burl_note_read and take the ids, and the hash, from that one read."
      end

      private def line_gone(stable_id : String) : String
        "#{stable_id} is not in this note now -- it was deleted or rewritten since your read, " \
        "or belongs to another note -- so nothing was written. Read the note again with " \
        "burl_note_read and take the line from that read's blocks."
      end

      # Refuses any `lines` entry whose `stable_id` is not one of
      # `known` -- the ids `base` actually named, or (with `force`) the
      # ids this note currently has. Neither `Blocks#merge_buffer` nor
      # `Blocks#reconcile` is changed by this; both keep the rule they
      # already had (an id neither knows is a *resurrection*, trusted
      # rather than refused -- correct for the editor, whose ids only
      # ever come from its own undo snapshot of this note).
      #
      # An MCP caller is a different kind of caller and needs a
      # narrower rule. `blocks.stable_id` is `UNIQUE`, **globally**, not
      # per note (schema.sql) -- so a `stable_id` copied from a
      # different note's `burl_note_read` (or simply invented) reaches
      # `#reconcile`'s "id the table does not have" branch and attempts
      # a raw `INSERT` under an id another note's block already owns.
      # Today that surfaces as a bare `SQLite3::Exception` out of an MCP
      # call instead of a clean refusal; if the constraint were ever
      # relaxed it would silently steal that block's identity instead.
      # Refusing here costs nothing on the overwhelmingly common case
      # (every id the caller sends came from this note's own last read)
      # and forecloses both.
      private def check_known_block_ids!(lines : Array({String?, String}), known : Array(String)) : Nil
        known_set = known.to_set
        lines.each do |line|
          id = line[0]
          next unless id
          next if known_set.includes?(id)
          raise ToolFailure.new(
            "lines names stable_id #{id.inspect}, which this note does not have. A " \
            "missing stable_id always means a new line -- omit it rather than " \
            "guessing one -- and an id from a different note's burl_note_read can " \
            "never be reused here. Read this note again with burl_note_read and use " \
            "the ids its blocks field returns.")
        end
      end

      # `Notes#append_body`, and **not** a read of the body followed by a
      # `#set_body` of the concatenation, which is what this was until
      # #315.
      #
      # That shape read the whole note, held it across two transactions
      # it did not own and wrote it back, so two assistants appending to
      # one note at the same time -- which is not an edge case here, it
      # is the workflow this server exists for -- raced three ways at
      # once. The blank-line rule it carried lives in
      # `Blocks#append_paragraph` now, together with the argument for
      # why it is the same rule and not merely a similar one.
      private def note_append(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        @notes.append_body(id, arg_s(args, "text"))
        write_result(fetch(id))
      end

      private def note_rename(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        @notes.rename(id, arg_s(args, "title"))
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      # The archive transition (#538), and the only tool here that sets
      # the flag. There is deliberately no inverse: `mcp_spec` asserts
      # that no tool name matches `unarchive`, the same shape #149 uses
      # for `resolve|import|drain`, because "an assistant archives, only
      # a person un-archives" is a property of the tool *surface* rather
      # than of any handler's body.
      #
      # Refuses an already-archived note with a message about that
      # rather than falling through to the read-only refusal, which
      # would be true and would read as a bug.
      private def note_archive(args : JSON::Any) : String
        id = arg_i64(args, "id")
        note = fetch(id)
        if note.archived?
          raise ToolFailure.new("note #{id} (#{note.title.inspect}) is already archived")
        end
        begin
          Burl::Archive.archive!(@notes, id)
        rescue ex : Burl::Archive::Error
          raise ToolFailure.new(ex.message || "cannot archive note #{id}")
        end
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      private def note_move(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        parent_id = arg_i64?(args, "parent_id")
        fetch(parent_id) if parent_id

        # `sort_key` is computed through the same two helpers the UI's
        # own reparenting uses rather than invented here: `after_id` puts
        # the note between that sibling and whatever follows it, and its
        # absence appends as the last child. Handing the model a raw
        # fractional key would expose `Burl::SortKey`'s encoding as an
        # API, which is exactly the sort of internal a tool surface should
        # not make callers reason about — and, since every key carries the
        # writing device's suffix, one the model could not construct
        # correctly anyway.
        sort_key =
          if after_id = arg_i64?(args, "after_id")
            after = fetch(after_id)
            unless after.parent_id == parent_id
              raise ToolFailure.new("after_id #{after_id} is not a child of #{parent_id ? parent_id.to_s : "the root"}")
            end
            following = @notes.children(parent_id)
              .find { |sibling| sibling.sort_key > after.sort_key }
            @notes.sort_key_between(after.sort_key, following.try(&.sort_key))
          else
            @notes.next_sort_key(parent_id)
          end

        # `Notes::CycleError` is raised rather than caught: it reaches the
        # model as an `isError` result, which is precisely the case where
        # it can pick a different parent and try again.
        @notes.move(id, parent_id, sort_key)
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      private def note_set_format(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        format = arg_s(args, "format")
        check_format(format)
        @notes.set_format(id, format)

        # `extension` rides on this tool rather than getting one of its
        # own (ticket #160), and that is a decision rather than a
        # shortcut. The two answer one question -- what this note *is* --
        # and the only moment a model has to set an extension is the
        # moment it makes a note a `'code'` note. A separate
        # `burl_note_set_extension` would be a sixth note-mutating tool
        # for one nullable column, and would make the obvious sequence
        # ("make it code, call it Crystal") two round trips with a note
        # that has no highlighting in between.
        #
        # **Presence, not truthiness.** `#arg_s?` folds an absent key and
        # an explicit `null` into the same `nil`, and here they have to
        # mean different things: absent leaves whatever the note had,
        # `null` clears it. Without the distinction there would be no way
        # to take an extension back off a note, and no way to change a
        # note's format without disturbing one.
        if extension_given?(args)
          @notes.set_extension(id, arg_s?(args, "extension"))
        end
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      # Was `key` written in the arguments at all, whatever its value?
      # See `#note_set_format` for why that is a different question from
      # the one `#arg_s?` answers — and one `#task_edit` asks of
      # `priority` and `due` too, where absent must leave the field
      # alone while an explicit `null` clears it.
      private def extension_given?(args : JSON::Any) : Bool
        arg_given?(args, "extension")
      end

      private def note_delete(args : JSON::Any) : String
        id = arg_i64(args, "id")
        note = fetch(id)

        # Captured before the delete, root first, exactly as
        # `EditController#delete_selected` does it — and returned to the
        # caller, because on this side of the app there is no undo stack
        # to put it on. The payload *is* the undo, and
        # `burl_note_restore` takes it back verbatim.
        #
        # Root-first order matters on the way back in: `restore`
        # reinserts by explicit id, and a child whose parent is not there
        # yet fails the schema's foreign key.
        captured = [note] + @notes.subtree(id, UNBOUNDED_DEPTH)
        # The blocks the cascade takes with them (ADR-0016 part 3, ticket
        # #40). Same argument as `stable_id` in `#write_note`, one level
        # down: a note's blocks carry the identities its content hash is
        # built from, so a restore that re-split the body would give the
        # text back under a thousand new block ids and every peer would
        # read that as a thousand deletions and a thousand creations. The
        # payload is the only undo on this side, so the payload has to
        # carry them.
        blocks = @notes.subtree_blocks(id)
        @notes.delete(id)

        JSON.build do |json|
          json.object do
            json.field "deleted", captured.size
            json.field "notes" do
              json.array { captured.each { |n| write_note(json, n, body: true) } }
            end
            json.field "blocks" do
              json.array do
                blocks.each do |block|
                  json.object do
                    json.field "note_id", block.note_id
                    json.field "stable_id", block.stable_id
                    json.field "ordinal", block.ordinal
                    json.field "text", block.text
                    json.field "rich_spans", block.rich_spans
                  end
                end
              end
            end
          end
        end
      end

      private def note_restore(args : JSON::Any) : String
        rows = args["notes"]?.try(&.as_a?)
        raise ToolFailure.new("Missing required argument: notes (an array)") unless rows

        # Blocks are grouped by the note they belong to, and their absence
        # is tolerated for the reason `#note_from`'s fallbacks are: this
        # is an undo, and a payload from an older client should still give
        # the text back. Without them `Notes#restore` re-splits the body,
        # which is the right answer for an import and a lossy one for an
        # undo -- the words come back, the identities do not.
        by_note = Hash(Int64, Array(Blocks::Block)).new { |h, k| h[k] = [] of Blocks::Block }
        args["blocks"]?.try(&.as_a?).try &.each do |row|
          object = row.as_h? || raise ToolFailure.new("Each entry in blocks must be an object")
          entry = JSON::Any.new(object)
          note_id = arg_i64(entry, "note_id")
          by_note[note_id] << Blocks::Block.new(
            # A rowid nothing reads: `Blocks#restore_all` inserts without
            # one and lets SQLite assign it, exactly as `notes.id` is the
            # one identity `#note_from` does *not* invent a fallback for.
            id: 0_i64,
            note_id: note_id,
            ordinal: arg_s(entry, "ordinal"),
            text: arg_s?(entry, "text") || "",
            rich_spans: arg_s?(entry, "rich_spans"),
            stable_id: arg_s?(entry, "stable_id") || Blocks.new_stable_id,
          )
        end

        notes = rows.map do |row|
          object = row.as_h? || raise ToolFailure.new("Each entry in notes must be an object")
          note_from(JSON::Any.new(object))
        end
        # One window: a top row refused inside the Archive puts none back.
        restored = @notes.restore_subtree(notes, by_note)

        JSON.build do |json|
          json.object do
            json.field "restored", restored.size
            json.field "notes" do
              json.array { restored.each { |n| write_note(json, n, body: false) } }
            end
          end
        end
      end
    end
  end
end
