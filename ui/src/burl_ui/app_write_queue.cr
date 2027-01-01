require "./app"
require "./app_queue_count"
require "./app_queue_sync"
require "./app_queue_close"
require "./app_queue_actions"
require "./app_queue_import"

module Burl
  module UI
    # **The window keeps taking input while another process holds the
    # write lock, and catches up when it gets it** (ADR-0074, plan 2623
    # slice 2a).
    #
    # The window attaches a `Burl::WriteQueue` to every notebook it opens
    # from a file. A note write the lock refuses, or one made while
    # earlier changes wait, goes to the queue file beside the notebook,
    # and the writer raises `Burl::Queued`, which the window treats as
    # done. Once a frame, the drain below lands what waits, with
    # `busy_timeout` 0 and a budget of about 8 ms, so the frame never
    # waits on the lock.
    #
    # What a person sees: the window stays editable while the lock is
    # held, so the read-only chip and "waiting N s" show only when no
    # queue could be attached. Typing and a rename show at once (Q6), and
    # so does a new note, which can be typed into, renamed, moved, given a
    # child or deleted before it lands (slice 2b, `WriteQueue::Waiting`).
    # A gesture the queue keeps is not added to undo until slice 6.
    @[Part("window")]
    class App
      # How long one frame may spend landing waiting changes (ADR-0074
      # section 3).
      QUEUE_FRAME_BUDGET = 8.milliseconds

      # **Every write to these ivars is in this file** (`checks.burl-seams`).
      #
      # The queue attached to this notebook, or nil: an in-memory notebook,
      # a queue file this burl cannot add, or one another window holds.
      @write_queue : Burl::WriteQueue? = nil
      # The save zone's line, until the next change: a queue file left
      # beside the notebook (frame q7-3), or changes set aside (q7-2).
      @queue_line : String? = nil
      # When the drain next tries, on `#elapsed`'s clock.
      @queue_probe_at : Float64 = 0.0
      # The last queued flush of the open note's body: its note and the
      # entry's `seq`. A newer flush of the same buffer cancels it, so only
      # the newest of a run of saves sharing one base lands.
      @queued_body_flush : {Int64, Int64}? = nil
      # `Autosaver#edits` as the drain left it when it armed the tail after a
      # landing: that save is due for the queue's own write, and reads as the
      # person's next change only once something else is edited too.
      @queue_armed_edits : Int64? = nil

      # Does this window keep its writes in a queue while the lock is held?
      def queuing? : Bool
        !@write_queue.nil?
      end

      # Do changes wait to be added?
      def queue_waiting? : Bool
        @write_queue.try(&.waiting?) || false
      end

      # Held by another process, with no queue to take the writes, or with
      # an upgrade that failed and so can never land them: the old
      # read-only window (Open 360). Otherwise a held file is editable.
      def held_read_only? : Bool
        held_elsewhere? && (!queuing? || !held_upgrade_failure.nil?)
      end

      # The save zone's queue line, or nil.
      def queue_line : String?
        @queue_line
      end

      # From `#reset_to!`, for the notebook the window now shows. The old
      # notebook's queue was detached when it closed.
      private def attach_queue!(db : Database) : Nil
        @write_queue = nil
        @queue_line = nil
        # What the open's replay of the write log could not move (WLOG-7).
        say_kept_not_moved!(db)
        @queue_probe_at = 0.0
        @queued_body_flush = nil
        reset_queue_wait!
        reset_due_pass!
        queue_opened!(nil)
        return unless File.exists?(db.path)
        @write_queue = Burl::WriteQueue.attach(db.db, db.path)
        # What a close, a crash or a kill left lands on the first frame (slice 4).
        queue_opened!(@write_queue)
        # The tree and the editor show the notes that wait (slice 2b).
        @notes.show_waiting!
      rescue ex : Burl::WriteQueue::Unusable
        # Left where it is, untouched; the footer says why (REVIEW 2694
        # item 2). This window then refuses under the lock, as before.
        @queue_line = Footer.queue_not_added(File.basename(Burl::WriteQueue.path_for(db.path)), ex.why)
      rescue Burl::WriteQueue::Taken
        # Another window queues for this notebook.
      end

      # Slice 5a (ADR-0074 sections 4 and 5): the actions an open's landing
      # did not run, named until the next change or until one runs again
      # (Paul, REVIEW 2685); and an action a landing stopped before, to run
      # once the window shows what landed (`#run_queue_action_due!`).
      private def queue_actions_landed!(queue : Burl::WriteQueue, result : Burl::WriteQueue::Landed) : Nil
        names = result.skipped_actions.compact_map { |line| queue_action_name(line) }
        unless names.empty?
          @queue_line = Footer.not_run_after_closing(names)
          queue_not_run!(names)
        end
        queue_action_due!(result.action)
      end

      # From `#start_export!`: one of the actions the not-run line names runs
      # again, so the line, while it is still the one on show, goes.
      private def queue_action_ran!(purpose : BrowsePurpose) : Nil
        queue_named_action_ran!(QUEUE_ACTION_NAMES[queue_action_verb(purpose)])
      end

      private def queue_named_action_ran!(name : String) : Nil
        return if @queue_not_run.empty?
        return unless @queue_line == Footer.not_run_after_closing(@queue_not_run)
        return unless @queue_not_run.includes?(name)
        @queue_line = nil
      end

      # A move an older burl kept in the write log that the notebook could
      # not take when it was replayed, said as a waiting move's is, word for
      # word, until the next change (Paul, REVIEW 2781 item 2,
      # `Burl::WriteLog.take_not_moved`). True when there was one.
      private def say_kept_not_moved!(db : Database) : Bool
        moves = Burl::WriteLog.take_not_moved(db.db)
        return false if moves.empty?
        @queue_line = Footer.not_moved(moves)
        true
      end

      # The same after another program's change brought the kept move: a
      # change of the window's own not yet saved is not the next one, so it
      # does not take the line away (the drain's own tail rule).
      private def say_kept_not_moved_after_change! : Nil
        @queue_armed_edits = @tail_autosaver.edits if say_kept_not_moved!(@db)
      end

      # Before `db` closes: the queue file stays for the next open, synced
      # to disk, at once with `now` (the window is closing), else on a job.
      private def detach_queue!(db : Database, now : Bool = false) : Nil
        Burl::WriteQueue.for(db.db).try { |queue| sync_queue_on_detach!(queue, now) }
        Burl::WriteQueue.detach(db.db)
        @write_queue = nil
      end

      # A change went to the queue (`Burl::Queued`). It is a change, so
      # the queue's footer line goes.
      def note_queued!(queued : Burl::Queued) : Nil
        @queue_line = nil
        queue_wait_started!
        @tail_autosaver.saved
      end

      # A flush of the open note's body went to the queue: the buffer is
      # kept there, and an earlier flush of the same buffer is cancelled,
      # since this one carries everything it did.
      private def body_queued!(id : Int64, queued : Burl::Queued) : Nil
        if (queue = @write_queue) && (last = @queued_body_flush) && last[0] == id
          queue.append!("cancel", queued.note, nil, "{}", cancel: last[1])
        end
        @queued_body_flush = {id, queued.seq}
        remember_queued_todo_lines!(id)
        queue_wait_started!
        @body_autosaver.saved
        @queue_line = nil
      end

      # Does the tail hold a change the person made, and not only what the
      # queue landed?
      private def tail_changed? : Bool
        @tail_autosaver.dirty? && @tail_autosaver.edits != @queue_armed_edits
      end

      # Once a frame, from `#update`, after the held probe: lands what
      # waits, on the probe's cadence, never waiting on the lock.
      private def drain_queue! : Nil
        resume_set_aside!
        land_waiting!
        run_queue_action_due!
      end

      # The same without waiting for the probe.
      private def drain_queue_now! : Nil
        @queue_probe_at = 0.0
        drain_queue!
      end

      private def land_waiting! : Nil
        # A gesture the controller kept in the queue (`EditController#take_queued`).
        @ctl.take_queued.try { |queued| note_queued!(queued) }
        # The footer's count (slice 3, `app_queue_count.cr`), whatever the
        # drain does below.
        watch_queue_wait!(@write_queue)
        # The queue file to disk, off the frame, whatever the drain does below.
        @write_queue.try { |queue| sync_queue_off_frame!(queue) }
        # "Until the next change" (frames q7-2, q7-3): a new edit clears it.
        # The drain's own tail write is not one (`#tail_changed?`).
        if @queue_line && (@body_autosaver.dirty? || tail_changed?)
          @queue_line = nil
        end
        queue = @write_queue || return
        # An action the queue started runs; nothing behind it lands yet
        # (slice 5a, app_queue_actions.cr).
        return if queue_action_running?
        return unless queue.waiting?
        # Held while a list is worked out: what waits lands just before its
        # result does (note 2897 unit 4).
        return if queue.held?
        return if held_elsewhere?
        return if queue_retry_held?
        return if elapsed < @queue_probe_at
        @queue_probe_at = elapsed + HELD_PROBE_SECONDS
        open_body = @mode == Mode::EditBody ? @body_note_id : nil
        # The buffer's newest text goes in first, so what lands is what
        # the editor holds, and the reload below changes no text.
        raise_armed_save_fault!
        flush_body! if open_body && @body_autosaver.dirty?
        aside = [] of Burl::WriteQueue::Line
        keep = ->(lines : Array(Burl::WriteQueue::Line)) { keep_set_aside!(lines).tap { |kept| aside.concat(lines) if kept } }
        result = queue_land_traced!(queue, keep)
        queue_last_time_landed!(queue)
        @queued_body_flush = nil if result.emptied
        queue_actions_landed!(queue, result)
        # Once no edit waits: an action may, and no landing follows it when it
        # was the last. The records belong to what landed, so they go ahead of
        # it.
        queue.acting { record_landed_todo_lines! } if queue.edits_waiting == 0
        return if result.landed == 0 && aside.empty?
        # A change set aside says so first: its text is in the recovered
        # folder. Otherwise a move the notebook did not take says why
        # (REVIEW 2768).
        if !aside.empty?
          @queue_line = Footer.set_aside(aside.map { |line| set_aside_what(line) }, Recovered.dir_for_footer)
        elsif !result.not_moved.empty?
          @queue_line = Footer.not_moved(result.not_moved)
        end
        # The file's tail takes in what landed, as it does any write.
        own = !tail_changed?
        @tail_autosaver.edited
        @queue_armed_edits = @tail_autosaver.edits if own
        settle_waiting_notes!(queue)
        reload_body_preserving_caret! if open_body && @mode == Mode::EditBody
      rescue Burl::WriteRefused | Burl::QueueAhead | Burl::Database::CheckpointBusy
        # The lock again, between the probe and the landing: the next
        # probe tries again.
        @write_queue.try { |held| settle_waiting_notes!(held) }
      rescue ex
        # Plan SAVEKEEPS: the change stays in the queue file.
        raise ex if @notebook_swap_unfinished || save_refusal?(ex)
        save_failed!(ex)
      end

      # After a landing, the tree reads the notebook again, and the notes
      # that waited (slice 2b) settle. One that landed keeps the selection,
      # its open branch and the caret under the id the notebook gave it, and
      # the editor takes its line ids, so the next save merges as any note's
      # does. One set aside leaves the tree: its text is in the recovered
      # folder, and the footer says so.
      private def settle_waiting_notes!(queue : Burl::WriteQueue) : Nil
        settled = queue.take_settled!
        selected = @tree.selected_row.try(&.item.id)
        open = @body_note_id
        landed = {} of Int64 => Int64
        settled.arrived.each do |waiting, stable_id|
          real = @notes.resolve_stable_id(stable_id) || next
          landed[waiting] = real
          @tree.expand(real) if @tree.expanded?(waiting)
        end
        @tree.replace_items(@notes.all)
        selected.try { |id| landed[id]?.try { |landed_id| @tree.select_item(landed_id) } }
        return unless open && (landed.has_key?(open) || settled.dropped.includes?(open))
        cursor = @body_editor.cursor
        reload_body_from_tree!
        @body_editor.move_to(cursor) if @body_note_id == landed[open]?
      end

      # Writes `lines` to the recovered folder, where burl keeps text it
      # cannot save (REVIEW 2694 item 1, option B). False when it could
      # not, and then they wait in the queue.
      private def keep_set_aside!(lines : Array(Burl::WriteQueue::Line)) : Bool
        entries = lines.map { |line| Recovered::Entry.new(set_aside_label(line), set_aside_text(line)) }
        !Recovered.write!(@db.path, entries, why: Recovered::Why::NotAdded).nil?
      end

      # The title a set-aside line is about: its note's, or the one its
      # `create` named, or "a note" when neither is there to read.
      private def set_aside_title(line : Burl::WriteQueue::Line) : String
        if id = @notes.resolve_stable_id(line.note)
          return @notes.find(id).try(&.title) || "a note"
        end
        Burl::WriteLog::Created.from_json(line.change).title
      rescue JSON::ParseException
        "a note"
      end

      # How the footer names one set-aside change (frame q7-2).
      private def set_aside_what(line : Burl::WriteQueue::Line) : String
        title = set_aside_title(line)
        case line.kind
        when "save"   then "your text to #{title}"
        when "create" then "the new note #{title}"
        else               "the #{line.kind} of #{title}"
        end
      end

      private def set_aside_label(line : Burl::WriteQueue::Line) : String
        set_aside_what(line).sub(/\A./) { |first| first.upcase }
      end

      # The text a set-aside line carries: a save's or a create's lines, a
      # rename's title, and nothing for a move, a delete or a restore.
      private def set_aside_text(line : Burl::WriteQueue::Line) : String
        case line.kind
        when "save"   then line.entry.lines.map(&.[1]).join('\n')
        when "create" then Burl::WriteLog::Created.from_json(line.change).lines.join('\n')
        when "rename" then String.from_json(line.change)
        else               ""
        end
      rescue JSON::ParseException | TypeCastError
        line.change
      end

      # Held at open with a queue: the window is editable, and a change the
      # queue does not keep yet (an attachment, a binding: slice 7's record
      # kinds) is not done, and says so (REVIEW 2701).
      private def held_record_refused? : Bool
        held_elsewhere? && !held_read_only?
      end

      # The footer's line for such a change, in the refusal's ink. True,
      # for a caller that answers whether it refused.
      private def say_held_record!(what : String) : Bool
        say_refusal!(Footer.not_while_held(what))
        true
      end

      # From ui.cr's held arm: a write the queue does not keep, refused
      # because another program holds the notebook. Silent in the old
      # read-only window (note 257); said when the window is editable.
      def note_held_refusal! : Nil
        say_held_record!("Change not made") if held_record_refused?
      end

      # Undo and redo never wait (plan 2623 slice 6): one the queue cannot
      # hold yet, refused at once because another program holds the
      # notebook or changes made before it still wait, is not done, and
      # stays to undo later. The footer says so in the shape Paul ruled for
      # every change slice 7 has not queued yet (REVIEW 2701, 2026-12-19).
      # Without a queue, the refusal goes on as before.
      private def not_while_written(what : String, &) : Nil
        yield
      rescue ex : Burl::WriteRefused | Burl::QueueAhead | Burl::HeldElsewhereRefused
        raise ex unless @write_queue
        say_held_record!(what)
      end
    end
  end
end
