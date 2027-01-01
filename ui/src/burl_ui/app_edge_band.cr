require "./app"
require "./edge_band"
require "./shader_pragmas"
require "./ground"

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
    # edge is drawn where its pane is drawn, so painting the 3 px band at
    # the moment the edge is drawn is that order by construction, and no
    # second pass has to remember it. Every edge but one reaches
    # `#record_region` right after it is filled (the kit's `hrule` and
    # `outline`, and burl's own `record_vrule` and `record_thin_outline`),
    # so that is the seam; the divider is drawn from `host_surface_draw`
    # and calls `#paint_edge` itself.
    #
    # ## Reach: a band that paints past its line, behind the text
    #
    # REVIEW 1947 B (Paul, 2026-11-28): a shader may declare `// burl:
    # reach N` (`ShaderPragmas.reach`, 0..96 px), and its band grows N px
    # on both sides of the line. A band that wide lies over the panes on
    # both sides, and those panes are drawn before and after the edge, so
    # "paint it when the edge is drawn" would put it over the text of
    # every pane drawn earlier. So a reaching band is painted in pieces:
    #
    # - its 3 px core, where the edge is drawn, exactly as a band without
    #   reach is (`#paint_edge`, scissored to the core);
    # - the rest by each pane it reaches into, after that pane's fill and
    #   before its text, clipped to the pane and with the core cut out
    #   (`#paint_reach_bands_in`). The panes tile the window
    #   (`#reach_panes`), so no pixel is painted twice.
    #
    # Every piece draws the band's whole quad under a scissor, so the
    # pieces meet as one picture. The bands are planned once per frame,
    # by the first pane that asks, before any pane draws its text
    # (`#plan_reach_bands!`), from the arithmetic the edges' own draws use.
    # Floating panels are drawn after the panes and still cover the bands.
    #
    # A floating panel's border reaches too (plan 1857 G5), and needs none
    # of this: the panel is drawn after every pane, and its border is
    # recorded after its fill and before its text. So its whole band is
    # painted where the border is drawn, out over the panes beneath and in
    # behind the panel's own text.
    #
    # How far a band reaches is the binding's own reach when it has one
    # (`decor.reach.<region>`), else the shader's, and nothing for a shader
    # that declares none (`EdgeBand.reach`).
    #
    # ## What costs nothing
    #
    # With `ShaderFeature` off, `#paint_edge` is one test. With it on and
    # nothing bound, it is a name check and a compare of the database's
    # version against the last read. Only a bound, trusted edge compiles or
    # draws anything, and with no shader declaring reach the panes' pass
    # is one empty-list test each, so the frame is today's.
    @[Part("window")]
    class App
      # Every binding the open file carries, region => shader name, read
      # again only when the file has changed (`@db_data_version` and
      # `@db.commits`, the key `#note_drawn_decorate!` uses).
      @edge_bindings = {} of String => String
      @edge_bindings_key : {Int64, Int64}? = nil

      # Each binding's own reach, region => px, read with `@edge_bindings`
      # (`Burl::FileSettings.reaches`): unclamped, as the file holds it.
      @edge_reaches = {} of String => Int32

      # A layout edge's band that reaches past its line this frame: the
      # whole quad the shader draws on, and the 3 px core the edge itself
      # paints.
      record ReachBand, name : String, shader_name : String, shader : Raylib::Shader,
        full : EdgeBand::Rect, core : EdgeBand::Rect

      @reach_bands = [] of ReachBand

      # The shader `name` paints with this frame: the bind panel's preview,
      # else its binding, nearest first; nil when none, or when the
      # composition view has muted that edge's row (the edge keeps today's
      # thin rule and nothing is recorded, as for a tree icon).
      #
      # A panel's border paints only a shader made for edges, or one that
      # says nothing about its use: a `for ground` shader bound to the
      # panel paints its background and leaves the border plain (plan 1857
      # G2, `Ground.paints_border?`).
      private def edge_shader_name(name : String) : String?
        shader_name = bind_preview_for(name) || EdgeBand.binding_for(@edge_bindings, name) || return
        if Ground.panel_of_border(name)
          return unless Ground.paints_border?(@shader_sources[shader_name]?)
        end
        return if @animation_gate.composition.muted?(name, shader_name)
        shader_name
      end

      # How far the edge `region` reaches with `shader_name` (`EdgeBand.reach`).
      # **The one place reach is decided**: the plan and the edge's own
      # paint both ask it. While the bind panel previews `shader_name` on
      # this edge, the reach is the panel's slider; otherwise it is the
      # binding's own, stored under the region the binding was found by.
      private def reach_for(region : String, shader_name : String) : Int32
        own = ShaderPragmas.reach(@shader_sources[shader_name]?)
        chosen =
          if bind_preview_for(region) == shader_name && bind_reach_previews?(region)
            bind_reach.value
          else
            EdgeBand.binding_region_for(@edge_bindings, region).try { |r| @edge_reaches[r]? }
          end
        EdgeBand.reach(region, own, chosen)
      end

      # Paints a band over the edge `name` drew into (x, y, w, h), when a
      # trusted shader is bound to it, and answers the band's rectangle so
      # the caller records it: the band is wider than the rule, and the
      # "no ink outside the declared regions" rule needs it declared.
      # Nil, with nothing drawn, in every other case. A layout edge's band
      # with reach paints only its core here; the panes painted, or will
      # paint, the rest (`#paint_reach_bands_in`), and the whole band is
      # answered. A panel border's paints whole, here.
      protected def paint_edge(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : {Int32, Int32, Int32, Int32}?
        return unless ShaderFeature.on?
        return unless EdgeBand.edge?(name)
        refresh_edge_bindings!
        shader_name = edge_shader_name(name) || return
        shader = icon_shader(shader_name) || return
        reach = reach_for(name, shader_name)
        bx, by, bw, bh = EdgeBand.rect(x, y, w, h, reach)
        return if bw < 1 || bh < 1

        started = Time.instant
        animated =
          if reach > 0 && EdgeBand::LAYOUT_REACH_EDGES.includes?(name)
            cx, cy, cw, ch = EdgeBand.rect(x, y, w, h)
            Raylib.begin_scissor_mode(cx, cy, cw, ch)
            drew = draw_edge_quad(shader, shader_name, name, {bx, by, bw, bh})
            Raylib.end_scissor_mode
            drew
          else
            draw_edge_quad(shader, shader_name, name, {bx, by, bw, bh})
          end

        cells = @mode == Mode::Composition ? [{bx, by, bw, bh}] of AnimationGate::Rect : nil
        @animation_gate.record!(shader_name, name,
          (Time.instant - started).total_milliseconds, animated, cells, animated ? {bx, by, bw, bh} : nil)
        {bx, by, bw, bh}
      end

      # One band's quad: the whole rectangle `band`, its uniforms as an
      # icon's, flushed. True when the shader animates.
      private def draw_edge_quad(shader : Raylib::Shader, shader_name : String, name : String, band : EdgeBand::Rect) : Bool
        bx, by, bw, bh = band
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
        uniforms.animated?
      end

      # The line each layout edge draws this frame, by the arithmetic its
      # own draw uses: `#draw_divider`, `#draw_context_pane`'s rule,
      # `#draw_context_header`'s rule and the footer's `hrule`.
      private def layout_edge_lines : Array({String, EdgeBand::Rect})
        lines = [] of {String, EdgeBand::Rect}
        cx = @context_pane_x
        ThinLines.vrule_rect(@tree_pane_width, 0, content_h).try { |r| lines << {"divider", r} }
        ThinLines.vrule_rect(cx, 0, content_h).try { |r| lines << {"context.rule", r} }
        ThinLines.hrule_rect(cx, ROW_HEIGHT, @window_w - cx).try { |r| lines << {"context.header_rule", r} }
        ThinLines.hrule_rect(0, footer_y, @window_w).try { |r| lines << {"footer.rule", r} }
        lines
      end

      # The frame `@reach_bands` was planned in.
      @reach_planned_frame : Int32? = nil

      # This frame's reaching bands: every layout edge bound to a trusted
      # shader that declares reach. Planned by the first pane that asks
      # (`#paint_reach_bands_in`), which is before any of them draws text.
      private def plan_reach_bands! : Nil
        @reach_planned_frame = @frame
        @reach_bands.clear
        return unless ShaderFeature.on?
        refresh_edge_bindings!
        layout_edge_lines.each do |(name, line)|
          shader_name = edge_shader_name(name) || next
          reach = reach_for(name, shader_name)
          next if reach <= 0
          shader = icon_shader(shader_name) || next
          x, y, w, h = line
          @reach_bands << ReachBand.new(name, shader_name, shader,
            EdgeBand.rect(x, y, w, h, reach), EdgeBand.rect(x, y, w, h))
        end
      end

      # The panes a band can reach into, which tile the window: the tree,
      # body and CONTEXT columns down to `#content_h`, the strips between
      # them and the footer (the search drawer and the two offers), and the
      # footer. Each column runs to the next one's edge, so the gutters
      # beside the body belong to it.
      def reach_panes : NamedTuple(tree: EdgeBand::Rect, body: EdgeBand::Rect, context: EdgeBand::Rect,
        strips: EdgeBand::Rect, footer: EdgeBand::Rect)
        tw = {@tree_pane_width, 0}.max
        cx = {@context_pane_x, tw}.max
        {tree:    {0, 0, tw, content_h},
         body:    {tw, 0, cx - tw, content_h},
         context: {cx, 0, {@window_w - cx, 0}.max, content_h},
         strips:  {0, content_h, @window_w, {footer_y - content_h, 0}.max},
         footer:  {0, footer_y, @window_w, {@window_h - footer_y, 0}.max}}
      end

      # Each reaching band's part inside `pane`, less its core, painted now:
      # called by each pane after its fill and before its text. Its own
      # scissor, so it is called outside the pane's.
      def paint_reach_bands_in(pane : EdgeBand::Rect) : Nil
        plan_reach_bands! unless @reach_planned_frame == @frame
        return if @reach_bands.empty?
        @reach_bands.each do |band|
          piece = EdgeBand.intersect(band.full, pane) || next
          EdgeBand.subtract(piece, band.core).each do |(x, y, w, h)|
            Raylib.begin_scissor_mode(x, y, w, h)
            draw_edge_quad(band.shader, band.shader_name, band.name, band.full)
            Raylib.end_scissor_mode
          end
        end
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
      #
      # Written as nobody: a scenario's file stands for one received, so
      # nothing signs it (SHADER-TRUST; `shader-signed:` signs one).
      def install_edge_shader!(name : String) : Nil
        shaders = Burl::Shaders.new(@db.db, nil)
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
        @edge_reaches = Burl::FileSettings.reaches(@db.db)
        @edge_bindings_key = key
      rescue SQLite3::Exception
        @edge_bindings = {} of String => String
        @edge_reaches = {} of String => Int32
      end
    end
  end
end
