module Burl
  module UI
    # The proposal pane (plan 280, MR-PANE, note 1068): what each copy's
    # arrival left waiting, answered item by item, as Paul approved it in
    # REVIEW 1045's frames and REVIEW 2332's. It takes the body and the
    # CONTEXT column; the tree and the footer stay. The drawing is in
    # `app_proposals_draw.cr`; the data is the backend's `Burl::Proposals`.
    #
    # Everything shown is read again after every answer, because answering
    # one proposal can change what another asks (ADR-0054, *Several open
    # proposals*). Between answers it is a snapshot, for `#open_conflicts!`'s
    # reason: a list re-read every frame renumbers under the pointer.
    @[Part("window")]
    class App
      @proposals = [] of Burl::Proposals::Entry
      @proposal_index = 0
      @proposal_waiting = [] of Burl::Conflicts::Pending
      @proposal_decided = [] of Burl::Conflicts::Decided
      # What each policy-decided row took, by row id: a line's text, or a
      # note's new place ("under Trip"), read once with the list (REVIEW
      # 1045, the trusted-policy frame).
      @proposal_decided_values = {} of Int64 => String
      # The rows other open proposals also wait on, by line, for "also
      # changed by" (REVIEW 1045, the two-open frame's item 1).
      @proposal_also = {} of String => String
      # A sentence an answer or an undo said instead of acting, shown under
      # the header until the next action.
      @proposal_notice : String? = nil
      @proposal_applied_open = false
      @proposal_applied : Array(Burl::Proposals::Applied)? = nil

      # The footer's line while a copy's arrival waits (REVIEW 1045, the
      # footer frame): "copy 3f2a: 7 changes applied, 2 wait for you
      # [ Proposals ]", for the newest open proposal. Read when the queue
      # changes (`#refresh_queued_conflicts`), not every frame.
      @proposal_footer : String? = nil
      @proposal_link : Tuple(Int32, Int32, Int32, Int32)? = nil

      def refresh_proposal_footer! : Nil
        newest = Burl::Drains.open_arrivals(@db.db).last?
        @proposal_footer = newest.try do |(id, copy_id, _)|
          _, notes, blocks = Burl::Drains.arrival_of(@db.db, id)
          applied = (notes || 0) + (blocks || 0)
          waiting = Burl::Conflicts.waiting_for(@db.db, id)
          token = Burl::Senders.token_for(@db.db, id)
          sender = proposal_pinned_label || token.try { |t| Burl::Senders.label(@db.db, t) } || # rule:senderfooter
                   copy_id.try { |c| "copy #{c[0, 4]}" } || "a copy"
          "#{sender}: #{applied} #{applied == 1 ? "change" : "changes"} applied, " \
          "#{waiting} #{waiting == 1 ? "waits" : "wait"} for you  #{Footer::PROPOSALS_LINK}"
        end
      end

      def proposal_footer_text : String?
        @proposal_footer
      end

      def footer_proposals_drawn(rect : RaylibCompose::Rect?) : Nil
        @proposal_link = rect.try(&.to_tuple)
      end

      def in_footer_proposals?(px : Int32, py : Int32) : Bool
        x, y, w, h = @proposal_link || return false
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Opens the pane on the oldest open proposal, or on the first row
      # when nothing is open.
      def open_proposals! : Nil
        flush_body! if @body_autosaver.dirty?
        @file_menu.close
        @proposal_notice = nil
        refresh_proposals!
        # A name half typed stays on the sender it is being typed for.
        @proposal_index = @proposals.index { |e| e.state == "open" } || 0 unless proposal_naming?
        load_proposal_detail!
        @mode = Mode::Proposals
      end

      def close_proposals! : Nil
        @mode = Mode::Tree if @mode == Mode::Proposals
      end

      # Reads the list and the selected proposal again.
      def refresh_proposals! : Nil
        selected = selected_proposal.try(&.import_id)
        @proposals = Burl::Proposals.list(@db)
        load_proposal_senders!
        @proposal_index = selected.try { |id| @proposals.index { |e| e.import_id == id } } ||
                          @proposal_index.clamp(0, {@proposals.size - 1, 0}.max)
        load_proposal_detail!
        refresh_queued_conflicts
      end

      def selected_proposal : Burl::Proposals::Entry?
        @proposals[@proposal_index]?
      end

      def proposal_waiting : Array(Burl::Conflicts::Pending)
        @proposal_waiting
      end

      def proposal_decided : Array(Burl::Conflicts::Decided)
        @proposal_decided
      end

      def proposal_notice : String?
        @proposal_notice
      end

      # How many proposals are open, for the footer and the F10 row.
      def open_proposal_count : Int32
        Burl::Drains.open(@db.db).size
      end

      private def load_proposal_detail! : Nil
        @proposal_applied_open = false
        @proposal_applied = nil
        entry = selected_proposal
        unless entry
          @proposal_waiting = [] of Burl::Conflicts::Pending
          @proposal_decided = [] of Burl::Conflicts::Decided
          return
        end
        @proposal_decided = Burl::Conflicts.decided(@db, entry.import_id)
        @proposal_decided_values = proposal_policy_values(@proposal_decided)
        if entry.state == "superseded"
          @proposal_waiting = Burl::Conflicts.closed(@db, entry.import_id)
          @proposal_also = {} of String => String
          return
        end
        pending = Burl::Conflicts.pending(@db)
        @proposal_waiting = pending.select { |row| row.import_id == entry.import_id }
        @proposal_also = pending.reject { |row| row.import_id == entry.import_id }
          .to_h { |row| {row.block_stable_id, row.import_id} }
      end

      # The value each row a policy decided took, read off the notebook as
      # it stands now.
      private def proposal_policy_values(rows : Array(Burl::Conflicts::Decided)) : Hash(Int64, String)
        values = {} of Int64 => String
        policy_rows = rows.select { |d| d.decided_by.in?("sender_wins", "home_wins", "primary") }
        return values if policy_rows.empty?
        notes = Burl::Notes.new(@db.db).all
        blocks = Burl::Blocks.new(@db.db)
        policy_rows.each do |d|
          if d.block_stable_id == d.note_stable_id
            parent = notes.find { |n| n.stable_id == d.note_stable_id }.try(&.parent_id)
            parent.try { |p| notes.find { |n| n.id == p } }.try { |n| values[d.id] = "under #{n.title}" }
          elsif d.kind.nil? || d.kind == "archived_edit"
            blocks.find(d.block_stable_id).try { |b| values[d.id] = b.text }
          end
        end
        values
      end

      def proposal_decided_value(id : Int64) : String?
        @proposal_decided_values[id]?
      end

      # The proposal another open one also waits on line `row`, or nil.
      def proposal_also_changed_by(row : Burl::Conflicts::Pending) : String?
        @proposal_also[row.block_stable_id]?
      end

      def proposal_select!(index : Int32) : Nil
        return if @proposals.empty?
        @proposal_index = index.clamp(0, @proposals.size - 1)
        @proposal_notice = nil
        forget_proposal_sender_edits!
        load_proposal_detail!
      end

      # Takes the copy's side of row `id`, or keeps home's.
      def proposal_answer!(id : Int64, resolution : Burl::Conflicts::Resolution) : Nil
        proposal_act! do
          if resolution.theirs?
            Burl::Proposals.accept!(@db, id)
          else
            Burl::Proposals.decline!(@db, id)
          end
        end
      end

      # Answers every item still waiting in the selected proposal the same
      # way ("Theirs for the rest", "Mine for the rest"). A row that cannot
      # take the answer keeps waiting, and the pane says why.
      def proposal_rest!(resolution : Burl::Conflicts::Resolution) : Nil
        ids = @proposal_waiting.map(&.id)
        proposal_act! do
          ids.each do |id|
            begin
              resolution.theirs? ? Burl::Proposals.accept!(@db, id) : Burl::Proposals.decline!(@db, id)
            rescue ex : Burl::Conflicts::Refused
              @proposal_notice ||= ex.reason
            end
          end
        end
      end

      # Takes back the answer to row `id` (ADR-0071).
      def proposal_undo!(id : Int64) : Nil
        proposal_act! { Burl::Proposals.undo!(@db, id) }
      end

      # Takes back the selected proposal's whole arrival (2339 Q2).
      def proposal_undo_arrival! : Nil
        entry = selected_proposal || return
        proposal_act! { Burl::Proposals.undo_arrival!(@db, entry.import_id) }
      end

      # Edit... on row `id`: today's merge editor on that row, which comes
      # back here (`#edit_proposal_row!`).
      def proposal_edit!(id : Int64) : Nil
        row = @proposal_waiting.find { |r| r.id == id } || return
        return if row.scalar? || row.order? || row.attachment?
        edit_proposal_row!(row)
      end

      # Shows or hides what the arrival applied; reads it the first time.
      def proposal_toggle_applied! : Nil
        @proposal_applied_open = !@proposal_applied_open
        return unless @proposal_applied_open
        @proposal_applied = selected_proposal.try { |e| Burl::Proposals.applied(@db, e.import_id) }
      end

      def proposal_applied_open? : Bool
        @proposal_applied_open
      end

      # What the arrival applied, or nil when it is no longer kept.
      def proposal_applied : Array(Burl::Proposals::Applied)?
        @proposal_applied
      end

      # One answer or undo: the body flushed first, the notebook read again
      # after, and a sentence instead of a raise when it cannot run.
      private def proposal_act!(& : -> _) : Nil
        @proposal_notice = nil
        begin
          flush_body! if @body_autosaver.dirty?
          yield
        rescue ex : Burl::Conflicts::UndoNotAllowed
          @proposal_notice = ex.reason
        rescue ex : Burl::Conflicts::Refused
          @proposal_notice = ex.reason
        rescue ex : SQLite3::Exception | Burl::Conflicts::Error
          refuse_write!("resolve", cause: ex)
          return
        end
        retract_refusal!("resolve")
        reload_after_resolution!
        refresh_proposals!
      end

      private def update_proposals : Nil
        return if dispatch_keys(Keys::Chain::ProposalsCommit) { |row| fire!(row); true }
        return if dispatch_keys(Keys::Chain::ProposalsKeys) { |row| fire!(row); true }
        return unless Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
        proposal_click!(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A click on the pane's title cross closes it; on a list row,
      # selects it; on the footer, does what the footer does. The buttons are
      # raygui's, answered while drawing.
      def proposal_click!(mx : Int32, my : Int32) : Nil
        on_footer = view_footer_pressed?(mx, my) do |target|
          # The link to this view leaves it as it is.
          next false if target.proposals?
          # "Not now" shows and starts nothing. Every other target's work is
          # seen under the view, and a sync's merge waits while a view is open
          # (`#sync_merge_due?`).
          close_proposals! unless target.kept_not_now?
          true
        end
        return if on_footer
        inside = ->(r : Raylib::Rectangle) { mx >= r.x && mx < r.x + r.width && my >= r.y && my < r.y + r.height }
        return close_proposals! if inside.call(proposal_close_bounds)
        @proposals.each_index do |i|
          next unless inside.call(proposal_list_row_bounds(i))
          proposal_select!(i)
          return
        end
      end

      private def proposal_actions : Hash(String, Proc(Nil))
        {
          "open-proposals"        => -> { open_proposals!; nil },
          "proposal-close"        => -> { close_proposals!; nil },
          "proposal-prev"         => -> { proposal_select!(@proposal_index - 1); nil },
          "proposal-next"         => -> { proposal_select!(@proposal_index + 1); nil },
          "proposal-rest-theirs"  => -> { proposal_rest!(Burl::Conflicts::Resolution::Theirs); nil },
          "proposal-rest-mine"    => -> { proposal_rest!(Burl::Conflicts::Resolution::Mine); nil },
          "proposal-undo-arrival" => -> { proposal_undo_arrival!; nil },
          "proposal-show-applied" => -> { proposal_toggle_applied!; nil },
        } of String => Proc(Nil)
      end
    end
  end
end
