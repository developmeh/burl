require "./spec_helper"
require "../src/burl_ui/clay_render"

# The Clay render-command executor, asserted with no display and no GPU
# (#216).
#
# That is not a convenience, it is the property the whole extraction was
# for. A `ClayCR::RenderCommands` is plain data: Clay computes it in C
# arithmetic and draws nothing, so the three things #216 actually cares
# about -- draw order, the scissor stack, and rectangle intersection --
# are all decidable without a window, a font atlas or a frame buffer.
# The raylib calls are the only part that needs a screen, and
# `ClayRender::Target` is where they were put so that this file can
# implement it with a list of strings instead.
#
# Every layout below is a real Clay frame rather than a fabricated
# command array. Fabricating one would test the walk against this file's
# idea of what Clay emits; running one tests it against what Clay
# actually emits, which is the half that has surprises in it (the nested
# clip case below is exactly that -- the emitted bracket order is Clay's
# answer, not an assumption).

# `ClayRender::Target` implemented as a recorder.
#
# One string per call, in call order, because the assertions here are
# almost all about *sequence* -- which is unreadable as a list of tuples
# and reads as a transcript like this.
class RecordingTarget
  include Burl::UI::ClayRender::Target

  getter ops = [] of String

  def clay_fill_rect(x : Int32, y : Int32, width : Int32, height : Int32,
                     color : LibClay::Color) : Nil
    @ops << "rect #{x},#{y} #{width}x#{height} rgba(#{color.r.to_i},#{color.g.to_i},#{color.b.to_i},#{color.a.to_i})"
  end

  def clay_draw_text(text : String, x : Int32, y : Int32, size : Int32,
                     color : LibClay::Color) : Nil
    @ops << "text #{text.inspect} #{x},#{y} size=#{size}"
  end

  def clay_begin_clip(x : Int32, y : Int32, width : Int32, height : Int32) : Nil
    @ops << "clip #{x},#{y} #{width}x#{height}"
  end

  def clay_end_clip : Nil
    @ops << "unclip"
  end

  # The clip transcript alone -- the scissor-stack assertions do not care
  # which rectangles or glyphs sat between the brackets, and saying so
  # keeps them from breaking when Clay changes what it emits for an
  # element that draws nothing.
  def clips : Array(String)
    @ops.select { |op| op.starts_with?("clip ") || op == "unclip" }
  end
end

# A frame, executed. Everything must happen inside the block: the
# `RenderCommands` view is borrowed from Clay's arena and is only valid
# until the next `Clay_BeginLayout` (see `ClayCR::RenderCommands`'
# lifetime note).
private def render(origin_x = 0, origin_y = 0, width = 200, height = 200, &block) : RecordingTarget
  target = RecordingTarget.new
  ClayCR::Context.open(width: width, height: height) do |context|
    # A deterministic 6px-per-character monospace stand-in. Nothing here
    # is asserting burl's real text metrics -- `Fonts.load`'s atlases
    # need a GL context, which is the whole thing this file does without
    # -- only that the text command Clay produced reached
    # `Target#clay_draw_text` with the right string, position and size.
    context.measure_text do |slice, config|
      LibClay::Dimensions.new(
        width: (slice.to_s.size * 6).to_f32,
        height: config.font_size.to_f32)
    end

    commands = ClayCR::RenderCommands.new(context.layout { block.call })
    Burl::UI::ClayRender.execute(commands, origin_x, origin_y, target)
  end
  target
end

private def clip_config(offset_y = 0.0_f32) : LibClay::ClipElementConfig
  LibClay::ClipElementConfig.new(horizontal: true, vertical: true,
    child_offset: LibClay::Vector2.new(x: 0.0_f32, y: offset_y))
end

