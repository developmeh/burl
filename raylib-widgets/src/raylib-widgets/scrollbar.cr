module RaylibWidgets
  # Scroll position over `total` items with `visible` shown at once --
  # the widget both `TreeView` (rows) and a wrapped text buffer (visual
  # lines) need, since both are "N items, M visible, an offset" in the
  # same shape. Two ways to move `offset`: `follow`/`ensure_visible`
  # (auto-scroll to keep a selection/cursor on screen -- what every
  # raylib-widgets consumer needs even with no visible scrollbar drawn at
  # all) and `scroll`/`scroll_to`/thumb-drag (a human moving it
  # directly).
  #
  # Those two ways *fight*, and arbitrating that fight is this class's
  # job rather than each caller's -- see `follow`.
  #
  # Track/thumb geometry is expressed in whatever pixel unit the caller's
  # `track_length` is, the same "caller supplies the metric, this class
  # only does the math" split `TextEditor#wrap_width` uses -- this class
  # never asks a renderer for anything.
  class Scrollbar
    getter total : Int32
    getter visible : Int32
    getter offset : Int32

    # Whether the view is still chasing whatever `follow` is handed, or
    # the wheel has taken it somewhere of its own. See `follow`.
    getter? following : Bool = true

    # The last index handed to `follow`, so that a *changed* selection
    # can re-arm following without every caller remembering to.
    @followed : Int32? = nil

    def initialize(@total : Int32 = 0, @visible : Int32 = 0, @offset : Int32 = 0)
      clamp!
    end

    def max_offset : Int32
      {@total - @visible, 0}.max
    end

    # Content size or viewport size changed (a tree gained/lost rows, the
    # window resized) -- re-clamps `offset` rather than resetting it, the
    # same "an edit shouldn't knock the view back to the top" call
    # `TreeView#replace_items` makes about selection.
    def update(total : Int32, visible : Int32) : Nil
      @total = total
      @visible = visible
      clamp!
    end

    # A human moving the view directly -- a mouse wheel, in every
    # consumer today. Relative *because* that is the gesture: it also
    # means "stop chasing the selection", which is what makes a wheel
    # work at all on a list that follows one (see `follow`).
    def scroll(delta : Int32) : Nil
      @following = false
      @offset = (@offset + delta).clamp(0, max_offset)
    end

    # Absolute positioning. Deliberately *not* a break in following: its
    # callers are all "this list is showing something new, start at the
    # top" resets (a re-run search, a newly opened picker, a different
    # note in the body pane), and a reset that also stopped the view
    # chasing the selection would leave the list unable to scroll to it
    # again. A thumb drag, when one exists, is the other kind and wants
    # `scroll`'s treatment rather than this one.
    def scroll_to(offset : Int32) : Nil
      @offset = offset.clamp(0, max_offset)
    end

    # Keep `index` on screen *unless* the wheel has taken the view
    # somewhere -- the per-frame call a scrolling list makes while it
    # draws, and the reason this class knows the word "following" at all.
    #
    # Both halves run in the same frame and in this order: the wheel
    # moves `offset` in a consumer's update pass, then the draw pass asks
    # for the selection to be kept visible. Unconditionally honouring the
    # second undoes the first *before anything is presented*, so the
    # wheel scrolls to the edge of the selected row and stops dead, and
    # no assertion in between ever sees a wrong value. That was ticket
    # #75 (and #71 before it, in the file browser alone); it can only be
    # seen with a real wheel on a real display, since `BURL_UI_SCRIPT`
    # cannot turn one.
    #
    # "The mouse looks, the arrows choose": the wheel drops following
    # (`scroll`), and a *moved* selection picks it straight back up --
    # detected here rather than announced by the caller, so that every
    # way a selection can move (a key, a click, creating a note, undo, a
    # jump from the find panel, a search re-running under it) re-arms
    # without a call site having to remember to. `follow!` covers the
    # case that leaves the index alone: a key that expands a row, or one
    # that runs into the end of the list.
    def follow(index : Int32) : Nil
      follow! if @followed != index
      @followed = index
      ensure_visible(index) if @following
    end

    # Hand the view back to whatever `follow` is chasing.
    def follow! : Nil
      @following = true
    end

    # Say that `index` is the row being followed now, without changing
    # whether the view is following it. `#follow` re-arms on a *moved*
    # selection, and a selection's row number also moves when rows are
    # added or removed above it by someone else (plan 285, BUG TREEJUMP);
    # the caller that knows the row number changed and the person did not
    # move the selection calls this so the view they scrolled to stays put.
    def hold_follow_at(index : Int32) : Nil
      @followed = index
    end

    # Auto-scroll: the minimal offset change that brings `index` inside
    # the visible window, same math every caller here was hand-rolling
    # itself before this class existed. Unconditional -- `follow` is the
    # one that arbitrates against the wheel, and is what a per-frame
    # caller wants.
    def ensure_visible(index : Int32) : Nil
      @offset = index - @visible + 1 if index >= @offset + @visible
      @offset = index if index < @offset
      clamp!
    end

    # Thumb geometry within a track `track_length` units long: `{start,
    # length}`, both in that same unit. A thumb is never smaller than 5%
    # of the track, matching every mainstream scrollbar's minimum-grab-
    # target convention -- below that it becomes unusably fiddly to grab
    # even though the math would happily produce a 1px sliver.
    def thumb(track_length : Int32) : {Int32, Int32}
      return {0, track_length} if @total <= @visible || track_length <= 0
      ratio = @visible.to_f / @total
      length = (track_length * ratio).clamp(track_length * 0.05, track_length.to_f).to_i
      scroll_ratio = max_offset.zero? ? 0.0 : @offset.to_f / max_offset
      start = (scroll_ratio * (track_length - length)).to_i
      {start, length}
    end

    # The offset a thumb drag to `thumb_coord` (within a `track_length`-
    # long track, same coordinate space as `thumb` above) represents --
    # for wiring a mouse-drag directly to `scroll_to`.
    def offset_for_thumb_position(track_length : Int32, thumb_coord : Int32) : Int32
      thumb_len = thumb(track_length)[1]
      usable = track_length - thumb_len
      return 0 if usable <= 0
      ratio = thumb_coord.clamp(0, usable).to_f / usable
      (ratio * max_offset).round.to_i
    end

    private def clamp! : Nil
      @offset = @offset.clamp(0, max_offset)
    end
  end
end
