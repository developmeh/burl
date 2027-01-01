require "./order_moves"

module Burl
  module UI
    # The proposal pane's detail below its header (plan 280, MR-PANE, note
    # 1068): the clean box, what was decided, what waits, and what applied.
    # Reads only, as `app_proposals_draw.cr`; a button calls a method of
    # `app_proposals.cr`.
    @[Part("window")]
    class App
      PROPOSAL_MOVED_INK   = Raylib::Color.new(r: 26, g: 95, b: 180, a: 255)
      PROPOSAL_ORDER_LINES = 20

      private def proposal_button(x : Int32, y : Int32, w : Int32, label : String) : Bool
        Raygui.button(Raylib::Rectangle.new(x: x.to_f32, y: y.to_f32, width: w.to_f32,
          height: PROPOSAL_BUTTON_H.to_f32), label) != 0
      end

      # "Its clean changes are already in your notebook", with Show them
      # and Undo them; a closed arrival says where to answer instead.
      private def draw_proposal_clean_box(entry : Burl::Proposals::Entry, x : Int32, y : Int32, w : Int32,
                                          closed : Bool) : Int32
        if closed
          draw_thin_outline(x - 4, y, w + 8, 46, Chrome.border_quiet)
          draw_text("Replaced by the #{proposal_clock(entry.replaced_at)} arrival. To answer what is still",
            x + 4, y + 8, PROPOSAL_SMALL + 1, Chrome.hint)
          draw_text("waiting, select #{proposal_sender(entry)} in the list.", x + 4, y + 26, PROPOSAL_SMALL + 1, Chrome.hint)
          return y + 58
        end
        # REVIEW 1045's trusted-policy frame, when the policy decided every
        # item and nothing waited for a person (burl-coordinator, 2026-12-08).
        if proposal_policy_finished?(entry)
          draw_thin_outline(x - 4, y, w + 8, 46, Chrome.border_quiet)
          draw_text("Everything applied when it arrived.", x + 4, y + 8, PROPOSAL_SMALL + 1, Palette.text)
          @actions["proposal-undo-arrival"].call if proposal_button(x + w - 88, y + 18, 84, "Undo it")
          return y + 58
        end
        draw_thin_outline(x - 4, y, w + 8, 64, Chrome.border_quiet)
        draw_text("Its clean changes are already in your notebook:", x + 4, y + 8, PROPOSAL_SMALL + 1, Palette.text)
        draw_text(proposal_counts(entry), x + 4, y + 26, PROPOSAL_SMALL, Chrome.hint)
        @actions["proposal-show-applied"].call if proposal_button(x + w - 176, y + 34, 82, "Show them")
        @actions["proposal-undo-arrival"].call if proposal_button(x + w - 88, y + 34, 84, "Undo them")
        y + 86
      end

      # "3 note change(s), 4 block change(s)", as the preview counts them.
      def proposal_counts(entry : Burl::Proposals::Entry) : String
        _, notes, blocks = Burl::Drains.arrival_of(@db.db, entry.import_id)
        return "" unless notes && blocks
        "#{notes} note change(s), #{blocks} block change(s)"
      end

      private def proposal_section(label : String, count : Int32, open : Bool, x : Int32, y : Int32) : Int32
        draw_text("#{open ? "v" : ">"} #{label} (#{count})", x, y, PROPOSAL_TINY, Chrome.hint)
        y + 22
      end

      private def draw_proposal_decided(x : Int32, y : Int32, w : Int32, closed : Bool) : Int32
        return y if proposal_decided.empty?
        y = proposal_section(closed ? "DECIDED HERE" : proposal_decided_heading, proposal_decided.size, true, x, y)
        proposal_decided.each do |d|
          label = d.block_stable_id == d.note_stable_id ? "place" : proposal_kind_label(d.kind, d.block_stable_id)
          draw_text(label, x, y, PROPOSAL_SMALL + 1, Chrome.hint)
          draw_text(d.note_title || "(a note no longer here)", x + 50, y, PROPOSAL_FONT, Palette.text)
          draw_text(proposal_decided_line(d), x + 50, y + 18, PROPOSAL_SMALL, Chrome.hint)
          if !closed && proposal_button(x + w - 84, y - 2, 84, "Undo")
            proposal_undo!(d.id)
            return y
          end
          y += 46
        end
        y + 6
      end

      # One section (burl-coordinator, 2026-12-08): "DECIDED BY YOUR POLICY"
      # when the policy decided every row (REVIEW 1045's trusted-policy
      # frame), "DECIDED" when a person answered any; each row says who.
      def proposal_decided_heading : String
        proposal_decided.all? { |d| proposal_policy_name(d.decided_by) } ? "DECIDED BY YOUR POLICY" : "DECIDED"
      end

      # Whether the arrival shows REVIEW 1045's "Everything applied when it
      # arrived." box: closed, and every item decided by the policy.
      def proposal_policy_finished?(entry : Burl::Proposals::Entry) : Bool
        entry.state == "accepted" && !proposal_decided.empty? && proposal_decided.all? { |d| proposal_policy_name(d.decided_by) }
      end

      # "Theirs, 10:55", "Theirs, by an agent (burl-mcp), 11:02", or for a
      # row a policy decided, "took theirs (sender wins): THEIRS" (REVIEW
      # 1045, the trusted-policy frame).
      def proposal_decided_line(d : Burl::Conflicts::Decided) : String
        if policy = proposal_policy_name(d.decided_by)
          took = d.resolution == "theirs" ? "took theirs" : "took mine"
          value = proposal_decided_value(d.id)
          return value ? "#{took} (#{policy}): #{value}" : "#{took} (#{policy})"
        end
        side = d.resolution == "theirs" ? "Theirs" : (d.resolution == "edited" ? "Edited" : "Mine")
        by = d.decided_by == "agent" ? ", by an agent (burl-mcp)" : ""
        "#{side}#{by}, #{proposal_clock(d.resolved_at)}"
      end

      # "sender wins", "home wins" or "primary machine" for a row a policy
      # decided; nil for a person's or an agent's answer.
      def proposal_policy_name(decided_by : String?) : String?
        case decided_by
        when "sender_wins" then "sender wins"
        when "home_wins"   then "home wins"
        when "primary"     then "primary machine"
        end
      end

      def proposal_kind_label(kind : String?, block_sid : String) : String
        case kind
        when Burl::Conflicts::ORDER_KIND then "order"
        when "attachment"                then "file"
        else                                  "line"
        end
      end

      private def draw_proposal_waiting(x : Int32, y : Int32, w : Int32, closed : Bool) : Int32
        rows = proposal_waiting
        return y if rows.empty?
        y = proposal_section(closed ? "WAITING WHEN REPLACED" : "WAITING FOR YOU", rows.size, true, x, y)
        rows.each { |row| y = draw_proposal_item(row, x, y, w, closed) }
        y + 4
      end

      private def draw_proposal_item(row : Burl::Conflicts::Pending, x : Int32, y : Int32, w : Int32,
                                     closed : Bool) : Int32
        label = row.scalar? ? "place" : proposal_kind_label(row.kind, row.block_stable_id)
        draw_text(label, x, y, PROPOSAL_SMALL + 1, Chrome.hint)
        title = row.note_title || "(a note no longer here)"
        draw_text(title, x + 50, y, PROPOSAL_FONT, Palette.text)
        held = proposal_held_mark(row)
        held.try { |mark| draw_text(mark, x + 64 + measure_text(title, PROPOSAL_FONT), y + 2, PROPOSAL_SMALL, Chrome.error) }
        y += 18
        if row.order?
          draw_text("both sides moved its lines, each differently", x + 50, y, PROPOSAL_SMALL, Chrome.hint)
          y = draw_proposal_order_card(row, x + 46, y + 22, w - 46)
        else
          draw_text(proposal_sides_line(row),
            x + 50, y, PROPOSAL_SMALL, Chrome.hint)
          y += 18
          also = proposal_also_changed_by(row)
          if also && !closed
            draw_text("also changed by: #{proposal_sender_of(also)} (waiting there)", x + 50, y, PROPOSAL_SMALL, Chrome.error)
            y += 18
          end
        end
        return y + 16 if closed
        draw_proposal_item_buttons(row, x + 50, y + 4)
      end

      # What a waiting item says of its two sides, their hidden ids left out.
      def proposal_sides_line(row : Burl::Conflicts::Pending) : String
        "theirs: #{first_line(BodyDisplay.strip(row.theirs_text))} | yours: #{first_line(BodyDisplay.strip(row.mine_text || ""))}"
      end

      private def first_line(text : String) : String
        text.lines.first? || ""
      end

      # "archived here" or "in Deleted here" for an item whose note is held
      # at home (#538; REVIEW 2332, the held-note frame): an edit the copy
      # made there waits, and so does a line both sides changed.
      def proposal_held_mark(row : Burl::Conflicts::Pending) : String?
        notes = Burl::Notes.new(@db.db)
        note = notes.resolve_stable_id(row.note_stable_id).try { |id| notes.find(id) } || return nil
        return nil unless note.archived? || note.deleted?
        note.deleted? ? "in Deleted here" : "archived here"
      end

      def proposal_sender_of(import_id : String) : String
        @proposals.find { |e| e.import_id == import_id }.try { |e| proposal_sender(e) } || "another copy"
      end

      private def draw_proposal_item_buttons(row : Burl::Conflicts::Pending, x : Int32, y : Int32) : Int32
        if proposal_button(x, y, 60, "Mine")
          proposal_answer!(row.id, Burl::Conflicts::Resolution::Mine)
        elsif proposal_button(x + 66, y, 66, "Theirs")
          proposal_answer!(row.id, Burl::Conflicts::Resolution::Theirs)
        elsif !(row.scalar? || row.order? || row.attachment?) && proposal_button(x + 138, y, 66, "Edit...")
          proposal_edit!(row.id)
        end
        y + PROPOSAL_BUTTON_H + 20
      end

      # The order card (I3; REVIEW 2332 item 2): before, yours and theirs,
      # side by side, the lines each side moved in blue. Past
      # `PROPOSAL_ORDER_LINES` lines the box ends with how many more.
      private def draw_proposal_order_card(row : Burl::Conflicts::Pending, x : Int32, y : Int32, w : Int32) : Int32
        base = BodyDisplay.strip(row.base_text || "").lines
        mine = BodyDisplay.strip(row.mine_text || "").lines
        theirs = BodyDisplay.strip(row.theirs_text).lines
        shown = {[base.size, mine.size, theirs.size].max, PROPOSAL_ORDER_LINES}.min
        box_h = 34 + shown * 19
        Raylib.draw_rectangle(x, y - 12, w, box_h, Palette.background)
        draw_thin_outline(x, y - 12, w, box_h, Chrome.border_quiet)
        col_w = (w - 16) // 3
        {base, mine, theirs}.each_with_index do |side, i|
          moved = i.zero? ? Set(Int32).new : OrderMoves.moved(base, side)
          cx = x + 8 + i * col_w
          draw_text({"BEFORE", "YOURS", "THEIRS"}[i], cx, y - 4, PROPOSAL_TINY, Chrome.hint)
          side.first(shown).each_with_index do |line, j|
            face = moved.includes?(j) ? Fonts::Face::Bold : Fonts::Face::Regular
            ink = moved.includes?(j) ? PROPOSAL_MOVED_INK : Palette.text
            fitted = Footer.truncate(line, col_w - 10) { |s| measure_text(s, PROPOSAL_SMALL + 1, face) }
            draw_text(fitted, cx, y + 14 + j * 19, PROPOSAL_SMALL + 1, ink, face)
          end
          more = side.size - shown
          draw_text("+#{more} more", cx, y + 14 + shown * 19, PROPOSAL_TINY, Chrome.hint) if more > 0
        end
        y - 12 + box_h + 10
      end

      private def draw_proposal_applied(entry : Burl::Proposals::Entry, x : Int32, y : Int32, w : Int32) : Nil
        _, notes, blocks = Burl::Drains.arrival_of(@db.db, entry.import_id)
        open = proposal_applied_open?
        label = "#{open ? "v" : ">"} APPLIED WHEN IT ARRIVED"
        label += " (#{notes + blocks})" if notes && blocks
        draw_text(label, x, y, PROPOSAL_TINY, Chrome.hint)
        return unless open
        y += 22
        unless applied = proposal_applied
          draw_text("no longer kept", x, y, PROPOSAL_SMALL, Chrome.hint)
          return
        end
        applied.each do |a|
          draw_text("#{a.kind}  #{a.title}", x + 10, y, PROPOSAL_SMALL, Palette.text)
          y += 18
        end
      end

      private def draw_proposal_bottom_buttons(x : Int32, y : Int32, w : Int32, h : Int32, open : Bool) : Nil
        by = y + h - PROPOSAL_BUTTON_H - 12
        if open
          @actions["proposal-rest-theirs"].call if proposal_button(x, by, 150, "Theirs for the rest")
          @actions["proposal-rest-mine"].call if proposal_button(x + 158, by, 140, "Mine for the rest")
        end
        @actions["proposal-close"].call if proposal_button(x + w - 104, by, 104, "Close")
      end
    end
  end
end
