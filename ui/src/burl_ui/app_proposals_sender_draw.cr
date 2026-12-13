module Burl
  module UI
    # The drawing for `app_proposals_sender.cr` (plan 280, SLICE MR-TRUST
    # 2b, note 1067): the header's Name... and Trust..., and the sender's
    # settings in place of the items, laid out as Paul approved the frames
    # in REVIEW 2367 (proposal-sender-first, proposal-sender-settings,
    # proposal-sender-settings-trusted). Every change goes through the
    # actions, so a scenario can take the same steps.
    class App
      # The four policies the settings offer, with the words beside each.
      PROPOSAL_POLICIES = {
        {"guarded", "Guarded", "Every contested item waits for you.", "proposal-settings-guarded"},
        {"sender_wins", "Sender wins", "Take this sender's side.", "proposal-settings-sender-wins"},
        {"home_wins", "Home wins", "Keep your side.", "proposal-settings-home-wins"},
        {"primary", "Primary machine", "The primary's side wins, or it waits.", "proposal-settings-primary"},
      }

      def proposal_trust_word(entry : Burl::Proposals::Entry) : String
        proposal_trusted?(entry) ? "trusted" : "not trusted"
      end

      # Name... and Trust... at the header's right end, on every arrival
      # from a sender, open or closed (proposal-sender-first).
      private def draw_proposal_sender_buttons(entry : Burl::Proposals::Entry, x : Int32, y : Int32, w : Int32) : Nil
        return unless proposal_sender_token(entry)
        trust_x = x + w - 64
        @actions["proposal-name"].call if proposal_button(trust_x - 64, y - 4, 58, "Name...")
        @actions["proposal-trust"].call if proposal_button(trust_x, y - 4, 64, "Trust...")
      end

      # The sender's settings, in place of the items until Save or Cancel.
      private def draw_proposal_sender_settings(entry : Burl::Proposals::Entry, x : Int32, y : Int32,
                                                w : Int32, h : Int32) : Nil
        token, trusted, policy, primary = proposal_settings || return
        sender = @proposal_senders[token]?
        draw_text("Sender: #{proposal_sender(entry)}", x, y, PROPOSAL_FONT, Palette.text, Fonts::Face::Bold)
        arrivals = Burl::Drains.arrivals_of_copy(@db.db, token)
        named = sender.try(&.alias_name) ? "copy #{token[0, 4]}" : "not named"
        draw_text("#{named} · #{arrivals} #{arrivals == 1 ? "arrival" : "arrivals"}", x, y + 18, PROPOSAL_SMALL, Chrome.hint)
        draw_hrule(x - 4, y + 34, w + 8, Chrome.rule)

        # A copy can only be Guarded (REVIEW 2566): Trust this sender, the
        # deciding policies and the primary mark are gray for one.
        key = proposal_key_named?(token)
        draw_text("TRUST", x, y + 48, PROPOSAL_TINY, Chrome.hint)
        draw_proposal_check(x, y + 64, trusted, key, "proposal-settings-trust")
        draw_text("Trust this sender", x + 22, y + 65, PROPOSAL_SMALL + 1, key ? Palette.text : Chrome.faint)
        if key
          draw_text("Its policy can then settle contested items when its copies arrive.", x + 22, y + 86,
            PROPOSAL_SMALL, Chrome.hint)
          draw_text("This is not security: anyone with a copy of this file can send as it.", x + 22, y + 104,
            PROPOSAL_SMALL, Chrome.hint)
        else
          draw_text("Only a sender named by a machine's key can be trusted.", x + 22, y + 86,
            PROPOSAL_SMALL, Chrome.hint)
        end

        draw_text("WHEN YOU BOTH CHANGED THE SAME THING", x, y + 140, PROPOSAL_TINY, Chrome.hint)
        row = y + 154
        deciding = trusted && key
        PROPOSAL_POLICIES.each do |(value, name, says, action)|
          live = value == "guarded" || deciding
          draw_proposal_radio(x, row, policy == value, live, action)
          draw_text(name, x + 22, row + 1, PROPOSAL_SMALL + 1, live ? Palette.text : Chrome.faint)
          draw_text(says, x + 142, row + 2, PROPOSAL_SMALL, live ? Chrome.hint : Chrome.faint)
          row += 28
        end
        draw_proposal_check(x, row + 6, primary, deciding, "proposal-settings-mark-primary")
        draw_text("This sender is my primary machine", x + 22, row + 7, PROPOSAL_SMALL + 1,
          deciding ? Palette.text : Chrome.faint)
        draw_text("One per notebook. Marking this one unmarks any other.", x + 22, row + 26, PROPOSAL_SMALL,
          deciding ? Chrome.hint : Chrome.faint)
        draw_proposal_copy_note(token, x, row + 56) unless key

        by = y + h - PROPOSAL_BUTTON_H - 12
        @actions["proposal-settings-save"].call if proposal_button(x + w - 172, by, 80, "Save")
        @actions["proposal-settings-cancel"].call if proposal_button(x + w - 84, by, 84, "Cancel")
      end

      # Under a copy's settings: why it can only be Guarded, or, in amber,
      # that the trust and policy its row held no longer apply (REVIEW 2566).
      private def draw_proposal_copy_note(token : String, x : Int32, y : Int32) : Nil
        if held = proposal_stale_policy(token)
          draw_text("Trust and #{held} no longer apply to a copy.", x, y, PROPOSAL_SMALL, Palette.remark)
          draw_text("A machine with identity on sends under its key.", x, y + 18, PROPOSAL_SMALL, Palette.remark)
        else
          draw_text("A copy can only be Guarded: anyone who can send to this", x, y, PROPOSAL_SMALL, Chrome.hint)
          draw_text("notebook can send as it. A machine with identity on sends under its key.", x, y + 18,
            PROPOSAL_SMALL, Chrome.hint)
        end
      end

      # A box, ticked or not; grayed and deaf when not `live`.
      private def draw_proposal_check(x : Int32, y : Int32, on : Bool, live : Bool, action : String) : Nil
        Raylib.draw_rectangle(x, y, 14, 14, Palette.background)
        draw_thin_outline(x, y, 14, 14, live ? Chrome.border : Chrome.faint)
        if on
          ink = live ? Palette.text : Chrome.faint
          # A tick as a staircase of 2x2 squares: axis-aligned rectangles on
          # integer bounds only (ui/gl-primitive-check.sh, #349).
          PROPOSAL_TICK.each { |(dx, dy)| Raylib.draw_rectangle(x + dx, y + dy, 2, 2, ink) }
        end
        proposal_hit(x, y, 300, 16, live, action)
      end

      # A round choice, filled when picked; grayed and deaf when not `live`.
      private def draw_proposal_radio(x : Int32, y : Int32, on : Bool, live : Bool, action : String) : Nil
        cx, cy = x + 7, y + 7
        draw_proposal_disc(cx, cy, 7, live ? Chrome.border : Chrome.faint)
        draw_proposal_disc(cx, cy, 6, Palette.background)
        draw_proposal_disc(cx, cy, 3, live ? Palette.text : Chrome.faint) if on
        proposal_hit(x, y, 400, 16, live, action)
      end

      # The tick's squares, from the box's corner: down to the left, up to
      # the right.
      PROPOSAL_TICK = { {3, 6}, {4, 7}, {5, 8}, {6, 9}, {7, 8}, {8, 7}, {9, 6}, {10, 5}, {11, 4} }

      # A filled disc of radius `r` as one rectangle per pixel row, so it is
      # axis-aligned rectangles on integer bounds only (#349).
      private def draw_proposal_disc(cx : Int32, cy : Int32, r : Int32, color : Raylib::Color) : Nil
        (-r..r).each do |dy|
          half = Math.sqrt((r * r - dy * dy).to_f).floor.to_i
          Raylib.draw_rectangle(cx - half, cy + dy, 2 * half + 1, 1, color)
        end
      end

      # A press inside the row runs `action`, as the buttons beside it do.
      private def proposal_hit(x : Int32, y : Int32, w : Int32, h : Int32, live : Bool, action : String) : Nil
        return unless live && Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        @actions[action].call if mx >= x && mx < x + w && my >= y && my < y + h
      end
    end
  end
end
