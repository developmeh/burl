module Burl
  module UI
    # Whether every change to a buffer since it was loaded was made by a
    # person's own typing, paste or pick (note 2979, condition a). It holds by
    # default for nothing: a change made any way that is not wrapped in
    # `#typed` is seen as text this did not leave there.
    class TypedBuffer
      @seen : String? = nil
      @spoiled = false
      # Text no person typed has been in this editor, so its undo history,
      # which outlives a save, may bring it back.
      @foreign = false
      @editor = 0_u64

      # What the file had when the buffer was last loaded or saved.
      def built_on : String
        @seen_on
      end

      @seen_on = ""

      # The buffer holds `text` as the file has it. `editor` names the
      # editor, whose history is new with it; `before` is `text` without
      # what burl itself added at a save.
      def loaded(text : String, editor : UInt64 = 0_u64, before : String = text) : Nil
        if editor != @editor
          @foreign = false
          @editor = editor
        elsif @seen && before != @seen
          @foreign = true
        end
        @seen = @seen_on = text
        @spoiled = false
      end

      # Runs the block, one change a person made. `read` gives the buffer's
      # text, before and after. `history` says the change is an undo or a
      # redo.
      def typed(read : -> String, history : Bool = false, &) : Nil
        if read.call != @seen
          @spoiled = @foreign = true
        end
        @spoiled ||= history && @foreign
        yield
        @seen = read.call
      end

      def only_typed?(text : String) : Bool
        !@spoiled && text == @seen
      end
    end
  end
end
