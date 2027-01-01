module Burl
  module UI
    # The proposal pane's drawing (plan 280, MR-PANE, note 1068), to the
    # frames Paul approved: REVIEW 1045's untrusted, two-open and footer
    # frames, and REVIEW 2332's order card, held note, superseded-v2 and
    # superseded-closed. Reads only: every write is a method of
    # `app_proposals.cr`, so its ivars keep one writer.
    @[Part("window")]
    class App
      PROPOSAL_TITLE_H  =  23
      PROPOSAL_LIST_W   = 186
      PROPOSAL_ROW_H    =  44
      PROPOSAL_CLOSED_H =  44
      PROPOSAL_PAD      =  10
      PROPOSAL_BUTTON_H =  22
      PROPOSAL_FONT     =  14
      PROPOSAL_SMALL    =  12
      PROPOSAL_TINY     =  11

      def proposals_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        x = @panes.divider.x
        {x, 0, {@window_w - x, 1}.max, content_h}
      end

      # Row `index`'s rectangle in the list; a closed arrival is indented
      # under the row that replaced it.
      def proposal_list_row_bounds(index : Int32) : Raylib::Rectangle
        x, _, _, _ = proposals_panel_bounds
        y = PROPOSAL_TITLE_H + 5 + index * PROPOSAL_ROW_H
        indent = @proposals[index]?.try(&.under) ? 18 : 4
        Raylib::Rectangle.new(x: (x + indent).to_f32, y: y.to_f32,
          width: (PROPOSAL_LIST_W - indent - 4).to_f32, height: (PROPOSAL_ROW_H - 4).to_f32)
      end

      def proposal_close_bounds : Raylib::Rectangle
        x, _, w, _ = proposals_panel_bounds
        Raylib::Rectangle.new(x: (x + w - 20).to_f32, y: 2.0_f32, width: 18.0_f32, height: 18.0_f32)
      end

      private def draw_proposals : Nil
        x, y, w, h = proposals_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.rule)
        record_thin_outline("panel.proposals.border", x, y, w, h)
        draw_text("Proposals", x + 6, y + 4, PROPOSAL_SMALL + 1, Palette.text)
        draw_text("x", x + w - 16, y + 4, PROPOSAL_SMALL + 1, Chrome.hint)
        draw_hrule(x, y + PROPOSAL_TITLE_H, w, Chrome.rule)
        draw_vrule(x + PROPOSAL_LIST_W, y + PROPOSAL_TITLE_H, h - PROPOSAL_TITLE_H, Chrome.rule)
        @proposals.each_index { |i| draw_proposal_list_row(i) }
        draw_proposal_detail(x + PROPOSAL_LIST_W + PROPOSAL_PAD, y + PROPOSAL_TITLE_H + 8,
          w - PROPOSAL_LIST_W - 2 * PROPOSAL_PAD, h - PROPOSAL_TITLE_H - 8)
      end

      # "copy 3f2a", the frames' label: a sender is its copy's token until
      # plan 411 names it.
      # A time as the pane shows it: hours and minutes here, or the
      # harness's pinned clock (`BURL_UI_CLOCK`).
      def proposal_clock(iso : String?) : String
        return "" unless iso
        CLOCK_OVERRIDE || Time.parse_utc(iso[0, 19], "%Y-%m-%dT%H:%M:%S").to_local.to_s("%H:%M")
      end

      def proposal_list_sub(entry : Burl::Proposals::Entry) : String
        case entry.state
        when "superseded" then "replaced at #{proposal_clock(entry.replaced_at)}"
        when "accepted"   then "#{proposal_trust_word(entry)} · closed #{proposal_clock(entry.closed_at)}"
        else                   "#{proposal_trust_word(entry)} · #{entry.waiting} waiting"
        end
      end

      private def draw_proposal_list_row(index : Int32) : Nil
        entry = @proposals[index]
        r = proposal_list_row_bounds(index)
        selected = index == @proposal_index
        if entry.under
          # Tucked under its copy on a rule, gray, with no copy name
          # (2332 Q1, superseded-v2: two rows must not read as two copies).
          draw_vrule(r.x.to_i - 10, r.y.to_i - 4, PROPOSAL_ROW_H - 10, Chrome.rule)
          draw_hrule(r.x.to_i - 10, r.y.to_i + 13, 8, Chrome.rule)
          if selected
            Raylib.draw_rectangle(r.x.to_i, r.y.to_i, r.width.to_i, PROPOSAL_ROW_H - 10, Chrome.selection_dim)
          end
          draw_text("arrived #{proposal_clock(entry.arrived_at)}", r.x.to_i + 6, r.y.to_i + 4, PROPOSAL_SMALL, Chrome.hint)
          draw_text(proposal_list_sub(entry), r.x.to_i + 6, r.y.to_i + 19, PROPOSAL_TINY, Chrome.hint)
          return
        end
        Raylib.draw_rectangle(r.x.to_i, r.y.to_i, r.width.to_i, r.height.to_i, Chrome.selection) if selected
        draw_text(proposal_sender(entry), r.x.to_i + 8, r.y.to_i + 5, PROPOSAL_FONT, Palette.text)
        draw_text(proposal_list_sub(entry), r.x.to_i + 8, r.y.to_i + 24, PROPOSAL_TINY, selected ? Palette.text : Chrome.hint)
      end

      private def draw_proposal_detail(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        entry = selected_proposal
        unless entry
          draw_text("Nothing has arrived from a copy yet.", x, y + 4, PROPOSAL_SMALL, Chrome.hint)
          draw_proposal_bottom_buttons(x, y, w, h, false)
          return
        end
        if proposal_settings
          draw_proposal_sender_settings(entry, x, y, w, h)
          return
        end
        closed = entry.state == "superseded"
        row = draw_proposal_header(entry, x, y, w, closed)
        row = draw_proposal_notice(x, row, w)
        row = draw_proposal_clean_box(entry, x, row, w, closed)
        row = draw_proposal_decided(x, row, w, closed)
        row = draw_proposal_waiting(x, row, w, closed)
        draw_proposal_applied(entry, x, row, w)
        draw_proposal_bottom_buttons(x, y, w, h, !closed && entry.state == "open")
      end

      private def draw_proposal_header(entry : Burl::Proposals::Entry, x : Int32, y : Int32, w : Int32,
                                       closed : Bool) : Int32
        ink = closed ? Chrome.hint : Palette.text
        if proposal_naming? && !closed
          # Name... (REVIEW 2367, proposal-sender-first): the title is a
          # text box until Enter saves it or Escape leaves it.
          draw_text("From", x, y, PROPOSAL_FONT, ink, Fonts::Face::Bold)
          bx = x + measure_text("From ", PROPOSAL_FONT, Fonts::Face::Bold)
          # The box runs up to Name..., so the tag waits until the name is in.
          bw = x + w - 136 - bx
          Raylib.draw_rectangle(bx, y - 4, bw, 22, RENAME_FIELD_BG)
          draw_thin_outline(bx, y - 4, bw, 22, find_border_color)
          draw_boxed_line_edit(proposal_name_field, "panel.proposals.name_field", {bx, y - 4, bw, 22},
            bx + 4, y, PROPOSAL_FONT)
        else
          draw_text("From #{proposal_sender_title(entry)}", x, y, PROPOSAL_FONT, ink, Fonts::Face::Bold)
          place = proposal_tag_place(entry, x, y, w, closed) { |text, size, face| measure_text(text, size, face) }
        end
        if place
          tag_ink = closed ? Chrome.hint : (proposal_trusted?(entry) ? Palette.seen_added : Chrome.error)
          draw_text(proposal_trust_tag(entry), place.x, place.y, PROPOSAL_SMALL, tag_ink)
        end
        draw_proposal_sender_buttons(entry, x, y, w) unless closed
        draw_text(proposal_header_sub(entry), x, y + 19, PROPOSAL_SMALL, Chrome.hint)
        place.try(&.bottom) || y + 38
      end

      # Where the header draws its tag ("new sender · not trusted"), its
      # width, and where the rows under the header start. The tag follows
      # the title on its line when it ends before Name..., or before the
      # column's edge for a closed arrival, which draws no buttons. A
      # longer title puts the tag on a line of its own under the words,
      # and the rows start one line lower. The block measures a string at
      # a size and a face.
      record ProposalTagPlace, x : Int32, y : Int32, w : Int32, bottom : Int32

      def proposal_tag_place(entry : Burl::Proposals::Entry, x : Int32, y : Int32, w : Int32, closed : Bool,
                             & : String, Int32, Fonts::Face -> Int32) : ProposalTagPlace
        beside = x + yield("From #{proposal_sender_title(entry)}", PROPOSAL_FONT, Fonts::Face::Bold) + 14
        tag_w = yield proposal_trust_tag(entry), PROPOSAL_SMALL, Fonts::Face::Regular
        buttons = !closed && !proposal_sender_token(entry).nil?
        limit = buttons ? proposal_sender_button_bounds(x, y, w)[0][0] : x + w
        if beside + tag_w <= limit # rule:sendertagfits
          ProposalTagPlace.new(beside, y + 2, tag_w, y + 38)
        else
          ProposalTagPlace.new(x, y + 35, tag_w, y + 54)
        end
      end

      # "scenario-2.burl · arrived 10:51 · diffed from a fork point", and a
      # closed arrival's "· replaced at 11:20 · read-only".
      def proposal_header_sub(entry : Burl::Proposals::Entry) : String
        name, _, _ = Burl::Drains.arrival_of(@db.db, entry.import_id)
        parts = [] of String
        # A key-named sender (ID1-SENDER; REVIEW 2708): "its words: maple .
        # river . seven . lamp . orbit · arrived 10:51 · was copy 3f2a". The
        # words are the key; they stand where its short fingerprint did.
        key = proposal_sender_token(entry).try { |t| t if t.starts_with?("SHA256:") }
        if key
          parts << "its words: #{link_words(key)}" # rule:senderwords
        else
          name.try { |n| parts << n }
        end
        parts << "arrived #{proposal_clock(entry.arrived_at)}"
        if key && (copy = entry.copy_id) && entry.state != "superseded"
          parts << "was copy #{copy[0, 4]}"
          return parts.join(" · ")
        end
        if entry.state == "superseded"
          parts << "replaced at #{proposal_clock(entry.replaced_at)}" << "read-only"
        else
          parts << (entry.copy_id ? "diffed from a fork point" : "diffed from a shared tree")
        end
        parts.join(" · ")
      end

      private def draw_proposal_notice(x : Int32, y : Int32, w : Int32) : Int32
        notice = proposal_notice || return y
        lines = Footer.wrap(notice, w, 3) { |s| measure_text(s, PROPOSAL_SMALL) }
        lines.each_with_index { |line, i| draw_text(line, x, y + i * 16, PROPOSAL_SMALL, Chrome.error) }
        y + lines.size * 16 + 6
      end
    end
  end
end
