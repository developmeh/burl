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
require "./burl_ui/router_pairs"
require "./burl_ui/clipboard"
require "./burl_ui/version"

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
      private def self.drive_start(panels : Panels, state : State, buttons : Draw::Buttons, launcher : ServiceLauncher) : Nil
        clicked = Raylib.mouse_button_pressed?(Raylib::MouseButton::Left.to_i)
        if !state.running && clicked && buttons.start.enabled? && buttons.start.hit?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          begin
            launcher.start
            panels.attempt = StartAttempt.starting
          rescue ex : ServiceLauncher::Missing | File::Error | IO::Error
            panels.attempt = StartAttempt.failed(ex.message.to_s)
          end
          return
        end
        return unless attempt = panels.attempt
        # Crystal reaps a child from a fiber, and this loop only ever blocks in raylib, so without a yield
        # `terminated?` stays false for a service that has already exited (the real-display pass saw the
        # window sit on "Starting..." after the service had refused and gone).
        Fiber.yield
        exited = launcher.exit_status.try { |status| "burl-backend stopped (exit #{status.exit_code})#{launcher.last_line.try { |line| ": #{line}" }}" }
        panels.attempt = attempt.poll(state.running, exited)
      end

      # A restart to apply the LAN choice (`RestartAttempt`): each frame looks at how it is going, starts the service
      # itself when nothing brought it back, and shows a failure where the service's start failures are shown.
      private def self.drive_restart(panels : Panels, state : State, launcher : ServiceLauncher) : Nil
        return unless restart = panels.restart
        step = restart.poll(state.running)
        panels.restart = step.attempt
        if (failed = step.attempt) && failed.failed?
          panels.attempt = StartAttempt.failed(failed.message.to_s)
          panels.restart = nil
        end
        return unless step.launch
        begin
          launcher.start
          panels.attempt = StartAttempt.starting
        rescue ex : ServiceLauncher::Missing | File::Error | IO::Error
          panels.attempt = StartAttempt.failed(ex.message.to_s)
        end
      end

      # Tells the service to stop, which a restart begins with. A service not started in a way that can be stopped
      # from the socket refuses, in words, and nothing is restarted.
      private def self.begin_restart(panels : Panels, client : Burl::Router::Control::Client) : Nil
        client.call("stop")
        panels.lan_error = nil
        panels.restart = RestartAttempt.new(Time.instant)
      rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
        panels.lan_error = ex.message.to_s
      end

      # One frame of input for a window that talks to a service: a click on a button, a row or a field, and
      # the keys into the attach form. Returns whether the list should be asked for again now, because an
      # attach or a detach just went through. A service that is gone closes whatever is open: there is
      # nothing to attach to or detach from.
      private def self.interact(panels : Panels, state : State, buttons : Draw::Buttons,
                                client : Burl::Router::Control::Client) : Bool
        unless state.running
          panels.form = nil
          panels.dialog = nil
          panels.pairs = nil
          panels.selected = nil
          return false
        end
        mx = Raylib.get_mouse_x
        my = Raylib.get_mouse_y
        clicked = Raylib.mouse_button_pressed?(Raylib::MouseButton::Left.to_i)
        panels.selected = nil unless panels.selected.try { |name| state.entries.any? { |entry| entry.name == name } }
        panels.pairs = nil unless panels.pairs.try { |page| state.entries.any? { |entry| entry.name == page.name } }
        if dialog = panels.dialog
          return interact_dialog(panels, dialog, buttons, client, mx, my, clicked)
        end
        if form = panels.form
          return interact_form(panels, form, buttons, client, mx, my, clicked)
        end
        if page = panels.pairs
          return interact_pairs(panels, page, state, buttons, client, mx, my, clicked)
        end
        # The list scrolls when its cards do not fit (bug ROUTERSCROLL): the wheel, Page Up and Page Down, and
        # the bar, whose press is its own and selects no row.
        panels.scroll_list!(Raylib.get_mouse_wheel_move, key_or_repeat?(Raylib::KeyboardKey::PageUp),
          key_or_repeat?(Raylib::KeyboardKey::PageDown), Draw::ROW_H + Draw::ROW_GAP)
        panels.list_bar.update(panels.list, mx, my, clicked, Raylib.mouse_button_down?(Raylib::MouseButton::Left.to_i))
        return false if panels.list_bar.dragging?
        return false unless clicked
        if buttons.attach.enabled? && buttons.attach.hit?(mx, my)
          panels.form = AttachForm.new
        elsif buttons.detach.enabled? && buttons.detach.hit?(mx, my)
          selected = state.entries.find { |entry| entry.name == panels.selected }
          panels.dialog = selected.try { |entry| DetachDialog.for(entry) }
        elsif buttons.pairings.enabled? && buttons.pairings.hit?(mx, my)
          selected = state.entries.find { |entry| entry.name == panels.selected }
          panels.pairs = selected.try { |entry| PairsPage.read(entry, client, panels.jobs) }
        elsif state.status && inside?(buttons.lan_tick, mx, my)
          # The tick: flip the saved choice; the next `status` shows it, and "Restart the service" appears.
          panels.lan_error = LanChoice.for(state.status.not_nil!).submit! { |args| client.call("set-lan", args) }
          return true
        elsif state.status.try { |status| LanChoice.for(status).pending? } && buttons.restart.enabled? && buttons.restart.hit?(mx, my)
          begin_restart(panels, client)
        elsif buttons.copy.enabled? && buttons.copy.hit?(mx, my)
          # The address someone types to reach the selected notebook, from where the service listens.
          entry = state.entries.find { |candidate| candidate.name == panels.selected }
          RaylibWidgets::Clipboard.write(state.status.not_nil!.url_for(entry.address)) if entry
        else
          # A click on a row selects it (again, to let go); a click anywhere else lets go.
          hit = buttons.row_boxes.find { |_, x, y, w, h| inside?({x, y, w, h}, mx, my) }
          panels.selected = hit && panels.selected != hit[0] ? hit[0] : nil
        end
        false
      end

      private def self.interact_dialog(panels : Panels, dialog : DetachDialog, buttons : Draw::Buttons,
                                       client : Burl::Router::Control::Client, mx : Int32, my : Int32, clicked : Bool) : Bool
        return false unless clicked
        if buttons.detach_cancel.hit?(mx, my)
          panels.dialog = nil
        elsif buttons.detach_go.hit?(mx, my)
          if dialog.submit! { |name| client.call("detach", {"name" => name}) }
            panels.dialog = nil
            panels.pairs = nil
            panels.selected = nil
            return true
          end
        end
        false
      end

      # The pairings page (frame router-4s): back to the list, Detach, Show a code, the code's Copy and Hide (plan
      # 2583, PF3), and for each waiting request, a device's or a browser's (PF5), Allow or Reject, for each browser
      # signed in Sign out (PF5), for each key Stop or Start and Remove link, whose confirmation (frame router-7) takes
      # the clicks while it is open, as the Held forks page does, and Sign this computer's key (plan 2745, HK6e), which
      # only starts its job. A button of the page is pressed when the mouse goes down and comes up on it. A press the
      # service does not allow leaves its sentence on the page. Returns whether the list should be asked for again now,
      # because a link or a request just changed what it says.
      private def self.interact_pairs(panels : Panels, page : PairsPage, state : State, buttons : Draw::Buttons,
                                      client : Burl::Router::Control::Client, mx : Int32, my : Int32, clicked : Bool) : Bool
        hits = buttons.pairs_hits
        if held = page.held
          return clicked && interact_held(held, page, hits, client, mx, my)
        end
        if removing = page.removing
          return clicked && interact_removing(removing, page, hits, client, mx, my)
        end
        page.scroll!(Raylib.get_mouse_wheel_move, key_or_repeat?(Raylib::KeyboardKey::PageUp),
          key_or_repeat?(Raylib::KeyboardKey::PageDown))
        page.scroll_bar.update(page.scroll, mx, my, clicked, Raylib.mouse_button_down?(Raylib::MouseButton::Left.to_i))
        return false unless page.press?(hits.at(mx, my), clicked, Raylib.mouse_button_released?(Raylib::MouseButton::Left.to_i))
        if PairsHits.inside?(hits.back, mx, my)
          panels.pairs = nil
        elsif PairsHits.inside?(hits.detach, mx, my)
          entry = state.entries.find { |candidate| candidate.name == page.name }
          panels.dialog = entry.try { |found| DetachDialog.for(found) }
        elsif PairsHits.inside?(hits.copy_code, mx, my)
          RaylibWidgets::Clipboard.write(page.code)
        elsif PairsHits.inside?(hits.show_code, mx, my)
          page.show_code!(client)
        elsif PairsHits.inside?(hits.hide_code, mx, my)
          page.hide_code!(client)
        elsif PairsHits.inside?(hits.end_access, mx, my)
          return page.end_code_access!(client)
        elsif PairsHits.inside?(hits.was_me, mx, my)
          return page.code_was_me!(client)
        elsif PairsHits.inside?(hits.receive_tick, mx, my)
          return page.set_receive!(!page.receive, client)
        elsif PairsHits.inside?(hits.forks_open, mx, my)
          page.open_forks!(client)
        elsif PairsHits.inside?(hits.sign_key, mx, my)
          page.sign_key!
        elsif id = PairsHits.find(hits.allow, mx, my)
          return page.allow!(id, Burl::Identity::Store.new, client)
        elsif id = PairsHits.find(hits.reject, mx, my)
          return page.reject!(id, client)
        elsif id = PairsHits.find(hits.allow_browser, mx, my)
          return page.allow_browser!(id, client)
        elsif id = PairsHits.find(hits.reject_browser, mx, my)
          return page.reject_browser!(id, client)
        elsif id = PairsHits.find(hits.sign_out, mx, my)
          return page.sign_out_browser!(id, client)
        elsif key = PairsHits.find(hits.stop, mx, my)
          return page.stop!(key, client)
        elsif key = PairsHits.find(hits.start, mx, my)
          return page.start!(key, client)
        elsif key = PairsHits.find(hits.remove, mx, my)
          page.ask_remove(key)
        end
        false
      end

      # The Held forks page, while it is open over the pairings page: Back and Close, Forget, and Forget's question.
      private def self.interact_held(held : HeldForksPage, page : PairsPage, hits : PairsHits,
                                     client : Burl::Router::Control::Client, mx : Int32, my : Int32) : Bool
        if held.confirming
          if PairsHits.inside?(hits.held_cancel, mx, my)
            held.cancel
          elsif PairsHits.inside?(hits.held_go, mx, my)
            return held.forget!(client)
          end
        elsif PairsHits.inside?(hits.held_back, mx, my) || PairsHits.inside?(hits.held_close, mx, my)
          page.close_forks
        elsif copy = PairsHits.find(hits.held_forget, mx, my)
          held.ask(held.cards.index { |card| card.copy_id == copy } || -1)
        end
        false
      end

      # The confirmation to revoke a key, while it is open: Cancel, Revoke key and Stop instead.
      private def self.interact_removing(removing : RevokeKeyDialog, page : PairsPage, hits : PairsHits,
                                         client : Burl::Router::Control::Client, mx : Int32, my : Int32) : Bool
        if PairsHits.inside?(hits.remove_cancel, mx, my)
          page.cancel_remove
        elsif PairsHits.inside?(hits.remove_go, mx, my)
          return page.remove!(Burl::Identity::Store.new, client)
        elsif PairsHits.inside?(hits.remove_stop, mx, my)
          page.cancel_remove
          return page.stop!(removing.fingerprint, client)
        end
        false
      end

      private def self.interact_form(panels : Panels, form : AttachForm, buttons : Draw::Buttons,
                                     client : Burl::Router::Control::Client, mx : Int32, my : Int32, clicked : Bool) : Bool
        if browser = form.browser
          return interact_browser(form, browser, buttons, mx, my, clicked)
        end
        if clicked
          if buttons.cancel.hit?(mx, my)
            panels.form = nil
            return false
          end
          return attach(panels, form, client) if buttons.submit.hit?(mx, my)
          form.choose!(Path.home.to_s) if buttons.choose.hit?(mx, my)
          form.focus = AttachForm::FOCUS_PATH if inside?(buttons.path_box, mx, my)
          form.focus = AttachForm::FOCUS_NAME if inside?(buttons.name_box, mx, my)
        end
        case Input.form_keys(form)
        in .submit? then attach(panels, form, client)
        in .cancel? then false
        in .none?   then false
        end
      end

      # One frame of the open file browser: a click on a row selects it (a folder is gone into at once), Select
      # takes the selected file, Cancel and Escape come back to the form.
      private def self.interact_browser(form : AttachForm, browser : RaylibWidgets::FileBrowser, buttons : Draw::Buttons,
                                        mx : Int32, my : Int32, clicked : Bool) : Bool
        if clicked
          if buttons.browse_cancel.hit?(mx, my)
            form.close_browser!
          elsif buttons.select.enabled? && buttons.select.hit?(mx, my)
            form.pick!
          elsif hit = buttons.browse_rows.find { |_, x, y, w, h| inside?({x, y, w, h}, mx, my) }
            browser.select_index(hit[0])
            form.pick! if browser.selected_entry.try(&.directory)
          end
          return false
        end
        case Input.browser_keys(form)
        in .submit? then form.pick!
        in .cancel? then form.close_browser!
        in .none?   then nil
        end
        false
      end

      private def self.attach(panels : Panels, form : AttachForm, client : Burl::Router::Control::Client) : Bool
        return false unless form.submit! { |args| client.call("attach", args) }
        panels.form = nil
        true
      end

      # A key pressed this frame, or held long enough to repeat.
      private def self.key_or_repeat?(key : Raylib::KeyboardKey) : Bool
        key.pressed? || Raylib.key_pressed_repeat?(key.to_i)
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
        panels = fixture_source.try(&.panels) || Panels.new
        launcher = ServiceLauncher.new
        asked = Time.instant
        frames = 0
        # Capture attempts so far, and how many of the first are forced black (a test knob).
        attempts = 0
        forced_black = test_black
        until Raylib.close_window?
          if !fixture && Time.instant - asked >= (panels.attempt.try(&.starting?) || panels.restart ? 0.5.seconds : REFRESH)
            state = source.state
            panels.pairs.try(&.reload!(client))
            asked = Time.instant
          end
          unless fixture
            if Raylib::KeyboardKey::Escape.pressed?
              break if panels.escape_quits?
              panels.escape!
            end
            if interact(panels, state, buttons, client)
              state = source.state
              asked = Time.instant
            end
            # A signing that landed changed what the list says of the key: ask again now, so the pill goes with it.
            if panels.jobs.apply_finished > 0
              state = source.state
              asked = Time.instant
            end
            drive_start(panels, state, buttons, launcher)
            drive_restart(panels, state, launcher)
          end
          capturing = shot && frames + 1 >= shot_frames
          taken : Raylib::Image? = nil
          Raylib.begin_drawing
          if capturing && attempts < forced_black
            Raylib.clear_background(Raylib::BLACK)
          else
            Draw.frame(state, width, height, faces, buttons, panels)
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

# `burl-router --version` (plan 282, DEVVERSION), as burl-ui, burl-backend
# and burl-mcp answer it, before any window opens.
if ARGV == ["--version"] || ARGV == ["-v"]
  puts "burl-router #{Burl::UI::VERSION}"
  exit 0
end

Burl::UI::RouterWindow.run
