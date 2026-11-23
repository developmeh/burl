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
# (`WxH`, default 840x560), then exit. They are for `ui/spec/router-render/`. A fixture may also
# carry a `form` object (path, name, error, focus), which draws the attach form open.
#
# A frame read back uniformly black is drawn and read again, up to `BLACK_CAPTURES` times, each
# re-capture on stderr (router-render-black: an AWS box once returned one under load). `BURL_ROUTER_TEST_BLACK`
# (a count, or `always`) makes that many capture attempts really draw black, so the harness can test
# the re-capture and the refusal to hide a drawing that is black every time.
require "raylib-cr"
require "raylib-cr/raygui"
require "raylib-cr/rlgl"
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
require "./burl_ui/router_form"
require "./burl_ui/router_start"
require "./burl_ui/router_input"
require "./burl_ui/clipboard"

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

      # How many times the window is opened before it gives up on GL making its textures (see `open_window`).
      TEXTURE_TRIES = 5

      # `BURL_ROUTER_TEST_TEXTURE`: how many starts are treated as having lost a texture (a test knob).
      private def self.test_texture : Int32
        ENV["BURL_ROUTER_TEST_TEXTURE"]?.try(&.to_i?) || 0
      end

      # Every texture the window draws with exists: the default font's and the three faces'.
      private def self.textures_ready?(faces : Faces) : Bool
        [Raylib.get_font_default, faces.regular, faces.bold, faces.mono].all? { |font| font.texture.id != 0 }
      end

      # The window: its size, where a screenshot is written, the test knob that hides it, the clipboard,
      # the keys raylib would quit on, the palette and the three faces.
      #
      # About one start in a hundred, GL could not create a texture ("WARNING: TEXTURE: Failed to load
      # texture" on the log): the fonts had none, and every frame after was black however often it was
      # drawn again (router-render-black-3; a screenshot read again cannot recover from it). So the
      # textures are checked once the faces are loaded, and the window is closed and opened again, up to
      # `TEXTURE_TRIES` times, each said on stderr; if none gets them the program says so and exits
      # non-zero, which is a clearer answer than a black window.
      private def self.open_window(shot : String?, scheme : Theme) : {Int32, Int32, Faces}
        width, height = window_size
        Dir.cd(File.dirname(shot)) if shot
        Raylib.set_config_flags(Raylib::ConfigFlags::WindowHidden.value) if ENV["BURL_ROUTER_HIDDEN"]?.presence
        lost = test_texture
        TEXTURE_TRIES.times do |tried|
          Raylib.init_window(width, height, TITLE)
          Clipboard.install!
          # raylib quits on Escape by default, and Escape is the form's Cancel (REVIEW 1647): off, with
          # the loop quitting on Escape when no form is open.
          Raylib.set_exit_key(Raylib::KeyboardKey::Null.to_i)
          Raylib.set_target_fps(60)
          Palette.current = scheme
          regular = Fonts.load
          faces = Faces.new(regular, Fonts.load_bold || regular, Fonts.load_mono || regular)
          return {width, height, faces} if tried >= lost && textures_ready?(faces)
          if tried + 1 < TEXTURE_TRIES
            STDERR.puts "burl-router: GL could not create a texture (start #{tried + 1} of #{TEXTURE_TRIES}), reopening the window"
            Raylib.close_window
            sleep 200.milliseconds
          end
        end
        STDERR.puts "burl-router: GL could not create a texture after #{TEXTURE_TRIES} starts; not drawing a window that would be black"
        exit 1
      end

      # One screenshot attempt, read back from the window. True when it is final and written; false when
      # it came back uniformly black and the frame is to be drawn and read again (up to `BLACK_CAPTURES`
      # captures, each re-capture said on stderr; the last, still black, is kept and says so).
      private def self.capture!(path : String, attempts : Int32, taken : Raylib::Image? = nil) : Bool
        image = taken || Raylib.load_image_from_screen
        black = uniformly_black?(image)
        if black && attempts < BLACK_CAPTURES
          STDERR.puts "burl-router: black capture #{attempts} of #{BLACK_CAPTURES}, drawing again"
          Raylib.unload_image(image)
          return false
        end
        STDERR.puts "burl-router: still black after #{attempts} captures" if black
        Raylib.export_image?(image, File.basename(path))
        Raylib.unload_image(image)
        true
      end

      # "Start the service now": a click starts `burl-backend router` as its own process, and while it is
      # starting each frame looks at how it is going (`StartAttempt#poll`): up, ended, or out of time.
      private def self.drive_start(attempt : StartAttempt?, proc : Process?, state : State, buttons : Draw::Buttons,
                                   launcher : ServiceLauncher) : {StartAttempt?, Process?}
        clicked = Raylib.mouse_button_pressed?(Raylib::MouseButton::Left.to_i)
        if !state.running && clicked && buttons.start.enabled? && buttons.start.hit?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          begin
            return {StartAttempt.starting, launcher.start}
          rescue ex : ServiceLauncher::Missing | File::Error | IO::Error
            return {StartAttempt.failed(ex.message.to_s), nil}
          end
        end
        return {attempt, proc} unless attempt
        # Crystal reaps a child from a fiber, and this loop only ever blocks in raylib, so without a yield
        # `terminated?` stays false for a service that has already exited (the real-display pass saw the
        # window sit on "Starting..." after the service had refused and gone).
        Fiber.yield
        exited = launcher.exit_status.try { |status| "burl-backend stopped (exit #{status.exit_code}): #{launcher.last_line}" }
        {attempt.poll(state.running, exited), proc}
      end

      # One frame of input for a window that talks to a service: a click on a button or a field, and
      # the keys into the attach form. Returns the form (nil once it is closed) and whether the list
      # should be asked for again now, because an attach just went through. A service that is gone
      # closes the form: there is nothing to attach to.
      private def self.interact(form : AttachForm?, state : State, buttons : Draw::Buttons,
                                client : Burl::Router::Control::Client) : {AttachForm?, Bool}
        return {nil, false} unless state.running
        mx = Raylib.get_mouse_x
        my = Raylib.get_mouse_y
        clicked = Raylib.mouse_button_pressed?(Raylib::MouseButton::Left.to_i)
        if form.nil?
          return {AttachForm.new, false} if clicked && buttons.attach.enabled? && buttons.attach.hit?(mx, my)
          return {nil, false}
        end
        if clicked
          return {nil, false} if buttons.cancel.hit?(mx, my)
          return submit(form, client) if buttons.submit.hit?(mx, my)
          form.focus = AttachForm::FOCUS_PATH if inside?(buttons.path_box, mx, my)
          form.focus = AttachForm::FOCUS_NAME if inside?(buttons.name_box, mx, my)
        end
        case Input.form_keys(form)
        in .submit? then submit(form, client)
        in .cancel? then {nil, false}
        in .none?   then {form, false}
        end
      end

      private def self.submit(form : AttachForm, client : Burl::Router::Control::Client) : {AttachForm?, Bool}
        form.submit! { |args| client.call("attach", args) } ? {nil, true} : {form, false}
      end

      private def self.inside?(box : {Int32, Int32, Int32, Int32}, px : Int32, py : Int32) : Bool
        x, y, w, h = box
        px >= x && px < x + w && py >= y && py < y + h
      end

      def self.run : Nil
        fixture = ENV["BURL_ROUTER_FIXTURE"]?.presence
        shot = ENV["BURL_ROUTER_SCREENSHOT"]?.presence
        shot_frames = (ENV["BURL_ROUTER_FRAMES"]?.try(&.to_i?) || 3)
        # A fixture is a fact a script states: the default scheme, not the
        # person's, so a golden does not depend on whose settings it ran under.
        scheme = fixture ? Theme.default : theme(Settings.load)
        fixture_source = fixture ? FixtureSource.new(fixture) : nil
        source : Source = fixture_source || ServiceSource.new
        width, height, faces = open_window(shot, scheme)
        buttons = Draw::Buttons.new
        state = source.state
        # The attach form of frame router-2, while it is open: a scenario states it in its
        # fixture, and a person opens it with the button. The control socket is the same
        # one the list is read from.
        client = Burl::Router::Control::Client.new
        form : AttachForm? = fixture_source.try(&.form)
        # "Start the service now": what the window knows while it waits for a service it started.
        attempt : StartAttempt? = fixture_source.try(&.start)
        proc : Process? = nil
        launcher = ServiceLauncher.new
        asked = Time.instant
        frames = 0
        # Capture attempts so far, and how many of the first are forced black (a test knob).
        attempts = 0
        forced_black = test_black
        until Raylib.close_window?
          if !fixture && Time.instant - asked >= (attempt.try(&.starting?) ? 0.5.seconds : REFRESH)
            state = source.state
            asked = Time.instant
          end
          unless fixture
            break if form.nil? && Raylib::KeyboardKey::Escape.pressed?
            form, refresh = interact(form, state, buttons, client)
            if refresh
              state = source.state
              asked = Time.instant
            end
            attempt, proc = drive_start(attempt, proc, state, buttons, launcher)
          end
          capturing = shot && frames + 1 >= shot_frames
          taken : Raylib::Image? = nil
          Raylib.begin_drawing
          if capturing && attempts < forced_black
            Raylib.clear_background(Raylib::BLACK)
          else
            Draw.frame(state, width, height, faces, buttons, form, attempt)
          end
          # The frame is read here, before the swap. What the window holds after `end_drawing` is the back
          # buffer, which GL leaves undefined once it has been swapped, so reading it there can return a
          # blank frame (router-render-black-3: five black draws running was seen under load). Reading it
          # before the swap is defined behavior and gives the same pixels, which the goldens show.
          if capturing
            RLGL.draw_render_batch_active
            taken = Raylib.load_image_from_screen
          end
          Raylib.end_drawing
          frames += 1
          if shot && frames >= shot_frames
            attempts += 1
            next unless capture!(shot, attempts, taken)
            break
          end
        end
        Raylib.close_window
      end
    end
  end
end

Burl::UI::RouterWindow.run
