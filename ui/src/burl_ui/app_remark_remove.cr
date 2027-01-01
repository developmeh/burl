require "./app"

module Burl
  module UI
    # Plan 185, removing a remark (ADR-0052's amendment of 2026-10-07):
    # frames R0-R9 (R3 withdrawn) and O1, with Paul's answers of
    # 2026-10-06 --
    #
    # - **One press removes**, no confirmation; the word "remove", shown
    #   on hover at the right end of the remark's time row (R1, R2).
    # - **Undo stays in place** as one row, "remark removed - undo", until
    #   the card closes, the note is left or the session ends (R4). A
    #   line's last remark keeps its card, titled "new remark", so the undo
    #   has somewhere to live (R5).
    # - **Refused where every write is**: an archived note, a file another
    #   process holds; the footer says so in the chrome's error ink (R7).
    # - **A removal made elsewhere** (a drain, another burl, an agent on
    #   this file) is counted in the footer, "1 remark removed elsewhere"
    #   (R9). If the remark's card is open when the removal is found, the
    #   remark keeps an undo row in place, "removed elsewhere - undo",
    #   until the card closes, exactly as the session's own removal does
    #   (X1, Paul, 2026-11-16, REVIEW 1328 item 3). If the card is closed,
    #   the footer is all there is.
    # - **The orphan row** in CONTEXT gains the same travelling "remove"
    #   before its session-only `[x]`, and the undo takes the row's place
    #   until the note is left (O1).
    #
    # The removal is the backend's (`Notes#remove_annotation`), so it
    # travels; what lives here is the session's view of it -- which undo
    # rows are showing -- and none of that is written anywhere.
    @[Part("window")]
    class App
      REMARK_REMOVE       = "remove"
      REMARK_REMOVED      = "remark removed - "
      REMARK_REMOVED_ELSE = "removed elsewhere - "
      REMARK_UNDO         = "undo"
      REMARK_REMOVE_HOVER = "remove this remark from every copy of the notebook - undo stays on the card until it closes"
      ORPHAN_REMOVE_HOVER = "remove this remark from every copy - its line is already gone"
      # The control's inset from the card's inner edge, and the least room
      # between it and the time label; with less, it is not drawn (the
      # hover count's D1 rule, R8).
      REMARK_REMOVE_PAD = 8

      # One remark's rows in an open card, by the card's row index: a live
      # remark's time row and text rows, or one undo row.
      # `time_row` is the row "remove" is drawn on: the last of an agent's meta rows,
      # which is short, where its name row may fill the card.
      record CardRemark, remark_id : String, first : Int32, rows : Int32, undo : Bool, time_row : Int32

      # A remove or undo control as drawn last frame, for the press.
      enum RemarkActKind
        Remove
        Undo
        OrphanRemove
        OrphanUndo
      end

      record RemarkAct, kind : RemarkActKind, remark_id : String, line_id : String?,
        x : Int32, y : Int32, w : Int32, h : Int32 do
        def covers?(px : Int32, py : Int32) : Bool
          px >= x && px < x + w && py >= y && py < y + h
        end
      end

      # Session-only: remarks removed from a card whose undo row is
      # showing, remark id to line id; and orphans removed from CONTEXT
      # whose undo row stands in their place. Both belong to one note.
      @remark_undo = {} of String => String
      # Those of `@remark_undo` that another writer removed (X1): the same
      # undo row, worded "removed elsewhere".
      @elsewhere_undo = Set(String).new
      @orphan_undo = Set(String).new
      @remark_undo_note : Int64? = nil
      # This layout's remark ranges, per open card's line.
      @card_remarks = {} of String => Array(CardRemark)
      # This frame's drawn controls, body and CONTEXT.
      @drawn_remark_acts = [] of RemarkAct
      # The footer's words while the pointer is on a control.
      @remark_act_hover : String? = nil
      # R9: the open note's remarks that were present at the last refresh.
      @present_remarks = Set(String).new
      @present_remarks_note : Int64? = nil

      # --- the session's undo rows ----------------------------------------

      def remark_undo_showing?(remark_id : String) : Bool
        @remark_undo.has_key?(remark_id)
      end

      def orphan_undo_showing?(remark_id : String) : Bool
        @orphan_undo.includes?(remark_id)
      end

      # A card closing takes its undo rows with it (Paul: "until the card
      # closes"); the removal stands.
      private def forget_card_undo!(line_id : String) : Nil
        @remark_undo.reject! { |_, line| line == line_id }
        @elsewhere_undo.select! { |id| @remark_undo.has_key?(id) }
      end

      # Leaving the note takes every undo row of it.
      private def forget_undo_unless_note!(note_id : Int64?) : Nil
        return if note_id == @remark_undo_note
        @remark_undo.clear
        @elsewhere_undo.clear
        @orphan_undo.clear
        @remark_undo_note = note_id
      end

      # --- R9: removed by another copy -------------------------------------

      # Called by `#refresh_body_remarks!` with every remark of the open
      # note, removed ones included. A remark present at the last refresh
      # of the same note and removed now, which this session did not
      # remove, came from elsewhere -- a drain, or another burl on the file.
      def note_present_remarks!(remarks : Array(Burl::Annotations::Annotation)) : Nil
        note = @body_note_id
        forget_undo_unless_note!(note)
        present = remarks.reject(&.removed?).map(&.stable_id).to_set
        if note && note == @present_remarks_note
          elsewhere = remarks.select do |r|
            r.removed? && @present_remarks.includes?(r.stable_id) &&
              !@remark_undo.has_key?(r.stable_id) && !@orphan_undo.includes?(r.stable_id)
          end
          # X1: a removed remark whose card is open keeps an undo row.
          elsewhere.each do |r|
            next if r.retired? || !remark_card_open?(r.line_stable_id)
            @remark_undo[r.stable_id] = r.line_stable_id
            @elsewhere_undo << r.stable_id
          end
          say_status!(Footer.removed_elsewhere(elsewhere.size)) unless elsewhere.empty?
        end
        # A remark restored by another writer while its undo row showed is
        # live again: its row goes, and a later removal of it counts anew.
        @remark_undo.reject! { |id, _| present.includes?(id) }
        @elsewhere_undo.select! { |id| @remark_undo.has_key?(id) }
        @present_remarks = present
        @present_remarks_note = note
      end

      # --- card rows -------------------------------------------------------

      # The remarks a card lists: the line's live ones and the ones this
      # session removed whose undo row is still showing, in time order.
      def card_remarks_of(remarks : Array(Burl::Annotations::Annotation)) : Array(Burl::Annotations::Annotation)
        remarks.select { |r| !r.removed? || remark_undo_showing?(r.stable_id) }
      end

      # The one row a removed remark takes in its card: R4's for this
      # session's removal, worded "removed elsewhere" for another
      # writer's (X1).
      private def remark_undo_spans(remark_id : String) : Array(StyledSpan)
        [StyledSpan.new(remark_undo_label(remark_id), Palette.muted, EMBED_HEADER_SIZE),
         StyledSpan.new(REMARK_UNDO, Palette.link, EMBED_HEADER_SIZE)]
      end

      private def remark_undo_label(remark_id : String) : String
        @elsewhere_undo.includes?(remark_id) ? REMARK_REMOVED_ELSE : REMARK_REMOVED
      end

      private def note_card_remarks!(line_id : String, ranges : Array(CardRemark)) : Nil
        @card_remarks[line_id] = ranges
      end

      private def forget_card_remarks! : Nil
        @card_remarks.clear
      end

      # --- drawing ---------------------------------------------------------

      # The remark under the pointer in this card, by its rows as laid out
      # this frame: a live remark only, since an undo row has no hover.
      private def hovered_card_remark(line_id : String, left : Int32, width : Int32,
                                      row_y : Proc(Int32, Int32)) : CardRemark?
        px, py = remark_pointer
        return nil unless px >= left && px < left + width
        (@card_remarks[line_id]? || [] of CardRemark).find do |c|
          next false if c.undo
          top = row_y.call(c.first) - 2
          py >= top && py < top + c.rows * ROW_HEIGHT
        end
      end

      # The pointer, or the position a script pinned in its place.
      private def remark_pointer : {Int32, Int32}
        @body_pointer_pinned || {Raylib.get_mouse_x, Raylib.get_mouse_y}
      end

      # A hovered remark's row, tinted in the line-mark tint (R1): the
      # band span is the row's first.
      private def tinted_card_line(line : StyledLine) : StyledLine
        spans = line.spans.map_with_index { |s, i| i.zero? ? s.copy_with(color: Palette.embed_band_mark) : s }
        StyledLine.new(spans, line.indent)
      end

      # "remove" at the right end of a hovered remark's time row, muted;
      # under the pointer, link ink with an underline, and the footer names
      # the act (R2). Not drawn when it would not clear the time label by
      # `REMARK_REMOVE_PAD` (R8).
      private def draw_remark_remove(c : CardRemark, line_id : String, label : String,
                                     left : Int32, width : Int32, y : Int32) : Nil
        size = EMBED_HEADER_SIZE
        w = measure_text(REMARK_REMOVE, size)
        x = left + width - REMARK_REMOVE_PAD - w
        return if x < left + EMBED_TEXT_X + measure_text(label, size) + REMARK_REMOVE_PAD
        act = RemarkAct.new(RemarkActKind::Remove, c.remark_id, line_id, x, y - 2, w, ROW_HEIGHT)
        draw_remark_control(act, REMARK_REMOVE, size, y, REMARK_REMOVE_HOVER)
        record_region("body.remark_remove", act.x, act.y, act.w, act.h)
      end

      # "undo" on an undo row, always in link ink and underlined (R4).
      private def draw_remark_undo(c : CardRemark, line_id : String, left : Int32, y : Int32) : Nil
        size = EMBED_HEADER_SIZE
        x = left + EMBED_TEXT_X + measure_text(remark_undo_label(c.remark_id), size)
        w = measure_text(REMARK_UNDO, size)
        act = RemarkAct.new(RemarkActKind::Undo, c.remark_id, line_id, x, y - 2, w, ROW_HEIGHT)
        @drawn_remark_acts << act
        Raylib.draw_rectangle(x, y + size + 1, w, 1, Palette.link)
        record_region("body.remark_undo", act.x, act.y, act.w, act.h)
      end

      # One control: muted at rest, link ink and underlined under the
      # pointer, which also puts `hover` in the footer.
      private def draw_remark_control(act : RemarkAct, text : String, size : Int32, y : Int32,
                                      hover : String) : Nil
        @drawn_remark_acts << act
        on = act.covers?(*remark_pointer)
        draw_text(text, act.x, y, size, on ? Palette.link : Palette.muted)
        return unless on
        Raylib.draw_rectangle(act.x, y + size + 1, act.w, 1, Palette.link)
        @remark_act_hover = hover
      end

      # A control drawn elsewhere (CONTEXT's undo row), recorded here.
      private def note_drawn_remark_act!(act : RemarkAct) : Nil
        @drawn_remark_acts << act
      end

      private def reset_drawn_remark_acts! : Nil
        @drawn_remark_acts.clear
        @remark_act_hover = nil
      end

      # Ahead in `#footer_file_details`' chain: the pointer's, right now.
      def remark_act_hover_text : String?
        @remark_act_hover
      end

      # --- presses ---------------------------------------------------------

      # The control under the pointer, by the controls as drawn last frame.
      def remark_act_at(px : Int32, py : Int32) : RemarkAct?
        @drawn_remark_acts.find(&.covers?(px, py))
      end

      # A press in the body's edit view on a card's "remove" or "undo":
      # answered, and its hold consumed, on `ClickRemarkAdd`'s terms -- the
      # caret stays, and the hold is not a drag (burl-ff's F1). False for
      # every other pixel, which the press table then routes as before.
      def answer_remark_act_press?(px : Int32, py : Int32) : Bool
        act = remark_act_at(px, py) || return false
        return false unless act.kind.remove? || act.kind.undo?
        press_remark_act!(act)
        consume_body_press!
        true
      end

      # A press on a control: one press, no confirmation (question 1).
      def press_remark_act!(act : RemarkAct) : Nil
        case act.kind
        in RemarkActKind::Remove       then remove_remark!(act.remark_id, act.line_id)
        in RemarkActKind::Undo         then undo_remark!(act.remark_id)
        in RemarkActKind::OrphanRemove then remove_orphan!(act.remark_id)
        in RemarkActKind::OrphanUndo   then undo_orphan!(act.remark_id)
        end
      end

      def remove_remark!(remark_id : String, line_id : String?) : Nil
        return unless remark_write("removed") { @notes.remove_annotation(remark_id) }
        @remark_undo[remark_id] = line_id if line_id
        refresh_body_remarks!
      end

      def undo_remark!(remark_id : String) : Nil
        return unless remark_write("restored") { @notes.restore_annotation(remark_id) }
        @remark_undo.delete(remark_id)
        @elsewhere_undo.delete(remark_id)
        refresh_body_remarks!
      end

      def remove_orphan!(remark_id : String) : Nil
        return unless remark_write("removed") { @notes.remove_annotation(remark_id) }
        @orphan_undo << remark_id
        refresh_body_remarks!
      end

      def undo_orphan!(remark_id : String) : Nil
        return unless remark_write("restored") { @notes.restore_annotation(remark_id) }
        @orphan_undo.delete(remark_id)
        refresh_body_remarks!
      end

      # The write, refused as every write is (R7): the footer says why in
      # the error ink and nothing changes. `SQLite3::Exception` is the busy
      # file's `Burl::WriteRefused`, as the add's F4 arm catches it; it now
      # arrives at once rather than after the 5 s in-frame wait the add
      # and this both used to make (burl-ff, note 379).
      private def remark_write(verb : String, &) : Bool
        # Refuses at once on a held lock, so the window keeps drawing and
        # the refusal shows on the next frame (burl-ff, note 379).
        Burl::WriteTransaction.with_busy_timeout(0) { yield }
        # A removal or undo is a write the tail has to take in, as every
        # other write here arms it; lane-annremove left this out.
        @tail_autosaver.edited
        true
      rescue ex : Burl::Annotations::Error
        say_refusal!("remark not #{verb}: #{ex.message.to_s.includes?("archived") ? "the note is archived" : ex.message}")
        false
      rescue ex : Burl::NewerFileRefused | Burl::UnknownSchemaRefused | Burl::HeldElsewhereRefused
        say_refusal!("remark not #{verb}: #{ex.message}")
        false
      rescue SQLite3::Exception
        say_refusal!("remark not #{verb}: the file is busy - nothing changed")
        false
      end

      # --- scripts ---------------------------------------------------------

      # The removal's script steps, in their own method so
      # `#run_script_step` stays under ameba's complexity bound:
      # `remark-remove:row:k`, `remark-undo:row:k`, `orphan-remove:k`,
      # `orphan-undo:k` and `remote-remark-remove:row:k`.
      private def run_remark_remove_step?(step : String) : Bool
        name, _, args = step.partition(':')
        a, _, b = args.partition(':')
        case name
        when "remark-remove"        then script_remark_act!(false, a.to_i, b.to_i)
        when "remark-undo"          then script_remark_act!(true, a.to_i, b.to_i)
        when "orphan-remove"        then script_orphan_act!(false, a.to_i)
        when "orphan-undo"          then script_orphan_act!(true, a.to_i)
        when "remote-remark-remove" then script_remote_remark_remove!(a.to_i, b.to_i)
        else                             return false
        end
        true
      end

      # `remark-remove:row:k` / `remark-undo:row:k`: the press on the k-th
      # remark (or undo row) of line `row`'s open card, as a click does. A
      # script cannot click a card in EditBody, for `#script_remark_toggle!`'s
      # reason.
      def script_remark_act!(undo : Bool, row : Int32, k : Int32) : Nil
        line_id = (row >= 0 && row < @body_editor.line_count) ? @body_editor.line_id(row) : nil
        line_id || return
        id = @body_note_id || return
        remarks = card_remarks_of(@notes.annotations(id, include_removed: true).reject(&.retired?)
          .select { |a| a.line_stable_id == line_id })
        target = remarks.select { |a| a.removed? == undo }[k]? || return
        undo ? undo_remark!(target.stable_id) : remove_remark!(target.stable_id, line_id)
      end

      # `orphan-remove:k` / `orphan-undo:k`: the k-th orphan row's control.
      def script_orphan_act!(undo : Bool, k : Int32) : Nil
        id = @body_note_id || return
        orphans = @notes.annotations(id, include_removed: true).select(&.retired?)
          .select { |a| undo ? (a.removed? && orphan_undo_showing?(a.stable_id)) : !a.removed? }
        target = orphans[k]? || return
        undo ? undo_orphan!(target.stable_id) : remove_orphan!(target.stable_id)
      end

      # `remote-remark-remove:row:k`: another copy's removal of the k-th
      # live remark of line `row`, written straight through a second
      # connection and telling this app nothing -- the frame's external
      # change poll is what finds it, as it finds a drain (R9).
      def script_remote_remark_remove!(row : Int32, k : Int32) : Nil
        line_id = (row >= 0 && row < @body_editor.line_count) ? @body_editor.line_id(row) : nil
        line_id || return
        id = @body_note_id || return
        live = @notes.annotations(id).reject(&.retired?).select { |a| a.line_stable_id == line_id }
        target = live[k]? || return
        other = Burl::Database.open(@db.path)
        begin
          Burl::Notes.new(other.db).remove_annotation(target.stable_id)
        ensure
          other.close
        end
      end
    end
  end
end
