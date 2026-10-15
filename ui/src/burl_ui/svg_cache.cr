require "raylib-cr"
require "burl-backend/burl"
require "./inline_images"
require "./lru_budget"
require "./svg_raster"
require "./texture_cache"

module Burl
  module UI
    alias SvgTreeEntry = SvgRaster::Tree | ImageFailure

    # Parsed SVG attachments, one per attachment `Key` (plan 418).
    #
    # **Separate from the textures because an SVG has no one size.** A
    # raster image is decoded once and drawn at any size from one upload
    # (ADR-0029). An SVG is rasterised at the width it is drawn at, so
    # a pane resize needs a new raster, and parsing is ten times the cost
    # of rendering (165-259 ms against 18-29 ms on note 413's frames,
    # plan 418). The tree is kept so a new width costs only the render.
    #
    # A failure is cached on the same terms as `TextureCache`'s, for the
    # same reason: the asker is the body view's line builder.
    class SvgTrees < LruBudget(InlineImages::Key, SvgTreeEntry)
      # resvg reports no size for a parsed tree, so each counts as a
      # flat 1 MiB and this keeps sixteen between body rebuilds. Every
      # tree the current rebuild asked for stays pinned, as
      # `TextureCache` pins its textures (#477), so a note with more
      # frames than this holds them all while it is on screen.
      BUDGET_BYTES = 16_i64 * 1024 * 1024
      TREE_COST    = 1_i64 * 1024 * 1024

      def budget : Int64
        BUDGET_BYTES
      end

      def cost(value : SvgTreeEntry) : Int64
        value.is_a?(SvgRaster::Tree) ? TREE_COST : 0_i64
      end

      def release(value : SvgTreeEntry) : Nil
        value.destroy if value.is_a?(SvgRaster::Tree)
      end

      # The parsed tree for `attachment`, or the reason there isn't one:
      # `Unreadable` when no bytes came back, `Undecodable` for anything
      # resvg will not read as a drawable SVG (it says "not an image",
      # which is what a malformed `.svg` showed before this slice too).
      #
      # `fonts` is called only on a miss, so a cached tree never loads them.
      #
      # `resolve` answers a reference with the picture it names (plan 418
      # slice 1b; see `SvgRaster.local_only`).
      def get(attachment : Burl::Attachment, fonts : -> SvgRaster::Fonts,
              resolve : Proc(String, String?)? = nil, &bytes : -> Bytes?) : SvgTreeEntry
        fetch(InlineImages::Key.for(attachment)) do
          raw = begin
            bytes.call
          rescue
            nil
          end
          next ImageFailure::Unreadable unless raw
          SvgRaster.parse(raw, fonts.call, resolve) || ImageFailure::Undecodable
        end
      end
    end

    # SVG rasters on the GPU, keyed by attachment and raster width.
    #
    # The width is in the key (plan 418's ruling), quantised by
    # `SvgRaster.raster_width`, so a splitter drag makes a new raster
    # once per `WIDTH_STEP` pixels rather than once a frame. Rasters at
    # widths no longer drawn fall out by the same LRU as everything else.
    #
    # There is no display scale to multiply by: burl does not open its
    # window high-DPI, so a body pixel is a screen pixel.
    class SvgTextures < LruBudget({InlineImages::Key, Int32}, ImageEntry)
      # The same 32 MiB `TextureCache` keeps, held separately so a note
      # of frames does not evict another note's photographs. One of 413's
      # frames at 832 wide is 1.9 MiB.
      BUDGET_BYTES = 32_i64 * 1024 * 1024

      def budget : Int64
        BUDGET_BYTES
      end

      def cost(value : ImageEntry) : Int64
        return 0_i64 unless value.is_a?(ImageTexture)
        value.texture.width.to_i64 * value.texture.height.to_i64 * 4
      end

      def release(value : ImageEntry) : Nil
        return unless value.is_a?(ImageTexture)
        Raylib.unload_texture(value.texture) unless value.texture.id.zero?
      end

      @costs = SvgRaster::CostMemo(InlineImages::Key).new

      # `tree` rasterised `width` pixels wide and uploaded, or
      # `Undecodable` when that raster is past `SvgRaster::MAX_PIXELS` or
      # the upload failed. An SVG that was expensive to rasterise is drawn
      # from the raster it already has, at whatever width that was, while
      # it is still held (`SvgRaster::CostMemo`).
      def get(attachment : Burl::Attachment, tree : SvgRaster::Tree, width : Int32) : ImageEntry
        key = InlineImages::Key.for(attachment)
        width = @costs.width_for(key, width) { |held| includes?({key, held}) }
        fetch({key, width}) do
          started = Time.instant
          raster = tree.render(width)
          @costs.record(key, width, Time.instant - started)
          next ImageFailure::Undecodable unless raster
          upload(raster, tree)
        end
      end

      def clear : Nil
        super
        @costs.clear
      end

      private def upload(raster : SvgRaster::Raster, tree : SvgRaster::Tree) : ImageEntry
        # raylib copies `data` to the GPU and does not keep it, so the
        # Crystal-owned pixels are never handed to `UnloadImage`.
        image = Raylib::Image.new(
          data: raster.pixels.to_unsafe.as(Void*),
          width: raster.width, height: raster.height, mipmaps: 1,
          format: Raylib::PixelFormat::UncompressedR8g8b8a8.value)
        texture = Raylib.load_texture_from_image(image)
        return ImageFailure::Undecodable if texture.id.zero?
        # Drawn at up to one `WIDTH_STEP` smaller than it was rasterised;
        # raylib's default point filter would drop whole columns of text
        # at that reduction.
        Raylib.set_texture_filter(texture, Raylib::TextureFilter::Bilinear.value)
        ImageTexture.new(texture: texture,
          natural_w: tree.natural_w.round.to_i, natural_h: tree.natural_h.round.to_i)
      end
    end
  end
end
