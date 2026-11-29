require "./diff3"
require "./write_conflicts"

module Burl
  # `Blocks#merge_buffer`, the three-way flush of an editor's buffer, and
  # the `Side` and `BufferMerge` it takes and answers with. Moved out of
  # blocks.cr whole and unchanged (plan 285, 2026-11-29): with
  # `BufferMerge#buffer_ids` it held that file over burl-shape's 500
  # non-comment lines.
  class Blocks
    # Whose buffer `#merge_buffer` is being handed, which is the one
    # thing it cannot work out for itself and the one thing #338 needs it
    # to know.
    #
    # The two callers are mirror images. `Notes#merge_body_lines` is the
    # editor flushing what somebody is typing, so the buffer is **mine**
    # and the table holds a second writer's work. `Notes#merge_body` is
    # ADR-0015's whole-body writer arriving over the wire, so the buffer
    # is **theirs** and the table holds what the person at the screen
    # last saved. Every other branch of the merge treats those the same
    # and is right to -- a foreign insert is kept whoever is asking. The
    # collision branch cannot: #338 decides that the body goes on holding
    # the version belonging to the person at the screen, and which of the
    # two arguments that is depends entirely on who called.
    #
    # There is no default. A caller that guessed wrong would silently
    # publish a remote writer's text over somebody's open editor, which
    # is precisely the failure the ticket exists to end, so the enum is
    # required and each call site says which it is out loud.
    enum Side
      # The buffer is the person's own -- burl's editor, flushing.
      Mine
      # The buffer arrived from a second writer -- the MCP server, the
      # CLI, anything holding a whole body and a base.
      Theirs
    end

    # What `#merge_buffer` did, and what its caller owes in return.
    #
    # `ids` is one stable id per line the note now spells -- parallel to
    # the caller's own lines exactly when `diverged` is false, which is
    # the only case a caller may write them back into its buffer.
    # `diverged` true means the database now holds content the buffer
    # does not spell (a foreign block kept, a foreign edit adopted, a
    # composed merge), and the buffer's owner must reload rather than
    # trust its own lines. `body` is the merged text, so `Notes` can
    # re-derive links without re-reading the rows.
    #
    # `conflicts` counts overlapping edits, which since #338 are queued
    # into `write_conflicts` rather than written into the body as
    # adjacent line pairs. **A conflict no longer implies `diverged`**,
    # and that is the visible half of the change for a `Side::Mine`
    # caller: the body keeps the line the buffer already holds, so the
    # ids stay parallel, the editor keeps its caret, and nothing is
    # yanked out from under somebody mid-word. It was the old doubling
    # that forced a reload, not the collision.
    #
    # `blocks` is the note's rows as this merge left them, read on the
    # transaction's own connection before it committed (#417). It is
    # what an undiverged caller advances its base to, and it exists
    # because the obvious alternative -- re-reading the rows once the
    # call has returned -- is a read outside the write with nothing
    # bounding the gap, which is the whole of that ticket.
    # `#reconcile_on` carries the argument.
    #
    # **It is the note's rows and not the caller's lines**, so it is
    # meaningful on the diverged path too: it is precisely the list a
    # diverged caller would have had to re-read to rebuild itself. Only
    # `ids` carries the parallel-to-my-buffer promise, and only when
    # `diverged` is false.
    #
    # `buffer_ids` is parallel to the caller's lines on either path: the id
    # each line ended up under, or nil for a line that adopted a foreign
    # deletion and is not in the note. A line the caller had never stored
    # (a nil id) gets the id this merge minted for it, which is how a
    # diverged caller finds a newly typed line in `blocks` (#276's
    # follow-up, note 664: its styling was dropped because nothing said
    # which new block it became).
    record BufferMerge,
      ids : Array(String),
      body : String,
      diverged : Bool,
      conflicts : Int32,
      blocks : Array(Block),
      buffer_ids : Array(String?) = [] of String?

    # `#reconcile` for a buffer that also remembers what it was **loaded
    # from** -- ticket #270, and the gap that ticket names is exactly the
    # one sentence `#reconcile`'s contract could not say: "a block in
    # the table that the buffer does not name is deleted". True for the
    # blocks the buffer was seeded with and does not name *any more* --
    # those are the user's deletions -- and false for a block a second
    # writer (ADR-0015's assistant, another burl, the CLI) created while
    # the buffer was open, which the buffer has never seen and therefore
    # cannot name. Without `base`, `#reconcile` cannot tell the two
    # apart, and every external write died on the buffer's next flush.
    #
    # `base` is the block list the buffer was built from
    # (`Blocks#of(note_id)` at load time), and every question below is a
    # three-way comparison against it, block by block:
    #
    # - in `current`, not in `base`, not named by the buffer -- a
    #   **foreign insert**. Kept, at its own ordinal.
    # - in `base`, not named by the buffer -- the user really deleted
    #   the line. Doomed, as before -- unless a second writer *edited*
    #   it since base, in which case the edit outlives the deletion (the
    #   same "deletion loses to edit" rule `Import` documents).
    # - named by the buffer with both sides moved since base -- an
    #   **overlapping edit**. `Diff3.merge` per block first, which stays
    #   inside its size envelope because a block is one line; where the
    #   two edits genuinely collide, the line keeps the version belonging
    #   to the person at the screen and the other one is **queued into
    #   `write_conflicts`** (#338).
    #
    # ## The collision branch, and what #338 changed about it
    #
    # This comment used to end that last bullet with "the foreign text
    # survives *beside* it as the next line", and argue for it: queueing
    # was where it wanted to end up, `merge_conflicts` was drain-shaped
    # (a NOT NULL import to reference, three pinned store hashes) and a
    # live-save conflict has none of those, so keeping both lines
    # destroyed nothing and was visible in the reloaded buffer.
    #
    # The first half of that was right and is now done -- ticket #338
    # gave the live-save case its own table, shaped for it, and
    # `Burl::WriteConflicts` carries the argument. The second half was
    # wrong in a way a live demonstration made obvious. "Visible in the
    # reloaded buffer" is only visible to somebody who notices a line
    # they did not write appearing under one they did; the count went to
    # the *other* writer, over the wire, and the person whose text it was
    # got an extra line and no signal. It was also permanent: nothing in
    # burl could tell a doubled line from prose, so nothing could ever
    # offer to resolve it.
    #
    # So the collision now keeps exactly one line and files the other
    # where a person can be shown it. **Which one it keeps is `side`**,
    # and that argument exists for no other reason.
    #
    # One wrinkle `base` also has to absorb: `#replace_all` -- the path
    # every whole-body writer takes, including the MCP server -- edits a
    # line by re-minting its `stable_id` in the same slot. A foreign
    # edit therefore usually arrives as "base id gone, unknown id at the
    # identical ordinal", and matching those back up (the `successor`
    # map) is what stops an idle buffer from resurrecting the old line
    # *beside* the new one.
    #
    # The write itself is delegated to `#reconcile`: this method only
    # computes the line list the note should spell, and hands it over,
    # so there is exactly one implementation of ordinals, resurrection
    # and deferral. The read here and the read inside `#reconcile` are
    # two queries, not one transaction; a writer landing between them
    # meets the old behaviour for that one write. That window is a
    # frame's fraction where the bug this closes was open for the whole
    # life of the buffer.
    #
    # ## `force:` -- a write that read nothing (plan 284 slice 1)
    #
    # A forced MCP write has no base, because the caller named none. It
    # may not overwrite a person's text on that account, and Paul ruled
    # how it behaves on 2026-11-22: *"No: your text stays, the forced
    # lines are filed as 'sent'"*. So `force` stands in a base that says
    # the one thing true of every line: nobody agreed on what it said.
    # Each current row is its own ancestor with its text blanked, and
    # the three-way rules below then give the answer the ruling asks
    # for, with no second rule to drift from these:
    #
    # - a line that is empty now takes the forced text with no question
    #   (the buffer moved, the table did not);
    # - a line that has text and is sent different text keeps its text,
    #   and the forced one is queued as `Submitted` ("sent");
    # - a line that has text and is sent empty, or is not sent at all,
    #   is kept and the merge reports `diverged`;
    # - a line sent with no id is inserted.
    #
    # `Diff3` still runs and cannot compose here: against a blank ancestor
    # two different non-empty lines are two insertions at offset 0, which
    # `Diff3.overlapping?` always calls a collision, so `merge` answers nil
    # and the line is filed. (A mutant that bypasses it survives for that
    # reason: it is the same answer.) The row's `base_text` is nil, "no
    # common ancestor", rather than the blank this method made up.
    #
    # The conflict rows go in **before** `#reconcile`, inside that same
    # unlocked window, and the order is chosen rather than incidental --
    # `WriteConflicts.queue!` says why a crash between the two must land
    # on the side of a duplicate question rather than a deleted answer.
    def merge_buffer(note_id : Int64, lines : Array({String?, String}),
                     base : Array(Block), side : Side, resupplied : Array(String)? = nil, force : Bool = false) : BufferMerge
      # #277: one read, taken **inside** the write transaction that will
      # act on it, on that transaction's own connection.
      #
      # This used to read here, compute the whole merge, and hand the
      # line list to `#reconcile`, which read again -- two queries, no
      # transaction, and a write landing between them was invisible to
      # the plan and present for the doom-list. `#reconcile` then deleted
      # it as a line the merged list does not name, which is the right
      # thing to do with the list it was handed and the wrong list.
      # Measured: `diverged` false, `conflicts` 0, no `write_conflicts`
      # row, and the other writer's line simply gone.
      #
      # The shape is `#replace_all`'s, which fixed this exact defect for
      # ordinals in #315 -- "a `current` fetched before the lock was held
      # is exactly how two peers ended up computing the same
      # `blocks.ordinal`". The same sentence with `blocks.ordinal`
      # replaced by "the set of blocks that exist" is #277.
      #
      # **The deadlock `#replace_all` warns about is not this.** That one
      # is about `Merkle#touch!` running *inside* the write transaction,
      # because it opens its own; the `touch_or_defer!` below stays
      # outside for exactly that reason, as it always did one level down
      # in `#reconcile`.
      #
      # **The lock is taken with nothing to do at exactly two sites, and
      # the claim that used to stand here was false when written (#104).**
      # It said "every `App#flush_body!` call site is gated on
      # `@body_autosaver.dirty?`, so nothing reaches here with no work to
      # do".
      #
      # Counted mechanically on 2026-09-13 -- **23 call sites**:
      #
      # - **13** gated on `@body_autosaver.dirty?`.
      # - **2** gated on something that reduces to it: `flushed`
      #   (app.cr:2928) is `dirty?`, and `body_due` (app.cr:4622) is
      #   false unless the buffer is dirty.
      # - **1** gated on `@mode == Mode::EditBody` (app_actions.cr:1040),
      #   which is a *mode* gate and not a dirty gate at all.
      # - **7** bare.
      #
      # **But "bare" is not the same as "can flush with nothing to do",
      # and that is the correction the first correction missed.** Five of
      # the seven sit on the line *after* the code that dirtied the
      # buffer -- `@body_autosaver.edited` at app_table_cell.cr:328,
      # app_todotxt.cr:635, app_matrix.cr:1361 and
      # app_markdown_tasks.cr:302, and `insert_text` at
      # app_attachments.cr:1075. A dirty guard there is a tautology.
      #
      # So the population that reaches here with no work to do is **two**:
      # `#leave_body_editor!` (app_body.cr:840), which flushes on the way
      # out of the editor whether or not a key was pressed, and
      # `#script_remote_write!` (app_write_conflicts.cr:728), which is a
      # scenario hook.
      #
      # The behaviour is right and the reason was wrong, which is the
      # worse way round: an idle flush merges to a no-op rather than
      # clobbering, and `buffer_merge_spec.cr`'s "104:" example is that
      # case asserted. **The cost is unmeasured** -- nobody has counted
      # how often either site fires or what the lock is worth there -- and
      # this comment should not acquire a second unmeasured claim in
      # place of the first. If it matters, measure it; do not gate those
      # two on the strength of this paragraph, because
      # `#leave_body_editor!` flushing unconditionally is a decision
      # (`app_body.cr:820-822` states it) and not an oversight.
      ids = [] of String
      buffer_ids = [] of String?
      merged_body = ""
      diverged = false
      conflicts = 0
      # #417: the rows this merge leaves behind, taken inside the same
      # transaction. Declared out here rather than returned from the
      # block because `#deferring` yields for the connection, not for a
      # value.
      written = [] of Block
      deferring(note_id) do |conn|
        current = of(conn, note_id)
        # `force`: the ancestor is each current row with its text blanked, taken from
        # this same read. See `#merge_buffer`'s `force` paragraph.
        base = current.map(&.copy_with(text: "")) if force
        base_by_id = {} of String => Block
        base.each { |block| base_by_id[block.stable_id] = block }
        current_by_id = {} of String => Block
        current.each { |block| current_by_id[block.stable_id] = block }
        named = Set(String).new
        lines.each { |line| line[0].try { |id| named << id } }

        # `#replace_all`'s re-mint, matched back up: a current block whose
        # id neither base nor the buffer knows, sitting at the exact
        # ordinal of a base block that is itself gone, is that base
        # block's successor -- same slot, new identity, a foreign *edit*
        # rather than a foreign insert-plus-delete.
        base_by_ordinal = {} of String => Block
        base.each { |block| base_by_ordinal[block.ordinal] = block }
        successor = {} of String => Block
        succeeded = Set(String).new
        current.each do |block|
          next if base_by_id.has_key?(block.stable_id)
          predecessor = base_by_ordinal[block.ordinal]?
          next unless predecessor
          next if current_by_id.has_key?(predecessor.stable_id)
          successor[predecessor.stable_id] = block
          succeeded << block.stable_id
        end

        # Everything that must survive without the buffer speaking for it,
        # to be spliced between the buffer's lines where its ordinals put
        # it. Two kinds land here: **foreign inserts** (in `current`, in
        # neither `base` nor the buffer), and a base block the user
        # deleted that a second writer *edited* since base -- deletion
        # loses to edit, so the live version stays. A deleted line nobody
        # touched appears in neither list and falls to `#reconcile`'s
        # doom, which is what a deletion is.
        foreign = current.select do |block|
          !base_by_id.has_key?(block.stable_id) &&
            !succeeded.includes?(block.stable_id) &&
            !named.includes?(block.stable_id)
        end
        base.each do |block|
          next if named.includes?(block.stable_id)
          live = current_by_id[block.stable_id]? || successor[block.stable_id]?
          next unless live
          foreign << live if live.text != block.text
        end
        foreign.sort_by!(&.ordinal)

        merged = [] of {String?, String}
        # For each of `lines`, where its own entry went in `merged`, or nil
        # when it went nowhere (it adopted a foreign deletion): read back
        # against `#reconcile_on`'s ids as `BufferMerge#buffer_ids`.
        rows = [] of Int32?
        diverged = false
        conflicts = 0
        next_foreign = 0
        # `{block stable id, base text, the version that did not keep the
        # line}`, collected rather than written as they are found: the
        # write is one statement per row against `write_conflicts` and it
        # wants the note's `stable_id`, which is a query worth not making
        # on the overwhelmingly common merge that collides with nothing.
        queued = [] of {String, String?, String, WriteConflicts::Origin}

        lines.each do |line|
          id = line[0]
          text = line[1]
          unless id
            # A line that has never been stored: `#reconcile`'s nil-id
            # insert, untouched by any of this.
            rows << merged.size # rule:bufferidsnew
            merged << {nil, text}
            next
          end
          held = base_by_id[id]?
          unless held
            # An id base never held. Either a resurrection out of the
            # editor's undo snapshot or a base that is somehow behind its
            # buffer; both times the buffer is the authority, exactly as
            # it was for every id before base existed.
            rows << merged.size
            merged << {id.as(String?), text}
            next
          end
          live = current_by_id[id]? || successor[id]?
          unless live
            # Gone from the table with no successor at its slot: a
            # foreign deletion. The user's unchanged line adopts it; a
            # line the user *edited* outlives it, by resurrection --
            # deletion loses to edit, in both directions.
            if text == held.text
              rows << nil
              diverged = true
            else
              rows << merged.size
              merged << {id.as(String?), text}
            end
            next
          end
          while next_foreign < foreign.size && foreign[next_foreign].ordinal < live.ordinal
            merged << {foreign[next_foreign].stable_id.as(String?), foreign[next_foreign].text}
            diverged = true
            next_foreign += 1
          end
          # Every branch below adds exactly one entry for this line.
          rows << merged.size
          live_id = live.stable_id.as(String?)
          if text == live.text
            merged << {live_id, text}
          elsif live.text == held.text
            # Only the buffer moved: the ordinary edit, written as ever.
            merged << {live_id, text}
          elsif text == held.text
            # Only the table moved: a foreign edit under an idle line.
            # The stale buffer text must not win -- this branch existing
            # is most of what #270 is about.
            merged << {live_id, live.text}
            diverged = true
          elsif composed = Diff3.merge(held.text, text, live.text)
            # Both moved, in regions that do not overlap. One line's text
            # is well inside Diff3's envelope, which is the granularity
            # that module was scoped to all along.
            merged << {live_id, composed}
            diverged = true
          else
            # Both moved, overlapping. One version keeps the line and the
            # other is queued for a person to answer (#338); `side` says
            # which, and the method comment says why that is the only
            # question this branch cannot answer for itself.
            #
            # **`diverged` is deliberately not set on the `Mine` arm.** The
            # line the buffer already holds is the line the note now
            # spells, so the ids stay parallel and the editor keeps its
            # caret -- the old doubling set the flag because it inserted a
            # line the buffer did not have, and a reload mid-word was that
            # insertion's cost rather than the collision's. On the `Theirs`
            # arm it is set for the same reason every other foreign-wins
            # branch above sets it: the caller's body is now precisely what
            # the note does not say.
            #
            # **The kept line keeps `live_id`, exactly as it always did.**
            # Which side owns a block's identity after a collision is
            # ADR-0016's question and is deliberately untouched here -- the
            # owner settled it on #338 as "as long as I know who is mine
            # and what is theirs I don't care who keeps the id". What is
            # gone is the *second* line this branch used to append under a
            # fresh id; what is recorded instead is `origin`, which says
            # how the filed version arrived rather than leaving that to be
            # inferred from an id that means something else.
            keeper, filed, origin = case side
                                    in Side::Mine
                                      {text, live.text, WriteConflicts::Origin::Stored}
                                    in Side::Theirs
                                      {live.text, text, WriteConflicts::Origin::Submitted}
                                    end
            merged << {live_id, keeper}
            queued << {live.stable_id, force ? nil : held.text, filed, origin}
            conflicts += 1
            diverged = true if side.theirs?
          end
        end
        while next_foreign < foreign.size
          merged << {foreign[next_foreign].stable_id.as(String?), foreign[next_foreign].text}
          diverged = true
          next_foreign += 1
        end
        # `""` is one empty block, never zero rows -- the round trip's
        # rule, kept even if every line above adopted a foreign deletion.
        merged << {nil, ""} if merged.empty?

        # On `conn`, with the reads and `#reconcile_on`'s writes, since
        # #277. The comment above used to argue the *order* of these two
        # against a crash between them -- `WriteConflicts.queue!` says a
        # crash there must land on the side of a duplicate question rather
        # than a deleted answer. That argument is now moot rather than
        # wrong: one transaction commits both or neither, so there is no
        # between. The order is kept anyway, because it costs nothing and
        # the reasoning is still the right reasoning if either ever leaves
        # this block.
        unless queued.empty?
          note_stable_id = conn.query_one(
            "SELECT stable_id FROM notes WHERE id = :note_id", note_id, as: String)
          queued.each do |(block_stable_id, base_text, theirs_text, origin)|
            WriteConflicts.queue!(conn, note_stable_id, block_stable_id, base_text,
              theirs_text, origin)
          end
        end

        ids, written = reconcile_on(conn, note_id, merged, resupplied)
        merged_body = Blocks.join(merged.map { |line| line[1] })
        buffer_ids = rows.map { |row| row.try { |at| ids[at]? } }
      end
      # Outside the transaction, for `#reconcile`'s reason: `Merkle#touch!`
      # opens its own.
      touch_or_defer!(note_id)
      BufferMerge.new(ids, merged_body, diverged, conflicts, written, buffer_ids)
    end
  end
end
