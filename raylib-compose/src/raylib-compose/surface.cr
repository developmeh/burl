require "./geometry"
require "./canvas"

module RaylibCompose
  # A pane or strip of the screen: a name, a rectangle, and one draw
  # through the canvas. #571's "Surface protocol (a name, a rect, roles,
  # one paint seam)".
  #
  # The host computes the rectangle and hands it in, every frame
  # (ADR-0047): where a pane goes depends on the host's whole layout --
  # a divider someone dragged, a drawer that opened -- and a surface
  # that placed itself would need all of that. A floating `Panel`
  # carries its own placement instead, because where it goes depends
  # only on the space it floats in (ADR-0048).
  module Surface
    # The surface's region name, which it is declared under for the
    # whole of its rectangle.
    abstract def name : String

    # Paint the surface into `rect`, recording whatever named zones it
    # draws as it draws them.
    abstract def draw(canvas : Canvas, rect : Rect) : Nil

    # The region a surface declares whether or not a frame has drawn it
    # yet: its whole rectangle, under its name.
    def each_region(rect : Rect, & : String, Rect ->) : Nil
      yield name, rect
    end
  end
end
