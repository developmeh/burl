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
    @[Part("window")]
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
        arm_results_questions!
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
        draw_results_question_marks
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
        row = @body_scroll.offset + (py - body_text_top) // ROW_HEIGHT
        return true if @results_question && results_option_press!(row)
        return false unless px >= body_text_x && px < body_text_x + BODY_GUTTER_W
        at = @results_conflict_rows[row]? || @results_question_rows[row]? || return false
        @results_card_at = @results_card_at == at ? nil : at
        true
      end

      # Answers the unfolded card: 0 keeps mine, N takes version N. The
      # note is written without opening it; the open body reloads if it is
      # that note, and the view re-runs on the queue
      # (`#refresh_conflict_views!`), so the answered block leaves.
      private def answer_results_conflict!(version : Int32) : Nil
        block = @results_card_block || return
        return results_take_both!(block) if version == TAKE_BOTH_VERSION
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

      # `results-take:N` -- answer the unfolded card with version N, and
      # `results-take-both` with "Take both" (`TAKE_BOTH_VERSION`).
      def script_results_take!(version : Int32) : Nil
        answer_results_conflict!(version) if @results_card
      end

      # "Take both" on a results card (REVIEW 2242 item 5): the note opens
      # in the editor with the merge started, as a press on the hit opens
      # it with the card unfolded. Nothing is written until the merge is
      # kept.
      private def results_take_both!(block : String) : Nil
        sent = @results_card_versions.dup
        note_id = Burl::Blocks.new(@db.db).find(block).try(&.note_id) || return
        @results_card_at = nil
        return unless open_note_in_editor!(note_id)
        start_line_merge!(block, sent)
      end

      # The note opened from a conflict hit: its card unfolded in the
      # editor, as `#open_results_row!` lands on the line.
      def open_line_conflict_at!(row : Int32) : Nil
        block = @body_editor.line_id(row) || return
        open_line_conflict!(block)
      end

      # --- questions (item 9's B, its second half) ----------------------
      #
      # A question hit unfolds the same way: its mark, a triangle in the
      # link colour, puts the question's options under it, and a press on
      # an option answers it in place. The answer is `BurlMd.answer`'s,
      # the edits the reading view's question card makes
      # (`#answer_question!`). In the open note it goes through that very
      # method, and in any other note the same edits are written through
      # `Notes#merge_body` against the note's own lines. A stale question
      # takes no answer, as in the note. A short-answer field is drawn and
      # inert here: it is typed in the note.

      # Each question hit's drawn row and address, and the unfolded
      # question: its note, its question, and each option's row by item.
      @results_question_rows = {} of Int32 => {Int64, Int32}
      @results_question : {Int64, BurlMd::Question}? = nil
      @results_question_options = {} of Int32 => Int32

      private def arm_results_questions! : Nil
        @results_question_rows = {} of Int32 => {Int64, Int32}
        @results_question = nil
        @results_question_options = {} of Int32 => Int32
      end

      # After a question hit was laid out on drawn row `row`: its mark is
      # recorded, and when it is the unfolded one its options follow it.
      def results_question_row!(lines : Array(StyledLine), drawn : Array(SearchResults::Row),
                                row : Int32, address : Burl::LineAddress) : Nil
        at = {address.note_id, address.line}
        @results_question_rows[row] = at
        return unless @results_card_at == at
        note = @notes.find(address.note_id) || return
        question = BurlMd.questions(note.body).find { |q| q.line == address.line } || return
        @results_question = {address.note_id, question}
        multi = question.kind.multi?
        question.items.each_with_index do |item, i|
          box = item.field? ? "___" : (multi ? (item.checked? ? "[x]" : "[ ]") : (item.checked? ? "(o)" : "( )"))
          ink = item.field? || question.state.stale? ? Palette.muted : Palette.text
          @results_question_options[lines.size] = i unless item.field?
          lines << StyledLine.new([StyledSpan.new("#{box} #{item.text}", ink, @settings.font_size)], BODY_GUTTER_W + STRUCT_INDENT_PX)
          drawn << RESULTS_CARD_ROW
        end
      end

      # A press on an unfolded question's option row answers it.
      private def results_option_press!(row : Int32) : Bool
        item = @results_question_options[row]? || return false
        answer_results_question!(item)
        true
      end

      # Answers option `item` of the unfolded question.
      private def answer_results_question!(item : Int32) : Nil
        note_id, question = @results_question || return
        return if question.state.stale?
        target = question.items[item]? || return
        if note_id == @body_note_id
          answer_question!(body_text, target.line)
        else
          note = @notes.find(note_id) || return
          edits = begin
            BurlMd.answer(note.body, question, item)
          rescue BurlMd::Error
            return
          end
          lines = Burl::Blocks.split(note.body)
          return unless edits.all? { |e| lines[e.line]? == e.before }
          edits.each { |e| lines[e.line] = e.after }
          begin
            @notes.merge_body(note_id, Burl::Blocks.join(lines), @notes.blocks.of(note_id))
          rescue ex : SQLite3::Exception
            refuse_write!("answer", cause: ex)
            return
          end
          @tail_autosaver.edited
        end
        @shown.try &.refresh!(@db.db)
      end

      # `results-question:N` -- unfold the Nth question hit, by name.
      def script_results_question!(index : Int32) : Nil
        at = @results_question_rows.to_a.sort_by!(&.[0])[index]?.try(&.[1]) || return
        @results_card_at = @results_card_at == at ? nil : at
      end

      # `results-option:N` -- answer option N of the unfolded question.
      def script_results_option!(item : Int32) : Nil
        answer_results_question!(item)
      end

      # The question marks: a triangle in the link colour, open while its
      # options are out.
      private def draw_results_question_marks : Nil
        @results_question_rows.each do |row, at|
          next unless reading_row_shown?(row)
          yc = reading_row_y(row) - 2 + ROW_HEIGHT // 2
          x0 = body_text_x + CONFLICT_TRIANGLE_DX
          open = @results_card_at == at
          READING_MARK_W.times do |k|
            half = (READING_MARK_H // 2) * (READING_MARK_W - k) // READING_MARK_W
            if open
              Raylib.draw_rectangle(x0 + 1 - half, yc - 3 + k, 2 * half + 1, 1, Palette.link)
            else
              Raylib.draw_rectangle(x0 + k, yc - half, 1, 2 * half + 1, Palette.link)
            end
          end
        end
      end
    end
  end
end
