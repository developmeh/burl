module Burl
  module UI
    class EditController
      # **Undo and redo never wait** (plan 2623 slice 6, ADR-0074 section
      # 2). A gesture the window's queue kept goes on the undo stack like
      # any other, with its entries (`QueuedGesture`): while they wait,
      # Ctrl+Z cancels them (`WriteQueue#cancel!`) and the tree shows the
      # gesture undone at once, and Ctrl+Y appends them again. Once they
      # landed, the step undoes the landed change, through `#replay`,
      # which never waits on the lock either.

      # A gesture the queue kept: the note its entries name, by
      # `stable_id`, and their seqs. A `create` stands for every entry of
      # its note, the text typed into it after included.
      class QueuedGesture
        getter note : String
        getter seqs : Array(Int64)
        getter? create : Bool
        # The entries the last undo cancelled, which a redo appends again.
        getter taken_back : Array(Burl::WriteQueue::Line)? = nil

        def initialize(@note, @seqs, @create = false)
        end

        def taken_back!(lines : Array(Burl::WriteQueue::Line)) : Nil
          @taken_back = lines
        end

        def put_back!(seqs : Array(Int64)) : Nil
          @seqs = seqs
          @taken_back = nil
        end
      end

      # The last gesture the window's queue kept rather than the notebook
      # (`Burl::Queued`, ADR-0074), until the window takes it
      # (`#take_queued`). Such a gesture shows at once, a waiting note
      # included (plan 2623 slice 2b).
      @queued : Burl::Queued? = nil

      # The gesture the queue last kept, once (`@queued`).
      def take_queued : Burl::Queued?
        queued = @queued
        @queued = nil
        queued
      end

      # A gesture the window's queue kept: the tree shows it at once, from
      # `Notes`, which lists waiting notes and renames (slice 2b), and
      # `edit` goes on the undo stack (slice 6, replacing Q1 on REVIEW
      # 2725's "nothing to undo").
      private def kept_in_queue!(queued : Burl::Queued, edit : Edit) : Nil
        @queued = queued
        push_edit(edit)
      end

      # A new note the queue kept: the waiting note, which the tree now
      # shows and the caller selects. Once it lands, its undo deletes it
      # for good, as a landed create's does, which the queue cannot hold
      # yet.
      private def waiting_made!(queued : Burl::Queued) : Note
        stable = queued.note
        captured = [] of Note
        blocks = {} of Int64 => Array(Burl::Blocks::Block)
        undo_it = -> do
          if id = @notes.resolve_stable_id(stable)
            captured = [@notes.find(id)].compact + @notes.subtree(id, UNBOUNDED_DEPTH)
            blocks = @notes.subtree_blocks(id).group_by(&.note_id)
            @notes.delete(id)
          end
          nil
        end
        redo_it = -> { captured.each { |n| @notes.restore(n, blocks: blocks[n.id]?) }; nil }
        kept_in_queue!(queued, Edit.new(redo_it, undo_it, queued: QueuedGesture.new(stable, [queued.seq], create: true),
          touches: -> { [@notes.resolve_stable_id(stable)].compact + captured.map(&.id) }))
        id = @notes.resolve_stable_id(stable) || raise queued
        @notes.find(id) || raise queued
      end

      # A rename the queue kept. Its note may be a waiting one, whose id
      # changes when it lands, so each step finds it by `stable_id`.
      private def queued_rename(queued : Burl::Queued, old_title : String, new_title : String) : Edit
        stable = queued.note
        undo_it = -> { rename_live(stable, old_title) }
        redo_it = -> { rename_live(stable, new_title) }
        Edit.new(redo_it, undo_it, queued: QueuedGesture.new(stable, [queued.seq]),
          touches: -> { [@notes.resolve_stable_id(stable)].compact },
          undo_steps: [undo_it], do_steps: [redo_it])
      end

      # A move the queue kept, between two places named by the parents'
      # `stable_id`s.
      private def queued_move(queued : Burl::Queued, old_parent_id : Int64?, old_sort_key : String,
                              new_parent_id : Int64?, new_sort_key : String) : Edit
        stable = queued.note
        old_parent = old_parent_id.try { |pid| @notes.find(pid).try(&.stable_id) }
        new_parent = new_parent_id.try { |pid| @notes.find(pid).try(&.stable_id) }
        undo_it = -> { move_live(stable, old_parent, old_sort_key) }
        redo_it = -> { move_live(stable, new_parent, new_sort_key) }
        Edit.new(redo_it, undo_it, queued: QueuedGesture.new(stable, [queued.seq]),
          touches: -> { [@notes.resolve_stable_id(stable)].compact },
          undo_steps: [undo_it], do_steps: [redo_it])
      end

      # A delete the queue kept. Landed, its undo is a restore from
      # Deleted, which finds the note's old place itself.
      private def queued_trash(queued : Burl::Queued) : Edit
        stable = queued.note
        undo_it = -> { @notes.resolve_stable_id(stable).try { |id| Burl::Deleted.restore!(@notes, id) }; nil }
        redo_it = -> { @notes.resolve_stable_id(stable).try { |id| Burl::Deleted.trash!(@notes, id) }; nil }
        Edit.new(redo_it, undo_it, queued: QueuedGesture.new(stable, [queued.seq]),
          touches: -> { [@notes.resolve_stable_id(stable)].compact },
          undo_steps: [undo_it], do_steps: [redo_it])
      end

      private def rename_live(stable : String, title : String) : Nil
        id = @notes.resolve_stable_id(stable) || return
        @notes.rename(id, title, refuse_empty: false)
      end

      private def move_live(stable : String, parent : String?, sort_key : String) : Nil
        id = @notes.resolve_stable_id(stable) || return
        parent_id = parent ? (@notes.resolve_stable_id(parent) || return) : nil
        @notes.move(id, parent_id, sort_key)
      end

      # Undo of a gesture whose entries still wait: they are cancelled, and
      # the tree shows it undone. False when they landed, for `#replay`.
      private def take_back_waiting!(edit : Edit) : Bool
        gesture = edit.queued || return false
        queue = Burl::WriteQueue.for(@notes.session) || return false
        kept = gesture.create? ? queue.entries_of(gesture.note) : queue.entries_at(gesture.seqs)
        return false if kept.empty? || (gesture.create? && kept.none? { |line| line.kind == "create" })
        queue.cancel!(kept.map(&.seq))
        gesture.taken_back!(kept)
        refresh
        true
      end

      # Redo of a gesture undo took back out of the queue: its entries,
      # appended again. The window hears of it as of any kept gesture.
      private def put_back_waiting!(edit : Edit) : Bool
        gesture = edit.queued || return false
        kept = gesture.taken_back || return false
        queue = Burl::WriteQueue.for(@notes.session) || return false
        seqs = queue.append_again!(kept)
        gesture.put_back!(seqs)
        @queued = Burl::Queued.new(seqs.last, gesture.note, Burl::QueueAhead.new)
        refresh
        true
      end

      # A step's writes, each refusing at once: one the lock refuses waits
      # in the queue, all of them in one group, so the undo lands whole.
      private def replay_into!(queue : Burl::WriteQueue, steps : Array(Proc(Nil))) : Nil
        queue.group do
          steps.each { |step| into_queue { Burl::WriteTransaction.with_busy_timeout(0) { step.call } } }
        end
      end

      # A rename's bindings undone one write each, so one the queue keeps
      # does not stop the rest.
      private def unbind_each!(bound : Array(Burl::Notes::Binding)) : Nil
        bound.reverse_each { |binding| into_queue { @notes.unbind!([binding]) } }
      end

      private def into_queue(&) : Nil
        yield
      rescue ex : Burl::Queued
        @queued = ex
      end
    end
  end
end
