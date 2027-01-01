require "raylib-cr/raygui"
require "burl-backend/burl/identity_words"
require "./app"
require "./footer"
require "./trust_words"

module Burl
  module UI
    # The drawing half of adding a person by pairing (PAIR-PERSON): P2 the
    # side that shows a code, P3 the side that types it, P4 the typing side
    # comparing words. Drawn inside `#draw_trust_overlay`'s box. The verbs
    # are `app_person_pair.cr`.
    @[Part("identity")]
    class App
      PERSON_CODE_SIZE = 34
      PERSON_CARD_BG   = Raylib::Color.new(r: 0xff, g: 0xf4, b: 0xdc, a: 0xff)
      PERSON_CARD_LINE = Raylib::Color.new(r: 0xc9, g: 0xa2, b: 0x4a, a: 0xff)
      PERSON_ROW_H     =  44
      PERSON_LIST_ROWS =   3
      PERSON_FIELD_W   = 120
      PERSON_CHIP_H    =  18
      # P3: from its top to its list, and from its list to the code.
      PERSON_LIST_TOP      = 50
      PERSON_LIST_GAP      = 14
      PERSON_BOX_TOP_LEAST =  8

      # What a press hits, from the last frame: P3's rows, its two fields,
      # and the two levels of P2's card or P4.
      @person_row_rects = [] of Tuple(Int32, Int32, Int32, Int32)
      @person_field_rects = [] of Tuple(Int32, Int32, Int32, Int32)
      @person_level_rects : Tuple(Tuple(Int32, Int32, Int32, Int32), Tuple(Int32, Int32, Int32, Int32))? = nil
      # The card a press on Allow or Reject began over, so a card that
      # changed under the pointer before the release takes no answer (as
      # Serve's pair box does, burl-support2's Low on 46cc5394).
      @person_pressed : String? = nil
      # The card the last frame drew, for the manifest: a quit stops Serve
      # before the manifest is written, and its requests go with it.
      @person_drawn_card : Burl::Serve::PairRequests::Request? = nil
      # The second line of each row the last frame listed, for the
      # manifest: the listing is closed before the manifest is written.
      @person_drawn_rows_detail = ""

      # How tall each box is, as its frame draws it (P2 600, P3 and P4 440),
      # and P3 with room for what an https:// address adds.
      def person_box_tall : Int32
        return 600 if @person_stage.show?
        @person_stage.type? && person_server_warning ? 500 : 440
      end

      # How far inside the dialog the box starts. P3 with a warning takes
      # more of a small window's dialog than the others do, so that the whole
      # warning and Pair are in it.
      def person_box_top(dialog_h : Int32, text_w : Int32) : Int32
        return TRUST_BOX_TOP unless @person_stage.type? && person_server_warning
        spare = dialog_h - person_type_tall(person_server_lines(text_w).size)
        (spare // 2).clamp(PERSON_BOX_TOP_LEAST, TRUST_BOX_TOP)
      end

      # P3's height without its title and its list: the code, the address,
      # the warning's `lines` and the buttons.
      private def person_type_tall(lines : Int32) : Int32
        12 + 50 + IDENTITY_FIELD_H + 8 + lines * 18 + 16 + TRUST_BTN_H + 8
      end

      # How many rows of the list P3 draws in a box `box_h` tall: all of them
      # but where a warning needs their room. 0 is no list and no title.
      private def person_type_rows(box_h : Int32, lines : Int32) : Int32
        return PERSON_LIST_ROWS if lines == 0
        spare = box_h - person_type_tall(lines) - PERSON_LIST_TOP - PERSON_LIST_GAP
        (spare // PERSON_ROW_H).clamp(0, PERSON_LIST_ROWS)
      end

      private def person_server_lines(text_w : Int32) : Array(String)
        warning = person_server_warning || return [] of String
        web_server_lines(warning, @person_addr_field.text.strip, text_w, TRUST_SMALL_SIZE)
      end

      # The warning as P3 last drew it, for the manifest.
      @person_server_drawn = ""

      private def draw_person_box(left : Int32, row : Int32, text_w : Int32, box_h : Int32) : Nil
        case @person_stage
        when .show?  then draw_person_show(left, row, text_w)
        when .type?  then draw_person_type(left, row, text_w, box_h)
        when .typer? then draw_person_typer(left, row, text_w)
        end
      end

      # A press inside P2 to P4, for `#update_identity`: true when it took
      # the press.
      def person_press!(mx : Int32, my : Int32) : Bool
        if i = @person_row_rects.index { |r| identity_hit?(r, mx, my) }
          person_pick_row!(i)
          return true
        end
        if i = @person_field_rects.index { |r| identity_hit?(r, mx, my) }
          person_focus_addr!(i == 1)
          return true
        end
        if rects = @person_level_rects
          [{rects[0], "trusted"}, {rects[1], "verified"}].each do |(rect, level)|
            next unless identity_hit?(rect, mx, my)
            @person_stage.show? ? person_card_pick!(level) : person_pick_level!(level)
            return true
          end
        end
        false
      end

      # ------------------------------------------------ P2

      # trust-p2-show-code: the code, what it admits, and the request's
      # card when one comes.
      private def draw_person_show(left : Int32, row : Int32, text_w : Int32) : Nil
        @person_row_rects.clear
        @person_field_rects.clear
        @person_level_rects = nil
        home = link_home
        me = home.try(&.name) || "this machine"
        draw_text("Show a code", left, row, LINK_WORDS_SIZE + 1, Palette.text, Fonts::Face::Bold)
        if person_code_ended?
          row = draw_person_code_ended(left, row + 28, text_w)
        else
          row = trust_lines("On their burl: Add a person > Type their code, pick #{me}, and type:", left, row + 28, text_w)
          code, seconds = person_code_shown
          code_w = measure_text(code, PERSON_CODE_SIZE, Fonts::Face::Bold)
          draw_text(code, left + (text_w - code_w) // 2, row + 4, PERSON_CODE_SIZE, Palette.text, Fonts::Face::Bold)
          record_region("panel.identity.pair_code", left + (text_w - code_w) // 2, row + 4, code_w, PERSON_CODE_SIZE)
          row += PERSON_CODE_SIZE + 14
          if error = @person_listen_error
            row = trust_lines(error, left, row, text_w, color: TRACING_ERROR)
          else
            where = person_show_address.try { |a| "#{me} on #{a} . " } || ""
            draw_text("#{where}new code in #{seconds} s", left, row, TRUST_SMALL_SIZE - 1, Palette.muted)
            row = trust_lines("This code only adds a person. #{person_shows_line}", left, row + 18, text_w,
              TRUST_SMALL_SIZE - 1, Palette.muted) + 8
          end
        end
        @person_drawn_card = request = person_card
        if request
          # 4 px up from the space a showing code leaves under its sentence, so
          # the card and the Close under it end inside the box.
          row = draw_person_card(request, left - 4, row - 4, text_w + 8)
        end
        @actions["identity-person-close"].call if trust_button("Close", left, row + 10)
      end

      # The Serve panel's words for the same 5 minutes; a scenario pins them
      # at the start of a showing.
      private def person_shows_line : String
        seconds = CLOCK_OVERRIDE || @person_pinned_address ? nil : person_show_host.try(&.person_shows_seconds_left)
        serve_shows_line(seconds || Burl::Serve::Gate::SHOW_FOR.total_seconds.to_i)
      end

      PERSON_NONE_SHOWING = "No code showing."
      PERSON_CODE_ENDED   = "The last one ended after 5 minutes. A code only adds a person."

      private def person_code_ended? : Bool
        return @person_pinned_ended if CLOCK_OVERRIDE || @person_pinned_address
        return false unless host = person_show_host
        host.person_pairing? && host.person_code.nil?
      end

      private def draw_person_code_ended(left : Int32, row : Int32, text_w : Int32) : Int32
        person_show_host.try(&.show_person_code!) if trust_button("Show a code", left, row)
        draw_text(PERSON_NONE_SHOWING, left + TRUST_BTN_W + 12, row + 6, TRUST_TEXT_SIZE, Palette.text)
        record_region("panel.identity.pair_no_code", left, row, text_w, TRUST_BTN_H)
        trust_lines(PERSON_CODE_ENDED, left, row + TRUST_BTN_H + 10, text_w, TRUST_SMALL_SIZE, Palette.muted) + 8
      end

      # The code as P2 draws it, "418 207", and the seconds until it changes.
      # Under `BURL_UI_CLOCK` the Serve panel's placeholder, for its reason
      # (`#serve_code_line`): the code is its serve session's secret.
      private def person_code_shown : {String, Int32}
        digits, seconds =
          if CLOCK_OVERRIDE || @person_pinned_address
            {SERVE_PLACEHOLDER_DIGITS, SERVE_PLACEHOLDER_SECONDS}
          elsif (host = person_show_host) && (code = host.person_code)
            {code, host.person_seconds_remaining || 0}
          else
            {"", 0}
          end
        {digits.size == 6 ? "#{digits[0, 3]} #{digits[3, 3]}" : digits, seconds}
      end

      # P2's request card: pair-host-request's, worded for a person, with a
      # level and the line saying whether the other side has allowed.
      private def draw_person_card(request : Burl::Serve::PairRequests::Request, left : Int32, row : Int32,
                                   text_w : Int32) : Int32
        top = row
        x, w = left + 12, text_w - 24
        name = Burl::Identity::Link.display_name(request.root.name)
        home = link_home
        me = Burl::Identity::Link.display_name(home.try(&.name) || "this machine")
        box_h = 330 + (@person_card_error ? 18 : 0)
        Raylib.draw_rectangle(left, row, text_w, box_h, PERSON_CARD_BG)
        draw_thin_outline(left, row, text_w, box_h, PERSON_CARD_LINE)
        record_region("panel.identity.pair_card", left, row, text_w, box_h)
        row += 12
        draw_text(Footer.truncate("#{name} asks to add you as a person", w) { |s| measure_text(s, TRUST_TEXT_SIZE + 1, Fonts::Face::Bold) },
          x, row, TRUST_TEXT_SIZE + 1, Palette.text, Fonts::Face::Bold)
        from = request.address.split(':').first? || request.address
        draw_text("It typed the code at #{request.asked.to_local.to_s("%H:%M")}, from #{from}.", x, row + 22,
          TRUST_SMALL_SIZE, Palette.muted)
        row = draw_person_words(x, row + 42, w, name.upcase, request.root.fingerprint, "THIS MACHINE (#{me})",
          home.try(&.fingerprint))
        draw_text("Allow only if #{name} shows the same two rows.", x, row + 8, TRUST_SMALL_SIZE, Palette.text)
        row = draw_person_levels(x, row + 30, w, @person_card_level)
        row = trust_lines(person_card_record_line(me, name),
          x, row + 2, w, TRUST_SMALL_SIZE - 1, Palette.muted)
        allowed = request.status.accepted?
        Raygui.lock if allowed
        record_region("panel.identity.pair_allow", x, row + 6, TRUST_BTN_W, TRUST_BTN_H)
        allow = trust_button("Allow", x, row + 6)
        reject = trust_button("Reject", x + TRUST_BTN_W + 10, row + 6)
        Raygui.unlock if allowed
        person_card_release!(request.id, allow, reject, x, row + 6)
        row += 6 + TRUST_BTN_H + 10
        if error = @person_card_error
          row = trust_lines(error, x, row, w, TRUST_SMALL_SIZE, TRACING_ERROR)
        elsif allowed
          line = request.asker_allowed? ? TrustWords.both_allowed(name) : "Allowed. Waiting for #{name} to allow too."
          draw_text(line, x, row, TRUST_SMALL_SIZE, LINK_GREEN)
          record_region("panel.identity.pair_status", x, row, w, IDENTITY_LINE_H)
        end
        top + box_h
      end

      # The line under the request card's levels (P2), and under the typer's
      # (P4), each at the level its own card holds (plan 2542, WORDS).
      private def person_card_record_line(signer : String, name : String) : String
        TrustWords.record_line(@person_card_level, signer, name, File.basename(@db.path), allow: true)
      end

      private def person_typer_record_line(signer : String, name : String) : String
        TrustWords.record_line(@person_level, signer, name, File.basename(@db.path), allow: true)
      end

      # Allow and Reject act only when the press began over this same card.
      private def person_card_release!(id : String, allow : Bool, reject : Bool, x : Int32, y : Int32) : Nil
        if Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
          my = Raylib.get_mouse_y
          @person_pressed = id if my >= y && my < y + TRUST_BTN_H && Raylib.get_mouse_x >= x
        end
        return unless allow || reject
        pressed, @person_pressed = @person_pressed, nil
        return unless pressed == id
        allow ? person_card_allow! : person_card_reject!
      end

      # The two rows of five words, theirs then this machine's (as P2 and
      # P4 draw them, sides swapped).
      private def draw_person_words(x : Int32, row : Int32, w : Int32, their_label : String, theirs : String,
                                    my_label : String, mine : String?) : Int32
        rows = [{their_label, link_words(theirs)}]
        rows << {my_label, link_words(mine)} if mine
        h = rows.size * 44 + 4
        Raylib.draw_rectangle(x, row, w, h, PERSON_CARD_BG)
        draw_thin_outline(x, row, w, h, Palette.muted)
        record_region("panel.identity.pair_words", x, row, w, h)
        y = row + 6
        rows.each_with_index do |(label, words), i|
          Raylib.draw_rectangle(x + 10, y - 3, w - 20, 1, Palette.muted) if i > 0
          draw_text(label, x + 10, y, TRUST_SMALL_SIZE - 1, Palette.muted, Fonts::Face::Bold)
          draw_text(words, x + 10, y + 18, TRUST_TEXT_SIZE + 1, Palette.text, Fonts::Face::Bold)
          y += 44
        end
        row + h
      end

      # The two levels, as P2 and P4 draw them: a radio, its name, and one
      # line beside it.
      private def draw_person_levels(x : Int32, row : Int32, w : Int32, level : String) : Int32
        shaders = TrustedShaders.on? ? "; their shaders run" : ""
        trusted = draw_identity_radio(x, row, w, level == "trusted", "Trusted", "")
        draw_text("their guidance edits count#{shaders}", x + 90, row + 2, TRUST_SMALL_SIZE - 1, Palette.muted)
        verified = draw_identity_radio(x, row + 24, w, level == "verified", "Verified", "")
        draw_text("their writes show as theirs; nothing more", x + 90, row + 26, TRUST_SMALL_SIZE - 1, Palette.muted)
        @person_level_rects = {trusted, verified}
        {trusted, verified}.each { |r| record_region("panel.identity.pair_level", r[0], r[1], r[2], r[3]) }
        row + 54
      end

      # ------------------------------------------------ P3

      # trust-p3-type-code: the burls on this network, the code, an address
      # for one the list does not show, Pair, and the refusal in red.
      private def draw_person_type(left : Int32, row : Int32, text_w : Int32, box_h : Int32) : Nil
        @person_row_rects.clear
        @person_field_rects.clear
        @person_level_rects = nil
        @person_drawn_rows_detail = ""
        warned = person_server_lines(text_w)
        @person_server_drawn = warned.join(' ')
        rows_shown = person_type_rows(box_h, warned.size)
        row = draw_person_list(left, row, text_w, rows_shown) if rows_shown > 0
        draw_text("Code it is showing", left, row, TRUST_SMALL_SIZE, Palette.muted)
        draw_person_field(@person_code_field, left, row + 16, PERSON_FIELD_W, !@person_focus_addr, "panel.identity.pair_code_field")
        row += 50
        draw_text("Or type an address:", left, row + 4, TRUST_SMALL_SIZE - 1, Palette.muted)
        addr_x = left + 118
        draw_person_field(@person_addr_field, addr_x, row, text_w - 118, @person_focus_addr, "panel.identity.pair_addr_field")
        row += IDENTITY_FIELD_H
        unless warned.empty?
          top = row += 8
          warned.each do |line|
            draw_text(line, left, row, TRUST_SMALL_SIZE, SERVE_WARNING)
            row += 18
          end
          record_region("panel.identity.pair_web_server", left, top, text_w, row - top)
        end
        row += 16
        record_region("panel.identity.pair_go", left, row, TRUST_BTN_W, TRUST_BTN_H)
        @actions["identity-person-pair"].call if trust_button("Pair", left, row)
        @actions["identity-trust-cancel"].call if trust_button("Cancel", left + TRUST_BTN_W + 10, row)
        if error = @person_error
          trust_lines(error, left, row + TRUST_BTN_H + 18, text_w, TRUST_SMALL_SIZE, TRACING_ERROR)
        end
      end

      # P3's title and the burls on this network, `shown` rows of them.
      # Answers where the code goes.
      private def draw_person_list(left : Int32, row : Int32, text_w : Int32, shown : Int32) : Int32
        draw_text("Type their code", left, row, LINK_WORDS_SIZE + 1, Palette.text, Fonts::Face::Bold)
        draw_text("On this network", left, row + 30, TRUST_TEXT_SIZE, Palette.muted, Fonts::Face::Bold)
        row += PERSON_LIST_TOP
        list_h = shown * PERSON_ROW_H
        Raylib.draw_rectangle(left, row, text_w, list_h, Palette.background)
        draw_thin_outline(left, row, text_w, list_h, Palette.muted)
        rows = person_rows
        @person_drawn_rows_detail = rows.first(shown).map { |found| person_row_detail(found) }.join(" | ")
        if rows.empty?
          draw_text("Looking for burls on this network...", left + 10, row + 14, TRUST_SMALL_SIZE, Palette.muted)
        end
        rows.first(shown).each_with_index do |found, i|
          top = row + i * PERSON_ROW_H
          @person_row_rects << {left, top, text_w, PERSON_ROW_H}
          Raylib.draw_rectangle(left + 1, top + 1, text_w - 2, PERSON_ROW_H - 2, DISC_SELECTED) if i == person_pick_index
          name = found.suffix ? "#{found.host} (#{found.suffix})" : found.host
          ink = found.pairing? ? Palette.text : Palette.muted
          draw_text(name, left + 10, top + 6, TRUST_TEXT_SIZE + 1, ink)
          draw_text(person_row_detail(found), left + 10, top + 25, TRUST_SMALL_SIZE - 1, Palette.muted)
          right = left + text_w - 10
          if found.pairing?
            right = draw_person_chip("code on", right, top + 8, PEOPLE_BLUE, PEOPLE_BLUE_BG)
          end
          draw_person_chip("LAN", right, top + 8, Palette.muted, Palette.background) if found.sources.lan?
          record_region("panel.identity.pair_row", left, top, text_w, PERSON_ROW_H)
        end
        row + list_h + PERSON_LIST_GAP
      end

      # A row's second line: its address, and where it moved from, as the
      # Serve list says it (REVIEW 2582).
      private def person_row_detail(found : Burl::Discovery::Listing::Row) : String
        base = "#{found.address}:#{found.port}"
        (from = found.moved_from) ? "#{base} · moved from #{from}" : base
      end

      # A chip ending at `right`; the left edge it took, for the next.
      private def draw_person_chip(label : String, right : Int32, row : Int32, fg : Raylib::Color,
                                   bg : Raylib::Color) : Int32
        w = measure_text(label, TRUST_SMALL_SIZE - 1) + 14
        x = right - w
        Raylib.draw_rectangle(x, row, w, PERSON_CHIP_H, bg)
        draw_thin_outline(x, row, w, PERSON_CHIP_H, fg)
        draw_text(label, x + 7, row + 3, TRUST_SMALL_SIZE - 1, fg)
        x - 8
      end

      private def draw_person_field(field : RaylibWidgets::LineEdit, x : Int32, row : Int32, w : Int32, focused : Bool,
                                    region : String) : Nil
        Raylib.draw_rectangle(x, row, w, IDENTITY_FIELD_H, RENAME_FIELD_BG)
        draw_thin_outline(x, row, w, IDENTITY_FIELD_H, focused ? Palette.text : Palette.muted)
        record_region(region, x, row, w, IDENTITY_FIELD_H)
        text_y = row + (IDENTITY_FIELD_H - TRUST_TEXT_SIZE) // 2
        if focused
          draw_line_edit(field, x + 6, text_y, TRUST_TEXT_SIZE + 1, width: w - 12)
        else
          draw_text(Footer.truncate(field.text, w - 12) { |s| measure_text(s, TRUST_TEXT_SIZE + 1) }, x + 6, text_y,
            TRUST_TEXT_SIZE + 1, Chrome.ink)
        end
        @person_field_rects << {x, row, w, IDENTITY_FIELD_H}
      end

      # ------------------------------------------------ P4

      # trust-p4-typer-allow: the same two rows, sides swapped, a level,
      # Allow, and the other side's answer.
      private def draw_person_typer(left : Int32, row : Int32, text_w : Int32) : Nil
        @person_row_rects.clear
        @person_field_rects.clear
        ticket = person_ticket || return
        other = ticket.home
        name = Burl::Identity::Link.display_name(other.name)
        home = link_home
        me = Burl::Identity::Link.display_name(home.try(&.name) || "this machine")
        title = "Pairing with #{name} (#{short_fingerprint(other.fingerprint)})"
        draw_text(Footer.truncate(title, text_w) { |s| measure_text(s, LINK_WORDS_SIZE, Fonts::Face::Bold) },
          left, row, LINK_WORDS_SIZE, Palette.text, Fonts::Face::Bold)
        row = draw_person_words(left, row + 24, text_w, name.upcase, other.fingerprint, "THIS MACHINE (#{me})",
          home.try(&.fingerprint))
        draw_text("Allow only if #{name} shows the same two rows.", left, row + 10, TRUST_SMALL_SIZE, Palette.text)
        row = draw_person_levels(left, row + 34, text_w, @person_level)
        row = trust_lines(person_typer_record_line(me, name),
          left, row + 4, text_w, TRUST_SMALL_SIZE - 1, Palette.muted)
        allowed = person_allowed?
        Raygui.lock if allowed
        record_region("panel.identity.pair_allow", left, row + 6, TRUST_BTN_W, TRUST_BTN_H)
        @actions["identity-person-allow"].call if trust_button("Allow", left, row + 6)
        Raygui.unlock if allowed
        # Cancel withdraws the request until this side allows; after, the
        # record stands, and the button only closes the box.
        @actions["identity-trust-cancel"].call if trust_button(allowed ? "Close" : "Cancel", left + TRUST_BTN_W + 10, row + 6)
        row += 6 + TRUST_BTN_H + 16
        if error = @person_error
          trust_lines(error, left, row, text_w, TRUST_SMALL_SIZE, TRACING_ERROR)
          return
        end
        line, ink =
          case person_status
          when "refused" then {"#{name} rejected it.", TRACING_ERROR}
          when "expired" then {"The request expired. Your record stands.", Palette.muted}
          when "accepted"
            allowed ? {TrustWords.both_allowed(name), LINK_GREEN} : {"", Palette.muted}
          else
            allowed ? {"Waiting for #{name} to allow this on its screen.", Palette.muted} : {"", Palette.muted}
          end
        return if line.empty?
        draw_text(line, left, row, TRUST_SMALL_SIZE, ink)
        record_region("panel.identity.pair_status", left, row, text_w, IDENTITY_LINE_H)
      end
    end
  end
end