describe Burl::UI::ClayRender::Rect do
  it "never carries a negative extent in either axis" do
    # `layout.cr`'s header records what a negative width costs: it
    # reaches `glScissor` as `GL_INVALID_VALUE`, which drops the clip
    # silently rather than raising. The clamp is here rather than at the
    # call site so that no path to `clay_begin_clip` can skip it.
    rect = Burl::UI::ClayRender::Rect.new(5, 6, -10, -1)
    rect.x.should eq 5
    rect.y.should eq 6
    rect.width.should eq 0
    rect.height.should eq 0
    rect.empty?.should be_true
  end

  it "intersects two overlapping rects down to the overlap" do
    a = Burl::UI::ClayRender::Rect.new(0, 0, 100, 100)
    b = Burl::UI::ClayRender::Rect.new(60, 40, 100, 100)
    r = a.intersect(b)
    {r.x, r.y, r.width, r.height}.should eq({60, 40, 40, 60})
    # Commutative, which is worth an assertion rather than an argument:
    # the executor intersects new-with-top, and nothing should depend on
    # which side that is.
    s = b.intersect(a)
    {s.x, s.y, s.width, s.height}.should eq({60, 40, 40, 60})
  end

  it "returns the inner rect when one contains the other" do
    outer = Burl::UI::ClayRender::Rect.new(0, 0, 100, 100)
    inner = Burl::UI::ClayRender::Rect.new(10, 10, 20, 20)
    r = outer.intersect(inner)
    {r.x, r.y, r.width, r.height}.should eq({10, 10, 20, 20})
  end

  it "gives a zero-size rect for disjoint rects rather than a negative one" do
    a = Burl::UI::ClayRender::Rect.new(0, 0, 10, 10)
    b = Burl::UI::ClayRender::Rect.new(50, 50, 10, 10)
    r = a.intersect(b)
    r.width.should eq 0
    r.height.should eq 0
    r.empty?.should be_true
  end

  it "treats edge-touching rects as disjoint" do
    # Zero area is zero area. A one-pixel-wide clip here would be a
    # fabricated pixel column, which is the failure mode `layout.cr`'s
    # "1-versus-0 is observable in exactly one place" note is careful
    # about in the other direction.
    a = Burl::UI::ClayRender::Rect.new(0, 0, 10, 10)
    b = Burl::UI::ClayRender::Rect.new(10, 0, 10, 10)
    a.intersect(b).empty?.should be_true
  end

  it "intersects on one axis only when the other still overlaps" do
    a = Burl::UI::ClayRender::Rect.new(0, 0, 100, 20)
    b = Burl::UI::ClayRender::Rect.new(0, -50, 100, 200)
    r = a.intersect(b)
    {r.x, r.y, r.width, r.height}.should eq({0, 0, 100, 20})
  end
end

