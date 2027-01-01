require "raylib-cr/raygui"
require "burl-backend/burl/identity_trust"
require "burl-backend/burl/identity_words"
require "./app"
require "./footer"
require "./person_pairing"
require "./trust_words"
require "./trusted_shaders"

module Burl
  module UI
    # The drawing half of Other people (TRUST-DIALOG): the section under the
    # linked machines (trust-t1-identity-people marks 3 to 6), Copy key
    # (mark 1), each alias's box (mark 2), and the three boxes over the
    # dialog: P1's chooser, T2's Add a person's key and T3's confirmation.
    # The verbs are `app_identity_people.cr`.
    @[Part("identity")]
    class App
      PEOPLE_BLUE      = Raylib::Color.new(r: 0x1f, g: 0x5f, b: 0x99, a: 0xff)
      PEOPLE_BLUE_BG   = Raylib::Color.new(r: 0xe3, g: 0xef, b: 0xfa, a: 0xff)
      PEOPLE_ADD_W     = 170
      PEOPLE_COPY_W    =  96
      PEOPLE_TICK_W    = 112
      PEOPLE_CHIP_W    =  62
      TRUST_BOX_TOP    =  40
      TRUST_BOX_INSET  =  20
      TRUST_BOX_PAD    =  16
      TRUST_BTN_H      =  28
      TRUST_BTN_W      = 110
      TRUST_TEXT_SIZE  =  13
      TRUST_SMALL_SIZE =  12

      # What each row means, as T1 words it. The shader half waits for
      # SHADER-TRUST (`TrustedShaders`).
      def people_row_line(level : String) : String
        if level == "trusted"
          TrustedShaders.on? ? "their guidance edits count as accepted; their shaders run" : "their guidance edits count as accepted"
        else
          "their writes show as theirs; nothing more"
        end
      end

      # Whose record sets a person's level (REVIEW 3054): the linked
      # computer by this computer's name for it, or "this machine".
      def people_row_by(person : Burl::Identity::Trust::Person) : String
        person.signer == link_home.try(&.fingerprint) ? "this machine" : person.signer_name
      end

      # A row's line under the name: `by studio-mac: ` and what the level
      # means. A long computer name is cut; the words after it stay whole.
      # A person whose level is not as last seen has `#people_row_mark` on
      # a line of its own above it.
      def people_row_text(person : Burl::Identity::Trust::Person, width : Int32) : String
        Footer.truncate_keeping("by ", people_row_by(person), ": #{people_row_line(person.level)}", width) do |s|
          measure_text(s, LINK_SMALL_SIZE + 1)
        end
      end

      def people_add_label : String
        PersonPairing.on? ? "Add a person..." : "Add a person's key..."
      end

      # T1 marks 3 to 5: the rule, "Other people", and one row per person.
      # Returns the row the buttons go on.
      private def draw_people_section(left : Int32, row : Int32, text_w : Int32, bottom : Int32) : Int32
        right = left + text_w - 10
        draw_hrule(left, row, text_w, LINK_LIST_RULE)
        row += 12
        draw_text("Other people", left, row, LINK_WORDS_SIZE, Palette.text, Fonts::Face::Bold)
        row += 26
        plan = trust_look_plan(trust_look_room(bottom - row + TRUST_LOOK_HEAD))
        drawn = plan.people.compact_map { |person| person.fingerprint if people_row_mark(person) }
        if trust_people.empty?
          draw_text("No one added yet.", left + 10, row, LINK_FONT_SIZE, Palette.muted)
          record_region("panel.identity.people_none", left + 10, row, text_w - 10, IDENTITY_LINE_H)
          row += IDENTITY_LINE_H + 8
        end
        plan.people.each do |person|
          draw_link_name(person.name, left + 10, row)
          draw_text(short_fingerprint(person.fingerprint), left + LINK_FP_X + 10, row + 2, LINK_SMALL_SIZE, Palette.muted)
          trusted = person.level == "trusted"
          fg, bg = trusted ? {LINK_GREEN, LINK_GREEN_BG} : {PEOPLE_BLUE, PEOPLE_BLUE_BG}
          draw_link_chip(person.level, right, row - 2, fg, bg)
          button = Raylib::Rectangle.new(x: (right - PEOPLE_CHIP_W - LINK_REVOKE_GAP - LINK_REVOKE_W).to_f32,
            y: (row - 3).to_f32, width: LINK_REVOKE_W.to_f32, height: LINK_REVOKE_H.to_f32)
          record_region("panel.identity.person_button", button.x.to_i, button.y.to_i, LINK_REVOKE_W, LINK_REVOKE_H)
          if Raygui.button(button, trusted ? "Remove..." : "Trust...") != 0
            trusted ? open_trust_remove!(person.fingerprint) : trust_raise!(person.fingerprint)
          end
          tall = 0
          if mark = people_row_mark(person)
            draw_text(mark, left + 10, row + 20, LINK_SMALL_SIZE + 1, Palette.text)
            tall = TRUST_LOOK_MARK_H
          end
          draw_text(people_row_text(person, text_w - 10), left + 10, row + 20 + tall, LINK_SMALL_SIZE + 1, Palette.muted)
          record_region("panel.identity.person", left, row - 2, text_w, LINK_ROW_H - 4 + tall)
          row += LINK_ROW_H + tall
        end
        row = draw_trust_since_list(plan, drawn, left, row, text_w)
        trust_look_drawn!(drawn)
        row
      end

      # This machine's key is ended, and Other people is not drawn: every
      # change since the last look is a line here, as many as fit, and
      # those are kept as seen. Returns the row under them.
      private def draw_trust_since_ended(left : Int32, row : Int32, text_w : Int32, bottom : Int32) : Int32
        plan = trust_look_plan_ended(bottom - row)
        drawn = [] of String
        row = draw_trust_since_list(plan, drawn, left, row, text_w)
        trust_look_drawn!(drawn)
        row
      end

      # What changed since Identity was last opened and has no row above:
      # a heading and one line each, as many as `plan` has, then how many
      # changes are left for the next opening. Left out when there is
      # none. A line whose change can be read joins `drawn`. Returns the
      # row the buttons go on.
      private def draw_trust_since_list(plan : TrustLookPlan, drawn : Array(String), left : Int32, row : Int32, text_w : Int32) : Int32
        return row if plan.unlisted.empty? && plan.more.zero?
        unless plan.unlisted.empty?
          draw_text("Since you last looked", left + 10, row, LINK_SMALL_SIZE + 1, Palette.text, Fonts::Face::Bold)
          row += IDENTITY_LINE_H
        end
        plan.unlisted.each do |change|
          text, readable = trust_look_line(change, text_w - 20) { |s| measure_text(s, LINK_SMALL_SIZE + 1) }
          drawn << change.subject if readable
          draw_text(text, left + 20, row, LINK_SMALL_SIZE + 1, Palette.muted)
          record_region("panel.identity.since", left + 10, row, text_w - 10, IDENTITY_LINE_H)
          row += IDENTITY_LINE_H
        end
        if plan.more > 0
          draw_text(trust_look_more(plan.more), left + 20, row, LINK_SMALL_SIZE + 1, Palette.muted)
          record_region("panel.identity.since", left + 10, row, text_w - 10, IDENTITY_LINE_H)
          row += IDENTITY_LINE_H
        end
        row + 8
      end

      # T1 mark 6: Add a person's key... beside Link a machine....
      private def draw_people_add_button(left : Int32, row : Int32) : Nil
        add = Raylib::Rectangle.new(x: (left + LINK_OPEN_W + 10).to_f32, y: row.to_f32,
          width: PEOPLE_ADD_W.to_f32, height: LINK_BUTTON_H.to_f32)
        record_region("panel.identity.add_person", add.x.to_i, row, PEOPLE_ADD_W, LINK_BUTTON_H)
        @actions["identity-trust-add"].call if Raygui.button(add, people_add_label) != 0
      end

      # T1 mark 1: Copy key, left of This machine's chip.
      private def draw_copy_key_button(right : Int32, row : Int32) : Nil
        copy = Raylib::Rectangle.new(x: (right - LINK_LINKED_CHIP - LINK_REVOKE_GAP - PEOPLE_COPY_W).to_f32,
          y: (row - 3).to_f32, width: PEOPLE_COPY_W.to_f32, height: LINK_REVOKE_H.to_f32)
        record_region("panel.identity.copy_key", copy.x.to_i, copy.y.to_i, PEOPLE_COPY_W, LINK_REVOKE_H)
        @actions["identity-copy-key"].call if Raygui.button(copy, "Copy key") != 0
      end

      # T1 mark 2: an alias row's box. Ticked, guidance that alias signs
      # counts as accepted here and on your linked machines.
      private def draw_alias_tick(entry : Burl::Identity::Alias::Listed, right : Int32, row : Int32) : Nil
        x = right - PEOPLE_TICK_W
        on = alias_ticked?(entry.fingerprint)
        ticked = on
        box = Raylib::Rectangle.new(x: x.to_f32, y: row.to_f32, width: 12_f32, height: 12_f32)
        Raygui.check_box(box, Pointer(LibC::Char).null, pointerof(ticked))
        toggle_alias_guidance!(entry.fingerprint) if ticked != on
        draw_text("its guidance counts", x + 18, row, LINK_SMALL_SIZE - 1, on ? Palette.text : Palette.muted)
        record_region("panel.identity.alias_tick", x, row, PEOPLE_TICK_W, 14)
      end

      # The box over the dialog that is open, if one is.
      private def draw_trust_overlay(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        Raylib.draw_rectangle(x, y, w, h, Raylib::Color.new(r: 0, g: 0, b: 0, a: 89))
        bx = x + TRUST_BOX_INSET
        # Each box as tall as its frame draws it (T2 470, P1 360, T3 380),
        # and never past the dialog.
        tall = person_open? ? person_box_tall : @trust_add_open ? 470 : @trust_choose_open ? 360 : 380
        bw = w - 2 * TRUST_BOX_INSET
        inset = person_open? ? person_box_top(h, bw - 2 * TRUST_BOX_PAD) : TRUST_BOX_TOP
        by, bh = y + inset, {tall, h - 2 * inset}.min
        Raylib.draw_rectangle(bx, by, bw, bh, Palette.background)
        draw_thin_outline(bx, by, bw, bh, Chrome.border)
        record_thin_outline("panel.identity.trust_box", bx, by, bw, bh)
        left, text_w = bx + TRUST_BOX_PAD, bw - 2 * TRUST_BOX_PAD
        if person_open?
          draw_person_box(left, by + 12, text_w, bh)
        elsif @trust_add_open
          draw_trust_add(left, by + 12, text_w)
        elsif @trust_choose_open
          draw_trust_choose(left, by + 12, text_w)
        else
          draw_trust_remove(left, by + 12, text_w)
        end
      end

      private def trust_lines(text : String, left : Int32, row : Int32, text_w : Int32,
                              size : Int32 = TRUST_SMALL_SIZE, color : Raylib::Color = Palette.text) : Int32
        Footer.wrap(text, text_w, 3) { |s| measure_text(s, size) }.each do |line|
          draw_text(line, left, row, size, color)
          row += 18
        end
        row
      end

      private def trust_button(label : String, left : Int32, row : Int32, w : Int32 = TRUST_BTN_W) : Bool
        Raygui.button(Raylib::Rectangle.new(x: left.to_f32, y: row.to_f32, width: w.to_f32, height: TRUST_BTN_H.to_f32), label) != 0
      end

      # trust-p1-add-person, drawn only while `PersonPairing.on?`.
      private def draw_trust_choose(left : Int32, row : Int32, text_w : Int32) : Nil
        draw_text("Add a person", left, row, LINK_WORDS_SIZE + 1, Palette.text, Fonts::Face::Bold)
        row += 32
        draw_text("On the same network", left, row, TRUST_TEXT_SIZE, Palette.muted, Fonts::Face::Bold)
        row = trust_lines("One of you shows a code, the other types it, and you both press Allow.", left, row + 22, text_w)
        @actions["identity-trust-pair-show"].call if trust_button("Show a code", left, row + 4, 150)
        @actions["identity-trust-pair-type"].call if trust_button("Type their code", left + 160, row + 4, 170)
        row += 48
        draw_hrule(left, row, text_w, LINK_LIST_RULE)
        draw_text("Not on your network", left, row + 14, TRUST_TEXT_SIZE, Palette.muted, Fonts::Face::Bold)
        row = trust_lines("They send you their key (Copy key), you paste it, and you read the five words to each other.",
          left, row + 36, text_w)
        @actions["identity-trust-paste"].call if trust_button("Paste a key...", left, row + 4, 150)
        @actions["identity-trust-cancel"].call if trust_button("Cancel", left, row + 72)
      end

      # trust-t2-add-key.
      private def draw_trust_add(left : Int32, row : Int32, text_w : Int32) : Nil
        @trust_field_rects.clear
        draw_text("Add a person's key", left, row, LINK_WORDS_SIZE + 1, Palette.text, Fonts::Face::Bold)
        row = trust_lines("Paste their public key. They copy it with Copy key.", left, row + 28, text_w)
        row = draw_trust_field(@trust_paste_field, nil, left, row + 2, text_w, !@trust_focus_name)
        name_shown = @trust_name_typed ? @trust_name_field.text : trust_add_name
        row = draw_trust_field(@trust_name_field, name_shown, left, row + 6, 200, @trust_focus_name, "Name")
        reading = trust_paste_reading
        words = reading ? Burl::Identity::Words.for(reading[2]) : ""
        draw_text("Its words:  #{words}", left, row + 6, TRUST_TEXT_SIZE, Palette.text)
        record_region("panel.identity.trust_words", left, row + 6, text_w, IDENTITY_LINE_H)
        row = trust_lines("Ask them to read their words to you. Add it only if they match.", left, row + 28, text_w,
          color: Palette.muted)
        shaders = TrustedShaders.on? ? " and their shaders run" : ""
        trusted, row = draw_trust_radio(left, row + 6, text_w, @trust_level == "trusted", "Trusted",
          "Their guidance edits count as accepted#{shaders}, here and on your linked machines.")
        verified, row = draw_trust_radio(left, row + 6, text_w, @trust_level == "verified", "Verified",
          "Their writes show as theirs. Nothing more.")
        @trust_level_rects = {trusted, verified}
        row += 8
        home = link_home
        name = trust_add_name.presence || "this person"
        row = trust_lines(trust_add_record_line(home.try(&.name) || "this machine", name), left, row, text_w,
          color: Palette.muted)
        Raygui.lock unless trust_add_ready?
        @actions["identity-trust-add-confirm"].call if trust_button("Add", left, row + 8)
        Raygui.unlock unless trust_add_ready?
        @actions["identity-trust-cancel"].call if trust_button("Cancel", left + TRUST_BTN_W + 10, row + 8)
        problem = @identity_error || trust_paste_problem
        trust_lines(problem, left, row + 50, text_w, color: TRACING_ERROR) if problem
      end

      # T2's line under its levels, at the level chosen (plan 2542, WORDS).
      private def trust_add_record_line(signer : String, name : String) : String
        TrustWords.record_line(@trust_level, signer, name, File.basename(@db.path), allow: false)
      end

      # One of T2's two levels: the square radio, its label, and its line
      # wrapped under it, as trust-t2-add-key draws it over two lines. Returns
      # what a press hits and the row below it.
      private def draw_trust_radio(left : Int32, row : Int32, text_w : Int32, on : Bool, label : String,
                                   sub : String) : {Tuple(Int32, Int32, Int32, Int32), Int32}
        hit = draw_identity_radio(left, row, text_w, on, label, "")
        below = trust_lines(sub, left + 26, row + IDENTITY_LINE_H, text_w - 26, TRUST_TEXT_SIZE, Palette.muted)
        { {hit[0], hit[1], hit[2], below - hit[1]}, below + 4 }
      end

      @trust_level_rects : Tuple(Tuple(Int32, Int32, Int32, Int32), Tuple(Int32, Int32, Int32, Int32))? = nil
      @trust_field_rects = [] of Tuple(Int32, Int32, Int32, Int32)

      # One of T2's two fields, with its caret when it takes keys.
      private def draw_trust_field(field : RaylibWidgets::LineEdit, shown : String?, left : Int32, row : Int32,
                                   w : Int32, focused : Bool, label : String? = nil) : Int32
        fx = left
        if label
          draw_text(label, left, row + 5, TRUST_SMALL_SIZE, Palette.muted)
          fx = left + 44
        end
        Raylib.draw_rectangle(fx, row, w, IDENTITY_FIELD_H, RENAME_FIELD_BG)
        draw_thin_outline(fx, row, w, IDENTITY_FIELD_H, focused ? Palette.text : Palette.muted)
        record_region(label ? "panel.identity.trust_name" : "panel.identity.trust_paste", fx, row, w, IDENTITY_FIELD_H)
        text_y = row + (IDENTITY_FIELD_H - TRUST_SMALL_SIZE) // 2
        if focused
          draw_line_edit(field, fx + 4, text_y, TRUST_SMALL_SIZE, width: w - 8)
        else
          text = shown || field.text
          draw_text(Footer.truncate(text, w - 8) { |s| measure_text(s, TRUST_SMALL_SIZE) }, fx + 4, text_y, TRUST_SMALL_SIZE, Chrome.ink)
        end
        @trust_field_rects << {fx, row, w, IDENTITY_FIELD_H}
        row + IDENTITY_FIELD_H
      end

      # trust-t3-remove-confirm.
      private def draw_trust_remove(left : Int32, row : Int32, text_w : Int32) : Nil
        person = trust_remove_person || return forget_trust_remove!
        home = link_home.try(&.name) || "this machine"
        draw_text(Footer.truncate("Stop trusting #{person.name}?", text_w) { |s| measure_text(s, LINK_WORDS_SIZE + 1) },
          left, row, LINK_WORDS_SIZE + 1, Palette.text, Fonts::Face::Bold)
        row += 34
        draw_text("What happens:", left, row, TRUST_TEXT_SIZE, Palette.text, Fonts::Face::Bold)
        row += 22
        shaders = TrustedShaders.on? ? " Their shaders ask first." : ""
        row = draw_revoke_bullet("Records, signed with #{home}'s key, that you no longer trust #{person.name} in " \
                                 "#{File.basename(@db.path)}.", left, row, text_w)
        row = draw_revoke_bullet("Guidance #{person.name} changed needs accepting again, here and on your linked " \
                                 "machines.#{shaders}", left, row, text_w)
        row += 4
        draw_text("What does not:", left, row, TRUST_TEXT_SIZE, Palette.text, Fonts::Face::Bold)
        row += 22
        row = draw_revoke_bullet("A copy that has not met this record yet still trusts #{person.name} until a file " \
                                 "carrying it reaches it.", left, row, text_w)
        row = draw_revoke_bullet("You can add them again later.", left, row, text_w)
        row += 8
        @actions["identity-trust-remove-confirm"].call if trust_button("Remove", left, row)
        @actions["identity-trust-keep-verified"].call if trust_button("Keep as verified", left + TRUST_BTN_W + 10, row, 150)
        @actions["identity-trust-cancel"].call if trust_button("Cancel", left + TRUST_BTN_W + 170, row, 90)
        if error = @identity_error
          trust_lines(error, left, row + 44, text_w, color: TRACING_ERROR)
        end
      end
    end
  end
end
