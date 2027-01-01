require "raylib-cr/raygui"
require "./app"
require "./footer"

module Burl
  module UI
    # Sending the open notebook to a serving host: the state and the verbs
    # behind the Serve panel's Send button (plan 412 F3 and plan 411
    # SERVEPUSH, one gesture; frames send-* in REVIEW note 1317, Revision
    # 1, and the as-built rulings in SLICE F3-P2, note 1321).
    #
    # Send is Pull run the other way, and copies Pull's shape
    # (`app_pull.cr`): two fields shared with Pull, a check that moves no
    # bytes, then the transfer on a fiber whose progress hook is also its
    # yield point. Like that file it opens no door into the serve tree:
    # `app_serve.cr` does (`ui/spec/serve_require_spec.cr`).
    #
    # Three stages, named as the manifest reads them:
    #
    # 1. **ask**: the button reads Send.
    # 2. **related**: `/roots` answered and `Import.shared_base` found a
    #    base, so an unrelated host is refused before any upload. The
    #    button reads Send now.
    # 3. **sending**: a snapshot of the notebook goes to `POST /receive`,
    #    which merges it on the host at once (REVIEW 1317 item 3, arm a).
    #
    # One transfer runs at a time (note 1321, 2026-11-16): while a Pull
    # fetch or a Send runs, the other button is greyed, and a new check
    # retires the other gesture's answer, because both read the same
    # fields.
    @[Part("window")]
    class App
      # A refusal names the host, gives its sentence, says whether anything
      # was sent and what to do. At 420px send-refused takes three lines and
      # the offline sentence with its file route four (measured 2026-11-16);
      # six leaves room for a narrower panel before the route is cut.
      SEND_TEXT_MAX_LINES = 6
      # Two frames at 60 fps, before the snapshot blocks the window.
      SEND_FRAME_FIRST = 40.milliseconds

      # What the button-row and the manifest read. A string, as
      # `@pull_stage` is, for the same reason: it is drawn and asserted.
      @send_stage : String = "ask"
      @send_error : String? = nil
      # The host's answer to the last send that landed: `Sent#line`, the
      # words `burl-backend send` prints (REVIEW 1317 item 3).
      @send_note : String? = nil
      # What `#send_check!` learned, cleared when either field changes.
      @send_fingerprint : String? = nil
      # The host key `/host` proved at the check, which each reply of the
      # send is held to (plan 2622, HK3). Kept and cleared with the check.
      @send_identity : Burl::Serve::Client::Identity? = nil
      @send_verdict : String? = nil
      @send_shared : Int32 = 0
      @send_base : String? = nil
      @send_from_here : Bool = false
      @send_checked_url : String = ""
      @send_checked_code : String = ""
      @send_checked_db : String = ""
      # The found row's name when the address came from one, else nil: a
      # typed address has no name to show (note 1321, Q3).
      @send_target : String? = nil
      # The notebook's size on disk at the check. The snapshot's own size is
      # known only once it is taken, at Send now, and replaces this as the
      # progress total.
      @send_size : Int64 = 0
      # Whether the host drains a send by diff (`Roots#sync_up`), learned at
      # the check, and the roots it names that this notebook holds, which
      # the diff leaves out. Paul's answer to Diff sync review item 7 on
      # plan 247, (a): such a send says it sends the notebook's changes,
      # with no size until it sends, and counts the changes while it does.
      # An older host is sent the whole file, with today's words.
      @send_by_diff : Bool = false
      @send_held = [] of String
      # Every root it named, held here or not: a tree pulled after the check
      # was not held at it (`#send_waits?`).
      @send_named = [] of String
      # The transfer in flight. `@send_done` is set last by the fiber, so
      # a frame that sees it can trust the fields above it.
      @send_url : String = ""
      @send_bytes : Int64 = 0
      @send_total : Int64 = 0
      @send_done : Bool = false
      @send_failed : String? = nil
      # Set by the fiber when it stopped before an older host.
      @send_older : Bool = false
      @send_sent : Burl::Serve::Client::Sent? = nil

      # Whether bytes are moving either way. Every gate that used to ask
      # "is a pull fetching" asks this, so a Send locks the fields and the
      # found list exactly as a fetch does (frame send-sending).
      def transfer_running? : Bool
        @pull_stage == "fetching" || @send_stage == "sending" || sync_running?
      end

      # Clears this gesture's answer and messages. Pull's check calls it,
      # so only one of Fetch and Send now is ever live.
      def retire_send_check! : Nil
        return if @send_stage == "sending"
        @send_stage = "ask"
        @send_error = nil
        @send_note = nil
        @send_base = nil
        @send_shared = 0
        @send_from_here = false
        @send_identity = nil
      end

      # An edit to either field retires the check, as for Pull: the answer
      # belongs to the address that was asked, and to the notebook asked
      # about. A check made in another notebook would otherwise let Send now
      # upload this one to a host nobody asked (burl-support's F1).
      def retire_send_check_if_edited! : Nil
        return unless @send_stage.in?("related", "older")
        return if @pull_url_field.text == @send_checked_url && @pull_code_field.text == @send_checked_code &&
                  @db.path == @send_checked_db
        retire_send_check!
      end

      def send_check! : Nil
        return if transfer_running?
        retire_pull_check!
        retire_send_check!
        url = pull_address
        # The code typed, or this machine's signature for a host it paired
        # with (plan 411, SLICE ID1-PAIR).
        code = serve_credential(url, @pull_code_field.text.strip)
        if url.empty? || code.nil?
          @send_error = "a host address and a code are both required"
          return
        end
        begin
          # Authenticate first, as `pull_check!` and `burl-backend send`
          # do: it pins the host's key, and the verdict is drawn. A host
          # picked from a listed row must prove the key that row showed.
          identity, verdict = Burl::Serve::Client.authenticate(url, code, expect: disc_pull_fingerprint, roots: pair_line_roots(url, code))
          answer = Burl::Serve::Client.roots(url, code, identity)
          @send_base = Burl::Import.shared_base(@db, answer.roots.map(&.hash), "Nothing was sent")
          @send_named = answer.roots.map(&.hash)
          return if send_waits?(@send_named) # rule:panelwaits
          @send_fingerprint = identity.shown_fingerprint
          @send_identity = identity
          @send_verdict = pull_verdict_label(verdict, identity, url)
          @send_shared = answer.shared_with(@db.merkle.roots.map(&.hash)).size
          @send_from_here = send_from_here?(answer)
          @send_target = disc_send_target(url)
          @send_size = File.size(@db.path)
          @send_by_diff = answer.sync_up
          @send_held = answer.roots.map(&.hash).uniq!.select { |hash| @db.merkle.object_kind(hash) }
          @send_checked_url = @pull_url_field.text
          @send_checked_code = @pull_code_field.text
          @send_checked_db = @db.path
          @send_stage = "related"
        rescue ex
          @send_error = paired_refusal(transfer_from(url), code, ex, "Send") || send_failure_text(url, ex)
        end
      end

      # Whether changes from the computer that names the trees `named` wait
      # in Proposals. Then nothing is sent, and the panel says so
      # (`Burl::Proposals.waiting_from`).
      private def send_waits?(named : Array(String)) : Bool
        waits = Burl::Proposals.send_waits(Burl::Proposals.waiting_from(@db, named)) || return false
        @send_error = waits
        true
      end

      # "this fork came from this host" (note 1321, Q1): the open notebook
      # is a fork, and the host pins that fork by its copy id, which only
      # the machine the fork was made on does. Matched by name rather than
      # by hash: a drain at home moves the pin to the tree it read, so the
      # fork's root and home's pin part after the first send.
      private def send_from_here?(answer : Burl::Serve::Client::Roots) : Bool
        return false unless copy_id = @db.fork_copy_id
        answer.roots.any? { |root| root.name == "fork:#{copy_id}" }
      end

      # The found row the address names, as the row draws it.
      private def disc_send_target(url : String) : String?
        return nil unless source = @disc_source
        row = source.snapshot.rows.find { |r| r.base_url == url }
        return nil unless row
        (suffix = row.suffix) ? "#{row.name} (#{suffix})" : row.name
      end

      # Send now: snapshot and upload, on a fiber. `anyway` is Send anyway,
      # for this one send.
      def send_now!(anyway : Bool = false) : Nil
        # Asked again here, not only per frame: the action can arrive by
        # script, in the frame the notebook changed.
        retire_send_check_if_edited!
        return unless @send_stage == "related" || (anyway && @send_stage == "older")
        url = pull_address
        code = serve_credential(url, @pull_code_field.text.strip) || return retire_send_check!
        # Asked again: a merge may have landed since the check.
        if send_waits?(@send_named) # rule:panelwaitsnow
          @send_stage = "ask"
          return
        end
        # The snapshot reads committed content, so typing the autosaver
        # has not written yet would stay behind.
        flush_body! if @body_autosaver.dirty?
        db = @db
        from = transfer_from(url)
        name = disc_pull_name
        by_diff = @send_by_diff
        held = @send_held
        proved = @send_identity
        # A child takes the snapshot when burl-backend can be found, so the
        # frame keeps drawing (SENDSNAPSHOT; `Burl::SnapshotChild`).
        exe = Burl::ForkExe.find
        @send_url = url
        @send_bytes = 0
        @send_total = @send_size
        @send_done = false
        @send_failed = nil
        @send_sent = nil
        @send_older = false
        @send_note = nil
        @send_error = nil
        @send_stage = "sending"
        spawn do
          budget = Burl::YieldBudget.new
          progress = ->(so_far : Int64, total : Int64) do
            @send_bytes = so_far
            @send_total = total
            # The hook is the yield point, for `app_pull.cr`'s reason:
            # a socket that never blocks would starve the frame loop. Once
            # per budget, not per chunk (SENDSPEED, `Burl::YieldBudget`).
            budget.tick
            nil
          end
          begin
            # Sleeping first lets a frame show the send started. The snapshot
            # itself runs in a child (`#send_snapshot!`), off this thread.
            sleep SEND_FRAME_FIRST
            # Asked of the host now, not kept from the check.
            next if !anyway && stop_at_older?(db, url, code, proved)
            # ID1-SENDER: a copy names this machine to the home it is sent to
            # (app_root_sign.cr); best-effort, as every root signature is.
            begin
              Burl::Identity::RootSign.sign_live!(db)
            rescue Exception
            end
            # By diff when the host said it takes one: the counts are the
            # changes'. Nil (a refused drain, say) sends the whole file.
            sent = by_diff ? Burl::Serve::Client.send_up(url, code, db, held, progress: progress, proved: proved) : nil # rule:panelup
            unless sent
              @send_bytes = 0
              # The snapshot sits in a directory only this user can enter.
              sent = Burl::PrivateTemp.within(Dir.tempdir, "send.burl", "burl-send") do |snapshot|
                send_snapshot!(exe, db, snapshot)
                @send_total = File.size(snapshot)
                Burl::Serve::Client.send(url, code, snapshot, progress: progress, proved: proved)
              end
            end
            @send_sent = sent
            Burl::Serve::RecentHosts.record!(url, name)
            # A signed send home answered and merged: green for that host
            # key here.
            note_signed_sync!(code, from)
          rescue ex
            @send_failed = paired_refusal(from, code, ex, "Send") || send_failure_text(url, ex, db.path)
          ensure
            @send_done = true
          end
        end
      end

      # Writes Send's snapshot in a child process, which the fiber waits on
      # through the scheduler, so the frame keeps drawing: the in-process
      # `VACUUM INTO` held it for 1.7 s on a 331 MB notebook (SENDSNAPSHOT,
      # measured 2026-12-08). With no burl-backend to run, or one that cannot
      # start, it takes the snapshot here, as before.
      private def send_snapshot!(exe : String?, db : Burl::Database, snapshot : String) : Nil
        if exe
          begin
            return Burl::SnapshotChild.write!(exe, db.path, snapshot)
          rescue Burl::SnapshotChild::Unavailable
          end
        end
        db.publish_snapshot_to(snapshot)
      end

      # Called every frame by `App#update`, panel open or not, so a send
      # that ends while the panel is closed does not keep Pull locked, and
      # its answer is waiting when the panel opens. Back to "ask" either
      # way: the button reads Send again under the answer (send-refused,
      # send-sent-at-once).
      private def send_handoff! : Nil
        return unless @send_stage == "sending" && @send_done
        @send_stage = "ask"
        if @send_older
          show_send_older!
        elsif failure = @send_failed
          @send_error = failure
        elsif sent = @send_sent
          @send_note = sent.line
        end
      end

      # Whether a notebook with a file by name alone is going to a host
      # that does not say it keeps files.
      private def stop_at_older?(db : Burl::Database, url : String, code : Burl::Serve::Client::Credential,
                                 proved : Burl::Serve::Client::Identity?) : Bool
        return false unless Burl::Attachments.lacks_contents?(db.db)
        @send_older = !Burl::Serve::Client.roots(url, code, proved).keeps_files
      end

      # Stopped before an older host: Send anyway and Cancel.
      private def show_send_older! : Nil
        @send_stage = "older"
        @send_error = "#{Burl::Serve::Client::SEND_OLDER_RECEIVER} Nothing was sent."
      end

      # Every failure in the words note 1321 rules (Q5). "Nothing was
      # sent." is said only where it is known: the host refused before
      # reading the file (401, 403, 413, 429) or nothing answered. A 409
      # or a 500 comes after the upload, and two of the 409s say the merge
      # landed, so those get the host's sentence alone.
      private def send_failure_text(url : String, ex : Exception, path : String = @db.path) : String
        case ex
        when Socket::ConnectError, Socket::Addrinfo::Error, IO::TimeoutError, Burl::Serve::Client::Unreachable
          Burl::Serve::Client.unreachable_sentence(url, path)
        when Burl::Serve::Client::OtherHost
          disc_other_host_text("Nothing was sent.") || ex.message || ex.class.name
        when Burl::Serve::Client::Refused
          send_refusal_text(url, ex)
        when Burl::Import::Refused, Burl::Serve::Client::Interrupted, Burl::Serve::Client::Dropped, Burl::Serve::Client::HomeNeedsUpdate,
             Burl::Serve::Client::HomeNotSigned, Burl::Serve::KnownHosts::Mismatch
          ex.message || ex.class.name
        when Burl::Serve::Client::OlderHome
          Burl::Serve::Client::OlderHome.new(ex.computer, Burl::Serve::Client::SEND_NEEDS_UPDATE).message || ""
        else
          error_line(url, ex, "Send", path)
        end
      end

      # What stopped a sync after their changes came in
      # (`#show_sync_cause!`), in the place of a Send's own.
      def show_send_error!(cause : String) : Nil
        @send_error = cause
      end

      def send_refusal_text(url : String, ex : Burl::Serve::Client::Refused) : String
        # One period, also after a host's sentence that ends in its own.
        said = "Send rejected by #{send_host_port(url)}: #{(ex.detail || ex.message).to_s.chomp('.')}."
        case ex.status
        when 403
          "#{said} Nothing was sent. On that machine, stop Serve, tick \"#{SERVE_RECEIVE_LABEL}\", " \
          "and start it again."
        when 401
          "#{said} Nothing was sent. Check the code that machine is showing now."
        when 413, 429
          "#{said} Nothing was sent."
        else
          said
        end
      end

      # `192.168.1.40:7373` for `http://192.168.1.40:7373/`.
      private def send_host_port(url : String) : String
        url.sub(%r{^https?://}, "").sub(%r{/.*}, "")
      end

      # What the Send button's place holds, as {label, action}. Send's
      # labels follow Pull's: Send asks `/roots`, Send now is the upload
      # that answer authorises (REVIEW note 1317, Revision 1). After an
      # older host stopped it, this place is Cancel, so a second press
      # where Send now was sends nothing; Send anyway is Pair's place.
      private def send_place : {String, String}
        case @send_stage
        when "related" then {"Send now", "send-now"}
        when "older"   then {"Cancel", "send-cancel"}
        else                {"Send", "send-check"}
        end
      end

      # Cancel after the stop: back to Send. What it said stays until the
      # next check or send, so a press that lands here still tells why.
      private def cancel_send_anyway! : Nil
        said = @send_error
        retire_send_check!
        @send_error = said
      end

      # Enter is Cancel while a send waits to be sent anyway.
      private def enter_cancels_send? : Bool
        return false unless @send_stage == "older"
        cancel_send_anyway!
        true
      end

      private def draw_send_button(rect : Raylib::Rectangle, sending : Bool) : Nil
        return serve_button_label(rect, "sending...") if sending
        label, action = send_place
        serve_button(rect, label, action, @pull_stage != "fetching")
      end

      # The lines under the fields for this gesture's stage, then its
      # answer or refusal. Returns the next free row.
      private def draw_send_section(left : Int32, row : Int32, text_w : Int32) : Int32
        @send_drawn = [] of String
        case @send_stage
        when "related" then row = draw_send_related(left, row, text_w)
        when "sending" then row = draw_send_sending(left, row, text_w)
        end
        if note = @send_note
          row = draw_send_wrapped(note, left, row, text_w, Palette.text)
        end
        if error = @send_error
          row = draw_send_wrapped(error, left, row, text_w, PULL_ERROR)
        end
        row
      end

      # send-picker, with Pull's lines where the frame was illustrative
      # (note 1321, Q1-Q3).
      private def draw_send_related(left : Int32, row : Int32, text_w : Int32) : Int32
        roots = "#{@send_shared} shared root(s)"
        if @send_from_here
          noun = @send_shared == 1 ? "root" : "roots"
          row = draw_send_line("#{@send_shared} shared #{noun}: this fork came from this host", left, row, Palette.text)
        else
          row = draw_send_line(roots, left, row, Palette.text)
          if base = @send_base
            row = draw_send_line("a merge would use #{base[0, 12]}", left, row, Palette.text)
          end
        end
        if fingerprint = @send_fingerprint
          row = draw_send_wrapped("host #{fingerprint} (#{@send_verdict})", left, row, text_w, Palette.muted)
        end
        # Item 7 (a): no size for a send by diff until it sends.
        what = if @send_by_diff # rule:panelchanges
                 "sends #{File.basename(@db.path)}'s changes"
               else
                 "sends #{File.basename(@db.path)}, #{Footer.human_size(@send_size)}"
               end
        what += " to \"#{@send_target}\"" if @send_target
        draw_send_wrapped(what, left, row, text_w, Palette.muted)
      end

      # send-sending. Once every byte has gone, the host is merging and the
      # line says so until it answers (note 1321, Q4).
      private def draw_send_sending(left : Int32, row : Int32, text_w : Int32) : Int32
        where = send_host_port(@send_url)
        total = Footer.human_size(@send_total)
        if @send_total > 0 && @send_bytes >= @send_total
          return draw_send_wrapped("sent #{total}; waiting for #{where} to merge it", left, row, text_w, Palette.text)
        end
        row = draw_send_line("sending #{Footer.human_size(@send_bytes)} of #{total}", left, row, Palette.text)
        to = (target = @send_target) ? "to #{target}, #{where}" : "to #{where}"
        draw_send_wrapped(to, left, row, text_w, Palette.muted)
      end

      # The text lines drawn this frame, for the manifest.
      @send_drawn = [] of String

      private def draw_send_line(text : String, left : Int32, row : Int32, color : Raylib::Color) : Int32
        draw_text(text, left, row, MENU_FONT_SIZE, color)
        record_in_serve_band("panel.serve.send_line", left, row, measure_text(text, MENU_FONT_SIZE))
        @send_drawn << text
        row + PULL_LINE_H
      end

      private def draw_send_wrapped(text : String, left : Int32, row : Int32, text_w : Int32,
                                    color : Raylib::Color) : Int32
        Footer.wrap(text, text_w, SEND_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          row = draw_send_line(line, left, row, color)
        end
        row
      end

      # The row in the found list being sent to: its tag and the count on
      # its second line, as a pull's row shows them (send-sending).
      def send_row_detail : String
        have = Footer.human_size(@send_bytes)
        "sending: #{have} of #{Footer.human_size(@send_total)}"
      end

      def send_progress : Tuple(Int64, Int64)
        {@send_bytes, @send_total}
      end

      # --- script steps, for the goldens no scenario reaches without a host

      # The `send-pin-<state>` script steps, with `send-pin-` taken off:
      # related:fork, related:plain, sending:<bytes>:<total>,
      # refused:<status>, unreachable, sent:<conflicts>.
      private def run_send_pin(rest : String) : Nil
        kind, _, arg = rest.partition(':')
        case kind
        when "related" then pin_send_related!(arg.starts_with?("fork"), by_diff: !arg.ends_with?("-whole"))
        when "sending"
          bytes, _, total = arg.partition(':')
          pin_send_sending!(bytes.to_i64, total.to_i64)
        when "refused"     then pin_send_refused!(arg.to_i)
        when "unreachable" then pin_send_unreachable!
        when "held"
          pin_send_related!(false)
          show_send_older!
        when "older"
          @send_stage = "ask"
          @send_error = send_failure_text(pull_address, Burl::Serve::Client::OlderHome.new(arg))
        when "sent"
          conflicts, _, bytes = arg.partition(':')
          pin_send_sent!(conflicts.to_i, bytes.empty? ? nil : bytes.to_i64)
        else raise "no send pin #{rest.inspect}"
        end
      end

      # `send-pin-related:<fork|plain>`: the check's answer, as a real host
      # would give it for this notebook.
      # `:fork-whole` is an older host, which takes the whole file (item 7).
      def pin_send_related!(fork : Bool, by_diff : Bool = true) : Nil
        @send_by_diff = by_diff
        retire_pull_check!
        @send_shared = 1
        @send_base = "9f3c1a7be20d44"
        @send_from_here = fork
        @send_fingerprint = "v2:q2Vb3sX0nYk8cF1mR7tLwZp4hJ6dUe9AiGoK5vNs2Hc"
        @send_verdict = "pinned"
        @send_target = disc_send_target(pull_address)
        @send_size = File.size(@db.path)
        @send_checked_url = @pull_url_field.text
        @send_checked_code = @pull_code_field.text
        @send_checked_db = @db.path
        @send_stage = "related"
      end

      # `send-pin-sending:<bytes>:<total>`: the upload held at a count.
      def pin_send_sending!(bytes : Int64, total : Int64) : Nil
        @send_url = pull_address
        @send_target = disc_send_target(@send_url)
        @send_bytes = bytes
        @send_total = total
        @send_done = false
        @send_stage = "sending"
      end

      # `send-pin-refused:<status>`: the host's refusal, through the same
      # words a real one gets. The sentences are `Host#serve_receive`'s,
      # copied because a script step cannot carry a comma.
      def pin_send_refused!(status : Int32) : Nil
        sentence = case status
                   when 401 then "a current code is required in #{Burl::Serve::Host::CODE_HEADER}, or sign in at /"
                   when 403 then "receiving is disabled on this host"
                   when 413 then "a .burl over #{Burl::Serve::Host::MAX_RECEIVE_BYTES} bytes is not allowed"
                   when 429 then "too many attempts for this code; wait for it to change"
                   else          "drain rejected"
                   end
        url = pull_address
        @send_stage = "ask"
        @send_error = send_refusal_text(url, Burl::Serve::Client::Refused.new(
          "the host answered #{status}: #{sentence}", status, sentence))
      end

      # `send-pin-unreachable`: nothing answered at the address.
      def pin_send_unreachable! : Nil
        @send_stage = "ask"
        @send_error = Burl::Serve::Client.unreachable_sentence(pull_address, @db.path)
      end

      # `send-pin-sent:<conflicts>`: the host's answer to a send that landed.
      # `:<conflicts>:<bytes>` gives the bytes a send by diff moved; without
      # them, the notebook's size on disk, as the whole file's.
      def pin_send_sent!(conflicts : Int32, bytes : Int64? = nil) : Nil
        @send_stage = "ask"
        @send_note = Burl::Serve::Client::Sent.new(bytes: bytes || File.size(@db.path), nothing_to_do: false,
          detail: nil, import_id: "7c1e", conflict_count: conflicts, reorders_declined: 0).line
      end

      # The Serve panel's two manifest keys: the found list and Send.
      def write_serve_panel_manifest(j : JSON::Builder) : Nil
        write_discovery_manifest(j)
        write_send_manifest(j)
      end

      def write_send_manifest(j : JSON::Builder) : Nil
        j.field "send" do
          j.object do
            j.field "title", @serve_title_drawn
            j.field "stage", @send_stage
            j.field "lines" { j.array { @send_drawn.each { |l| j.string l } } }
            j.field "error", @send_error
            j.field "pull_error", @pull_error
            j.field "web_server", @web_server_drawn.join(' ').presence
            j.field "pull_host" { j.array { @pull_host_drawn.each { |l| j.string l } } }
            j.field "note", @send_note
            j.field "buttons" { j.array { @serve_buttons_drawn.each { |b| j.string b } } }
            j.field "paired" { j.array { pair_admitted_drawn.each { |p| j.string p } } }
          end
        end
      end
    end
  end
end
