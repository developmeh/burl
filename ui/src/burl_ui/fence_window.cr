require "./inline_images"

module Burl
  module UI
    # Which lines of a fenced code block a fence card shows (plan note
    # 188, frames Q6b-2 and Q6b-3; note 254, frame L11).
    #
    # Raylib-free and split from `app_embed.cr` for `inline_images.cr`'s
    # reason: it is integers in and integers out, the part a spec can hold
    # still. Only the demo fixture's thirteen lines are there for a render
    # scenario to rewrite into a fence, which is too few for a window cut
    # on both sides -- so this is where that case is proven.
    module FenceWindow
      # The rows a card's body may take: the image row budget, as Q6b-2
      # draws it (seven code rows and a `⋯ 7 more lines` row).
      MAX_ROWS = InlineImages::MAX_ROWS

      # The code lines `[from, to)` a card of an `n`-line block shows,
      # given the index of the one it cites. `cited` may lie outside the
      # block -- -1 for the opening fence, `n` for the closing one -- and
      # counts as the end it stands at.
      #
      # Everything, when it fits. Otherwise a window that holds the cited
      # line, and each side that is cut costs one row of the budget for
      # its `⋯ N more lines` (the coordinator's mechanics on Q6b-2,
      # 2026-09-26): from the top while the cited line is in the first
      # `MAX_ROWS - 1`, to the bottom while it is in the last, and
      # otherwise centred with a cut on both sides.
      def self.window(n : Int32, cited : Int32) : {Int32, Int32}
        return {0, n} if n <= MAX_ROWS
        c = cited.clamp(0, n - 1)
        return {0, MAX_ROWS - 1} if c < MAX_ROWS - 1
        return {n - (MAX_ROWS - 1), n} if c >= n - (MAX_ROWS - 1)
        shown = MAX_ROWS - 2
        from = (c - shown // 2).clamp(1, n - shown - 1)
        {from, from + shown}
      end
    end
  end
end
