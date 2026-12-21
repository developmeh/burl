require "./clipboard"
require "./word_boundary"
require "./syntax_highlighter"

module RaylibWidgets
  # A multi-line text editor: cursor movement, selection, word wrap,
  # undo, and clipboard, none of which raygui provides (its text box is
  # single-line only). Originally built for burl's note-body pane
  # (docs/design/0001-ui-overview.md SS4 in that project called this
  # "the second-largest widget risk after the tree"); nothing about the
  # class below is specific to notes or to burl, so it lives here
  # instead. Kept independent of raylib for the same reason `TreeView`
  # is: this is the part with real logic worth testing without a GPU.
  #
  # Model: a logical line array (`@lines`, no element ever contains
  # "\n") plus a *list* of `{row, col}` cursors into it, `col` counted
  # in characters. Word wrap is a read-only *projection* of that model
  # at a caller-supplied `wrap_width` -- `wrapped_lines` -- computed on
  # demand rather than kept incrementally in sync, the same
  # not-worth-optimising-yet call `TreeView#visible_rows` makes, and
  # for the same reason: application text bodies here are not
  # megabytes of text re-wrapped every frame. `wrap_width` is a
  # parameter to every wrap-aware method rather than stored state,
  # because only the caller (the raylib draw loop) knows the viewport
  # width, same division of responsibility as `TreeView`'s
  # "virtualising is the caller's job" (see its own comment).
  #
  # ## Multi-cursor
  #
  # `@cursors` is never empty, and index 0 is the *primary* cursor.
  # `#cursor`, `#selecting?`, `#selection_range` and `#selected_text`
  # all report the primary alone, so every single-cursor caller written
  # before multi-cursor existed keeps working unchanged; `#cursors` and
  # `#selection_ranges` are the multi-cursor views for a renderer that
  # wants to draw every caret and every highlight.
  #
  # Applying one edit at N cursors is the part with a real invariant in
  # it, and `#edit_all` below is where it lives -- see its comment for
  # why the cursors are processed bottom-up and why the ones already
  # processed still have to be shifted afterwards.
  #
  # ## Line identity
  #
  # `@line_ids` is a parallel `Array(String?)`, one entry per logical
  # line, that an *owner* may use to give a line a name that survives
  # editing. `nil` means "this line has no id yet" -- a line the editor
  # created that the owner has never seen. The editor never invents one:
  # this shard has no dependencies (not even on raylib) and keeps none,
  # so where ids come from and what they look like is entirely the
  # owner's business. Read them with `#line_ids`/`#line_id`, hand real
  # ones back with `#line_ids=`/`#set_line_id`.
  #
  # An owner that ignores all of that pays nothing: the array is filled
  # with `nil`, carried along, and never looked at.
  #
  # The rules, which are the whole of the feature:
  #
  # - **Editing a line's text keeps its id.** Identity is not the text.
  # - **An id goes with the line's text.** Splitting a line (Enter) keeps
  #   the id on the *upper* half, except at column 0 of a line with text,
  #   where all the text moves down and the id moves with it; the new
  #   empty line gets `nil`. See `#insert_newline_at_active`.
  # - **Joining two lines keeps the id of the line whose text survives**:
  #   the lower line's when the upper contributes nothing and the lower
  #   contributes some, the upper line's otherwise -- including when
  #   neither leaves any text, so select-all and paste keeps the first
  #   line's id. One rule for Backspace, a forward delete and a
  #   multi-line selection delete (`#joined_id`).
  # - **Deleting a line drops its id; inserting one adds `nil`** -- unless
  #   it is a whole line this editor cut and is now pasting back, whose id
  #   is no longer in the buffer: a cut-and-paste moves a line, id and all
  #   (`#cut`, `#paste`). A copy leaves the id on the original.
  #
  # Split and join are exact inverses under these rules, so Enter
  # followed by Backspace restores the original line *and* its original
  # id, minting nothing, at any column.
  #
  # Paul ruled the column-0 and cut-and-paste cases (plan 185,
  # REMARKFOLLOW, 2026-12-08): a remark in burl hangs on a line id, and
  # "the line should be the same anchor and just move".
  #
  # Undo carries the ids (`Snapshot`), so undoing an edit restores the
  # identity that edit destroyed instead of leaving the owner to mint a
  # fresh id for text that already had one.
  #
  # Keeping the two arrays in step needs no equivalent of the cursor
  # shifting `#edit_all` does: ids live *inside* the array and are
  # re-indexed by the very same `insert`/`delete_at` that re-indexes the
  # text, where a cursor is a position stored *outside* it. What that
  # costs instead is discipline -- every structural change must touch
  # both arrays -- and `#write_line`, `#insert_line` and `#delete_lines`
  # below are that discipline made checkable: no method other than those
  # three (plus `#initialize` and `#restore`, which replace both arrays
  # wholesale) may mutate `@lines`.
  class TextEditor
    record Pos, row : Int32, col : Int32 do
      include Comparable(Pos)

      def <=>(other : Pos)
        r = row <=> other.row
        r.zero? ? col <=> other.col : r
      end
    end

    # One cursor and its selection anchor (`nil` when it isn't
    # selecting), plus the sticky column vertical movement remembers.
    #
    # `desired_col` is per-cursor rather than one shared field on the
    # editor, which it was while there could only ever be one cursor:
    # two cursors in different columns pressing Down together would
    # otherwise both snap to whichever column the last one to move
    # happened to store, i.e. silently collapse toward each other.
    record CursorState, cursor : Pos, anchor : Pos? = nil, desired_col : Int32? = nil

    # One visually-wrapped segment of logical line `logical_row`,
    # `text` being `lines[logical_row][start_col, text.size]`. Segments
    # for a given logical row tile it exactly -- no gap, no overlap,
    # `text.size` summed across a row's segments equals that line's
    # length -- which is what makes hit-testing a simple scan rather
    # than needing any special-casing at segment boundaries.
    record WrappedLine, logical_row : Int32, start_col : Int32, text : String

    # Undo captures the whole cursor *list*, not just the primary:
    # undoing a multi-cursor edit that left three carets behind and
    # getting one caret back would strand the user in a state the edit
    # never produced.
    #
    # It captures `line_ids` for the same class of reason, one level
    # down. Undo that restored the text but not the identity would hand
    # the owner a line it had never seen before with text it had already
    # stored -- so an undone Enter would leave a line with no id, and the
    # owner would mint a second identity for a line that already had one.
    # A snapshot is the only place line identity can be *recovered*
    # rather than reassigned, which is why this is one field and not an
    # optional extra.
    private record Snapshot,
      lines : Array(String),
      line_ids : Array(String?),
      cursors : Array(CursorState)

    # The half-open region of the *old* document one single-cursor edit
    # replaced -- `from` where the replacement starts, `to` where the
    # untouched suffix used to begin. Every private `*_at_active` method
    # returns one (or `nil` if it changed nothing), and `#edit_all` uses
    # it to move the cursors that edit shifted. See `#shift_pos`.
    private record EditSpan, from : Pos, to : Pos

    # What the last `#cut` took: its text as it went to the clipboard, and
    # for each of that text's lines the id of the buffer line it was the
    # whole of (`nil` for a part of a line). `#paste` gives those ids back
    # when it pastes the same text (REMARKFOLLOW).
    protected record CutLines, text : String, ids : Array(String?)

    # Every cursor, primary first. Mutating methods apply at all of
    # them; a renderer draws a caret per entry.
    getter cursors : Array(CursorState)

    # `line_ids`, when given, must have exactly one entry per line of
    # `text` -- an owner that has stored this text as N identified lines
    # is the only caller with any business supplying them, and a
    # length it did not expect means it is about to attach every id to
    # the wrong line. Loud is the only safe failure. Omitting the
    # argument (what every existing caller does) starts every line at
    # `nil`.
    def initialize(text : String = "", line_ids : Array(String?)? = nil)
      @lines = text.split('\n')
      @lines = [""] of String if @lines.empty?
      @line_ids = if line_ids
                    check_id_count(line_ids)
                    line_ids.dup
                  else
                    Array(String?).new(@lines.size, nil)
                  end
      @cursors = [CursorState.new(Pos.new(0, 0))]
      # Which cursor the single-cursor internals are currently acting
      # on. Only ever non-zero *inside* `#edit_all`/`#each_cursor`,
      # which restore it before returning, so every public reader can
      # assume index 0 is the primary and nothing is mid-flight.
      @active = 0
      @undo = [] of Snapshot
      @redo = [] of Snapshot
      @last_action = nil.as(Symbol?)
      @cut_lines = nil.as(CutLines?)
    end

    def text : String
      @lines.join('\n')
    end

    def line_count : Int32
      @lines.size
    end

    def line(row : Int32) : String
      @lines[row]
    end

    # ------------------------------------------------ line identity

    # Every line's id in line order, `nil` where a line has none yet.
    # A copy, so an owner holding on to it cannot desynchronise the
    # editor's own array by mutating it, and cannot be surprised by it
    # changing under a subsequent edit.
    def line_ids : Array(String?)
      @line_ids.dup
    end

    def line_id(row : Int32) : String?
      @line_ids[row]
    end

    # Hand back ids after the owner has assigned real ones -- the whole
    # array at once, which is the shape a save that persisted every line
    # produces.
    #
    # The size check is not defensive politeness. Between reading
    # `#line_ids` and writing them back the user may have pressed Enter,
    # and an array one short would then attach every id below the split
    # to the wrong line, silently and permanently. Raising is the only
    # honest answer the *editor* can give; deciding what the owner does
    # about it (re-read and retry, or set the ids it is sure of one at a
    # time with `#set_line_id`) is the owner's problem, not this shard's.
    #
    # Uniqueness is deliberately not policed. This class does not
    # generate ids and has no opinion about what makes two of them the
    # same; the owner that mints them is the only authority on that.
    def line_ids=(ids : Array(String?)) : Nil
      check_id_count(ids)
      @line_ids = ids.dup
    end

    # One line's id, for the far more common case of a save that only
    # had to create identity for the handful of lines that lacked it.
    # Unlike `#line_ids=` this cannot misalign the ones it does not
    # touch.
    def set_line_id(row : Int32, id : String?) : Nil
      @line_ids[row] = id
    end

    private def check_id_count(ids : Array(String?)) : Nil
      return if ids.size == @lines.size
      raise ArgumentError.new(
        "line_ids has #{ids.size} entries for #{@lines.size} lines")
    end

    # The primary cursor. Deliberately *not* "the first cursor in
    # document order" -- callers that ask for "the cursor" mean the one
    # the user is driving, and `#add_cursor_below`/`#select_next_occurrence`
    # both leave the primary where it was and append.
    def cursor : Pos
      @cursors[0].cursor
    end

    def selecting? : Bool
      !@cursors[0].anchor.nil?
    end

    # Normalized `{from, to}` (from <= to) for the *primary* cursor, or
    # `nil` if it has no selection (anchor unset, or anchor == cursor).
    def selection_range : {Pos, Pos}?
      range_of(@cursors[0])
    end

    # Every cursor's selection, in cursor-list order, skipping cursors
    # that aren't selecting -- what a renderer highlighting selections
    # needs, where `#selection_range` answers "what would Copy copy".
    def selection_ranges : Array({Pos, Pos})
      @cursors.compact_map { |c| range_of(c) }
    end

    def selected_text : String
      range = selection_range
      return "" unless range
      from, to = range
      slice(from, to)
    end

    private def range_of(state : CursorState) : {Pos, Pos}?
      a = state.anchor
      return nil unless a
      return nil if a == state.cursor
      a < state.cursor ? {a, state.cursor} : {state.cursor, a}
    end

    # ---------------------------------------------------------- wrap

    # How wide a visual row may be, in whichever unit the owner can
    # actually measure: a **column count**, or a **pixel width plus the
    # function that measures a segment against it** (burl ticket #209).
    #
    # ## Why this type exists at all
    #
    # `#wrapped_lines` took a bare `Int32` column count for its whole
    # life, and every wrap-aware method here still does -- the overload
    # is kept, it is what every spec in this shard calls, and it is the
    # right answer for a fixed-width font or a "wrap at 80 columns"
    # setting that deliberately does *not* follow the window.
    #
    # It is the wrong answer for a proportional font in a resizable
    # pane, and wrong in two separate ways that a bigger or smaller
    # column count cannot fix:
    #
    #   - **A column is not a width.** Whatever average glyph width the
    #     owner divides its pane by, a row of `MMMM` and a row of `illi`
    #     are nowhere near the same number of pixels. Tuning the average
    #     so wide rows fit makes narrow rows stop short of the edge by a
    #     visible gutter; tuning it the other way runs wide rows off the
    #     pane. burl shipped the first of those and it was reported as
    #     "the right margin is much greater than the nav margin".
    #   - **A column count is a step function of the pane width.**
    #     Dragging a splitter one pixel either changes nothing at all or
    #     re-wraps every paragraph in the document at once. Wrapping on
    #     the measured width instead moves each break point when, and
    #     only when, that break point's own pixels stop fitting.
    #
    # ## The measure function, and what `key` is for
    #
    # `Measure` is handed a candidate `WrappedLine` -- the row it would
    # be on, where in that row it starts, and its text -- rather than a
    # bare `String`, because the owner's width for a run of characters
    # can depend on more than the characters. burl draws a markdown
    # heading's source in a bold atlas while it is being edited, so the
    # same eight characters are two different widths depending on which
    # logical row they sit on. Handing the segment over lets the owner
    # answer with *the width that segment will actually be drawn at*,
    # which is the only definition under which the wrap and the caret
    # can agree by construction.
    #
    # A `Proc` cannot be usefully compared, so the cache below cannot
    # tell two measure functions apart -- and it has to, because a font
    # size change alters every answer without altering this struct. That
    # is what `key` is: an owner-supplied integer standing for
    # "everything my measure function reads that is not the segment I
    # hand it". Get it wrong and the cache serves a stale wrap; the
    # owner is the only code that knows what belongs in it, which is why
    # it is a required argument rather than something guessed here.
    struct WrapWidth
      alias Measure = Proc(WrappedLine, Int32)

      # Columns or pixels -- whichever unit `#width_of` answers in.
      getter limit : Int32

      # See the note above: the owner's digest of everything else its
      # measure function depends on. Always 0 for a column wrap, which
      # depends on nothing but the characters.
      getter key : Int32

      @measure : Measure?

      # Wrap at a character count, exactly as this class always has.
      def self.columns(count : Int32) : WrapWidth
        new({count, 1}.max, 0, nil)
      end

      # Wrap at `width` of whatever unit `measure` answers in.
      def self.pixels(width : Int32, key : Int32, measure : Measure,
                      line_key : Int32? = nil,
                      row_tokens : Array(Array(SyntaxHighlighter::Token))? = nil) : WrapWidth
        new({width, 1}.max, key, measure, line_key, row_tokens)
      end

      # Plan 1509: a measure that reads nothing about a row but its text and
      # `row_tokens[row]` can say so, by passing both of these, and the wrap
      # then caches each line on its own (`TextEditor#wrapped_lines`).
      # `line_key` is everything else the measure depends on -- fonts, size,
      # format -- and NOT the whole buffer's identity, which is `key`'s job.
      # An owner whose measure reads across rows passes neither.
      getter line_key : Int32?
      getter row_tokens : Array(Array(SyntaxHighlighter::Token))?

      protected def initialize(@limit : Int32, @key : Int32, @measure : Measure?,
                               @line_key : Int32? = nil,
                               @row_tokens : Array(Array(SyntaxHighlighter::Token))? = nil)
      end

      def measured? : Bool
        !@measure.nil?
      end

      # How wide `segment` is, in this width's own unit.
      def width_of(segment : WrappedLine) : Int32
        m = @measure
        m ? m.call(segment) : segment.text.size
      end

      # Deliberately *not* including the proc: see `key`.
      def_equals_and_hash limit, key, measured?
    end

    # Every wrap-aware method takes either, and a bare `Int32` means
    # columns -- so no caller written before #209 has to say so.
    alias WrapSpec = WrapWidth | Int32

    # The last wrap, and the buffer it was computed from.
    #
    # ## Why there is a cache here now, and why it is keyed on content
    #
    # A column wrap is string slicing and `#rindex`; burl's benchmark
    # put a whole 60 KB buffer at 0.077 ms, which is cheap enough that
    # `#draw` and the click hit-test could each simply ask for one every
    # frame, and did. A *measured* wrap calls back into the owner's font
    # machinery once per candidate break, which is one to two orders of
    # magnitude more expensive and is not affordable sixty times a
    # second. So the wrap that used to be recomputed is now remembered.
    #
    # The validity test is the one `BodyMemo` in this shard already
    # argues for at length, for the same reason: `@lines` is replaced
    # string-by-string by exactly three methods, Crystal strings are
    # immutable, so *same object at the same index* means *same
    # characters* with no exceptions and no allocation. A revision
    # counter would be an invariant spread across every mutation site,
    # which is the failure this codebase keeps finding by hand. What a
    # stale wrap looks like, if you are wondering whether it is worth
    # the pointer comparisons: text drawn at yesterday's line breaks
    # with a caret placed at today's.
    #
    # One slot, not a map. Within a frame the wrap width does not
    # change, and the two widths that alternate across a *resize* both
    # miss anyway.
    @wrap_spec : WrapWidth? = nil
    @wrap_snapshot : Array(String)? = nil
    @wrap_rows : Array(WrappedLine)? = nil

    # The buffer laid out at `wrap_width`, one `WrappedLine` per visual
    # row.
    #
    # **The returned array is the cache's own and must not be mutated.**
    # Every caller in this shard and in burl reads it; that is the same
    # latitude `BodyMemo` already takes with the token and misspelling
    # lists it hands out.
    def wrapped_lines(wrap_width : WrapSpec) : Array(WrappedLine)
      spec = wrap_width.is_a?(WrapWidth) ? wrap_width : WrapWidth.columns(wrap_width)
      snapshot = @wrap_snapshot
      rows = @wrap_rows
      if rows && snapshot && @wrap_spec == spec && lines_same?(snapshot)
        return rows
      end
      rows = spec.measured? ? wrap_measured(spec) : wrap_by_columns(spec.limit)
      @wrap_spec = spec
      @wrap_snapshot = @lines.dup
      @wrap_rows = rows
      rows
    end

    private def lines_same?(snapshot : Array(String)) : Bool
      return false unless snapshot.size == @lines.size
      snapshot.each_with_index do |line, i|
        return false unless line.same?(@lines[i])
      end
      true
    end

    # Drops the wrap cache. Nothing in the app needs this -- keying on
    # content is what makes that true -- and it is here for a spec that
    # wants to prove the cache is what answered.
    def forget_wrap! : Nil
      @wrap_spec = nil
      @wrap_snapshot = nil
      @wrap_rows = nil
    end

    private def wrap_by_columns(width : Int32) : Array(WrappedLine)
      result = [] of WrappedLine
      @lines.each_with_index do |line, row|
        if line.size <= width
          result << WrappedLine.new(row, 0, line)
          next
        end
        start = 0
        while line.size - start > width
          remaining = line[start..]
          # Break after the last space at-or-before the width limit so
          # segments end on a word boundary; the space itself stays at
          # the end of the segment (not the next one) so segments keep
          # tiling the line exactly with no characters dropped -- a
          # single long word with no such space hard-breaks at the
          # width instead.
          break_at = remaining[0, width].rindex(' ')
          len = break_at ? break_at + 1 : width
          result << WrappedLine.new(row, start, remaining[0, len])
          start += len
        end
        result << WrappedLine.new(row, start, line[start..])
      end
      result
    end

    # The same greedy rule as `#wrap_by_columns`, with "the width limit"
    # read as pixels and found by measurement rather than by counting.
    #
    # Structurally identical on purpose: break after the last space at
    # or before the limit, hard-break a single over-long word, and let
    # the segments tile the logical row exactly. Only the definition of
    # "at or before the limit" moves, so every downstream invariant
    # (`#visual_end_col`, `#visual_index_of`, the caret arithmetic that
    # depends on tiling) holds unchanged.
    #
    # ## The measurement budget
    #
    # The obvious loop -- measure the prefix after every candidate break
    # -- is O(words) measurements per segment, each one scanning the
    # whole prefix. Two things cut that down:
    #
    #   - **Whole lines that fit are one measurement.** Most logical
    #     lines in real prose are shorter than the pane, and those cost
    #     exactly one call and produce exactly one segment, which is the
    #     same shape the column path's `line.size <= width` fast path
    #     has always had.
    #   - **Binary search, not a scan, for the ones that don't.** Prefix
    #     width is monotonic in prefix length for any left-to-right
    #     layout, so the last character that fits can be found in
    #     `log2(len)` measurements instead of `len`.
    #
    # Monotonicity is an assumption about the owner's measure function
    # and it is worth saying out loud rather than leaving implied: an
    # owner that rounds each of several style runs to whole pixels can
    # in principle report one more character as one pixel *narrower*.
    # The cost of that is a break point one character away from ideal on
    # a styled row -- not a lost character, not a broken tiling, because
    # nothing below depends on where the search lands beyond "at least
    # one character of progress".
    private def wrap_measured(spec : WrapWidth) : Array(WrappedLine)
      if (row_tokens = spec.row_tokens) && (line_key = spec.line_key)
        return wrap_measured_by_line(spec, row_tokens, line_key)
      end
      result = [] of WrappedLine
      @lines.each_with_index { |line, row| wrap_line_measured(spec, row, line, result) }
      result
    end

    # Plan 1509: each line's segments from the last wrap, keyed by the
    # line's text, its row's tokens (by content) and the spec's limit and
    # `line_key`, kept as (start column, text) so a line that moved to
    # another row is answered too. A keystroke then wraps one line instead
    # of every line: re-wrapping a 594-line note was 41% of a typing frame.
    # Only for a spec that declares its measure reads nothing but a row's
    # text and tokens (`WrapWidth#row_tokens`), and it is the same function
    # as the walk without it, which is what the spec asserts. Holds only
    # the last wrap's lines.
    alias LineWrapKey = {String, Array(SyntaxHighlighter::Token), Int32, Int32}
    @line_wraps = {} of LineWrapKey => Array({Int32, String})
    getter line_wrap_hits = 0
    getter line_wrap_misses = 0
    private NO_ROW_TOKENS = [] of SyntaxHighlighter::Token

    private def wrap_measured_by_line(spec : WrapWidth, row_tokens : Array(Array(SyntaxHighlighter::Token)),
                                      line_key : Int32) : Array(WrappedLine)
      result = [] of WrappedLine
      kept = {} of LineWrapKey => Array({Int32, String})
      @line_wrap_hits = 0
      @line_wrap_misses = 0
      @lines.each_with_index do |line, row|
        key = {line, row_tokens[row]? || NO_ROW_TOKENS, spec.limit, line_key}
        segments = @line_wraps[key]?
        if segments
          @line_wrap_hits += 1
          segments.each { |(start, text)| result << WrappedLine.new(row, start, text) }
        else
          @line_wrap_misses += 1
          from = result.size
          wrap_line_measured(spec, row, line, result)
          segments = result[from..].map { |wl| {wl.start_col, wl.text} }
        end
        kept[key] = segments
      end
      @line_wraps = kept
      result
    end

    # One logical line's segments, appended to `result`: the body of
    # `#wrap_measured`'s loop, moved here unchanged.
    private def wrap_line_measured(spec : WrapWidth, row : Int32, line : String,
                                   result : Array(WrappedLine)) : Nil
      limit = spec.limit
      if line.empty? || spec.width_of(WrappedLine.new(row, 0, line)) <= limit
        result << WrappedLine.new(row, 0, line)
        return
      end
      start = 0
      while start < line.size
        remaining = line[start..]
        if spec.width_of(WrappedLine.new(row, start, remaining)) <= limit
          result << WrappedLine.new(row, start, remaining)
          break
        end
        # The most characters of `remaining` that fit. At least one,
        # always: a single glyph wider than the whole pane still has
        # to go somewhere, and returning zero here would loop forever.
        fits = 1
        lo = 1
        hi = remaining.size - 1
        while lo <= hi
          mid = (lo + hi) // 2
          if spec.width_of(WrappedLine.new(row, start, remaining[0, mid])) <= limit
            fits = mid
            lo = mid + 1
          else
            hi = mid - 1
          end
        end
        break_at = remaining[0, fits].rindex(' ')
        len = break_at ? break_at + 1 : fits
        result << WrappedLine.new(row, start, remaining[0, len])
        start += len
      end
    end

    # The index into `wrapped_lines(wrap_width)` containing `pos`.
    # Segments tile each logical row exactly, so "the last segment on
    # this row whose start_col <= pos.col" is always the unique right
    # answer, including at end-of-line where `pos.col` equals the
    # final segment's `start_col + text.size`.
    def visual_index_of(pos : Pos, wrapped : Array(WrappedLine)) : Int32?
      found = nil
      wrapped.each_with_index do |wl, i|
        next unless wl.logical_row == pos.row
        found = i if wl.start_col <= pos.col
      end
      found
    end

    # Screen hit-testing: the logical `Pos` under wrapped visual row
    # `visual_row`, column `visual_col` (both 0-based, clamped into
    # range) -- what a mouse click maps a pixel-derived row/col to.
    #
    # The column is clamped by `#visual_end_col` rather than to the
    # segment's own length, because a click lands on the row it was
    # aimed at or it is not a hit test at all. Clicking past the right
    # end of a soft-wrapped, non-final segment asks for the column that
    # is also the next segment's first, and the renderer draws a caret
    # there one row further down than the pixel the user clicked.
    def position_at(wrap_width : WrapSpec, visual_row : Int32, visual_col : Int32) : Pos
      wrapped = wrapped_lines(wrap_width)
      return Pos.new(0, 0) if wrapped.empty?
      idx = visual_row.clamp(0, wrapped.size - 1)
      wl = wrapped[idx]
      col = (wl.start_col + visual_col).clamp(wl.start_col, visual_end_col(wrapped, idx))
      Pos.new(wl.logical_row, col)
    end

    # ------------------------------------------------------ movement

    # A plain (non-extending) Left/Right with an active selection
    # collapses to the selection's near boundary instead of moving one
    # more character from the raw cursor -- the convention every
    # mainstream editor uses (VS Code, Sublime, ...), and the one
    # `paste`'s own spec relies on ("select word, arrow off it, paste
    # right where the selection ended").
    def move_left(extending : Bool = false) : Nil
      each_cursor { move_left_at_active(extending) }
    end

    def move_right(extending : Bool = false) : Nil
      each_cursor { move_right_at_active(extending) }
    end

    # Ctrl+Left and Ctrl+Right (#258), over the same
    # `RaylibWidgets::WordBoundary` `#word_range_at` below reads and the
    # same one `LineEdit` moves by -- which is the whole point of that
    # module existing rather than of these two methods.
    #
    # **A line boundary is a stop.** Ctrl+Right at the end of a line
    # lands at the start of the next one rather than running on to the
    # first word in it, and Ctrl+Left at column 0 lands at the end of
    # the previous line. That is `#move_left`/`#move_right`'s own
    # line-crossing rule, one word at a time instead of one character,
    # and it is the conservative half of the two conventions in the
    # wild: an editor that skips straight into the next line's first
    # word is faster in prose and unusable in a list, where every line
    # is a destination. Nothing is lost -- the next press does what the
    # skipping version would have done in one.
    #
    # Unlike the plain arrows these do **not** collapse onto a
    # selection's near boundary; they move from the caret and drop the
    # selection. `LineEdit#move_word_left` argues that at length, and
    # the two classes agreeing about it is the point.
    def move_word_left(extending : Bool = false) : Nil
      each_cursor { move_word_left_at_active(extending) }
    end

    def move_word_right(extending : Bool = false) : Nil
      each_cursor { move_word_right_at_active(extending) }
    end

    def move_up(wrap_width : WrapSpec, extending : Bool = false) : Nil
      each_cursor { move_visual(wrap_width, -1, extending) }
    end

    def move_down(wrap_width : WrapSpec, extending : Bool = false) : Nil
      each_cursor { move_visual(wrap_width, 1, extending) }
    end

    # Home/End over the *visual* row the caret is on, not the logical
    # line -- in a soft-wrapped body pane those are different places,
    # and the logical answer sends the caret off the screen row the key
    # was pressed on. On a line short enough not to wrap the two
    # coincide exactly (one segment, `start_col` 0, `text` the whole
    # line), so nothing about an unwrapped line changes.
    #
    # `wrap_width` is a parameter here for the same reason
    # `#move_up`/`#move_down` take one rather than reading a field:
    # only the caller knows the viewport width. Both also clear the
    # sticky `desired_col` (that is `set_cursor`'s default), because
    # Home/End are a deliberate horizontal move -- a Down straight
    # after Home means "column 0 of the next row", not "back to
    # wherever the last vertical run started".
    def move_home(wrap_width : WrapSpec, extending : Bool = false) : Nil
      each_cursor { move_home_at_active(wrap_width, extending) }
    end

    def move_end(wrap_width : WrapSpec, extending : Bool = false) : Nil
      each_cursor { move_end_at_active(wrap_width, extending) }
    end

    # Jump the cursor directly to an arbitrary position -- what a mouse
    # click needs (paired with `position_at` to get there from a pixel)
    # that none of the relative `move_*` methods above provide on their
    # own. Clamped defensively even though `position_at` already produces
    # an in-range `Pos`, since this is a public entry point on its own,
    # not only `position_at`'s partner.
    #
    # With several cursors this collapses back to one, because they all
    # land on the same spot and `#each_cursor` drops the duplicates --
    # which is exactly what clicking should do to a multi-cursor state,
    # and matches every editor that has both features.
    def move_to(pos : Pos, extending : Bool = false) : Nil
      each_cursor { set_cursor(clamp_pos(pos), extending) }
    end

    # Rewrite every cursor where it stands, without collapsing them.
    #
    # `#move_to` is the *one destination* version, and stays exactly
    # what it was: one position for every cursor means one cursor,
    # which is what a click means. This is for the other kind of
    # caller -- one holding a **rule** about where a caret may rest,
    # rather than a place it wants a caret to go.
    #
    # Enforcing such a rule through `#move_to` is not merely awkward,
    # it is destructive: correcting the one caret that broke the rule
    # would delete every other caret as the price. So an owner with a
    # rule had no choice but to stop enforcing it the moment a second
    # caret existed -- and a rule with an exception is not a rule. That
    # is the hole this closes, and burl's atomic wiki-links (its
    # ADR-0016 part 8, ticket #63) are the owner it was open for.
    #
    # The block receives each cursor's whole `CursorState` and returns
    # the state to replace it with; returning the argument unchanged --
    # the answer for most cursors most of the time -- costs nothing.
    # Whole state rather than a bare position because `extending:` is
    # one flag for every cursor and no value of it means "each of you
    # keep whatever anchor you already had", which is precisely what a
    # rule-enforcing caller needs: it is correcting a position, not
    # starting or ending anybody's selection.
    #
    # Positions are clamped and coincident cursors deduped afterwards,
    # exactly as after any other movement, so a block returning
    # nonsense cannot leave the editor inconsistent. Count and order --
    # and therefore which cursor is primary -- are the block's to keep:
    # this is a map, not a filter.
    #
    # Reading the editor from the block (`#line`, `#text`) is the
    # point, since that is what a rule is written against. **Editing**
    # it from the block is not supported: the new cursor list is not
    # installed until the map finishes, so an edit would be applied at
    # the cursors this call is in the middle of replacing.
    def move_each(& : CursorState -> CursorState) : Nil
      @cursors = @cursors.map { |c| yield c }
      clamp_cursors
      dedupe_cursors
      @last_action = nil
    end

    private def move_left_at_active(extending : Bool) : Nil
      if !extending && (range = range_of(active))
        set_cursor(range[0], false)
        return
      end
      p = active.cursor
      new_pos = if p.col > 0
                  Pos.new(p.row, p.col - 1)
                elsif p.row > 0
                  Pos.new(p.row - 1, @lines[p.row - 1].size)
                else
                  p
                end
      set_cursor(new_pos, extending)
    end

    private def move_right_at_active(extending : Bool) : Nil
      if !extending && (range = range_of(active))
        set_cursor(range[1], false)
        return
      end
      p = active.cursor
      new_pos = if p.col < @lines[p.row].size
                  Pos.new(p.row, p.col + 1)
                elsif p.row < @lines.size - 1
                  Pos.new(p.row + 1, 0)
                else
                  p
                end
      set_cursor(new_pos, extending)
    end

    private def move_word_left_at_active(extending : Bool) : Nil
      p = active.cursor
      new_pos = if p.col > 0
                  Pos.new(p.row, WordBoundary.left(@lines[p.row], p.col))
                elsif p.row > 0
                  Pos.new(p.row - 1, @lines[p.row - 1].size)
                else
                  p
                end
      set_cursor(new_pos, extending)
    end

    private def move_word_right_at_active(extending : Bool) : Nil
      p = active.cursor
      line = @lines[p.row]
      new_pos = if p.col < line.size
                  Pos.new(p.row, WordBoundary.right(line, p.col))
                elsif p.row < @lines.size - 1
                  Pos.new(p.row + 1, 0)
                else
                  p
                end
      set_cursor(new_pos, extending)
    end

    private def move_visual(wrap_width : WrapSpec, direction : Int32, extending : Bool) : Nil
      wrapped = wrapped_lines(wrap_width)
      state = active
      idx = visual_index_of(state.cursor, wrapped)
      return unless idx
      current = wrapped[idx]
      col_in_seg = state.desired_col || (state.cursor.col - current.start_col)
      target_idx = idx + direction
      return unless target_idx >= 0 && target_idx < wrapped.size
      target = wrapped[target_idx]
      # `#visual_end_col`, not `start_col + text.size`: the latter is
      # the *next* segment's `start_col`, which `#visual_index_of`
      # resolves to the row after the target -- one Down moving the
      # caret two rows. See that method for the whole argument.
      new_col = (target.start_col + col_in_seg).clamp(target.start_col, visual_end_col(wrapped, target_idx))
      # The sticky column rides along on the cursor it belongs to, so a
      # second cursor in a different column keeps its own. It keeps the
      # column the user *asked* for, not the clamped one, so travelling
      # past a short row and back out the other side restores it.
      set_cursor(Pos.new(target.logical_row, new_col), extending, desired_col: col_in_seg)
    end

    private def move_home_at_active(wrap_width : WrapSpec, extending : Bool) : Nil
      wrapped = wrapped_lines(wrap_width)
      idx = visual_index_of(active.cursor, wrapped)
      return unless idx
      wl = wrapped[idx]
      set_cursor(Pos.new(wl.logical_row, wl.start_col), extending)
    end

    private def move_end_at_active(wrap_width : WrapSpec, extending : Bool) : Nil
      wrapped = wrapped_lines(wrap_width)
      idx = visual_index_of(active.cursor, wrapped)
      return unless idx
      set_cursor(Pos.new(wrapped[idx].logical_row, visual_end_col(wrapped, idx)), extending)
    end

    # The right-most column a caret may occupy *on* the segment at
    # `idx` -- the one answer to "where does this visual row end", and
    # the bound every caller that puts a caret on a nominated visual
    # row has to respect, not only End.
    #
    # For the *last* segment of a logical row that is the line's own
    # end -- exactly what logical-line End always did, which is why an
    # unwrapped line (whose only segment is its last) keeps its old
    # behaviour by construction rather than by a special case.
    #
    # For any earlier segment it has to stay *strictly* before the next
    # segment's `start_col`. Segments tile a row exactly, so the
    # position one past this segment's last character *is* the next
    # segment's first, and `#visual_index_of` -- which is what a
    # renderer draws each caret from -- resolves that shared column to
    # the later row. Landing there would draw the caret at the start of
    # the row below, the one thing End must not look like, and it is
    # also where Home on that row already puts it. Trailing spaces go
    # too: the space a word wrap breaks after is drawn at the end of
    # the row but is not text the user can see, so the caret belongs
    # after the last visible glyph. A segment hard-broken mid-word has
    # no such space, and the `size - 1` bound is what keeps it on its
    # own row.
    #
    # Four callers now share it (ticket #18): End, the Up/Down of
    # `#move_visual`, the Ctrl+Alt+Up/Down of `#add_cursor_visual`, and
    # the mouse hit-test `#position_at`. Each of those independently
    # clamped to `start_col + text.size`, which is precisely the next
    # segment's `start_col`, so each independently drew the caret a row
    # low; writing the bound once is what stops a fifth caller from
    # rediscovering it.
    private def visual_end_col(wrapped : Array(WrappedLine), idx : Int32) : Int32
      wl = wrapped[idx]
      nxt = wrapped[idx + 1]?
      return wl.start_col + wl.text.size if nxt.nil? || nxt.logical_row != wl.logical_row
      stop = {wl.text.rstrip(' ').size, wl.text.size - 1}.min
      wl.start_col + {stop, 0}.max
    end

    # ------------------------------------------------- multi-cursor

    # A second (third, ...) caret at `pos`. A no-op if a cursor is
    # already sitting there -- two cursors at one position would type
    # every character twice and are indistinguishable on screen.
    def add_cursor_at(pos : Pos) : Nil
      p = clamp_pos(pos)
      return if @cursors.any? { |c| c.cursor == p }
      @cursors << CursorState.new(p)
    end

    # Sublime's Ctrl+Alt+Down: a new caret one *visual* line below the
    # bottom-most existing one, in the same column. Visual rather than
    # logical so that repeatedly pressing it down a soft-wrapped
    # paragraph walks the screen the way it looks like it should.
    def add_cursor_below(wrap_width : WrapSpec) : Nil
      add_cursor_visual(wrap_width, 1)
    end

    # Ctrl+Alt+Up: the same, above the top-most existing caret.
    def add_cursor_above(wrap_width : WrapSpec) : Nil
      add_cursor_visual(wrap_width, -1)
    end

    private def add_cursor_visual(wrap_width : WrapSpec, direction : Int32) : Nil
      wrapped = wrapped_lines(wrap_width)
      # Grow from the far end in the direction of travel, so pressing
      # the key N times gives N new carets marching away rather than N
      # attempts to occupy the one row next to the primary.
      from = direction > 0 ? @cursors.max_by(&.cursor) : @cursors.min_by(&.cursor)
      idx = visual_index_of(from.cursor, wrapped)
      return unless idx
      current = wrapped[idx]
      col_in_seg = from.cursor.col - current.start_col
      target_idx = idx + direction
      return unless target_idx >= 0 && target_idx < wrapped.size
      target = wrapped[target_idx]
      # Same bound as `#move_visual` and for the same reason: without
      # it a new caret asked for one visual row down lands on the
      # column the row *after* that starts at, and Ctrl+Alt+Down
      # appears to skip a row.
      new_col = (target.start_col + col_in_seg).clamp(target.start_col, visual_end_col(wrapped, target_idx))
      add_cursor_at(Pos.new(target.logical_row, new_col))
    end

    # Sublime's Ctrl+D, in its two halves: with no selection it selects
    # the word under the primary cursor (and stops there -- the first
    # press is "what am I matching?"); with a selection it adds another
    # cursor at the next occurrence of that text.
    #
    # The search starts after the *last* existing selection rather than
    # after the primary's, and skips occurrences some cursor already
    # owns, so pressing it repeatedly walks forward through the document
    # instead of re-finding the second match every time. It wraps around
    # to the top of the document once, and finding nothing free (the
    # word occurs only where cursors already are) is a no-op.
    def select_next_occurrence : Nil
      select_next_occurrence { true }
    end

    # The same, for an owner that has somewhere a caret may not go.
    #
    # The block is asked about each candidate occurrence -- its `{from,
    # to}` -- before a cursor is put there, and answering false skips
    # it and keeps searching, exactly as an occurrence some cursor
    # already owns is skipped. Snapping the caret out afterwards is not
    # an alternative: a *selection* with one end in a forbidden region
    # has no honest place to be snapped to, and an occurrence the user
    # cannot put a caret in is not an occurrence.
    #
    # The wrap-around and the "nothing free is a no-op" termination are
    # unchanged, so a document whose every occurrence is refused ends
    # the search rather than cycling.
    def select_next_occurrence(& : Pos, Pos -> Bool) : Nil
      unless range = selection_range
        select_word_at_primary
        return
      end
      needle = slice(range[0], range[1])
      return if needle.empty?
      doc = text
      taken = @cursors.compact_map { |c| range_of(c).try { |r| offset_of(r[0]) } }
      start = @cursors.max_of { |c| offset_of(range_of(c).try(&.[1]) || c.cursor) }
      found = next_free_occurrence(doc, needle, start, taken) do |at|
        yield pos_of(at), pos_of(at + needle.size)
      end
      return unless found
      @cursors << CursorState.new(pos_of(found + needle.size), pos_of(found))
    end

    # Back to a single caret -- Escape, and anything else that ends a
    # multi-cursor gesture. The primary keeps its selection: collapsing
    # the *cursor list* and clearing the *selection* are two different
    # user intentions.
    def collapse_to_primary : Nil
      @cursors = [@cursors[0]]
      @active = 0
    end

    # Select the whole buffer (ticket #99).
    #
    # **Collapses to one cursor**, which is a decision rather than a
    # convenience: "select all" names a single range, and leaving three
    # carets alive each holding their own copy of it would mean the very
    # next keystroke edited at three places inside one selection. The
    # anchor goes to the start and the caret to the end, so Shift+Left
    # shrinks the selection from the end the way it does after any other
    # selection gesture.
    #
    # An empty buffer selects nothing rather than an empty range at
    # {0,0}: `#selection_range` returning a zero-width range would make
    # `#selecting?` true with nothing selected, and every consumer would
    # have to special-case it. One line, no characters, no selection.
    def select_all : Nil
      last_row = @lines.size - 1
      return if last_row < 0
      last_col = @lines[last_row].size
      return if last_row == 0 && last_col == 0
      @cursors = [CursorState.new(Pos.new(last_row, last_col), Pos.new(0, 0))]
      @active = 0
      @last_action = nil
    end

    # The word under the primary caret, as a selection (ticket #99).
    #
    # Public because a double-click needs it and `#select_next_occurrence`
    # is no longer the only caller. The behaviour is unchanged and the
    # note below is the reason it is worth having exactly one of.
    def select_word_at_primary : Nil
      state = @cursors[0]
      return unless range = word_range_at(state.cursor)
      from, to = range
      @cursors[0] = CursorState.new(Pos.new(state.cursor.row, to), Pos.new(state.cursor.row, from))
    end

    # The `[from, to)` columns of the word at `pos`, or nil if `pos` is
    # not in or beside one.
    #
    # Public and separate from the selection above because a caller can
    # need the *bounds* without wanting the selection: a double-click
    # detector has to answer "is this the same word as the last click"
    # before it knows whether the gesture is a double-click at all, and
    # asking by selecting would be a side effect on a single click
    # (ticket #99).
    #
    # Expands in both directions, so a cursor resting just past the end
    # of a word still finds that word rather than nothing -- which is
    # where the caret lands after double-clicking or after typing one,
    # and the single most common place Ctrl+D is pressed.
    def word_range_at(pos : Pos) : {Int32, Int32}?
      return nil unless line = @lines[pos.row]?
      col = pos.col.clamp(0, line.size)
      from = col
      to = col
      while from > 0 && WordBoundary.word_char?(line[from - 1])
        from -= 1
      end
      while to < line.size && WordBoundary.word_char?(line[to])
        to += 1
      end
      return nil if from == to
      {from, to}
    end

    private def next_free_occurrence(doc : String, needle : String, start : Int32,
                                     taken : Array(Int32), & : Int32 -> Bool) : Int32?
      at = start
      # Two passes: `start`..end, then 0..end for the wrap-around. The
      # second pass re-scans the region before `start` and stops at the
      # first free hit, so a document whose every occurrence is already
      # claimed terminates rather than cycling. An occurrence the
      # caller's block refuses counts as claimed for exactly that
      # reason: both are "keep looking", and both have to run out.
      2.times do
        while idx = doc.index(needle, at)
          return idx if !taken.includes?(idx) && yield idx
          at = idx + 1
        end
        at = 0
      end
      nil
    end

    private def offset_of(pos : Pos) : Int32
      off = 0
      pos.row.times { |r| off += @lines[r].size + 1 }
      off + pos.col
    end

    private def pos_of(offset : Int32) : Pos
      remaining = offset
      @lines.each_with_index do |line, row|
        return Pos.new(row, remaining) if remaining <= line.size
        remaining -= line.size + 1
      end
      Pos.new(@lines.size - 1, @lines[-1].size)
    end

    # ------------------------------------------ cursor bookkeeping

    private def active : CursorState
      @cursors[@active]
    end

    # Writes the active cursor. `desired_col` defaults to "forget the
    # sticky column", so only `#move_visual` -- the one method that
    # wants it kept -- has to say so.
    private def set_cursor(pos : Pos, extending : Bool, desired_col : Int32? = nil) : Nil
      state = @cursors[@active]
      anchor = extending ? (state.anchor || state.cursor) : nil
      @cursors[@active] = CursorState.new(pos, anchor, desired_col)
      @last_action = nil
    end

    # Runs `block` once per cursor with that cursor active. Movement
    # only -- nothing here shifts any other cursor's position, so
    # (unlike `#edit_all`) the order does not matter.
    private def each_cursor(& : -> _) : Nil
      (0...@cursors.size).each do |i|
        @active = i
        yield
      end
      @active = 0
      dedupe_cursors
    end

    # Applies one edit at every cursor.
    #
    # The order is the whole trick. Cursors are processed **bottom-up**
    # (descending document position), so every cursor still waiting its
    # turn sits earlier in the document than the edit just made and is
    # therefore untouched by it -- the standard way to apply
    # simultaneous edits without them corrupting each other's positions.
    #
    # The half that is easy to forget: the cursors *already* processed
    # sit **after** the current edit, so they very much are shifted by
    # it. Typing "X" at columns 2 and 5 of "ab cd" has to end at columns
    # 3 and 7, not 3 and 6, and only the second of those falls out of
    # bottom-up ordering alone. `EditSpan` + `#shift_pos` is that
    # correction: each single-cursor step reports which region of the
    # old document it replaced, and every already-placed cursor after
    # that region is moved by the same amount the suffix moved.
    #
    # Undo is pushed once for the whole sweep (one keystroke, one undo
    # step) and only if something actually changed, so a Backspace with
    # every cursor already at the start of the document leaves no empty
    # history entry behind.
    private def edit_all(coalesce : Bool, & : -> EditSpan?) : Bool
      before = current_snapshot
      edited = false
      order = (0...@cursors.size).to_a.sort! { |a, b| region_start(@cursors[b]) <=> region_start(@cursors[a]) }
      done = [] of Int32
      order.each do |i|
        @active = i
        rows_before = @lines.size
        if span = yield
          edited = true
          landed = @cursors[i].cursor
          drows = @lines.size - rows_before
          done.each { |j| @cursors[j] = shift_state(@cursors[j], span, landed, drows) }
        end
        done << i
      end
      @active = 0
      return false unless edited
      unless coalesce
        @undo << before
        @redo.clear
      end
      clamp_cursors
      dedupe_cursors
      true
    end

    # Where a cursor's edit *starts*: the selection's near end, or the
    # bare cursor. Sorting on this (rather than on the cursor itself)
    # is what makes "everything not yet processed lies before the
    # current edit" true for selections as well as for plain carets.
    private def region_start(state : CursorState) : Pos
      range_of(state).try(&.[0]) || state.cursor
    end

    private def shift_state(state : CursorState, span : EditSpan, landed : Pos, drows : Int32) : CursorState
      CursorState.new(
        shift_pos(state.cursor, span, landed, drows),
        state.anchor.try { |a| shift_pos(a, span, landed, drows) },
        state.desired_col)
    end

    # Where old position `q` ends up after an edit that replaced
    # `span.from...span.to` and left the cursor at `landed` (which is
    # exactly where the untouched suffix now begins), changing the line
    # count by `drows`.
    private def shift_pos(q : Pos, span : EditSpan, landed : Pos, drows : Int32) : Pos
      return q if q <= span.from
      # Inside the replaced region there is no "corresponding" position
      # left to map to, so it collapses onto the edit point -- the
      # clamped-into-the-result behaviour a cursor caught inside another
      # cursor's deleted selection needs.
      return landed if q < span.to
      if q.row == span.to.row
        Pos.new(landed.row, landed.col + (q.col - span.to.col))
      else
        Pos.new(q.row + drows, q.col)
      end
    end

    private def clamp_pos(pos : Pos) : Pos
      row = pos.row.clamp(0, @lines.size - 1)
      Pos.new(row, pos.col.clamp(0, @lines[row].size))
    end

    private def clamp_cursors : Nil
      @cursors = @cursors.map do |c|
        CursorState.new(clamp_pos(c.cursor), c.anchor.try { |a| clamp_pos(a) }, c.desired_col)
      end
    end

    # Two cursors that have arrived at the same position are one
    # cursor: keeping both would double every subsequent keystroke.
    # Lowest index wins, so the primary is never the one dropped.
    private def dedupe_cursors : Nil
      return if @cursors.size == 1
      seen = Set(Pos).new
      kept = [] of CursorState
      @cursors.each do |c|
        next if seen.includes?(c.cursor)
        seen << c.cursor
        kept << c
      end
      @cursors = kept
    end

    # ------------------------------------------ structural mutation

    # The only three methods allowed to touch `@lines`, so that "the two
    # arrays are the same length and entry `i` of one describes entry `i`
    # of the other" is a property of *three* methods rather than of
    # every edit path. `grep -n '@lines\.\|@lines\[' ` over this file
    # should find `@lines` mutated nowhere else.

    # New text for an existing line. **Keeps the id**: a block that is
    # edited is still the same block, which is the entire reason ids
    # exist rather than the text being matched up after the fact.
    private def write_line(row : Int32, text : String) : Nil
      @lines[row] = text
    end

    # A line that did not exist before, and therefore has no identity
    # until an owner gives it one -- or a line moved from elsewhere in the
    # buffer, which brings the identity *id* it had there (`#move_line`).
    private def insert_line(row : Int32, text : String, id : String? = nil) : Nil
      @lines.insert(row, text)
      @line_ids.insert(row, id)
    end

    private def delete_line(row : Int32) : Nil
      @lines.delete_at(row)
      @line_ids.delete_at(row)
    end

    private def delete_lines(range : Range(Int32, Int32)) : Nil
      @lines.delete_at(range)
      @line_ids.delete_at(range)
    end

    # ------------------------------------------------------- editing

    def insert_char(ch : Char) : Nil
      coalesce = @last_action == :type && @cursors.all? { |c| c.anchor.nil? }
      edit_all(coalesce) { insert_char_at_active(ch) }
      @last_action = :type
    end

    def insert_newline : Nil
      edit_all(false) { insert_newline_at_active }
      @last_action = nil
    end

    def insert_text(str : String) : Nil
      return if str.empty?
      edit_all(false) { insert_text_at_active(str) }
      @last_action = nil
    end

    def delete_backward : Nil
      any_selection = @cursors.any? { |c| range_of(c) }
      coalesce = !any_selection && @last_action == :delete_backward
      edit_all(coalesce) { delete_backward_at_active }
      @last_action = any_selection ? nil : :delete_backward
    end

    def delete_forward : Nil
      any_selection = @cursors.any? { |c| range_of(c) }
      coalesce = !any_selection && @last_action == :delete_forward
      edit_all(coalesce) { delete_forward_at_active }
      @last_action = any_selection ? nil : :delete_forward
    end

    def delete_selection : Nil
      edit_all(false) { take_selection_at_active }
      @last_action = nil
    end

    # One row's whole text, replaced in **one** undo step (#79).
    #
    # ## Why this is a primitive and not a caller's loop
    #
    # The loop it replaces is `move_to`, `n.times { delete_backward }`,
    # `insert_text` -- and that is **two** undo entries, not one. The
    # first `delete_backward` finds `@last_action` set to something else
    # and pushes a snapshot, the rest coalesce into it, and
    # `insert_text` pushes its own unconditionally. So one gesture
    # undoes to the state *between* the deletion and the insertion,
    # which is the row **emptied** -- the loop deletes as many
    # characters as the old line had.
    #
    # Nothing public could fix that at the call site: `#edit_all` is
    # private and `#insert_text` hard-codes a snapshot. The choice was a
    # general `grouped { }` bracket or this, and this is the one an
    # editor should own anyway -- burl's three whole-row callers
    # (`#toggle_todo!`, `#stamp_new_todos!`, `#commit_table_cell!`) all
    # want exactly "this row now says that".
    #
    # **Whole-row only, and that is a boundary rather than an
    # oversight.** Two more burl sites run the same loop over a *range*
    # -- a spelling correction and a link completion -- and still have
    # the two-entry defect. The primitive for those is a range replace
    # of which this is the whole-row instance: a wider API, and not what
    # #79 scoped. Both are named in place and on the ticket.
    #
    # ## A second path was claimed here, and it does not exist
    #
    # An earlier version of this comment said `#move_to` does not touch
    # `@last_action`, so the loop's first delete could coalesce with an
    # *unrelated preceding* deletion. **It does touch it.**
    # `#set_cursor` ends with `@last_action = nil` and every movement
    # goes through it, so the loop could not swallow a preceding
    # gesture, and an explicit clear here would be dead code -- the
    # `#move_to` below has already done it.
    #
    # Caught by mutating the clear out and watching the example named
    # for it stay green. The claim had been read off `#move_to`'s three
    # lines without following them into `#set_cursor`. What a following
    # deletion actually relies on is that movement, which is worth
    # knowing before somebody reorders this method.
    #
    # ## Shape
    #
    # `#indent_lines`' exactly -- snapshot, `#write_line`, push, clear
    # the redo stack -- because it is the same kind of operation: whole
    # lines rewritten in place, the row never destroyed, so **the line's
    # identity survives** and `BodyBlocks`' per-block flush still sees
    # the block it knew.
    #
    # The caret lands at the end of the new text and every other cursor
    # is collapsed into it, which is what the loop did and what the one
    # gesture means. `false` when the row is out of range or already
    # says this, and nothing is pushed in either case -- a caller can
    # tell, the way `#indent_lines` lets one tell.
    #
    # ## It does one thing LESS than the loop, and that is the guard
    #
    # `#write_line` assigns `@lines[row]` and **does not split on
    # newlines**, where `#insert_text` does. So a `text` carrying a
    # `\n` would land as one corrupt slot: `#text` would report one more
    # line than `@lines` holds, and every row-addressed reader from
    # there is off by one -- `#line_ids`, the wrap, the caret, a block
    # flush.
    #
    # No caller can produce one today (a toggled task line, a stamped
    # date, a committed table cell are all single lines), which is
    # exactly why the primitive needs the guard rather than the callers:
    # the next one will not know. Refused like the other two rather than
    # raised, for the same reason -- the answer to "could this happen"
    # is a `false` the caller can read, and this class has no raise
    # anywhere else.
    # Row `row` as `text`, with no undo step of its own and the redo stack
    # kept: for a rewrite the person did not make, which they cannot see
    # (plan 430, RL9a: burl pinning a recipe's table name to its heading
    # as the body is saved, the id hidden as a bound link's is). Their next
    # undo undoes what they typed. False, and nothing changed, for a row
    # out of range, a newline, or the text the row has.
    def rewrite_line(row : Int32, text : String) : Bool
      return false unless 0 <= row < @lines.size
      return false if text.includes?('\n') || @lines[row] == text
      write_line(row, text)
      true
    end

    def replace_line(row : Int32, text : String) : Bool
      return false unless 0 <= row < @lines.size
      return false if text.includes?('\n')
      return false if @lines[row] == text
      before = current_snapshot
      write_line(row, text)
      @undo << before
      @redo.clear
      # Clears `@last_action` on the way through `#set_cursor`, which
      # is what makes a following deletion start its own entry.
      move_to(Pos.new(row, text.size))
      true
    end

    # `#replace_line` for several rows at once, as **one** undo entry
    # (burl plan 308: "one answer is one undo step"). Answering a
    # `{single}` question ticks one option and unticks another, two rows
    # written by one gesture; through `#replace_line` twice that is two
    # entries, and the first undo would leave the question with nothing
    # chosen -- a state no gesture produced.
    #
    # All or nothing: every row is checked before any is written, by
    # `#replace_line`'s rules (in range, no newline), so a refusal leaves
    # the buffer and the stack as they were. Rows already saying their
    # text are skipped, and `false` with nothing pushed when no row
    # changes. The caret lands at the end of the last row written.
    def replace_lines(rows : Array({Int32, String})) : Bool
      return false unless rows.all? { |(row, text)| 0 <= row < @lines.size && !text.includes?('\n') }
      changing = rows.reject { |(row, text)| @lines[row] == text }
      return false if changing.empty?
      before = current_snapshot
      changing.each { |(row, text)| write_line(row, text) }
      @undo << before
      @redo.clear
      row, text = changing.last
      move_to(Pos.new(row, text.size))
      true
    end

    # A new line at *row*, pushing the line there and every one after it
    # down, as **one** undo entry (burl plan 1009: a table's `[ + row ]`
    # adds one line, and one undo of this buffer takes it away). *row*
    # may be the line count, which appends. The new line has no id until
    # an owner gives it one, as any typed line has none. Refused on
    # `#replace_line`'s terms: out of range, or a newline in *text*. The
    # caret lands at the end of the new line.
    def add_line(row : Int32, text : String) : Bool
      return false unless 0 <= row <= @lines.size
      return false if text.includes?('\n')
      before = current_snapshot
      insert_line(row, text)
      @undo << before
      @redo.clear
      move_to(Pos.new(row, text.size))
      true
    end

    # The buffer rewritten as *lines*, as **one** undo entry (burl plan
    # 430, RL8: a recipe fix that writes a verb's empty clause adds lines
    # and rewrites others, and one undo takes the whole fix back). Each
    # entry names the row it keeps, which keeps its id, or nil for a new
    # line with none, as `#add_line`'s. A row named by no entry is removed.
    # Rows must be named in increasing order, so nothing moves.
    #
    # All or nothing: refused, with nothing written or pushed, when a row
    # is out of range or out of order, a line holds a newline, there are
    # no lines, or nothing would change. The caret lands at the end of
    # the last line that is new or rewritten.
    def reshape_lines(lines : Array({Int32?, String})) : Bool
      return false if lines.empty? || lines.any? { |(_, text)| text.includes?('\n') }
      rows = lines.compact_map(&.[0])
      return false unless rows.all? { |row| 0 <= row < @lines.size }
      return false unless rows.each_cons_pair.all? { |a, b| a < b }
      changed = lines.size != @lines.size || lines.each_with_index.any? { |(row, text), i| row != i || @lines[i] != text }
      return false unless changed
      before = current_snapshot
      ids = lines.map { |(row, _)| row ? @line_ids[row] : nil }
      @lines = lines.map(&.[1])
      @line_ids = ids
      @undo << before
      @redo.clear
      last = (lines.size - 1).downto(0).find { |i| lines[i][0].nil? || before_text?(before, lines[i]) } || lines.size - 1
      move_to(Pos.new(last, @lines[last].size))
      true
    end

    # Whether `line`, naming the row it keeps, says other than that row
    # said in `before`.
    private def before_text?(before : Snapshot, line : {Int32?, String}) : Bool
      row = line[0] || return true
      before.lines[row]? != line[1]
    end

    # Line *row* taken out, the lines after it moving up, as **one** undo
    # entry (burl plan 1009, TABLE-TOTALS: turning a table's last total off
    # removes its totals comment, and one undo puts it back). *rewrite*'s
    # rows, numbered as the buffer stands before the removal, are written
    # first in the same entry: renaming a column whose total then cannot
    # be stored rewrites the header and removes the comment as one
    # gesture. Every line kept keeps its id. All or nothing: refused, with
    # nothing written or pushed, when *row* is out of range, is the
    # buffer's only line (a buffer always has one), or is also a row to
    # rewrite, or a rewrite is refused on `#replace_lines`' terms. The
    # caret lands at the start of the line that took its place, or at the
    # end of the line above when it was the last.
    def remove_line(row : Int32, rewrite : Array({Int32, String}) = [] of {Int32, String}) : Bool
      return false unless 0 <= row < @lines.size && @lines.size > 1
      return false unless rewrite.all? { |(r, text)| 0 <= r < @lines.size && r != row && !text.includes?('\n') }
      before = current_snapshot
      rewrite.each { |(r, text)| write_line(r, text) }
      delete_line(row)
      @undo << before
      @redo.clear
      move_to(row < @lines.size ? Pos.new(row, 0) : Pos.new(row - 1, @lines[row - 1].size))
      true
    end

    # Line *from* moved so that it ends at index *to*, the lines between
    # closing up behind it, as **one** undo entry (burl plan 1009: a table
    # row dragged to another place). The line keeps its id, as a line
    # edited in place does, so whatever an owner hangs on that id goes
    # with it. Refused when either index is out of range or they are
    # equal. The caret lands at the end of the moved line.
    def move_line(from : Int32, to : Int32) : Bool
      return false unless 0 <= from < @lines.size && 0 <= to < @lines.size
      return false if from == to
      before = current_snapshot
      text = @lines[from]
      id = @line_ids[from]
      delete_line(from)
      insert_line(to, text, id)
      @undo << before
      @redo.clear
      move_to(Pos.new(to, text.size))
      true
    end

    # *count* lines from *from* moved together so the first of them ends
    # at index *to*, as `#move_line` moves one, and as **one** undo entry
    # (burl plan 1009: a board card dragged within its column takes its
    # subtask lines with it). Every line keeps its id. Refused when the
    # block or its new place runs out of range, or *to* is *from*. The
    # caret lands at the end of the block's first line.
    def move_lines(from : Int32, count : Int32, to : Int32) : Bool
      return false unless count > 0 && 0 <= from && from + count <= @lines.size
      return false unless 0 <= to && to + count <= @lines.size
      return false if from == to
      before = current_snapshot
      block = (from...from + count).map { |i| {@lines[i], @line_ids[i]} }
      count.times { delete_line(from) }
      block.each_with_index { |(text, id), i| insert_line(to + i, text, id) }
      @undo << before
      @redo.clear
      move_to(Pos.new(to, block.first[0].size))
      true
    end

    # *rows* rewritten in place, then `#move_lines`' block move, as **one**
    # undo entry (burl plan 1009, Paul on review 1098 item 1: a card
    # dropped in another column "under the pointer; the pair is written
    # and the card's lines move there"). Rows are numbered as the buffer
    # stands before the move. Every line keeps its id. All or nothing:
    # refused, with nothing written or pushed, when a row or the block is
    # refused on `#replace_lines`' or `#move_lines`' terms. *to* equal to
    # *from* is allowed and moves nothing, so a drop that lands where the
    # line already is still writes its rows. The caret lands at the end
    # of the block's first line.
    def rewrite_and_move_lines(rows : Array({Int32, String}), from : Int32, count : Int32, to : Int32) : Bool
      return false unless rows.all? { |(row, text)| 0 <= row < @lines.size && !text.includes?('\n') }
      return false unless count > 0 && 0 <= from && from + count <= @lines.size
      return false unless 0 <= to && to + count <= @lines.size
      changing = rows.reject { |(row, text)| @lines[row] == text }
      return false if changing.empty? && from == to
      before = current_snapshot
      changing.each { |(row, text)| write_line(row, text) }
      unless from == to
        block = (from...from + count).map { |i| {@lines[i], @line_ids[i]} }
        count.times { delete_line(from) }
        block.each_with_index { |(text, id), i| insert_line(to + i, text, id) }
      end
      @undo << before
      @redo.clear
      move_to(Pos.new(to, @lines[to].size))
      true
    end

    # `#move_lines`' block move, then *text* written as a new line at
    # *to*, just above the moved block, as **one** undo entry (burl plan
    # 1009, REVIEW 1100 item 4: a card dropped on a headings board's "+"
    # target moves its lines under the new lane's heading). Every moved
    # line keeps its id; the new line has none. *to* equal to *from* is
    # allowed and moves nothing. Refused, with nothing written or pushed,
    # on `#move_lines`' terms or when *text* holds a newline. The caret
    # lands at the end of the block's first line.
    def move_lines_and_insert(from : Int32, count : Int32, to : Int32, text : String) : Bool
      return false unless count > 0 && 0 <= from && from + count <= @lines.size
      return false unless 0 <= to && to + count <= @lines.size
      return false if text.includes?('\n')
      before = current_snapshot
      unless from == to
        block = (from...from + count).map { |i| {@lines[i], @line_ids[i]} }
        count.times { delete_line(from) }
        block.each_with_index { |(line, id), i| insert_line(to + i, line, id) }
      end
      insert_line(to, text)
      @undo << before
      @redo.clear
      move_to(Pos.new(to + 1, @lines[to + 1].size))
      true
    end

    # ------------------------------------------------ line indentation
    #
    # Tab and Shift+Tab over a selection (burl #187). These are the one
    # family of edits in this class that is **per line rather than per
    # cursor**, which is why they are written out here instead of going
    # through `#edit_all`.
    #
    # `#edit_all`'s whole model is "one edit at each cursor, bottom-up,
    # with `EditSpan` moving the cursors already placed". An indent has
    # no such correspondence: two cursors on the same line produce *one*
    # insertion, a cursor's edit happens at column 0 rather than where
    # it is standing, and neither cursor is supposed to end up at the
    # edit point -- both are supposed to stay on the text they were on.
    # Reusing that machinery would mean describing a line edit as a
    # cursor edit and then undoing its cursor arithmetic afterwards.
    #
    # Both push **one** undo snapshot for the whole sweep, which is the
    # property the ticket names first: indenting forty lines and pressing
    # Ctrl+Z forty times is the failure everyone ships once. Both return
    # the rows they changed and by how many characters, ascending -- an
    # owner holding character-offset metadata over this text (burl's
    # `rich_spans` are exactly that) cannot recover the per-line shape
    # from a before/after string compare, because a multi-line indent
    # reads to a single-region diff as one enormous replacement that
    # swallows every span inside it.

    # Inserts `indent` at the start of every line any cursor touches.
    #
    # "Touches" is the selection's row span, with the convention
    # `App#reflow_body!` already uses for the same question: a selection
    # ending at column 0 does not include that last row, because the
    # user dragged *up to* the line and not *into* it. A cursor with no
    # selection contributes its own row -- so this is also a
    # well-defined answer for a bare caret, and the caller decides
    # whether a bare caret means this or means `#insert_text`.
    #
    # **An empty line is skipped**, which is the one line this does not
    # simply prepend to. Indenting it would write trailing whitespace
    # onto a line nobody typed on -- a selection over three paragraphs
    # would come back with a run of spaces on every blank line between
    # them, invisible on screen and permanent in the file. It costs the
    # round trip nothing, because an empty line has only column 0 and
    # nothing to take back. A *bare caret* on an empty line is a
    # different gesture and does not come through here at all: that is
    # "start this line indented", and burl answers it with an ordinary
    # `#insert_text`.
    #
    # A whitespace-only line is **not** empty and is indented like any
    # other -- there is something on it, even if it does not show.
    #
    # So the result can be empty (a selection of nothing but blank
    # lines), and when it is, nothing happens at all: no undo entry, and
    # the caller can tell.
    def indent_lines(indent : String) : Array({Int32, Int32})
      changed = [] of {Int32, Int32}
      return changed if indent.empty?
      before = current_snapshot
      touched_rows.each do |row|
        next if @lines[row].empty?
        write_line(row, indent + @lines[row])
        changed << {row, indent.size}
      end
      return changed if changed.empty?
      @undo << before
      @redo.clear
      apply_row_shifts(changed)
      @last_action = nil
      changed
    end

    # Removes up to `width` characters of leading whitespace from every
    # line any cursor touches, and reports what it took, negative.
    #
    # Three decisions, all of them cases the ticket asks about by name:
    #
    #   * **A line with less than a full indent loses what it has.**
    #     Refusing would make Shift+Tab depend on arithmetic the user
    #     cannot see, and would leave a selection that Tab had indented
    #     unable to get back if any line in it started ragged.
    #   * **A line with no leading whitespace is a no-op**, not an
    #     error and not a reason to abandon the other lines. If *no*
    #     line changes, nothing at all happens: no undo entry, no cursor
    #     movement, and the caller can tell from the empty result.
    #   * **A leading tab character counts as one whole indent.** This
    #     class does not put tabs in a buffer -- burl's Tab key inserts
    #     spaces -- but a paste or an imported file can, and a Shift+Tab
    #     that visibly did nothing to a `\t`-indented line would be the
    #     worse answer. It is taken alone rather than counted toward
    #     `width` alongside spaces, because a tab's width is exactly the
    #     thing this class has no opinion about.
    def outdent_lines(width : Int32) : Array({Int32, Int32})
      changed = [] of {Int32, Int32}
      return changed if width <= 0
      before = current_snapshot
      touched_rows.each do |row|
        line = @lines[row]
        n = 0
        while n < width && n < line.size && line[n] == ' '
          n += 1
        end
        n = 1 if n.zero? && line.starts_with?('\t')
        next if n.zero?
        write_line(row, line[n..])
        changed << {row, -n}
      end
      return changed if changed.empty?
      @undo << before
      @redo.clear
      apply_row_shifts(changed)
      @last_action = nil
      changed
    end

    # Every row at least one cursor is standing on or has selected,
    # ascending and without repeats -- two cursors on one line indent it
    # once, which is the difference between this and `#edit_all`.
    private def touched_rows : Array(Int32)
      rows = Set(Int32).new
      @cursors.each do |c|
        if range = range_of(c)
          from, to = range
          last = to.row
          last -= 1 if to.col.zero? && last > from.row
          (from.row..last).each { |r| rows << r }
        else
          rows << c.cursor.row
        end
      end
      rows.to_a.sort!
    end

    # Moves every cursor and anchor sideways by what its own line
    # gained or lost, so the selection comes out over the same text it
    # went in over.
    #
    # **Column 0 stays column 0**, and that is the one special case.
    # Dragging from the start of a line is how a person selects whole
    # lines, and shifting that end along with the text would leave the
    # fresh indent sitting outside the highlight -- so the second Tab
    # would indent a selection that visibly no longer covers the first
    # Tab's work. It costs nothing in reversibility: an end at column 0
    # is at column 0 again after the matching outdent either way.
    private def apply_row_shifts(changed : Array({Int32, Int32})) : Nil
      deltas = changed.to_h
      @cursors = @cursors.map do |c|
        CursorState.new(
          shift_col(c.cursor, deltas),
          c.anchor.try { |a| shift_col(a, deltas) },
          c.desired_col)
      end
      dedupe_cursors
    end

    private def shift_col(pos : Pos, deltas : Hash(Int32, Int32)) : Pos
      delta = deltas[pos.row]?
      return pos if delta.nil? || pos.col.zero?
      Pos.new(pos.row, (pos.col + delta).clamp(0, @lines[pos.row].size))
    end

    # Removes the active cursor's selected text, if it has any, and
    # reports the region it removed. The shared first step of every
    # insert as well as of the deletes: typing over a selection is a
    # delete followed by an insert, and both halves have to land in the
    # same `EditSpan` for `#shift_pos` to move the other cursors right.
    #
    # For identity a multi-line selection delete is a **join**: the one
    # surviving line is `from.row`'s head with `to.row`'s tail stuck on,
    # and it keeps the id `#joined_id` gives it, the same rule
    # Backspace-at-column-0 follows. Every other line the selection
    # swallowed loses its own. So cutting whole lines from column 0 to
    # column 0 leaves the line below them its own id; it used to take the
    # first cut line's.
    private def take_selection_at_active : EditSpan?
      range = range_of(active)
      return nil unless range
      from, to = range
      id = joined_id(from, to) if to.row > from.row
      prefix = @lines[from.row][0, from.col]
      suffix = @lines[to.row][to.col..]
      write_line(from.row, prefix + suffix)
      if to.row > from.row
        delete_lines((from.row + 1)..(to.row))
        @line_ids[from.row] = id
      end
      @cursors[@active] = CursorState.new(from, nil)
      EditSpan.new(from, to)
    end

    # The id the line left by joining `from` to `to` keeps: the id of the
    # line its text comes from. The lower line's when the upper line
    # leaves nothing (`from.col` is 0) and the lower line leaves some
    # (`to.col` short of its end); the upper line's otherwise, which is
    # also the answer when neither leaves any text. Select-all then paste
    # takes every character there is, and the first line keeps its id
    # through it, as it always has (TAKEBOTH's line is found by it). Read
    # before the join, from the lines as they are.
    private def joined_id(from : Pos, to : Pos) : String?
      return @line_ids[to.row] if from.col == 0 && to.col < @lines[to.row].size
      @line_ids[from.row]
    end

    private def insert_char_at_active(ch : Char) : EditSpan?
      span = take_selection_at_active
      p = active.cursor
      span ||= EditSpan.new(p, p)
      line = @lines[p.row]
      write_line(p.row, line[0, p.col] + ch + line[p.col..])
      @cursors[@active] = CursorState.new(Pos.new(p.row, p.col + 1), nil)
      span
    end

    # Enter, the **split**, and the decision the whole identity scheme
    # turns on: the **upper** half keeps the line's id, the lower half
    # gets `nil`.
    #
    # The argument is the common keystroke. Enter is pressed at the end
    # of a line far more often than anywhere else -- "this block is
    # finished, start the next one" -- and there the upper half is the
    # entire original text while the lower half is empty. Giving the id
    # to the lower half would move an established block's identity onto
    # a brand-new empty line and mint a fresh one for text that never
    # changed a character; to anything downstream comparing two versions
    # that reads as the block having been deleted and a different one
    # created, which is exactly the false churn ids exist to prevent.
    #
    # Enter at column 0 is the mirror case, and there the id moves down
    # with the text: the upper half is a new empty line and gets `nil`.
    # This was once argued the other way, as "the text above the caret
    # did not move", and specced as an accepted cost. Paul ruled it
    # (plan 185, REMARKFOLLOW, 2026-12-08): a remark hangs on the id, and
    # "the line should be the same anchor and just move". So the rule is
    # "the id goes with the line's text", which is the upper half at
    # every column but 0. An empty line has no text to follow, so Enter
    # on one keeps the id where it was. Backspace at the start of a moved
    # line joins an empty upper line to it, and `#joined_id` hands the id
    # back to that text, so Enter then Backspace still mints nothing.
    private def insert_newline_at_active : EditSpan?
      span = take_selection_at_active
      p = active.cursor
      span ||= EditSpan.new(p, p)
      line = @lines[p.row]
      write_line(p.row, line[0, p.col])
      insert_line(p.row + 1, line[p.col..])
      move_id_down(p.row, p.row + 1) if p.col == 0 && !line.empty?
      @cursors[@active] = CursorState.new(Pos.new(p.row + 1, 0), nil)
      span
    end

    # Row `from`'s id to row `to`, leaving `from` with none: the text that
    # owned it moved down (Enter, or a multi-line paste, at column 0).
    private def move_id_down(from : Int32, to : Int32) : Nil
      @line_ids[to] = @line_ids[from]
      @line_ids[from] = nil
    end

    private def insert_text_at_active(str : String) : EditSpan?
      span = take_selection_at_active
      p = active.cursor
      span ||= EditSpan.new(p, p)
      parts = str.split('\n')
      line = @lines[p.row]
      before = line[0, p.col]
      after = line[p.col..]
      if parts.size == 1
        # No structural change at all: one line's text is replaced, so
        # pasting a word into the middle of a block leaves it the same
        # block.
        write_line(p.row, before + parts[0] + after)
        landed = Pos.new(p.row, before.size + parts[0].size)
      else
        # A multi-line paste is a split with lines dropped into the gap,
        # and follows the split rule: `p.row` keeps its id, every line
        # this creates -- including the last, which carries the original
        # line's tail -- is new and starts with none. At column 0 the
        # whole original line is that tail, so its id goes down with it,
        # as Enter's does (`#insert_newline_at_active`).
        write_line(p.row, before + parts.first)
        middle = parts[1...-1]
        # `Array#insert` takes one object at a time (no variadic
        # form) -- insert each middle line in order, one index
        # further along each time.
        middle.each_with_index { |m, i| insert_line(p.row + 1 + i, m) }
        last_row = p.row + parts.size - 1
        insert_line(last_row, parts.last + after)
        move_id_down(p.row, last_row) if p.col == 0 && !after.empty?
        landed = Pos.new(last_row, parts.last.size)
      end
      @cursors[@active] = CursorState.new(landed, nil)
      span
    end

    # Backspace, and at column 0 the **join** -- where the second
    # identity decision lives: the line whose text survives keeps its id
    # (`#joined_id`). That is the **upper** line (`p.row - 1`) whenever it
    # has any text, and the lower one when the upper line is empty, which
    # is Backspace removing an empty line.
    #
    # This is the split rule read backwards, and that is the point.
    # Enter in mid-line leaves the id above and `nil` below; Backspace
    # keeps the id above and discards what is below. Enter at column 0
    # leaves `nil` above and the id below; Backspace finds the upper line
    # empty and keeps the id below. So Enter-then-Backspace is an exact
    # identity on ids as well as on text at every column -- the single
    # most common thing a user does by accident, and the one place a
    # wrong rule would quietly destroy an id per typo.
    #
    # When both lines have text and the lower one *did* have an id, it is
    # genuinely lost, and no rule avoids that: two lines becoming one
    # means one of two ids has to go. Which one is then decided by where
    # the text came from -- the merged line starts with the upper line's
    # characters, at the same position, and the caret lands mid-line at
    # the seam rather than at the start of anything new.
    private def delete_backward_at_active : EditSpan?
      return take_selection_at_active if range_of(active)
      p = active.cursor
      return nil if p.row == 0 && p.col == 0
      if p.col > 0
        from = Pos.new(p.row, p.col - 1)
        line = @lines[p.row]
        write_line(p.row, line[0, p.col - 1] + line[p.col..])
      else
        prev_len = @lines[p.row - 1].size
        from = Pos.new(p.row - 1, prev_len)
        id = joined_id(from, p)
        write_line(p.row - 1, @lines[p.row - 1] + @lines[p.row])
        delete_line(p.row)
        @line_ids[p.row - 1] = id
      end
      @cursors[@active] = CursorState.new(from, nil)
      EditSpan.new(from, p)
    end

    private def delete_forward_at_active : EditSpan?
      return take_selection_at_active if range_of(active)
      p = active.cursor
      line = @lines[p.row]
      return nil if p.row == @lines.size - 1 && p.col == line.size
      if p.col < line.size
        to = Pos.new(p.row, p.col + 1)
        write_line(p.row, line[0, p.col] + line[p.col + 1..])
      else
        # The same join as Backspace-at-column-0, reached by a different
        # key, and it keeps the same id for the same reason: the rule is
        # about which line survives, not about which key was pressed.
        to = Pos.new(p.row + 1, 0)
        id = joined_id(p, to)
        write_line(p.row, line + @lines[p.row + 1])
        delete_line(p.row + 1)
        @line_ids[p.row] = id
      end
      @cursors[@active] = CursorState.new(p, nil)
      EditSpan.new(p, to)
    end

    # ------------------------------------------------- clipboard/undo

    # `Clipboard` is the process-wide seam -- the real OS clipboard
    # when the host application has provided one (burl does, in
    # `ui/src/burl_ui/clipboard.cr`), an in-process buffer otherwise,
    # which is what keeps the logic below testable with no display.
    # Deliberately not a field on this class: see `clipboard.cr`.
    #
    # Copying nothing is a no-op rather than a write of `""`. With a
    # real clipboard the difference is destructive and cross-
    # application: Ctrl-C with no selection would silently discard
    # whatever the user had copied from another window, which is never
    # what the keystroke meant.
    def copy : Nil
      text = selected_text
      return if text.empty?
      Clipboard.write(text)
      # A copy leaves every line where it was, so nothing it took travels.
      @cut_lines = nil
    end

    # A cut also remembers the ids of the whole lines it took, so that
    # pasting the same text back moves those lines, ids and all
    # (REMARKFOLLOW). Only the primary cursor's: with several cursors
    # there is no one place the lines went, and `#paste` carries nothing.
    def cut : Nil
      text = selected_text
      return if text.empty?
      Clipboard.write(text)
      @cut_lines = @cursors.size == 1 ? cut_lines(text) : nil
      delete_selection
    end

    # Pastes the clipboard, and if it is the text this editor last cut,
    # gives each pasted row that is exactly one of the cut's whole lines
    # that line's id -- unless the id is already in the buffer again (an
    # undone cut, an earlier paste of the same cut), so an id is never on
    # two lines. A row that is only part of a pasted line, joined to text
    # that was already there, keeps the split rule's id.
    def paste : Nil
      text = Clipboard.read
      cut = @cut_lines
      start = selection_range.try(&.[0]) || cursor
      insert_text(text)
      return unless cut && cut.text == text && @cursors.size == 1
      text.split('\n').each_with_index do |part, j|
        id = cut.ids[j]? || next
        row = start.row + j
        next unless @lines[row]? == part
        next if @line_ids.includes?(id)
        @line_ids[row] = id
      end
    end

    # Takes over `other`'s last cut, for an owner that rebuilt the editor
    # on the same text between a cut and its paste (burl does, when an
    # outside write reloads the note). Never across two different texts:
    # the ids name lines of `other`'s buffer.
    def adopt_cut(other : TextEditor) : Nil
      @cut_lines = other.last_cut
    end

    protected def last_cut : CutLines?
      @cut_lines
    end

    # For each line of `text`, the primary selection's, the id of the
    # buffer line it is the whole of, or `nil` where it is only part of
    # one: the first line unless the selection starts at column 0, the
    # last unless it ends at its line's end.
    private def cut_lines(text : String) : CutLines?
      range = selection_range || return nil
      from, to = range
      ids = text.split('\n').map_with_index do |_, j|
        row = from.row + j
        whole = (j > 0 || from.col == 0) && (row < to.row || to.col == @lines[row].size)
        whole ? @line_ids[row] : nil
      end
      CutLines.new(text, ids)
    end

    def can_undo? : Bool
      !@undo.empty?
    end

    def can_redo? : Bool
      !@redo.empty?
    end

    def undo : Nil
      snap = @undo.pop?
      return unless snap
      @redo << current_snapshot
      restore(snap)
    end

    def redo : Nil
      snap = @redo.pop?
      return unless snap
      @undo << current_snapshot
      restore(snap)
    end

    private def current_snapshot : Snapshot
      Snapshot.new(@lines.dup, @line_ids.dup, @cursors.dup)
    end

    private def restore(snap : Snapshot) : Nil
      @lines = snap.lines.dup
      @line_ids = snap.line_ids.dup
      @cursors = snap.cursors.dup
      @active = 0
      @last_action = nil
    end

    private def slice(from : Pos, to : Pos) : String
      return @lines[from.row][from.col, to.col - from.col] if from.row == to.row
      parts = [] of String
      parts << @lines[from.row][from.col..]
      ((from.row + 1)...to.row).each { |r| parts << @lines[r] }
      parts << @lines[to.row][0, to.col]
      parts.join('\n')
    end
  end
end
