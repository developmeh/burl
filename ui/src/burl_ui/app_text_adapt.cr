require "./app"
require "./ground"
require "./text_adapt"

module Burl
  module UI
    # Text over a ground changes color, the ground does not (plan 1857
    # TEXT-ADAPT; `TextAdapt` has the rule and Paul's words). This file is
    # the app's half: it knows, while a frame draws, which surface each
    # piece of text lands on, and it measures each ground after the frame.
    #
    # ## Measuring a ground
    #
    # A ground is a shader, so what it looks like is known only to the
    # GPU. After a frame, outside the frame's own render target,
    # `#measure_grounds!` draws each ground the frame drew a second time,
    # into a small texture (`TextAdapt::MEASURE_COLS` cells across, one row per
    # `TextAdapt::MEASURE_ROW` pixels down), with the pane's own size as its
    # `resolution`, and reads it back as a `GroundProfile`. The next frame's
    # text uses it. A still ground is measured again only when its
    # rectangle or its source changes; an animated one once in every
    # `TextAdapt::ANIMATED_MEASURE_EVERY` frames it draws
    # (`TextAdapt::MeasureSchedule`, plan 1857 TEXT-ADAPT-N).
    #
    # Reading a texture back waits for the GPU to finish drawing it. The
    # shader bench's adapting-text arms time that.
    #
    # ## Which surface text lands on
    #
    # In paint order, every ground (`#note_ground_surface!`) and every
    # floating panel (`#note_panel_surface!`) the frame drew. Text whose
    # top-left lies in a surface takes the last one: a panel's own ground
    # when it has one, nothing when it is a plain panel over a pane's
    # ground.
    @[Part("window")]
    class App
      record GroundSurface, x : Int32, y : Int32, w : Int32, h : Int32, region : String?

      # A ground to measure after the frame: its region, shader and rect,
      # and whether it moves.
      record GroundToMeasure, region : String, shader : String, rect : EdgeBand::Rect, animated : Bool

      @ground_surfaces = [] of GroundSurface
      @grounds_drawn = [] of GroundToMeasure
      @ground_profiles = {} of String => GroundProfile
      # When each ground is measured again, from what it was measured
      # from: its shader, its rect and its source.
      @measure_schedule = TextAdapt::MeasureSchedule.new
      @measure_targets = {} of {Int32, Int32} => Raylib::RenderTexture2D
      # Each line this frame drew in a changed color, for the manifest:
      # "<region> <x> <y> <w> <h> <old #rrggbb> <new #rrggbb> <ground luminance>",
      # the luminance being the line's average, as `TextAdapt` read it.
      @adapted_lines = [] of String

      def note_ground_surface!(region : String, shader : String, rect : EdgeBand::Rect, animated : Bool) : Nil
        x, y, w, h = rect
        @ground_surfaces << GroundSurface.new(x, y, w, h, region)
        @grounds_drawn << GroundToMeasure.new(region, shader, rect, animated)
      end

      def note_panel_surface!(rect : EdgeBand::Rect) : Nil
        x, y, w, h = rect
        @ground_surfaces << GroundSurface.new(x, y, w, h, nil)
      end

      # A new frame. The grounds the last frame drew stay queued for
      # `#measure_grounds!`, which runs between frames.
      def forget_ground_surfaces! : Nil
        @ground_surfaces.clear
        @adapted_lines.clear
      end

      # Called between frames, outside any render target (`ui.cr`).
      def measure_grounds! : Nil
        drawn = @grounds_drawn
        @grounds_drawn = [] of GroundToMeasure
        return if drawn.empty?
        drawn.each do |g|
          source = @shader_sources[g.shader]? || next
          key = "#{g.shader} #{g.rect.join(' ')} #{source.hash}"
          next unless @measure_schedule.frame_drawn?(g.region, key, g.animated)
          profile = measure_ground(g) || next
          @ground_profiles[g.region] = profile
          @measure_schedule.measured!(g.region, key)
        end
      end

      private def measure_ground(g : GroundToMeasure) : GroundProfile?
        shader = icon_shader(g.shader) || return
        x, y, w, h = g.rect
        cols = {TextAdapt::MEASURE_COLS, w}.min
        rows = {h // TextAdapt::MEASURE_ROW, 1}.max
        target = (@measure_targets[{cols, rows}] ||= Raylib.load_render_texture(cols, rows))
        Raylib.begin_texture_mode(target)
        Raylib.clear_background(Palette.background)
        Raylib.begin_shader_mode(shader)
        pending = PendingIcon.new(shader, g.shader, x.to_f32, y.to_f32, w.to_f32, h.to_f32,
          0f32, 0f32, Palette.text, Palette.background)
        push_icon_uniforms(pending, @frame.to_f32, @elapsed.to_f32)
        Raylib.draw_texture_pro(icon_quad_texture,
          Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32),
          Raylib::Rectangle.new(x: 0f32, y: 0f32, width: cols.to_f32, height: rows.to_f32),
          Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
        RLGL.draw_render_batch_active
        Raylib.end_shader_mode
        Raylib.end_texture_mode
        image = Raylib.load_image_from_texture(target.texture)
        colors = Raylib.load_image_colors(image)
        lum = Array(Float64).new(cols * rows) do |i|
          # A render texture's rows come back bottom first.
          r, c = i.divmod(cols)
          px = colors[(rows - 1 - r) * cols + c]
          Theme::RGB.new(px.r, px.g, px.b).luminance
        end
        Raylib.unload_image_colors(colors)
        Raylib.unload_image(image)
        GroundProfile.new(x, y, w, h, cols, rows, lum)
      end

      # The color `color` is drawn in at (x, y): itself, unless it lands on
      # a measured ground and Text contrast is on. Blank text draws no ink,
      # so it keeps its color and is not recorded: its box is a pixel or two
      # wide, and the ground under so narrow a box can jump from its
      # neighbors' by more than the 1.5:1 step (ground-night-sky-help's
      # empty help line over a star, once an animated ground was read back
      # once in N frames, plan 1857 TEXT-ADAPT-N).
      private def adapted_ink(text : String, x : Float32, y : Int32, size : Int32, color : Raylib::Color,
                              face : Fonts::Face) : Raylib::Color
        return color if @ground_surfaces.empty? || text.blank?
        cap = text_adapt_ratio || return color
        xi = x.to_i
        surface = @ground_surfaces.reverse_each.find { |s| xi >= s.x && xi < s.x + s.w && y >= s.y && y < s.y + s.h }
        region = surface.try(&.region) || return color
        profile = @ground_profiles[region]? || return color
        w = {pen_advance(text, size, face).to_i, 1}.max
        old = Theme::RGB.new(color.r, color.g, color.b)
        fill = Theme::RGB.new(Palette.background.r, Palette.background.g, Palette.background.b)
        line_h = size + TEXT_LINE_GAP
        got = TextAdapt.ink_for(old, fill, xi, xi + w, y, line_h, profile, cap.to_f64)
        return color if got == old
        lg = profile.average(xi, xi + w, y, y + line_h) || 0.0
        # The box is a pixel wider each side than the pen's advance: a glyph
        # can overhang it, and the manifest's box is where the line drew.
        @adapted_lines << "#{region} #{xi - 1} #{y} #{w + 2} #{line_h} #{old.to_hex} #{got.to_hex} #{lg.round(4)}"
        Raylib::Color.new(r: got.r, g: got.g, b: got.b, a: color.a)
      end

      # A kit panel's text (Help, say) takes the same change: the canvas asks
      # here for the colour of each piece of text it draws.
      def kit_text_colour(text : String, x : Int32, y : Int32, size : Int32, colour : Raylib::Color) : Raylib::Color
        adapted_ink(text, x.to_f32, y, size, colour, Fonts::Face::Regular)
      end

      # The space between lines that a text's own height leaves out, so a
      # line of `size` text stands for a row of `size + TEXT_LINE_GAP`.
      TEXT_LINE_GAP = 6

      # The `text-adapt-off` step: text keeps its own colors for the run,
      # the setting untouched, as the "-text-off" half of the scenarios
      # that compare a frame with and without the change.
      def text_adapt_off! : Nil
        @text_adapt_forced_off = true
      end

      @text_adapt_forced_off = false

      # The ratio body text over a ground keeps: the Text contrast setting,
      # the file's pin first, or nil when it is Off or the step says off.
      def text_adapt_ratio : Float32?
        @text_adapt_forced_off ? nil : @settings.ground_contrast_ratio
      end

      # The manifest's record of what text over a ground did this frame.
      def text_adapt_manifest(j : JSON::Builder) : Nil
        j.field "text_adapt", text_adapt_ratio
        j.field "adapted" { j.array { @adapted_lines.each { |l| j.string l } } }
      end

      # Frees the measuring textures (`App#close`'s company).
      def free_measure_targets! : Nil
        @measure_targets.each_value { |t| Raylib.unload_render_texture(t) }
        @measure_targets.clear
      end
    end
  end
end
