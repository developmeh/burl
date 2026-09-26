require "raylib-cr"
require "./canvas"
require "./input"
require "./thin_lines"

# The renderer adapter: the one file in this shard that may name a raylib
# type (#571). Everything else in `src/raylib-compose/` is plain Crystal, and
# `raylib-compose.cr` does not require this file, so a consumer that wants
# the protocol without raylib -- a spec binary, say -- never links it.
# `nix/arch/layering-check.sh` holds the rule.
module RaylibCompose
  # A `Canvas` that paints with raylib.
  #
  # Every call is the raylib call the consumer made before the kit
  # existed, in the same order with the same arguments, because a
  # consumer's goldens were recorded from those calls (ADR-0046). In
  # particular `#outline` fills `ThinLines`' four rectangles with
  # `draw_rectangle`, never `draw_rectangle_lines`, which rasterises its
  # corners differently per framebuffer (#326).
  class RaylibCanvas < Canvas
    # `colour` resolves a role against the live scheme and is asked on
    # every call, so a theme edit shows on the next frame. `record` is
    # where a named rectangle goes; the consumer owns the list.
    def initialize(@font : Raylib::Font, @spacing : Float32,
                   @colour : Role -> Raylib::Color,
                   @record : String, Rect -> Nil)
    end

    def fill(rect : Rect, role : Role) : Nil
      Raylib.draw_rectangle(rect.x, rect.y, rect.w, rect.h, @colour.call(role))
    end

    # All four fills, then all four records, which is the order burl's
    # `draw_thin_outline` followed by `record_thin_outline` produced.
    def outline(name : String, rect : Rect, role : Role) : Nil
      colour = @colour.call(role)
      ThinLines.each_outline_rect(rect.x, rect.y, rect.w, rect.h) do |rx, ry, rw, rh|
        Raylib.draw_rectangle(rx, ry, rw, rh, colour)
      end
      ThinLines.each_outline_rect(rect.x, rect.y, rect.w, rect.h) do |rx, ry, rw, rh|
        @record.call(name, Rect.new(rx, ry, rw, rh))
      end
    end

    def text(text : String, x : Int32, y : Int32, size : Int32, role : Role) : Nil
      Raylib.draw_text_ex(@font, text,
        Raylib::Vector2.new(x: x.to_f32, y: y.to_f32),
        size.to_f32, @spacing, @colour.call(role))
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
