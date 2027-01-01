require "./app"
require "./puml_fence"

module Burl
  module UI
    # A PlantUML fence drawn as a diagram in the reading view (plan 1591,
    # slice 1; REVIEW 1592 A, B, E and REVIEW 2157 G, H). The shard draws it
    # in the svg worker child (app_svg_jobs.cr), and it is laid out like an
    # SVG attachment: a small "plantuml" label, then the picture, fitted to
    # the column's width and never scaled up (1592 E). Until the picture
    # lands it is a 4-row box saying "[diagram drawing]" (2157 G). A click
    # on a drawn diagram opens it at natural size in a floating panel
    # (2157 H), which Esc or a click outside it closes.
    #
    # A fence the shard would not draw, or one whose drawing crashed or
    # ran out of time, is laid out as code, as every fence was before.
    @[Part("window")]
    class App
      # How far a diagram's boxes sit from the page, toward the text (REVIEW
      # 2161 K).
      PUML_BAND_PERCENT = 12

      # The rows a fence waits in before its size is known (2157 G).
      PUML_WAITING_ROWS = 4

      # The drawn diagrams a click may open, per layout, in the order the
      # layout met them: each one's key, its text and its natural size.
      MAX_PUML_OPENS   = 32
      PUML_OPEN_PREFIX = "puml-open:"
      @puml_opens = [] of {InlineImages::Key, String, {Float64, Float64}}

      # The diagram the full-size panel shows, the mode it returns to, and
      # how far it is scrolled, in panel pixels.
      @puml_view : {InlineImages::Key, String, {Float64, Float64}}? = nil
      @puml_view_return : Mode = Mode::Tree
      @puml_view_scroll = {0, 0}

      def self.puml_open_action(index : Int32) : String
        "#{PUML_OPEN_PREFIX}#{index}"
      end

      # Lays `node` out as a diagram and answers true, or answers false
      # and lays out nothing, so the caller draws it as code. Inside a card
      # a fence stays code: a card is already a band with a header row.
      private def append_puml(lines : Array(StyledLine), node : Markdown::Node, indent : Int32) : Bool
        return false if @md_embedding || !PumlFence.fence?(Markdown.code_language(node))
        source = node.literal
        key = puml_key(source)
        return false if @puml_refusals.has_key?(key)
        natural = @svg_sizes[key]?
        return false if natural.is_a?(ImageFailure)
        max_w = image_max_width
        # Fit to the column's width and never scale up (1592 E): no height
        # cap, so a long sequence stays as wide as the column.
        w, h = natural ? InlineImages.fit_svg(natural[0], natural[1], max_w, Int32::MAX) : {max_w, ROW_HEIGHT * PUML_WAITING_ROWS}
        return false unless w > 0 && h > 0
        width = svg_textures.width_for(key, SvgRaster.raster_width(w))
        entry = svg_textures.cached(key, width)
        return false if entry.is_a?(ImageFailure)
        lines << StyledLine.new([StyledSpan.new(PumlFence::LABEL, Palette.muted, CODE_HEADER_SIZE)], indent)
        image = if entry
                  SpanImage.new(name: PumlFence::LABEL, state: IMAGE_STATE_DRAWN, texture: entry.texture,
                    raster: {key, width})
                else
                  SpanImage.new(name: PumlFence::LABEL, state: IMAGE_STATE_DRAWING,
                    svg: PumlRequest.new(key, source, width, puml_skin))
                end
        action = natural && entry ? puml_open_slot(key, source, natural) : nil
        append_wrapped(lines, [StyledSpan.new("", Raylib::WHITE, @settings.font_size,
          box: SpanBox.new(dy: 0, w: w, h: h), image: image, action: action)], indent)
        true
      end

      # Slice 2 (REVIEW 1592 C): a fence that is code because the shard
      # would not draw it says why on the band's first row, in the error
      # ink, "not drawn: <reason> (line N)", wrapped to the band. Nothing
      # for any other fence, or inside a card.
      private def append_puml_reason(lines : Array(StyledLine), node : Markdown::Node, indent : Int32) : Nil
        return if @md_embedding || !PumlFence.fence?(Markdown.code_language(node))
        return unless reason = puml_reason(puml_key(node.literal))
        size = @settings.font_size
        room = {body_text_width - indent - STRUCT_INDENT_PX - EMBED_PAD, ROW_HEIGHT}.max
        puml_wrap(reason, room, size).each do |row|
          lines << StyledLine.new([StyledSpan.new(row, Chrome.error, size)], indent + STRUCT_INDENT_PX)
        end
      end

      # The row's words, or nil when the fence was drawn or is still waiting.
      private def puml_reason(key : InlineImages::Key) : String?
        if refusal = @puml_refusals[key]?
          line = refusal.line
          return line ? "not drawn: #{refusal.reason} (line #{line})" : "not drawn: #{refusal.reason}"
        end
        return PUML_FAILED if @svg_sizes[key]?.is_a?(ImageFailure)
        nil
      end

      # A drawing that crashed the child or ran out of time names no line.
      PUML_FAILED = "not drawn: drawing it failed or took too long"

      # `text` in rows no wider than `width`, broken between words; a word
      # wider than a row is a row of its own.
      private def puml_wrap(text : String, width : Int32, size : Int32) : Array(String)
        rows = [] of String
        current = ""
        text.split(' ').each do |word|
          trial = current.empty? ? word : "#{current} #{word}"
          if current.empty? || measure_text(trial, size) <= width
            current = trial
          else
            rows << current
            current = word
          end
        end
        rows << current unless current.empty?
        rows
      end

      # The notebook's scheme as the shard's skinparams (slice 3, REVIEW
      # 1592 D): the page (base00), the text (base05), the boxes' band and
      # their lines (base03). The band is the page moved
      # `PUML_BAND_PERCENT` toward the text, under every scheme (REVIEW 2161
      # K): base01 was a heavy gray under burl's own scheme and one step off
      # the page under One Light.
      private def puml_skin : String
        theme = Palette.current
        band = theme.base00.toward(theme.base05, PUML_BAND_PERCENT)
        PumlFence.skin(theme.base00.to_hex, theme.base05.to_hex, band.to_hex, theme.base03.to_hex)
      end

      # A fence's key under the scheme it is drawn in: another scheme is
      # another picture.
      private def puml_key(source : String) : InlineImages::Key
        PumlFence.key(puml_skin + source)
      end

      private def puml_open_slot(key : InlineImages::Key, source : String, natural : {Float64, Float64}) : String?
        slot = @puml_opens.size
        return nil unless slot < MAX_PUML_OPENS
        @puml_opens << {key, source, natural}
        App.puml_open_action(slot)
      end

      # Emptied before each markdown layout, with the embed tables.
      private def forget_puml_opens! : Nil
        @puml_opens.clear
      end

      # A click on a drawn diagram, or a scripted `puml-open:0`: only one
      # that is on screen now, as `#open_embed_image!` asks.
      def open_puml!(index : Int32) : Nil
        name = App.puml_open_action(index)
        return unless structured_body_lines.try(&.any? { |line| line.spans.any? { |span| span.action == name } })
        return unless opened = @puml_opens[index]?
        @puml_view = opened
        @puml_view_scroll = {0, 0}
        @puml_view_return = @mode unless @mode == Mode::PumlView
        enter_puml_view_mode!
      end

      def close_puml_view! : Nil
        return unless @mode == Mode::PumlView
        @puml_view = nil
        leave_puml_view_mode!(@puml_view_return)
      end

      private def puml_view_actions : Hash(String, Proc(Nil))
        actions = verb_table({
          "puml-view-close" => -> { close_puml_view!; nil },
        } of String => Proc(Nil))
        MAX_PUML_OPENS.times do |i|
          actions[App.puml_open_action(i)] = -> { open_puml!(i); nil }
        end
        actions
      end

      # --- the full-size panel (2157 H) ---------------------------------

      PUML_VIEW_PAD      = 12
      PUML_VIEW_FOOTER_H = 22
      PUML_VIEW_TITLE    = "Diagram at full size"
      PUML_VIEW_HINT     = "Esc closes"

      private def puml_view_natural : {Int32, Int32}
        natural = @puml_view.try(&.[2]) || {0.0, 0.0}
        {natural[0].ceil.clamp(1, Int32::MAX).to_i, natural[1].ceil.clamp(1, Int32::MAX).to_i}
      end

      # The diagram's own size plus the chrome, held inside the window.
      def puml_view_bounds : Tuple(Int32, Int32, Int32, Int32)
        nw, nh = puml_view_natural
        chrome_h = FILE_BROWSER_TITLE_H + 2 * PUML_VIEW_PAD + PUML_VIEW_FOOTER_H
        w = {nw + 2 * PUML_VIEW_PAD, @window_w - 2 * FILE_BROWSER_MARGIN}.min
        h = {nh + chrome_h, content_h - 2 * FILE_BROWSER_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      # The part of the panel the diagram is drawn in.
      private def puml_view_picture_rect : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = puml_view_bounds
        top = y + FILE_BROWSER_TITLE_H + PUML_VIEW_PAD
        {x + PUML_VIEW_PAD, top, {w - 2 * PUML_VIEW_PAD, 0}.max,
         {y + h - PUML_VIEW_FOOTER_H - PUML_VIEW_PAD - top, 0}.max}
      end

      private def puml_view_overflow : {Int32, Int32}
        nw, nh = puml_view_natural
        _, _, pw, ph = puml_view_picture_rect
        { {nw - pw, 0}.max, {nh - ph, 0}.max }
      end

      private def update_puml_view : Nil
        return if dispatch_keys(Keys::Chain::PumlViewCommit) { |row| fire!(row); true }
        if Raylib::MouseButton::Left.pressed?
          x, y, w, h = puml_view_bounds
          mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
          unless mx >= x && mx < x + w && my >= y && my < y + h
            close_puml_view!
            return
          end
        end
        wheel = Raylib.get_mouse_wheel_move
        return if wheel.zero?
        step = (wheel * ROW_HEIGHT * 3).round.to_i
        ox, oy = puml_view_overflow
        sx, sy = @puml_view_scroll
        if Raylib::KeyboardKey::LeftShift.down? || Raylib::KeyboardKey::RightShift.down?
          sx = (sx - step).clamp(0, ox)
        else
          sy = (sy - step).clamp(0, oy)
        end
        @puml_view_scroll = {sx, sy}
      end

      private def draw_puml_view : Nil
        return unless view = @puml_view
        key, source, _ = view
        x, y, w, h = puml_view_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.puml_view.border", x, y, w, h)
        text_y = y + (FILE_BROWSER_TITLE_H - MENU_FONT_SIZE) // 2
        draw_text(PUML_VIEW_TITLE, x + FILE_BROWSER_PAD, text_y, MENU_FONT_SIZE, Chrome.ink)
        hint_w = measure_text(PUML_VIEW_HINT, CODE_HEADER_SIZE)
        draw_text(PUML_VIEW_HINT, x + w - FILE_BROWSER_PAD - hint_w, text_y + 2, CODE_HEADER_SIZE, Palette.muted)
        draw_hrule(x + 1, y + FILE_BROWSER_TITLE_H, w - 2, file_browser_border_color)

        nw, nh = puml_view_natural
        px, py, pw, ph = puml_view_picture_rect
        width = svg_textures.width_for(key, SvgRaster.raster_width(nw))
        entry = svg_textures.cached(key, width)
        case entry
        in ImageTexture
          svg_drawn!({key, width})
          draw_puml_view_texture(entry.texture, px, py, pw, ph, nw, nh)
        in ImageFailure
          draw_text("[diagram not drawn]", px, py, @settings.font_size, Palette.muted)
        in Nil
          want_svg!(PumlRequest.new(key, source, width, puml_skin))
          draw_text("[diagram #{IMAGE_STATE_DRAWING}]", px, py, @settings.font_size, Palette.muted)
        end
        footer = "#{nw} x #{nh} px, at natural size. A bigger one scrolls inside the panel."
        draw_text(Footer.truncate(footer, w - 2 * FILE_BROWSER_PAD) { |s| measure_text(s, CODE_HEADER_SIZE) },
          x + FILE_BROWSER_PAD, y + h - PUML_VIEW_FOOTER_H, CODE_HEADER_SIZE, Palette.muted)
      end

      # The scrolled window of the raster at natural size: the source
      # rectangle is in raster pixels, which `SvgRaster.raster_width` may
      # make wider than the diagram, so the window is scaled into them.
      private def draw_puml_view_texture(texture : Raylib::Texture2D, px : Int32, py : Int32,
                                         pw : Int32, ph : Int32, nw : Int32, nh : Int32) : Nil
        sx, sy = @puml_view_scroll
        vw = {pw, nw - sx}.min
        vh = {ph, nh - sy}.min
        return unless vw > 0 && vh > 0
        scale_x = texture.width / nw
        scale_y = texture.height / nh
        Raylib.draw_texture_pro(texture,
          Raylib::Rectangle.new(x: (sx * scale_x).to_f32, y: (sy * scale_y).to_f32,
            width: (vw * scale_x).to_f32, height: (vh * scale_y).to_f32),
          Raylib::Rectangle.new(x: px.to_f32, y: py.to_f32, width: vw.to_f32, height: vh.to_f32),
          Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
      end
    end
  end
end
