require "./geometry"
require "./canvas"
require "./input"

module RaylibCompose
  # A floating panel: one declaration that yields its placement, its
  # drawing, its regions, its overlay label and its update.
  #
  # ADR-0048: a modal overlay is inside the spec, so the name a panel is
  # recorded under and the name it is reported under as the frame's
  # overlay are the same string, read off the same method. Before this
  # they were written twice in burl -- once in `#layout_regions`, once in
  # `#modal_overlay` -- and `ui/region-drawn-check.sh` existed to notice
  # when the two disagreed (#514).
  #
  # ADR-0047: the set of panels is fixed at compile time. A panel is a
  # Crystal type that includes this module; the consumer decides when it
  # is open and dispatches to it, exhaustively, as it did before.
  #
  # Geometry is recomputed every frame from `#placement`, never cached,
  # so a resize or a drawer opening moves the panel on the frame it
  # happens.
  module Panel
    # What a panel's update asks of its host. The panel cannot close
    # itself -- whether it is open is the host's state, and closing is a
    # verb in the host's action table -- so it says so and the host acts.
    enum Outcome
      Stay
      Dismiss
    end

    # The panel's region name, which is also its overlay label: for burl,
    # `panel.<mode>` (ADR-0024 §10).
    abstract def name : String

    # Where the panel is drawn, in `view`. Pure: called by the draw, the
    # region declaration, the overlay label and the update, and all four
    # must agree.
    abstract def placement(view : Viewport) : Rect

    # Paint the panel into `rect`, which is `#placement`'s answer.
    abstract def draw(canvas : Canvas, rect : Rect) : Nil

    # Read this frame's input. `rect` is `#placement`'s answer.
    abstract def update(input : Input, rect : Rect) : Outcome

    # The regions a panel declares while it is open, whether or not a
    # frame has drawn it yet: its box grown by one pixel, under its own
    # name and under the umbrella name every panel shares, in that order.
    # The outline is inside the region rather than on its edge. Nothing
    # for a panel that is an overlay label only (`#region?`).
    def each_region(rect : Rect, & : String, Rect ->) : Nil
      return unless region?
      grown = rect.grow(1)
      yield name, grown
      yield "panel", grown
    end

    # Whether the panel declares regions at all. A panel may cover the
    # frame -- and so be reported as its overlay, so nothing under it
    # reads as drawn -- without promising a region anybody can bind to;
    # burl's icon picker is one (ADR-0024 §10 left it out of the promise
    # list). Overridden rather than asked of the host, because it is a
    # fact about the panel.
    def region? : Bool
      true
    end

    # The name the frame reports as its covering overlay, and the
    # rectangle it covers. The same `#name` as the region: one
    # declaration, so the two cannot disagree.
    def overlay(rect : Rect) : Tuple(String, Rect)
      {name, rect}
    end
  end
end
