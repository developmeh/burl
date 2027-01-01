require "burl-backend/burl/identity_trust"
require "burl-backend/burl/serve/client"
require "./app"
require "./write_reason"
require "./person_pairing"

module Burl
  module UI
    # Adding a person by pairing (plan 411, PAIR-PERSON; REVIEW 2187 frames
    # trust-p2-show-code, trust-p3-type-code and trust-p4-typer-allow, as
    # Paul approved them with items 12 to 14). This file holds the state
    # and the verbs; the drawing is `app_person_pair_draw.cr`, and the
    # routes are `Serve::Host`'s and `Serve::Client`'s person halves.
    #
    # One burl shows a code (P2): a code of its own, which adds a person
    # and nothing else, on Serve when it runs or on a host started for
    # pairing only when it does not. The other types it (P3), sends
    # this machine's key, and both screens show the same two rows of
    # words (P2, P4). Each side picks its own level and presses its own
    # Allow, which writes that side's trust record only, signed with its
    # own key. Nothing here ever writes a link half.
    @[Part("identity")]
    class App
      enum PersonStage
        None
        # P2: this burl shows a code, and a request's card when one comes.
        Show
        # P3: picking the other burl and typing its code.
        Type
        # P4: the request sent; comparing words, picking a level, Allow.
        Typer
      end

      @person_stage : PersonStage = PersonStage::None

      # P2. The host Show a code started for pairing only, and why it could
      # not start; the level picked on the card, and the card's own line
      # when Allow was refused.
      @person_host : Burl::Serve::Host? = nil
      @person_listen_error : String? = nil
      @person_card_level : String = "verified"
      @person_card_error : String? = nil

      # P3: the two fields, which one takes keys, the row picked.
      @person_code_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new
      @person_addr_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new
      @person_focus_addr : Bool = false
      # The row picked, as it read when it was picked. `@person_pin_first`
      # is the `person-pin` script step's pick: the first row listed.
      @person_pick : Burl::Discovery::Listing::Row? = nil
      @person_pin_first : Bool = false

      # P3's red line, and P4's when Allow was refused.
      @person_error : String? = nil

      # P4: the request sent, where to, the level, whether this side
      # allowed, and the other side's answer as the last poll read it
      # ("waiting", "accepted", "refused" or "expired").
      @person_ticket : Burl::Serve::Client::PersonTicket? = nil
      @person_url : String? = nil
      @person_level : String = "verified"
      @person_allowed : Bool = false
      @person_status : String = "waiting"
      @person_generation = 0
      @person_answer : String? = nil

      # Render fixtures (`person-pin:<state>`): a live serve cannot hold a
      # golden still, so P2 draws pinned requests and a pinned address.
      @person_pinned_requests : Array(Burl::Serve::PairRequests::Request)? = nil
      @person_pinned_address : String? = nil
      # A scenario's card whose code has ended.
      @person_pinned_ended = false

      PERSON_NOT_SHOWING = "%s is not showing a code."
      PERSON_WRONG_CODE  = "That code is wrong or has expired. Ask for the new one."
      PERSON_THIS        = "%s is this machine."
      PERSON_NO_PICK     = "Pick a burl that is showing a code, or type its address."
      PERSON_NO_CODE     = "Type the code it is showing."

      # A refusal as P2 to P4 print it: a sentence that opens with a
      # machine's name keeps the name as written ("lenovo is one of your
      # linked machines."); any other is capitalized, as T2's are.
      private def person_sentence(text : String) : String
        text.starts_with?("that ") ? trust_sentence(text) : text
      end

      def person_stage : PersonStage
        @person_stage
      end

      def person_open? : Bool
        !@person_stage.none?
      end

      # ------------------------------------------------ P2: Show a code

      # P1's Show a code: opens P2 with a code of its own, which adds a
      # person and nothing else (Paul, REVIEW 2558 item 6). A running Serve
      # shows it beside its own code. With Serve off, a host is started for
      # pairing only (`#start_person_listener!`): Serve stays off, and its
      # settings, the LAN box included, are not touched.
      def trust_pair_show! : Nil
        identity_say!(nil)
        close_trust_choose!
        @person_card_error = nil
        @person_card_level = "verified"
        start_person_listener! unless @serve_host || @person_pinned_address
        person_show_host.try(&.person_pairing=(true))
        @person_stage = PersonStage::Show
      end

      # The host that answers for P2: Serve's when it runs, else the one
      # Show a code started.
      private def person_show_host : Burl::Serve::Host?
        @person_host || @serve_host
      end

      # A host on all interfaces at Serve's port that serves pairing only,
      # so a burl on the network can find it and type its code. A port
      # already taken says why on P2, as Serve's own start does.
      private def start_person_listener! : Nil
        @person_listen_error = nil
        host = serve_host_for(Burl::Serve::Gate.new, Burl::Serve::HostKey.load)
        host.pairing_only = true
        address, port = person_listen_at
        host.bind(address, port)
        spawn { host.listen }
        @person_host = host
      rescue ex
        @person_listen_error = start_error_line(ex, "Pairing a person")
      end

      # Where that host listens: every interface, at Serve's port.
      def person_listen_at : {String, Int32}
        {"0.0.0.0", Burl::Serve::Host::DEFAULT_PORT}
      end

      # Stops the host Show a code started, if it did. Close calls this, and
      # `#stop_serving!` closes P2 while it holds one, so every place that
      # stops Serve before the notebook under it goes away stops this too.
      def stop_person_listener! : Nil
        @person_listen_error = nil
        return unless host = @person_host
        @person_host = nil
        host.close
      end

      # Whether Show a code holds its own host on Serve's port now.
      def person_listening? : Bool
        !@person_host.nil?
      end

      # P2's Close, and Escape or Cancel over any of P2 to P4. Stops the
      # host Show a code started, and leaves a running Serve running. P4's
      # Cancel withdraws its request.
      def person_close! : Nil
        case @person_stage
        when .show?
          person_show_host.try(&.person_pairing=(false))
        when .typer?
          withdraw_person_request! unless @person_allowed
        end
        stop_person_listener!
        close_discovery! if (@person_stage.type? || @person_stage.typer?) && @mode != Mode::Serve
        person_forget!
      end

      # What this window holds of a pairing, dropped. An answer still on its
      # way is for an earlier generation and is left where it lands.
      private def person_forget! : Nil
        @person_generation += 1
        @person_stage = PersonStage::None
        @person_ticket = nil
        @person_error = nil
        @person_pinned_requests = nil
        @person_pinned_address = nil
        @person_pinned_ended = false
      end

      # A pairing in progress ends when another notebook is opened, and the
      # change of notebook waits for nothing: no request is sent, so a
      # request made to another burl is not withdrawn and runs out there by
      # itself (`Serve::PairRequests::LIFETIME`). The host Show a code
      # started and the search for other burls are closed, and what a
      # close raises is kept here and said in the log.
      def person_drop! : Nil
        stage = @person_stage
        person_forget!
        person_show_host.try(&.person_pairing=(false)) if stage.show?
        person_quietly { stop_person_listener! }
        person_quietly { close_discovery! } if (stage.type? || stage.typer?) && @mode != Mode::Serve
      end

      private def person_quietly(&) : Nil
        yield
      rescue ex
        STDERR.puts "burl: a pairing could not be closed at a change of notebook: #{ex.class}"
      end

      # The person requests the card shows: pinned, or the live host's.
      def person_requests : Array(Burl::Serve::PairRequests::Request)
        @person_pinned_requests || person_show_host.try(&.person_requests) || [] of Burl::Serve::PairRequests::Request
      end

      # The request on the card: the oldest still there.
      def person_card : Burl::Serve::PairRequests::Request?
        person_requests.first?
      end

      # The address P2 names ("lenovo on 192.168.1.40"): pinned, the
      # advert's, or the bound one.
      def person_show_address : String?
        return @person_pinned_address if @person_pinned_address
        host = person_show_host || return nil
        host.advert.try(&.addresses.first?) || URI.parse(host.base_url).host
      rescue
        nil
      end

      def person_card_pick!(level : String) : Nil
        @person_card_level = level
      end

      # P2's Allow: this side's record for the asker, signed with this
      # machine's key. A refusal stays on the card and writes nothing; a
      # locked key gives the T3 locked-key line and Allow stays live.
      def person_card_allow! : Nil
        @person_card_error = nil
        request = person_card || return
        host = person_show_host || return
        home = link_home || return (@person_card_error = PAIR_NEEDS_IDENTITY)
        begin
          Burl::WriteTransaction.with_busy_timeout(0) do
            host.allow_person!(request.id, identity_store.signer(home), @person_card_level)
          end
        ensure
          # A raise may come after the record was written.
          trust_forget!
        end
        owe_refused_save!
      rescue ex : Burl::Identity::SignRefused
        @person_card_error = sign_refusal_line(ex) || ex.message
      rescue ex : Burl::Identity::Trust::Refused
        @person_card_error = person_sentence(ex.message.to_s)
      rescue ex : ArgumentError
        @person_card_error = ex.message
      rescue ex : SQLite3::Exception
        @person_card_error = Burl::UI.identity_write_words(Burl::UI.write_reason(ex), "Not saved: the file is busy. Press it again.")
      end

      # The host saves what it writes for this window. Where that save was
      # refused, the record is in the file's log only, so the tail autosave
      # is armed: the footer says so, and a later frame saves.
      private def owe_refused_save! : Nil
        @tail_autosaver.edited if @db.unflushed?
      end

      # P2's Reject: the request goes, nothing is written, and the asker
      # reads that it was rejected.
      def person_card_reject! : Nil
        request = person_card || return
        person_show_host.try(&.reject_person!(request.id))
        @person_card_error = nil
      end

      # ------------------------------------------------ P3: Type their code

      # P1's Type their code: the network list, the code and the address.
      def trust_pair_type! : Nil
        identity_say!(nil)
        close_trust_choose!
        @person_code_field.set("")
        @person_addr_field.set("")
        @person_focus_addr = false
        @person_pick = nil
        @person_pin_first = false
        @person_error = nil
        open_discovery!
        @person_stage = PersonStage::Type
      end

      # The rows of On this network, as the Serve panel lists them.
      def person_rows : Array(Burl::Discovery::Listing::Row)
        disc_source.try(&.snapshot.rows) || [] of Burl::Discovery::Listing::Row
      end

      # A row is picked only when it shows "code on" (P3 mark 1). It takes
      # the place of a typed address.
      def person_pick_row!(index : Int32) : Nil
        row = person_rows[index]? || return
        return unless row.pairing?
        @person_pick = row
        @person_addr_field.set("")
        @person_pin_first = false
        @person_focus_addr = false
        @person_error = nil
      end

      def person_picked : Burl::Discovery::Listing::Row?
        return person_rows.first? if @person_pin_first
        person_pick_index.try { |i| person_rows[i] }
      end

      # Where the picked row is listed now: the row at the same address,
      # port and path that shows the same fingerprint. Nil when nothing is
      # picked or no listed row is that one any more, whatever now sits
      # where it was, and while an address is typed: Pair goes there.
      def person_pick_index : Int32?
        return nil unless @person_addr_field.text.strip.empty?
        return (person_rows.empty? ? nil : 0) if @person_pin_first
        picked = @person_pick || return nil
        person_rows.index { |row| row.base_url == picked.base_url && row.fingerprint == picked.fingerprint }
      end

      # Where Pair sends: the typed address when there is one, else the
      # picked row's.
      def person_target : {String, String}?
        typed = @person_addr_field.text.strip
        unless typed.empty?
          url = typed.includes?("://") ? typed : "http://#{typed}"
          # A web server at an https:// address listens on its own port.
          unless URI.parse(url).port || Burl::Serve::Client.https?(url)
            url = "#{url}:#{Burl::Serve::Host::DEFAULT_PORT}"
          end
          return {url, URI.parse(url).host || typed}
        end
        row = person_picked || return nil
        # A row that stopped showing a code is not paired with.
        return nil unless row.pairing? || @person_pin_first
        {row.base_url, row.host}
      end

      # The listed row Pair goes to at `url`: the one picked, or the one at
      # the address typed.
      private def person_target_row(url : String) : Burl::Discovery::Listing::Row?
        person_picked || person_rows.find { |row| row.base_url == url }
      end

      # The warning last worked out for the typed address: it reads files,
      # so once per change rather than once per frame.
      @person_server_warned : {String, String?}? = nil

      # What the Serve panel says of an `https://` address, for the one
      # typed here: a code always goes with it. Nil at any other.
      def person_server_warning : String?
        url = @person_addr_field.text.strip
        return nil unless Burl::Serve::Client.https?(url)
        if (held = @person_server_warned) && held[0] == url
          return held[1]
        end
        warning = Burl::Serve::Client.web_server_warning(url, code: true)
        @person_server_warned = {url, warning}
        warning
      end

      # P3's Pair: the other burl's root for the code, this side's
      # refusals (this machine, a linked key, an ended key), then the
      # request, signed to prove this machine holds its key. A locked key
      # is refused before anything is sent. Then P4. With a listed row, the
      # code goes only to a computer that proves the row's key, as Pull's does.
      def person_pair! : Nil
        @person_error = nil
        home = link_home || return (@person_error = PAIR_NEEDS_IDENTITY)
        target = person_target || return (@person_error = PERSON_NO_PICK)
        url = target[0]
        code = @person_code_field.text.strip.delete(' ')
        return (@person_error = PERSON_NO_CODE) if code.empty?
        row = person_target_row(url)
        other = Burl::Serve::Client.person_home(url, code, expect: row.try { |listed| disc_row_key(listed) }) # rule:personrow
        return (@person_error = PERSON_THIS % other.name) if other.fingerprint == home.fingerprint
        Burl::Identity::Trust.check!(@db.db, home, other.fingerprint, "trusted", other.public_key)
        ticket = Burl::Serve::Client.person_request(url, code, identity_store.signer(home), other)
        start_person_typer!(url, ticket)
      rescue ex : Burl::Serve::Client::Refused
        @person_error =
          if ex.refusal == Burl::Serve::Host::REFUSED_NOT_SHOWING
            PERSON_NOT_SHOWING % (target.try(&.[1]) || "That burl")
          elsif ex.status == 401 || ex.status == 429
            PERSON_WRONG_CODE
          else
            trust_sentence(ex.detail || ex.message.to_s)
          end
      rescue ex : Burl::Serve::Client::OtherHost
        @person_error = row ? DISC_OTHER_HOST % {url, row.name, "Nothing was sent."} : ex.message
      rescue ex : Burl::Serve::Client::Error | Burl::Serve::KnownHosts::Mismatch
        @person_error = ex.message
      rescue ex : Burl::Identity::SignRefused
        @person_error = sign_refusal_line(ex) || ex.message
      rescue ex : Burl::Identity::Trust::Refused
        @person_error = person_sentence(ex.message.to_s)
      rescue ex : ArgumentError | SQLite3::Exception
        @person_error = ex.message
      end

      def person_focused_field : RaylibWidgets::LineEdit?
        return nil unless @person_stage.type?
        @person_focus_addr ? @person_addr_field : @person_code_field
      end

      def person_type_char(ch : Char) : Bool
        field = person_focused_field || return false
        field.insert_char(ch)
        true
      end

      def person_focus_addr!(on : Bool) : Nil
        @person_focus_addr = on
      end

      # ------------------------------------------------ P4: the typing side

      private def start_person_typer!(url : String, ticket : Burl::Serve::Client::PersonTicket) : Nil
        @person_url = url
        @person_ticket = ticket
        @person_level = "verified"
        @person_allowed = false
        @person_status = "waiting"
        @person_answer = nil
        @person_error = nil
        @person_stage = PersonStage::Typer
        @person_generation += 1
        spawn_person_poll(@person_generation, url, ticket)
      end

      def person_ticket : Burl::Serve::Client::PersonTicket?
        @person_ticket
      end

      def person_pick_level!(level : String) : Nil
        @person_level = level
      end

      # P4's Allow: this side's record for the other burl's root, signed
      # with this machine's key, then the other side is told. A refusal
      # writes nothing and says why; the record stands whether or not the
      # other side ever hears.
      def person_typer_allow! : Nil
        ticket = @person_ticket || return
        @person_error = nil
        home = link_home || return (@person_error = PAIR_NEEDS_IDENTITY)
        other = ticket.home
        Burl::WriteTransaction.with_busy_timeout(0) do
          Burl::Identity::Trust.record!(@db.db, identity_store.signer(home), other.fingerprint, @person_level,
            other.public_key, other.name)
        end
        trust_saw_one!(other.fingerprint)
        trust_forget!
        @person_allowed = true
        begin
          @person_url.try { |url| Burl::Serve::Client.person_answer(url, ticket, allowed: true) }
        rescue Burl::Serve::Client::Error
          # The other side no longer holds the request (it expired, or was
          # rejected): this side's record stands on its own, as a pasted
          # key's would (P4 mark 4).
        end
      rescue ex : Burl::Identity::SignRefused
        @person_error = sign_refusal_line(ex) || ex.message
      rescue ex : Burl::Identity::Trust::Refused
        @person_error = person_sentence(ex.message.to_s)
      rescue ex : SQLite3::Exception
        @person_error = Burl::UI.identity_write_words(Burl::UI.write_reason(ex), "Not saved: the file is busy. Press it again.")
      end

      private def withdraw_person_request! : Nil
        ticket = @person_ticket || return
        url = @person_url || return
        Burl::Serve::Client.person_answer(url, ticket, allowed: false)
      rescue Burl::Serve::Client::Error
      end

      def person_allowed? : Bool
        @person_allowed
      end

      def person_status : String
        @person_status
      end

      private def spawn_person_poll(generation : Int32, url : String, ticket : Burl::Serve::Client::PersonTicket) : Nil
        spawn do
          deadline = Time.instant + Burl::Serve::PairRequests::LIFETIME * 2
          loop do
            sleep PAIR_POLL_EVERY
            break unless generation == @person_generation
            status = begin
              Burl::Serve::Client.person_poll(url, ticket)
            rescue Burl::Serve::Client::Refused
              "expired"
            rescue
              nil
            end
            status = "expired" if status.nil? && Time.instant > deadline
            next unless status
            @person_answer = status if generation == @person_generation
            break unless status == "waiting"
          end
        end
      end

      # The frame's half of the poll: what the fiber handed over, applied.
      def update_person_pair! : Nil
        status = @person_answer || return
        @person_answer = nil
        # Plan 1509 IDLECPU: the poll fiber answered, not a key.
        async_changed!
        @person_status = status if @person_stage.typer?
      end

      # ------------------------------------------------ for a script

      # `person-pin:<state>`, for the P2 to P4 goldens: `show`,
      # `show-request`, `show-allowed`, `show-both`, `type`, `type-wrong`,
      # `type-https`,
      # `typer`, `typer-waiting` and `typer-both`. The other person is
      # dana-mbp, made from `App.scenario_person_key`.
      def run_person_pin(state : String) : Nil
        key = App.scenario_person_key("dana-mbp").raw_public_key
        dana = Burl::Identity::Root.new(Burl::Identity.fingerprint(key), key, "dana-mbp", "")
        case state
        when "show-ended"
          @person_pinned_address = "192.168.1.40"
          @person_pinned_ended = true
          trust_pair_show!
        when "show", "show-request", "show-allowed", "show-both"
          @person_pinned_address = "192.168.1.40"
          trust_pair_show!
          unless state == "show"
            request = Burl::Serve::PairRequests::Request.new("fixture", dana, Bytes.new(64), "192.168.1.61:51234",
              PAIR_FIXTURE_AT, Burl::Serve::PairRequests::Kind::Person)
            request.status = Burl::Serve::PairRequests::Status::Accepted unless state == "show-request"
            request.asker_allowed = state == "show-both"
            @person_pinned_requests = [request]
          end
        when "type", "type-wrong", "type-https"
          trust_pair_type!
          @person_pin_first = true
          @person_code_field.set("418207")
          @person_error = PERSON_WRONG_CODE if state == "type-wrong"
          @person_addr_field.set("https://burl.example.com") if state == "type-https"
        when "typer", "typer-waiting", "typer-both"
          close_trust_choose!
          @person_stage = PersonStage::Typer
          @person_ticket = Burl::Serve::Client::PersonTicket.new("fixture", "fixture", dana)
          @person_level = "verified"
          @person_allowed = state != "typer"
          @person_status = state == "typer-both" ? "accepted" : "waiting"
        else
          raise "no person pin #{state.inspect}"
        end
      end

      # `person-copy-code`, for the real-display case only: P2's live code
      # onto this display's clipboard, where the case reads what a person
      # would read off the screen. A step and not an action, as
      # `person-pairing-on` is, so no person can arm it.
      def person_copy_code! : Nil
        code = person_show_host.try(&.person_code) || return
        Raylib.set_clipboard_text(code)
      end

      # What a rule reads while a pairing box is open. The two rows of
      # words are the other side's then this machine's, so a case can
      # assert that both screens show the same two rows, sides swapped.
      private def manifest_person(j : JSON::Builder) : Nil
        j.field "person_stage", @person_stage.to_s.downcase
        card = @person_stage.show? ? @person_drawn_card : nil
        j.field "person_card", card.try(&.root.name) || ""
        j.field "person_card_level", @person_card_level
        j.field "person_level", @person_level
        j.field "person_card_allowed", (card.try(&.status.accepted?) || false).to_s
        j.field "person_card_both", (card.try(&.asker_allowed?) || false).to_s
        j.field "person_error", @person_error || @person_card_error || ""
        j.field "person_rows_detail", @person_drawn_rows_detail
        j.field "person_web_server", @person_stage.type? ? @person_server_drawn : ""
        j.field "person_status", @person_allowed ? @person_status : ""
        theirs = @person_stage.show? ? card.try(&.root.fingerprint) : @person_ticket.try(&.home.fingerprint)
        j.field "person_words_theirs", theirs.try { |fp| link_words(fp) } || ""
        j.field "person_words_mine", link_home.try { |home| link_words(home.fingerprint) } || ""
      end
    end
  end
end
