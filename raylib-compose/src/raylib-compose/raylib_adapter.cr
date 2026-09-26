require "raylib-cr"
require "raylib-cr/raygui"
require "./canvas"
require "./input"
require "./thin_lines"

# The renderer adapter: the one file in this shard that may name a raylib
# type (#571). Everything else in `src/raylib-compose/` is plain Crystal,
# and `raylib-compose.cr` does not require this file, so a consumer that
# wants the protocol without raylib -- a spec binary, say -- never links
# it. `nix/arch/layering-check.sh` holds the rule.
module RaylibCompose
  # A `Canvas` that paints with raylib.
  #
  # Every call is the raylib call the consumer made before the kit
  # existed, in the same order with the same arguments, because a
  # consumer's goldens were recorded from those calls (ADR-0046). In
  # particular `#outline` and `#hrule` fill `ThinLines`' rectangles with
  # `draw_rectangle`, never a GL line primitive, which rasterises
  # differently per framebuffer (#326, #329).
  class RaylibCanvas < Canvas
    # What the consumer supplies: its font, its colours, its region list
    # and its measurement.
    #
    # An interface rather than five procs, on burl's own argument for
    # its Clay target (`App`'s `clay_draw_text`): the thing this seam
    # must never become is a second text pipeline, and a proc parameter
    # makes the shortest thing to pass a raw raylib closure. Here the
    # host names one method per question, and burl's answers are the
    # methods its own drawing already calls. Every method is asked on
    # every call, so a font reload or a theme edit shows on the next
    # frame.
    module Host
      abstract def kit_font : Raylib::Font
      abstract def kit_text_spacing : Float32
      abstract def kit_colour(role : Role) : Raylib::Color
      abstract def kit_record(name : String, rect : Rect) : Nil
      abstract def kit_measure(text : String, size : Int32) : Int32
    end

    def initialize(@host : Host)
    end

    def fill(rect : Rect, role : Role) : Nil
      Raylib.draw_rectangle(rect.x, rect.y, rect.w, rect.h, @host.kit_colour(role))
    end

    # All four fills, then all four records, which is the order burl's
    # `draw_thin_outline` followed by `record_thin_outline` produced.
    def outline(name : String, rect : Rect, role : Role) : Nil
      colour = @host.kit_colour(role)
      ThinLines.each_outline_rect(rect.x, rect.y, rect.w, rect.h) do |rx, ry, rw, rh|
        Raylib.draw_rectangle(rx, ry, rw, rh, colour)
      end
      ThinLines.each_outline_rect(rect.x, rect.y, rect.w, rect.h) do |rx, ry, rw, rh|
        @host.kit_record(name, Rect.new(rx, ry, rw, rh))
      end
    end

    # The fill, then the record: burl's `draw_hrule` then `record_hrule`.
    def hrule(name : String, x : Int32, y : Int32, w : Int32, role : Role) : Nil
      return unless r = ThinLines.hrule_rect(x, y, w)
      Raylib.draw_rectangle(r[0], r[1], r[2], r[3], @host.kit_colour(role))
      @host.kit_record(name, Rect.new(r[0], r[1], r[2], r[3]))
    end

    def text(text : String, x : Int32, y : Int32, size : Int32, role : Role) : Nil
      Raylib.draw_text_ex(@host.kit_font, text,
        Raylib::Vector2.new(x: x.to_f32, y: y.to_f32),
        size.to_f32, @host.kit_text_spacing, @host.kit_colour(role))
    end

    def measure(text : String, size : Int32) : Int32
      @host.kit_measure(text, size)
    end

    def record(name : String, rect : Rect) : Nil
      @host.kit_record(name, rect)
    end

    # A real `Raygui.button`. raygui sizes its text from a global style
    # property rather than from the font it was handed, and that default
    # is 10px, so the size is set on every call: other controls set it
    # to other values on frames they draw.
    def button(name : String, rect : Rect, label : String, size : Int32) : Bool
      @host.kit_record(name, rect)
      Raygui.set_style(Raygui::Control::Default.value,
        Raygui::DefaultProperty::TextSize.value, size)
      bounds = Raylib::Rectangle.new(x: rect.x.to_f32, y: rect.y.to_f32,
        width: rect.w.to_f32, height: rect.h.to_f32)
      Raygui.button(bounds, label) != 0
    end
  end

  # This frame's `Input`, read from raylib's per-frame state. Every read
  # is a query of state raylib already polled, so reading all of them is
  # the same as reading the ones a panel happens to look at.
  #
  # That "non-consuming" is a property of raylib's C API, not something
  # this kit arranges, and it was read rather than assumed because the
  # bindings are 5.x over raylib 6.0. raylib 6.0's `src/rcore.c` (the
  # flake's `nixpkgs#raylib.src`): `IsKeyPressed`, `IsMouseButtonPressed`,
  # `GetMouseWheelMove`, `GetMouseX` and `GetMouseY` each only read
  # `CORE.Input` and write nothing. raylib-cr at `efaf862` binds
  # `KeyboardKey#pressed?` and `MouseButton#pressed?` to `IsKeyPressed`
  # and `IsMouseButtonPressed`, not the `...Repeat` variants. A binding
  # change that swapped either would change what a panel sees.
  module RaylibInput
    def self.poll : Input
      Input.new(
        escape_pressed: Raylib::KeyboardKey::Escape.pressed?,
        left_pressed: Raylib::MouseButton::Left.pressed?,
        wheel: Raylib.get_mouse_wheel_move,
        mouse_x: Raylib.get_mouse_x,
        mouse_y: Raylib.get_mouse_y,
      )
    end
  end
end
