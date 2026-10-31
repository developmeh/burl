require "./spec_helper"
require "../src/burl_ui/layout"

# Clay, reached from burl's own suite, laying out two boxes (#207).
#
# Nothing in burl is laid out through Clay yet, so this is not a test of
# burl's geometry -- it is the proof that the vendoring in
# `ui/flake-module.nix` produced a working layout engine rather than a
# tree of files that happens to compile. Three separate things have to be
# true for it to pass, and each of them is a different way #207 could have
# been half-done:
#
#   - clay-cr resolved from `lib/clay-cr/`, at the pinned rev;
#   - `ext/libclay.a` was actually built inside the sandbox (there is no
#     `pkgs.clay` to copy -- Clay is header-only, so `make -C ext` is the
#     only thing that produces it) and linked;
#   - Clay initialises and returns geometry, rather than linking and then
#     reporting an arena error at runtime.
#
# It needs no display and no GPU, which is not a concession -- it is the
# property that makes Clay worth adopting. Clay computes rectangles and
# draws nothing, so burl's layout becomes assertable as arithmetic
# instead of only as pixels, and that is the half ADR-0013's golden PNGs
# cannot cover.
#
# The numbers below are Clay's, read off a real frame rather than
# derived by hand: a 200x100 fixed parent with 10px padding places a
# 50x20 fixed child at (10, 10). They are written out in full instead of
# recomputed from the declarations, so that a Clay upgrade which changes
# how padding composes fails here loudly rather than agreeing with an
# expression that moved with it.
describe "clay-cr, as vendored" do
  it "reports the Clay release it was pinned to" do
    # A version bump is a re-read of clay-cr's ADR-0001, not a string
    # edit: Clay's `main` is 665 lines past v0.14 and exports functions
    # v0.14 does not have. If this ever fails, that is the conversation
    # it is asking for.
    Burl::UI::Layout.clay_version.should eq "v0.14"
  end

  it "asks Clay how big its arena has to be" do
    # The one call that proves `libclay.a` is linked at all -- everything
    # below it would fail the same way, but this fails with a much
    # smaller surface to search.
    Burl::UI::Layout.arena_bytes.should be > 0_u32
  end

  it "lays out a two-element tree and returns both rectangles" do
    commands = nil

    ClayCR::Context.open(width: 800, height: 600) do |context|
      # No text in this frame, so no measure-text callback is installed
      # and none is needed. Clay only calls back into Crystal for text,
      # and a frame without any is pure C arithmetic.
      raw = context.layout do
        ClayCR.element(ClayCR.declaration(
          id: ClayCR.id("Outer"),
          layout: ClayCR.layout(
            padding: ClayCR.padding(10),
            width: ClayCR::Sizing.fixed(200),
            height: ClayCR::Sizing.fixed(100),
          ),
          background_color: ClayCR.color(10, 20, 30),
        )) do
          ClayCR.element(ClayCR.declaration(
            id: ClayCR.id("Inner"),
            layout: ClayCR.layout(
              width: ClayCR::Sizing.fixed(50),
              height: ClayCR::Sizing.fixed(20),
            ),
            background_color: ClayCR.color(200, 100, 50),
          )) { }
        end
      end

      # Clay reports failures as data rather than by raising -- an arena
      # too small for the tree is a runtime condition, not a crash. So an
      # empty error list is an assertion in its own right, and checking
      # it before the geometry means a misconfigured arena says so
      # instead of presenting as wrong rectangles.
      context.errors.should be_empty

      # Copied out inside the block, deliberately. `RenderCommands` is a
      # *borrowed* view into Clay's arena, which `Context.open` frees on
      # the way out; every individual command variant is fully owned, so
      # `#to_a` is what survives the frame.
      commands = ClayCR::RenderCommands.new(raw).to_a
    end

    commands = commands.not_nil!
    commands.size.should eq 2

    outer = commands[0]
    outer.should be_a ClayCR::RectangleCommand
    outer.x.should eq 0.0_f32
    outer.y.should eq 0.0_f32
    outer.width.should eq 200.0_f32
    outer.height.should eq 100.0_f32

    # The padding, which is the whole reason this is two elements and not
    # one: a child offset by exactly the parent's 10px padding is Clay
    # having composed a layout, not echoed a declaration back.
    inner = commands[1]
    inner.should be_a ClayCR::RectangleCommand
    inner.x.should eq 10.0_f32
    inner.y.should eq 10.0_f32
    inner.width.should eq 50.0_f32
    inner.height.should eq 20.0_f32
  end
