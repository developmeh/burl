# The pane row, laid out by Clay (#211, under epic #206 / ADR-0028).
#
# This file used to be the seam and nothing else: #207 vendored clay-cr,
# built `libclay.a` inside the nix sandbox, and left a load-time call to
# `Clay_MinMemorySize` here whose only job was to make the linker pull the
# archive in -- with a comment saying it should be deleted "when #211 puts
# real Clay calls on burl's frame path". This is that ticket, so the check
# is gone: `#pane_row` runs a real Clay frame on every `#recompute_layout!`,
# and a build that failed to link cannot reach the first frame.
#
# ## What is actually owned here
#
# Four rectangles: the tree pane, the divider strip, the body pane and the
# CONTEXT column. They were computed by hand in *two* places
# (`App#initialize` and `App#recompute_layout!`, five formulas each,
# differing only in whether the first line read `INITIAL_TREE_PANE_WIDTH`
# or `@splitter.position`) and then re-asserted by hand in eight hit-test
# sites across click, right-click and scroll. Nothing tied where a pane was
# drawn to where a click on it was caught, and the comment above
# `App#handle_click`'s first arm records the frame where they drifted: a
# right-click in the CONTEXT column resolved its y into a *tree* row, so
# clicking a backlink selected an unrelated note.
#
# Now there is one declaration, and `App`'s `@tree_pane_width`,
# `@body_pane_x`, `@body_pane_width`, `@context_pane_x` and
# `@context_pane_width` are reads of the boxes Clay put out.
#
# ## Why the CONTEXT column is not simply the fifth sibling in a row
#
# The obvious spelling -- and the one clay-cr's own `examples/burl_pane_row.cr`
# measured, at 24 pane rectangles and 218 tree row bands, 0 differing,
# 0.0px -- is a flat left-to-right row of tree, divider, body(GROW),
# gutter, CONTEXT. It reproduces burl's arithmetic exactly at every window
# size burl is normally at, and it diverges at the small end, which is what
# #212's comment on #211 warned about and what this file had to pick a side
# of.
#
# burl takes the CONTEXT column's fixed width off the *right edge first*
# (`{window_w - CONTEXT_PANE_W, 1}.max`) and gives the body what is left
# between the divider and it, floored at 1px. A flat row packs from the
# left instead, so once the panes no longer fit, burl slides the CONTEXT
# column left over the top of the body while Clay pushes it off the right
# edge. Measured across seventeen window/splitter combinations including
# every degenerate one:
#
#   - flat row, body `GROW(min: 1)`  -- 6 of 68 rectangles differ
#   - flat row, body `GROW` (Clay's own 0 floor) -- 10 of 68 differ
#   - **this shape -- 0 of 68**
#
# So the row is nested: a fixed-width *left group* holding tree, divider,
# body and the body's right-hand gutter, and the CONTEXT column growing
# into whatever the left group did not take. A fixed parent does not
# stretch to fit children that overflow it, which is exactly burl's
# behaviour -- the body's 1px floor stays a floor and stops pushing its
# neighbours around.
#
# That leaves exactly one arithmetic expression in this file, `left`
# below, and it is the sentence burl's own comment already made: the
# CONTEXT column takes its width off the right edge, and everything else
# divides what is left.
#
# ## The 1px floor, kept on purpose and not as superstition
#
# burl clamps three layout values with `{..., 1}.max`; Clay clamps a
# starved GROW element to 0. #211 decided to keep burl's floor, spelled
# here as `ClayCR.grow(min: 1)` on the body pane, so nothing observable
# changes. What the floor protects, checked rather than assumed:
#
#   - **Nothing downstream divides by any of the three.** Every consumer
#     that could re-clamps on its own account:
#     `TextEditor::WrapWidth.pixels` opens with `{width, 1}.max`,
#     `App#wrap_rows` opens with `max_width = {max_width, 1}.max`, and the
#     link picker and the markdown indent both `.max` their own minimum.
#     The wrap division the floor is folklore-attributed to was
#     `@body_pane_width // 10` at `2f5da7e` and `@body_pane_width /
#     avg_char_px` after it -- the pane width was the *numerator* both
#     times, and #209 removed the division entirely.
#   - **What it really protects is the sign, not the zero.** The raw
#     expression `context_pane_x - DIVIDER_GAP - body_pane_x` goes
#     *negative* below `tree_pane_width + 210`, and a negative width
#     reaches `Raylib.begin_scissor_mode` in `app_draw.cr` -- `glScissor`
#     answers a negative width with `GL_INVALID_VALUE`. Clay's 0 would
#     have protected that just as well.
#   - **So 1-versus-0 is observable in exactly one place**:
#     `App#in_body_pane?`'s upper bound. At a width of 1 the body pane can
#     still be clicked, on one pixel column; at 0 it cannot be clicked at
#     all. Neither is drawable and burl has been the 1 since `2f5da7e`, so
#     the 1 stays -- but as a decision, not as a load-bearing invariant.
#
# One of the three clamps is unreachable, and worth saying so rather than
# leaving the next reader to work it out: `{window_w - CONTEXT_PANE_W, 1}.max`
# only bites below a 171px window, and `ui.cr` calls
# `Raylib.set_window_min_size(500, 300)`.
#
# ## Clay's own constraints, and where this file meets them
#
#   - **The context is initialised once, not per frame.** Clay's arena is
#     6 MB of manually-freed memory and `Clay_Initialize` is not a cheap
#     per-frame call. `#clay_context` builds one on first use and
#     `#resize`s it after that, which is what Clay's own docs say a window
#     resize costs.
#   - **Nothing here lays out text**, so no measure function is installed
#     and Clay's "never copies text" rule has nothing to catch. Every
#     element id below is a string *literal*, which Crystal allocates
#     statically -- so the `char *` Clay keeps until `Clay_EndLayout`
#     cannot be collected out from under it.
#   - **The open/close is never hand-rolled.** v0.14 runs no balance
#     check, so an element left open is a silently wrong frame or a
#     segfault inside `Clay__SizeContainersAlongAxis`; `ClayCR.element`'s
#     `ensure` is the only thing standing between this file and that, and
#     it only works because there is no public `open`/`close` to reach for.
#   - **Errors are cleared every frame.** `Context#errors` accumulates
#     until told otherwise, so a long session would otherwise grow an
#     array nobody reads.
require "clay-cr"

