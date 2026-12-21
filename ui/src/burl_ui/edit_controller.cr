require "burl-backend/burl"
require "raylib-widgets/tree_view"

module Burl
  module UI
    # D3: create, rename, move (Tab/Shift-Tab reparent), delete -- wrapping
    # `Burl::Notes` mutations with the "non-negotiable" multi-level undo
    # docs/design/0003-ui-patterns.md calls for, since drag-to-re-parent
    # (and, here, even keyboard indent/outdent) makes an accidental subtree
    # move both easy to perform and hard to reverse by hand.
    #
    # Kept independent of raylib for the same reason `TreeView` is (see its
    # own comment, and HANDOFF.md): this is the part with real logic worth
    # testing headlessly. `ui.cr`'s key-handling loop is a thin, mostly
    # untestable-without-a-GPU adapter on top of the methods here.
    #
    # Every mutating method here follows the same shape: apply the change
    # to `Notes` (the source of truth on disk) right away, push an `Edit`
    # recording how to redo and undo it, then refresh `@tree`'s projection
    # of `Notes.all`. `undo`/`redo` replay one step the same way.
    class EditController
      # `touches` answers every note id the step's undo or redo reads or
      # writes, asked when a note is deleted for good (`#purge_note!`,
      # `#empty_deleted!`): a step naming a removed note is dropped from
      # both stacks, and every other step stays (REVIEW 2082 Q2). It is a
      # proc because a redo replaces what a step captured, so the answer is
      # read at the moment it is needed. A step with no `touches` cannot
      # say what it reaches, and any delete for good drops it.
      #
      # `queued` is a gesture the window's queue kept, while it waits
      # (`EditController::QueuedGesture`, plan 2623 slice 6). `undo_steps`
      # and `do_steps` are `undo_it` and `do_it` as single writes, for a
      # step the queue can hold: under the lock each waits in the queue,
      # in one group (`#replay`). A step without them is one the queue
      # cannot hold yet.
      record Edit, do_it : Proc(Nil), undo_it : Proc(Nil), reselect_on_undo : Int64? = nil, tag : String? = nil,
        touches : Proc(Array(Int64))? = nil, queued : QueuedGesture? = nil,
        undo_steps : Array(Proc(Nil))? = nil, do_steps : Array(Proc(Nil))? = nil

      getter tree : RaylibWidgets::TreeView(Note)

      # Fired from `#refresh`, which is to say after every verb in this
      # class, `#undo` and `#redo` included. `App` uses it to rebuild the
      # second projection of the same query -- see `#refresh` for the
      # whole argument. Nil-able so a spec, or anything that does not
      # have a band, pays nothing.
      property on_notes_changed : Proc(Nil)?

      # Fired when an archive is undone, with the note's title. `App`
      # turns it into `un-archived "Foo"`.
      #
      # It carried a **count** until the premise behind that count was
      # refuted -- see `#archive_selected` for the whole correction. The
      # short version: the archive's squash is a strict subset of the
      # collection `Database#compact!` already performs unasked, so an
      # undo loses nothing a delete's undo would not, and a sentence
      # naming a loss was reporting one that had not happened.
      #
      # The channel survives because the acknowledgement is still worth
      # making: an undo that silently restores a note leaves a person
      # unsure whether the key landed.
      #
      # Nil-able on `#on_notes_changed`'s terms and for its reason: a
      # spec, or anything with no footer, pays nothing.
      property on_archive_undone : Proc(String, Nil)?

      def initialize(@notes : Notes, @tree : RaylibWidgets::TreeView(Note))
        @undo = [] of Edit
        @redo = [] of Edit
        @history_dropped = false
      end

      # Drops both stacks, for when the database has changed underneath
      # them (`App#reload_from_disk!`, ticket #30).
      #
      # Not caution — every `Edit` closure captures state from before the
      # other writer's change, and two of them capture whole `Note`
      # structs: `#delete_selected` holds the rows it deleted and
      # `#perform_create` holds the row it is about to delete, and both
      # replay through `Notes#restore`, which reinserts **by explicit
      # id**. So an undo taken after somebody else edited one of those
      # notes does not fail loudly; it silently writes the captured body
      # back over theirs. `#perform_move`'s captured `sort_key`, and
      # `#rename_selected`'s captured title, are the same bug with
      # smaller blast radii.
      #
      # ## #509 shrank one of those radii and did not close it
      #
      # `#perform_create` used to capture at the moment of the *create*,
      # which is what this paragraph meant by "the row it made". It
      # captures at the moment of the undo now, so the body its redo
      # replays is the other writer's rather than an empty one: that half
      # stopped being destructive and became merely stale.
      #
      # The undo half is untouched — it still deletes a note somebody
      # else has been editing — and a window remains on the redo half,
      # between the undo and the redo rather than between the create and
      # the undo. Shorter, not zero. So this method is exactly as
      # necessary as it was and the argument below is unchanged; what
      # moved is the size of one of the four radii, not the shape of the
      # problem.
      #
      # Losing the history is a real cost, and it is still the cheap side
      # of this trade: an undo stack that quietly reverts someone else's
      # work is worse than no undo stack. Before this existed the only
      # way to drop the history was building a whole new controller,
      # which `App#reset_to!` does because it is throwing away the tree
      # as well.
      # Whether the last `#clear_history!` threw away edits that were
      # there, and nothing has been pushed since -- so an undo that finds
      # nothing can say WHY (plan 285 backlog, lane-undorefuse): another
      # program's change dropped the history, by the design above.
      getter? history_dropped : Bool

      def clear_history! : Nil
        @history_generation += 1
        @history_dropped = true unless @undo.empty? && @redo.empty?
        @undo.clear
        @redo.clear
      end

      # Moves on every push, undo, redo and clear, so a caller can tell
      # that nothing has touched the tree's history since it looked (plan
      # 285, Q15: an answer is undone by Ctrl+Z only while no tree edit
      # came after it). The stack's size cannot say that: a clear then a
      # push lands on the same size.
      getter history_generation : Int32 = 0

      def can_undo? : Bool
        !@undo.empty?
      end

      def can_redo? : Bool
        !@redo.empty?
      end

      # True when there was an edit to undo and it ran. False, doing
      # nothing, on an empty stack -- the caller says so and arms no save
      # (plan 285 backlog, lane-undorefuse: master armed the tail for an
      # undo that changed nothing).
      #
      # **A replay that raises puts the edit back** (plan 285,
      # lane-busywrites, 2026-10-07). The edit is popped before its
      # closure runs, so a raise -- `WriteRefused` when another program
      # holds the lock past the wait -- used to leave it on neither stack,
      # and the press that was refused could never be made again. It goes
      # back on the stack it came from, the tree is re-read so it shows
      # whatever the replay did get to write, and the error still reaches
      # the caller, whose rescue (ui.cr's backstop) says so. A raise is
      # neither answer: false still means only "the stack was empty".
      def undo : Bool
        edit = @undo.pop?
        return false unless edit
        @history_generation += 1
        # A gesture still waiting in the queue leaves it (slice 6).
        take_back_waiting!(edit) || replay(edit, edit.undo_it, edit.undo_steps, back_to: @undo)
        # An undone create puts the selection back on the row it was on
        # before the create (Paul, 2026-10-14, plan 285). `#refresh` keeps
        # the selection's index, which after the undo is the next note
        # down, so a Delete straight after the undo deleted a note the
        # person never touched (`undo_selection_spec.cr`).
        edit.reselect_on_undo.try { |id| @tree.select_item(id) }
        @redo << edit
        true
      end

      # `#undo`'s mirror, with the same answer.
      def redo : Bool
        edit = @redo.pop?
        return false unless edit
        @history_generation += 1
        put_back_waiting!(edit) || replay(edit, edit.do_it, edit.do_steps, back_to: @redo)
        @undo << edit
        true
      end

      # The replay WAITS for the lock even inside a frame's scope (plan 285,
      # lane-busywrites; the audit in note 404): an undo can be several
      # windows -- a delete's undo restores note by note, a rename's
      # rebinds -- and a refusal part way would leave half of it applied.
      #
      # **Never with the window's queue** (plan 2623 slice 6, undo and redo
      # never wait): `steps` the queue can hold run each refusing at once,
      # and one the lock refuses waits in the queue, in one group with the
      # rest. A step it cannot hold yet begins at once or not at all
      # (`WriteTransaction.starting_at_once`), and once begun, finishes.
      private def replay(edit : Edit, step : Proc(Nil), steps : Array(Proc(Nil))?, back_to stack : Array(Edit)) : Bool
        begin
          if queue = Burl::WriteQueue.for(@notes.session)
            steps ? replay_into!(queue, steps) : Burl::WriteTransaction.starting_at_once { step.call }
          else
            waiting { step.call }
          end
        rescue ex
          stack << edit
          refresh
          raise ex
        end
        refresh
        true
      end

      # `block` under the connection's own busy_timeout, overriding a
      # frame's refuse-at-once scope for a path that must not be cut off
      # between two of its windows (`WriteTransaction.waiting`).
      private def waiting(&)
        Burl::WriteTransaction.waiting { yield }
      end

      # Enter: a new sibling right after the selected row, same parent
      # (docs/design/0001-ui-overview.md SS5). With nothing selected
      # (empty tree), creates a first root note instead.
      def create_sibling_after_selected(title : String = "New note") : Note?
        row = @tree.selected_row
        parent_id = row.try(&.item.parent_id)
        siblings = @notes.children(parent_id)
        after_key = row.try(&.item.sort_key)
        idx = row ? siblings.index { |n| n.id == row.item.id } : nil
        following_key = (idx && siblings[idx + 1]?) ? siblings[idx + 1].sort_key : nil
        key = @notes.sort_key_between(after_key, following_key)
        note = perform_create(parent_id, key, title, row.try(&.item.id))
        @tree.select_item(note.id)
        note
      end

      # myBase's `[Outline - New child item]`: a new first child of the
      # selected row. No-op (returns nil) with nothing selected -- callers
      # should fall back to `create_sibling_after_selected` for an empty
      # tree.
      def create_child_of_selected(title : String = "New note") : Note?
        row = @tree.selected_row
        return nil unless row
        note = perform_create(row.item.id, @notes.next_sort_key(row.item.id), title, row.item.id)
        @tree.expand(row.item.id)
        @tree.select_item(note.id)
        note
      end

      # A new last child of `parent_id`, for a caller that knows which
      # note it means rather than going through the selection (#512).
      #
      # Two differences from `#create_child_of_selected` above, and both
      # are why this exists rather than that one being reused. The parent
      # is named rather than read off `@tree`, because the wikilink
      # picker's parent is the note being *written in* and the outline
      # may be selecting something else entirely. And this moves neither
      # the selection nor the expansion state: the picker runs from
      # inside the body editor, and pulling the outline over to a note
      # the user has not finished linking to would take the body pane
      # with it.
      #
      # Nil when `parent_id` names nothing, which is the shape
      # `#create_child_of_selected` already uses for an empty tree: a
      # caller asking to put a child under a note that is gone gets
      # nothing back rather than a root-level note it never asked for.
      def create_child_of(parent_id : Int64, title : String) : Note?
        return nil unless @notes.find(parent_id)
        perform_create(parent_id, @notes.next_sort_key(parent_id), title)
      end

      def rename_selected(new_title : String) : Nil
        row = @tree.selected_row
        return unless row
        id = row.item.id
        old_title = row.item.title
        # Compared as `#rename` will store it (plan 285, BUG NULTITLE): a
        # typed "Old\n" over "Old" stores "Old" again, which is no rename
        # and leaves nothing to undo. A typed title that folds to nothing
        # keeps the old one, as the app's rename field does for "".
        folded = Burl::Notes.fold_title(new_title)
        return if folded.empty? || old_title == folded
        # The rename binds every waiting `[[new_title]]` elsewhere to this
        # note (`Notes#resync_referrers!`), and the undo reverses exactly
        # those writes (plan 188 R1): without it an undone rename left a
        # stranger's `[[Ghost]]` live and opening this note. Renamed back
        # FIRST, then unbound -- in the other order the rename back's own
        # `#bind_referrers!` would bind `[[new_title]]` again while it
        # still resolves here. Redo re-records into the same array, in
        # place, so the next undo reverses the redo's bindings.
        bound = begin
          @notes.recording_bindings { @notes.rename(id, new_title) }[1]
        rescue ex : Burl::Queued
          return kept_in_queue!(ex, queued_rename(ex, old_title, new_title))
        end
        redo_it = -> { bound.replace(@notes.recording_bindings { @notes.rename(id, new_title, refuse_empty: false) }[1]); nil }
        push_edit(Edit.new(
          redo_it,
          -> { @notes.rename(id, old_title, refuse_empty: false); @notes.unbind!(bound); nil },
          touches: -> { [id] + bound.map(&.note_id) },
          # One write each, so under the lock each waits in the queue.
          undo_steps: [-> { @notes.rename(id, old_title, refuse_empty: false); nil }, -> { unbind_each!(bound) }],
          do_steps: [redo_it],
        ))
      end

      # Tab: classic outliner indent -- the selected row becomes the last
      # child of its immediately preceding sibling. A no-op on the first
      # child of its parent (nothing to indent under).
      def indent_selected : Bool
        row = @tree.selected_row
        return false unless row
        siblings = @notes.children(row.item.parent_id)
        idx = siblings.index { |n| n.id == row.item.id }
        return false unless idx && idx > 0
        new_parent = siblings[idx - 1]
        moved = perform_move(row.item, new_parent.id, @notes.next_sort_key(new_parent.id))
        @tree.expand(new_parent.id)
        @tree.select_item(row.item.id)
        moved
      end

      # Shift-Tab: outdent -- the selected row becomes its parent's next
      # sibling, positioned right after the parent. A no-op already at
      # root (nothing to outdent to).
      def outdent_selected : Bool
        row = @tree.selected_row
        return false unless row
        parent_id = row.item.parent_id
        return false unless parent_id
        parent = @notes.find(parent_id)
        return false unless parent
        grandparent_siblings = @notes.children(parent.parent_id)
        idx = grandparent_siblings.index { |n| n.id == parent.id }
        following_key = (idx && grandparent_siblings[idx + 1]?) ? grandparent_siblings[idx + 1].sort_key : nil
        key = @notes.sort_key_between(parent.sort_key, following_key)
        moved = perform_move(row.item, parent.parent_id, key)
        @tree.select_item(row.item.id)
        moved
      end

      # Alt-Up/Alt-Down (mockup rev 2, frame 7: "reorder within
      # siblings"): swaps the selected row with the sibling before
      # (`direction` -1) or after it (+1). `direction` is a delta, not an
      # enum, to match `TreeView#move_selection`'s own -1/+1 vocabulary
      # for the neighbouring row.
      #
      # Only the selected note actually moves. Its new `sort_key` is a
      # fresh fractional key in the gap on the far side of the neighbour
      # it is passing, which lands it exactly where a swap would put it
      # while leaving every other sibling's key untouched -- one `UPDATE`,
      # one undo entry, and no chance of the two halves of a two-note swap
      # disagreeing if the second one failed. `sort_key_between`'s nil
      # bounds cover both ends of the sibling list, so passing the first
      # or last neighbour needs no case of its own here.
      #
      # A no-op (no move, no undo entry pushed) when the selected row is
      # already the first/last of its siblings, or when nothing is
      # selected: "there is nowhere to go" is an ordinary outcome of
      # pressing Alt-Up at the top of a list, not an error -- the same
      # call `indent_selected`/`outdent_selected` make at their own
      # boundaries.
      def reorder_selected(direction : Int32) : Bool
        row = @tree.selected_row
        return false unless row
        siblings = @notes.children(row.item.parent_id)
        idx = siblings.index { |n| n.id == row.item.id }
        return false unless idx
        # Bounds-checked *before* indexing, not with `[]?`: Crystal's
        # `Array#[]?` treats a negative index as counting from the end,
        # so `siblings[idx - 1]?` at idx 0 would cheerfully return the
        # *last* sibling and turn "already at the top" into a jump to the
        # bottom.
        target = idx + direction
        return false if target < 0 || target >= siblings.size
        neighbour = siblings[target]
        # The sibling on the far side of the one being passed -- nil at
        # either end of the list, which is exactly what
        # `sort_key_between` wants for "insert before the first" /
        # "insert after the last". Same negative-index care as above.
        beyond_index = target + direction
        beyond = (beyond_index < 0 || beyond_index >= siblings.size) ? nil : siblings[beyond_index]
        key = direction < 0 ? @notes.sort_key_between(beyond.try(&.sort_key), neighbour.sort_key) : @notes.sort_key_between(neighbour.sort_key, beyond.try(&.sort_key))
        move_selected_to(row.item.parent_id, key)
      end

      # General reparent/reorder -- the hook a future drag-to-re-parent
      # implementation calls into once mouse handling exists to drive it;
      # `indent_selected`/`outdent_selected` above are just this with the
      # keyboard's fixed notion of "the neighbouring position." Raises
      # `Notes::CycleError` (not caught here) if `new_parent_id` is the
      # note's own descendant -- unlike the keyboard moves, an arbitrary
      # drag target genuinely can be one, and the caller is what has
      # enough UI context to show that as a rejected-drop rather than a
      # crash.
      def move_selected_to(new_parent_id : Int64?, sort_key : String) : Bool
        row = @tree.selected_row
        return false unless row
        id = row.item.id
        moved = perform_move(row.item, new_parent_id, sort_key)
        # `TreeView#replace_items` (called by `perform_move`'s `refresh`)
        # deliberately clamps `@selected` by *index*, not identity -- a
        # reorder that moves this row to a different index would
        # otherwise silently leave whatever row now sits at the old index
        # selected instead. `indent_selected`/`outdent_selected` already
        # reselect by id after their own `perform_move` calls for exactly
        # this reason; found here by looking at the drag-to-reparent
        # golden image, not by reading this method, since nothing had
        # exercised an arbitrary (as opposed to keyboard-fixed) reorder
        # through this path before.
        #
        # `#reveal`, not `#select_item` (#580): a drop under a row that was
        # a leaf makes it a parent, and a new parent starts collapsed, so
        # the moved note is hidden -- and `#select_item` is a deliberate
        # no-op on a hidden row, which left the selection index on
        # whatever row now sat there. Revealing expands every ancestor and
        # then selects, so the note a person just moved is on screen and
        # selected: `#indent_selected`'s `expand` + `select_item`, for
        # any parent rather than only the previous sibling.
        @tree.reveal(id)
        moved
      end

      # Delete/Backspace: removes the selected row and, via the schema's
      # `ON DELETE CASCADE`, its whole subtree. The mechanism and the two
      # things it has to capture are `#delete_note!`'s, below.
      def delete_selected : Nil
        return unless row = @tree.selected_row
        delete_note!(row.item)
      end

      # The same deletion for a note the tree is not selecting, because
      # it is not a row of `@tree` at all: #507's saved views are drawn
      # from `Notes#views` in a band of their own, deliberately outside
      # `#all` and therefore outside every tree verb (see `NOT_A_VIEW`'s
      # comment, and #500's `#children` hazard).
      #
      # A view is a note, so Paul's rule for its `x` is that deleting one
      # "should go through the deletion the tree already has rather than
      # being a second quieter path". This *is* that method -- one undo
      # entry, one subtree capture, the same block-preserving restore --
      # with the selection lookup moved out to the caller, which was the
      # only part a view could not satisfy.
      #
      # Undo replays the capture in parent-before-child order (`subtree`'s
      # own `ORDER BY depth`), which `restore` needs since it reinserts by
      # explicit id and the schema's FK requires the parent row to exist
      # first.
      #
      # The `links` rows come back with it now (ticket #10, closed with
      # D7), and nothing here had to change for that: `Notes#restore`
      # re-derives the restored note's own links from its body and
      # re-resolves everyone else's links to its title, because since D7
      # that table is derived from body text rather than stored
      # independently. Undo restores the *text*, and the edges follow --
      # which is exactly why capturing them at delete time would have
      # been the wrong fix.
      #
      # The **blocks** are the exception, and they are captured (ticket
      # #46). Links are derived from body text, so re-deriving them is
      # right; a block's `stable_id` is derived from nothing -- it *is*
      # the identity, it is inside the note's content hash since #40, and
      # it cascades away with the row. Restore without it and the note
      # comes back textually perfect with a thousand fresh block ids and a
      # different hash, so every peer sees a thousand blocks deleted and a
      # thousand created where a delete was undone and nothing happened at
      # all. `Notes#subtree_blocks` exists for exactly this call, and
      # `Notes#restore`'s `blocks:` argument for exactly this caller. A
      # view's clauses are blocks too, so this is also what keeps a
      # deleted-and-undone view from reaching every peer as a different
      # view with the same words.
      def delete_note!(note : Note) : Nil
        captured = [note] + @notes.subtree(note.id, UNBOUNDED_DEPTH)
        # Grouped now rather than at undo time: the rows are gone by then,
        # and `#restore` takes one note's blocks at a time in the same
        # parent-before-child order `captured` is already in.
        captured_blocks = @notes.subtree_blocks(note.id).group_by(&.note_id)
        # Guidance and attachments cascade away with the rows and are in
        # neither of the above, so they are captured the same way.
        captured_guidance = @notes.subtree_guidance(note.id)
        captured_attachments = @notes.subtree_attachments(note.id)
        id = note.id
        parent_id = note.parent_id
        @notes.delete(id)
        push_edit(Edit.new(
          -> { @notes.delete(id) },
          # `restore_subtree` returns notes, not `Nil` -- explicit trailing `nil`
          # keeps the proc literal's inferred type matching `Edit`'s
          # `Proc(Nil)` field. Skipping this compiles fine (Crystal
          # target-types `->` literals from the expected param type) but
          # segfaulted at the call site when actually invoked: found by
          # running `redo` after this exact undo, not by reading it.
          -> { @notes.restore_subtree(captured, captured_blocks, captured_guidance, captured_attachments); nil },
          touches: -> { [parent_id].compact + captured.map(&.id) },
        ))
      end

      # A delete that keeps the note: into the Deleted section, whole
      # (`Burl::Deleted.trash!`, plan 285 DELETEGUARD). `#delete_note!`
      # above is the delete for good, for a note already in Deleted. The
      # redo trashes again and the undo takes back whichever trash ran
      # last, so undo and redo can alternate any number of times.
      def trash_note!(note : Note) : Nil
        id = note.id
        trashed = begin
          Burl::Deleted.trash!(@notes, id)
        rescue ex : Burl::Queued
          kept_in_queue!(ex, queued_trash(ex))
          @tree.move_selection(-1) if @tree.selected_row.try { |r| Burl::Deleted.section?(r.item) }
          return
        end
        redo_it = -> { trashed = Burl::Deleted.trash!(@notes, id); nil }
        undo_it = -> { Burl::Deleted.untrash!(@notes, trashed); nil }
        push_edit(Edit.new(
          redo_it,
          undo_it,
          # The old parent too: the undo moves the note back under it, and
          # it may since have been deleted and purged itself.
          touches: -> { [id, trashed.parent_id].compact + trashed.flagged },
          # Each one write, kept as a `delete` or a `restore` under the lock.
          undo_steps: [undo_it],
          do_steps: [redo_it],
        ))
        # The row slides up into the deleted one's place, as before, but
        # never onto the Deleted section: a second Delete there would ask
        # to empty it.
        @tree.move_selection(-1) if @tree.selected_row.try { |r| Burl::Deleted.section?(r.item) }
      end

      # Delete for good, for a note in Deleted. There is no undo for it,
      # and it drops only the steps that name a note it removed (REVIEW
      # 2082 Q2); Ctrl+Z still takes back everything else.
      def purge_note!(note : Note) : Nil
        removed = [note.id] + @notes.subtree(note.id, UNBOUNDED_DEPTH).map(&.id)
        Burl::Deleted.purge!(@notes, note.id)
        drop_steps_touching(removed)
        refresh
      end

      # Empty Deleted, for good, and how many notes went. As `#purge_note!`,
      # no undo, and only the steps naming a removed note go.
      def empty_deleted! : Int32
        section = @notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID)
        removed = section ? @notes.subtree(section, UNBOUNDED_DEPTH).map(&.id) : [] of Int64
        gone = Burl::Deleted.empty!(@notes)
        drop_steps_touching(removed)
        refresh
        gone
      end

      # Not `#clear_history!`, whose footer blames another program: these
      # removals are the person's own.
      private def drop_steps_touching(removed : Array(Int64)) : Nil
        @history_generation += 1
        reject_steps_touching(removed.to_set)
      end

      # Another program changed the notes in `changed` (plan 285, BUG
      # UNDOCLEAR). Only the steps naming one of them go, on both stacks,
      # and a step that names nothing goes with them: its replay would
      # write captured rows back over that program's work, the reason
      # `#clear_history!` exists. Every other step stays, so an agent's
      # write to one note no longer costs Ctrl+Z for the rest.
      #
      # The generation and the footer's flag move only when a step went:
      # an answer taken back from the reading view keys on the generation
      # (Q15), and a write that dropped nothing took nothing from it.
      def drop_history_touching!(changed : Set(Int64)) : Nil
        kept = @undo.size + @redo.size
        reject_steps_touching(changed)
        return if @undo.size + @redo.size == kept
        @history_generation += 1
        @history_dropped = true
      end

      private def reject_steps_touching(gone : Set(Int64)) : Nil
        stale = ->(edit : Edit) do
          touches = edit.touches
          touches.nil? || touches.call.any? { |id| gone.includes?(id) }
        end
        @undo.reject!(&stale)
        @redo.reject!(&stale)
      end

      # Restore from the Deleted section, to the parent the note had
      # (`Burl::Deleted.restore!`). The undo puts it back into Deleted.
      def restore_note!(note : Note) : Burl::Deleted::Restored
        id = note.id
        restored = Burl::Deleted.restore!(@notes, id)
        subtree = [id] + @notes.subtree(id, UNBOUNDED_DEPTH).map(&.id)
        push_edit(Edit.new(
          -> { Burl::Deleted.restore!(@notes, id); nil },
          -> { Burl::Deleted.trash!(@notes, id); nil },
          touches: -> { [restored.parent_id].compact + subtree },
        ))
        restored
      end

      # A depth bound past which no real `.burl` tree will ever grow --
      # `subtree` needs one (ADR-0006's recursive CTE is bounded on
      # purpose), but "the whole subtree, however deep" is what `delete`
      # actually means.
      UNBOUNDED_DEPTH = 1_000_000

      private def perform_create(parent_id : Int64?, sort_key : String, title : String, selected_before : Int64? = nil) : Note
        # What the create bound elsewhere -- every waiting `[[title]]` --
        # recorded so the undo reverses it after the delete (plan 188 R1):
        # an undone create used to leave `[[Ghost::<dead id>]]`, dangling
        # and deaf to any later note called Ghost. The redo's restore binds
        # again through its own resync, and re-records in place.
        note, bound = begin
          @notes.recording_bindings { @notes.create(parent_id, title, sort_key: sort_key) }
        rescue ex : Burl::Queued
          return waiting_made!(ex)
        end
        id = note.id
        # Captured at the moment of the *undo*, the way `#delete_note!`
        # one method up captures at the moment of the deletion -- and for
        # the same reason, because this undo *is* a deletion (#509).
        #
        # What stood here closed over the `note` this method had just
        # made and restored that. It loses every keystroke: the struct is
        # the row as created, which is to say empty-bodied, and
        # `#restore` writes its `body` column back verbatim. Undo the
        # creation of a note you have been typing into, and redo hands
        # back a blank one.
        #
        # Every other field survives that mistake, which is why it stood
        # this long. Title, parent and sort key each push their own
        # `Edit`, so the stack's ordering makes it impossible to reach
        # this undo without having first undone those -- by the time you
        # arrive here they are back to their created values anyway, and
        # the stale struct is right about them by coincidence.
        # **Body edits push no `Edit` at all.** They are the editor's own
        # writes on the autosave path (`BodyBlocks` -> `#set_body_lines`),
        # so the ordering invariant that protects every other field does
        # not reach the body, and `Ctrl+Z` steps straight from "a note
        # with content" to "no note".
        #
        # The blocks are captured too, for the reason ticket #46 gave
        # `#delete_note!`: a block's `stable_id` is its identity rather
        # than a derivation of its text, so restoring from the body alone
        # returns a textually perfect note wearing fresh ids and a
        # different hash, and every peer reads a delete-and-recreate
        # where nothing happened.
        #
        # ## And the whole subtree, because the note may not be a leaf
        #
        # `#perform_create` only ever makes a leaf, and the tempting
        # argument is that it therefore stays one: every verb in this
        # class that could put a child under it pushes its own `Edit`,
        # and the stack's LIFO order would take that child's create off
        # first. That argument is true of *this class* and it is not the
        # question. `notes.parent_id` is `ON DELETE CASCADE`, so the
        # `#delete` below takes whatever is underneath the note whether a
        # verb here put it there or not.
        #
        # **And something outside this class did.** The wikilink picker's
        # `#create_link_picker_note!` called `Notes#create` directly,
        # with the note being edited as the parent and no `Edit` pushed
        # at all. Type into a new note, write `[[Foo` and take the
        # create, then undo: the cascade took `Foo` and its body with it,
        # redo restored only what was captured, and nothing raised.
        # `#clear_history!` could not save it either -- that write is on
        # this app's own connection, so `PRAGMA data_version` never moves
        # and `#detect_external_change!` never fires.
        #
        # **#512 routed the picker through `#create_child_of`, so the
        # last known violation is closed. The class is not.**
        #
        # `app_search.cr:1247` is still a `Notes#create` outside this
        # controller. It is harmless only because that *call site* passes
        # `nil` and creates at root, where a child is what does the
        # damage -- and a fact about one call site is not a property of
        # the system. Nothing asserts that the next one will pass `nil`,
        # or that a fourth creator will not appear, and the failure is
        # silent text loss rather than an error.
        #
        # That distinction is the one worth carrying out of #509,
        # because getting it backwards is how the narrow capture was
        # justified in the first place: an enumeration of *this class's*
        # verbs was read as a property of every writer.
        #
        # So the capture is the defence rather than the property, which
        # is the way round that survives a fourth creator appearing. It
        # is correct whether the property holds or not, which is why it
        # stays now that the picker is fixed.
        captured = [note]
        captured_blocks = @notes.subtree_blocks(id).group_by(&.note_id)
        captured_guidance = @notes.subtree_guidance(id)
        captured_attachments = @notes.subtree_attachments(id)
        push_edit(Edit.new(
          # Parent before child, which is the order `captured` is built
          # in and the order `#restore` needs -- `#delete_note!`'s note on
          # the same line says why the grouping happens before the rows
          # are gone rather than at undo time.
          -> {
            bound.replace(@notes.recording_bindings {
              captured.each { |n| @notes.restore(n, blocks: captured_blocks[n.id]?,
                guidance: captured_guidance[n.id]?, attachments: captured_attachments[n.id]?) }
            }[1])
            nil
          },
          -> {
            # Nil only when something outside this controller deleted the
            # note first. The create-time capture is then the best that
            # exists and the `#delete` below is a no-op -- which is the
            # pre-#509 behaviour, kept for exactly the case where there
            # is nothing better to be had.
            if live = @notes.find(id)
              captured = [live] + @notes.subtree(id, UNBOUNDED_DEPTH)
              captured_blocks = @notes.subtree_blocks(id).group_by(&.note_id)
              captured_guidance = @notes.subtree_guidance(id)
              captured_attachments = @notes.subtree_attachments(id)
            end
            @notes.delete(id)
            @notes.unbind!(bound)
            nil
          },
          reselect_on_undo: selected_before,
          touches: -> { [parent_id].compact + captured.map(&.id) + bound.map(&.note_id) },
        ))
        note
      end

      # Whether `new_parent_id` is the Archive section or sits inside it
      # (#538) -- i.e. whether a move to it leaves an archived note still
      # archived.
      #
      # `nil` is the root, which is outside by definition. Otherwise ask
      # the destination and then its ancestors, because a person may have
      # filed notes under an archived note and the section is only the
      # top of that.
      private def inside_archive?(new_parent_id : Int64?) : Bool
        return false unless id = new_parent_id
        return false unless parent = @notes.find(id)
        return true if Burl::Archive.section?(parent)
        @notes.ancestors(id).any? { |a| Burl::Archive.section?(a) }
      end

      private def perform_move(note : Note, new_parent_id : Int64?, new_sort_key : String) : Bool
        # An archived note may be moved **out** of the Archive section
        # and nowhere else (#538). Refused here rather than at each
        # caller because every move in the app funnels through this
        # method -- Tab and Shift-Tab reparenting, the reorder verbs, and
        # `#move_selected_to`, which is what a drag commits.
        #
        # So the refusal is not "an archived note cannot move"; it is
        # "an archived note cannot move to somewhere still inside the
        # Archive". Reordering among archived siblings is a move within
        # the section and is refused with everything else, because the
        # one gesture this arm exists to permit is the person taking a
        # note back out.
        return false if note.archived? && inside_archive?(new_parent_id)
        old_parent_id = note.parent_id
        old_sort_key = note.sort_key
        id = note.id
        # Moving out IS the un-archive, and it is the pair `Notes#set_archived`
        # names rather than a verb of its own: *"un-archiving is a `#move`
        # out of the Archive section plus this called with `false`, and
        # the moment that pair acquires a name it becomes a surface the
        # 'an assistant archives, only a person un-archives' rule exists
        # to keep closed."* Two existing calls, no new backend method,
        # and no name for an MCP tool to grow into.
        #
        # **One window for the pair** (plan 285 backlog (b)): the move and
        # the flag commit together through `Notes#atomically`, so a
        # refusal of either -- a held lock on the second, say -- leaves
        # neither. Two windows left an archived=1 note outside the
        # Archive, the state archive.cr says nothing can reach.
        #
        # Undo restores the flag as well as the place, because a note
        # that came back read-write and stayed that way after undo would
        # leave the column disagreeing with the tree -- one window too.
        #
        # The flag comes off the moved note's whole subtree, a note
        # archived on its own before included: "bring everything back;
        # the earlier note comes back editable and you archive it again by
        # hand" (#564, Paul on plan 280, 2026-10-31). Undo puts the flag
        # back on exactly the notes that had it.
        un_archived = note.archived? && !inside_archive?(new_parent_id)
        flagged = un_archived ? [id] + @notes.subtree(id, Int32::MAX).select(&.archived?).map(&.id) : [] of Int64
        begin
          @notes.atomically do
            @notes.move(id, new_parent_id, new_sort_key)
            flagged.each { |f| @notes.set_archived(f, false) }
          end
        rescue ex : Burl::HeldElsewhereRefused | Burl::WriteRefused | Burl::QueueAhead
          # The window's queue (ADR-0074): the outer window above is refused
          # by the lock before the move inside it runs, so a plain move is
          # asked alone, and its writer queues it and raises `Burl::Queued`.
          # A move that also un-archives is not queued yet: it is refused.
          raise ex unless flagged.empty? && Burl::WriteQueue.for(@notes.session) && Burl::WriteQueue.lock?(ex)
          begin
            @notes.move(id, new_parent_id, new_sort_key)
          rescue error : Burl::Queued
            kept_in_queue!(error, queued_move(error, old_parent_id, old_sort_key, new_parent_id, new_sort_key))
            return true
          end
        end
        push_edit(Edit.new(
          -> { @notes.atomically do
            @notes.move(id, new_parent_id, new_sort_key)
            flagged.each { |f| @notes.set_archived(f, false) }
          end
          nil },
          -> { @notes.atomically do
            # Back into the Archive, the one way a live note enters it:
            # the move and the note's own flag in one call (plan 280,
            # Paul's "Refuse it" for every other move in).
            if un_archived && (back = old_parent_id)
              @notes.archive_into!(id, back, old_sort_key)
            else
              @notes.move(id, old_parent_id, old_sort_key)
            end
            flagged.each { |f| @notes.set_archived(f, true) }
          end
          nil },
          touches: -> { [id, old_parent_id, new_parent_id].compact + flagged },
          # A plain move is one write, kept as a `move` under the lock; one
          # that un-archived is not queued yet (slice 7).
          undo_steps: flagged.empty? ? [-> { @notes.move(id, old_parent_id, old_sort_key); nil }] : nil,
          do_steps: flagged.empty? ? [-> { @notes.move(id, new_parent_id, new_sort_key); nil }] : nil,
        ))
        true
      end

      # #538's archive gesture: move the note into the `Archive` section
      # and mark it archived, undoably.
      #
      # ## CORRECTED -- this method was built around a false premise
      #
      # It used to say it was "the only verb in this class whose undo
      # cannot undo everything it did", on the grounds that
      # `Burl::Archive.archive!` ends in `Merkle#squash_note!` and those
      # objects are gone. The undo therefore restored the place and the
      # flag and **reported what it could not bring back**, through a
      # footer sentence built for the purpose.
      #
      # There was nothing to report. `#squash_note!` deletes
      # `<this note> AND hash NOT IN reachable`; `Merkle#gc!` deletes
      # `hash NOT IN reachable` -- the same CTE with no filter -- and
      # `Database#compact!` calls `gc!` behind `App#save_or_compact!`,
      # which the app runs on its own whenever `needs_compaction?`. The
      # squash is a **strict subset** of collection that happens anyway;
      # it only brings one note's forward. An archive's undo restores
      # everything a delete's undo restores, which is everything still
      # reachable.
      #
      # The reporter survives the correction and its sentence does not.
      # `@on_archive_undone` now carries a title and no count, and says
      # `un-archived "Foo"` -- an acknowledgement, not a warning.
      #
      # Worth leaving the history here rather than deleting it, because
      # of how the error was shaped: the count was real, the query
      # behind it was measured, the zero case was reasoned about at
      # length and ruled on, and a mutation-verified spec asserted both
      # of its branches. Everything downstream of the premise was sound
      # and none of it could test the premise. Nobody read `gc!`.
      #
      # Returns the number of objects the squash collected, or `nil` if
      # there was nothing to archive. Nothing displays it -- it is
      # returned because `Archive.archive!` computes it anyway and a
      # caller distinguishing "archived, collected none" from "did not
      # archive" needs the difference.
      # tree alone, and `0` is a real answer.
      def archive_selected : Int64?
        row = @tree.selected_row
        return nil unless row
        note = row.item
        # Already archived, or the section itself. Both are refusals the
        # backend would also make -- `Archive.archive!` raises on the
        # section -- and neither should reach a raise from a gesture a
        # person can perform by accident with the wrong row selected.
        return nil if note.read_only?
        return nil if Burl::Archive.section?(note)
        id = note.id
        title = note.title
        old_parent_id = note.parent_id
        old_sort_key = note.sort_key
        # The archive flags the whole subtree, so the undo clears the flag
        # on exactly the notes it flagged and leaves one that was already
        # archived as it was: a restore, not an un-archive (#564).
        archived = Burl::Archive.archive!(@notes, id)
        flagged = archived.flagged
        # The questions the archive closed as stale, put back by the undo
        # once the flags are clear (plan 1303, slice 2b).
        marks = archived.marked
        push_edit(Edit.new(
          # Redo re-archives. The squash is idempotent by construction --
          # it deletes what nothing points at, and the first pass already
          # took those -- so a redo drops 0 more and is not a second
          # destruction. The next undo clears what this redo flagged:
          # `replace` changes the one array both procs hold, so no
          # closured local is reassigned (HANDOFF.md warns about that
          # shape).
          -> {
            redone = Burl::Archive.archive!(@notes, id)
            flagged.replace(redone.flagged)
            marks.replace(redone.marked)
            nil
          },
          # The move back, the flag and the stale marks in one window (plan
          # 285 backlog (b); plan 1303, slice 2b); the footer's callback
          # only after all have committed.
          -> { @notes.atomically do
            @notes.move(id, old_parent_id, old_sort_key)
            flagged.each { |f| @notes.set_archived(f, false) }
            Burl::Archive.reopen_marked!(@notes, marks)
          end
          @on_archive_undone.try &.call(title) },
          touches: -> { [id, old_parent_id].compact + flagged + marks.map(&.note_id) },
        ))
        archived.dropped
      end

      # Pushes a completed edit onto the undo stack and refreshes the
      # tree projection. New edits invalidate any redo history -- the
      # standard "editing after undoing forks the timeline" rule everyone
      # already expects from every other editor with undo.
      # A recipe run's one undo entry (plan 430 slice 3, review 1483 item 11),
      # tagged so the run panel's "undo this run" can tell whether it is
      # still the next thing undo would take back. It names no notes: the
      # run's steps are its own record, so a delete for good drops it.
      def push_run(tag : String, undo_it : Proc(Nil), redo_it : Proc(Nil)) : Nil
        push_edit(Edit.new(redo_it, undo_it, tag: tag))
      end

      # Whether the next undo is the entry tagged `tag`.
      def undo_top?(tag : String) : Bool
        @undo.last?.try(&.tag) == tag
      end

      private def push_edit(edit : Edit) : Nil
        @history_generation += 1
        @undo << edit
        @history_dropped = false
        @redo.clear
        refresh
      end

      # The tree's projection, rebuilt -- and, since #507, **not the only
      # projection of that query**.
      #
      # `Notes#all` is the tree's reading of the notes table and
      # `Notes#views` is the saved-view band's. They are two halves of
      # one table, split by one predicate, and `NOT_A_VIEW` is what makes
      # them disjoint. So anything that changes the set of notes changes
      # both, and a verb that rebuilt only this one leaves a view that
      # exists and is drawn nowhere -- with no gesture in the app that
      # recovers it.
      #
      # That is not a hypothetical. It is note 104's chain (a view as a
      # Tab target, `TreeView` bucketing a parent key with no item) and
      # it is undo (`#delete_note!` drops the reference on the way down,
      # nothing put it back on the way up), which is two faces of one
      # defect. Rather than fix a third face when it appears,
      # `@on_notes_changed` fires here -- at the *one* place every verb
      # in this class already funnels through, `#push_edit` included, so
      # undo and redo are covered by the same line as create and delete
      # rather than by a pair of special cases.
      #
      # A callback rather than a direct call because this class is
      # deliberately raylib-free and knows nothing about a band; `App`
      # hands it `-> { seed_smart_views! }` and the spec asserts it fires
      # for every verb, counted, so a verb added without it is a failing
      # example rather than a bug somebody meets months later.
      private def refresh : Nil
        @tree.replace_items(@notes.all)
        @on_notes_changed.try(&.call)
      end
    end
  end
end

require "./edit_controller_queue"
