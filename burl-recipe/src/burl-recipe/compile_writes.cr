module BurlRecipe
  class Run
    # Each note an earlier step of this compile writes, the line of the last
    # step to write it, and which write that was, counted from 1. A read of
    # one of them waits on that line.
    @written = {} of Int64 => {Int32, Int64}
    @writes = 0_i64

    # The writes made under a call on the rest that has ended, first and
    # last, and that call's line, which the clause that made the call waits
    # on for any of them. In order, none over another: marking each note
    # again at each item would grow as the list squared.
    @under_rest = [] of {Int64, Int64, Int32}

    private def forget_writes! : Nil
      @written.clear
      @under_rest.clear
      @writes = 0_i64
    end

    private def wrote(note : Int64, line : Int32) : Nil
      @writes += 1
      @written[note] = {line, @writes}
    end

    # Every write after the first `since` was made under the call on the
    # rest at `line`.
    private def wrote_since(since : Int64, line : Int32) : Nil
      return if since == @writes
      while (last = @under_rest.last?) && last[0] > since
        @under_rest.pop
      end
      @under_rest << {since + 1, @writes, line}
    end

    # The line a read of `note` waits on, or nil when no step before it
    # writes the note.
    private def written_line(note : Int64) : Int32?
      line, write = @written[note]? || return nil
      under = @under_rest.bsearch { |range| range[1] >= write }
      under && under[0] <= write ? under[2] : line
    end
  end
end
