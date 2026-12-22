require "./app"

module Burl
  module UI
    class App
      # A recipe step's table name, pinned to its heading's line id as the
      # body is saved (plan 430, RL9a; slice 2478: "burl binds it on save
      # ... as a [[Title]] link is bound"). The id goes into the buffer as
      # well as the file, line by line, so the two never differ and the
      # next save does not take it out; the editor hides it (`BodyDisplay`).
      # A note with no `table named "` skips the read entirely.
      private def pin_table_names!(id : Int64) : Nil
        format = @body_format || return
        return unless format == Burl::Recipe::FORMAT || format == "markdown"
        text = @body_editor.text
        return unless text.includes?(BodyDisplay::TABLE_WORDS)
        # Every name pinned, and none retyped since the text was loaded or
        # last saved (`@body_base`): nothing to read.
        saved = @body_base.join('\n', &.text)
        return if text.scan(/table named "([^"]*)"/i).all? do |quote|
                    quote[1].includes?(Burl::TableNames::SEPARATOR) && saved.includes?(%("#{quote[1]}"))
                  end
        bound = Burl::Recipe::TableRefs.bind(@notes, text, format, id, saved) || return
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
          # The caret stays where it was in the text: past the id when it
          # was past where the id went in, or came out.
          next unless row == caret.row
          shared = 0
          while shared < old.size && old[shared] == line[shared]?
            shared += 1
          end
          col += line.size - old.size if col > shared
        end
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(caret.row, col))
      end
    end
  end
end
