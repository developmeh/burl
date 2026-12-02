require "./app"

module Burl
  module UI
    # Write conflicts answered in search results (plan 2052 S6, REVIEW 2055
    # item 9). Paul chose B: results have no second state. A conflict hit
    # carries the gutter's mark and triangle, and a press on them unfolds
    # that hit's card under it, answered in place as in the note. A press
    # anywhere else on a hit still opens the note, under the 2026-09-10
    # rule ("clicking in a search is a filter, clicking in a note edits
    # the note"), and opens it at the line with the card unfolded.
    #
    # The card is `#conflict_card_lines`' card, so the words and the
    # choices are the note's. Its rows are emitted by the results producer
    # under the hit, for `app_reading_remarks.cr`'s reason, and its choices
    # are drawn over them each frame.
    class App
      # The hit whose card is unfolded: its note and its line.
      @results_card_at : {Int64, Int32}? = nil
      # From the last results production, kept with the memo it came from:
      # each conflict hit's drawn row and address, and the unfolded card's
      # first row, rows, choices, block and versions.
      @results_conflict_rows = {} of Int32 => {Int64, Int32}
      @results_card : {Int32, Array(StyledLine), Array(ConflictChoiceRow)}? = nil
      @results_card_block : String? = nil
      @results_card_versions = [] of Burl::WriteConflicts::Pending

      # A row under a card: no address, so a press on it opens nothing.
      RESULTS_CARD_ROW = SearchResults::Row.new(kind: SearchResults::Kind::Blank, text: "")

      # The results memo's entry for the unfolded card.
      def results_conflicts_key : String
        (at = @results_card_at) ? "#{at[0]}:#{at[1]}" : ""
      end

      # Before the results producer lays a document out.
      def arm_results_conflicts! : Nil
        @results_conflict_rows = {} of Int32 => {Int64, Int32}
        @results_card = nil
      end

      # After a conflict hit was laid out on drawn row `row`: its mark is
      # recorded, and when its card is the unfolded one the card's rows
      # follow it, each an inert row of the click table.
      def results_conflict_row!(lines : Array(StyledLine), drawn : Array(SearchResults::Row),
                                row : Int32, address : Burl::LineAddress) : Nil
        at = {address.note_id, address.line}
        @results_conflict_rows[row] = at
        return unless @results_card_at == at
        block = Burl::Blocks.new(@db.db).of(address.note_id)[address.line]?.try(&.stable_id) || return
        versions = Burl::WriteConflicts.pending_for_block(@db, block)
        return if versions.empty?
        card, choices = conflict_card_lines(versions)
        @results_card = {lines.size, card, choices}
        @results_card_block = block
        @results_card_versions = versions
        lines.concat(card)
        card.size.times { drawn << RESULTS_CARD_ROW }
      end

      # Whether the pane is showing a results document.
      private def results_document_shown? : Bool
        !!@shown.try(&.document)
      end

      # The marks, and the unfolded card's choices, over the results.
      def draw_results_conflicts : Nil
        return unless results_document_shown?
        @results_conflict_rows.each do |row, at|
          next unless reading_row_shown?(row)
          y = reading_row_y(row)
          x = body_text_x
          Raylib.draw_rectangle(x, y - 2, BODY_MARK_W, ROW_HEIGHT, Palette.link_dangling)
          draw_conflict_triangle_at(x + CONFLICT_TRIANGLE_DX, y - 2 + ROW_HEIGHT // 2, @results_card_at == at)
        end
        first, card, choices = @results_card || return
        reset_drawn_conflict_choices!
        draw_conflict_choices(card.size, choices, ->(k : Int32) { reading_row_y(first + k) },
          ->(k : Int32) { reading_row_shown?(first + k) })
      end

      # A press in a results document: a choice answers, the card swallows
      # anything else on it, and a conflict hit's mark unfolds or folds its
      # card. False everywhere else, where the results' own click goes on.
      def results_conflict_press!(px : Int32, py : Int32) : Bool
        if @results_card && (choice = conflict_choice_at(px, py))
          answer_results_conflict!(choice.version)
          return true
        end
        return true if @results_card && conflict_card_at?(px, py)
        return false unless px >= body_text_x && px < body_text_x + BODY_GUTTER_W
        row = @body_scroll.offset + (py - body_text_top) // ROW_HEIGHT
        at = @results_conflict_rows[row]? || return false
        @results_card_at = @results_card_at == at ? nil : at
        true
      end

      # Answers the unfolded card: 0 keeps mine, N takes version N. The
      # note is written without opening it; the open body reloads if it is
      # that note, and the view re-runs on the queue
      # (`#refresh_conflict_views!`), so the answered block leaves.
      private def answer_results_conflict!(version : Int32) : Nil
        block = @results_card_block || return
        return if version < 0 || version > @results_card_versions.size
        begin
          flush_body! if @body_autosaver.dirty?
          if version.zero?
            @db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Mine)
          else
            @db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Theirs, version: version)
          end
        rescue ex : SQLite3::Exception
          refuse_write!("resolve", cause: ex)
          return
        end
        retract_refusal!("resolve")
        @results_card_at = nil
        begin
          @ctl.clear_history! if reload_from_disk!
        rescue SQLite3::Exception
          note_torn_read!
        end
        refresh_body_conflicts!
      end

      # `results-conflict:N` -- unfold the Nth conflict hit's card in the
      # results, as a press on its mark does. Indexed in the order the hits
      # were laid out, since a scenario cannot aim at a row before the
      # first frame.
      def script_results_conflict!(index : Int32) : Nil
        at = @results_conflict_rows.to_a.sort_by!(&.[0])[index]?.try(&.[1]) || return
        @results_card_at = @results_card_at == at ? nil : at
      end

      # `results-take:N` -- answer the unfolded card with version N.
      def script_results_take!(version : Int32) : Nil
        answer_results_conflict!(version) if @results_card
      end

      # The note opened from a conflict hit: its card unfolded in the
      # editor, as `#open_results_row!` lands on the line.
      def open_line_conflict_at!(row : Int32) : Nil
        block = @body_editor.line_id(row) || return
        open_line_conflict!(block)
      end
    end
  end
end
