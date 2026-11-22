# burl-router: the window beside the router service (plan 1629, ROUTER-4;
# ADR-0058). It lists the notebooks the router serves, by asking the
# service over its control socket. It is built from burl-ui's theme,
# palette, chrome and fonts and the two widget shards, and it names
# neither `App` nor the serve tree nor the service's own side:
# `router_require_spec.cr` reads this file and `burl_ui/router_*.cr` and
# fails when one of them reaches any of those (ADR-0034 §6, amended
# 2026-11-21; ADR-0058).
#
# Two variables make it drawable by a script, and nothing else does:
# `BURL_ROUTER_FIXTURE` names a JSON state to draw instead of asking a
# service, and `BURL_ROUTER_SCREENSHOT` names a PNG to write after
# `BURL_ROUTER_FRAMES` frames (default 3) at `BURL_ROUTER_WINDOW`
# (`WxH`, default 840x560), then exit. They are for `ui/spec/render/router/`.
#
# A frame read back uniformly black is drawn and read again, up to `BLACK_CAPTURES` times, each
# re-capture on stderr (router-render-black: an AWS box once returned one under load). `BURL_ROUTER_TEST_BLACK`
# (a count, or `always`) makes that many capture attempts really draw black, so the harness can test
# the re-capture and the refusal to hide a drawing that is black every time.
require "raylib-cr"
require "raylib-cr/raygui"
require "raylib-widgets/button"
require "raylib-compose"
require "burl-backend/burl"
require "./burl_ui/settings"
require "./burl_ui/theme"
require "./burl_ui/palette"
require "./burl_ui/chrome"
require "./burl_ui/fonts"
require "./burl_ui/router_state"
require "./burl_ui/router_draw"

module Burl
  module UI
    module RouterWindow
      TITLE          = "burl router"
      DEFAULT_WINDOW = {840, 560}
      # How often the window asks the service again.
      REFRESH = 2.seconds
      # How many times a capture that reads back uniformly black is taken again before it is kept.
      BLACK_CAPTURES = 5

      # The person's chosen scheme, as `App#settings_theme` resolves it, so
      # the window is drawn in the palette they picked for burl-ui.
      def self.theme(settings : Settings) : Theme
        id = settings.theme
        return Theme.find?(id) || Theme.default unless id == Theme::CUSTOM_ID
        Theme.restore(settings.custom_theme_parent, settings.custom_theme_hexes,
          settings.custom_theme_burl01_hex, settings.custom_theme_burl02_hex,
          settings.custom_theme_behaviour)
      end

      def self.window_size : {Int32, Int32}
        if (spec = ENV["BURL_ROUTER_WINDOW"]?) && (m = spec.match(/\A(\d+)x(\d+)\z/))
          {m[1].to_i, m[2].to_i}
        else
          DEFAULT_WINDOW
        end
      end

      # `BURL_ROUTER_TEST_BLACK`: how many capture attempts draw black on purpose; `always` is every one.
      private def self.test_black : Int32
        case value = ENV["BURL_ROUTER_TEST_BLACK"]?.presence
        when nil      then 0
        when "always" then Int32::MAX
        else               value.to_i? || 0
        end
      end

      # True when every pixel of the image is 0,0,0: a frame no router drawing is, since its background
      # is never black.
      def self.uniformly_black?(image : Raylib::Image) : Bool
        colors = Raylib.load_image_colors(image)
        count = image.width * image.height
        black = count.times.all? { |i| c = colors[i]; c.r == 0 && c.g == 0 && c.b == 0 }
        Raylib.unload_image_colors(colors)
        black
      end

      def self.run : Nil
        fixture = ENV["BURL_ROUTER_FIXTURE"]?.presence
        shot = ENV["BURL_ROUTER_SCREENSHOT"]?.presence
        shot_frames = (ENV["BURL_ROUTER_FRAMES"]?.try(&.to_i?) || 3)
        # A fixture is a fact a script states: the default scheme, not the
        # person's, so a golden does not depend on whose settings it ran under.
        scheme = fixture ? Theme.default : theme(Settings.load)
        source : Source = fixture ? FixtureSource.new(fixture) : ServiceSource.new
        width, height = window_size
        # The PNG is written beside where it is named, by basename, as
        # `burl-ui`'s screenshot is.
        Dir.cd(File.dirname(shot)) if shot
        # A test knob: no window shown. The capture must not depend on one
        # (ui/spec/router-render/run.sh's hidden-window control).
        Raylib.set_config_flags(Raylib::ConfigFlags::WindowHidden.value) if ENV["BURL_ROUTER_HIDDEN"]?.presence
        Raylib.init_window(width, height, TITLE)
        Raylib.set_target_fps(60)
        Palette.current = scheme
        regular = Fonts.load
        faces = Faces.new(regular, Fonts.load_bold || regular, Fonts.load_mono || regular)
        buttons = Draw::Buttons.new
        state = source.state
        asked = Time.instant
        frames = 0
        # Capture attempts so far, and how many of the first are forced black (a test knob).
        attempts = 0
        forced_black = test_black
        until Raylib.close_window?
          if !fixture && Time.instant - asked >= REFRESH
            state = source.state
            asked = Time.instant
          end
          Raylib.begin_drawing
          if shot && frames + 1 >= shot_frames && attempts < forced_black
            Raylib.clear_background(Raylib::BLACK)
          else
            Draw.frame(state, width, height, faces, buttons)
          end
          Raylib.end_drawing
          frames += 1
          if shot && frames >= shot_frames
            attempts += 1
            image = Raylib.load_image_from_screen
            black = uniformly_black?(image)
            if black && attempts < BLACK_CAPTURES
              STDERR.puts "burl-router: black capture #{attempts} of #{BLACK_CAPTURES}, drawing again"
              Raylib.unload_image(image)
              next
            end
            STDERR.puts "burl-router: still black after #{attempts} captures" if black
            Raylib.export_image?(image, File.basename(shot))
            Raylib.unload_image(image)
            break
          end
        end
        Raylib.close_window
      end
    end
  end
end

Burl::UI::RouterWindow.run
