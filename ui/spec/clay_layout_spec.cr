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
