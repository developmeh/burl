require "raylib-cr/raygui"
require "./app"
require "./app_paired_computer"
require "./footer"

module Burl
  module UI
    # Pair asks for one of home's words before its request is sent; the code
    # has gone by then, to `/host` and `/pair` (plan 2583, PF9; REVIEW 2558
    # item 4, B: "type one of home's five words, read off
    # home's screen; burl picks which"). Frames f3-desk-asker-check-typed-word
    # and f3-desk-asker-words-differ. Kept beside `app_pair.cr`, which meets
    # home (`#pair_start!`) and sends once the word matches (`#pair_check!`),
    # so that file stays under the 500-line shape limit.
    #
    # Every ivar here is written only here; `app_pair.cr` reaches them
    # through the methods below.
    @[Part("window")]
    class App
      PAIR_WORD_W  = 200
      PAIR_STOPPED = "Pairing stopped. Only the code was sent."
      # A stop before the code went out.
      PAIR_UNSENT     = "Pairing stopped. Nothing was sent."
      PAIR_CHECK_NOTE = "Only the code is sent before the word matches."
      # The pair poll's answer when home accepted and its statement did not
      # check (`#spawn_pair_poll`), which no home sends.
      PAIR_NOT_KEPT = "not-kept"
      # Which of home's five words is asked for, by `PairHome#position`.
      PAIR_ORDINALS = {"first", "second", "third", "fourth", "fifth"}

      # The home Pair met, until a word of its is typed (`#pair_check!`).
      getter pair_checking : Burl::Serve::Client::PairHome? = nil
      # Where that word is typed.
      @pair_word_field = RaylibWidgets::LineEdit.new
      # How a check ended with no request kept: a red heading, and under it
      # what to check, when there is something.
      @pair_stop : {String, String?}? = nil
      # The prompt as the last frame drew it, for the manifest.
      @pair_check_prompt : String? = nil
      # `pair-pin-word:<n>`, a script step for the real-display case only:
      # every check asks for word n (0 to 4) in place of one picked at
      # random, so the case can type it without reading the screen.
      @pair_word_pin : Int32? = nil

      private def pair_pin_word!(position : Int32) : Nil
        raise "pair-pin-word:#{position} is not 0 to 4" unless (0...Burl::Identity::Words::COUNT).includes?(position)
        @pair_word_pin = position
      end

      # The manifest's `pair_check`: which of home's words is asked for (0
      # to 4) and the prompt as drawn; nil while no word is asked for.
      def pair_check_manifest : NamedTuple(position: Int32, prompt: String?)?
        home = @pair_checking || return nil
        {position: home.position, prompt: @pair_check_prompt}
      end

      # Continue under the word field: does nothing until a word is typed.
      def pair_continue! : Nil
        typed = @pair_word_field.text
        pair_check!(typed) unless typed.strip.empty?
      end

      # The word field while home's word is asked for: it has the keyboard
      # in Serve.
      def pair_word_field : RaylibWidgets::LineEdit?
        @pair_checking ? @pair_word_field : nil
      end

      # Whether Pair reads Cancel: while home's word is asked for, and while
      # this machine waits for Allow.
      def pair_cancellable? : Bool
        @pair_stage == "waiting" || !@pair_checking.nil?
      end

      def pair_stopped? : Bool
        !@pair_stop.nil?
      end

      # The word field takes the keyboard, and the address and code fields
      # draw with no caret until the check ends.
      private def pair_begin_check!(home : Burl::Serve::Client::PairHome) : Nil
        @pair_word_pin.try { |position| home = home.asking(position) }
        @pair_checking = home
        @pair_word_field.set("")
        pull_focus_word!
      end

      private def pair_end_check! : Nil
        was = @pair_checking
        @pair_checking = nil
        @pair_word_field.set("")
        pull_focus_code! if was
      end

      private def pair_clear_stop! : Nil
        @pair_stop = nil
      end

      # The host key home answered with at `#pair_start!`, kept here and
      # unpinned until a word of home's matches (REVIEW 2611 N1). It stays
      # until the next `#pair_start!` meets home again, so a pin made twice
      # for one meeting is compared with the first.
      @pair_host_fingerprint : String? = nil

      # The public half of that host key, as `/host` proved it, which home's
      # statement is checked against (plan 2622, HK2). Kept and cleared with
      # `@pair_host_fingerprint`.
      @pair_host_public_key : Bytes? = nil

      # Meets home for Pair: compares it with a host key already pinned and
      # reads its root. A home that offers no new key stops here, before its
      # root is asked for, pinned or not (plan 2622, HK6a). A home with no
      # words to check is pinned here and stops the pair, as before; any
      # other is pinned by `#pair_pin_host!`.
      private def pair_meet_home!(url : String, code : String) : Burl::Serve::Client::PairHome
        identity, _ = Burl::Serve::Client.authenticate(url, code, expect: disc_pull_fingerprint, pin: false)
        Burl::Serve::Client.require_offered_key!(url, identity)
        @pair_host_fingerprint = identity.fingerprint
        @pair_host_public_key = identity.public_key
        home = Burl::Serve::Client.pair_home(url, code, met: identity)
        if home.checks?
          Burl::Serve::Client.require_signed_key!(home)
          return home
        end
        pair_pin_host!(url)
        # An older home shows no words to check, so nothing is sent to it.
        raise Burl::Serve::Client::Error.new(Burl::Serve::Host::PAIR_HEADLESS)
      end

      # Pins the host key `#pair_meet_home!` met, once a word of home's has
      # matched and before anything is signed or sent. For a `home` that
      # sent a statement, only once it names that key (plan 2622, HK2).
      private def pair_pin_host!(url : String, home : Burl::Serve::Client::PairHome? = nil) : Nil
        fingerprint = @pair_host_fingerprint || raise Burl::Serve::Client::Error.new("Press Pair to start again.")
        home.try { |met| Burl::Serve::Client.check_statement!(met, @pair_host_public_key) }
        Burl::Serve::Client.pin_met!(url, fingerprint)
      end

      # Keeps the new key of the home that accepted, under its root, once
      # the accepted poll carried that root's statement for it
      # (`KnownHostKeys.meet!`). A line that already holds another key is
      # left for the next Pull to meet.
      private def pair_keep_new_key!(ticket : Burl::Serve::Client::PairTicket, answer : Burl::Serve::Client::PairAnswer) : Nil
        url = @pair_url || return
        fingerprint = @pair_host_fingerprint || return
        key = ticket.host_public_key || return
        met = Burl::Serve::Client::Identity.new(Bytes.empty, fingerprint, ticket.home.name, ticket.notebook, key,
          answer.statement || ticket.statement)
        Burl::Serve::KnownHostKeys.meet!(url, met, ticket.home)
      rescue Burl::Serve::KnownHosts::Mismatch
        # The line keeps the key it holds.
        nil
      end

      # The word typed was not home's. The code is cleared, because the next
      # try needs the one home shows now.
      private def pair_stop_words_differ!(home_name : String) : Nil
        name = Burl::Identity::Link.display_name(home_name)
        @pair_stop = {PAIR_STOPPED, "The words at this address are not #{name}'s. Check the address on #{name}'s screen, then type its code again."}
        @pull_code_field.set("")
      end

      # Home approved, but the statement in its answer does not check (plan
      # 2622, HK6b, frame F4). This machine's half stays, so home reads as
      # pending here; home's half is not written. The code is cleared.
      private def pair_stop_not_kept!(home_name : String) : Nil
        @pair_stop = {Burl::Serve::Client::POLL_REFUSED_HEADING, Burl::Serve::Client.poll_refused(home_name)}
        @pull_code_field.set("")
      end

      # Another machine asked with this code first. The request went and was
      # refused, so the line names the code alone and never says "Nothing was
      # sent" (security-coordinator, 2026-12-13).
      # Home's statement did not name the host key that answered. The code is
      # cleared, as for a word that did not match.
      private def pair_stop_not_signed!(home_name : String) : Nil
        @pair_stop = {Burl::Serve::Client.statement_refused(home_name), nil}
        @pull_code_field.set("")
      end

      # The computer at this address offers no new key: it has not updated,
      # and nothing was pinned or asked (plan 2622, HK6a, frame F2). It was
      # sent nothing, except at an `https://` address, where only the answer
      # to the code shows it. The code is cleared, as for a word that did
      # not match.
      private def pair_stop_older!(computer : String, url : String) : Nil
        @pair_stop = {Burl::Serve::Client.https?(url) ? PAIR_STOPPED : PAIR_UNSENT, Burl::Serve::Client::OlderHome.new(computer, Burl::Serve::Client::PAIR_NEEDS_UPDATE).message || ""}
        @pull_code_field.set("")
      end

      # The home at this address has not signed its key: its word was not
      # asked for, and nothing was pinned or signed (plan 2622, CH6).
      private def pair_stop_unsigned!(ex : Burl::Serve::Client::HomeNotSigned) : Nil
        @pair_stop = {PAIR_STOPPED, ex.message || ""}
        @pull_code_field.set("")
      end

      private def pair_stop_code_used!(home_name : String) : Nil
        @pair_stop = {"That code is used up. Type the one #{Burl::Identity::Link.display_name(home_name)} shows now.", nil}
        @pull_code_field.set("")
      end

      # f3-desk-asker-check-typed-word: who answered, which of its words to
      # type, the field and Continue, and that no request is sent before the
      # word matches. Continue is gray until a word is typed. Answers the
      # row under it.
      private def draw_pair_check(home : Burl::Serve::Client::PairHome, left : Int32, row : Int32,
                                  text_w : Int32) : Int32
        name = Burl::Identity::Link.display_name(home.name)
        draw_text("Check #{name}'s words", left, row, MENU_FONT_SIZE, Palette.text, Fonts::Face::Bold)
        row += PAIR_LINE_H + 2
        row = draw_pair_wrapped("#{name} (#{short_fingerprint(home.fingerprint)}) answered at this address.",
          left, row, text_w, Palette.muted) + 2
        ordinal = PAIR_ORDINALS[home.position]? || PAIR_ORDINALS.first
        prompt = "Type the #{ordinal} word #{name} shows beside its code:"
        @pair_check_prompt = prompt
        row = draw_pair_wrapped(prompt, left, row, text_w, Palette.text)
        field_h = PAIR_LINE_H + 6
        Raylib.draw_rectangle(left, row, PAIR_WORD_W, field_h, RENAME_FIELD_BG)
        draw_thin_outline(left, row, PAIR_WORD_W, field_h, Palette.text)
        draw_boxed_line_edit(@pair_word_field, "panel.serve.pair-word", {left, row, PAIR_WORD_W, field_h},
          left + 4, row + (field_h - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE)
        typed = !@pair_word_field.text.strip.empty?
        button = Raylib::Rectangle.new(x: (left + PAIR_WORD_W + 10).to_f32, y: (row - 1).to_f32,
          width: PAIR_BUTTON_W.to_f32, height: SERVE_BUTTON_H.to_f32)
        record_region("panel.serve.pair-continue", button.x.to_i, button.y.to_i, PAIR_BUTTON_W, SERVE_BUTTON_H)
        Raygui.set_state(Raygui::State::Disabled.value) unless typed
        clicked = Raygui.button(button, "Continue") != 0
        Raygui.set_state(Raygui::State::Normal.value) unless typed
        pair_continue! if clicked && typed
        row += field_h + 14
        draw_text(PAIR_CHECK_NOTE, left, row, MENU_FONT_SIZE, Palette.muted)
        row + PAIR_LINE_H + 4
      end

      # f3-desk-asker-words-differ: the heading in red, then what to check.
      # Answers the row under it.
      private def draw_pair_stop(left : Int32, row : Int32, text_w : Int32) : Int32
        heading, detail = @pair_stop || return row
        record_region("panel.serve.pair-stopped", left, row, text_w, PAIR_LINE_H)
        Footer.wrap(heading, text_w, PULL_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE, Fonts::Face::Bold) }.each do |chunk|
          draw_text(chunk, left, row, MENU_FONT_SIZE, PULL_ERROR, Fonts::Face::Bold)
          row += PAIR_LINE_H
        end
        detail ? draw_pair_wrapped(detail, left, row + 4, text_w, Palette.text) : row + 4
      end

      # What Pull and Send sign with when the code field is empty: this
      # file's root, for the host key this machine pinned at `url`. Nil
      # with identity off, nothing pinned, or only an old key pinned, which
      # no host sends any more, and the check then asks for a code as it
      # always has. Nil too when the root this host's new key
      # is kept under has its key ended in this file: the line loses that
      # root (`KnownHostKeys.drop_root!`) and this host is met by code.
      def pair_signed_credential(url : String) : Burl::Serve::Client::Signed?
        me = link_home || return nil
        host = Burl::Serve::KnownHosts.host_of(url) || return nil
        pinned = Burl::Serve::KnownHosts.fingerprint_for(host) || return nil
        if entry = Burl::Serve::KnownHostKeys.entry_for(host)
          return nil if entry.ended
          if (root = entry.root) && Burl::Identity::Link.revoked?(@db.db, root)
            Burl::Serve::KnownHostKeys.drop_root!(root)
            return nil
          end
        elsif !pinned.starts_with?(Burl::Serve::HostKeyPair::FINGERPRINT_PREFIX)
          return nil # rule:oldpinasks
        end
        Burl::Serve::Client::Signed.new(identity_store.signer(me), pinned)
      end

      # The roots Pull and Send trust the host at `url` under, with `code`
      # (`KnownHostKeys.meet!`). A key line with a root: that root alone,
      # as this file records it, so the host moves to another new key only
      # on its statement; none when its key is ended here. For this
      # machine's signature that root counts only while this file is
      # linked with it. Otherwise it is every machine this file is linked
      # with, both halves, whose key is not ended: a home paired before its
      # new key was kept has no line yet, and keeps one only on a statement
      # by one of them. So does one whose line another notebook's owner
      # vouches for. A person this file trusts is not linked, so is never
      # among them. A typed code trusts no root where no line has one.
      def pair_line_roots(url : String, code : Burl::Serve::Client::Credential) : Array(Burl::Identity::Root)
        none = [] of Burl::Identity::Root
        host = Burl::Serve::KnownHosts.host_of(url) || return none
        kept = Burl::Serve::KnownHostKeys.entry_for(host).try(&.root)
        unless code.is_a?(Burl::Serve::Client::Signed)
          return none if kept.nil? || Burl::Identity::Link.revoked?(@db.db, kept)
          return Burl::Identity.root_held(@db.db, kept).try { |root| [root] } || none
        end
        me = link_home || return none
        linked = Burl::Identity::Link.machines(@db.db, me.fingerprint).select(&.state.linked?).compact_map do |machine|
          Burl::Identity.root_held(@db.db, machine.fingerprint)
        end
        line = linked.select { |root| root.fingerprint == kept }
        line.empty? ? linked : line
      end
    end
  end
end
