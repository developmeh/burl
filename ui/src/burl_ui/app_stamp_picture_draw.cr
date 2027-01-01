require "raylib-cr"
require "./app"
require "./stamp_clock"
require "./stamp_panel"
require "./picture_atlas"
require "./picture_budget"
require "./picture_caps"
require "./picture_still"
require "./image_decode"
require "./gif_delays"
require "./caption_fit"
require "./sticker_pictures"

module Burl
  module UI
    # Drawing a picture sticker and a caption (plan 1857 STAMPS S1d steps 4
    # to 7, ADR-0062; frames pic-4 to pic-6).
    #
    # **A picture is data, not code** (the coordinator's ruling, 2026-11-27,
    # A): it is drawn as a textured quad with raylib's default shader, so it
    # draws in every file, whether or not the file's shaders are enabled. The
    # row decides (`App#paint_stamp`): a stamp with a picture is drawn here,
    # and its `shader` column is never looked up as a shader.
    #
    # A GIF's frames are laid in one texture (`PictureAtlas`) and the frame
    # shown is a source rectangle chosen by the stamp clock from the file's
    # own delays (`StampClock.frame_for`). A still is one texture. Textures
    # are found by the picture's content hash (`Burl::PictureBytes`), kept
    # past a scroll, and let go over the budget (`PictureBudget`). A picture
    # not in the file (a sync that has not brought it, a deleted attachment)
    # draws the sticker without it, and is looked for again a little later.
    @[Part("window")]
    class App
      record PictureTexture, texture : Raylib::Texture2D, columns : Int32, cell_w : Int32, cell_h : Int32,
        delays : Array(Float64)

      # Frames between two looks for a picture that was not in the file.
      PICTURE_RETRY_FRAMES = 120
      CAPTION_BAND         = Raylib::Color.new(r: 0xF5, g: 0xF5, b: 0xF5, a: 0xC0)

      @picture_textures = {} of String => PictureTexture
      @picture_missing = {} of String => Int64
      @picture_budget = PictureBudget.new
      # The pictures drawn this frame: what the budget may not release.
      @pictures_on_screen = Set(String).new

      # One picture sticker's draw at (`x`, `y`), `side` square: the picture
      # fitted inside, keeping its shape, at the frame its clock says.
      # Answers whether it drew (false when the picture is not in the file)
      # and whether it is still playing.
      private def paint_picture_stamp(hash : String, clock_key : String, animation : String,
                                      x : Int32, y : Int32, side : Int32) : {Bool, Bool}
        picture = picture_texture(hash) || return {false, false}
        @pictures_on_screen << hash
        # The composition view's switch for pictures: off, the sticker and
        # its caption are not drawn, as for a muted shader sticker (Paul,
        # plan 1857, muted picture stickers item 1 A). Asked after the
        # picture is marked on screen, so the budget keeps its texture and
        # "all on" draws it again without a reload.
        return {false, false} if @animation_gate.composition.muted?("stamp", StampPanel::PICTURE)
        started = Time.instant
        frame = 0
        running = false
        unless picture.delays.empty?
          reading = @stamp_clock.read(clock_key, animation, @elapsed, picture.delays.sum)
          frame = StampClock.frame_for(reading.time.to_f64, picture.delays)
          running = reading.running
        end
        sx, sy, sw, sh = PictureAtlas.frame_rect(frame, picture.columns, picture.cell_w, picture.cell_h)
        scale = side / {sw, sh}.max.to_f32
        dw, dh = sw * scale, sh * scale
        Raylib.draw_texture_pro(picture.texture,
          Raylib::Rectangle.new(x: sx.to_f32, y: sy.to_f32, width: sw.to_f32, height: sh.to_f32),
          Raylib::Rectangle.new(x: x + (side - dw) / 2, y: y + (side - dh) / 2, width: dw, height: dh),
          Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
        cells = @mode == Mode::Composition ? [{x, y, side, side}] of AnimationGate::Rect : nil
        @animation_gate.record!(StampPanel::PICTURE, "stamp", (Time.instant - started).total_milliseconds,
          running, cells, picture.delays.empty? ? nil : {x, y, side, side})
        {true, running}
      end

      # A caption at a sticker's foot: one line in burl's own font on a
      # translucent band, shrunk to fit and then cut (`CaptionFit`).
      # True when it drew one.
      private def paint_stamp_caption(caption : String?, x : Int32, y : Int32, side : Int32) : Bool
        text = caption || return false
        fit = CaptionFit.fit(text, side - 4) { |t, size| measure_text(t, size) } || return false
        band = fit.size + 4
        Raylib.draw_rectangle(x, y + side - band, side, band, CAPTION_BAND)
        draw_text(fit.text, x + (side - measure_text(fit.text, fit.size)) // 2, y + side - band + 2, fit.size, Chrome.ink)
        true
      end

      # The texture for `hash`, loaded on first use, or nil when the file
      # does not hold the picture (looked for again after a while).
      private def picture_texture(hash : String) : PictureTexture?
        if picture = @picture_textures[hash]?
          @picture_budget.use(hash, picture_bytes(picture))
          return picture
        end
        if (missed = @picture_missing[hash]?) && @frame - missed < PICTURE_RETRY_FRAMES
          return
        end
        # The file's copy, else burl's own bundled bytes: a tile in the panel
        # draws before anything is placed.
        bytes = Burl::PictureBytes.new(@db.db).read(hash) || StickerPictures.for_hash(hash).try(&.bytes)
        picture = bytes.try { |b| load_picture_texture(b) }
        unless picture
          @picture_missing[hash] = @frame.to_i64
          return
        end
        @picture_missing.delete(hash)
        @picture_textures[hash] = picture
        @picture_budget.use(hash, picture_bytes(picture))
        picture
      end

      private def picture_bytes(picture : PictureTexture) : Int64
        picture.texture.width.to_i64 * picture.texture.height * 4
      end

      private def load_picture_texture(bytes : Bytes) : PictureTexture?
        case PictureCaps.format(bytes)
        when Nil then nil
        when .gif?
          load_gif_atlas(bytes)
        else
          image = ImageDecode.load(picture_extension(bytes), bytes, PictureStill::MAX_PIXELS) || return
          return if image.data.null?
          texture = Raylib.load_texture_from_image(image)
          w, h = image.width, image.height
          Raylib.unload_image(image)
          PictureTexture.new(texture, 1, w, h, [] of Float64)
        end
      end

      # raylib's animated image is one frame's size, with every frame's RGBA
      # pixels laid one after another in its data (`LoadImageAnimFromMemory`,
      # measured on the first render: drawn as one tall image, a frame came
      # out as a sliver). Each frame is viewed in place, scaled into its
      # `PictureAtlas` cell, and laid row by row.
      private def load_gif_atlas(bytes : Bytes) : PictureTexture?
        # Every frame is held decoded at once, so the declared size counts
        # once per frame the file may carry.
        w, h = ImageHeader.dimensions(bytes) || return
        return if w <= 0 || h <= 0 || w * h * PictureCaps::MAX_GIF_FRAMES > PictureStill::MAX_PIXELS
        frames = 0
        image = Raylib.load_image_anim_from_memory(".gif", bytes.to_unsafe, bytes.size, pointerof(frames))
        return if image.data.null? || frames <= 0
        frame_bytes = image.width * image.height * 4
        cell_w, cell_h = PictureAtlas.cell(image.width, image.height)
        columns, _ = PictureAtlas.grid(frames)
        atlas_w, atlas_h = PictureAtlas.size(frames, cell_w, cell_h)
        atlas = Raylib.gen_image_color(atlas_w, atlas_h, Raylib::Color.new(r: 0, g: 0, b: 0, a: 0))
        frames.times do |i|
          ax, ay, _, _ = PictureAtlas.frame_rect(i, columns, cell_w, cell_h)
          frame = image
          frame.data = (image.data.as(UInt8*) + i * frame_bytes).as(Void*)
          Raylib.image_draw(pointerof(atlas), frame,
            Raylib::Rectangle.new(x: 0f32, y: 0f32, width: image.width.to_f32, height: image.height.to_f32),
            Raylib::Rectangle.new(x: ax.to_f32, y: ay.to_f32, width: cell_w.to_f32, height: cell_h.to_f32),
            Raylib::WHITE)
        end
        Raylib.unload_image(image)
        texture = Raylib.load_texture_from_image(atlas)
        Raylib.unload_image(atlas)
        PictureTexture.new(texture, columns, cell_w, cell_h, GifDelays.for_frames(bytes, frames))
      end

      private def picture_extension(bytes : Bytes) : String
        case PictureCaps.format(bytes)
        when .try(&.png?)  then ".png"
        when .try(&.jpeg?) then ".jpg"
        when .try(&.bmp?)  then ".bmp"
        else                    ".gif"
        end
      end

      # After a frame's stickers: the textures over the budget that nothing
      # on screen used are let go.
      private def release_offscreen_pictures! : Nil
        @picture_budget.release(@pictures_on_screen).each do |hash|
          @picture_textures.delete(hash).try { |picture| Raylib.unload_texture(picture.texture) }
        end
        @pictures_on_screen.clear
      end

      # A database swap, and the window closing: every picture texture.
      protected def unload_picture_textures! : Nil
        @picture_budget.release_all
        @picture_textures.each_value { |picture| Raylib.unload_texture(picture.texture) }
        @picture_textures.clear
        @picture_missing.clear
        @pictures_on_screen.clear
      end
    end
  end
end
