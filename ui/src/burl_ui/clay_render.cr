# The Clay render-command executor (#216, under epic #206 / ADR-0028).
#
# Clay does not draw. That is the whole reason it passes ADR-0018's bar
# and why adopting it cost no second renderer -- and the corollary is
# that something in burl has to execute what it emits. This file is that
# something: a `ClayCR::RenderCommands` in, a sequence of calls on a
# `Target` out, in Clay's own draw order.
#
# It was born inside `app_merge_editor.cr` as `App#draw_clay_commands`,
# which #216 said in advance was where it must not stay: "two
# implementations of 'walk the array and call raylib' would be the
# pane-geometry bug class reborn one layer up -- two things that must
# agree about drawing order, scissor nesting and text placement, kept
# agreeing by hand." The merge editor was still right to write it, and
# this file is the generalisation the ticket sequenced after it, not a
# second copy.
#
# ## The seam, and why it is an interface rather than injected procs
#
# `Target` is a module of four abstract methods that `App` includes.
# Nothing below this line names raylib, and nothing below this line
# measures or draws a glyph.
#
# The alternative considered was injection -- hand `#execute` a
# `draw_text` proc and a `fill_rect` proc. It was rejected for the
# reason the ticket's second requirement gives: *text through burl's own
# path, not a second one.* A proc parameter is an invitation for each
# call site to restate how burl draws text, and the shortest thing to
# pass is a bare `Raylib.draw_text_ex` closure -- which is exactly the
# second text pipeline, arriving as a convenience. An interface makes
# the delegation a named method on `App`, next to `#draw_text` in
# `app.cr` and reachable by grep, and makes "burl has one text path" a
# statement the compiler checks rather than a convention each caller
# re-honours.
#
# It also buys the headless specs. `ui/spec/clay_render_spec.cr`
# implements `Target` with a recorder, so draw order, the scissor stack
# and the rectangle intersection are asserted with no display, no GPU
# and no font atlas -- the property ADR-0028 named as the reason Clay is
# worth adopting, applied to the executor itself.
#
# ## Colours cross the seam as Clay's own
#
# `Target` is written in `LibClay::Color`, not `Raylib::Color`, so this
# file requires only `clay-cr`. The conversion is one method on the
# implementor (`App#clay_fill_rect` calls `#raylib_color`), which is
# where it has to happen anyway, and it keeps the walk compilable and
# testable without linking a window toolkit at all.
#
# ## What is *not* claimed here
#
# Bold text. `Target#clay_draw_text` carries no bold flag, because no
# Clay element burl declares today asks for one: the merge panes are
# plain diff-coloured text (#215), and `LibClay::TextElementConfig` has
# a `font_id` rather than a weight. The bold atlas `#prefix_width` uses
# is therefore *unexercised* through this path, not covered by it. The
# honest fix when a surface needs it is a `font_id` -> atlas mapping on
# the implementor, and it is deliberately not written before there is a
# caller to write it against.
require "clay-cr"