end

# The pane row, against the arithmetic it replaced (#211).
#
# `App#recompute_layout!` used to compute five numbers by hand and
# `App#initialize` computed the same five again; `Burl::UI::Layout.pane_row`
# is now the only copy, and `@tree_pane_width`, `@body_pane_x`,
# `@body_pane_width`, `@context_pane_x` and `@context_pane_width` are reads
# of the boxes Clay put out.
#
# The formulas below are the deleted ones, transcribed **on purpose**. This
# is the one place a second copy earns its keep: its whole job is to
# disagree if Clay ever stops reproducing them.
#
# Seventeen window/splitter combinations, not one. Six are the ones
# clay-cr's `examples/burl_pane_row.cr` measured (0 differing, 0.0px); the
# rest are the degenerate end, which is where the flat left-to-right
# spelling that example used *does* diverge and where this one's nested
# shape was chosen to hold. 500x300 is `ui.cr`'s
# `Raylib.set_window_min_size`, so it is the narrowest window a user can
# produce, and `min: 200, max: 700` are the splitter's own -- at 700 a
# 500px window is genuinely starved, and is reachable by dragging the
# divider and then the window frame.
#
# No display and no GPU, which is the property ADR-0028 adopted Clay for:
# burl's layout is assertable as arithmetic rather than only as pixels.
PANE_DIVIDER_GAP    =  20
PANE_CONTEXT_PANE_W = 170
PANE_FOOTER_H       =  20

record PaneArithmetic, window_w : Int32, window_h : Int32, tree_pane_width : Int32 do
  def content_h : Int32
    Math.max(window_h - PANE_FOOTER_H, 1)
  end

  def body_pane_x : Int32
    tree_pane_width + PANE_DIVIDER_GAP
  end

  def context_pane_x : Int32
    {window_w - PANE_CONTEXT_PANE_W, 1}.max
  end

  def context_pane_width : Int32
    window_w - context_pane_x
  end

  def body_pane_width : Int32
    {context_pane_x - PANE_DIVIDER_GAP - body_pane_x, 1}.max
  end
end

PANE_CASES = [
  # The six clay-cr's example measured.
  {1280, 800, 380}, {1280, 800, 200}, {1280, 800, 700},
  {1920, 1080, 380}, {1024, 768, 380}, {1024, 768, 700},
  # burl's own default window, and the smallest one `ui.cr` allows.
  {800, 450, 380}, {500, 300, 200},
  # Starved: the CONTEXT column and the body pane no longer both fit.
  {500, 300, 380}, {500, 300, 700}, {909, 600, 700},
  # Either side of the boundary, where the body pane's raw width is
  # exactly 0 and burl's floor is the only thing holding it at 1.
  {589, 400, 380}, {590, 400, 380}, {591, 400, 380},
  {910, 600, 700}, {911, 600, 700},
  # A window shorter than the footer, which is what makes `content_h`
  # clamp rather than go negative.
  {1280, 10, 380},
]

# #451's window clamp on the CONTEXT column -- the arithmetic note 81
# got wrong three times, in a form that can disagree with the code.
#
# `{window_w, requested, want}`, with the other four arguments held at
# burl's own values (tree 200, gap 20, body 90, column 170) and
# spelled out rather than read off `App`'s constants, for `PANE_CASES`'
# reason directly above: an expectation computed from the same
# constants as the code under test cannot contradict it. The ceiling
# works out as `window_w - 330`.
CONTEXT_WIDTH_CASES = [
  # Room to spare: the request comes back untouched. The clamp never
  # *widens* a column to fill a window.
  {1440, 220, 220},
  {1920, 700, 700},
  # The boundary. 550 - 330 = 220, so 550 is the narrowest window that
  # grants a 220px column whole, and one pixel less takes exactly one
  # pixel off. 220 is the width #451's second commit makes the default;
  # the clamp does not care which width is the default, and these cases
  # are written so that it never has to.
  {551, 220, 220},
  {550, 220, 220},
  {549, 220, 219},
  # burl's own narrowest window. The default does not fit, and the
  # column falls back to its floor -- a geometry the whole render
  # corpus has been drawn at -- rather than to something in between
  # that nothing has ever photographed.
  {500, 220, 170},
  {500, 170, 170},
  # Narrower than `MIN_WINDOW_WIDTH`, which `set_window_min_size`
  # should make unreachable. If one ever arrives anyway the floor has
  # to beat the ceiling, or the column collapses toward nothing at the
  # moment it is least affordable to lose.
  {300, 220, 170},
  {1, 220, 170},
  # A stored width under the floor -- a hand-edited settings.json, or
  # a future build with a smaller minimum -- is raised rather than
  # honoured.
  {1440, 100, 170},
]

