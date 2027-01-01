require "./typed_buffer"

module Burl
  module UI
    @[Part("window")]
    class App
      # What a person's key or click may put into the note: typing, paste, and
      # a pick from the editor's own lists (note 2979, condition a). Only
      # where the key or click is read is this used, so an action fired by
      # name is no person's.
      TYPED_ACTIONS = Set{
        "newline", "indent-lines", "outdent-lines", "paste", "cut",
        "editor-delete-backward", "editor-delete-forward", "editor-undo", "editor-redo",
        "recipe-complete-accept", "recipe-complete-tab", "link-picker-accept",
      }

      @typed_buffer = TypedBuffer.new

      private def typed_action?(action : String) : Bool
        TYPED_ACTIONS.includes?(action) || action.starts_with?(App.spell_suggest_action(0).rchop('0'))
      end

      # Runs the block, a change a person made at the keyboard or by a click.
      def as_typed(history : Bool = false, &) : Nil
        return yield unless @mode == Mode::EditBody
        @typed_buffer.typed(-> { @body_editor.text }, history) { yield }
      end

      private def history_action?(action : String) : Bool
        action == "editor-undo" || action == "editor-redo"
      end

      # One character a person typed.
      def typed_char!(ch : Char) : Nil
        as_typed { type_char(ch) }
      end

      # The note's save, `writing` it: where every change since the load was a
      # person's and the note is a recipe, the save may accept it
      # (`Acceptance#vouching`). `before` is the buffer without the ids burl
      # itself added to it.
      private def vouching_save(id : Int64, before : String, &writing : -> Burl::Blocks::BufferMerge) : Burl::Blocks::BufferMerge
        unless @typed_buffer.only_typed?(before) && @notes.find(id).try(&.format) == Burl::Recipe::FORMAT
          return writing.call
        end
        written = nil.as(Burl::Blocks::BufferMerge?)
        Burl::Recipe::Acceptance.new(@notes.session, @notes).vouching(id, @body_editor.text, @typed_buffer.built_on) do
          written = writing.call
        end
        written.not_nil!
      end
    end
  end
end
