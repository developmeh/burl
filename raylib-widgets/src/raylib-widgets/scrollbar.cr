module RaylibWidgets
  # Scroll position over `total` items with `visible` shown at once --
  # the widget both `TreeView` (rows) and a wrapped text buffer (visual
  # lines) need, since both are "N items, M visible, an offset" in the
  # same shape. Two ways to move `offset`: `ensure_visible` (auto-scroll
  # to keep a selection/cursor on screen -- what every raylib-widgets
  # consumer needs even with no visible scrollbar drawn at all) and
  # `scroll`/`scroll_to`/thumb-drag (a human moving it directly).
  #
  # Track/thumb geometry is expressed in whatever pixel unit the caller's
  # `track_length` is, the same "caller supplies the metric, this class
  # only does the math" split `TextEditor#wrap_width` uses -- this class
  # never asks a renderer for anything.
  class Scrollbar
    getter total : Int32
    getter visible : Int32
    getter offset : Int32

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

    def scroll(delta : Int32) : Nil
      @offset = (@offset + delta).clamp(0, max_offset)
    end

    def scroll_to(offset : Int32) : Nil
      @offset = offset.clamp(0, max_offset)
    end

    # Auto-scroll: the minimal offset change that brings `index` inside
    # the visible window, same math every caller here was hand-rolling
    # itself before this class existed.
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
