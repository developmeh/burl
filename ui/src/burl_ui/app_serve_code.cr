require "raylib-cr/raygui"
require "./app_serve"

module Burl
  module UI
    # The code's half of the running Serve panel (REVIEW 2939): the code and
    # Hide while one shows, else Show a code and, after a request from the
    # network, who asked.
    @[Part("window")]
    class App
      SERVE_SHOW_W     = 130
      SERVE_HIDE_W     = 100
      SERVE_NO_CODE    = "No code showing."
      SERVE_WHO_NEEDS  = "New phones, computers and browsers need one."
      SERVE_ASKED_HINT = "Show a code only if you know who that is."
      SERVE_READ_ALOUD = "Read this code aloud, or hand it to the other machine."
      SERVE_CHANGES    = "It changes every 30 seconds."

      # What the code's half drew this frame, for the manifest.
      @serve_code_drawn : String? = nil
      @serve_asked_drawn : String? = nil
      @serve_code_button : String? = nil
      # A request a scenario pins: the harness cannot make one over the
      # network.
      @serve_asked_pinned : Burl::Serve::Host::CodeAsk? = nil

      # A frame that draws no running panel drew none of it.
      private def serve_code_undrawn! : Nil
        @serve_code_drawn = @serve_asked_drawn = @serve_code_button = nil
      end

      def pin_serve_asked! : Nil
        @serve_asked_pinned = Burl::Serve::Host::CodeAsk.new("192.168.1.77", Time.local(2026, 12, 23, 14, 31, 0))
      end

      def show_serve_code! : Nil
        @serve_host.try(&.gate.show!)
      end

      def hide_serve_code! : Nil
        @serve_host.try(&.gate.hide!)
      end

      private def draw_serve_code(x : Int32, row : Int32, text_w : Int32, host : Burl::Serve::Host) : Int32
        # Clear of the sign button above.
        row += SERVE_PANEL_PAD // 2
        left = x + SERVE_PANEL_PAD
        gate = host.gate
        return draw_serve_no_code(left, row, text_w, host) unless gate.showing?

        code_line = serve_code_line(gate)
        @serve_code_target = gate.code
        @serve_code_rect = serve_hit_rect(left, row, code_line)
        draw_text(code_line, left, row, MENU_FONT_SIZE,
          serve_hot?(@serve_code_rect) ? Palette.link : Palette.text)
        @serve_code_drawn = code_line
        redraw_next_wall_second
        if gate.on_demand?
          serve_code_button(left + text_w - SERVE_HIDE_W, row, SERVE_HIDE_W, "Hide", "serve-hide-code")
        end
        row += SERVE_LINE_H + SERVE_PANEL_PAD // 2
        if asked = host.phone_asked_sentence("this code")
          @serve_asked_drawn = asked
          row = draw_serve_note(left, row, text_w, asked, Palette.muted)
        end

        lines = [SERVE_READ_ALOUD, SERVE_CHANGES]
        gate.showing_seconds_left.try { |seconds| lines << serve_shows_line(seconds) }
        lines.each { |text| row = draw_serve_note(left, row, text_w, text, Palette.muted) }
        row
      end

      private def draw_serve_no_code(left : Int32, row : Int32, text_w : Int32, host : Burl::Serve::Host) : Int32
        @serve_code_target = nil
        @serve_code_rect = nil
        serve_code_button(left, row, SERVE_SHOW_W, "Show a code", "serve-show-code")
        @serve_code_drawn = SERVE_NO_CODE
        draw_text(SERVE_NO_CODE, left + SERVE_SHOW_W + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.text)
        row += SERVE_CONTROL_H + SERVE_PANEL_PAD // 2
        row = draw_serve_note(left, row, text_w, SERVE_WHO_NEEDS, Palette.muted)
        if asked = @serve_asked_pinned || host.code_asked
          line = serve_asked_line(asked)
          @serve_asked_drawn = line
          row = draw_serve_note(left, row, text_w, line, Palette.remark)
          row = draw_serve_note(left, row, text_w, SERVE_ASKED_HINT, Palette.muted)
        end
        row
      end

      private def serve_code_button(left : Int32, row : Int32, width : Int32, label : String, action : String) : Nil
        rect = Raylib::Rectangle.new(x: left.to_f32, y: (row - 3).to_f32,
          width: width.to_f32, height: SERVE_CONTROL_H.to_f32)
        @serve_code_button = label
        @actions[action].call if Raygui.button(rect, label) != 0
      end

      private def draw_serve_note(left : Int32, row : Int32, text_w : Int32, text : String, color : Raylib::Color) : Int32
        Footer.wrap(text, text_w, SERVE_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          draw_text(line, left, row, MENU_FONT_SIZE, color)
          row += SERVE_LINE_H
        end
        row
      end

      def serve_shows_line(seconds : Int32) : String
        minutes = (seconds / 60.0).ceil.to_i
        "Shows for #{minutes} more #{minutes == 1 ? "minute" : "minutes"}, then no code works."
      end

      def serve_asked_line(asked : Burl::Serve::Host::CodeAsk) : String
        "#{asked.address} wants to connect, asked at #{asked.at.to_local.to_s("%H:%M")}."
      end
    end
  end
end
