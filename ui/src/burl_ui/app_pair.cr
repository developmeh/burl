require "raylib-cr/raygui"
require "./app"
require "./footer"
require "./synced_label"
require "./app_pair_check"
require "./refusal_words"

module Burl
  module UI
    # Pairing at the desk, and syncing by signature after (plan 411, SLICE
    # ID1-PAIR, note 1556; frames pair-client, pair-client-waiting,
    # pair-host-request and pair-host-paired, approved as drawn on REVIEW
    # 1557).
    #
    # On the machine that asks: Pair, beside Start, Pull and Send, reads the
    # address and today's code as Pull does and meets home. It asks for one
    # of home's words (`app_pair_check.cr`), and only when that word matches
    # sends this machine's root and half, writes that half here (home then
    # reads as pending), and waits for home's answer on a fiber. On home, while it serves: each
    # request in a box with the asker's words and Accept or Refuse, and the
    # machines Serve admits by signature, each with Stop.
    #
    # Like `app_send.cr` it opens no door into the serve tree:
    # `app_serve.cr` requires it.
    class App
      PAIR_NEEDS_IDENTITY = "Pair needs identity: Settings > Identity"
      PAIR_POLL_EVERY     = 1.second
      PAIR_BOX_BG         = Raylib::Color.new(r: 0xff, g: 0xf4, b: 0xdc, a: 0xff)
      PAIR_LINE_H         =  20
      PAIR_BUTTON_W       = 110
      PAIR_ROW_H          =  46
      PAIR_TOP_GAP        =  10

      # "ask" or "waiting", as the manifest reads it.
      getter pair_stage = "ask"
      @pair_ticket : Burl::Serve::Client::PairTicket? = nil
      @pair_url : String? = nil
      @pair_me : Burl::Identity::Root? = nil
      @pair_message : String? = nil
      @pair_error : String? = nil
      # Bumped by every Pair and Cancel, so a poll fiber from an earlier
      # request hands nothing over.
      @pair_generation = 0
      # Set by the poll fiber, taken by the frame (`#update_pair!`).
      @pair_answer : Burl::Serve::Client::PairAnswer? = nil

      # `accept:<id>` or `refuse:<id>`: the request button a press began on
      # this frame, cleared by any other press, read on the release.
      @pair_pressed : String? = nil

      # The (host-key fingerprint, address) pairs this machine has finished
      # a signed transfer with in this session: those rows read "trusted"
      # (design section 5 on note 1556; Paul: "Green after a real signed
      # sync"). A completed fetch or send, not an admitted /roots -- a Send
      # refused at the host or a Pull whose fetch failed is not a sync --
      # and keyed by the address that synced, so an advert at another
      # address claiming the same fingerprint stays amber (burl-support2 on
      # 46cc5394, the coordinator's ruling). Never written anywhere.
      @signed_synced = Set({String, String}).new

      @serve_stopped : Burl::Serve::Stopped? = nil

      # Render fixtures (`pair-pin-<state>` script steps, through
      # `#run_disc_step`). No golden can hold a running serve -- its host
      # key and code change every run -- so home's frames draw pinned
      # requests and a pinned serving flag instead of a live `Host`.
      # Fixed roots from seed/link-dialog.sql, renamed for the frames.
      PAIR_FIXTURE_AT = Time.utc(2026, 10, 16, 14, 31, 0)

      @pair_pinned_requests : Array(Burl::Serve::PairRequests::Request)? = nil
      @pair_pinned_serving = false
      @pair_pinned_seen = {} of String => Time

      private def pair_fixture_root(fingerprint : String, hex : String, name : String) : Burl::Identity::Root
        Burl::Identity::Root.new(fingerprint, hex.hexbytes, name, "")
      end

      # `pair-pin-waiting`, `pair-pin-request`, `pair-pin-paired`,
      # PAIRCHECK's `pair-pin-locked` and `pair-pin-unlock` (c5), and plan
      # 411 PAIR's `pair-pin-paired-yesterday` and `pair-pin-paired-older`,
      # and plan 2583 PF9's `pair-pin-check`, `pair-pin-stopped` and
      # `pair-pin-used`, and plan 2542 WORDS' `pair-pin-refused:not-showing` and
      # `pair-pin-refused:none`. The check asks for nixos's third word, as the frame does.
      private def run_pair_pin(state : String) : Nil
        nixos = pair_fixture_root("SHA256:ULCz3UE/fEp7TGpz4a12G4d2wAGE67wpbU4B1TYBzZI",
          "aa2576b91bdcae039f8e07765485e43e4e66ff963ada4ec39d497f07c7696492", "nixos")
        mbp = pair_fixture_root("SHA256:1YRW+DEeFmPEssUs7rQDDQJ+FmWh0MrbWjEzJwXI8LM",
          "de22c1ac7d93d6586814c7f92ee956507675dbac062a70e9cdf9c4a594780bde", "pauls-mbp")
        pixel = pair_fixture_root("SHA256:ZtU1uIPtHiB+YtANbbWV2NawtGP1V8Jiq7r9ScWqjDc",
          "e3f17e41ea95393860ff386492a4496a9db7f453b0a0e0b44483a99d05f1f250", "pauls-pixel")
        case state
        when "waiting"
          @pair_ticket = Burl::Serve::Client::PairTicket.new("fixture", "fixture", nixos, Bytes.new(64))
          @pair_me = mbp
          @pair_stage = "waiting"
        when "check"
          pair_begin_check!(Burl::Serve::Client::PairHome.new(nixos, nil, "fixture", 2))
          @pair_me = mbp
        when "stopped"
          pair_stop_words_differ!(nixos.name)
        when "used"
          pair_stop_code_used!(nixos.name)
        when "refused:not-showing", "refused:none"
          @pair_error = pair_pinned_refusal(state == "refused:none")
        when "request"
          @pair_pinned_requests = [Burl::Serve::PairRequests::Request.new("fixture", pixel, Bytes.new(64),
            "192.168.1.61:51234", PAIR_FIXTURE_AT)]
          @pair_pinned_home = nixos
        when "locked", "unlock"
          run_pair_pin("request")
          @pair_pinned_locked = true
          if state == "unlock"
            @pair_unlock_id = "fixture"
            @pair_unlock_field.set("correct horse")
          end
        when "paired", "paired-yesterday", "paired-older"
          @pair_pinned_serving = true
          # pauls-mbp, linked both ways in seed/link-dialog.sql, last synced
          # ten minutes before the pinned now (14:22 under the harness's
          # 14:32), on the day before at 23:50, or three days back at 09:05.
          now = pair_now
          day = now.at_beginning_of_day
          seen = case state
                 when "paired-yesterday" then day - 1.day + 23.hours + 50.minutes
                 when "paired-older"     then day - 3.days + 9.hours + 5.minutes
                 else                         now - 10.minutes
                 end
          @pair_pinned_seen["SHA256:SeKIS6KEFs84iQ+oJ8sHMpMskZButMoCpgvD9+5ZrAM"] = seen
        else
          raise "no pair pin #{state.inspect}" unless state.starts_with?("word:")
          pair_pin_word!(state[5..].to_i)
        end
      end

      # Now, for the "last synced" words: the pinned day and clock under
      # `BURL_UI_CLOCK` (and `BURL_UI_TODAY`), as the bell's labels pin
      # theirs, so a golden never depends on the hour it was rendered.
      private def pair_now : Time
        return Time.local unless clock = CLOCK_OVERRIDE
        day = TODAY_OVERRIDE || Time.local.to_s("%Y-%m-%d")
        Time.parse("#{day} #{clock}", "%Y-%m-%d %H:%M", Time::Location.local)
      end

      def serve_stopped_list : Burl::Serve::Stopped
        @serve_stopped ||= Burl::Serve::Stopped.new
      end

      # The notebook a Stop here is kept for (plan 1629, ROUTER-3): this file's
      # id, so stopping a phone stops it in this notebook and no other.
      # nil for a file with no id yet, which reads only the stops made
      # before notebooks had their own.
      def stop_notebook : String?
        Burl::Identity::Link.notebook_of(@db.db)
      end

      def signed_synced?(fingerprint : String?, address : String) : Bool
        !fingerprint.nil? && @signed_synced.includes?({fingerprint, address})
      end

      # "host:port" for `url`, as a found row's address and port are spelled.
      def sync_address(url : String) : String?
        uri = URI.parse(url)
        host = uri.host.presence || return nil
        # Bare, as an advert spells an IPv6 address (burl-support2's Low 2 on
        # 44e9b5f1). A URL typed by name (nixos.local) matches no advert's
        # address, so that row stays amber after a sync: the safe direction.
        "#{host.lchop('[').rchop(']')}:#{uri.port || 80}"
      rescue URI::Error
        nil
      end

      # What Pull and Send sign with when the code field is empty: this
      # file's root, for the host key this machine pinned at `url`. Nil
      # with identity off or nothing pinned, and the check then asks for a
      # code as it always has.
      def pair_signed_credential(url : String) : Burl::Serve::Client::Signed?
        me = link_home || return nil
        host = Burl::Serve::KnownHosts.host_of(url) || return nil
        pinned = Burl::Serve::KnownHosts.fingerprint_for(host) || return nil
        Burl::Serve::Client::Signed.new(identity_store.signer(me), pinned)
      end

      # What Pull and Send present: the code typed, or, with the field
      # empty, this machine's signature (`#pair_signed_credential`). Nil
      # when there is neither.
      def serve_credential(url : String, code : String) : Burl::Serve::Client::Credential?
        code.empty? ? pair_signed_credential(url) : code
      end

      # A signed transfer with `url` that completed: that host key at that
      # address turns green. Called from the fetch's and the send's fiber
      # once their bytes have gone and been answered.
      def note_signed_sync!(credential : Burl::Serve::Client::Credential, url : String) : Nil
        return unless credential.is_a?(Burl::Serve::Client::Signed)
        address = sync_address(url) || return
        @signed_synced << {credential.host_fingerprint, address}
      end

      # Pair: the asking machine's half of pair-client. It meets home and
      # sends nothing: the request waits for `#pair_check!`.
      def pair_start! : Nil
        return if transfer_running? || @pair_stage == "waiting"
        retire_pull_check!
        retire_send_check!
        @pair_error = nil
        @pair_message = nil
        pair_clear_stop!
        me = link_home
        unless me
          @pair_error = PAIR_NEEDS_IDENTITY
          return
        end
        url = @pull_url_field.text.strip
        code = @pull_code_field.text.strip
        if url.empty? || code.empty?
          @pair_error = "a host address and a code are both required to pair"
          return
        end
        begin
          # Pins home's host key, as Pull's check does, so the signed
          # requests after the pairing sign for the key seen now.
          Burl::Serve::Client.authenticate(url, code)
          home = Burl::Serve::Client.pair_home(url, code)
          # An older home shows no words to check, so nothing is sent to it.
          raise Burl::Serve::Client::Error.new(Burl::Serve::Host::PAIR_HEADLESS) unless home.checks?
          pair_begin_check!(home)
          @pair_url = url
          @pair_me = me
        rescue ex
          pair_end_check!
          @pair_error = pair_failure_text(url, ex)
        end
      end

      # The word a person typed for the home `#pair_start!` met. When it is
      # that home's word, this machine's half is signed, sent and written
      # here, and the wait for Allow starts. For any other word nothing is
      # signed, sent or written.
      def pair_check!(typed : String) : Nil
        home = @pair_checking || return
        pair_end_check!
        url = @pair_url || return
        me = @pair_me || return
        checked = home.confirm(typed)
        unless checked
          pair_stop_words_differ!(home.name)
          return
        end
        begin
          ticket = Burl::Serve::Client.pair_request(url, identity_store.signer(me), checked)
          Burl::Serve::Client.record_asked!(@db.db, me, ticket)
          @pair_ticket = ticket
          @pair_stage = "waiting"
          @pair_generation += 1
          spawn_pair_poll(@pair_generation, url, ticket, me.fingerprint)
        rescue ex : Burl::Serve::Client::Refused
          if ex.refusal == Burl::Serve::Host::REFUSED_CODE_USED
            pair_stop_code_used!(home.name)
          else
            @pair_error = pair_failure_text(url, ex)
          end
        rescue ex
          @pair_error = pair_failure_text(url, ex)
        end
      end

      # Cancel: stop asking for home's word, which sends nothing and says
      # nothing, since nothing was sent; or stop waiting. A wait's half stays
      # in the file, so home reads as pending in the Identity dialog until its
      # half comes by any route (pair-client-waiting, mark 2).
      def pair_cancel! : Nil
        if @pair_checking
          pair_end_check!
          return
        end
        return unless @pair_stage == "waiting"
        @pair_generation += 1
        name = @pair_ticket.try { |t| Burl::Identity::Link.display_name(t.home.name) } || "home"
        @pair_stage = "ask"
        @pair_ticket = nil
        @pair_message = "Stopped waiting. #{name} reads as pending in the Identity dialog until its half arrives."
      end

      private def spawn_pair_poll(generation : Int32, url : String,
                                  ticket : Burl::Serve::Client::PairTicket, me : String) : Nil
        spawn do
          deadline = Time.instant + Burl::Serve::PairRequests::LIFETIME + 10.seconds
          loop do
            sleep PAIR_POLL_EVERY
            break unless generation == @pair_generation
            answer = begin
              Burl::Serve::Client.pair_poll(url, ticket, me)
            rescue ex : Burl::Serve::Client::Refused
              # 404: home no longer holds it, which is an expiry.
              Burl::Serve::Client::PairAnswer.new("expired", nil)
            rescue
              nil
            end
            answer = Burl::Serve::Client::PairAnswer.new("expired", nil) if answer.nil? && Time.instant > deadline
            if answer && answer.status != "waiting"
              @pair_answer = answer if generation == @pair_generation
              break
            end
          end
        end
      end

      # The frame's half of the poll: what the fiber handed over, applied.
      def update_pair! : Nil
        answer = @pair_answer || return
        @pair_answer = nil
        # Plan 1509 IDLECPU: the poll fiber answered, not a key.
        async_changed!
        return unless @pair_stage == "waiting" && (ticket = @pair_ticket) && (me = @pair_me)
        name = Burl::Identity::Link.display_name(ticket.home.name)
        case answer.status
        when "accepted"
          begin
            Burl::Serve::Client.record_accepted!(@db.db, me, ticket, answer.home_half.not_nil!)
            @pair_message = "Pairing approved. Pull and Send now sign instead of asking for a code."
          rescue ex
            @pair_error = "Pairing approved, but its half could not be written here: #{ex.message}"
          end
        when "refused"
          @pair_message = "Pairing rejected."
        else
          @pair_message = "Pairing expired. #{name} reads as pending in the Identity dialog."
        end
        @pair_stage = "ask"
        @pair_ticket = nil
      end

      # Accept on home: home's half through home's agent, then both halves
      # into this file (`Host#accept_pair!`). A refused signature is said
      # in the panel, as LINK's are, and the request stays.
      def pair_accept!(id : String) : Nil
        host = @serve_host || return
        me = link_home
        unless me
          @pair_error = PAIR_NEEDS_IDENTITY
          return
        end
        @pair_error = nil
        host.accept_pair!(id, identity_store.signer(me))
      rescue ex : Burl::Identity::SignRefused | ArgumentError
        @pair_error = ex.message
      end

      # PAIRCHECK (REVIEW 1685, Paul: A on C1 and C2). The box shows the two
      # rows the phone shows, in its order: the phone's words, then this
      # machine's (c3). At the 2026-11-22 device run each screen showed the
      # other device's words, and a match read as a mismatch.
      PAIR_ROW_PHONE  = "THE PHONE"
      PAIR_RULE       = "Allow only if the phone shows the same two rows."
      PAIR_LOCKED     = "To allow, burl signs with this machine’s key, which is locked."
      PAIR_LOCKED_FIX = "Allow asks for its passphrase once, then allows."
      PAIR_NO_AGENT   = "burl needs ssh-agent running to sign: start it, then Allow."

      # The request whose Accept… opened the passphrase field (c5), or nil.
      @pair_unlock_id : String? = nil
      @pair_unlock_field = RaylibWidgets::LineEdit.new
      # Set by Accept…, read once by the draw that first shows the field: it
      # scrolls the panel so "Unlock and allow" is in view. The box grows
      # by the field, and at the 2026-11-23 real-display pass that pushed
      # the button below the panel's band.
      @pair_unlock_reveal = false
      # `#pair_key_locked?` asks the agent at most every 2 s, not per frame.
      @pair_locked_asked : Time::Instant? = nil
      @pair_locked = false
      # Render fixtures: this machine's root, and whether its key is locked.
      @pair_pinned_home : Burl::Identity::Root? = nil
      @pair_pinned_locked = false

      def pair_request_rows(request : Burl::Serve::PairRequests::Request) : Array({String, String})
        rows = [{PAIR_ROW_PHONE, link_words(request.root.fingerprint)}]
        if me = @pair_pinned_home || link_home
          rows << {"THIS MACHINE (#{Burl::Identity::Link.display_name(me.name)})", link_words(me.fingerprint)}
        end
        rows
      end

      # Whether Accept cannot sign yet: this machine's key is not in ssh-agent
      # (c5). Said before the press, not after it fails.
      def pair_key_locked? : Bool
        return true if @pair_pinned_locked
        me = link_home || return false
        now = Time.instant
        if (asked = @pair_locked_asked).nil? || now - asked > 2.seconds
          @pair_locked_asked = now
          @pair_locked = !identity_agent_holds?(me)
        end
        # Plan 1509 IDLECPU: asked again every 2 s while drawn, so an agent
        # that starts or stops holding the key shows without a key press.
        # The deadline is the next ask, not two seconds from this call,
        # so a caller outside the draw cannot keep pushing it away.
        if asked_at = @pair_locked_asked
          redraw_by(@elapsed + 2.1 - (now - asked_at).total_seconds)
        end
        @pair_locked
      end

      # Accept… (c5, C2 = A): unlock this machine's key into ssh-agent with
      # `passphrase`, as Identity's own agent step does, then accept. A wrong
      # passphrase is said in the panel, and the request stays.
      def pair_accept_unlocking!(id : String, passphrase : String) : Nil
        me = link_home
        unless me
          @pair_error = PAIR_NEEDS_IDENTITY
          return
        end
        if message = Burl::Identity.add_to_agent!(me.key_path, passphrase, identity_store.agent_socket)
          @pair_error = message
          # The error line above the box pushes it down: bring the button
          # back into view (real-display pass, 2026-11-23).
          @pair_unlock_reveal = true
          return
        end
        @pair_unlock_field.set("")
        @pair_unlock_id = nil
        @pair_locked_asked = nil
        pair_accept!(id)
      end

      # The passphrase field while it is open: it has the keyboard in Serve.
      def pair_unlock_field : RaylibWidgets::LineEdit?
        @pair_unlock_id ? @pair_unlock_field : nil
      end

      # A release on a request's Accept or Refuse: acts only when the press
      # began on that same button of that same request. Accept on a locked
      # key opens the passphrase field instead (c5).
      def pair_release!(verb : String, id : String) : Nil
        pressed = @pair_pressed
        @pair_pressed = nil
        return unless pressed == "#{verb}:#{id}"
        case verb
        when "accept"
          if pair_key_locked?
            @pair_unlock_id = id
            @pair_unlock_reveal = true
          else
            pair_accept!(id)
          end
        when "unlock" then pair_accept_unlocking!(id, @pair_unlock_field.text)
        else               pair_refuse!(id)
        end
      end

      def pair_refuse!(id : String) : Nil
        @serve_host.try(&.refuse_pair!(id))
      end

      # For a script: the oldest waiting request.
      def pair_accept_first! : Nil
        @serve_host.try(&.pair_requests.first?).try { |request| pair_accept!(request.id) }
      end

      def pair_refuse_first! : Nil
        @serve_host.try(&.pair_requests.first?).try { |request| pair_refuse!(request.id) }
      end

      def pair_stop!(fingerprint : String) : Nil
        serve_stopped_list.stop!(fingerprint, stop_notebook)
      rescue ex
        @pair_error = ex.message
      end

      def pair_start_machine!(fingerprint : String) : Nil
        serve_stopped_list.start!(fingerprint, stop_notebook)
      rescue ex
        @pair_error = ex.message
      end

      # The pair lines in the panel's lower half, above the list of found
      # burls. Returns the next row, and whether the list is hidden: it is,
      # while this machine waits (pair-client-waiting draws no list). A gap
      # opens above them only when something is drawn, so a panel with no
      # pairing in it is placed exactly as before Pair.
      private def draw_pair_section(left : Int32, row : Int32, text_w : Int32) : {Int32, Bool}
        start = row
        @pair_pressed = nil if Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
        if checking = @pair_checking
          return {draw_pair_check(checking, left, row + PAIR_TOP_GAP, text_w), true}
        end
        if @pair_stage == "waiting" && (ticket = @pair_ticket) && (me = @pair_me)
          home = ticket.home
          row += PAIR_TOP_GAP
          draw_text("Pairing with #{Burl::Identity::Link.display_name(home.name)} (#{short_fingerprint(home.fingerprint)})", left, row,
            MENU_FONT_SIZE, Palette.text, Fonts::Face::Bold)
          row += PAIR_LINE_H + 4
          draw_text("Its words:  #{link_words(home.fingerprint)}", left, row, MENU_FONT_SIZE, Palette.text)
          row += PAIR_LINE_H
          draw_text("This machine's words:  #{link_words(me.fingerprint)}", left, row, MENU_FONT_SIZE, Palette.text)
          row += PAIR_LINE_H + 8
          # "Sent." because the request left only after home's word was
          # typed (f3-desk-asker-sent-waiting).
          row = draw_pair_wrapped("Sent. Waiting for #{Burl::Identity::Link.display_name(home.name)} to allow this machine. Check that it shows this machine's words.",
            left, row, text_w, Palette.muted)
          return {row, true}
        end
        if pair_stopped?
          row = draw_pair_stop(left, row + PAIR_TOP_GAP, text_w)
        elsif message = @pair_error || @pair_message
          row += PAIR_TOP_GAP
          row = draw_pair_wrapped(message, left, row, text_w, @pair_error ? PULL_ERROR : Palette.muted)
        end
        requests = @pair_pinned_requests || @serve_host.try(&.pair_requests) || [] of Burl::Serve::PairRequests::Request
        requests.each do |request|
          row += PAIR_TOP_GAP if row == start
          row = draw_pair_request(request, left, row, text_w)
        end
        row = draw_pair_admitted(left, row, text_w, start) if @serve_host || @pair_pinned_serving
        {row, false}
      end

      private def draw_pair_wrapped(text : String, left : Int32, row : Int32, text_w : Int32,
                                    color : Raylib::Color) : Int32
        Footer.wrap(text, text_w, PULL_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |chunk|
          draw_text(chunk, left, row, MENU_FONT_SIZE, color)
          row += PAIR_LINE_H
        end
        row + 4
      end

      # Hands the button row at `y` to the panel's own reveal
      # (`#reveal_serve_row!`), so the next frame scrolls just far enough to
      # show it.
      private def reveal_pair_buttons!(y : Int32) : Nil
        @pair_unlock_reveal = false
        reveal_serve_row!(y + SERVE_BUTTON_H - PULL_FIELD_H)
      end

      # c3's two rows, in one outlined box `w` wide; answers the y under it.
      private def draw_pair_rows(rows : Array({String, String}), x : Int32, y : Int32, w : Int32) : Int32
        rows_h = rows.size * 2 * PAIR_LINE_H + 8
        Raylib.draw_rectangle(x, y, w, rows_h, Palette.background)
        draw_thin_outline(x, y, w, rows_h, Palette.text)
        record_region("panel.serve.pair-request.rows", x, y, w, rows_h)
        ry = y + 4
        rows.each_with_index do |(label, words), i|
          Raylib.draw_rectangle(x + 10, ry - 3, w - 20, 1, Palette.muted) if i > 0
          draw_text(label, x + 10, ry, MENU_FONT_SIZE - 2, Palette.muted, Fonts::Face::Bold)
          draw_text(words, x + 10, ry + PAIR_LINE_H - 2, MENU_FONT_SIZE, Palette.text, Fonts::Face::Bold)
          ry += 2 * PAIR_LINE_H
        end
        y + rows_h
      end

      # c5's sentence before the press: the locked key, wrapped, then the fix.
      private def draw_pair_locked(locked_lines : Array(String), x : Int32, y : Int32) : Int32
        locked_lines.each do |chunk|
          draw_text(chunk, x, y, MENU_FONT_SIZE, DISC_AMBER, Fonts::Face::Bold)
          y += PAIR_LINE_H
        end
        draw_text(PAIR_LOCKED_FIX, x, y, MENU_FONT_SIZE, Palette.text)
        y + PAIR_LINE_H
      end

      # c5 after Accept…: the masked passphrase field, `w` wide with its label.
      private def draw_pair_passphrase(x : Int32, y : Int32, w : Int32) : Int32
        draw_text("Passphrase", x, y + 4, MENU_FONT_SIZE, Palette.muted)
        fx = x + measure_text("Passphrase", MENU_FONT_SIZE) + 10
        fw = w - (fx - x)
        Raylib.draw_rectangle(fx, y, fw, PAIR_LINE_H + 6, RENAME_FIELD_BG)
        draw_thin_outline(fx, y, fw, PAIR_LINE_H + 6, Palette.text)
        record_region("panel.serve.pair-request.passphrase", fx, y, fw, PAIR_LINE_H + 6)
        draw_text("*" * @pair_unlock_field.text.size, fx + 4, y + 4, MENU_FONT_SIZE, Chrome.ink)
        y + 2 * PAIR_LINE_H
      end

      # pair-host-request: who asks, when, from where, then the two rows the
      # phone shows (c3), and Accept or Refuse. A locked key is said before
      # the press, and Accept… opens the passphrase field (c5).
      private def draw_pair_request(request : Burl::Serve::PairRequests::Request, left : Int32, row : Int32,
                                    text_w : Int32) : Int32
        rows = pair_request_rows(request)
        locked = pair_key_locked?
        unlocking = @pair_unlock_id == request.id
        # Measured as it is drawn, in bold: measured regular, a line that
        # fit ran past the box (pair-host-unlock, "Allow" wording).
        locked_lines = [] of String
        if locked
          locked_lines = Footer.wrap(PAIR_LOCKED, text_w - 28, PULL_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE, Fonts::Face::Bold) }
        end
        lines = 2 + 2 * rows.size + 1 + locked_lines.size + (locked ? 1 : 0) + (unlocking ? 2 : 0)
        box_h = lines * PAIR_LINE_H + SERVE_BUTTON_H + 40
        Raylib.draw_rectangle(left, row, text_w, box_h, PAIR_BOX_BG)
        draw_thin_outline(left, row, text_w, box_h, DISC_AMBER)
        record_region("panel.serve.pair-request", left, row, text_w, box_h)
        x = left + 14
        y = row + 12
        draw_text(Footer.truncate("#{Burl::Identity::Link.display_name(request.root.name)} asks to pair with this machine",
          text_w - 28) { |s| measure_text(s, MENU_FONT_SIZE) }, x, y, MENU_FONT_SIZE, Palette.text, Fonts::Face::Bold)
        y += PAIR_LINE_H + 4
        from = request.address.split(':').first? || request.address
        draw_text("It typed the code at #{request.at.to_local.to_s("%H:%M")}, from #{from}.", x, y, MENU_FONT_SIZE, Palette.muted)
        y += PAIR_LINE_H + 4
        y = draw_pair_rows(rows, x, y, text_w - 28) + 6
        draw_text(PAIR_RULE, x, y, MENU_FONT_SIZE, Palette.text)
        y += PAIR_LINE_H
        y = draw_pair_locked(locked_lines, x, y) if locked
        y = draw_pair_passphrase(x, y, text_w - 28) if unlocking
        y += 2
        reveal_pair_buttons!(y) if unlocking && @pair_unlock_reveal
        accept_label = unlocking ? "Unlock and allow" : (locked ? "Allow…" : "Allow")
        accept_verb = unlocking ? "unlock" : "accept"
        accept_w = unlocking ? PAIR_BUTTON_W + 60 : PAIR_BUTTON_W
        accept = Raylib::Rectangle.new(x: x.to_f32, y: y.to_f32, width: accept_w.to_f32, height: SERVE_BUTTON_H.to_f32)
        refuse = Raylib::Rectangle.new(x: (x + accept_w + 12).to_f32, y: y.to_f32,
          width: PAIR_BUTTON_W.to_f32, height: SERVE_BUTTON_H.to_f32)
        # Acts only when the press began on this same button of this same
        # request: raygui fires on the release wherever the press began, and
        # a box that expired or was answered while the button was held moves
        # the next request under the pointer (burl-support2's Low on 46cc5394,
        # LINK's M1 again).
        if Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
          mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
          [{accept, accept_verb}, {refuse, "refuse"}].each do |(rect, verb)|
            if mx >= rect.x && mx < rect.x + rect.width && my >= rect.y && my < rect.y + rect.height
              @pair_pressed = "#{verb}:#{request.id}"
            end
          end
        end
        pair_release!(accept_verb, request.id) if Raygui.button(accept, accept_label) != 0
        pair_release!("refuse", request.id) if Raygui.button(refuse, "Reject") != 0
        row + box_h + SERVE_PANEL_PAD // 2
      end

      # pair-host-paired: every machine linked with home, which Serve
      # admits by its signature, each with Stop or, once stopped, Start.
      # Each admitted row's detail line as drawn this frame, for the
      # manifest's `send` key (`send_paired` in a scenario's rules).
      @pair_admitted_drawn = [] of String

      def pair_admitted_drawn : Array(String)
        @pair_admitted_drawn
      end

      # A linked machine's "last synced" line. "today" becomes "yesterday" at
      # midnight with nothing else moving, so it names that as its redraw
      # deadline (plan 1509 IDLECPU).
      def pair_synced_detail(seen : Time) : String
        now = pair_now
        redraw_at_midnight(now)
        "linked . last synced #{SyncedLabel.text(seen, now)}" # rule:pairsyncedday
      end

      private def draw_pair_admitted(left : Int32, row : Int32, text_w : Int32, start : Int32) : Int32
        @pair_admitted_drawn = [] of String
        machines = link_machines.select(&.state.linked?)
        return row if machines.empty?
        row += PAIR_TOP_GAP if row == start
        draw_text("Admitted without a code", left, row, MENU_FONT_SIZE, Palette.text, Fonts::Face::Bold)
        row += PAIR_LINE_H + 4
        box_h = machines.size * PAIR_ROW_H
        Raylib.draw_rectangle(left, row, text_w, box_h, Raylib::WHITE)
        draw_thin_outline(left, row, text_w, box_h, LINK_LIST_RULE)
        machines.each_with_index do |machine, i|
          top = row + i * PAIR_ROW_H
          draw_hrule(left + 1, top, text_w - 2, LINK_ROW_RULE) if i > 0
          record_region("panel.serve.paired", left, top, text_w, PAIR_ROW_H)
          draw_link_name(machine.name, left + 10, top + 6)
          stopped = serve_stopped_list.stopped?(machine.fingerprint, stop_notebook)
          detail = if stopped
                     "stopped"
                   elsif seen = @pair_pinned_seen[machine.fingerprint]? || @serve_host.try(&.signed_seen(machine.fingerprint))
                     pair_synced_detail(seen)
                   else
                     "linked . never synced by signature"
                   end
          draw_text(detail, left + 10, top + 26, LINK_SMALL_SIZE, Palette.muted)
          @pair_admitted_drawn << "#{machine.name}: #{detail}"
          button = Raylib::Rectangle.new(x: (left + text_w - PAIR_BUTTON_W - 10).to_f32, y: (top + 10).to_f32,
            width: PAIR_BUTTON_W.to_f32, height: LINK_BUTTON_H.to_f32)
          if stopped
            pair_start_machine!(machine.fingerprint) if Raygui.button(button, "Start") != 0
          else
            pair_stop!(machine.fingerprint) if Raygui.button(button, "Stop") != 0
          end
        end
        row + box_h + SERVE_PANEL_PAD
      end
    end
  end
end
