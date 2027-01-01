require "raylib-cr"
require "raylib-cr/rlgl"
require "./app"
require "./icon"
require "./icon_shaders"
require "./app_shader_icons"

module Burl
  module UI
    # Painting the icon cell (ADR-0023 §3, ticket #122): the half of the
    # icon feature that finally puts something other than a chevron in
    # the rectangle #120 carved out.
    #
    # `icon.cr` decides what a `notes.icon` string *means*;
    # `app_shader_icons.cr` decides whether there is a compiled program
    # behind one and is the only place trust is applied. What is here is
    # what the frame does with those two answers: the glyph, the eight
    # uniforms, and the draw order that keeps the cost where #125 said it
    # has to be.
    #
    # ## The chevron: an icon sits *beside* it, and always did not
    #
    # #123 left this open on purpose, for shaders *and* built-ins
    # together, because both have to answer it and two tickets would have
    # answered it twice. #122 answered it one way and #132/#134 answered
    # it the other, and the reversal is worth keeping written down
    # because the first answer is the obvious one.
    #
    # #122's rule was **an icon draws in the slot instead of the
    # marker**, on the grounds that squeezing an icon into the marker's
    # trailing space would halve a 20px slot into a 10px smudge and would
    # make an icon's aspect ratio depend on whether the row happened to
    # have children. Both objections were right. Neither was an argument
    # for overwriting the chevron -- they were arguments against
    # subdividing a slot that was too small and the wrong shape, which is
    # a fact about *that* slot.
    #
    # What it cost: a *collapsed* row with children wearing an icon lost
    # the one cue that said it was hiding something (#132). A shader
    # escapes that, because `open` is exactly the fact the chevron
    # carried and the diamond spins slower for it; a built-in is a static
    # glyph with nowhere to put it. And the slot's width was the marker's
    # width, so the same icon was visibly bigger on a parent than on a
    # leaf (#134).
    #
    # So the tree grew a gutter instead (`App#icon_pen_x`), and the rule
    # is now: **the chevron always draws, in a cell of its own; an icon
    # draws beside it, in a constant square cell.** The 10px-smudge
    # objection does not apply -- the icon cell is a full font-size
    # square, wider than the whole old slot was on a leaf.
    #
    # That cell used to be reserved whether or not the note wore an
    # icon, and since #328 it is not: a row wearing no icon has no icon
    # cell, and its title starts where the chevron cell ends. Constant
    # *size* is what `resolution` needed and that is untouched -- every
    # icon that draws still draws into a font-size square. See
    # `App#icon_cell_w` for why the question is per row.
    #
    # ## Draw order: grouped by program, flushed per quad
    #
    # #125 measured the thing that makes the obvious implementation
    # wrong rather than slow. `SetShaderValue` issues its `glUniform`
    # immediately while quads sit in a CPU-side batch until something
    # flushes, so one `BeginShaderMode` around twenty rows does not give
    # twenty rows their own uniforms -- it gives all twenty the
    # twentieth row's. Since `open` and `phase` are per-row *by
    # definition*, the diamond that spins faster when its row is open is
    # this feature's expensive case and not its cheap one.
    #
    # So the quads are queued during the row loop and drawn afterwards,
    # grouped by program id, with an explicit `rlDrawRenderBatchActive`
    # after each one. Against #125's arms that is `grouped-flush` with
    # `chained`'s saving on top: `BeginShaderMode` is called for the next
    # program without an `EndShaderMode` first, which is safe because
    # `rlSetShader` flushes *before* it changes the current id, so the
    # pending quad still draws under the program it was queued for. N
    # rows over K distinct programs costs N + K + 1 flushes, where the
    # naive per-row version interleaved with the row text costs 2N --
    # +14.5% of a 60fps budget at 46 rows, which is a maximised 1080p
    # window.
    #
    # Queuing also gets the layering right for free: an icon quad drawn
    # after every row's band and title lands *over* the selection
    # highlight, which is where it belongs.
    @[Part("window")]
    class App
      # One queued icon quad, and everything the uniforms need. Built
      # per visible row per frame into a reused array, so the frame path
      # allocates nothing.
      #
      # `fg`/`bg` are per row rather than per theme: a dragged row draws
      # in `GRAY` and its icon dims with it, and `bg` is what is
      # genuinely behind *this* row -- the page, or the selection band --
      # which is what lets an icon fade into its own background instead
      # of into an assumption about one.
      record PendingIcon,
        shader : Raylib::Shader,
        name : String,
        x : Float32,
        y : Float32,
        w : Float32,
        h : Float32,
        open : Float32,
        phase : Float32,
        fg : Raylib::Color,
        bg : Raylib::Color

      # One program's uniform locations, looked up once.
      #
      # `GetShaderLocation` is a straight `glGetUniformLocation`, a
      # driver-side string lookup. Eight of them per row per frame at
      # twenty rows and 60fps is 9,600 lookups a second for numbers that
      # cannot change: a location is fixed for the life of the program
      # object.
      #
      # **A -1 is not an error and is not filtered out.** It is what
      # `GetShaderLocation` answers for a uniform the shader does not
      # declare *or that GLSL optimised away as unused*, and
      # `SetShaderValue` skips it silently. So the whole set is pushed
      # unconditionally at every icon and an icon using two of the eight
      # pays six no-ops rather than six errors -- which is what keeps
      # this contract additive: a burl that grows a ninth uniform does
      # not break a single shader written before it.
      struct IconUniforms
        getter locs : Array(Int32)
        # Whether the program reads a uniform that moves with no input
        # (`AnimationGate::ANIMATED_UNIFORMS`). A -1 there means the
        # shader draws the same pixels every frame, so it never needs a
        # repaint (plan 186).
        getter? animated : Bool

        def initialize(shader : Raylib::Shader)
          @locs = IconShaders::UNIFORMS.map { |name| Raylib.get_shader_location(shader, name) }
          @animated = AnimationGate::ANIMATED_UNIFORMS.any? do |name|
            (i = IconShaders::UNIFORMS.index(name)) && @locs[i] != -1
          end
        end
      end

      # How many frames `open` takes to cross from 0 to 1.
      #
      # A ramp rather than a flag, per §3: a boolean snaps the spin rate
      # the instant a row expands, which reads as a glitch, where easing
      # over a few frames reads as the thing speeding up. Eight frames is
      # about 133ms at the 60fps `ui.cr` targets -- long enough to see
      # the acceleration, short enough that it is finished before the
      # eye has followed the newly revealed children.
      #
      # **Linear, and stepped per frame rather than per second.** Linear
      # because it *arrives*: an exponential ease never reaches its
      # target, so every frame would differ from the last forever, and
      # "the picture is now still" would stop being expressible. Per
      # frame because `frame` is the clock §3 makes reproducible --
      # smoothing against the wall clock would make the same scripted
      # capture come out differently on a slower machine.
      OPEN_RAMP_FRAMES = 8

      # `open` for each note that has been drawn wearing an icon, keyed
      # by note id so it survives scrolling and reordering -- a row index
      # would hand a row's acceleration to whichever note took its place.
      #
      # Cleared on a database swap: the ids in the file being closed mean
      # something else in the one being opened, and inheriting a ramp
      # across that is the same stale-index bug `reset_to!` clears the
      # scrollbars and the nav history for.
      @icon_open : Hash(Int64, Float32) = {} of Int64 => Float32

      # This frame's queued quads, and the distinct programs among them,
      # in first-seen order. Both reused rather than rebuilt: `clear`
      # keeps the capacity, so a steady-state frame allocates nothing at
      # all on the draw path.
      @icon_queue : Array(PendingIcon) = [] of PendingIcon
      @icon_programs : Array(LibC::UInt) = [] of LibC::UInt

      # Uniform locations, keyed by GL program id rather than by shader
      # name: two notes wearing icons that happen to have identical
      # source share one compiled program (#121 keys its cache on the
      # content hash), and so share these.
      @icon_uniforms : Hash(LibC::UInt, IconUniforms) = {} of LibC::UInt => IconUniforms

      # The 1x1 white texture every icon quad is drawn over.
      #
      # **`DrawRectangle` cannot carry a shader quad**, which #125
      # verified after the notes had it down as merely unproven:
      # raylib's shapes path draws through the shapes texture with a
      # sub-pixel source rectangle, so `fragTexCoord` arrives as an
      # almost-constant and every icon shades flat. `DrawTexturePro`
      # computes its UVs from the source rectangle over the texture's
      # own dimensions, so a (0,0,1,1) source on a 1x1 texture is a
      # clean 0..1 across the quad -- which is the coordinate system
      # every icon is written against.
      #
      # Created lazily because it needs a GL context and `App` is built
      # before `Raylib.init_window`, and freed in `#unload_shader_cache!`
      # for the reason the programs are: it belongs to the context.
      @icon_quad_tex : Raylib::Texture2D? = nil

      # What the icon cell painted for this row, as the manifest reports
      # it: `"glyph"` (a built-in), `"shader"` (a quad), or `"marker"`
      # for a row whose gutter shows only the chevron the caller already
      # drew -- which is every row of every fixture, and every row of
      # every file that predates the icon picker.
      #
      # `"marker"` kept its #122 spelling deliberately, even though this
      # method no longer draws the marker: it still means "the chevron is
      # what this row's gutter shows," and it is still the value that
      # holds the boundary worth asserting. An untrusted file, a shader
      # this `.burl` has lost, a `marker:` id this build does not ship,
      # GLSL that would not compile -- all of them wear an `icon` and
      # report `"marker"`, and a rule can say so without a golden having
      # to photograph a GPU.
      #
      # Draws the glyph kind and *queues* the shader kind -- see the
      # draw-order note above. The row's title is drawn by the caller
      # either way, and its x does not depend on the answer, because
      # since #134 the icon cell is a constant square that is reserved
      # whether or not anything lands in it. Choosing an icon never moves
      # a title, and neither does losing one.
      protected def paint_slot(row, slot : Slot, icon_x : Float32, y : Int32,
                               font_size : Int32, ink : Raylib::Color,
                               selected : Bool) : String
        icon = row.item.icon
        unless Icon.default?(icon)
          if name = Icon.shader_name(icon)
            # `#icon_shader` is the seam, and going around it to
            # `ShaderCache` would be going around ADR-0023 §5's trust
            # gate. Nil here has four causes the caller cannot tell
            # apart -- untrusted file, no such shader, would not build,
            # no context yet -- because the answer to all four is the
            # empty icon cell and the chevron beside it.
            # Switched off in the composition view (Paul, REVIEW 1532 Q4: this
            # session only) draws nothing, as an untrusted or failed shader
            # does, and leaves the cell empty beside the chevron.
            shader = tree_icon_shader(name)
            if shader
              queue_icon(shader, name, row, slot, ink, selected)
              return "shader"
            end
          elsif builtin = Icon.builtin(icon)
            # Drawn at the icon cell's own x, in the row's own ink,
            # *beside* the chevron the caller drew rather than over it.
            # That is #132: the glyph is static and has nowhere to put
            # the expansion state, so replacing the chevron with it left
            # a collapsed parent with no cue at all that it had children.
            draw_text_at(builtin.glyph, icon_x, y, font_size, ink)
            return "glyph"
          end
          # Anything else -- an unknown scheme from a newer burl, a
          # `marker:` id this build does not ship, a shader this file has
          # lost -- falls through to an empty icon cell, leaving the
          # chevron the caller drew as the whole gutter. ADR-0023 §2's
          # fallback is not a legacy path: it is where compile errors,
          # untrusted files, missing GL and every future unknown all
          # land. Since the gutter it costs nothing to fall back into --
          # the cell stays reserved, so a shader that stops compiling
          # empties a square instead of moving a column.
        end
        "marker"
      end

      # Queue one row's quad, and advance its `open` ramp.
      #
      # The ramp is stepped here rather than in `#update` because this
      # is the one place that knows a row is both visible and wearing a
      # shader; a note scrolled out of sight keeps whatever value it had
      # and resumes from it, which is what a viewer would expect of
      # something that was not on screen to be doing anything.
      private def queue_icon(shader : Raylib::Shader, name : String, row, slot : Slot,
                             ink : Raylib::Color, selected : Bool) : Nil
        target = (row.has_children && row.expanded) ? 1.0f32 : 0.0f32
        id = row.item.id
        current = @icon_open[id]?
        if current.nil?
          # First sight snaps rather than ramps. A tree that opened with
          # every expanded row accelerating from zero would announce the
          # ramp instead of the state, and it would make a four-frame
          # scripted capture photograph an intermediate value.
          value = target
        else
          step = 1.0f32 / OPEN_RAMP_FRAMES
          delta = target - current
          delta = delta.clamp(-step, step)
          value = current + delta
        end
        @icon_open[id] = value

        @icon_queue << PendingIcon.new(
          shader: shader,
          name: name,
          x: slot.x.to_f32, y: slot.y.to_f32,
          w: slot.w.to_f32, h: slot.h.to_f32,
          open: value,
          phase: icon_phase(id),
          # The row's own ink and the row's own backdrop, both handed in
          # by the caller that already computed them: a dragged row
          # draws in `GRAY` and its icon dims with it, and `bg` is the
          # selection band when there is one and the page when there is
          # not.
          fg: ink,
          bg: selected ? Chrome.selection : Palette.background)
      end

      # A per-row seed, stable for the life of a note.
      #
      # Without it every diamond in a twenty-row tree spins in perfect
      # lockstep, which reads as a screensaver rather than as twenty
      # independent objects -- which is the entire reason §3 lists it.
      # Derived from the note id by the golden-ratio trick rather than
      # from the row's position, so scrolling does not re-seed anything
      # and two adjacent notes are never adjacent in phase.
      private def icon_phase(id : Int64) : Float32
        frac = (id.to_f64 * 0.6180339887498949) % 1.0
        (frac * Math::PI * 2.0).to_f32
      end

      # Draw everything queued this frame, grouped by program.
      #
      # Called once, from `#draw_tree_column`, after every row's band and
      # text. See the draw-order note at the top of this file for why the
      # grouping is not optional and why there is a flush after each
      # quad.
      protected def draw_queued_icons : Nil
        return if @icon_queue.empty?
        tex = icon_quad_texture
        frame = @frame.to_f32
        # `#elapsed`, not `Raylib.get_time` (#268). `u_time` is the uniform
        # an animated icon spins on, so this is the most literal "a wall
        # clock reaches ink" in the app -- more literal than the footer
        # digit #263 was about. Nothing photographs it today only because
        # `ShaderFeature::ENABLED` is false; that module lists "an
        # animated icon read off the frame clock cannot be photographed"
        # as one of the four things to answer before the flag flips, and
        # this line is that item answered. `#elapsed` is the same seconds
        # in production and a function of the frame count under
        # `BURL_UI_FRAME_TIME`, which is what "the clock has to be
        # something the harness can pin" was asking for.
        time = @elapsed.to_f32

        @icon_programs.clear
        @icon_queue.each do |pending|
          id = pending.shader.id
          @icon_programs << id unless @icon_programs.includes?(id)
        end

        # Linear scan per program rather than a hash of buckets: K is
        # the number of *distinct icons on screen*, which is one or two
        # in every tree anyone has, and this way the frame path builds
        # no arrays at all.
        @icon_programs.each do |program|
          first = true
          # Recorded per program for `AnimationGate`: the tree's icons
          # sit in the `tree` region.
          started = Time.instant
          group_name = ""
          group_animated = false
          group_cells = @mode == Mode::Composition ? [] of AnimationGate::Rect : nil
          @icon_queue.each do |pending|
            next unless pending.shader.id == program
            if first
              group_name = pending.name
              uniforms = (@icon_uniforms[program] ||= IconUniforms.new(pending.shader))
              group_animated = uniforms.animated?
              # No `EndShaderMode` between programs: `rlSetShader`
              # flushes before it changes the current id, so the
              # previous group's last quad is already drawn under its
              # own program. That is #125's `chained` arm, and it saves
              # one flush per group over ending and beginning again.
              Raylib.begin_shader_mode(pending.shader)
              first = false
            end
            push_icon_uniforms(pending, frame, time)
            group_cells.try(&.<<({pending.x.to_i, pending.y.to_i, pending.w.to_i, pending.h.to_i}))
            Raylib.draw_texture_pro(tex,
              Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32),
              Raylib::Rectangle.new(x: pending.x, y: pending.y, width: pending.w, height: pending.h),
              Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
            # The quad, and only this quad, under the uniforms just
            # pushed. Without this the whole group renders with the last
            # row's `open` and `phase` -- not slower, *wrong*, and
            # invisible to anything but a pixel comparison.
            RLGL.draw_render_batch_active
          end
          @animation_gate.record!(group_name, "tree",
            (Time.instant - started).total_milliseconds, group_animated, group_cells)
        end
        Raylib.end_shader_mode
        @icon_queue.clear
      end

      # The eight, pushed unconditionally. See `IconUniforms` for why a
      # location of -1 is a no-op rather than a mistake.
      #
      # Every value is a `Float32` in a local that outlives its call:
      # `pointerof` on a `Float64` hands the driver two halves of a
      # double and reads as garbage, and `pointerof` on a temporary is a
      # dangling read. The vec4s are 0..1, so a `Raylib::Color`'s bytes
      # are divided by 255 on the way in.
      private def push_icon_uniforms(pending : PendingIcon, frame : Float32, time : Float32) : Nil
        shader = pending.shader
        uniforms = (@icon_uniforms[shader.id] ||= IconUniforms.new(shader))
        locs = uniforms.locs

        f = frame
        t = time
        o = pending.open
        ph = pending.phase
        res = StaticArray[pending.w, pending.h]
        fg = color_vec4(pending.fg)
        bg = color_vec4(pending.bg)
        accent = color_vec4(Chrome.accent)

        flt = Raylib::ShaderUniformDataType::Float.to_i
        vec2 = Raylib::ShaderUniformDataType::Vec2.to_i
        vec4 = Raylib::ShaderUniformDataType::Vec4.to_i
        Raylib.set_shader_value(shader, locs[0], pointerof(f), flt)
        Raylib.set_shader_value(shader, locs[1], pointerof(t), flt)
        Raylib.set_shader_value(shader, locs[2], res.to_unsafe.as(Void*), vec2)
        Raylib.set_shader_value(shader, locs[3], pointerof(o), flt)
        Raylib.set_shader_value(shader, locs[4], pointerof(ph), flt)
        Raylib.set_shader_value(shader, locs[5], fg.to_unsafe.as(Void*), vec4)
        Raylib.set_shader_value(shader, locs[6], bg.to_unsafe.as(Void*), vec4)
        Raylib.set_shader_value(shader, locs[7], accent.to_unsafe.as(Void*), vec4)
      end

      private def color_vec4(color : Raylib::Color) : StaticArray(Float32, 4)
        StaticArray[
          color.r.to_f32 / 255f32,
          color.g.to_f32 / 255f32,
          color.b.to_f32 / 255f32,
          color.a.to_f32 / 255f32,
        ]
      end

      private def icon_quad_texture : Raylib::Texture2D
        if tex = @icon_quad_tex
          return tex
        end
        image = Raylib.gen_image_color(1, 1, Raylib::WHITE)
        tex = Raylib.load_texture_from_image(image)
        # The CPU-side pixels are raylib's to free once they are on the
        # GPU; the texture itself is ours until `#unload_shader_cache!`.
        Raylib.unload_image(image)
        @icon_quad_tex = tex
        tex
      end

      # Called from `#unload_shader_cache!`, which `ui.cr` calls
      # immediately before `Raylib.close_window`. A texture belongs to
      # the context that created it exactly as a program does.
      protected def unload_icon_quad_texture! : Nil
        if tex = @icon_quad_tex
          Raylib.unload_texture(tex)
          @icon_quad_tex = nil
        end
      end

      # Cleared on a database swap -- see `@icon_open`.
      protected def clear_icon_state! : Nil
        @icon_open.clear
        @icon_queue.clear
      end

      # Dropped whenever a program is unloaded, from
      # `App#release_unreferenced_shaders!` (ticket #129).
      #
      # Wholesale rather than by id, because the id is precisely what
      # cannot be trusted afterwards: GL may hand the next
      # `glCreateProgram` the one it has just freed, and a surviving
      # entry would then answer for a program that is gone with
      # locations that look entirely reasonable. Eight
      # `glGetUniformLocation` per live program to build it again, once,
      # on a change somebody just made.
      protected def forget_icon_uniforms! : Nil
        @icon_uniforms.clear
      end
    end
  end
end
