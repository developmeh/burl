require "raylib-cr"

module Burl
  module UI
    module RouterWindow
      # What `Draw` and `PairsDraw` both draw and measure with. Each takes
      # these with `extend`.
      module Shapes
        # A one-pixel box outline as four rectangles, which is what burl-ui's
        # `App#draw_thin_outline` is and why: a rotated or line primitive is
        # not pixel-exact across drivers (`ui/gl-primitive-check.sh`).
        private def outline(x : Int32, y : Int32, w : Int32, h : Int32, color : Raylib::Color) : Nil
          Raylib.draw_rectangle(x, y, w, 1, color)
          Raylib.draw_rectangle(x, y + h - 1, w, 1, color)
          Raylib.draw_rectangle(x, y, 1, h, color)
          Raylib.draw_rectangle(x + w - 1, y, 1, h, color)
        end

        private def width_of(face : Raylib::Font, text : String, size : Int32) : Int32
          Raylib.measure_text_ex(face, text, size.to_f32, 1_f32).x.to_i
        end

        # `text` broken into lines no wider than `max` pixels, at spaces.
        private def wrap(text : String, max : Int32, face : Raylib::Font, size : Int32) : Array(String)
          lines = [] of String
          current = ""
          text.split(' ').each do |word|
            candidate = current.empty? ? word : "#{current} #{word}"
            if width_of(face, candidate, size) > max && !current.empty?
              lines << current
              current = word
            else
              current = candidate
            end
          end
          lines << current unless current.empty?
          lines
        end
      end
    end
  end
end
