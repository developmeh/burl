require "raylib-cr/raygui"
require "raylib-widgets/line_edit"
require "./app"
require "./footer"

module Burl
  module UI
    # The identity walkthrough's drawing and the two Settings rows (plan
    # 411, ID1-ROOT): what `app_identity.cr` decides, put on screen as
    # REVIEW 1097's j1 frames and REVIEW 1163's redraws place it. Split from
    # it for size; the state it draws is written there, and only the hit
    # rects and the press-swallow flag are written here.
    @[Part("identity")]
    class App
      @identity_press_swallowed : Bool = false
      # This frame's option and scope rows, for the next frame's clicks,
      # on `@tracing_endpoint_rect`'s terms.
      @identity_option_rects : Array(Tuple(Int32, Int32, Int32, Int32)) = [] of Tuple(Int32, Int32, Int32, Int32)
      @identity_scope_rects : Array(Tuple(Int32, Int32, Int32, Int32)) = [] of Tuple(Int32, Int32, Int32, Int32)
      @identity_field_rect : Tuple(Int32, Int32, Int32, Int32)? = nil

      # A press that opened the walkthrough is not a press inside it, on
      # `@tracing_press_swallowed`'s reason.
      private def arm_identity_press! : Nil
        @identity_press_swallowed = Raylib::MouseButton::Left.down?
      end

      # ------------------------------------------------ the Settings rows

      # REVIEW 1686, option A (Paul, 2026-11-22; frames id-03 and id-04): the
      # Settings identity section. It answers "does this notebook sign, and as
      # whom" first (`SETTINGS_ROW_ID_THIS`), names the default beside it
      # (`SETTINGS_ROW_ID_OTHERS`), and says plainly when the ssh-agent is what
      # is missing, with the command that fixes it. It replaces j1's two rows
      # ("Identity: off" and, under "This file", "Identity: pinned"), which
      # read as a contradiction for a key pinned to one notebook with no
      # default (Paul, live: "that shits confusion").
      private def draw_settings_identity_rows(row : Int32) : Nil
        case row
        when SETTINGS_ROW_IDENTITY       then draw_settings_label("Identity", row)
        when SETTINGS_ROW_ID_THIS        then draw_settings_identity_this_row(row)
        when SETTINGS_ROW_ID_THIS_LINE   then draw_settings_info(identity_this_line, row, Chrome.ink)
        when SETTINGS_ROW_ID_UNPIN       then draw_settings_identity_unpin_row(row)
        when SETTINGS_ROW_ID_OTHERS      then draw_settings_identity_others_row(row)
        when SETTINGS_ROW_ID_OTHERS_LINE then draw_settings_info(identity_others_line, row, Palette.muted)
        end
      end

      # A line of explanation under a row: smaller than a label, cut to the
      # panel's width.
      private def draw_settings_info(text : String, row : Int32, colour : Raylib::Color) : Nil
        bounds = settings_control_bounds(row)
        draw_text(Footer.truncate(text, SETTINGS_PANEL_W - 12) { |s| measure_text(s, SETTINGS_INFO_SIZE) },
          SETTINGS_PANEL_X + 6, bounds.y.to_i + (SETTINGS_CONTROL_H - SETTINGS_INFO_SIZE) // 2,
          SETTINGS_INFO_SIZE, colour)
      end

      SETTINGS_INFO_SIZE = 12

      # "This notebook:" and the door to a key for it alone. The old
      # per-file row's region, so the frames that assert it still do.
      private def draw_settings_identity_this_row(row : Int32) : Nil
        control = settings_control_bounds(row)
        record_region("panel.settings.identity_pin_row", SETTINGS_PANEL_X, control.y.to_i,
          SETTINGS_LABEL_W + SETTINGS_CONTROL_W, SETTINGS_CONTROL_H)
        draw_settings_label("This notebook:", row)
        draw_settings_identity_bang(:this, "This notebook:", row)
        label = identity_pinned? ? "change..." : (identity_global ? "pin a key..." : "set up...")
        @actions["identity-pin"].call if Raygui.button(control, label) != 0
      end

      # Only while a key is pinned here: the way back to the default.
      private def draw_settings_identity_unpin_row(row : Int32) : Nil
        draw_settings_label("Back to default:", row)
        @actions["identity-unpin"].call if Raygui.button(settings_control_bounds(row), "unpin") != 0
      end

      # "Other notebooks:", the machine-wide default. The old machine row's
      # region.
      private def draw_settings_identity_others_row(row : Int32) : Nil
        control = settings_control_bounds(row)
        record_region("panel.settings.identity_row", SETTINGS_PANEL_X, control.y.to_i,
          SETTINGS_LABEL_W + SETTINGS_CONTROL_W, SETTINGS_CONTROL_H)
        draw_settings_label("Other notebooks:", row)
        draw_settings_identity_bang(:others, "Other notebooks:", row)
        @actions["identity-set-up"].call if Raygui.button(control, identity_global ? "change..." : "set up...") != 0
      end

      # The red ! between a label and its button (REVIEW 1692, Q1 A: one for
      # each control whose own key cannot sign). Hover shows the popup (Q2 B:
      # hover only, not a keyboard stop); a click runs `identity-bang-*`.
      private def draw_settings_identity_bang(which : Symbol, label : String, row : Int32) : Nil
        return unless bang = identity_bang(which)
        control = settings_control_bounds(row)
        side = SETTINGS_CONTROL_H - 4
        x = SETTINGS_PANEL_X + 6 + measure_text(label, MENU_FONT_SIZE) + 8
        x = {x, control.x.to_i - side - 4}.min
        y = control.y.to_i + 2
        Raylib.draw_rectangle(x, y, side, side, Palette.background)
        draw_thin_outline(x, y, side, side, TRACING_ERROR)
        bang_w = measure_text("!", MENU_FONT_SIZE)
        draw_text("!", x + (side - bang_w) // 2, y + (side - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, TRACING_ERROR)
        record_region("panel.settings.identity_bang_#{which}", x, y, side, side)
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        return unless @identity_bang_forced == which || (mx >= x && mx < x + side && my >= y && my < y + side)
        @identity_bang_hover = {bang, x, y + side}
        @actions["identity-bang-#{which}"].call if Raylib::MouseButton::Left.pressed? && !Raygui.is_locked?
      end

      # Set by the script step `identity-bang-hover:`, which stands in for the pointer.
      @identity_bang_forced : Symbol? = nil

      # "identity-bang-hover:this" or ":others": the pointer rests on that red !
      # for every frame after.
      def script_identity_bang_hover!(which : String) : Nil
        @identity_bang_forced = which == "others" ? :others : :this
      end

      @identity_bang_hover : Tuple(IdentityBang, Int32, Int32)? = nil

      # The popup of the ! the pointer is on, after every row so nothing is
      # drawn over it; forgotten each frame, so it is there only while the
      # pointer is.
      private def draw_identity_bang_popup : Nil
        return unless hover = @identity_bang_hover
        @identity_bang_hover = nil
        bang, x, y = hover
        x = SETTINGS_PANEL_X + 6
        width = SETTINGS_PANEL_W + 60
        lines = identity_bang_lines(bang).flat_map do |paragraph|
          Footer.wrap(paragraph, width - 16, 4) { |s| measure_text(s, SETTINGS_INFO_SIZE + 1) }
        end
        line_h = SETTINGS_INFO_SIZE + 5
        height = lines.size * line_h + 12
        y += 4
        Raylib.draw_rectangle(x, y, width, height, Palette.background)
        draw_thin_outline(x, y, width, height, Chrome.border)
        record_region("panel.settings.identity_bang_popup", x, y, width, height)
        lines.each_with_index do |line, i|
          draw_text(line, x + 8, y + 6 + i * line_h, SETTINGS_INFO_SIZE + 1, Chrome.ink)
        end
      end

      # The step's title, as the frames spell it: "1 of 2" when no agent
      # step can follow, "1 of 3" when one will.
      def identity_title : String
        three = @identity_made && (@identity_step != "key" || identity_options[@identity_choice]?.try(&.kind) == :make)
        three ||= @identity_step == "key" && identity_options[@identity_choice]?.try(&.kind) == :make
        total = three ? 3 : 2
        changing = identity_current && @identity_step == "key"
        case @identity_step
        when "machines" then "Identity"
        when "link"     then "Link a machine"
        when "agent"    then "Set up identity -- 2 of 3: put the key in ssh-agent"
        when "name"     then "Set up identity -- #{total} of #{total}: what others see"
        else
          changing ? "Identity -- which key signs for this machine" : "Set up identity -- 1 of #{total}: which key signs for this machine"
        end
      end

      private def draw_identity_panel : Nil
        x, y, w, h = identity_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        record_thin_outline("panel.identity.border", x, y, w, h)
        swallow = @identity_press_swallowed
        @identity_press_swallowed = false unless Raylib::MouseButton::Left.down?
        # Under the revoke confirmation nothing in the dialog takes a press.
        over = @identity_step == "machines" && (revoke_open? || trust_overlay_open?)
        Raygui.lock if swallow || over

        draw_text(Footer.truncate(identity_title, w - 2 * IDENTITY_PAD) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + IDENTITY_PAD, y + 5, MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + IDENTITY_TITLE_H, w - 2, Chrome.border)
        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        left = x + IDENTITY_PAD
        text_w = w - 2 * IDENTITY_PAD
        bottom = y + h - IDENTITY_PAD - IDENTITY_BUTTON_H - IDENTITY_PAD
        row = y + IDENTITY_TITLE_H + IDENTITY_PAD
        @identity_option_rects.clear
        @identity_scope_rects.clear
        @identity_field_rect = nil
        case @identity_step
        when "agent"    then row = draw_identity_agent_step(left, row, text_w, bottom)
        when "machines" then row = draw_link_machines_step(left, row, text_w, bottom)
        when "link"     then row = draw_link_pick_step(left, row, text_w, bottom)
        when "name"     then row = draw_identity_name_step(left, row, text_w, bottom)
        else                 row = draw_identity_key_step(left, row, text_w, bottom)
        end
        # The revoke confirmation (F4b) says its own error inside its box.
        if (error = @identity_error) && !(@identity_step == "machines" && (revoke_open? || trust_overlay_open?))
          identity_wrapped(error, left, {row + IDENTITY_PAD, bottom - 2 * IDENTITY_LINE_H}.min, text_w, TRACING_ERROR)
        end
        if @identity_step.in?("machines", "link")
          draw_link_buttons(x, y, w, h)
        else
          draw_identity_buttons(x, y, w, h)
        end
        Raygui.unlock if swallow || over
        if @identity_step == "machines" && revoke_open?
          Raygui.lock if swallow
          draw_revoke_overlay(x, y, w, h)
          Raygui.unlock if swallow
        end
        if @identity_step == "machines" && trust_overlay_open?
          Raygui.lock if swallow
          draw_trust_overlay(x, y, w, h)
          Raygui.unlock if swallow
        end
      end

      private def identity_wrapped(text : String, x : Int32, row : Int32, text_w : Int32,
                                   colour : Raylib::Color) : Int32
        Footer.wrap(text, text_w, 3) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          draw_text(line, x, row, MENU_FONT_SIZE, colour)
          row += IDENTITY_LINE_H
        end
        row
      end

      # `text` as one row when it fits `width`, else wrapped onto the rows it
      # needs, up to three, so a sentence is not cut short (plan 2542: "so
      # burl is not allowed to sign with it" did not fit at 1000 px).
      #
      # "- in use" wraps as one unit: "use" alone on a row reads as a
      # mistake. Its spaces are held as IDENTITY_JOIN while the line is
      # wrapped, measured as spaces, and are spaces again in every row
      # returned, so no character the font may lack is ever drawn.
      def identity_fitted(text : String, width : Int32, & : String -> Int32) : Array(String)
        return [text] if yield(text) <= width
        joined = text.gsub(IDENTITY_KEEP_TOGETHER, IDENTITY_KEEP_TOGETHER.gsub(' ', IDENTITY_JOIN))
        Footer.wrap(joined, width, 3) { |s| yield s.gsub(IDENTITY_JOIN, ' ') }.map(&.gsub(IDENTITY_JOIN, ' '))
      end

      IDENTITY_KEEP_TOGETHER = "- in use"
      IDENTITY_JOIN          = '\u001f'

      # The height of a step-1 option whose grey line takes `rows` rows.
      def identity_option_h(rows : Int32) : Int32
        IDENTITY_OPTION_H + (rows - 1) * IDENTITY_LINE_H
      end

      # A radio, its label and the grey line under it; the whole row is what a
      # click picks. With `wrap`, a grey line that does not fit wraps (step 1
      # only); without it, it is cut short, and the row keeps its height.
      private def draw_identity_radio(left : Int32, row : Int32, text_w : Int32, on : Bool,
                                      label : String, sub : String, wrap : Bool = false) : Tuple(Int32, Int32, Int32, Int32)
        # Square, not round: a circle is a triangle fan, which the GL
        # primitive rule refuses (ui/gl-primitive-check.sh).
        bx, by, side = left + 3, row + 2, IDENTITY_RADIO_R * 2
        Raylib.draw_rectangle(bx, by, side, side, Raylib::WHITE)
        draw_thin_outline(bx, by, side, side, Palette.muted)
        Raylib.draw_rectangle(bx + 4, by + 4, side - 8, side - 8, Palette.text) if on
        label_w = text_w - 26
        draw_text(Footer.truncate(label, label_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          left + 26, row, MENU_FONT_SIZE, Palette.text)
        rows = if wrap
                 identity_fitted(sub, label_w) { |s| measure_text(s, MENU_FONT_SIZE) }
               else
                 [Footer.truncate(sub, label_w) { |s| measure_text(s, MENU_FONT_SIZE) }]
               end
        rows.each_with_index do |line, i|
          draw_text(line, left + 26, row + IDENTITY_LINE_H * (i + 1), MENU_FONT_SIZE, Palette.muted)
        end
        {left, row - 2, text_w, identity_option_h(rows.size) - 6}
      end

      private def draw_identity_key_step(left : Int32, row : Int32, text_w : Int32, bottom : Int32) : Int32
        if current = identity_current
          row = identity_wrapped("Identity is on: #{current.name} signs with #{tilde(current.key_path)}.",
            left, row, text_w, Palette.muted)
        else
          row = identity_wrapped("burl signs your changes with an SSH key through ssh-agent, or from the key file " \
                                 "when the key has no passphrase. Its private half stays in ~/.ssh; burl reads it only for that.",
            left, row, text_w, Palette.muted)
        end
        if identity_agent_silent?
          # Shown to Paul by burl-coordinator (burl-fable item 2).
          row = identity_wrapped("ssh-agent did not answer within 2 s, so burl cannot tell which keys it holds. " \
                                 "Is a passphrase or confirmation prompt waiting?", left, row + 4, text_w, TRACING_ERROR)
        end
        row += IDENTITY_PAD
        options = identity_options
        existing_heading = false
        options.each_with_index do |option, i|
          if option.kind == :key && !existing_heading && options.first.kind == :make
            draw_hrule(left, row - 4, text_w, Chrome.border)
            draw_text("Or use a key you already have:", left, row + 2, MENU_FONT_SIZE, Palette.muted)
            row += IDENTITY_LINE_H + 8
            existing_heading = true
          end
          if option.kind == :off
            draw_hrule(left, row - 4, text_w, Chrome.border)
            row += 4
          end
          break if row + IDENTITY_OPTION_H > bottom
          rect = draw_identity_radio(left, row, text_w, i == @identity_choice, option.label, option.sub, wrap: true)
          @identity_option_rects << rect
          row += rect[3] + 6
          if option.kind == :make && i == @identity_choice
            row = draw_identity_field("Passphrase (optional)", @identity_pass_field, left, row - 8, text_w, masked: true)
          end
        end
        if @identity_keys.ed25519.empty?
          row = identity_wrapped("No Ed25519 key in ~/.ssh. If ssh-agent is locked, run ssh-add -X.",
            left, row, text_w, Palette.muted)
        end
        if problem = identity_pick_problem
          row = draw_identity_pick_problem(problem, left, row, text_w, bottom)
        end
        row += IDENTITY_PAD // 2
        draw_text("RSA and ECDSA keys are not listed: burl signs with Ed25519 only.", left, row, MENU_FONT_SIZE, Palette.muted) if row + IDENTITY_LINE_H <= bottom
        row += IDENTITY_LINE_H + 2
        draw_text("age keys are not listed: age encrypts and cannot sign.", left, row, MENU_FONT_SIZE, Palette.muted) if row + IDENTITY_LINE_H <= bottom
        row + IDENTITY_LINE_H
      end

      # REVIEW 1692 frame id2-05: the red ! beside the picked key's problem,
      # the command, and Copy command.
      private def draw_identity_pick_problem(local : Burl::Identity::LocalKey, left : Int32, row : Int32,
                                             text_w : Int32, bottom : Int32) : Int32
        side = IDENTITY_LINE_H
        problem = identity_fitted(identity_pick_problem_text(local), text_w - side - 8) { |s| measure_text(s, MENU_FONT_SIZE) }
        return row if row + (2 + problem.size) * IDENTITY_LINE_H + IDENTITY_BUTTON_H > bottom
        Raylib.draw_rectangle(left, row, side, side, Palette.background)
        draw_thin_outline(left, row, side, side, TRACING_ERROR)
        draw_text("!", left + (side - measure_text("!", MENU_FONT_SIZE)) // 2, row + (side - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, TRACING_ERROR)
        problem.each do |line|
          draw_text(line, left + side + 8, row, MENU_FONT_SIZE, Palette.text)
          row += IDENTITY_LINE_H
        end
        run = @identity_agent_running || local.file_wide ? "Run:  " : "Start an agent, then run:  "
        draw_text("#{run}#{identity_pick_command(local)}", left + side + 8, row, MENU_FONT_SIZE, Palette.muted)
        row += IDENTITY_LINE_H + 2
        button = Raylib::Rectangle.new(x: (left + side + 8).to_f32, y: row.to_f32, width: 130.0_f32, height: IDENTITY_LINE_H.to_f32 + 6)
        @actions["identity-copy-key-command"].call if Raygui.button(button, "Copy command") != 0
        row + IDENTITY_LINE_H + 6 + IDENTITY_PAD // 2
      end

      # A label left of the field, as j1-walkthrough-key mark 2 draws the
      # passphrase, or above it, as the name step does.
      private def draw_identity_field(label : String, field : RaylibWidgets::LineEdit, left : Int32, row : Int32,
                                      text_w : Int32, masked : Bool = false) : Int32
        label_w = masked ? measure_text(label, MENU_FONT_SIZE) + 12 : 0
        fx = masked ? left + 26 + label_w : left
        fw = masked ? text_w - 26 - label_w : text_w
        if masked
          draw_text(label, left + 26, row + (IDENTITY_FIELD_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Palette.muted)
        else
          draw_text(label, left, row, MENU_FONT_SIZE, Palette.text)
          row += IDENTITY_LINE_H
        end
        Raylib.draw_rectangle(fx, row, fw, IDENTITY_FIELD_H, RENAME_FIELD_BG)
        draw_thin_outline(fx, row, fw, IDENTITY_FIELD_H, Palette.text)
        record_region("panel.identity.field", fx, row, fw, IDENTITY_FIELD_H)
        text_y = row + (IDENTITY_FIELD_H - MENU_FONT_SIZE) // 2
        if masked
          stars = "*" * field.text.size
          draw_text(stars, fx + 4, text_y, MENU_FONT_SIZE, Chrome.ink)
          caret_x = fx + 4 + measure_text(stars, MENU_FONT_SIZE)
          Raylib.draw_rectangle(caret_x, text_y, FIND_CARET_W, MENU_FONT_SIZE, Chrome.ink)
          record_region("panel.identity.caret", caret_x, text_y, FIND_CARET_W, MENU_FONT_SIZE)
        else
          draw_line_edit(field, fx + 4, text_y, MENU_FONT_SIZE, width: fw - 8)
          record_region("panel.identity.caret", line_edit_caret_x(field, fx + 4, MENU_FONT_SIZE), text_y,
            FIND_CARET_W, MENU_FONT_SIZE)
        end
        @identity_field_rect = {fx, row, fw, IDENTITY_FIELD_H}
        row + IDENTITY_FIELD_H + IDENTITY_PAD
      end

      # REVIEW 1163 items 2 and 5: on a Mac the key goes in with its
      # passphrase kept in the Keychain, and burl puts it back from there
      # when a save needs it; elsewhere it is added once.
      private def draw_identity_agent_step(left : Int32, row : Int32, text_w : Int32, bottom : Int32) : Int32
        root = @identity_root || return row
        path = tilde(root.key_path)
        row = identity_wrapped("ssh-agent does not hold #{path} yet. burl signs only through the agent, " \
                               "so the key has to be added to it.", left, row, text_w, Palette.muted)
        row += IDENTITY_PAD * 2
        {% if flag?(:darwin) %}
          draw_identity_radio(left, row, text_w, true, "Add it now; keep its passphrase in the Keychain",
            "runs: ssh-add --apple-use-keychain #{path}")
          row += IDENTITY_OPTION_H - 6
          row = identity_wrapped("After a restart, burl puts it back from the Keychain the first time a " \
                                 "save needs it (ssh-add --apple-load-keychain).", left + 26, row, text_w - 26, Palette.muted)
        {% else %}
          draw_identity_radio(left, row, text_w, true, "Add it now", "runs: ssh-add #{path}")
          row += IDENTITY_OPTION_H - 6
          # Paul's words, REVIEW 1163 item 5: "keep the text simpler".
          row = identity_wrapped("It is forgotten at a restart; run ssh-add again after one.",
            left + 26, row, text_w - 26, Palette.muted)
        {% end %}
        row
      end

      private def draw_identity_name_step(left : Int32, row : Int32, text_w : Int32, bottom : Int32) : Int32
        root = @identity_root || return row
        row = draw_identity_field("This machine's name", @identity_name_field, left, row, text_w)
        row = identity_wrapped("Your hostname. It is a label, not proof: anyone can type a name. " \
                               "What proves it is the key below, which this name is now signed with.",
          left, row - 4, text_w, Palette.muted)
        row += IDENTITY_PAD
        draw_text("Signs as", left, row, MENU_FONT_SIZE, Palette.text)
        row += IDENTITY_LINE_H + 4
        name = @identity_name_field.text.strip.presence || Burl::Attribution.host
        draw_text(Footer.truncate("#{name}  #{short_fingerprint(root.fingerprint)}", text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          left, row, MENU_FONT_SIZE, Palette.text)
        row += IDENTITY_LINE_H + IDENTITY_PAD
        draw_hrule(left, row, text_w, Chrome.border)
        row += IDENTITY_PAD
        draw_text("Use it for", left, row, MENU_FONT_SIZE, Palette.text)
        row += IDENTITY_LINE_H + 6
        @identity_scope_rects << draw_identity_radio(left, row, text_w, !@identity_scope_file,
          "Every file on this machine", "the global setting")
        row += IDENTITY_OPTION_H
        @identity_scope_rects << draw_identity_radio(left, row, text_w, @identity_scope_file,
          "Only #{File.basename(@db.path)}", "kept on this machine; other files stay unsigned")
        row += IDENTITY_OPTION_H
        if row + 3 * IDENTITY_LINE_H <= bottom
          draw_hrule(left, row - 4, text_w, Chrome.border)
          row += IDENTITY_PAD
          draw_text("Your other machines", left, row, MENU_FONT_SIZE, Palette.text)
          row += IDENTITY_LINE_H + 4
          row = identity_wrapped("Optional, and any time later. The other half can arrive days later, " \
                                 "in any copy of this file.", left, row, text_w, Palette.muted)
        end
        row
      end

      # Cancel, Back and the step's own verb, anchored to the panel's foot
      # as the frames draw them.
      private def draw_identity_buttons(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        by = (y + h - IDENTITY_PAD - IDENTITY_BUTTON_H).to_f32
        bw, bh = IDENTITY_BUTTON_W.to_f32, IDENTITY_BUTTON_H.to_f32
        cancel = Raylib::Rectangle.new(x: (x + IDENTITY_PAD).to_f32, y: by, width: bw, height: bh)
        go = Raylib::Rectangle.new(x: (x + w - IDENTITY_PAD - IDENTITY_BUTTON_W).to_f32, y: by, width: bw, height: bh)
        back = Raylib::Rectangle.new(x: go.x - 6 - bw, y: by, width: bw, height: bh)
        @actions["escape"].call if Raygui.button(cancel, "Cancel") != 0
        @actions["identity-back"].call if Raygui.button(back, "Back") != 0
        @actions["identity-next"].call if Raygui.button(go, identity_go_label) != 0
      end

      def identity_go_label : String
        case @identity_step
        when "agent" then "Add"
        when "name"  then "Turn on"
        else
          identity_options[@identity_choice]?.try(&.kind) == :off ? "Turn off" : "Next"
        end
      end
    end
  end
end
