module Burl
  module UI
    # Whether every change to a buffer since it was loaded was made by a
    # person's own typing, paste or pick (note 2979, condition a). It holds by
    # default for nothing: a change made any way that is not wrapped in
    # `#typed` is seen as text this did not leave there.
    class TypedBuffer
      @seen : String? = nil
      @spoiled = false

      # The buffer holds `text` as the file has it.
      def loaded(text : String) : Nil
        @seen = text
        @spoiled = false
      end

      # Runs the block, one change a person made. `read` gives the buffer's
      # text, before and after.
      def typed(read : -> String, &) : Nil
        @spoiled ||= read.call != @seen
        yield
        @seen = read.call
      end

      def only_typed?(text : String) : Bool
        !@spoiled && text == @seen
      end
    end
  end
end
