require "./app"
require "./app_pull"
require "./app_send"
require "./app_queue_import"
require "./footer_sync"

module Burl
  module UI
    # **Sync**, the footer's button left of the mode chips (plan 411, SLICE
    # SYNCBUTTON). One click brings a paired computer's changes in, then
    # sends this notebook's. It signs, so no code is asked for, and no panel
    # opens.
    #
    # Their changes first, so what clashes is answered here, where the
    # person sits, and the other side is sent the merged result.
    #
    # ## The turns
    #
    # The network runs on a fiber and the merge on the frame, as Pull's do.
    # `#tend_sync!` moves a sync on, once a frame, when its fiber is done:
    #
    #     Getting -> Merging -> Sending -> over
    #
    # The merge waits its turn as an import does: behind what waits in the
    # queue, behind another process's lock, and until no panel is open.
    #
    # ## Each half is its own conversation
    #
    # The send signs, authenticates and asks for the roots again. The merge
    # can bring in that this computer's key was ended or its link was, which
    # `#pair_signed_credential` reads from the notebook, and it changes
    # which trees both sides hold.
    #
    # ## What it says
    #
    # One line for every failure and one for a sync that was half done
    # (Paul, 2026-12-22). The Serve panel says the cause, in the words Pull
    # and Send have for it.
    @[Part("window")]
    class App
      SYNC_LABEL       = "Sync"
      SYNC_LABEL_AGAIN = "Sync !"

      # How long the answer to "which computer" is kept, in frame clock
      # seconds: it reads a file and the links.
      SYNC_TARGET_SECONDS = 2.0

      enum SyncStage
        Getting
        Merging
        Sending
      end

      # One sync, from the click to its line in the footer.
      class SyncRun
        getter db : Burl::Database
        getter computer : Burl::Serve::SyncRecord::Entry
        property stage = SyncStage::Getting
        # The fiber's only way to speak to the frame, set last.
        property? answered = false
        # What the Serve panel says, once a half failed.
        property cause : String? = nil
        # The copy that was fetched; nil when they had nothing new.
        property copy : String? = nil
        # Their tree, as this half was asked. Taken in once `landed`.
        property theirs : String? = nil
        # The id they give the notebook, as this half heard it.
        property their_notebook : String? = nil
        property? landed = false
        property came_in = 0
        # How much the send changed there; nil when they do not say.
        property sent : Int32? = 0
        # How many of theirs wait in Proposals, which holds the send.
        property waiting = 0
        # Each person or agent whose trust level their half changed here.
        property trust = [] of Burl::Identity::TrustChanges::Change

        def initialize(@db, @computer)
        end

        def name : String
          @computer.name
        end

        def url : String
          @computer.url
        end

        def from : TransferFrom
          TransferFrom.new(@db.path, @computer.computer, name, url)
        end
      end

      @sync : SyncRun? = nil
      @sync_target : Burl::Serve::SyncRecord::Entry? = nil
      # The notebook and the time `@sync_target` was worked out for.
      @sync_target_for : {String, Float64}? = nil
      # When the sync whose cause the Serve panel last showed was made.
      @sync_cause_shown : Time? = nil

      def sync_record : Burl::Serve::SyncRecord
        Burl::Serve::SyncRecord.new
      end

      # The ids the computers this notebook syncs with give it.
      def synced_notebook_ids : Array(String)
        sync_record.computers(@db.path).compact_map(&.their_notebook)
      end

      def sync_running? : Bool
        !@sync.nil?
      end

      # A sync that stays running, for a scenario (`#pin_sync!`).
      def pin_running_sync!(computer : Burl::Serve::SyncRecord::Entry) : Nil
        @sync = SyncRun.new(@db, computer)
      end

      # The computer Sync would sync with: the one used last that this
      # notebook is still linked with. Nil draws no button.
      def sync_target : Burl::Serve::SyncRecord::Entry?
        @sync_pinned.try { |pinned| return pinned }
        held = @sync_target_for
        if held && held[0] == @db.path && @elapsed - held[1] < SYNC_TARGET_SECONDS
          return @sync_target
        end
        @sync_target_for = {@db.path, @elapsed}
        @sync_target = work_out_sync_target
      end

      private def work_out_sync_target : Burl::Serve::SyncRecord::Entry?
        linked_sync_computers.first?
      end

      # The computers this notebook syncs with and is still linked with,
      # the last used first: Sync's, and the Serve panel's remembered rows.
      def linked_sync_computers : Array(Burl::Serve::SyncRecord::Entry)
        @linked_pinned.try { |pinned| return pinned }
        none = [] of Burl::Serve::SyncRecord::Entry
        known = sync_record.computers(@db.path)
        return none if known.empty?
        me = link_home || return none
        known.select { |entry| Burl::Identity::Link.linked?(@db.db, me.fingerprint, entry.computer) }
      rescue SQLite3::Exception
        [] of Burl::Serve::SyncRecord::Entry
      end

      # Stands these in for the linked computers, for a scenario
      # (`disc-linked:`), which has no pairing to read them from.
      def pin_linked_computers!(computers : Array(Burl::Serve::SyncRecord::Entry)) : Nil
        @linked_pinned = computers
        forget_sync_target!
      end

      @linked_pinned : Array(Burl::Serve::SyncRecord::Entry)? = nil

      def linked_pinned? : Bool
        !@linked_pinned.nil?
      end

      # An empty address field takes the last synced computer's whole
      # address as the Serve panel opens, and the keyboard goes to the code
      # (plan 411, SLICE SERVELAST).
      def fill_last_synced! : Nil
        return if transfer_running? || @pull_via_link || !@pull_url_field.text.strip.empty?
        last = linked_sync_computers.first? || return
        fill_pull_address!(last.url)
        pull_focus_code_unrevealed!
      end

      # Under the code field, while the address is a paired computer's: it is
      # signed for, and a code typed there is not used.
      def serve_no_code_line : String?
        computer = paired_computer(pull_address) || return nil
        "No code needed: #{computer.name} is linked."
      end

      def forget_sync_target! : Nil
        @sync_target_for = nil
        forget_paired_computers!
      end

      # A signed transfer with `url` that completed, its bytes gone and
      # answered, or a signed Sync that found the two notebooks the same:
      # the computer's row reads "trusted" from then on, in every
      # window (REVIEW 2414, Q2 b). It is written down with the new key kept
      # for that address, so the row is green for that key there and for no
      # other. A Send refused at the host, or a Pull whose fetch failed, does
      # not come here.
      # `from` is what it began with, since another notebook can be open now.
      def note_signed_sync!(credential : Burl::Serve::Client::Credential, from : TransferFrom?) : Nil
        return unless from && credential.is_a?(Burl::Serve::Client::Signed)
        key = kept_key_at(from.url, from.root) || return
        sync_record.signed!(from.notebook, from.root, from.name, from.url, key) # rule:signedfrom
        forget_pair_unknown!(from.notebook, from.url)
        forget_sync_target!
      end

      # Pair, Pull and Send, done by signature with the computer at `url`:
      # Sync can reach it there. A typed code names no computer.
      def note_sync_computer!(url : String) : Nil
        root, name, _key = synced_machine(url) || return
        sync_record.used!(@db.path, root, name, url)
        forget_pair_unknown!(@db.path, url)
        forget_sync_target!
      end

      # The linked machine whose new key is kept for `url`: its root, its
      # name and that key.
      private def synced_machine(url : String) : {String, String, String}?
        me = link_home || return nil
        host = Burl::Serve::KnownHosts.host_of(url) || return nil
        kept = Burl::Serve::KnownHostKeys.entry_for(host) || return nil
        root = kept.root || return nil
        machine = Burl::Identity::Link.machines(@db.db, me.fingerprint)
          .find { |m| m.fingerprint == root && m.state.linked? } || return nil
        {root, machine.name, kept.fingerprint}
      end

      # The button's words, or nil for no button.
      def sync_label : String?
        return nil if footer_read_only?
        target = sync_target || return nil
        sync_unfinished?(target) ? SYNC_LABEL_AGAIN : SYNC_LABEL
      end

      private def sync_unfinished?(target : Burl::Serve::SyncRecord::Entry) : Bool
        target.ended.half? || target.ended.waits? || target.ended.failed?
      end

      # The click.
      def sync_now! : Nil
        return if transfer_running?
        forget_sync_target!
        run = SyncRun.new(@db, sync_target || return)
        @sync = run
        clear_status!
        code = pair_signed_credential(run.url)
        return sync_over!(run, SYNC_NO_SIGNATURE) unless code
        spawn { sync_get!(run, code) }
      end

      # Pull's words when it has no code and cannot sign.
      SYNC_NO_SIGNATURE = "a host address and a code are both required"

      # The first half's fiber: who answers, what they have, and a copy of
      # it when it is not what this notebook took in last.
      private def sync_get!(run : SyncRun, code : Burl::Serve::Client::Signed) : Nil
        url = run.url
        identity, _ = Burl::Serve::Client.authenticate(url, code, roots: pair_line_roots(url, code))
        answer = Burl::Serve::Client.roots(url, code, identity)
        Burl::Import.shared_base(run.db, answer.roots.map(&.hash))
        run.theirs = answer.live
        run.their_notebook = identity.notebook
        return if {run.computer.theirs, run.db.merkle.root_hash}.includes?(answer.live) # rule:syncnothingnew
        destination = pull_destination_for(url)
        Dir.mkdir_p(File.dirname(destination))
        sync_fetch!(run, code, identity, answer, destination)
        note_signed_sync!(code, run.from)
        run.copy = destination
      rescue ex
        run.cause = paired_refusal(run.from, code, ex, "Sync") || sync_get_failure(run.url, ex)
      ensure
        run.answered = true
      end

      # Pull's words for what stopped it (`#pull_check!`).
      private def sync_get_failure(url : String, ex : Exception) : String
        case ex
        when Burl::Serve::Client::Refused then refusal_line(url, ex, RefusalWords::PULL)
        else                                   error_line(url, ex, "Sync")
        end
      end

      # By diff, or the whole file, as Pull does (`#pull_by_diff?`).
      private def sync_fetch!(run : SyncRun, code : Burl::Serve::Client::Signed, identity : Burl::Serve::Client::Identity,
                              answer : Burl::Serve::Client::Roots, destination : String) : Nil
        budget = Burl::YieldBudget.new
        counted = ->(_so_far : Int64, _total : Int64?) { budget.tick; nil }
        # The rebuild holds this thread: a frame first, to say Sync runs.
        rebuilding = ->(_received : Int64) { Fiber.yield; nil }
        unless Burl::Serve::Client.parked(destination)
          got = Burl::Serve::Client.pull_by_diff(run.db, run.url, code, identity, answer, destination,
            progress: counted, rebuilding: rebuilding)
          return if got.try(&.size)
        end
        Burl::Serve::Client.fetch(run.url, code, destination, identity: identity, progress: counted)
      end

      # Moves a sync on, once a frame.
      def tend_sync! : Nil
        run = @sync || return
        return if run.stage.merging? && !sync_merge_due?(run)
        return unless run.answered?
        async_changed!
        # Another notebook is open here now.
        return sync_over!(run, SYNC_OTHER_NOTEBOOK) unless run.db.same?(@db)
        if cause = run.cause
          return sync_over!(run, cause)
        end
        case run.stage
        in .getting? then run.copy ? (run.stage = SyncStage::Merging) : sync_landed!(run)
        in .merging? then sync_merge!(run)
        in .sending? then sync_over!(run)
        end
      end

      SYNC_OTHER_NOTEBOOK = "another notebook was opened"

      # The merge is this frame's to make: it is not in the queue already,
      # and no panel is open that a merge would close.
      private def sync_merge_due?(run : SyncRun) : Bool
        !run.db.same?(@db) || (!@sync_queued && queue_action_free?)
      end

      # The merge waits in the queue, which makes it in its turn.
      @sync_queued = false

      private def sync_merge!(run : SyncRun) : Nil
        copy = run.copy || return
        flush_body! if @body_autosaver.dirty?
        request = QueuedImport.new(copy, run.name, false, "Sync with #{run.name}")
        if queue_import!(request, nil)
          @sync_queued = true
          return
        end
        remember_note_view!
        place = merge_place
        caret = @mode.edit_body? ? @body_editor.cursor : nil
        begin
          result = merge_copy!(request)
        rescue Burl::WriteRefused | Burl::Database::CheckpointBusy
          # The lock was taken since: the next frame puts it in the queue.
          return
        rescue ex
          return sync_over!(run, could_not_use_text(copy, ex))
        end
        copy_merged!(copy, nil, result, place) { }
        import_editor_again!(place, caret) if caret
        sync_merged!(copy, result)
      end

      # The copy at `path` was merged, here or by the queue. Nothing for a
      # copy that is not a running sync's.
      private def sync_merged!(path : String, result : Burl::Import::Result) : Nil
        run = @sync || return
        return unless run.copy == path
        run.came_in = Burl::Drains.applied(@db.db, result.import_id)
        run.trust = result.identity_trust
        run.copy = nil
        # Sync's own copy, and merged: a click a day would fill the folder.
        {"", "-wal", "-shm"}.each { |suffix| File.delete?("#{path}#{suffix}") }
        sync_landed!(run)
      end

      # The queue could not merge the copy at `path`. False when it is not a
      # running sync's.
      private def sync_not_merged?(path : String, cause : String) : Bool
        run = @sync || return false
        return false unless run.copy == path
        sync_over!(run, cause)
        true
      end

      # Their half is done: this side's changes go.
      private def sync_landed!(run : SyncRun) : Nil
        @sync_queued = false
        run.landed = true
        run.stage = SyncStage::Sending
        run.answered = false
        code = pair_signed_credential(run.url)
        return sync_over!(run, SYNC_NO_SIGNATURE) unless code
        exe = Burl::ForkExe.find
        spawn { sync_send!(run, code, exe) }
      end

      # Sync has no way to go on: it is one press, with no panel.
      SYNC_OLDER_RECEIVER = "#{Burl::Serve::Client::SEND_OLDER_RECEIVER} Nothing was sent. " \
                            "Send, in this panel, can send it anyway."

      # The second half's fiber.
      private def sync_send!(run : SyncRun, code : Burl::Serve::Client::Signed, exe : String?) : Nil
        db, url = run.db, run.url
        identity, _ = Burl::Serve::Client.authenticate(url, code, roots: pair_line_roots(url, code))
        answer = Burl::Serve::Client.roots(url, code, identity)
        named = answer.roots.map(&.hash)
        Burl::Import.shared_base(db, named, "Nothing was sent")
        run.waiting = Burl::Proposals.waiting_from(db, named)
        return if run.waiting > 0 # rule:syncwaits
        mine = db.merkle.root_hash
        # Nothing to send, and nothing came in or it is merged: the two are
        # the same, which is a sync that finished as much as one that sent.
        return note_signed_sync!(code, run.from) if answer.live == mine # rule:syncsame
        if answer.receive == false                                      # rule:syncreceive
          raise Burl::Serve::Client::Refused.new("#{url} is not taking changes", 403, "it is not taking changes",
            Burl::Serve::Host::REFUSED_RECEIVE_OFF)
        end
        # Asked of the host now, not kept from the pull.
        if !answer.keeps_files && Burl::Attachments.lacks_contents?(db.db) # rule:syncolder
          run.cause = SYNC_OLDER_RECEIVER
          return
        end
        sent = sync_upload!(run, code, identity, answer, exe)
        note_signed_sync!(code, run.from)
        run.sent = sent.nothing_to_do ? 0 : sent.changes
        # What they hold now is what was sent, unless they had saved more.
        run.theirs = mine if sent.merged_root == mine
      rescue ex
        run.cause = paired_refusal(run.from, code, ex, "Send") || send_failure_text(run.url, ex, run.db.path)
      ensure
        run.answered = true
      end

      # As Send's own fiber sends it (`#send_now!`).
      private def sync_upload!(run : SyncRun, code : Burl::Serve::Client::Signed, identity : Burl::Serve::Client::Identity,
                               answer : Burl::Serve::Client::Roots, exe : String?) : Burl::Serve::Client::Sent
        db = run.db
        begin
          Burl::Identity::RootSign.sign_live!(db)
        rescue Exception
          # Best effort, as every root signature is.
        end
        budget = Burl::YieldBudget.new
        progress = ->(_so_far : Int64, _total : Int64) { budget.tick; nil }
        if answer.sync_up
          held = answer.roots.map(&.hash).uniq!.select { |hash| db.merkle.object_kind(hash) }
          sent = Burl::Serve::Client.send_up(run.url, code, db, held, progress: progress, proved: identity)
          return sent if sent
        end
        Burl::PrivateTemp.within(Dir.tempdir, "send.burl", "burl-send") do |snapshot|
          send_snapshot!(exe, db, snapshot)
          Burl::Serve::Client.send(run.url, code, snapshot, progress: progress, proved: identity)
        end
      end

      # Ends the sync: its record, its span, and its line in the footer.
      # `cause` is why it did not finish, for the Serve panel.
      private def sync_over!(run : SyncRun, cause : String? = nil) : Nil
        @sync = nil
        @sync_queued = false
        ended = sync_ended(run, cause)
        older = cause == SYNC_OLDER_RECEIVER
        # The panel and the hover say the trust change too.
        cause = Footer.sync_with_trust(SYNC_OLDER_RECEIVER, run.trust) if older
        # A tree with clashes waiting is taken in too: they are kept here.
        sync_record.ended!(run.computer, ended, cause, run.landed? ? run.theirs : nil,
          their_notebook: run.their_notebook)
        forget_sync_target!
        async_changed!
        trace_sync(run, ended)
        return unless run.db.same?(@db)
        say_sync_ended!(run, ended, older)
        follow_awaited_link! if run.landed?
      end

      private def say_sync_ended!(run : SyncRun, ended : Burl::Serve::SyncRecord::Ended, older : Bool) : Nil
        name, at, came_in, sent, waiting, trust = run.name, sync_time, run.came_in, run.sent, run.waiting, run.trust
        line, short, refusal = older ? Footer.sync_older_ended(trust) : Footer.sync_ended(ended, name, at, came_in, sent, waiting, trust)
        refusal ? say_refusal!(line, short) : say_status!(line, short)
        return unless trust.size == 1
        fit_status!(line, ->(room : Int32, measure : Proc(String, Int32)) do
          if older
            Footer.sync_older_fitted(trust, room) { |text| measure.call(text) }
          else
            Footer.sync_ended_fitted(ended, name, at, came_in, sent, waiting, trust, room) { |text| measure.call(text) }
          end
        end)
      end

      private def sync_ended(run : SyncRun, cause : String?) : Burl::Serve::SyncRecord::Ended
        if cause
          run.landed? ? Burl::Serve::SyncRecord::Ended::Half : Burl::Serve::SyncRecord::Ended::Failed
        elsif run.waiting > 0
          Burl::Serve::SyncRecord::Ended::Waits
        else
          Burl::Serve::SyncRecord::Ended::Whole
        end
      end

      private def sync_time : String
        CLOCK_OVERRIDE || Time.local.to_s("%H:%M")
      end

      # Which half, how it ended and how much moved. No name and no address.
      private def trace_sync(run : SyncRun, ended : Burl::Serve::SyncRecord::Ended) : Nil
        Burl::Trace.tracer.span("burl.ui.sync") do |span|
          span.attributes["burl.sync.ended"] = ended.to_s.underscore
          span.attributes["burl.sync.stage"] = run.stage.to_s.underscore
          span.attributes["burl.sync.came_in"] = run.came_in.to_i64
          span.attributes["burl.sync.sent"] = (run.sent || -1).to_i64
          span.attributes["burl.sync.waiting"] = run.waiting.to_i64
        end
      end

      # The file zone's line while a sync runs.
      def sync_running_text : String?
        @sync.try { |run| Footer.sync_running(run.name) }
      end

      # The file zone's line while the pointer is on `Sync !`.
      def sync_hover_text : String?
        return nil if sync_running? || !in_footer_sync?(Raylib.get_mouse_x, Raylib.get_mouse_y)
        target = sync_target || return nil
        return nil unless sync_unfinished?(target)
        said = target.cause
        return "#{Footer::SYNC_OLDER}#{said.lchop(SYNC_OLDER_RECEIVER)}" if said && said.starts_with?(SYNC_OLDER_RECEIVER)
        target.ended.waits? ? Footer::SYNC_ANSWER_FIRST : Footer.sync_unfinished(target.ended)
      end

      # From the "serve" action: the panel opens on the last sync's cause,
      # once, under the field for the half it was about.
      def show_sync_cause! : Nil
        return if transfer_running?
        target = sync_target || return
        cause = target.cause || return
        return if @sync_cause_shown == target.used_at
        @sync_cause_shown = target.used_at
        retire_pull_check!
        retire_send_check!
        fill_pull_address!(target.url)
        @pull_code_field.set("")
        target.ended.half? ? show_send_error!(cause) : show_pull_error!(cause)
      end

      # --- the button -----------------------------------------------------

      private def sync_button_w(label : String) : Int32
        measure_text(label, FOOTER_FONT_SIZE) + 2 * FooterSurface::CHIP_PAD
      end

      # What the button takes of the footer left of the chips, its gap too.
      def footer_sync_room : Int32
        sync_label.try { |label| sync_button_w(label) + FooterSurface::PAD } || 0
      end

      # `FooterSurface::Host`: drawn with its right edge at `right`; its left
      # edge, or nil for no button.
      def footer_sync(right : Int32, y : Int32, h : Int32) : Int32?
        label = sync_label || return nil
        w = sync_button_w(label)
        x = right - w
        # The error ink is hard to read on the fill, so `Sync !` has none
        # until the pointer is on it.
        filled = label != SYNC_LABEL_AGAIN || in_footer_sync?(Raylib.get_mouse_x, Raylib.get_mouse_y)
        Raylib.draw_rectangle(x, y + 2, w, h - 4, Chrome.control) if filled
        if sync_asked_for?
          draw_thin_outline(x, y + 2, w, h - 4, Palette.marker)
          draw_thin_outline(x + 1, y + 3, w - 2, h - 6, Palette.marker)
        else
          draw_thin_outline(x, y + 2, w, h - 4, Chrome.border)
        end
        ink = if sync_running?
                Chrome.hint
              elsif label == SYNC_LABEL_AGAIN
                Chrome.error
              else
                Palette.text
              end
        draw_text(label, x + FooterSurface::CHIP_PAD, y + (h - FOOTER_FONT_SIZE) // 2, FOOTER_FONT_SIZE, ink)
        x
      end

      # `footer.sync`, from the layout rather than the last frame, as
      # `#footer_bell_bounds` is.
      # The footer is saying that a sync may bring a linked note, so the
      # button it names is outlined. Gone with those words.
      def sync_asked_for? : Bool
        !sync_label.nil? && link_status_text == MISSING_NOTE + MISSING_SYNC
      end

      def footer_sync_bounds : Tuple(Int32, Int32, Int32, Int32)?
        label = sync_label || return nil
        w = sync_button_w(label)
        footer = footer_rect
        {footer_mode_chips_left - FooterSurface::PAD - w, footer.y + 2, w, footer.h - 4}
      end

      def in_footer_sync?(px : Int32, py : Int32) : Bool
        return false if py < footer_y # the layout below costs more than this
        x, y, w, h = footer_sync_bounds || return false
        px >= x && px < x + w && py >= y && py < y + h
      end
    end
  end
end