module Burl
  module UI
    module ClayRender
      # A command kind this executor has no translation for.
      #
      # #216's third requirement: "an `Image` or `Custom` command that
      # silently draws nothing is a blank rectangle nobody can explain
      # later." The merge editor's version made `Border`/`Image`/`Custom`
      # silent no-ops so its `case` would stay exhaustive over
      # `ClayCR::AnyRenderCommand`; exhaustive it was, and silent it also
      # was. This is the other half -- the arm exists, the compiler still
      # checks it, and reaching it fails by name on the first frame that
      # declares one.
      #
      # Raising on the frame path is the point rather than a regrettable
      # side effect. Nothing in burl declares a border, image or custom
      # element today, so this cannot fire against the current surfaces;
      # the frame it does fire on is a frame that was about to draw
      # something nobody would be able to account for.
      class UnhandledCommandError < Exception
        def initialize(command)
          super("no raylib translation for #{command.class} " \
                "(#{command.command_type}) -- Burl::UI::ClayRender needs an arm " \
                "for it, or the element that emitted it should not have been " \
                "declared. See #216.")
        end
      end

      # One clip rectangle, in the same integer pixel space the raylib
      # calls take -- **never negative in either axis**.
      #
      # That invariant is the whole reason this is a type rather than a
      # four-tuple. `layout.cr`'s header records what a negative width
      # costs: it "reaches `Raylib.begin_scissor_mode` in `app_draw.cr`
      # -- `glScissor` answers a negative width with `GL_INVALID_VALUE`",
      # which is a silently-dropped clip rather than an exception. Zero
      # is legal to `glScissor` and means what an empty intersection
      # actually means -- nothing inside this bracket is visible -- so
      # clamping to zero is a translation, while clamping to one would be
      # a lie about one pixel column.
      struct Rect
        getter x : Int32
        getter y : Int32
        getter width : Int32
        getter height : Int32

        def initialize(x : Int32, y : Int32, width : Int32, height : Int32)
          @x = x
          @y = y
          @width = {width, 0}.max
          @height = {height, 0}.max
        end

        def empty? : Bool
          @width == 0 || @height == 0
        end

        # The overlap of two rects, as a rect.
        #
        # Disjoint (and edge-touching, which is disjoint by area) gives a
        # zero-size rect rather than a nil or a negative one: the caller
        # is a scissor stack that must push *something* for every
        # `ClipStart`, because the matching `ClipEnd` will pop it. An
        # `Option` here would make the pop a special case for no gain.
        #
        # The origin of an empty intersection is still the clamped
        # corner, not the original rect's -- so a zero-area scissor sits
        # where the two boxes came closest, which is meaningless to
        # `glScissor` (it rejects every fragment either way) and honest
        # to read in a spec.
        def intersect(other : Rect) : Rect
          x0 = {@x, other.x}.max
          y0 = {@y, other.y}.max
          x1 = {@x + @width, other.x + other.width}.min
          y1 = {@y + @height, other.y + other.height}.min
          Rect.new(x0, y0, x1 - x0, y1 - y0)
        end
      end

      # What a command array is executed *against*. `App` includes this;
      # `ui/spec/clay_render_spec.cr` implements it with a recorder.
      #
      # Four methods, which is exactly the set the command kinds below
      # need and no more. In particular there is no `measure` -- Clay
      # measures during layout, through the callback
      # `ClayCR::Context#measure_text` installs, and by the time a
      # command array exists every string has already been placed.
      module Target
        # A solid filled rectangle in absolute window coordinates.
        abstract def clay_fill_rect(x : Int32, y : Int32, width : Int32, height : Int32,
                                    color : LibClay::Color) : Nil

        # One already-wrapped line of text, drawn from its top-left.
        # Clay emits one text command per wrapped line, so this is never
        # asked to wrap anything.
        abstract def clay_draw_text(text : String, x : Int32, y : Int32, size : Int32,
                                    color : LibClay::Color) : Nil

        # Clip to exactly this rectangle, **replacing** whatever clip is
        # in effect. This is raylib's `begin_scissor_mode` semantics on
        # purpose: the nesting is the executor's job (see `#execute`),
        # not the implementor's, so that there is one stack rather than
        # one per surface.
        abstract def clay_begin_clip(x : Int32, y : Int32, width : Int32, height : Int32) : Nil

        # Stop clipping entirely.
        abstract def clay_end_clip : Nil
      end

      # Walk `commands` in Clay's draw order, translating each into calls
      # on `target`. `origin_x`/`origin_y` are where the layout root sits
      # in window coordinates -- Clay's boxes are absolute relative to
      # that root, so this is the only transform there is.
      #
      # ## The scissor stack, stated as a contract
      #
      # Clip brackets **nest** in Clay: a clipped element inside a
      # clipped element emits `ClipStart ClipStart ... ClipEnd ClipEnd`.
      # raylib's scissor does **not** nest: a second `begin_scissor_mode`
      # replaces the rect outright, and `end_scissor_mode` disables
      # scissoring altogether. So the 1:1 mapping the merge editor
      # shipped -- correct for its three sibling panes, and only for
      # them -- turns clipping *off* at the inner `ClipEnd` while still
      # inside the outer bracket, and every later sibling in the outer
      # box then draws over its neighbours. That is the latent bug #216
      # was filed to stop the first nested caller from finding.
      #
      # The stack is therefore kept here:
      #
      #   - **ClipStart** pushes the *intersection* of the incoming rect
      #     with the current top (or the incoming rect itself when the
      #     stack is empty) and begins on that. A child clip can only
      #     ever narrow its parent's, which is what nesting means, and
      #     the intersection is what raylib has no way to express on its
      #     own.
      #   - **ClipEnd** pops, then re-begins on the new top -- restoring
      #     the enclosing clip -- or ends scissoring when the stack is
      #     empty.
      #   - **An empty intersection** is pushed and begun as a zero-size
      #     rect rather than skipped. Skipping the begin would leave the
      #     parent's clip in effect and draw a subtree that is entirely
      #     outside its parent; a negative rect would reach `glScissor`
      #     as `GL_INVALID_VALUE`. `Rect` clamps, so what arrives is a
      #     scissor that rejects every fragment -- which is what "clipped
      #     out" means. See `Rect`.
      #
      # For a single level of clipping this emits exactly what the merge
      # editor's 1:1 version emitted, which is why #216 costs zero
      # goldens: with an empty stack the pushed rect *is* the incoming
      # rect, and the matching pop leaves the stack empty again.
      #
      # ## Unbalanced brackets
      #
      # A `ClipEnd` with nothing on the stack ends scissoring, which is
      # what the merge editor already did and the only sane recovery. A
      # `ClipStart` never closed would leave the scissor on past the end
      # of the walk -- and past the end of the walk is the *caller's*
      # drawing (the merge editor's Confirm/Cancel buttons are drawn
      # right after this returns), so the tail below ends it. Clay
      # balances its own brackets, so neither of these fires today;
      # neither costs anything when it does not.
      def self.execute(commands : ClayCR::RenderCommands,
                       origin_x : Int32, origin_y : Int32,
                       target : Target) : Nil
        clips = [] of Rect

        commands.each_in_draw_order do |command|
          cx = origin_x + command.x.to_i
          cy = origin_y + command.y.to_i

          case command
          in ClayCR::RectangleCommand
            target.clay_fill_rect(cx, cy, command.width.to_i, command.height.to_i,
              command.background_color)
          in ClayCR::TextCommand
            target.clay_draw_text(command.text, cx, cy, command.font_size.to_i,
              command.text_color)
          in ClayCR::ClipStartCommand
            rect = Rect.new(cx, cy, command.width.to_i, command.height.to_i)
            if top = clips.last?
              rect = rect.intersect(top)
            end
            clips << rect
            target.clay_begin_clip(rect.x, rect.y, rect.width, rect.height)
          in ClayCR::ClipEndCommand
            clips.pop?
            if top = clips.last?
              target.clay_begin_clip(top.x, top.y, top.width, top.height)
            else
              target.clay_end_clip
            end
          in ClayCR::NoneCommand
            # Skipped, which *is* handling it: clay.h:665 defines `NONE`
            # as "this command should be skipped", and clay-cr keeps it
            # in the sequence rather than filtering it so that indexes
            # into `RenderCommands` line up 1:1 with the C array (see
            # `ClayCR::NoneCommand`'s own comment). Deciding its fate is
            # the one place where "handled" and "draws nothing" are the
            # same answer -- so it gets its own arm and this paragraph,
            # rather than sharing the raising arm below.
          in ClayCR::BorderCommand, ClayCR::ImageCommand, ClayCR::CustomCommand
            raise UnhandledCommandError.new(command)
          end
        end

        unless clips.empty?
          clips.clear
          target.clay_end_clip
        end
      end
    end
  end
end
