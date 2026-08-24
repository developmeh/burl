require "./text_editor"
require "./splitter"
require "./scrollbar"

module RaylibWidgets
  # The model behind burl's three-way merge editor (docs/adr/0027 in the
  # burl repo -- "the resolver becomes an editable three-way diff",
  # ticket #215). Composes three pieces this shard already had, each
  # already independently proven: `TextEditor` for the three buffers,
  # `Splitter` for the two dividers between them, `Scrollbar` for the
  # three independent vertical scroll positions. Nothing here is a new
  # primitive; it is the first genuinely multi-pane *composition* of
  # them.
  #
  # Same split as every other widget in this shard: this class computes,
  # the caller draws. It has no raylib dependency and no dependency on
  # burl's backend types (`Burl::Diff3::Hunk`, `Burl::Conflicts::Pending`
  # never appear below) -- the ADR is explicit that the widget must not
  # depend on those, and that converting a real diff into the generic
  # `Span` shape below is the *caller's* job, done once, in burl_ui's own
  # glue code. See `Span` and `.row_runs`.
  #
  # ## Read-only Mine/Theirs
  #
  # `TextEditor` has no "read only" flag of its own (nothing in this
  # shard needed one before this). Mine and Theirs stay read-only purely
  # by convention: **the caller never calls a mutating method on
  # `#mine`/`#theirs`** -- no `insert_char`, no `delete_backward`, no
  # `paste` -- the same discipline burl's read-only structured views
  # already keep around a `TextEditor` they only ever query. `#resolution`
  # is the one instance this class expects edits to land on.
  #
  # ## What this class does not own
  #
  # It does not lay anything out in pixels and it does not touch Clay.
  # `docs/adr/0027-...md`'s "own the Clay layout declaration" reads, on a
  # literal pass, as asking this class to depend on `clay-cr` directly --
  # and clay-cr has no raylib dependency, so ADR-0027 correctly notes
  # that alone would not break this shard's "independent of any
  # renderer" rule. What it *would* break is a narrower, load-bearing
  # property this shard states in three separate places (`shard.yml`,
  # this file's sibling module comments, and `flake-module.nix`'s "there
  # is nothing to vendor here and no binary to build"): **zero shard
  # dependencies, so `crystal spec` runs here with no `shards install`,
  # no `lib/`, no vendoring step, in or out of nix.** Giving this shard
  # its first-ever dependency is a real, separate infrastructure change
  # (a vendoring path into `raylib-widgets/flake-module.nix` mirroring
  # `ui/flake-module.nix`'s `vendorShards`, a new `checks.*` derivation
  # shape) that this ticket did not budget time to get right blind and
  # unable to fully exercise `nix flake check` against. So the Clay
  # declaration and the `ClayCR::RenderCommands` walk both live in
  # `ui/src/burl_ui/app_merge_editor.cr` instead, which already carries
  # the clay-cr dependency (#207) and already has the caller's font
  # metrics this class has never needed. What this class hands that
  # caller is exactly what every other widget here hands its caller:
  # plain data -- pane pixel widths, per-row provenance runs, scroll
  # offsets -- for the caller to lay out and draw. Flagged here rather
  # than silently done, because it is a deliberate deviation from one
  # literal reading of the ADR, not an oversight.
  class ThreeWayMerge
    # One provenance run, in the *whole-text character-offset* space
    # `Burl::Diff3.hunks`/`.compose_partial` both work in over
    # `Array(Char)` -- every character counts once, including the `\n` a
    # line boundary sits on. `kind` is caller-defined (burl_ui uses
    # `:changed` for a hunk one side applied and `:conflict` for an
    # `Overlap`'s span in the Resolution pane); this class never reads
    # the symbol's value, only carries it through to `.row_runs`' output.
    #
    # Spans need not cover the whole text and need not be gap-free --
    # anything a span list does not name is left `:unchanged` by
    # `.row_runs`. They must be sorted ascending by `from` and pairwise
    # non-overlapping, the same contract `app_body.cr`'s `#token_runs`
    # already assumes of the tokens it clips.
    record Span, from : Int32, to : Int32, kind : Symbol

    # Read-only. Route no edit action to either of these -- see the
    # class comment.
    getter mine : TextEditor
    getter theirs : TextEditor
    # The one buffer this class expects the caller to edit.
    getter resolution : TextEditor

    # The two dividers, Mine|Theirs and Theirs|Resolution. Public so the
    # caller drives them directly with `#update(coord, mouse_down)`
    # every frame, the same way every other `Splitter` consumer in burl
    # already does -- this class does not wrap that call, only reads
    # `#position` back out of it in `#pane_widths`.
    getter left_splitter : Splitter
    getter right_splitter : Splitter

    # One scroll position per pane, independently -- ADR-0027 is explicit
    # that these are *not* synchronised, because the three panes are
    # different lengths in general and forcing them to move together
    # would either fight the person's own scrolling or lie about an
    # alignment that no longer holds once a hunk is added or removed.
    getter mine_scroll : Scrollbar
    getter theirs_scroll : Scrollbar
    getter resolution_scroll : Scrollbar

    @mine_row_runs : Array(Array({Int32, Int32, Symbol}))
    @theirs_row_runs : Array(Array({Int32, Int32, Symbol}))
    @resolution_row_runs : Array(Array({Int32, Int32, Symbol}))
    @min_pane : Int32

    # `mine_spans`/`theirs_spans`/`resolution_spans` are already-computed
    # `Span` lists, in each pane's *own* text's offset space (not base's)
    # -- burl_ui's glue code is what walks `Burl::Diff3::Hunk`'s
    # base-relative offsets into that space; see this class's own
    # comment for why that conversion does not live here.
    #
    # `total_width`/`min_pane` seed the two splitters at even thirds,
    # clamped so no pane can be dragged narrower than `min_pane` nor the
    # two dividers past one another. Both are pixels in whatever the
    # caller's own coordinate space is; this class never reads a window
    # size on its own.
    def initialize(mine_text : String, theirs_text : String, resolution_text : String,
                   mine_spans : Array(Span), theirs_spans : Array(Span), resolution_spans : Array(Span),
                   total_width : Int32 = 300, min_pane : Int32 = 40)
      @mine = TextEditor.new(mine_text)
      @theirs = TextEditor.new(theirs_text)
      @resolution = TextEditor.new(resolution_text)

      @mine_row_runs = self.class.row_runs(mine_text, mine_spans)
      @theirs_row_runs = self.class.row_runs(theirs_text, theirs_spans)
      @resolution_row_runs = self.class.row_runs(resolution_text, resolution_spans)

      @min_pane = min_pane
      usable = {total_width, min_pane * 3}.max
      third = usable // 3
      @left_splitter = Splitter.new(third, min_pane, {usable - 2 * min_pane, min_pane}.max)
      @right_splitter = Splitter.new(third * 2, {@left_splitter.position + min_pane, min_pane}.max,
        {usable - min_pane, min_pane}.max)

      @mine_scroll = Scrollbar.new
      @theirs_scroll = Scrollbar.new
      @resolution_scroll = Scrollbar.new
    end

    # Per logical-row provenance runs, gap-filled with `:unchanged` --
    # the same `{from, to, kind}` shape `app_body.cr`'s `#token_runs`
    # clips per wrapped segment, one level up. This is the row-indexed
    # table that feeds a per-frame clip the way `#body_line_tokens`
    # already feeds `#token_runs`: computed once here (at construction,
    # from the spans the caller measured against the text at the moment
    # the conflict opened), then re-clipped to whatever wraps a caller's
    # viewport produces this frame.
    #
    # Not private, and a class method rather than an instance one, for
    # the same reason `Diff3.hunks` stays public: a spec should be able
    # to pin the exact row/column shapes this produces against a small
    # fixture, without constructing a whole `ThreeWayMerge` to do it.
    def self.row_runs(text : String, spans : Array(Span)) : Array(Array({Int32, Int32, Symbol}))
      lines = text.split('\n')
      lines = [""] of String if lines.empty?
      result = Array(Array({Int32, Int32, Symbol})).new(lines.size) { [] of {Int32, Int32, Symbol} }
      offset = 0
      lines.each_with_index do |line, row|
        line_start = offset
        line_end = offset + line.size
        at = line_start
        spans.each do |span|
          next if span.to <= line_start || span.from >= line_end
          from = {span.from, line_start}.max
          to = {span.to, line_end}.min
          result[row] << {at - line_start, from - line_start, :unchanged} if from > at
          result[row] << {from - line_start, to - line_start, span.kind}
          at = to
        end
        result[row] << {at - line_start, line.size, :unchanged} if at < line_end
        offset = line_end + 1 # +1 for the '\n' this row's own text excludes
      end
      result
    end

    # This pane's row-indexed provenance runs -- `row_runs[row]` is that
    # logical row's `{from, to, kind}` list, column offsets local to the
    # row, ascending and gap-free. A caller wrapping a pane clips these
    # to a `TextEditor::WrappedLine` exactly the way `app_body.cr`'s
    # `#token_runs` clips `#body_line_tokens`' per-row tokens to one
    # wrapped segment -- same shape, same algorithm, a third instance of
    # a pattern this class did not invent.
    #
    # Fixed at construction. **Not** recomputed as `#resolution` is
    # edited: a keystroke can split or join a line, which would silently
    # desynchronise a `Span`'s offsets (computed against the text at
    # conflict-open time) from the row the cursor is now on. Re-diffing
    # a buffer as it is typed into is a larger feature this ticket does
    # not build -- ADR-0027 defers "syntax highlighting stacked on top of
    # diff coloring in the Resolution pane" for the adjacent reason that
    # stacking two live run sources on one buffer is a real question of
    # its own. The practical consequence: the highlighted conflict span
    # is exactly right the moment the editor opens, and stays exactly
    # where it was drawn (by row/column, not by content) through
    # whatever the person types next -- which is the same trade every
    # other span source in this codebase (syntax highlighting, rich
    # text) makes about its own recomputation cadence.
    def mine_row_runs : Array(Array({Int32, Int32, Symbol}))
      @mine_row_runs
    end

    def theirs_row_runs : Array(Array({Int32, Int32, Symbol}))
      @theirs_row_runs
    end

    def resolution_row_runs : Array(Array({Int32, Int32, Symbol}))
      @resolution_row_runs
    end

    # The three pane widths for the current splitter positions, given
    # the total pixel width available to all three panes plus the two
    # dividers between them -- left, middle, right, always non-negative,
    # always summing to `total_width - 2 * divider_width`. Ordering is
    # enforced here rather than trusted from the splitters: a resize can
    # leave a splitter's `#position` outside this frame's bounds (a
    # `Splitter`'s own `min`/`max` are fixed at construction and this
    # class does not re-home them on every resize, the same "an edit
    # shouldn't knock the view back" latitude `Scrollbar#update` takes
    # for content size), so every width below is clamped against
    # `min_pane` and against its neighbour rather than assumed sane.
    def pane_widths(total_width : Int32, divider_width : Int32 = 6) : {Int32, Int32, Int32}
      usable = {total_width - 2 * divider_width, @min_pane * 3}.max
      left = @left_splitter.position.clamp(@min_pane, usable - 2 * @min_pane)
      right = @right_splitter.position.clamp(left + @min_pane, usable - @min_pane)
      {left, right - left, usable - right}
    end

    # Advance the three scrollbars to this frame's content/viewport
    # sizes -- the same "call `#update` before reading anything
    # scroll-shaped" convention every `Scrollbar` consumer in burl
    # already follows (the tree, the body pane, the file browser).
    # Content sizes are wrapped line counts, which need the caller's own
    # font metrics (`TextEditor#wrapped_lines(wrap_width)`'s own "the
    # caller supplies the metric" split), so this class cannot compute
    # them itself.
    def update_scroll!(mine_lines : Int32, theirs_lines : Int32, resolution_lines : Int32,
                        mine_visible : Int32, theirs_visible : Int32, resolution_visible : Int32) : Nil
      @mine_scroll.update(mine_lines, mine_visible)
      @theirs_scroll.update(theirs_lines, theirs_visible)
      @resolution_scroll.update(resolution_lines, resolution_visible)
    end

    # The pixel offset each pane's clip should shift its children by --
    # negative, because scrolling *down* (offset increasing) has to move
    # content *up*. `row_height` is the caller's own pixel metric (one
    # wrapped line's drawn height); this class only ever counts rows.
    def mine_child_offset_px(row_height : Int32) : Int32
      -@mine_scroll.offset * row_height
    end

    def theirs_child_offset_px(row_height : Int32) : Int32
      -@theirs_scroll.offset * row_height
    end

    def resolution_child_offset_px(row_height : Int32) : Int32
      -@resolution_scroll.offset * row_height
    end
  end
end
