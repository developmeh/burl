require "./geometry"
require "./role"

module RaylibCompose
  # The one paint seam a panel draws through.
  #
  # A panel is handed a canvas and never a renderer, so nothing a panel
  # does can name one. `RaylibCanvas` is the adapter that turns these
  # calls into raylib's; a spec hands a panel a canvas that writes the
  # calls down instead.
  #
  # **Drawing and recording are one call.** `#outline` both paints a ring
  # and records it as a named region, because a region that is recorded
  # beside its draw rather than by it is the second copy burl's
  # `ThinLines` was written to remove (#250). A canvas decides how to
  # record; the panel only names what it drew.
  abstract class Canvas
    # A filled rectangle.
    abstract def fill(rect : Rect, role : Role) : Nil

    # A 1px ring just inside `rect` -- `ThinLines.each_outline_rect`'s
    # four rectangles -- recorded as a region under `name`, one entry per
    # rectangle filled.
    abstract def outline(name : String, rect : Rect, role : Role) : Nil

    # One line of text with its top-left at `x, y`, `size` pixels high.
    abstract def text(text : String, x : Int32, y : Int32, size : Int32, role : Role) : Nil
  end
end
