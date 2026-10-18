require "./clipboard"
require "./word_boundary"

module RaylibWidgets
  # A single-line text field: a caret you can move, a selection anchor,
  # insertion and deletion relative to the caret, and a length cap.
  # Plain Crystal over a `String` and two indices, raylib-free like
  # everything else here, so the whole editing model is testable with
  # `crystal spec` and no display (burl's ticket #188, which is where
  # this was written and which the three fields below came from).
  #
  # ## Why this is not a degenerate `TextEditor`
  #
  # `TextEditor` next door is the same idea an order of magnitude
  # larger, and the question is a fair one -- burl already answered it
  # the other way once, in its table-cell editor (#213), which holds a
  # real `TextEditor` and keeps it to one line by refusing a newline at
  # each of its doors. That comment concedes what it is doing: the
  # single-line discipline is enforced "at the two doors ..., not by a
  # second editor type." This is that second editor type, and the case
  # for it is three properties a multi-line editor has no way to hold.
  #
  # - **A length cap.** Every caller of this class has one -- a note
  #   title is 255 characters, a find query the same, a hex colour is
  #   seven. `TextEditor` has no concept of one, so capping through it
  #   means every caller re-measuring after every insert and undoing
  #   its own edit, which is exactly the per-field duplication a shared
  #   model exists to delete. Here it is `max_chars`, checked in the
  #   one place text can enter, and a paste that would overflow is
  #   *truncated* rather than refused -- what every field in every
  #   toolkit does, and what burl's rename field already did by hand.
  # - **No newline, ever, as a property of the type.** `#insert` cannot
  #   be made to put one in. A caller that hands over clipboard text
  #   with a `\n` in it gets the first line, decided here, rather than
  #   each caller remembering.
  # - **A caret that is one integer.** These fields measure their caret
  #   pixel offset by measuring a prefix of their own text; `#prefix`
  #   hands that over directly. A `{row, col}` pair to a buffer that is
  #   always one row is a coordinate system with a constant in it, and
  #   `TextEditor`'s Home/End additionally want a `WrapSpec` argument
  #   that a field with no wrapping has to invent a value for -- the
  #   table cell needed a nine-line comment to explain which value.
  #
  # What is deliberately *not* here: undo and multiple cursors. Both
  # are `TextEditor`'s reason to exist and no field this small has ever
  # wanted them.
  #
  # **Word movement used to be on that list and is not any more**
  # (#258). The argument for leaving it out was never that a field does
  # not want it -- it was that adding it to the smallest fields first
  # would make them more capable than the body editor, so it had to be
  # one decision across every surface or none. #258 is that decision:
  # `TextEditor` and this class both move over one
  # `RaylibWidgets::WordBoundary`, and burl binds Ctrl+Left/Right to it
  # everywhere at once.
  #
  # ## The model
  #
  # `@caret` and `@anchor` are character indices in `0..size`. They are
  # equal exactly when nothing is selected, which is why there is no
  # third `@selecting` flag to keep in step with them: a move that is
  # not extending sets both, a move that is extending sets only the
  # caret, and "is anything selected" is one comparison. Every edit
  # replaces the selection first, so "insert over a selection replaces
  # it" is stated once here instead of once per keystroke per caller.
  class LineEdit
    getter text : String
    getter caret : Int32
    getter anchor : Int32

    # `nil` is unbounded. Settable because burl's hex field would
    # otherwise be the one caller needing a second constructor.
    property max_chars : Int32?

    def initialize(text : String = "", @max_chars : Int32? = nil)
      @text = ""
      @caret = 0
      @anchor = 0
      set(text)
    end

    def size : Int32
      @text.size
    end

    def empty? : Bool
      @text.empty?
    end

    # Replace the whole field. The caret lands at the end, which is
    # where a field that has just been handed a value wants it; pass
    # `select_all: true` for the other case -- a title opened for
    # rename, which arrives selected so the first keystroke replaces it.
    def set(text : String, select_all : Bool = false) : Nil
      @text = clamp(sanitize(text))
      if select_all
        @anchor = 0
        @caret = @text.size
      else
        @caret = @text.size
        @anchor = @caret
      end
    end

    def clear : Nil
      set("")
    end

    # The first `n` characters, for a caller measuring where to draw
    # the caret or the ends of a selection band. The one thing this
    # class knows about pixels is that it knows nothing about them.
    def prefix(n : Int32) : String
      @text[0, n.clamp(0, @text.size)]
    end

    def before_caret : String
      prefix(@caret)
    end

    def selecting? : Bool
      @caret != @anchor
    end

    # Normalised, so `from <= to`, matching `TextEditor#selection_range`.
    def selection_range : {Int32, Int32}?
      return nil unless selecting?
      @caret < @anchor ? {@caret, @anchor} : {@anchor, @caret}
    end

    def selected_text : String
      return "" unless r = selection_range
      @text[r[0], r[1] - r[0]]
    end

    # Whether the selection covers the whole field. Burl's rename row
    # draws its "everything is selected, the next key replaces it"
    # band off this, and its render manifest reports it -- which is the
    # `@rename_select_all` boolean that used to *be* the selection
    # model, now derived from a real one.
    #
    # False on an empty field: there is nothing there to be selected,
    # and a band of no width drawn over no text says nothing.
    def all_selected? : Bool
      !@text.empty? && @anchor == 0 && @caret == @text.size
    end

    def select_all : Nil
      @anchor = 0
      @caret = @text.size
    end

    # Drop the selection without moving the caret or touching the text.
    def deselect : Nil
      @anchor = @caret
    end

    def move_left(extending : Bool = false) : Nil
      # A plain Left with a selection collapses to its *start* rather
      # than stepping back one from the caret, which is what every
      # field does and is the escape hatch for "I meant to edit this,
      # not replace it": Left after opening a rename puts the caret
      # before the first character with the title intact.
      if !extending && (r = selection_range)
        move_to(r[0])
      else
        move_to(@caret - 1, extending)
      end
    end

    def move_right(extending : Bool = false) : Nil
      if !extending && (r = selection_range)
        move_to(r[1])
      else
        move_to(@caret + 1, extending)
      end
    end

    # Ctrl+Left and Ctrl+Right (#258). The boundary rule is
    # `WordBoundary`'s and the whole of what happens here is asking it
    # where to land.
    #
    # **Unlike `#move_left`, a selection does not stop the motion.**
    # The collapse-to-the-near-boundary rule above exists so that Left
    # after a select-all is "put the caret before the first character",
    # which is the escape hatch from an about-to-be-replaced title. A
    # Ctrl+Left that collapsed instead of moving would be a chord that
    # visibly does nothing on the field's most common state, which is
    # the opposite of an escape hatch -- so it moves from the caret and
    # drops the selection, exactly as VS Code and GTK do.
    def move_word_left(extending : Bool = false) : Nil
      move_to(WordBoundary.left(@text, @caret), extending)
    end

    def move_word_right(extending : Bool = false) : Nil
      move_to(WordBoundary.right(@text, @caret), extending)
    end

    def move_home(extending : Bool = false) : Nil
      move_to(0, extending)
    end

    def move_end(extending : Bool = false) : Nil
      move_to(@text.size, extending)
    end

    def move_to(index : Int32, extending : Bool = false) : Nil
      @caret = index.clamp(0, @text.size)
      @anchor = @caret unless extending
    end

    # The first character a field narrower than its text shows. It is a
    # character index rather than a pixel offset, so a drawer shows the
    # text from a whole glyph and never cuts one at the box's left edge.
    # Only `#scroll_to_caret` moves it, and a field that never calls that
    # shows its text from the start, as before (burl's plan 285 backlog:
    # an address longer than the Serve field drew past the box).
    getter view_start : Int32 = 0

    # Moves `#view_start` the least distance that keeps the caret within
    # `width` pixels of it, `measure` being the drawer's own text width,
    # and answers the new start. Home, End and the arrows need nothing of
    # their own: the caret moves, and the view follows on the next draw.
    #
    # The second loop pulls the view back while the text after it would
    # still fit one character earlier. Without it, deleting the tail of a
    # scrolled field leaves empty box on the right and text hidden on the
    # left.
    #
    # Each step is a binary search, because a substring only grows wider as
    # it gains characters: a pasted 100,000-character line takes about
    # seventeen measures where a character at a time took 100,000, each of
    # a long substring (burl-ff's pass on lane-lineedits). It lands where
    # the character-at-a-time search did, which line_edit_spec.cr checks.
    def scroll_to_caret(width : Int32, & : String -> Int32) : Int32
      @view_start = @view_start.clamp(0, @caret)
      if @view_start < @caret && yield(@text[@view_start...@caret]) > width
        # The least later start whose text up to the caret fits; the caret
        # itself always does.
        @view_start = least(@view_start + 1, @caret) { |s| yield(@text[s...@caret]) <= width }
      end
      if @view_start > 0 && yield(@text[(@view_start - 1)..]) <= width
        # The least start, one or more characters back, whose tail fits.
        @view_start = least(0, @view_start - 1) { |s| yield(@text[s..]) <= width }
      end
      @view_start
    end

    # The text from `#view_start` that fits in `width` pixels, cut at a
    # whole character, for a drawer to draw in place of `#text`.
    def shown_text(width : Int32, & : String -> Int32) : String
      start = @view_start.clamp(0, @text.size)
      # By the same search: the least end past `start` that does not fit,
      # less one, with one past the text standing for "everything fits".
      over = least(start + 1, @text.size + 1) { |stop| stop > @text.size || yield(@text[start...stop]) > width }
      @text[start...(over - 1)]
    end

    # The least `i` in `lo..hi` for which the block holds, given that it
    # holds at `hi` and, once it holds, holds for every larger `i`.
    private def least(lo : Int32, hi : Int32, & : Int32 -> Bool) : Int32
      while lo < hi
        mid = lo + (hi - lo) // 2
        if yield(mid)
          hi = mid
        else
          lo = mid + 1
        end
      end
      lo
    end

    # Backspace. Deletes the selection when there is one -- deleting
    # what is selected, which happens to be everything when everything
    # is. Answers whether the text changed, so a caller whose field
    # drives something else (burl's find query re-runs its search) has
    # one thing to test rather than a length comparison of its own.
    def delete_backward : Bool
      return delete_selection if selecting?
      return false if @caret == 0
      write(@text[0, @caret - 1] + @text[@caret..], @caret - 1)
      true
    end

    def delete_forward : Bool
      return delete_selection if selecting?
      return false if @caret >= @text.size
      write(@text[0, @caret] + @text[(@caret + 1)..], @caret)
      true
    end

    def delete_selection : Bool
      return false unless r = selection_range
      write(@text[0, r[0]] + @text[r[1]..], r[0])
      true
    end

    def insert_char(ch : Char) : Bool
      insert(ch.to_s)
    end

    # Insert at the caret, replacing the selection.
    #
    # The order matters and is the reason this is not two calls at each
    # site: the selection is removed *before* the room left under
    # `max_chars` is measured, so replacing a full 255-character title
    # with one character works instead of being refused for being one
    # over.
    def insert(str : String) : Bool
      text = sanitize(str)
      removed = delete_selection
      return removed if text.empty?
      if room = @max_chars
        left = room - @text.size
        return removed if left <= 0
        text = text[0, left] if text.size > left
      end
      write(@text[0, @caret] + text + @text[@caret..], @caret + text.size)
      true
    end

    # Copy the selection to the shared clipboard. An empty selection
    # copies *nothing* and answers false, rather than quietly copying
    # the whole field: "copy the whole field whether or not anything is
    # selected" is a different verb from the Ctrl+C everywhere else,
    # and it would overwrite a real system clipboard to do it.
    def copy : Bool
      return false unless selecting?
      Clipboard.write(selected_text)
      true
    end

    def cut : Bool
      return false unless copy
      delete_selection
    end

    # Everything that puts text in goes through here, so "one line, no
    # control characters" is a property of the type. Line endings are
    # normalised by `Clipboard` on the way in from the OS; what arrives
    # here still carrying one is truncated at it rather than joined,
    # for the reason burl's `#clipboard_single_line` gives: clipboard
    # text with a trailing newline is the common multi-line case, and
    # the first line is exactly right for it where every joining rule
    # leaves a stray separator behind.
    private def sanitize(str : String) : String
      str = str.gsub("\r\n", "\n").gsub('\r', '\n')
      if i = str.index('\n')
        str = str[0, i]
      end
      return str unless str.each_char.any?(&.control?)
      String.build do |io|
        str.each_char { |ch| io << ch unless ch.control? }
      end
    end

    private def clamp(str : String) : String
      return str unless max = @max_chars
      str.size > max ? str[0, max] : str
    end

    private def write(text : String, caret : Int32) : Nil
      @text = text
      @caret = caret.clamp(0, @text.size)
      @anchor = @caret
    end
  end
end
