require "./app"
require "./stamp_clock"
require "./stamp_page"

module Burl
  module UI
    # Stamps on a note's page (plan 1857, ADR-0062 design F; Paul, 2026-11-27:
    # "pin them anywhere on the view", "1 A 2 A", and items 1 to 4 A).
    #
    # **Where it draws.** A stamp is a spot in the note's content space
    # (`StampPage`), and every note body, in every format and view, is drawn
    # by `#draw_body_pane` under one scroll and one origin. So both of that
    # method's paths, the structured views and the editor, call
    # `#draw_page_stamps` once, after their text and before anything drawn
    # over the text: a recipe's RUN bar and panel come after, and cover a
    # stamp under them (item 3 A). Nothing here asks which format it is.
    #
    # **Over the text, not through it.** The shader draws an alpha layer, as
    # an edge does after its rule: transparent where it draws nothing.
    #
    # **The trust gate is the same one.** `#icon_shader` answers nil for an
    # untrusted file, a missing shader or one that will not build, and then
    # nothing draws. A stamp never brings code: it names a shader by name.
    class App
      @stamp_clock = StampClock.new
      # The duration each shader's source declares, by shader name, with the
      # source's hash it was read from, so an edited shader is read again.
      @stamp_durations = {} of String => {UInt64, Float64}
      # How many rows of content this frame drew, for the page's height:
      # set by `#draw_page_stamps`, read by the hover and the drop.
      @stamp_page_rows = 0

      # The live stamps of the note the body shows, or none.
      private def live_stamps : Array(Burl::Stamps::Stamp)
        id = @body_note_id || return [] of Burl::Stamps::Stamp
        sid = @db.db.query_one?("SELECT stable_id FROM notes WHERE id = :id", id, as: String)
        return [] of Burl::Stamps::Stamp unless sid
        Burl::Stamps.new(@db.db).live(sid)
      rescue SQLite3::Exception
        [] of Burl::Stamps::Stamp
      end

      # Whether this frame's body is a note's page a stamp can be on: any note
      # in any format, not a reference and not the Updates view.
      def page_stamps_shown? : Bool
        ShaderFeature.on? && !@body_note_id.nil? && @shown.nil? && !updates_shown?
      end

      # --- the page ---------------------------------------------------------

      # The visible page, on screen: the body pane's width, from the text's
      # top to the pane's bottom.
      def stamp_page_rect : {Int32, Int32, Int32, Int32}
        {@body_pane_x, body_text_top, @body_pane_width, stamp_pane_bottom - body_text_top}
      end

      private def stamp_pane_bottom : Int32
        body_text_top + body_visible_rows * ROW_HEIGHT
      end

      private def stamp_scroll_px : Int32
        @body_scroll.offset * ROW_HEIGHT
      end

      # The page's height for the clamp: the larger of the content drawn and
      # the whole pane below the text's top (item 4 A). The whole pane, not
      # the rows left visible: a recipe's RUN bar or panel takes rows from
      # the visible count, and a page that shrank with it would push a
      # sticker up from under the panel, which must cover it (item 3 A) and
      # not move it.
      private def stamp_page_h : Int32
        {@stamp_page_rows * ROW_HEIGHT, content_h - body_text_top}.max
      end

      # Where a stamp is drawn, top-left and side. A draw position only: the
      # stored spot is read, never written.
      def stamp_screen_rect(stamp : Burl::Stamps::Stamp) : {Int32, Int32, Int32}
        side = stamp.size_cells * ROW_HEIGHT
        x, y = StampPage.screen(stamp.x, stamp.y, side, @body_pane_x, body_text_top,
          stamp_scroll_px, stamp_page_h, ROW_HEIGHT)
        {x, y, side}
      end

      # Whether any of a stamp's square is on the visible page.
      private def stamp_on_page?(x : Int32, y : Int32, side : Int32) : Bool
        px, py, pw, ph = stamp_page_rect
        x < px + pw && x + side > px && y < py + ph && y + side > py
      end

      # Once per frame, from both of `#draw_body_pane`'s paths, after the text:
      # every live stamp, inside the page's own scissor so one scrolled above
      # the text's top is cut there, then the hover's outline and x. `rows` is
      # how many rows that path laid out.
      def draw_page_stamps(rows : Int32) : Nil
        @stamp_page_rows = rows
        return unless page_stamps_shown?
        stamps = live_stamps
        return if stamps.empty?
        px, py, pw, ph = stamp_page_rect
        Raylib.begin_scissor_mode(px, py, pw, ph)
        stamps.each do |stamp|
          next if stamp_being_moved?(stamp.lineage)
          x, y, side = stamp_screen_rect(stamp)
          next unless stamp_on_page?(x, y, side)
          paint_shader_stamp(stamp.shader, stamp.lineage, stamp.animation, x, y, side)
        end
        draw_stamp_hover
        Raylib.end_scissor_mode
        # The body surface's own scissor, which this one replaced.
        Raylib.begin_scissor_mode(@body_pane_x, 0, @body_pane_width, content_h)
      end

      # One stamp's draw: the shader's quad, its `time` from the stamp clock,
      # `duration` pushed when the shader declares the uniform, and the draw
      # recorded with the repaint gate. A once-stamp that has finished records
      # itself as not animated, so the gate stops forcing repaints for it.
      # The whole square is drawn; a scissor does any cutting, so a stamp at
      # the page's edge is cut and not squeezed.
      private def paint_shader_stamp(name : String, clock_key : String, animation : String,
                                     x : Int32, y : Int32, side : Int32, starter : Bool = false) : Nil
        shader = (starter ? own_sticker_shader(name) : icon_shader(name)) || return
        return if @animation_gate.composition.muted?("stamp", name)
        duration = stamp_duration(name)
        reading = @stamp_clock.read(clock_key, animation, @elapsed, duration)

        started = Time.instant
        uniforms = (@icon_uniforms[shader.id] ||= IconUniforms.new(shader))
        pending = PendingIcon.new(shader, name, x.to_f32, y.to_f32, side.to_f32, side.to_f32,
          0f32, 0f32, Chrome.border, Palette.background)
        Raylib.begin_shader_mode(shader)
        push_icon_uniforms(pending, @frame.to_f32, reading.time)
        push_stamp_duration(shader, duration)
        Raylib.draw_texture_pro(icon_quad_texture,
          Raylib::Rectangle.new(x: 0f32, y: 0f32, width: 1f32, height: 1f32),
          Raylib::Rectangle.new(x: pending.x, y: pending.y, width: pending.w, height: pending.h),
          Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
        RLGL.draw_render_batch_active
        Raylib.end_shader_mode

        cells = @mode == Mode::Composition ? [{x, y, side, side}] of AnimationGate::Rect : nil
        @animation_gate.record!(name, "stamp", (Time.instant - started).total_milliseconds,
          uniforms.animated? && reading.running, cells)
      end

      private def stamp_duration(name : String) : Float64
        source = @shader_sources[name]? || StickerShaders::ALL[name]? || ""
        key = source.hash
        if (cached = @stamp_durations[name]?) && cached[0] == key
          return cached[1]
        end
        duration = StampClock.duration(source)
        @stamp_durations[name] = {key, duration}
        duration
      end

      # `uniform float duration;` (seconds), when the shader declares it.
      private def push_stamp_duration(shader : Raylib::Shader, duration : Float64) : Nil
        loc = Raylib.get_shader_location(shader, "duration")
        return if loc == -1
        d = duration.to_f32
        Raylib.set_shader_value(shader, loc, pointerof(d), Raylib::ShaderUniformDataType::Float.to_i)
      end

      # A database swap: the starts mean something else in the new file.
      protected def clear_stamp_state! : Nil
        @stamp_clock.clear
        @stamp_durations.clear
      end

      # The `stamp-place:<shader>:<x>:<y>:<animation>:<size>` step: pins a
      # stamp at (`x`, `y`), in eighths of a cell, on the note the body shows,
      # with the time pinned. Run after the shader is in the file and
      # `shader-feature-on` has adopted it.
      def place_stamp_for_scenario!(args : String) : Nil
        shader, x, y, animation, size = args.split(':')
        id = @body_note_id || raise ArgumentError.new("stamp-place: no note is shown")
        Burl::Stamps.new(@db.db).place(id, shader, x.to_i, y.to_i, animation, size.to_i,
          at: "2026-01-01T00:00:00.000Z")
      end
    end
  end
end