# `{window_w, requested, context_w, want}` for `Layout.tree_pane_width`,
# gap 20 and editor minimum 90 spelled out as above. The ceiling is
# `window_w - context_w - 130`.
TREE_WIDTH_CASES = [
  # Room to spare: the divider is drawn where it was dragged.
  {800, 380, 220, 380},
  {1280, 700, 220, 700},
  # The boundary at 800 beside the default column: 800 - 220 - 130 = 450.
  {800, 450, 220, 450},
  {800, 451, 220, 450},
  {800, 700, 220, 450},
  # burl's narrowest window, where the column is at its 170 floor: the
  # default 380 divider is drawn at the tree's own 200 minimum, and a
  # 570px window beside the 220 column draws it at 220. These are the
  # frames on note 919.
  {500, 380, 170, 200},
  {570, 380, 220, 220},
  # Narrower than `MIN_WINDOW_WIDTH`: the 1px floor, not a negative width.
  {1, 380, 170, 1},
]

describe Burl::UI::Layout do
  describe ".pane_row" do
    PANE_CASES.each do |(window_w, window_h, tree_pane_width)|
      it "reproduces the hand arithmetic at #{window_w}x#{window_h}, divider #{tree_pane_width}" do
        want = PaneArithmetic.new(window_w, window_h, tree_pane_width)
        panes = Burl::UI::Layout.pane_row(
          window_w: window_w,
          content_h: want.content_h,
          tree_pane_width: tree_pane_width,
          divider_gap: PANE_DIVIDER_GAP,
          context_pane_w: PANE_CONTEXT_PANE_W,
        )

        panes.tree.x.should eq 0
        panes.tree.y.should eq 0
        panes.tree.w.should eq tree_pane_width
        panes.tree.h.should eq want.content_h

        # The divider is the 1px line plus the air burl leaves after it,
        # which is the strip the body pane's `x` was computed against.
        panes.divider.x.should eq tree_pane_width
        panes.divider.w.should eq PANE_DIVIDER_GAP
        panes.divider.h.should eq want.content_h

        panes.body.x.should eq want.body_pane_x
        panes.body.y.should eq 0
        panes.body.w.should eq want.body_pane_width
        panes.body.h.should eq want.content_h

        panes.context.x.should eq want.context_pane_x
        panes.context.y.should eq 0
        panes.context.w.should eq want.context_pane_width
        panes.context.h.should eq want.content_h
      end
    end

    it "keeps burl's 1px floor on a starved body pane rather than Clay's 0" do
      # The divergence #212 flagged and #211 decided. Clay clamps a
      # starved GROW element to 0; burl clamps to 1, and the floor is
      # spelled as an explicit minimum size so nothing observable moved.
      # At 500x300 with the divider at 700 there is nothing left at all.
      panes = Burl::UI::Layout.pane_row(window_w: 500, content_h: 280,
        tree_pane_width: 700, divider_gap: 20, context_pane_w: 170)
      panes.body.w.should eq 1
      # And the floor does *not* push its neighbour: the CONTEXT column
      # still starts where `{window_w - CONTEXT_PANE_W, 1}.max` puts it,
      # which is what the nested shape buys over a flat row.
      panes.context.x.should eq 330
    end

    it "survives being called every frame" do
      # Clay's arena is manually freed and its context is created once
      # rather than per call, and `Context#errors` accumulates until it
      # is cleared -- so a long session would otherwise grow an array
      # nobody reads. Neither is observable from a single call, which is
      # why this makes several hundred.
      500.times do |i|
        panes = Burl::UI::Layout.pane_row(window_w: 800 + i, content_h: 430,
          tree_pane_width: 380, divider_gap: 20, context_pane_w: 170)
        panes.body.w.should eq 800 + i - 380 - 210
      end
    end
  end

  describe ".context_pane_width" do
    CONTEXT_WIDTH_CASES.each do |(window_w, requested, want)|
      it "draws a #{requested}px column as #{want} in a #{window_w}px window" do
        Burl::UI::Layout.context_pane_width(
          window_w: window_w, requested: requested,
          tree_min: 200, divider_gap: 20, body_min: 90, column_min: 170,
        ).should eq want
      end
    end

    it "leaves the body pane exactly 90 at burl's narrowest window" do
      # Where `body_min: 90` comes from, asserted against the layout
      # rather than restated from the same arithmetic: at 500x300 with
      # the tree and the column both at their minimums, `pane_row`
      # hands the body 90 -- `500 - 170 - 200 - 40`, the second 20
      # being the gutter that three readings of this missed.
      #
      # If this ever fails, `App::BODY_PANE_MIN_WIDTH` is wrong and
      # #451's clamp is defending a number the layout does not produce.
      panes = Burl::UI::Layout.pane_row(window_w: 500, content_h: 280,
        tree_pane_width: 200, divider_gap: 20, context_pane_w: 170)
      panes.body.w.should eq 90
    end
  end

  describe ".tree_pane_width" do
    TREE_WIDTH_CASES.each do |(window_w, requested, context_w, want)|
      it "draws a divider at #{requested} as #{want} in a #{window_w}px window beside a #{context_w}px column" do
        Burl::UI::Layout.tree_pane_width(
          window_w: window_w, requested: requested, context_w: context_w,
          divider_gap: 20, body_min: 90,
        ).should eq want
      end
    end

    it "keeps the tree and a 90px editor clear of the column at every window width" do
      # The AC as the layout sees it (Paul, note 919): composed the way
      # `App#apply_pane_row!` composes them, with the divider dragged to
      # its 700 limit and the column at its 220 default, every width
      # from burl's narrowest window up leaves the editor 90 or more,
      # the gutter clear, and the tree at no less than its 200 minimum.
      (500..1600).each do |window_w|
        context_w = Burl::UI::Layout.context_pane_width(
          window_w: window_w, requested: 220,
          tree_min: 200, divider_gap: 20, body_min: 90, column_min: 170,
        )
        tree_w = Burl::UI::Layout.tree_pane_width(
          window_w: window_w, requested: 700, context_w: context_w,
          divider_gap: 20, body_min: 90,
        )
        panes = Burl::UI::Layout.pane_row(window_w: window_w, content_h: 280,
          tree_pane_width: tree_w, divider_gap: 20, context_pane_w: context_w)
        {window_w, panes.tree.w >= 200}.should eq({window_w, true})
        {window_w, panes.body.w >= 90}.should eq({window_w, true})
        {window_w, panes.body.x + panes.body.w + 20 <= panes.context.x}.should eq({window_w, true})
      end
    end
  end

  describe Burl::UI::Layout::Rect do
    it "is half-open on both axes, so two panes never share a pixel" do
      # The convention every hit test this replaced already used
      # (`px >= x`, `px < x + w`). Asserted rather than assumed, because
      # getting it wrong makes two arms of `#handle_click` both true.
      rect = Burl::UI::Layout::Rect.new(10, 20, 30, 40)
      rect.contains?(10, 20).should be_true
      rect.contains?(39, 59).should be_true
      rect.contains?(40, 59).should be_false
      rect.contains?(39, 60).should be_false
      rect.contains?(9, 20).should be_false
      rect.contains?(10, 19).should be_false
    end

    it "answers no to everything when it is the zero rectangle" do
      # What `App` holds before its first layout: a window of no size
      # rather than a lie about one.
      Burl::UI::Layout::Panes.zero.tree.contains?(0, 0).should be_false
      Burl::UI::Layout::Panes.zero.context.contains?(0, 0).should be_false
    end
  end
end
