require "raylib-cr"
require "burl-backend/burl"
require "./inline_images"
require "./lru_budget"
require "./svg_raster"
require "./texture_cache"
require "./svg_refs"
require "./puml_draw"

module Burl
  module UI
    # Parsed SVG attachments, one per attachment `Key` (plan 418), held by
    # the jobs thread and touched nowhere else (lane-svgbudget).
    #
    # **Separate from the textures because an SVG has no one size.** A
    # raster image is decoded once and drawn at any size from one upload
    # (ADR-0029). An SVG is rasterised at the width it is drawn at, so a
    # pane resize needs a new raster, and on note 410 a parse costs 12 ms
    # against a render's 44 ms. The tree is kept so a new width costs only
    # the render.
    #
    # **Only the jobs thread reads or writes this** (`Jobs::CONTEXT`: one
    # thread, one job at a time). A tree is resvg memory, and the frame
    # evicting one while a job rendered it would free it mid-render, so
    # the frame never holds a tree: it holds sizes and textures.
    module SvgWorker
      # Trees kept between renders, oldest evicted first. resvg reports no
      # size for a tree; sixteen is what the frame's tree cache kept.
      MAX_TREES = 16

      @@trees = {} of InlineImages::Key => SvgRaster::Tree
      @@fonts : SvgRaster::Fonts? = nil

      # The fonts resvg draws with, loaded on the first SVG and kept:
      # burl's own faces first, so an SVG asking for DejaVu Sans gets the
      # face burl draws its text in, then the host's. The host's cost
      # 133 ms cold on note 410, now off the frame.
      def self.fonts(paths : Array(String)) : SvgRaster::Fonts
        @@fonts ||= SvgRaster::Fonts.new(paths)
      end

      # The tree for `key`, parsed by the block on a miss; nil when the
      # block answers nil (nothing resvg will draw).
      def self.tree(key : InlineImages::Key, & : -> SvgRaster::Tree?) : SvgRaster::Tree?
        if hit = @@trees.delete(key)
          return @@trees[key] = hit
        end
        tree = yield
        return nil unless tree
        @@trees[key] = tree
        while @@trees.size > MAX_TREES
          oldest, evicted = @@trees.first
          @@trees.delete(oldest)
          evicted.destroy
        end
        tree
      end

      # What a job made, for the frame: the SVG's natural size and its
      # raster at `width`, or the references it names when the frame has
      # yet to answer them (`refs`), or neither when resvg would not draw it.
      record Landed, key : InlineImages::Key, width : Int32,
        natural : {Float64, Float64}? = nil, raster : SvgRaster::Raster? = nil,
        took : Time::Span = Time::Span.zero, refs : Array(String)? = nil,
        failure : Failure? = nil, refused : PumlDraw::Refusal? = nil

      # Why a child-drawn picture failed, beside resvg refusing it (plan 418
      # slice 2). Either draws as "could not be drawn", where resvg refusing the
      # document draws as "not an image".
      enum Failure
        Timeout
        Crash
      end

      # The references phase of a job, on the jobs thread in burl itself: it
      # is burl's own scan (`SvgRaster.local_only`), not resvg. A `Landed`
      # carrying the references the frame has yet to answer, or saying the
      # scan refused the document; nil when there are none and the picture
      # can be drawn.
      def self.references_landed(key : InlineImages::Key, width : Int32, bytes : Bytes) : Landed?
        refs = references(bytes) || return Landed.new(key, width)
        refs.empty? ? nil : Landed.new(key, width, refs: refs)
      end

      # One job's work, on the jobs thread. `bytes` were read on the frame,
      # and `table` answers each reference the frame resolved, so nothing
      # here reads the notebook. With `collect`, the references come back
      # first, unanswered, when there are any: answering one reads an
      # attachment, which only the frame may do.
      # It never raises: a failure is a `Landed` with neither a size nor a
      # raster, which the frame draws as "not an image".
      def self.work(key : InlineImages::Key, width : Int32, bytes : Bytes, font_paths : Array(String),
                    table : Hash(String, String?)?, collect : Bool) : Landed
        if collect
          refs = references(bytes) || return Landed.new(key, width)
          return Landed.new(key, width, refs: refs) unless refs.empty?
        end
        resolve = table.try { |answers| ->(href : String) { answers[href]? } }
        tree = tree(key) { SvgRaster.parse(bytes, fonts(font_paths), resolve) }
        return Landed.new(key, width) unless tree
        started = Time.instant
        raster = tree.render(width)
        Landed.new(key, width, {tree.natural_w, tree.natural_h}, raster, Time.instant - started)
      rescue ex
        # A picture that cannot be made is that picture failing to draw,
        # never the process ending: raised, it would re-raise on the frame
        # before `App#land_svg!` cleared the one job in flight, and every
        # later SVG would wait for it forever (burl-ff's pass). Said on
        # stderr, by class, so a bug here is not silent.
        STDERR.puts "burl: could not draw an SVG: #{ex.class}"
        Landed.new(key, width)
      end

      # A PlantUML fence's job (plan 1591), in the child: the shard draws
      # the fence as SVG, then resvg as for any SVG. A diagram the shard
      # refuses comes back saying why, with no size, its line counted in
      # the fence as written. `skin` is the scheme's skinparams.
      def self.work_puml(key : InlineImages::Key, width : Int32, source : String,
                         skin : String, font_paths : Array(String)) : Landed
        drawn = PumlDraw.svg(source, skin: skin)
        return Landed.new(key, width, refused: drawn) if drawn.is_a?(PumlDraw::Refusal)
        work(key, width, drawn, font_paths, nil, collect: false)
      end

      # Every distinct reference `local_only` would ask about, or nil when
      # it refuses the document (as `SvgRaster.parse` would) or names more
      # than `SvgRefs::MAX_REFS`.
      private def self.references(bytes : Bytes) : Array(String)?
        seen = Set(String).new
        record = ->(href : String) { seen << href; nil.as(String?) }
        scanned = begin
          SvgRaster.local_only(bytes, resolve: record)
        rescue IO::Error | ArgumentError | OverflowError
          nil
        end
        return nil unless scanned && seen.size <= SvgRefs::MAX_REFS
        seen.to_a
      end

      # Every tree, given back: the notebook changed, or a copy changed
      # what an SVG's references draw.
      def self.clear : Nil
        @@trees.each_value(&.destroy)
        @@trees.clear
      end
    end

    # SVG rasters on the GPU, keyed by attachment and raster width.
    #
    # The width is in the key (plan 418's ruling), quantised by
    # `SvgRaster.raster_width`, so a splitter drag makes a new raster
    # once per `WIDTH_STEP` pixels rather than once a frame. Rasters at
    # widths no longer drawn fall out by the same LRU as everything else.
    #
    # Nothing here rasterises (lane-svgbudget): the jobs thread does, and
    # `#store` uploads what it made, on the frame, which owns the GL
    # context.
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

      # **A raster on screen is never evicted** (BUG SVGBLINK, plan 418).
      # Pins alone did not keep one: every body rebuild fetches every held
      # raster in the note, in document order, so the oldest entry at the
      # rebuild's `#begin_pass` was the picture highest in the note, not
      # the one least lately seen. With the note's rasters over budget (on
      # note 1135, thirteen of about 4 MiB each), two pictures on screen
      # took turns: one landed, the rebuild evicted the other, that one was
      # asked for again, and so on every frame, with nothing touched.
      #
      # So the rasters drawn this frame and the last are kept as well as
      # the pinned ones, since a rebuild's `#begin_pass` comes before the
      # draw that shows what it laid out. Pictures on screen that are over
      # budget by themselves are all kept, and the excess is trimmed once
      # they leave it: `TextureCache`'s rule for one note's photos (#477).
      @shown = Set({InlineImages::Key, Int32}).new
      @shown_before = Set({InlineImages::Key, Int32}).new

      # The body's draw is starting a frame.
      def begin_frame : Nil
        @shown_before, @shown = @shown, @shown_before
        @shown.clear
      end

      # The body's draw drew this raster, by attachment and width.
      def shown(raster : {InlineImages::Key, Int32}) : Nil
        @shown << raster
      end

      protected def kept?(key : {InlineImages::Key, Int32}) : Bool
        super || @shown.includes?(key) || @shown_before.includes?(key)
      end

      # The width to draw `key` from: `width`, or, for an SVG that was
      # expensive to rasterise, the width of the raster it already has
      # while that is still held (`SvgRaster::CostMemo`).
      def width_for(key : InlineImages::Key, width : Int32) : Int32
        @costs.width_for(key, width) { |held| includes?({key, held}) }
      end

      # The raster for `key` at `width` if it is held, pinned for this
      # pass; nil when it has not been made yet.
      def cached(key : InlineImages::Key, width : Int32) : ImageEntry?
        return nil unless includes?({key, width})
        fetch({key, width}) { raise "unreachable: held a moment ago" }
      end

      # A raster the jobs thread made, uploaded, or `Undecodable` when it
      # was past `SvgRaster::MAX_PIXELS` (nil) or the upload failed.
      def store(key : InlineImages::Key, width : Int32, raster : SvgRaster::Raster?,
                natural : {Float64, Float64}, took : Time::Span) : ImageEntry
        @costs.record(key, width, took)
        delete!({key, width})
        # Asked for by a waiting picture on screen, and not drawn until the
        # rebuild after the one whose `#begin_pass` would evict it.
        shown({key, width})
        fetch({key, width}) do
          raster ? upload(raster, natural) : ImageFailure::Undecodable
        end
      end

      def clear : Nil
        super
        @costs.clear
        @shown.clear
        @shown_before.clear
      end

      private def upload(raster : SvgRaster::Raster, natural : {Float64, Float64}) : ImageEntry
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
          natural_w: natural[0].round.to_i, natural_h: natural[1].round.to_i)
      end
    end
  end
end
