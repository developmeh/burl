require "./geometry"
require "./role"

module RaylibCompose
  # The one paint seam a surface draws through.
  #
  # A surface is handed a canvas and never a renderer, so nothing a
  # surface does can name one. `RaylibCanvas` is the adapter that turns
  # these calls into raylib's; a spec hands a surface a canvas that
  # writes the calls down instead.
  #
  # **Drawing and recording are one call wherever there is ink.**
  # `#outline` and `#hrule` both paint and record under a name, because a
  # region recorded beside its draw rather than by it is the second copy
  # burl's `ThinLines` was written to remove (#250). `#record` alone is
  # for a zone that is a band around ink the surface drew by other calls
  # -- a text field's strip, say -- and so has no single draw to be.
  abstract class Canvas
    # A filled rectangle.
    abstract def fill(rect : Rect, role : Role) : Nil

    # A 1px ring just inside `rect` -- `ThinLines.each_outline_rect`'s
    # four rectangles -- recorded as a region under `name`, one entry per
    # rectangle filled.
    abstract def outline(name : String, rect : Rect, role : Role) : Nil

    # A 1px horizontal rule at `y`, `w` wide from `x`, recorded under
    # `name`. Nothing is drawn or recorded when `w` is not positive.
    abstract def hrule(name : String, x : Int32, y : Int32, w : Int32, role : Role) : Nil

    # One line of text with its top-left at `x, y`, `size` pixels high.
    abstract def text(text : String, x : Int32, y : Int32, size : Int32, role : Role) : Nil

    # How wide `#text` would draw `text` at `size`, in whole pixels.
    # A surface lays out with this and nothing else, so its layout and
    # its ink come from one font path.
    abstract def measure(text : String, size : Int32) : Int32

    # Record `rect` as a region under `name` without drawing anything.
    abstract def record(name : String, rect : Rect) : Nil

    # A push button labelled `label` at `size`, recorded under `name`
    # first. True on the frame it is clicked.
    #
    # On the canvas rather than beside it because an immediate-mode
    # button is its own drawing and its own hit test in one call: there
    # is no way to draw one without asking whether it fired.
    abstract def button(name : String, rect : Rect, label : String, size : Int32) : Bool
  end
end