module Burl
  module UI
    module Layout
      # The Clay release this build links, as clay-cr reports it.
      #
      # A constant read off the shard rather than a string written here:
      # clay-cr pins Clay to a tag on purpose (its `main` exports
      # functions v0.14 does not), and burl restating the number would be
      # a second copy of a fact only one of them can check.
      CLAY_VERSION = ClayCR::CLAY_VERSION

      # Bytes Clay wants for its single arena at this build's settings.
      #
      # `Clay_MinMemorySize` is a function of how Clay was *compiled* --
      # its element and measured-word caps -- not of anything burl
      # chooses, which is why it is asked rather than assumed. 6133248 on
      # x86_64-linux at Clay's defaults.
      ARENA_BYTES = ClayCR::Arena.min_capacity

      # :ditto:
      def self.arena_bytes : UInt32
        ARENA_BYTES
      end

      # :ditto:
      def self.clay_version : String
        CLAY_VERSION
      end

      # A rectangle Clay placed, in burl's own integer pixels.
      #
      # `Int32` rather than the `Float32` Clay answers in, because every
      # consumer -- the scissor rectangle, the caret arithmetic, the
      # manifest, the hit tests -- is integer, and rounding once here is
      # one decision instead of a dozen. It is a rounding of exact
      # integers today (`clay_layout_spec.cr` asserts that against burl's
      # former arithmetic across seventeen window/splitter combinations),
      # so `#round` is a guard against a future Clay that stops being
      # exact, not a correction of one that is.
      struct Rect
        getter x : Int32
        getter y : Int32
        getter w : Int32
        getter h : Int32

        def initialize(@x : Int32, @y : Int32, @w : Int32, @h : Int32)
        end

        def self.zero : Rect
          new(0, 0, 0, 0)
        end

        def right : Int32
          @x + @w
        end

        def bottom : Int32
          @y + @h
        end

        # Half-open on both axes, which is the convention every hit test
        # this replaced already used (`px >= x`, `px < x + w`): two panes
        # that share an edge must not both claim the pixel on it.
        def contains_x?(px : Int32) : Bool
          px >= @x && px < right
        end

        def contains_y?(py : Int32) : Bool
          py >= @y && py < bottom
        end

        def contains?(px : Int32, py : Int32) : Bool
          contains_x?(px) && contains_y?(py)
        end
      end

      # The four rectangles one frame's layout produced.
      struct Panes
        getter tree : Rect
        getter divider : Rect
        getter body : Rect
        getter context : Rect

        def initialize(@tree : Rect, @divider : Rect, @body : Rect, @context : Rect)
        end

        # What `App` holds before its first `#pane_row`, which is a window
        # of no size rather than a lie about one -- every rectangle
        # answers `false` to every `#contains?`.
        def self.zero : Panes
          new(Rect.zero, Rect.zero, Rect.zero, Rect.zero)
        end
      end

      # Element ids. Strings, hashed by Clay and kept until
      # `Clay_EndLayout`; literals, so the pointer Clay keeps is static.
      ROOT_ID    = "Content"
      LEFT_ID    = "Left"
      TREE_ID    = "TreePane"
      DIVIDER_ID = "Divider"
      BODY_ID    = "BodyPane"
      GUTTER_ID  = "Gutter"
      CONTEXT_ID = "ContextPane"

      # Clay emits no rectangle command for an element whose background is
      # transparent (`Clay__ConfigureOpenElementPtr`, ext/clay.h:2041), and
      # a command is the only way to read a bounding box back -- clay-cr
      # binds no `Clay_GetElementData`. So the four panes carry a colour
      # that exists purely to make them legible to `#rect_of`.
      #
      # It is never drawn. burl renders its own frame with raylib and
      # throws Clay's command list away; this layout pass is arithmetic
      # that happens to be spelled as a frame. `Gutter` and `Left` have no
      # background for the same reason inverted -- nothing asks them where
      # they are, so they cost no command.
      PROBE_COLOR = ClayCR.color(255, 255, 255)

      @@context : ClayCR::Context? = nil

      # Clay's context, made once and resized thereafter.
      #
      # `Clay_Initialize` allocates and takes over a ~6 MB arena; doing
      # that per frame would be a megabyte of churn to answer a question
      # about four boxes. `#resize` is the call Clay documents for a
      # window resize and is what makes this safe to hold across frames.
      private def self.clay_context(width : Int32, height : Int32) : ClayCR::Context
        existing = @@context
        if existing.nil? || existing.freed? || !existing.current?
          created = ClayCR::Context.new(width, height)
          @@context = created
          return created
        end
        existing.resize(width, height) unless existing.width == width.to_f32 && existing.height == height.to_f32
        existing
      end

      # The width the CONTEXT column may actually take in a window this
      # wide (#451).
      #
      # `requested` is what the person dragged the column to and what
      # `Settings` has on disk; the return is what this frame draws.
      # They differ only when the window cannot afford the request, and
      # the stored value is deliberately left alone when they do -- so
      # squeezing burl and widening it again gives back the column the
      # person chose rather than the one their smallest window allowed.
      #
      # ## Where the ceiling comes from
      #
      # `#pane_row` below lays the left group out as
      # `TREE -> DIVIDER(gap) -> BODY(grow) -> GUTTER(gap)`, so the
      # editor gets what is left of `window_w - context_w` after the
      # tree and **two** gaps. The gutter being a second `DIVIDER_GAP`
      # is the term that is easy to miss -- it was missed three times
      # while this ticket was scoped, producing a `body_min` of 128 and
      # an imaginary 2px divider. `clay_layout_spec.cr` transcribes the
      # pre-#211 hand arithmetic and says the same thing independently:
      # `body_pane_width = context_pane_x - DIVIDER_GAP - body_pane_x`.
      #
      # At burl's narrowest window -- 500 wide, tree at its own 200
      # minimum -- a 170px column therefore leaves the editor exactly
      # `500 - 170 - 200 - 40 = 90`. That is where a caller's `body_min`
      # comes from, and it is a floor rather than a judgement:
      # **this layout has never had a body minimum at all**, only Clay's
      # `grow(min: 1)`, and whether 90px is a *usable* editor is a
      # separate question nobody has answered. What the number
      # guarantees is narrower and is enough: widening the column can
      # never take the editor below what the narrowest supported window
      # already gave it.
      #
      # The floor beats the ceiling where they cross, which is what
      # holds the column at `column_min` in a window too narrow to
      # satisfy both instead of collapsing it toward nothing.
      def self.context_pane_width(window_w : Int32, requested : Int32,
                                  tree_min : Int32, divider_gap : Int32,
                                  body_min : Int32, column_min : Int32) : Int32
        ceiling = window_w - tree_min - 2 * divider_gap - body_min
        requested.clamp(column_min, {ceiling, column_min}.max)
      end

      # The width the tree pane may actually take beside a CONTEXT column
      # `context_w` wide.
      #
      # `requested` is where the person dragged the divider; the return
      # is what this frame draws. The tree stops where the editor still
      # has `body_min` and both its gaps before the column, so neither
      # the tree nor the editor is drawn under CONTEXT. Without it,
      # `#pane_row`'s left group overflows: at 500x300 with the divider
      # at its 380 default, the tree ran under the column from x 329 and
      # the editor was 1px wide at x 400, behind it, so no note text
      # showed at all (Paul, note 919; plan 285, TREEOVERFLOW).
      #
      # Pass the column's *effective* width, from `.context_pane_width`.
      # That clamp assumes the tree at its minimum, so in a window
      # `MIN_WINDOW_WIDTH` or wider this ceiling is never below the
      # tree's own minimum. Narrower windows should be unreachable
      # (`set_window_min_size`); there the floor is burl's usual 1px.
      #
      # As with the column, the request is left alone when the two
      # differ, so a window squeezed and widened again gives back the
      # divider the person chose.
      def self.tree_pane_width(window_w : Int32, requested : Int32, context_w : Int32,
                               divider_gap : Int32, body_min : Int32) : Int32
        ceiling = {window_w - context_w - 2 * divider_gap - body_min, 1}.max
        {requested, ceiling}.min
      end

      # The pane row for one frame.
      #
      # Every input is passed in rather than read off a constant here:
      # `DIVIDER_GAP` belongs to `App` and the column's width belongs
      # to `Settings` (since #451 it is a preference, not a constant),
      # and a second copy of either in this file would be the bug this
      # ticket exists to remove, one level up.
      def self.pane_row(window_w : Int32, content_h : Int32, tree_pane_width : Int32,
                        divider_gap : Int32, context_pane_w : Int32) : Panes
        # The one piece of arithmetic left, and the one burl's own comment
        # already stated: the CONTEXT column takes its fixed width off the
        # right edge, and the tree/divider/body group divides what is
        # left. See the header for why this is a fixed box rather than the
        # `GROW` a flat row would use.
        left = {window_w - context_pane_w, 1}.max

        context = clay_context(window_w, content_h)
        context.clear_errors
        context.layout do
          ClayCR.element(id: ROOT_ID, width: window_w, height: content_h) do
            ClayCR.element(id: LEFT_ID, width: left, height: ClayCR.grow) do
              ClayCR.element(id: TREE_ID, width: tree_pane_width,
                height: ClayCR.grow, background: PROBE_COLOR)
              # The divider is a 1px line drawn at the tree pane's right
              # edge (`app_draw.cr`) with `DIVIDER_GAP` of air after it,
              # so the pane it occupies is that whole strip -- which is
              # what has to be reserved, and what the body pane's `x` was
              # computed against by hand.
              ClayCR.element(id: DIVIDER_ID, width: divider_gap,
                height: ClayCR.grow, background: PROBE_COLOR)
              # The only element here that is not a fixed number, in burl
              # and in Clay both. burl spelled it as a subtraction from
              # the CONTEXT column's left edge; this is the same statement
              # made forwards. `min: 1` is burl's floor -- see the header.
              ClayCR.element(id: BODY_ID, width: ClayCR.grow(min: 1),
                height: ClayCR.grow, background: PROBE_COLOR)
              # The gutter on the body pane's other side, so the editor
              # sits with equal air either side rather than pressed
              # against one of its two neighbours. Nothing asks where it
              # is, so it carries no background and costs no command.
              ClayCR.element(id: GUTTER_ID, width: divider_gap, height: ClayCR.grow)
            end
            # `GROW` rather than `fixed(context_pane_w)`: burl's
            # `@context_pane_width` is `window_w - context_pane_x`, which
            # is the column's nominal width everywhere except a window
            # narrower than the column itself. Growing into what the left
            # group left says exactly that, at every size.
            ClayCR.element(id: CONTEXT_ID, width: ClayCR.grow(min: 1),
              height: ClayCR.grow, background: PROBE_COLOR)
          end
        end

        # Clay reports failures as data rather than by raising -- an arena
        # too small for the tree is a runtime condition, not a crash. For
        # a six-element frame there is no recoverable case, so this is a
        # raise; what it buys over letting the rectangles come back wrong
        # is that the message says which.
        raise "Clay could not lay out the pane row: #{context.errors.join("; ")}" if context.errors?

        boxes = rects_of(context, {TREE_ID, DIVIDER_ID, BODY_ID, CONTEXT_ID})
        Panes.new(
          tree: boxes[TREE_ID],
          divider: boxes[DIVIDER_ID],
          body: boxes[BODY_ID],
          context: boxes[CONTEXT_ID],
        )
      end

      # The bounding boxes of the named elements, in one pass over the
      # frame's command list.
      private def self.rects_of(context : ClayCR::Context,
                                ids : Tuple(String, String, String, String)) : Hash(String, Rect)
        wanted = {} of UInt32 => String
        ids.each { |label| wanted[ClayCR.id(label).id] = label }

        found = {} of String => Rect
        context.command_count.times do |index|
          command = context.command(index)
          next unless command.command_type == LibClay::RenderCommandType::Rectangle
          next unless label = wanted[command.id]?
          box = command.bounding_box
          found[label] = Rect.new(box.x.round.to_i, box.y.round.to_i,
            box.width.round.to_i, box.height.round.to_i)
        end

        ids.each do |label|
          raise "Clay emitted no rectangle for #{label.inspect}" unless found.has_key?(label)
        end
        found
      end
    end
  end
end
