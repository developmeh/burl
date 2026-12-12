require "raylib-cr/rlgl"
require "./app"
require "./frame_shot"
require "./exposure"

module Burl
  module UI
    # Decides, each pass, whether the window draws a new frame or does
    # nothing at all (#324; plan 1509 IDLECPU and NOTARGET).
    #
    # ## What this is for
    #
    # A frame that draws costs the whole composition: every glyph, every
    # pane, every decoration. An idle window has nothing new to show, so a
    # pass with no reason to draw neither draws nor swaps
    # (`Composite.quiet?`), and the window system keeps showing the last
    # frame. A pass that draws, draws the whole window into the back
    # buffer and swaps. Nothing draws part of a window.
    #
    # ## No off-screen frame (plan 1509 NOTARGET)
    #
    # This used to draw every frame into a window-sized `RenderTexture2D`
    # and re-present that texture on frames with nothing new. Once a quiet
    # pass stopped presenting at all, the texture's remaining jobs were a
    # cheaper expose (now a redraw, `Reason::Expose`) and the render
    # goldens' reuse path (now a fresh draw of each photographed frame,
    # `Reason::Shot`). It cost one full-window copy per drawn frame and,
    # on the Mac, about 150 MB of driver memory per window (note 2493,
    # readings 4-6).
    #
    # ## Why not block on X11 events
    #
    # raylib's `EnableEventWaiting` would block in `glfwWaitEvents`, and
    # burl is not free to: the MCP server writes to the same `.burl`
    # while the app has it open, and `App#update`'s `observed_version`
    # poll is what notices. An external write generates no X11 event, so
    # a blocked window would sit stale until the user touched it. So the
    # loop keeps polling every pass; only the draw is gated.
    #
    # `BURL_UI_COMPOSITE=0`, or "Slow when idle" off, turns the gate off:
    # every pass draws and `Pacer` stays at 60 fps.
    #
    # ## The honest limitation
    #
    # `#input_active?` asks raylib what the *user* did. It cannot see
    # a change that originates anywhere else. Those reach it three ways:
    # `App#repaint_hint?` for a change that has just happened (a reload,
    # a save, a fiber's answer), `App#redraw_by` for a picture that
    # changes at a known moment (a countdown, a notice expiring), and
    # `FLOOR_SECONDS` for whatever both missed.
    #
    # The floor is the part to be suspicious of. It is not a correctness
    # argument, it is a blast radius: a change nothing reported shows up
    # within a minute instead of never. The sites that report are the
    # audit of plan 1509 IDLECPU, and `BURL_UI_FLOOR_LOG=1` names any
    # the audit missed.
    class Composite
      # How long a frame may be reused before it is redrawn regardless.
      #
      # **Seconds, not frames, and that is load-bearing since `Pacer`
      # existed.** This was `FLOOR_FRAMES = 30` -- 30 frames at the
      # 60fps target, i.e. half a second. The moment an idle window
      # starts running at 15fps, those same 30 frames are *two*
      # seconds, so the safety net silently quadrupled exactly when the
      # app was most likely to need it. A wall clock does not care what
      # the frame rate is.
      #
      # **A minute, and a safety net rather than a schedule** (plan 1509
      # IDLECPU). A picture that changes on a clock names its own moment
      # through `App#redraw_by`, so the floor's one job is a site that
      # does not: its picture heals within a minute instead of staying
      # wrong until the next key. One redraw a minute is too little to
      # measure. At half a second, the floor was the whole of an idle
      # window's two redraws a second, about 14.5% of a core with the
      # re-presents between them (laptop, llvmpipe, plan 186's table).
      #
      # A missed site should be found, not hidden by this.
      # `BURL_UI_FLOOR_LOG=1` reads the frame back around each floor
      # redraw and prints the ones that changed pixels (`#floor_log!`).
      FLOOR_SECONDS = ENV["BURL_UI_COMPOSITE_FLOOR"]?.try(&.to_f?) || 60.0

      # Whether `#floor_log!` reads frames back. Off by default: a
      # readback is a GPU stall, paid only by somebody auditing.
      FLOOR_LOG = ENV["BURL_UI_FLOOR_LOG"]? == "1"

      # Why a frame was redrawn, for the counters and the floor log.
      enum Reason
        Input
        Hint
        Grace
        Due
        Expose
        Floor
        Animation
        Shot
      end

      # The redraw verdict, without raylib, so a spec can ask it. `nil`
      # is a frame with nothing new to draw.
      #
      # The order is the order of trust: a person's input first, so a
      # redraw is put down to the floor only when nothing better explains
      # it, which is what the floor log needs. An expose is the window
      # system asking for the picture back (`Exposure`). `shot` is a
      # scripted run's photographed frame, always a fresh draw so a golden
      # shows the state of its own frame; it comes last, so a frame the
      # animation gate was due anyway still counts as a forced repaint.
      def self.reason(input : Bool, hint : Bool, grace : Bool, due : Bool, expose : Bool,
                      floor : Bool, animation : Bool, shot : Bool = false) : Reason?
        return Reason::Input if input
        return Reason::Hint if hint
        return Reason::Grace if grace
        return Reason::Due if due
        return Reason::Expose if expose
        return Reason::Floor if floor
        return Reason::Animation if animation
        return Reason::Shot if shot
        nil
      end

      # Whether a pass skips the frame altogether: no draw, no swap (plan
      # 1509 IDLECPU). Every reason to draw is in `#idle?`'s verdict, so a
      # pass with none does nothing; with the gate off, every pass draws.
      def self.quiet?(idle : Bool, enabled : Bool) : Bool
        idle && enabled
      end

      # How long the window keeps redrawing after the last input.
      #
      # **This is the fix for "opening a note has a serious delay, with
      # no CPU behind it."** The delay was real and this class caused
      # it: a click changes the selection during frame N's `#update`,
      # but the body's wrap layout is computed by `#recompute_layout!`
      # at the *start* of an update, so the correct picture is not ready
      # until frame N+1. By then the button is up and the pointer is
      # still, `#input_active?` is false, and the finished frame waits
      # for `FLOOR_SECONDS` -- half a second when this was measured, a
      # minute now -- and no CPU while it waited, because the work was
      # already done. That last part is what identified it: a slow
      # layout burns a core, a frame nobody asked to draw burns nothing.
      #
      # It explains the shape of the report too. A held arrow key keeps
      # `#key_down?` true across the settling frames and hides the bug;
      # a click's press and release are over in two frames and the
      # window goes quiet immediately underneath the work it just
      # started.
      #
      # A trailing edge rather than a list of "things that should mark
      # the frame dirty", deliberately. Enumerating them is the "one
      # call site nobody remembered" shape this codebase keeps finding
      # by hand -- `RaylibCompose::MeasureCache` and #56's `ContextLinksKey`
      # both argue it, and both chose a fact already maintained over a
      # list somebody has to keep. There is no such fact here: nothing
      # outside `app_repaint.cr` could request a repaint at all, which
      # is the actual defect. Input is the one thing every settling
      # change is downstream of, so grace after input covers all of
      # them without asking anyone to remember anything.
      #
      # 250ms is fifteen frames at 60fps and about four at the idle
      # rate, comfortably past a reload-and-relayout, and it costs
      # nothing anybody can measure: it only ever runs while somebody
      # is working the window, which is not when idle CPU matters.
      GRACE_SECONDS = ENV["BURL_UI_COMPOSITE_GRACE"]?.try(&.to_f?) || 0.25

      # `IsKeyDown` is an array index into raylib's key-state table, so
      # sweeping the whole range costs ~350 integer loads -- nothing
      # against the glyph scanning this exists to avoid.
      #
      # The sweep is here because the alternative is not available:
      # `GetKeyPressed`/`GetCharPressed` **consume** raylib's input
      # queue, and this class runs before `App#update`, which drains
      # both from nine different call sites. Polling them here would
      # eat the user's keystrokes to decide whether to redraw them.
      KEY_MAX = 348

      getter? enabled : Bool
      getter redraws : Int64 = 0_i64
      # `#redraws` when this frame's verdict was asked, so the frame ring
      # can tell a redrawn frame from a quiet or minimised one.
      @redraws_at_verdict : Int64 = 0_i64

      # Whether the frame since the last `#idle?` redrew, rather than
      # being quiet or (minimised) drawing nothing. Read by
      # the frame ring at the top of the next pass (plan 186).
      def drew_last_frame? : Bool
        @redraws != @redraws_at_verdict
      end

      @last_redraw_at : Float64? = nil
      @input_active = false
      @active_until : Float64? = nil

      # On unless `settings.json` says otherwise (#326) --
      # `Settings::DEFAULT_COMPOSITE_FRAMES` is `true` -- with
      # `BURL_UI_COMPOSITE` overriding in **both** directions.
      #
      # The environment variable is kept, and kept as an override rather
      # than as the gate, for three reasons that are not the one it
      # originally existed for. The benchmark harness wants to force
      # either side without writing a settings file; the render checks
      # want the same; and anyone who put `BURL_UI_COMPOSITE=1` in a
      # shell profile or a NixOS module while this was opt-in should
      # find that it still means what it said. `=0` is now the way to
      # turn it off without opening the settings panel.
      #
      # What it is no longer is the only way *in*. That was #326: on the
      # macOS `.app` there is no shell to set it from.
      def self.enabled?(settings : Settings) : Bool
        case ENV["BURL_UI_COMPOSITE"]?
        when nil then settings.composite_frames
        when "1" then true
        else          false
        end
      end

      # The settings this was built from, kept so `#idle?` can re-ask
      # them (#330).
      #
      # `composite_frames` has a panel row now, and the settings panel's
      # standing rule is that a preference which only takes effect on
      # the next launch is indistinguishable from one that does nothing
      # -- which is exactly what a `@enabled` read once at construction
      # would have made this one.
      #
      # Held here rather than pushed from `App`, because `ui.cr` owns
      # this object (it owns a GL resource, which is what that file has
      # always been for) and `App` has no reference to it. A push would
      # have meant giving `App` one, or a callback, or a copy of the
      # flag in a third place -- three ways of arranging for two answers
      # to a question with one source. Re-reading is one line.
      #
      # `nil` for the `Bool` constructor below, which names the state
      # directly and is what a caller with no `Settings` would use.
      @settings : Settings? = nil

      def initialize(settings : Settings)
        @settings = settings
        @enabled = Composite.enabled?(settings)
      end

      def initialize(@enabled : Bool)
      end

      # This frame's verdict, asked once by `ui.cr` and handed to
      # `#frame` below, which skips the drawing (#324).
      #
      # **One consumer since #326, not two.** `App#update` was the other
      # one and skipped layout and input dispatch on an idle frame;
      # `ui.cr` and `App#update` both carry why that gate is gone. The
      # "one call, because two verdicts must not disagree" argument
      # outlives the consumer that motivated it -- there is nothing left
      # to disagree with -- and the 348-key sweep in `#key_active?` is
      # still asked once rather than twice.
      #
      # Asked *after* `App#update` rather than before it, which is the
      # same change seen from this side. `#repaint_hint?` therefore reads
      # this frame's answer rather than last frame's: an external change
      # detected during this `#update` is drawn by this frame, and the
      # deliberate one-frame lag that used to be documented here is gone
      # with the gate that needed it.
      #
      # `shot` is true for a scripted run's photographed frame (`FrameShot`),
      # which is always a fresh draw (`Reason::Shot`).
      def idle?(app : App, shot : Bool = false) : Bool
        @redraws_at_verdict = @redraws
        # The gate, re-read (#330). Turning it off or on mid-run costs
        # nothing: `#frame` draws the same way either way, and only the
        # verdict changes.
        if settings = @settings
          @enabled = Composite.enabled?(settings)
        end
        unless @enabled
          # Disabled means the whole of #324 is off, `Pacer` included.
          # Reporting *active* is what keeps it off: `@input_active`
          # defaults to `false`, and an early `return` that left it
          # there told the pacer the window had been idle since launch,
          # so an unflagged burl quietly ran at `IDLE_FPS`. It measured
          # as a baseline that had improved from 4.3% to 1.5%, which is
          # the most flattering possible symptom of a default path
          # being changed by a prototype that is meant to be off.
          @input_active = true
          # Every frame redraws while this is off, so `AnimationGate` is
          # told input happened. Otherwise turning compositing back on
          # more than its idle stop after the last recorded input would
          # leave a visible animation still until the next key
          # (burl-support's break pass, A1).
          app.animation_gate.input!(app.elapsed)
          return false
        end
        # A person's input and the app's hint are asked apart because
        # `AnimationGate` needs the first alone: only a person goes idle.
        focused = Raylib.window_focused?
        user = user_input? || focus_changed?(focused)
        hint = app.repaint_hint?
        @input_active = user || hint
        @active_until = app.elapsed + GRACE_SECONDS if @input_active
        gate = app.animation_gate
        gate.input!(app.elapsed) if user
        @animating = gate.animating?(app.elapsed, focused)
        grace = within_grace?(app)
        due = app.redraw_due?
        expose = Exposure.pending?
        floor = floor_due?(app)
        # An animation is due its next frame. Deliberately not
        # `@input_active`, which would send `Pacer` to 60 fps; the pacer
        # reads `#animating?` and holds `AnimationGate#fps` instead.
        # See `animation_gate.cr` for what that difference costs. Asked
        # last, because `#forced!` counts only the redraws it alone caused.
        animation = !(user || hint || grace || due || expose || floor) && gate.due?(app.elapsed, focused)
        @reason = Composite.reason(user, hint, grace, due, expose, floor, animation, shot)
        gate.forced! if animation
        @reason.nil?
      end

      # Why this frame redraws, or `nil` when it does not.
      getter reason : Reason? = nil

      # Redraws by `Reason`, reported at `#shutdown!` so the perf harness
      # can read why an idle window drew (plan 1509 IDLECPU).
      getter by_reason = Hash(Reason, Int64).new(0_i64)

      # Passes that skipped the frame (`Composite.quiet?`).
      getter quiet_passes : Int64 = 0_i64

      @focused_last : Bool? = nil

      # Whether this pass may skip the frame: see `Composite.quiet?`.
      def quiet?(idle : Bool) : Bool
        Composite.quiet?(idle, @enabled)
      end

      # Counts a pass that skipped the frame, for the shutdown line.
      def quiet_pass! : Nil
        @quiet_passes += 1
      end

      # A window gaining or losing focus changes what is drawn (the
      # settings panel's animation line says "stopped unfocused"), and no
      # key or pointer event says so.
      private def focus_changed?(focused : Bool) : Bool
        last = @focused_last
        @focused_last = focused
        Composite.focus_changed?(last, focused)
      end

      # A change of focus since the last frame; none on the first frame,
      # which has nothing to compare with.
      def self.focus_changed?(last : Bool?, focused : Bool) : Bool
        !last.nil? && last != focused
      end

      # Whether an animation is running, for `Pacer`. Its own verdict
      # rather than part of `#input_active?`, for the reason above.
      getter? animating : Bool = false

      # Still inside the trailing window after the last input.
      #
      # Kept out of `#input_active?` on purpose: `Pacer` keys on that
      # one, and holding the frame rate at 60 for a quarter second past
      # every keystroke would undo a measurable part of what #324
      # bought. This only ever forces a *redraw*, which is the thing
      # that was missing.
      private def within_grace?(app : App) : Bool
        return false unless until_at = @active_until
        app.elapsed < until_at
      end

      # Was there real activity this frame -- input, a resize, or a
      # change `App` reported -- as opposed to merely being due a
      # redraw?
      #
      # **The distinction is the whole reason `Pacer` works.** Both
      # started as one question and the collision was silent: with the
      # floor at half a second, the same as `Pacer::IDLE_AFTER_SECONDS`
      # (before plan 1509 IDLECPU), a pacer keyed on `#idle?` had its idle
      # timer reset by the floor's own redraw at exactly the moment it
      # would have qualified. A deadline or an animation frame would do
      # the same today. Measured: `BURL_UI_IDLE_FPS` of 15 and of
      # 30 produced identical CPU, both equal to no pacer at all, which
      # is the shape of a knob wired to nothing.
      #
      # A floor redraw is not the user doing something, and only the
      # user doing something should keep the window fast.
      #
      # Reads the value `#idle?` cached rather than asking again: the
      # 348-key sweep is cheap, not free, and two answers in one frame
      # could differ.
      def input_active? : Bool
        @input_active
      end

      private def floor_due?(app : App) : Bool
        last = @last_redraw_at
        return true if last.nil?
        app.elapsed - last >= FLOOR_SECONDS
      end

      # Draws one frame into the back buffer and swaps it. `ui.cr` calls
      # this only on a pass that is not quiet.
      #
      # Takes the body as a block rather than the `App` so that this
      # class never learns what a frame contains -- it owns *when* to
      # draw, and `ui.cr` keeps owning *what*.
      #
      # `before_swap` runs once, inside the open draw, after the frame is
      # on the framebuffer and before `Raylib.end_drawing` swaps it. It is
      # the only point where the frame can be read back: once swapped, the
      # back buffer is undefined (the screenshot harness reads it here).
      def frame(app : App, before_swap : Proc(Nil)? = nil, & : -> Nil) : Nil
        @last_redraw_at = app.elapsed
        @redraws += 1
        @reason.try { |why| @by_reason[why] += 1 }
        Raylib.begin_drawing
        Raylib.clear_background(Palette.background)
        yield
        floor_log!(app.elapsed) if FLOOR_LOG
        before_swap.try(&.call)
        Raylib.end_drawing
        Exposure.presented!
      end

      # The last drawn frame, read back only under `BURL_UI_FLOOR_LOG=1`.
      @floor_last : Raylib::Image? = nil

      # Prints a floor redraw that changed pixels. Each line is a draw
      # site that changed its picture without saying when
      # (`App#redraw_by`), so the audit that should have found it missed
      # it. A floor redraw that changed nothing prints nothing. Reads the
      # framebuffer after every redraw, inside the open draw, so it costs
      # a GPU stall per drawn frame and runs only when asked for.
      private def floor_log!(elapsed : Float64) : Nil
        RLGL.draw_render_batch_active
        now = Raylib.load_image_from_screen
        if (before = @floor_last) && @reason == Reason::Floor
          changed = Composite.pixels_changed(before, now)
          STDERR.puts "burl: composite: floor redraw at #{elapsed.round(1)} s changed #{changed} pixels" if changed > 0
        end
        @floor_last.try { |image| Raylib.unload_image(image) }
        @floor_last = now
      end

      # Pixels that differ between two RGBA8 frames of one size; every
      # pixel when the sizes differ.
      def self.pixels_changed(a : Raylib::Image, b : Raylib::Image) : Int32
        return a.width * a.height unless a.width == b.width && a.height == b.height
        pa = a.data.as(UInt32*)
        pb = b.data.as(UInt32*)
        (0...a.width * a.height).count { |i| pa[i] != pb[i] }
      end

      # Says what the run bought.
      #
      # The counters go to **stderr**, which for burl-ui is a diagnostic
      # channel a person reads on purpose. They are the only way to tell
      # a gate that is working from one whose `#input_active?` is simply
      # always true -- both look identical on screen, and only one of
      # them is faster.
      def shutdown! : Nil
        @floor_last.try { |image| Raylib.unload_image(image) }
        @floor_last = nil
        return unless @enabled
        why = Reason.values.join(", ") { |r| "#{r.to_s.downcase} #{@by_reason[r]}" }
        STDERR.puts "burl: composite: #{@redraws} drawn, #{@quiet_passes} quiet; drawn for #{why}"
      end

      # Input a person made: a resize, the pointer, a key. With
      # `App#repaint_hint?` it makes `@input_active`.
      private def user_input? : Bool
        return true if Raylib.window_resized?
        return true if mouse_active?
        return true if key_active?
        false
      end

      private def mouse_active? : Bool
        delta = Raylib.get_mouse_delta
        return true if delta.x != 0 || delta.y != 0

        wheel = Raylib.get_mouse_wheel_move_v
        return true if wheel.x != 0 || wheel.y != 0

        # **Down and released, not just down**, and the second half is
        # the whole bug this method shipped with once.
        #
        # `down?` alone looks obviously sufficient -- a button is either
        # held or it is not -- and it silently ate every tree click.
        # burl's tree click is a press/release state machine
        # (`app.cr`'s `@press_item_id` block): the press only *records*
        # where it landed, and `#handle_click` fires on
        # `Left.released?`. On that one frame the button is already up
        # and the pointer has not moved, so a gate keyed on "is input
        # happening right now" calls it idle and skips the dispatch that
        # was the entire point of the gesture.
        #
        # Measured, comparing this build against the same click with
        # `BURL_UI_COMPOSITE=0`: selecting a tree row moved 23561 pixels
        # unguarded and 87 -- the footer clock -- through the gate. The
        # keyboard has no matching hazard, because nothing in `ui/src`
        # reads a key *release*; if that ever changes, this comment is
        # the one to read.
        Raylib.mouse_button_down?(Raylib::MouseButton::Left) ||
          Raylib.mouse_button_down?(Raylib::MouseButton::Right) ||
          Raylib.mouse_button_down?(Raylib::MouseButton::Middle) ||
          Raylib.mouse_button_released?(Raylib::MouseButton::Left) ||
          Raylib.mouse_button_released?(Raylib::MouseButton::Right) ||
          Raylib.mouse_button_released?(Raylib::MouseButton::Middle)
      end

      private def key_active? : Bool
        (1..KEY_MAX).each do |key|
          return true if Raylib.key_down?(Raylib::KeyboardKey.new(key))
        end
        false
      end
    end
  end
end
