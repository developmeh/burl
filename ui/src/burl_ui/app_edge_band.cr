require "./app"
require "./edge_band"

module Burl
  module UI
    # The edge-band painter (plan 186 slice 13, #250 AC 2): a shader bound
    # to the divider, the footer rule, the CONTEXT rule or a panel's border
    # paints a band over the 1 px rule, so the edge is not straight and has
    # grain.
    #
    # ## Where it paints, and why that is the ruled order
    #
    # The 2026-09-25 ruling is that a band *"paints after each pane's fill
    # and before that pane's text, and floating panels still cover it"*. An
    # edge is drawn where its pane is drawn, so painting the band at the
    # moment the edge is drawn is that order by construction, and no second
    # pass has to remember it. Every edge but one reaches `#record_region`
    # right after it is filled (the kit's `hrule` and `outline`, and burl's
    # own `record_vrule` and `record_thin_outline`), so that is the seam;
    # the divider is drawn from `host_surface_draw` and calls `#paint_edge`
    # itself.
    #
    # ## What costs nothing
    #
    # With `ShaderFeature` off, `#paint_edge` is one test. With it on and
    # nothing bound, it is a name check and a compare of the database's
    # version against the last read. Only a bound, trusted edge compiles or
    # draws anything.
    class App
      # Every binding the open file carries, region => shader name, read
      # again only when the file has changed (`@db_data_version` and
      # `@db.commits`, the key `#note_drawn_decorate!` uses).
      @edge_bindings = {} of String => String
      @edge_bindings_key : {Int64, Int64}? = nil

      # Paints a band over the edge `name` drew into (x, y, w, h), when a
      # trusted shader is bound to it, and answers the band's rectangle so
      # the caller records it: the band is wider than the rule, and the
      # "no ink outside the declared regions" rule needs it declared.
      # Nil, with nothing drawn, in every other case.
      protected def paint_edge(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : {Int32, Int32, Int32, Int32}?
        return unless ShaderFeature.on?
        return unless EdgeBand.edge?(name)
        refresh_edge_bindings!
        shader_name = bind_preview_for(name) || EdgeBand.binding_for(@edge_bindings, name) || return
        # The composition view's switch for this edge's row: muted, the edge
        # keeps today's thin rule and nothing is recorded, as for a tree icon.
        return if @animation_gate.composition.muted?(name, shader_name)
        shader = icon_shader(shader_name) || return
        bx, by, bw, bh = EdgeBand.rect(x, y, w, h)
        return if bw < 1 || bh < 1

        started = Time.instant
        uniforms = (@icon_uniforms[shader.id] ||= IconUniforms.new(shader))
        pending = PendingIcon.new(shader, shader_name, bx.to_f32, by.to_f32, bw.to_f32, bh.to_f32,
          0f32, 0f32, name.ends_with?(".border") ? Chrome.border : Chrome.rule, Palette.background)
        Raylib.begin_shader_mode(shader)
        push_icon_uniforms(pending, @frame.to_f32, @elapsed.to_f32)
        Raylib.draw_texture_pro(icon_quad_texture,
          Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32),
          Raylib::Rectangle.new(x: pending.x, y: pending.y, width: pending.w, height: pending.h),
          Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
        RLGL.draw_render_batch_active
        Raylib.end_shader_mode

        cells = @mode == Mode::Composition ? [{bx, by, bw, bh}] of AnimationGate::Rect : nil
        @animation_gate.record!(shader_name, name,
          (Time.instant - started).total_milliseconds, uniforms.animated?, cells)
        {bx, by, bw, bh}
      end

      # The tree/body divider: today's rule, then its band if one is bound.
      protected def draw_divider : Nil
        draw_vrule(@tree_pane_width, 0, content_h, Chrome.rule)
        paint_divider_band
      end

      # The divider is a layout region, drawn from `host_surface_draw`
      # rather than through `#record_region`, so it asks for its band
      # itself. The rule is the column `ThinLines.vrule_rect` fills.
      private def paint_divider_band : Nil
        return unless ShaderFeature.on?
        return unless r = ThinLines.vrule_rect(@tree_pane_width, 0, content_h)
        if band = paint_edge("divider", r[0], r[1], r[2], r[3])
          @drawn_regions << Regions::Region.new("divider", band[0], band[1], band[2], band[3])
        end
      end

      # The `edge-shader:<name>` step: the shipped drift shader, put in this
      # file's `shaders` table under `name` unless one is already there.
      def install_edge_shader!(name : String) : Nil
        shaders = Burl::Shaders.new(@db.db)
        shaders.create(name, EdgeBand::DRIFT) unless shaders.find(name)
      end

      # The `shader-feature-on` step: open the feature's run-time paths,
      # adopt the file's shaders and trust them, as a person pressing
      # "Enable shaders" would. Without the trust a bound edge draws
      # nothing, which is the gate working (ADR-0023 section 5).
      def open_shader_feature_for_scenario! : Nil
        ShaderFeature.force!
        refresh_shader_trust!
        trust_shaders!
      end

      # The `shader-feature-untrusted` step: `shader-feature-on` without the
      # trust, so every program stays behind the gate.
      def open_shader_feature_untrusted_for_scenario! : Nil
        ShaderFeature.force!
        refresh_shader_trust!
      end

      private def refresh_edge_bindings! : Nil
        key = {@db_data_version, @db.commits}
        return if key == @edge_bindings_key
        @edge_bindings = Burl::Bindings.new(@db.db).all.to_h { |b| {b.region, b.shader} }
        @edge_bindings_key = key
      rescue SQLite3::Exception
        @edge_bindings = {} of String => String
      end
    end
  end
end
