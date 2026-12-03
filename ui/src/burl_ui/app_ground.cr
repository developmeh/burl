require "./app"
require "./edge_band"
require "./ground"
require "./app_ground_contrast_settings"

module Burl
  module UI
    # The ground painter (plan 1857 G2, REVIEW 2047): a shader bound to a
    # pane paints that pane's background, after its fill and before its
    # text. `ground.cr` says which regions and which bindings; this file
    # draws.
    #
    # ## Where it paints
    #
    # In the same seam edge reach uses (`app_edge_band.cr`): each pane
    # calls `#paint_ground_in` just before `#paint_reach_bands_in`, so the
    # order inside a pane is its fill, its ground, the bands that reach
    # into it, then its text. A floating panel calls it from its border's
    # record (`#record_thin_outline`, and the kit's `#kit_outlined` for a
    # kit panel). Every panel fills itself and draws its border before any
    # of its text, so that point is after the fill and before the text;
    # and it is before the border's own band is painted, so a band sits
    # over the ground as a reaching band does in a pane. Floating panels
    # are drawn after the panes and still cover their grounds.
    #
    # ## Clipped by construction
    #
    # The quad is drawn at exactly the rectangle it may cover: the pane,
    # or the inside of a panel's 1 px border. There is no scissor, so a
    # caller drawing under a scissor of its own keeps it.
    #
    # ## The contrast floor
    #
    # A ground is drawn with its source's floored program
    # (`#ground_shader`, `Ground.floored`, plan 1857 G3), so no pixel of it
    # takes the pane's ink below `#ground_floor` to 1. A pale ground keeps
    # every byte it wrote; a dark one is lifted toward the pane's fill.
    #
    # ## What costs nothing
    #
    # With `ShaderFeature` off it is one test; with the file's shaders not
    # enabled, `#icon_shader` answers nil and the pane keeps its plain
    # fill. A ground that reads no clock is recorded as still, so
    # `AnimationGate` forces no redraw for it and a kept frame is shown.
    class App
      # Paints `region`'s ground into `rect`, when a trusted shader that
      # paints a ground is bound to it.
      def paint_ground_in(region : String, rect : EdgeBand::Rect) : Nil
        return unless ShaderFeature.on?
        x, y, w, h = rect
        return if w < 1 || h < 1
        refresh_edge_bindings!
        shader_name = Ground.binding_for(@edge_bindings, region) || return
        return unless Ground.paints?(@shader_sources[shader_name]?)
        return if @animation_gate.composition.muted?(region, shader_name)
        shader = (ground_floor ? ground_shader(shader_name) : icon_shader(shader_name)) || return

        started = Time.instant
        animated = draw_ground_quad(shader, shader_name, rect)
        cells = @mode == Mode::Composition ? [rect] of AnimationGate::Rect : nil
        @animation_gate.record!(shader_name, region,
          (Time.instant - started).total_milliseconds, animated, cells)
        @drawn_grounds << "#{region} #{shader_name} #{x} #{y} #{w} #{h}"
        # A pane's rectangle runs to the next pane's edge, wider than the
        # region the pane declares (the body's gutters), so the ground is
        # declared under the pane's name, as a band is beside its rule. A
        # panel's ground lies inside the panel's own region already.
        @drawn_regions << Regions::Region.new(region, x, y, w, h) unless Ground.panel?(region)
      end

      # A floating panel's ground, from its border's record: the inside of
      # the ring `name` was drawn as, when `name` is `panel.<mode>.border`.
      def paint_panel_ground(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        return if @drawing_drag_copy
        panel = Ground.panel_of_border(name) || return
        inside = Ground.inside(x, y, w, h) || return
        paint_ground_in(panel, inside)
      end

      # The pane's quad: `rect` exactly, its uniforms as an icon's, with
      # the pane's ink and fill as `fg` and `bg`. True when it animates.
      private def draw_ground_quad(shader : Raylib::Shader, shader_name : String, rect : EdgeBand::Rect) : Bool
        x, y, w, h = rect
        uniforms = (@icon_uniforms[shader.id] ||= IconUniforms.new(shader))
        pending = PendingIcon.new(shader, shader_name, x.to_f32, y.to_f32, w.to_f32, h.to_f32,
          0f32, 0f32, Palette.text, Palette.background)
        Raylib.begin_shader_mode(shader)
        push_icon_uniforms(pending, @frame.to_f32, @elapsed.to_f32)
        push_floor_uniforms(shader, pending)
        Raylib.draw_texture_pro(icon_quad_texture,
          Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32),
          Raylib::Rectangle.new(x: pending.x, y: pending.y, width: pending.w, height: pending.h),
          Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
        RLGL.draw_render_batch_active
        Raylib.end_shader_mode
        uniforms.animated?
      end

      # The contrast floor's ratio, or nil when it is off and a ground is
      # drawn exactly as its source wrote it: the Text contrast setting, the
      # file's pin first (plan 1857 G4). The `ground-floor-off` scenario step
      # turns it off for the run without touching the setting, as the
      # floor-off half of each byte-identity scenario.
      private def ground_floor : Float32?
        @ground_floor_forced_off ? nil : @settings.ground_contrast_ratio
      end

      @ground_floor_forced_off = false

      # The floor's three uniform locations, by GL program id, for the same
      # reason and with the same lifetime as `@icon_uniforms`: cleared with
      # it in `#forget_icon_uniforms!`.
      @floor_locs : Hash(LibC::UInt, StaticArray(Int32, 3)) = {} of LibC::UInt => StaticArray(Int32, 3)

      # The floor's ink, fill and ratio. The ink and fill are the pane's, as
      # `fg` and `bg` already are: every pane and panel fills itself with
      # `Palette.background` and writes in `Palette.text` (measured on
      # ground-none: the help panel's inside is 245, the page's). A plain
      # program has no such uniforms, its locations are -1, and raylib
      # skips them.
      private def push_floor_uniforms(shader : Raylib::Shader, pending : PendingIcon) : Nil
        ratio = ground_floor || return
        locs = (@floor_locs[shader.id] ||= StaticArray[
          Raylib.get_shader_location(shader, Ground::FLOOR_INK),
          Raylib.get_shader_location(shader, Ground::FLOOR_FILL),
          Raylib.get_shader_location(shader, Ground::FLOOR_RATIO),
        ])
        ink = color_vec4(pending.fg)
        fill = color_vec4(pending.bg)
        vec4 = Raylib::ShaderUniformDataType::Vec4.to_i
        Raylib.set_shader_value(shader, locs[0], ink.to_unsafe.as(Void*), vec4)
        Raylib.set_shader_value(shader, locs[1], fill.to_unsafe.as(Void*), vec4)
        Raylib.set_shader_value(shader, locs[2], pointerof(ratio), Raylib::ShaderUniformDataType::Float.to_i)
      end

      # The `ground-floor-off` step: grounds drawn without the floor.
      def ground_floor_off! : Nil
        @ground_floor_forced_off = true
      end

      # Each ground this frame drew, as "<region> <shader> <x> <y> <w> <h>",
      # for the manifest's `grounds` (the `ground` rule). Cleared with the
      # frame's regions.
      @drawn_grounds = [] of String

      # The bind panel's line under "current:", the one place its words
      # are decided: what binding the selected shader to the picked panel
      # paints, or nil when the panel says nothing.
      #
      # REVIEW 2047 item 4 B ruled the words `paints this panel's border
      # and background`. burl-coordinator ruled (2026-12-02) that the line
      # never claims what does not paint, so it shows only for a shader
      # that paints both parts; Paul is asked on 2047 item 5 whether a
      # border-only or a ground-only shader gets words of its own, and
      # until he answers it gets none.
      def bind_paints_line : String?
        region = @decorate_picked || return
        return unless Ground.panel?(region)
        name = bind_selected_shader || return
        source = @shader_sources[name]?
        return unless Ground.paints?(source) && Ground.paints_border?(source)
        "paints this panel's border and background"
      end

      # The line `#bind_paints_line` drew this frame, for the manifest.
      @drawn_bind_paints : String? = nil

      # A new frame: no ground drawn and no line yet. Called with the
      # frame's regions (`#clear_drawn_regions`), and the only writer of
      # either beside this file's draws (burl-seams, "app state is written
      # in one file").
      def forget_drawn_grounds! : Nil
        @drawn_grounds.clear
        @drawn_bind_paints = nil
      end

      private def draw_bind_paints_line(x : Int32, y : Int32) : Nil
        @drawn_bind_paints = line = bind_paints_line
        draw_text(line, x, y, 12, Palette.muted) if line
      end

      # The decorate section's ground fields: the grounds this frame drew,
      # and the bind panel's line while the panel is up ("none" when it
      # drew no line, nil when the panel is not up).
      def ground_manifest(j : JSON::Builder) : Nil
        j.field "grounds" { j.array { @drawn_grounds.each { |g| j.string g } } }
        # The floor's ratio, or nil when it is off; and the ink it keeps
        # readable, for the `ground_contrast` rule.
        j.field "ground_floor", ground_floor
        j.field "ground_ink" { j.array { [Palette.text.r, Palette.text.g, Palette.text.b].each { |v| j.number v } } }
        j.field "bind_paints", @mode == Mode::DecorateBind ? (@drawn_bind_paints || "none") : nil
      end
    end
  end
end