describe Burl::UI::ClayRender do
  it "draws in Clay's own order, and offsets everything by the origin" do
    target = render(origin_x: 10, origin_y: 20) do
      ClayCR.element(id: "Root", width: 200, height: 60, direction: :top_to_bottom,
        background: ClayCR.color(10, 20, 30)) do
        ClayCR.element(id: "Row", width: 200, height: 30, direction: :left_to_right,
          background: ClayCR.color(40, 50, 60)) do
          ClayCR.text("hi", font_size: 12, color: ClayCR.color(70, 80, 90))
        end
      end
    end

    # Parent before child, and the child's text after the child's own
    # background -- Clay's array is already sorted by z index and
    # `RenderCommands#each_in_draw_order` is documented as the traversal
    # that keeps it that way. Asserting the whole transcript rather than
    # a membership test is the point: a renderer that sorted or batched
    # would still contain all three.
    target.ops.should eq [
      "rect 10,20 200x60 rgba(10,20,30,255)",
      "rect 10,20 200x30 rgba(40,50,60,255)",
      "text \"hi\" 10,20 size=12",
    ]
  end

  it "brackets a single clip exactly as the unstacked version did" do
    # The zero-golden argument, as an assertion. With an empty stack the
    # pushed rect *is* the incoming rect, so one level of clipping emits
    # what `App#draw_clay_commands`' 1:1 `begin_scissor_mode`/
    # `end_scissor_mode` mapping emitted -- which is why the merge
    # editor's goldens do not move.
    target = render do
      ClayCR.element(id: "Pane", width: 100, height: 40, direction: :top_to_bottom,
        clip: clip_config) do
        ClayCR.element(id: "Tall", width: 100, height: 400,
          background: ClayCR.color(1, 2, 3))
      end
    end

    target.clips.should eq ["clip 0,0 100x40", "unclip"]
  end

  it "intersects a nested clip with its parent and restores it on the way out" do
    # The bug #216 exists to stop. Clip brackets nest in Clay; raylib's
    # `begin_scissor_mode` does not, and `end_scissor_mode` turns
    # scissoring off outright -- so a 1:1 mapping ends the *inner*
    # bracket by disabling clipping while still inside the outer one,
    # and every later sibling of the outer box draws over its
    # neighbours. Three things are asserted, and each is a separate way
    # to get this wrong:
    #
    #   1. the inner clip is the *intersection* (60..140 clipped to
    #      0..100 is 40 wide), not the inner rect;
    #   2. the inner `ClipEnd` re-begins on the outer rect rather than
    #      ending;
    #   3. the outer `ClipEnd` is the only `unclip` in the frame.
    target = render do
      ClayCR.element(id: "Outer", width: 100, height: 100, direction: :left_to_right,
        clip: clip_config) do
        # A plain spacer, so the inner clipped box starts at x=60 and
        # overflows the parent's right edge by 40px. No background, so it
        # emits no command of its own and the transcript stays about
        # clipping.
        ClayCR.element(id: "Spacer", width: 60, height: 100)
        ClayCR.element(id: "Inner", width: 80, height: 80, direction: :top_to_bottom,
          clip: clip_config) do
          ClayCR.element(id: "InnerBody", width: 80, height: 800,
            background: ClayCR.color(4, 5, 6))
        end
      end
    end

    target.clips.should eq [
      "clip 0,0 100x100",
      "clip 60,0 40x80",
      "clip 0,0 100x100",
      "unclip",
    ]
  end

  it "clips a nested box out entirely rather than handing glScissor a negative rect" do
    # The degenerate case, decided on purpose: an inner clip whose box
    # falls wholly outside its parent's intersects to zero area. Pushing
    # a zero-size rect is the only translation that is both legal
    # (`glScissor` accepts 0 and rejects every fragment; it answers a
    # negative width with `GL_INVALID_VALUE`) and true to what Clay
    # declared -- nothing inside that bracket is visible. Skipping the
    # begin would leave the parent's clip in force and draw the subtree.
    target = render(width: 400, height: 400) do
      ClayCR.element(id: "Outer", width: 100, height: 100, direction: :left_to_right,
        clip: clip_config) do
        ClayCR.element(id: "Spacer", width: 200, height: 100)
        ClayCR.element(id: "Inner", width: 80, height: 80, direction: :top_to_bottom,
          clip: clip_config) do
          ClayCR.element(id: "InnerBody", width: 80, height: 800,
            background: ClayCR.color(7, 8, 9))
        end
      end
    end

    target.clips.should eq [
      "clip 0,0 100x100",
      "clip 200,0 0x80",
      "clip 0,0 100x100",
      "unclip",
    ]
  end

  it "keeps three sibling clips independent of each other" do
    # The merge editor's own shape -- three panes side by side, which is
    # the case the extracted-from implementation was correct for. It
    # stays correct: each pane's `ClipEnd` finds an empty stack and ends
    # scissoring, rather than restoring a parent that is not there.
    target = render(width: 300, height: 40) do
      ClayCR.element(id: "Row", width: 300, height: 40, direction: :left_to_right) do
        3.times do |i|
          ClayCR.element(id: ClayCR.id("Pane", i), width: 100, height: 40,
            direction: :top_to_bottom, clip: clip_config) do
            ClayCR.element(id: ClayCR.id("PaneBody", i), width: 100, height: 400,
              background: ClayCR.color(1, 1, 1))
          end
        end
      end
    end

    target.clips.should eq [
      "clip 0,0 100x40", "unclip",
      "clip 100,0 100x40", "unclip",
      "clip 200,0 100x40", "unclip",
    ]
  end

  it "raises by name on a command kind it has no translation for" do
    # #216's third requirement. The `case` was already exhaustive over
    # `ClayCR::AnyRenderCommand` before the extraction -- and exhaustive
    # over a silent no-op arm, which draws the blank rectangle nobody can
    # explain later. A border is the one of the three unhandled kinds
    # reachable from a declaration alone (image and custom both need an
    # opaque pointer the caller supplies), and all three share the arm,
    # so this covers the behaviour for the set.
    expect_raises(Burl::UI::ClayRender::UnhandledCommandError, /BorderCommand/) do
      render do
        ClayCR.element(id: "Bordered", width: 40, height: 40,
          border: LibClay::BorderElementConfig.new(
            color: ClayCR.color(200, 0, 0),
            width: LibClay::BorderWidth.new(left: 1_u16, right: 1_u16, top: 1_u16,
              bottom: 1_u16, between_children: 0_u16)))
      end
    end
  end
end
