require "./app"
require "./stamp_clock"
require "./stamp_page"
require "./app_stamp_picture_draw"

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
    @[Part("window")]
    class App
      @stamp_clock = StampClock.new
      # The duration each shader's source declares, by shader name, with the
      # source's hash it was read from, so an edited shader is read again.
      @stamp_durations = {} of String => {UInt64, Float64}
      # How many rows of content this frame drew, for the page's height:
      # set by `#draw_page_stamps`, read by the hover and the drop.
      @stamp_page_rows = 0
      # Each page sticker this frame drew or left waiting, for the render
      # rules: "fire waiting", "picture drawn" (`#manifest_stamps`).
      @stamps_drawn = [] of String
      # The lineages of the page stickers this frame actually drew. A sticker
      # left waiting (its shader not enabled, its picture not loaded) is not
      # on screen, so it has no hover, no press and no drag (review 2045 item
      # 1 A; Paul, 2026-12-01: "when I disable shaders the stamps are still
      # drawing selection boxes. I should not see those"). A press reads the
      # set the previous frame's draw left.
      @stamp_lineages_drawn = Set(String).new
      # Every shader name the sticker path has asked for this session: the
      # render rules' witness that a picture sticker's row is never
      # resolved as a shader (`stamp_shader_asked picture no`).
      @stamp_shader_asks = Set(String).new
      # Whether the last `#paint_stamp` drew a caption: read off the draw
      # itself, so the manifest says what was drawn and not what should be.
      @stamp_caption_drew = false
      # Whether the last `#paint_stamp` drew a sticker that is still playing,
      # read off its clock reading; and, per frame, each page sticker's state
      # for the render rules ("picture playing", "fire resting").
      @stamp_running = false
      @stamp_plays = [] of String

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
        ShaderFeature.on? && !@body_note_id.nil? && @shown.nil? && !updates_shown? && !to_accept_page_shown?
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
        @stamps_drawn.clear
        @stamp_lineages_drawn.clear
        forget_stamp_hover_drawn!
        forget_stamp_ghost_drawn!
        @stamp_plays.clear
        on_screen = Set(String).new
        # A sticker being dragged is still on screen: moving it must not
        # replay it.
        @stamp_drag.try(&.lineage).try { |lineage| on_screen << lineage }
        stamps = page_stamps_shown? ? live_stamps : [] of Burl::Stamps::Stamp
        if stamps.empty?
          @stamp_clock.settle!(on_screen)
          return
        end
        px, py, pw, ph = stamp_page_rect
        Raylib.begin_scissor_mode(px, py, pw, ph)
        stamps.each do |stamp|
          next if stamp_being_moved?(stamp.lineage)
          x, y, side = stamp_screen_rect(stamp)
          next unless stamp_on_page?(x, y, side)
          on_screen << stamp.lineage
          drew = paint_stamp(stamp.shader, stamp.image_hash, stamp.caption, stamp.lineage, stamp.animation, x, y, side)
          captioned = @stamp_caption_drew
          @stamp_lineages_drawn << stamp.lineage if drew
          @stamps_drawn << "#{stamp.shader} #{drew ? "drawn" : "waiting"}#{captioned ? " captioned" : ""}"
          @stamp_plays << "#{stamp.shader} #{@stamp_running ? "playing" : "resting"}" if drew
        end
        # Which stickers left the screen since the last pass, so a play-once
        # one plays again when it comes back (`StampClock#settle!`).
        @stamp_clock.settle!(on_screen)
        draw_stamp_hover
        Raylib.end_scissor_mode
        # The body surface's own scissor, which this one replaced.
        Raylib.begin_scissor_mode(@body_pane_x, 0, @body_pane_width, content_h)
      end

      # One sticker of any kind at (`x`, `y`), then its caption, if any, at
      # its foot. **The row decides, before any shader lookup** (the
      # coordinator's ruling, 2026-11-27): a row with a picture is a picture
      # sticker, drawn as data (`app_stamp_picture_draw.cr`), and its
      # `shader` column (`StampPanel::PICTURE`) is never resolved as a
      # shader name. Only a row without a picture is a shader sticker. So a
      # person's own shader named `picture` keeps working on edges, icons
      # and as a shader sticker. True when its picture or shader drew.
      private def paint_stamp(shader : String, image_hash : String?, caption : String?, clock_key : String,
                              animation : String, x : Int32, y : Int32, side : Int32, starter : Bool = false) : Bool
        @stamp_running = false
        drew = if image_hash
                 drew_picture, @stamp_running = paint_picture_stamp(image_hash, clock_key, animation, x, y, side)
                 drew_picture
               else
                 paint_shader_stamp(shader, clock_key, animation, x, y, side, starter)
               end
        # A caption is part of its sticker: a sticker that waits for Enable
        # shows nothing, its caption included (the coordinator's ruling,
        # 2026-11-27, A; found on the real-display pass as a caption floating
        # alone over a waiting fire sticker).
        @stamp_caption_drew = drew && paint_stamp_caption(caption, x, y, side)
        drew
      end

      # One stamp's draw: the shader's quad, its `time` from the stamp clock,
      # `duration` pushed when the shader declares the uniform, and the draw
      # recorded with the repaint gate. A once-stamp that has finished records
      # itself as not animated, so the gate stops forcing repaints for it.
      # The whole square is drawn; a scissor does any cutting, so a stamp at
      # the page's edge is cut and not squeezed.
      private def paint_shader_stamp(name : String, clock_key : String, animation : String,
                                     x : Int32, y : Int32, side : Int32, starter : Bool = false) : Bool
        @stamp_shader_asks << name
        shader = (starter ? own_sticker_shader(name) : icon_shader(name)) || return false
        return false if @animation_gate.composition.muted?("stamp", name)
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
        @stamp_running = reading.running
        @animation_gate.record!(name, "stamp", (Time.instant - started).total_milliseconds,
          uniforms.animated? && reading.running, cells, uniforms.animated? ? {x, y, side, side} : nil)
        true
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
        unload_picture_textures!
      end

      # Each page sticker the frame drew or left waiting (plan 1857 S1d, the
      # coordinator's ruling A): "fire waiting" beside "picture drawn" is
      # the whole of "a picture is data" in an unenabled file.
      private def manifest_stamps(j : JSON::Builder) : Nil
        j.field "stamps" { j.array { @stamps_drawn.each { |s| j.string s } } }
        j.field "stamp_shader_asks" { j.array { @stamp_shader_asks.to_a.sort!.each { |s| j.string s } } }
        j.field "stamp_plays" { j.array { @stamp_plays.each { |s| j.string s } } }
        j.field "stamp_hover", @stamp_hover_drawn || "none"
        j.field "stamp_ghost", @stamp_ghost_drawn || "none"
        manifest_stamp_panel(j)
      end

      # The open panel's tiles by label in grid order, "+ picture" last; the
      # tiles drawn still; the visible tiles that drew nothing; the chosen
      # tile; the line under the grid; and whether Place is on (plan 1857
      # PICTURE-REOPEN, PICTURE-KEYS and STARTER-VANISHES). Null while the
      # panel is closed. Only the pixels said any of this before.
      private def manifest_stamp_panel(j : JSON::Builder) : Nil
        panel = @stamp_panel
        unless panel
          j.field "stamp_panel", nil
          return
        end
        add = "#{STAMP_ADD_PLUS} #{STAMP_ADD_WORD}"
        j.field "stamp_panel" do
          j.object do
            j.field "tiles" { j.array { panel.choices.each { |c| j.string c.label }; j.string add } }
            j.field "still" { j.array { panel.choices.each { |c| j.string c.label if c.still } } }
            j.field "blank" { j.array { @stamp_tiles_blank.each { |label| j.string label } } }
            j.field "chosen", panel.add_tile_chosen? ? add : panel.chosen.try(&.label)
            j.field "line", stamp_label_words(panel)
            j.field "place", stamp_place_on?(panel) ? "on" : "grey"
          end
        end
      end

      # The `stamp-place:<shader>:<x>:<y>:<animation>:<size>[:<caption>]` step
      # (underscores in the caption stand for spaces): pins a
      # stamp at (`x`, `y`), in eighths of a cell, on the note the body shows,
      # with the time pinned. Run after the shader is in the file and
      # `shader-feature-on` has adopted it.
      # The `stamp-place-picture:<file>:<x>:<y>:<animation>:<size>[:<caption>]`
      # step: pins one of burl's picture stickers, named by its file (as
      # `shipit.gif`), copying its GIF into the note as a placing would.
      # Underscores in the caption stand for spaces.
      def place_picture_for_scenario!(args : String) : Nil
        file, x, y, animation, size, caption = (args.split(':') + [""]).first(6)
        sticker = StickerPictures::ALL.find { |s| s.file == file } || raise ArgumentError.new("stamp-place-picture: no sticker #{file}")
        id = @body_note_id || raise ArgumentError.new("stamp-place-picture: no note is shown")
        hash = sticker.hash_hex
        store_stamp_picture!(id, sticker.file, sticker.bytes, hash)
        Burl::Stamps.new(@db.db).place(id, StampPanel::PICTURE, x.to_i, y.to_i, animation, size.to_i,
          image_hash: hash, caption: caption.tr("_", " ").presence, at: "2026-01-01T00:00:00.000Z")
      end

      def place_stamp_for_scenario!(args : String) : Nil
        shader, x, y, animation, size, caption = (args.split(':') + [""]).first(6)
        id = @body_note_id || raise ArgumentError.new("stamp-place: no note is shown")
        Burl::Stamps.new(@db.db).place(id, shader, x.to_i, y.to_i, animation, size.to_i,
          caption: caption.tr("_", " ").presence, at: "2026-01-01T00:00:00.000Z")
      end
    end
  end
end
