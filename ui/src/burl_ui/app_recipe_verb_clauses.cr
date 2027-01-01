require "./app"

module Burl
  module UI
    # A verb note's CLAUSES list, drawn above VALUES in its VERB bar's
    # preview (plan 430; Paul, 2026-12-11, REVIEW 2468 item 9: "The clause
    # picker as drawn in 01-06"; frames clause-picker-00 to -06 on plan
    # 430).
    #
    # A verb with more than one clause previews only the clause picked:
    # VALUES asks for that clause's slots, and only its steps are
    # previewed. Until one is picked, nothing is. Each row is labeled by
    # the kind its clause's first slot takes, which tells form A's three
    # clauses apart (one item, a list, none). A verb whose clauses differ
    # only in a later slot gets the same label on two rows; telling those
    # apart was left undrawn when Paul picked this. A verb with one clause
    # shows no list and previews that clause, as it always has.
    #
    # The mark beside a row is a square, filled when picked: the frames
    # draw a round dot, and `checks.burl-gl-primitives` refuses circles,
    # which draw differently into a compositing FBO than into the window.
    @[Part("window")]
    class App
      # A clause's row, and each further line of a head that wraps.
      CLAUSE_ROW  = 24
      CLAUSE_WRAP = RUN_DOC_ROW
      # Space between the last row and VALUES.
      CLAUSE_GAP = 20
      # From the pane's left edge: the mark, the kind's label, the head.
      CLAUSE_MARK_DX  =  14
      CLAUSE_MARK_W   =  10
      CLAUSE_LABEL_DX =  32
      CLAUSE_HEAD_DX  = 160

      CLAUSE_HINT = "This verb has %d clauses. Pick one to give it values."

      # The open verb note's clauses, in the note's order.
      def recipe_verb_clauses : Array(BurlRecipe::Signature)
        none = [] of BurlRecipe::Signature
        id = @body_note_id || return none
        recipe_vocabulary(id, @body_editor.text).verb_notes[id]?.try(&.clauses) || none
      end

      # Which clause the preview is of: the only one, or the one picked.
      # Nil while a verb with several has none picked, or the one picked
      # is gone because the note was edited.
      def recipe_verb_clause : Int32?
        clauses = recipe_verb_clauses
        return (clauses.empty? ? nil : 0) if clauses.size == 1
        picked = recipe_run_state.try(&.verb_clause) || return nil
        picked < clauses.size ? picked : nil
      end

      # Whether the CLAUSES list shows: more than one clause.
      def recipe_verb_picker? : Bool
        recipe_verb_clauses.size > 1
      end

      # A clause's label: the kind its first slot takes, as a person says
      # it ("one task", "tasks", and "no tasks" for the clause for an empty
      # list, as frame clause-picker-04 draws it).
      def self.clause_label(clause : BurlRecipe::Signature) : String
        slot = clause.slots.first? || return ""
        kind = slot.kind
        word = kind.to_s.downcase
        return "no #{word}" if slot.empty
        kind.set? || kind.text? || kind.date? ? word : "one #{word}"
      end

      # Pick clause `index` and preview it, keeping the values typed under
      # any slot name the clauses share.
      def recipe_verb_pick_clause!(index : Int32) : Nil
        return unless recipe_verb_bar? && recipe_verb_picker?
        state = recipe_run_state || return
        return unless state.panel.preview?
        blur_recipe_verb_value!(keep: true)
        state.verb_clause = index.clamp(0, recipe_verb_clauses.size - 1)
        recipe_verb_preview!
      end

      # The script's way to pick: the first clause, or the one after the
      # one picked, round to the first.
      def recipe_verb_clause_next! : Nil
        count = recipe_verb_clauses.size
        return if count < 2
        at = recipe_verb_clause
        recipe_verb_pick_clause!(at ? (at + 1) % count : 0)
      end

      # Each row's head, wrapped to the room after the label column.
      private def recipe_verb_clause_heads : Array(Array(String))
        room = @body_pane_width - CLAUSE_HEAD_DX - RUN_PAD
        recipe_verb_clauses.map { |c| recipe_run_wrap(c.pattern, room) }
      end

      # How far the list pushes VALUES down: none for a verb with one
      # clause.
      def recipe_verb_clauses_h : Int32
        return 0 unless recipe_verb_picker?
        RUN_DOC_ROW + recipe_verb_clause_heads.sum { |h| CLAUSE_ROW + (h.size - 1) * CLAUSE_WRAP } + CLAUSE_GAP
      end

      # Each row's box, `{x, y, w, h}`, under the CLAUSES label at `top`.
      def recipe_verb_clause_boxes(top : Int32) : Array({Int32, Int32, Int32, Int32})
        boxes = [] of {Int32, Int32, Int32, Int32}
        return boxes unless recipe_verb_picker?
        y = top + RUN_DOC_ROW
        recipe_verb_clause_heads.each do |head|
          h = CLAUSE_ROW + (head.size - 1) * CLAUSE_WRAP
          boxes << {@body_pane_x + 5, y, @body_pane_width - 10, h}
          y += h
        end
        boxes
      end

      # A click on a row picks its clause. True when it was one.
      def recipe_verb_clause_clicked!(px : Int32, py : Int32, top : Int32) : Bool
        index = recipe_verb_clause_boxes(top).index { |x, y, w, h| px >= x && px < x + w && py >= y && py < y + h }
        return false unless index
        recipe_verb_pick_clause!(index)
        true
      end

      # The list as the manifest reads it: `(x)` marks the clause picked.
      def recipe_verb_clause_lines : Array(String)
        return [] of String unless recipe_verb_picker?
        picked = recipe_verb_clause
        lines = ["CLAUSES"]
        recipe_verb_clauses.each_with_index do |clause, i|
          lines << "#{i == picked ? "(x)" : "( )"} #{App.clause_label(clause)}  #{clause.pattern}"
        end
        lines << CLAUSE_HINT % recipe_verb_clauses.size unless picked
        lines
      end

      private def draw_recipe_verb_clauses(top : Int32) : Nil
        return unless recipe_verb_picker?
        x = @body_pane_x + RUN_PAD
        draw_text("CLAUSES", x, top, MENU_FONT_SIZE, link_picker_detail_color)
        picked = recipe_verb_clause
        heads = recipe_verb_clause_heads
        boxes = recipe_verb_clause_boxes(top)
        recipe_verb_clauses.each_with_index do |clause, i|
          bx, by, bw, bh = boxes[i]
          on = i == picked
          Raylib.draw_rectangle(bx, by, bw, bh, RUN_NEXT_BAND) if on
          ty = by + (CLAUSE_ROW - MENU_FONT_SIZE) // 2
          mx, my = @body_pane_x + CLAUSE_MARK_DX, by + (CLAUSE_ROW - CLAUSE_MARK_W) // 2
          if on
            Raylib.draw_rectangle(mx, my, CLAUSE_MARK_W, CLAUSE_MARK_W, RUN_NEXT)
          else
            Raylib.draw_rectangle(mx, my, CLAUSE_MARK_W, CLAUSE_MARK_W, VERB_FIELD_BG)
            draw_thin_outline(mx, my, CLAUSE_MARK_W, CLAUSE_MARK_W, Chrome.border_quiet)
          end
          label = App.clause_label(clause)
          lx = @body_pane_x + CLAUSE_LABEL_DX
          if on
            draw_text(label, lx, ty, MENU_FONT_SIZE, RUN_NEXT, Fonts::Face::Bold)
          else
            draw_text(label, lx, ty, MENU_FONT_SIZE, link_picker_detail_color)
          end
          heads[i].each_with_index do |piece, k|
            draw_text(piece, @body_pane_x + CLAUSE_HEAD_DX, ty + k * CLAUSE_WRAP, MENU_FONT_SIZE, Chrome.ink)
          end
        end
        unless picked
          draw_text(CLAUSE_HINT % recipe_verb_clauses.size, x, top + recipe_verb_clauses_h, MENU_FONT_SIZE,
            link_picker_detail_color)
        end
      end
    end
  end
end
