require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # What the places of a recipe's steps remember, written as the body is
      # saved: a table's name is pinned to its heading's line id (plan 430,
      # RL9a; slice 2478: "burl binds it on save ... as a [[Title]] link is
      # bound"), and any other place typed in full to what it finds (slice 3,
      # note 2892). The ids go into the buffer as well as the file, line by
      # line, so the two never differ and the next save does not take them
      # out; the editor hides them (`BodyDisplay`). A note with no such step
      # skips the read entirely.
      #
      # Answers the text as it was before the ids, or nil when none were
      # written: what `#write_body!` needs to keep an accept.
      private def pin_places!(id : Int64) : String?
        format = @body_format || return
        return unless format == Burl::Recipe::FORMAT || format == "markdown"
        text = @body_editor.text
        return unless BodyDisplay.places?(text)
        # The text the edit began from, or was last saved as: a quote in it has
        # not been typed over since.
        saved = @body_base.join('\n', &.text)
        table = Burl::Recipe::TableRefs.bind(@notes, text, format, id, saved)
        bound = Burl::Recipe::PlaceRefs.bind(@notes, table || text, format, id, saved) || table || return
        before = text.split('\n')
        caret = @body_editor.cursor
        col = caret.col
        # No undo step of its own (`TextEditor#rewrite_line`): the person's
        # next undo undoes what they typed, as if the id had always been
        # there, which is how a hidden link id behaves (Q3).
        bound.split('\n').each_with_index do |line, row|
          old = before[row]? || next
          next if old == line
          @body_editor.rewrite_line(row, line)
          # The caret stays where it was in the words, and in front of an id
          # that is at the end of them: only ids went in or came out.
          next unless row == caret.row
          col = BodyDisplay.visible_col(BodyDisplay.runs(old), col)
          BodyDisplay.runs(line).each do |(at, size)|
            break if col <= at
            col += size
          end
        end
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(caret.row, col))
        text
      end

      # The buffer's lines written, and the accept kept when burl's ids are all
      # that they add: `typed`, the text before those, is then what the file has.
      # Anything else is the person's change, and it asks again.
      private def flush_keeping_accept!(id : Int64, typed : String?) : Burl::Blocks::BufferMerge
        return BodyBlocks.flush!(@notes, id, @body_editor, @body_base) unless typed && @notes.find(id).try(&.body) == typed
        flushed = nil.as(Burl::Blocks::BufferMerge?)
        Burl::Recipe::Acceptance.new(@notes.session, @notes).carrying([id]) do
          flushed = BodyBlocks.flush!(@notes, id, @body_editor, @body_base)
        end
        flushed.not_nil!
      end
    end
  end
end
