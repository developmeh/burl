require "./app"

module Burl
  module UI
    # TAKEBOTH (plan 2052, REVIEW 2242, frames tb-1b, tb-2-editing-v2,
    # tb-3-kept-v2, tb-4-escaped and tb-5-several-v2): a write conflict
    # answered by merging the versions by hand.
    #
    # The card's first row carries "Take both", or "Take all" when more
    # than one version was sent. Pressing it folds the card and opens the
    # line in the editor with mine first and every version sent under it,
    # each on its own line, in the order they came, and the caret at the
    # end of mine. A band marks those lines, and the strip at the top of
    # the note says how to finish. Inside the band, typing, deleting and
    # joining lines is ordinary editing.
    #
    # Paul chose how the merge is kept (item 3): **moving out of the band
    # keeps it.** The caret leaving the band's lines, by a key or a click,
    # keeps it; so does leaving the editor or the note. Only Esc puts the
    # line back. Keeping writes the lines as they stand and answers the
    # conflict `Edited` (ADR-0027's third answer, text a person typed),
    # with the text of the line that kept the conflict's block. The other
    # lines of the band are new lines of the note, flushed like any typed
    # line.
    #
    # The band is tracked as a first row and a count, not by line ids. A
    # line typed or joined inside the band has no id to follow, and while
    # the caret is in the band every edit is in it, so the count moves by
    # exactly what the buffer's line count moves by. The first row cannot
    # move: an edit above the band needs the caret above it, which keeps
    # the merge first.
    #
    # The state is this file's alone (`checks.burl-seams`); the mode is
    # entered through the `edit-body` action and `#open_note_in_editor!`,
    # which own their `@mode` writes.
    @[Part("window")]
    class App
      # The choice on a card's first row, as `ConflictChoiceRow#version`
      # carries it: not a version, since it takes them all.
      TAKE_BOTH_VERSION = -1

      # The strip's words while a merge is open.
      def self.line_merge_notice(versions : Int32) : String
        "Merging #{versions + 1} versions of this line - move out of it to keep it, Esc puts it back"
      end

      # One merge: the note and block it answers, the band's first row,
      # its row count and the buffer's line count when it was last
      # counted, mine as it was, the caret to put back, and how many
      # versions were sent.
      record LineMerge, note_id : Int64, block : String, start : Int32, count : Int32,
        lines_then : Int32, mine : String, caret : RaylibWidgets::TextEditor::Pos, sent : Int32

      @line_merge : LineMerge? = nil

      def line_merge : LineMerge?
        @line_merge
      end

      # The band's rows as the buffer stands now.
      def line_merge_rows : Range(Int32, Int32)?
        merge = @line_merge || return nil
        count = merge.count + @body_editor.line_count - merge.lines_then
        merge.start...(merge.start + {count, 0}.max)
      end

      # Whether `block`'s mark is hidden for its merge: the band stands in
      # for it.
      def merging_block?(block : String) : Bool
        @line_merge.try(&.block) == block
      end

      # "Take both" on the card unfolded from the editor or the reading
      # view. The reading view's card enters the editor first, as Edit
      # does.
      def take_both! : Nil
        block = @line_conflict_block || return
        sent = @line_conflict_rows.dup
        return if sent.empty?
        reading = conflict_card_reading?
        close_line_conflict!
        enter_body_editor! if reading
        start_line_merge!(block, sent)
      end

      # Opens the merge on `block`'s line in the note the editor holds:
      # mine, then each version sent, one per line, as one undo entry,
      # and the caret at the end of mine.
      def start_line_merge!(block : String, sent : Array(Burl::WriteConflicts::Pending)) : Nil
        return unless @mode == Mode::EditBody && (note_id = @body_note_id)
        row = (0...@body_editor.line_count).find { |r| @body_editor.line_id(r) == block } || return
        mine = @body_editor.line(row)
        caret = @body_editor.cursor
        theirs = sent.map(&.theirs_text.gsub('\n', ' '))
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, mine.size))
        @body_editor.insert_text(theirs.map { |text| "\n#{text}" }.join)
        @body_editor.set_line_id(row, block)
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, mine.size))
        @body_autosaver.edited
        @line_merge = LineMerge.new(note_id: note_id, block: block, start: row, count: theirs.size + 1,
          lines_then: @body_editor.line_count, mine: mine, caret: caret, sent: sent.size)
      end

      # Once a frame, and once a script step, after the input: keeps the
      # merge when the caret, the editor or the note has left the band.
      # A conflict answered elsewhere meanwhile ends it with nothing to
      # answer.
      def tick_line_merge! : Nil
        merge = @line_merge || return
        unless @body_conflicts.has_key?(merge.block) || @body_note_id != merge.note_id
          @line_merge = nil
          return
        end
        rows = line_merge_rows
        inside = rows && editing_body? && @body_note_id == merge.note_id &&
                 rows.includes?(@body_editor.cursor.row)
        keep_line_merge! unless inside
      end

      # Keeps the merge: the band's lines are written as they stand, and
      # the conflict is answered `Edited` with the text its block holds.
      # A block deleted in the merge has no line to answer for, and the
      # flush's sweep stamps its rows 'stranded'.
      def keep_line_merge! : Nil
        merge = @line_merge || return
        @line_merge = nil
        begin
          flush_body! if @body_autosaver.dirty?
          if line = Burl::Blocks.new(@db.db).find(merge.block)
            @db.resolve_write_conflict!(merge.block, Burl::WriteConflicts::Resolution::Edited,
              edited_text: line.text)
          end
        rescue ex : SQLite3::Exception
          # `#resolve_line_conflict!`'s split: nothing landed, the conflict
          # is still open, and its mark comes back.
          refuse_write!("resolve", cause: ex)
          return
        rescue Burl::WriteConflicts::Error
          # Answered by another writer since the last refresh: nothing to
          # answer here.
        end
        retract_refusal!("resolve")
        begin
          @ctl.clear_history! if reload_from_disk!
        rescue SQLite3::Exception
          note_torn_read!
        end
        refresh_body_conflicts!
      end

      # Esc during the merge: mine goes back as it was, the caret goes
      # back where it was before "Take both", and the conflict stays open
      # (frame tb-4-escaped). Nothing is answered.
      def put_back_line_merge! : Nil
        merge = @line_merge || return
        rows = line_merge_rows
        @line_merge = nil
        return if rows.nil? || rows.empty? || @body_note_id != merge.note_id
        last = rows.end - 1
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(rows.begin, 0))
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, @body_editor.line(last).size), extending: true)
        # One undo entry: the band selected, then replaced by mine.
        merge.mine.empty? ? @body_editor.delete_selection : @body_editor.insert_text(merge.mine)
        @body_editor.set_line_id(rows.begin, merge.block)
        @body_editor.move_to(merge.caret)
        @body_autosaver.edited
      end

      # The band behind one wrapped row of the source editor: the card's
      # band and its conflict-blue rule, from 4px left of the text to the
      # pane's right edge, on every row of the band's lines.
      private def draw_line_merge_segment(logical_row : Int32, y : Int32) : Nil
        rows = line_merge_rows || return
        return unless rows.includes?(logical_row)
        x = body_text_x - LINE_MERGE_BAND_DX
        w = @body_pane_x + @body_pane_width - x
        Raylib.draw_rectangle(x, y - 2, w, ROW_HEIGHT, Palette.embed_band)
        Raylib.draw_rectangle(x, y - 2, BODY_MARK_W, ROW_HEIGHT, Palette.link_dangling)
        record_region("body.line_merge", x, y - 2, w, ROW_HEIGHT)
      end

      # The band starts this far left of the text, so its rule sits clear
      # of the first glyph.
      LINE_MERGE_BAND_DX = 4
    end
  end
end
