require "raylib-cr/rlgl"
require "./app"
require "./frame_shot"
require "./exposure"

module Burl
  module UI
    # Draws the frame into an off-screen `RenderTexture2D` and re-presents
    # that texture on any frame nothing changed (#324).
    #
    # ## What this is for
    #
    # An idle burl-ui costs ~10.6% of one core, and `perf` puts roughly
    # 55% of that in text that is identical to the text drawn 16ms
    # earlier -- `GetGlyphIndex` alone at 25.4%, which is the same
    # upstream linear scan `RaylibCompose::MeasureCache` already documents and
    # already fixed on the *measure* side. `ui.cr`'s loop is
    # unconditional, so the cost is paid whether or not a pixel moved.
    #
    # A clean frame here is one `DrawTexturePro` -- four vertices, zero
    # glyph lookups -- instead of the whole composition.
    #
    # ## Why not just skip the draw
    #
    # Because `Raylib.end_drawing` owns three jobs at once: the input
    # poll, the frame timing, and the buffer swap. Skipping `#draw` but
    # still ending the frame swaps in whatever was in the back buffer
    # two frames ago, which on a double-buffered context is the frame
    # before last -- so the window flickers between two stale images
    # rather than holding still. The texture is what lets a cheap frame
    # still be a *complete* frame.
    #
    # And why not raylib 5's `EnableEventWaiting`, which would be one
    # call and no texture: burl is not free to block on X11. The MCP
    # server writes to the same `.burl` while the app has it open and
    # `App#update`'s `observed_version` poll is what notices -- an external
    # write generates no X11 event, so a window blocked in
    # `glfwWaitEvents` would sit stale until the user happened to touch
    # it. That is a failure this project has already met in the field.
    # The poll therefore keeps running every frame; only the *draw* is
    # gated.
    #
    # ## On by default since #326, and the goldens are why it took two
    #
    # #324 shipped this off, on the argument that "the committed render
    # goldens photograph a numbered frame, gating the draw changes what
    # frame N contains, and a golden that goes red for that reason tells
    # you nothing about compositing". That argument was reasonable and
    # it was **wrong about this code**, which is worth recording because
    # it sent #326 looking in the wrong place for a day.
    #
    # Three of the 245 scenarios failed with compositing on, and none of
    # them reuses a single frame: `#repaint_hint?` is true for the whole
    # of each, so every frame is drawn. Forcing `BURL_UI_COMPOSITE_FLOOR=0`,
    # which redraws unconditionally, reproduces all three failures with
    # the identical pixel counts. Nothing about *when* to draw was ever
    # implicated. It was `#present` alpha-blending the finished frame
    # over the framebuffer's previous contents (see there), plus one
    # corner pixel per box from `draw_rectangle_lines`, which
    # `App#draw_thin_outline` now owns.
    #
    # What the goldens do assert, and this is the part worth keeping:
    # **137 of the 245 scenarios reuse half their frames** and match
    # their goldens exactly. The reuse path has real coverage, so the
    # tempting shortcut -- have the harness force compositing off -- would
    # have thrown away the only automated check this class has.
    #
    # `BURL_UI_COMPOSITE=0` turns it off; A/B measurement wants one
    # binary and one variable, not two builds.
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
        Floor
        Animation
      end

      # The redraw verdict, without raylib, so a spec can ask it. `nil`
      # is a frame with nothing new to draw.
      #
      # The order is the order of trust: a person's input first, the
      # floor last, so a redraw is put down to the floor only when nothing
      # better explains it, which is what the floor log needs.
      def self.reason(input : Bool, hint : Bool, grace : Bool, due : Bool,
                      floor : Bool, animation : Bool) : Reason?
        return Reason::Input if input
        return Reason::Hint if hint
        return Reason::Grace if grace
        return Reason::Due if due
        return Reason::Floor if floor
        return Reason::Animation if animation
        nil
      end

      # Whether a pass may skip the frame altogether: no draw, no present,
      # no swap (plan 1509 IDLECPU).
      #
      # Once the newest frame has been presented, the front buffer holds
      # it, so presenting it again changes nothing on screen and still
      # costs a full-window blit and a swap. On llvmpipe those re-presents
      # were about 8 of an idle window's 14.5% of a core (plan 186's
      # table).
      #
      # Three things still present: a frame not yet shown (`redraws`
      # ahead of `presented`), an expose (`exposed`: the window system
      # discarded what was on screen; see `Exposure`), and a scripted run
      # (`always_present`), whose screenshot is taken inside a present.
      def self.quiet?(idle : Bool, enabled : Bool, always_present : Bool,
                      exposed : Bool, redraws : Int64, presented : Int64) : Bool
        return false unless idle && enabled
        return false if always_present || exposed
        redraws == presented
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
      getter reuses : Int64 = 0_i64
      # `#redraws` when this frame's verdict was asked, so the frame ring
      # can tell a redrawn frame from a re-presented or minimised one.
      @redraws_at_verdict : Int64 = 0_i64

      # Whether the frame since the last `#idle?` redrew, rather than
      # re-presenting the texture or (minimised) drawing nothing. Read by
      # the frame ring at the top of the next pass (plan 186).
      def drew_last_frame? : Bool
        @redraws != @redraws_at_verdict
      end

      @target : Raylib::RenderTexture2D?
      @last_redraw_at : Float64? = nil
      @input_active = false
      @active_until : Float64? = nil
      @width : Int32 = 0
      @height : Int32 = 0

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
      def idle?(app : App) : Bool
        @redraws_at_verdict = @redraws
        # The gate, re-read (#330). Turning it off mid-run costs
        # nothing: `#frame` falls straight through to the four lines it
        # replaced, and the render texture it already allocated is
        # simply not used until `#shutdown!` unloads it. Turning it back
        # on re-allocates on the next frame through `#ensure_target`,
        # which is the same path a window resize takes.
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
        floor = floor_due?(app)
        # An animation is due its next frame. Deliberately not
        # `@input_active`, which would send `Pacer` to 60 fps; the pacer
        # reads `#animating?` and holds `AnimationGate#fps` instead.
        # See `animation_gate.cr` for what that difference costs. Asked
        # last, because `#forced!` counts only the redraws it alone caused.
        animation = !(user || hint || grace || due || floor) && gate.due?(app.elapsed, focused)
        @reason = Composite.reason(user, hint, grace, due, floor, animation)
        gate.forced! if animation
        @reason.nil?
      end

      # Why this frame redraws, or `nil` when it does not.
      getter reason : Reason? = nil

      # Redraws by `Reason`, reported at `#shutdown!` so the perf harness
      # can read why an idle window drew (plan 1509 IDLECPU).
      getter by_reason = Hash(Reason, Int64).new(0_i64)

      # Frames that skipped the present and the swap (`Composite.quiet?`).
      getter quiet_passes : Int64 = 0_i64

      @presented : Int64 = -1_i64
      @focused_last : Bool? = nil

      # Whether this pass may skip the frame: see `Composite.quiet?`.
      def quiet?(idle : Bool, always_present : Bool) : Bool
        Composite.quiet?(idle, @enabled, always_present, Exposure.pending?, @redraws, @presented)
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

      # Draws one frame, reusing the last one when nothing has changed.
      #
      # Takes the body as a block rather than the `App` so that this
      # class never learns what a frame contains -- it owns *when* to
      # draw, and `ui.cr` keeps owning *what*.
      #
      # `before_swap` runs once, inside the open draw, after the frame is
      # on the framebuffer and before `Raylib.end_drawing` swaps it. It is
      # the only point where the frame can be read back: once swapped, the
      # back buffer is undefined (the screenshot harness reads it here).
      def frame(app : App, idle : Bool, before_swap : Proc(Nil)? = nil, & : -> Nil) : Nil
        unless @enabled
          Raylib.begin_drawing
          Raylib.clear_background(Palette.background)
          yield
          before_swap.try(&.call)
          Raylib.end_drawing
          @redraws += 1
          return
        end

        target = ensure_target
        if target.nil?
          # `LoadRenderTexture` failed, or the window has no usable size
          # yet. Fall back to drawing straight to the framebuffer rather
          # than showing nothing -- a compositor that cannot allocate is
          # a performance problem, not a correctness one.
          Raylib.begin_drawing
          Raylib.clear_background(Palette.background)
          yield
          before_swap.try(&.call)
          Raylib.end_drawing
          @redraws += 1
          return
        end

        if !idle
          @last_redraw_at = app.elapsed
          @redraws += 1
          @reason.try { |why| @by_reason[why] += 1 }
          before = floor_log_before(target)
          Raylib.begin_texture_mode(target)
          Raylib.clear_background(Palette.background)
          yield
          Raylib.end_texture_mode
          before.try { |image| floor_log!(image, target, app.elapsed) }
        else
          @reuses += 1
        end

        Raylib.begin_drawing
        present(target)
        before_swap.try(&.call)
        Raylib.end_drawing
        @presented = @redraws
        Exposure.presented!
      end

      # The frame before a floor redraw, read back only under
      # `BURL_UI_FLOOR_LOG=1`.
      private def floor_log_before(target : Raylib::RenderTexture2D) : Raylib::Image?
        return nil unless FLOOR_LOG && @reason == Reason::Floor
        Raylib.load_image_from_texture(target.texture)
      end

      # Prints a floor redraw that changed pixels. Each line is a draw
      # site that changed its picture without saying when
      # (`App#redraw_by`), so the audit that should have found it missed
      # it. A floor redraw that changed nothing prints nothing.
      private def floor_log!(before : Raylib::Image, target : Raylib::RenderTexture2D, elapsed : Float64) : Nil
        after = Raylib.load_image_from_texture(target.texture)
        changed = Composite.pixels_changed(before, after)
        STDERR.puts "burl: composite: floor redraw at #{elapsed.round(1)} s changed #{changed} pixels" if changed > 0
        Raylib.unload_image(after)
        Raylib.unload_image(before)
      end

      # Pixels that differ between two RGBA8 frames of one size; every
      # pixel when the sizes differ.
      def self.pixels_changed(a : Raylib::Image, b : Raylib::Image) : Int32
        return a.width * a.height unless a.width == b.width && a.height == b.height
        pa = a.data.as(UInt32*)
        pb = b.data.as(UInt32*)
        (0...a.width * a.height).count { |i| pa[i] != pb[i] }
      end

      # Frees the GL resource, and says what the run bought.
      #
      # The counters go to **stderr**, which for burl-ui is a diagnostic
      # channel a person reads on purpose. They are the only way to tell
      # a compositor that is working from one whose `#input_active?` is
      # simply always true -- both look identical on screen, and only one
      # of them is faster.
      #
      # Must be called while the window still exists: `ui.cr`'s closing
      # comment records that `UnloadTexture` after `close_window` does
      # not fail loudly, it corrupts on the way out occasionally.
      def shutdown! : Nil
        if @enabled
          total = @redraws + @reuses
          pct = total.zero? ? 0.0 : (@reuses * 100.0 / total)
          STDERR.puts "burl: composite: #{@redraws} drawn, #{@reuses} reused " \
                      "(#{pct.round(1)}% reused of #{total} frames)"
          # Plan 1509 IDLECPU: why the drawn frames were drawn, and how
          # many passes skipped the frame altogether.
          why = Reason.values.join(", ") { |r| "#{r.to_s.downcase} #{@by_reason[r]}" }
          STDERR.puts "burl: composite: drawn for #{why}; #{@quiet_passes} quiet"
        end
        if target = @target
          Raylib.unload_render_texture(target)
          @target = nil
        end
      end

      private def ensure_target : Raylib::RenderTexture2D?
        w = Raylib.get_screen_width
        h = Raylib.get_screen_height
        return nil if w <= 0 || h <= 0

        if (existing = @target) && @width == w && @height == h
          return existing
        end

        # A resize reallocates. `Raylib.window_resized?` also forces a
        # redraw in `#input_active?`, but the size check is what actually
        # guarantees it -- a texture of the old size presented into a
        # new-sized window would letterbox or stretch, and that is a
        # visible wrong answer rather than a stale one.
        if existing = @target
          Raylib.unload_render_texture(existing)
          @target = nil
        end

        created = Raylib.load_render_texture(w, h)
        # `created.id` rather than `Raylib.render_texture_ready?`, which
        # is the obvious call and does not link. raylib-cr's bindings
        # are 5.x and declare `IsRenderTextureReady`; this project links
        # raylib **6.0**, which renamed that whole family to
        # `IsXxxValid` -- the profile that motivated #324 has
        # `IsFontValid` in it, from the same rename. The failure is at
        # link time (`undefined reference`), so it cannot reach a user,
        # but it also cannot be caught by reading the binding.
        #
        # A framebuffer id of 0 is what `LoadRenderTexture` leaves
        # behind when the allocation failed, and is what both spellings
        # of the predicate check anyway.
        return nil if created.id == 0

        @target = created
        @width = w
        @height = h
        # A freshly allocated texture holds nothing. Whatever `#idle?`
        # would have said, this frame has to draw.
        @last_redraw_at = nil
        created
      end

      # OpenGL render textures are bottom-up, so the source rectangle
      # takes a **negative height** to flip it back. Getting this wrong
      # produces a vertically mirrored window, which is at least a
      # failure that reports itself.
      #
      # ## Blending off, and this was a real bug (#326)
      #
      # A full-screen present of a finished, opaque frame is a *copy*.
      # It was an alpha blend, because `BLEND_ALPHA` is raylib's default
      # and `DrawTexturePro` inherits it, and that let the framebuffer's
      # **previous contents show through the new frame**.
      #
      # The path is not obvious, which is why it survived #324. raylib's
      # `RL_BLEND_ALPHA` is a plain `glBlendFunc(GL_SRC_ALPHA,
      # GL_ONE_MINUS_SRC_ALPHA)`, and `glBlendFunc` applies to the alpha
      # channel as well as to the colour ones. So every anti-aliased
      # glyph edge drawn into the texture leaves that texel's alpha at
      # `a² + (1-a)` rather than at 1 -- 0.75 at a half-covered edge --
      # even though the texture was cleared opaque and the glyph looks
      # right. Presenting *that* with blending on gives
      # `0.75·frame + 0.25·whatever_was_in_this_buffer`, and on a
      # double-buffered context "whatever was in this buffer" is the
      # frame from two frames ago.
      #
      # Measured on the render suite, which is where it was caught.
      # `footer-writing` photographs frame 2, i.e. the first present
      # into that buffer, where the residue is at its largest: 5297
      # pixels past the harness's 1% fuzz, up to 24/255 apart, spread
      # over every piece of text in the frame. The `theme-editor-*`
      # scenarios photograph frame 4 -- one more present into the same
      # buffer, so a quarter of the error -- and showed 13,449 pixels
      # each at exactly one LSB, under the fuzz and invisible.
      # **That difference in frame number is the whole reason the three
      # failures looked like three different bugs.**
      #
      # It is not only a golden problem: on a real window this is text
      # edges ghosting the frame before last, every frame, forever. The
      # fix is four lines and the frame-wide difference goes to zero --
      # `footer-writing` matches its golden byte for byte with
      # compositing on.
      #
      # `rlDisableColorBlend` rather than a `BlendMode`, and a
      # `draw_render_batch_active` either side of it, because rlgl
      # batches: the GL state change only reaches the driver at a flush,
      # so without the first flush this would retroactively un-blend
      # whatever `app.draw` had queued, and without the second the blit
      # itself would be drawn after blending came back on.
      private def present(target : Raylib::RenderTexture2D) : Nil
        tex = target.texture
        source = Raylib::Rectangle.new(
          x: 0.0_f32, y: 0.0_f32,
          width: tex.width.to_f32, height: -tex.height.to_f32)
        dest = Raylib::Rectangle.new(
          x: 0.0_f32, y: 0.0_f32,
          width: tex.width.to_f32, height: tex.height.to_f32)
        RLGL.draw_render_batch_active
        RLGL.disable_color_blend
        Raylib.draw_texture_pro(
          tex, source, dest,
          Raylib::Vector2.new(x: 0.0_f32, y: 0.0_f32),
          0.0_f32, Raylib::WHITE)
        RLGL.draw_render_batch_active
        RLGL.enable_color_blend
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
