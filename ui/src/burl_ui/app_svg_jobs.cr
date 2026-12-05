require "./app"
require "./jobs"
require "./svg_cache"
require "./svg_size"
require "./puml_fence"

module Burl
  module UI
    # An SVG the body drew while it was still waiting for its raster: the
    # attachment, the raster width it wants, the attachments its
    # references resolve against (the note's, or a card's source note's),
    # and its caption, which the waiting box shows.
    record SvgRequest, attachment : Burl::Attachment, width : Int32,
      pool : Array(Burl::Attachment), alt : String do
      def key : InlineImages::Key
        InlineImages::Key.for(attachment)
      end

      # What the waiting box names it by.
      def label : String
        attachment.filename
      end
    end

    # A PlantUML fence the body drew while it was still waiting for its
    # picture (plan 1591): its key (`PumlFence.key`), the fence's text,
    # the raster width it wants, and the scheme's skinparams (slice 3).
    record PumlRequest, key : InlineImages::Key, source : String, width : Int32, skin : String do
      def label : String
        PumlFence::LABEL
      end

      def alt : String
        ""
      end

      # What the shard is handed: the fence with the scheme in it.
      def text : String
        PumlFence.skinned(skin, source)
      end

      # The shard's refusal, its line counted in the fence as written.
      def as_written(refusal : PumlDraw::Refusal) : PumlDraw::Refusal
        PumlDraw::Refusal.new(refusal.reason, PumlFence.fence_line(refusal.line, skin, source))
      end
    end

    # What a waiting picture asks to be drawn.
    alias PictureRequest = SvgRequest | PumlRequest

    # **SVG work runs off the frame** (plan 418, lane-svgbudget; burl-fb's
    # ruling (a), 2026-10-17). Opening note 410, with 21 SVGs, used to
    # parse and rasterise all of them on the frame that opened it: one
    # 1425 ms frame, 3564 ms at load 23 (lane-frametrace's slow-frame
    # span). Now the body reserves each picture's box from its size
    # (`SvgSize`, one scan of the root tag) and draws it waiting
    # (`IMAGE_STATE_DRAWING`). Only a waiting picture that is drawn asks
    # for its raster, so a picture off screen costs nothing. The parse and
    # the render run on `Jobs`, and the raster is uploaded here, on the
    # frame, when it lands.
    #
    # **One SVG job at a time.** `Jobs` runs one job at a time on one
    # thread, shared with export. Twenty-one rasters submitted at once
    # would put an export behind all of them, over a second on note 410,
    # so the next is submitted only when the last lands, and an export
    # waits behind one SVG at most. One expensive SVG (burl-ff's blur
    # case takes seconds) still holds the thread for its whole render.
    #
    # **The residual:** a crash inside resvg still ends burl, as it did on
    # the frame. Plan 418's slice 2 runs the parse in a child process.
    #
    # **Every write to these ivars is in this file** (`checks.burl-seams`).
    class App
      IMAGE_STATE_DRAWING = "drawing"

      # Each SVG's natural size, from the probe until its parse lands, or
      # the reason it will not draw.
      @svg_sizes = {} of InlineImages::Key => {Float64, Float64} | ImageFailure
      # The keys whose size is the parse's own, not the probe's guess.
      @svg_parsed = Set(InlineImages::Key).new
      # Rasters on the GPU, by attachment and width.
      @svg_textures = SvgTextures.new
      # Each SVG's references, answered on the frame, once asked.
      @svg_answers = {} of InlineImages::Key => Hash(String, String?)
      # The waiting pictures the last draw showed, in draw order.
      @svg_wanted = [] of PictureRequest
      # The one SVG job in flight, by key and width.
      @svg_in_flight : {InlineImages::Key, Int32}? = nil
      # What draws an SVG for a job: resvg in a child process (plan 418
      # slice 2). Used only on the jobs thread.
      @svg_drawer : SvgDrawer = SvgChild::Host.new
      # Bumped by `#reset_svgs!`: a job submitted before it is ignored.
      @svg_epoch = 0
      # Bumped when a job lands, so the body's layout is rebuilt with it.
      @svg_generation = 0
      # Whether a job has run, so the jobs thread may hold trees to clear.
      @svg_submitted = false
      # Each PlantUML fence the shard would not draw, by its key, with the
      # shard's reason (plan 1591). Kept across a reset: it depends on the
      # fence's text alone, which the key is made from.
      @puml_refusals = {} of InlineImages::Key => PumlDraw::Refusal

      getter svg_generation : Int32
      getter svg_textures : SvgTextures

      # The natural size to lay an SVG out at, or why it will not draw.
      # A miss reads its bytes once and probes them; an SVG the probe
      # cannot size gets nil, and the body reserves a provisional box.
      private def svg_natural(attachment : Burl::Attachment) : {Float64, Float64} | ImageFailure | Nil
        key = InlineImages::Key.for(attachment)
        if known = @svg_sizes[key]?
          return known
        end
        bytes = attachment_image_bytes(attachment)
        return @svg_sizes[key] = ImageFailure::Unreadable unless bytes
        return @svg_sizes[key] = ImageFailure::Undecodable if bytes.empty?
        size = SvgSize.of(bytes)
        @svg_sizes[key] = size if size
        size
      end

      # From the body's draw: this waiting picture is on screen.
      def want_svg!(request : PictureRequest) : Nil
        @svg_wanted << request
      end

      # From the body's draw, before its spans: the pictures wanted are
      # the ones this draw shows.
      private def begin_svg_wants! : Nil
        @svg_wanted.clear
        @svg_drawn_generation = @svg_generation
        @svg_textures.begin_frame
      end

      # From the body's draw: this drawn picture is on screen, so its
      # raster is not evicted while it stays there (BUG SVGBLINK).
      def svg_drawn!(raster : {InlineImages::Key, Int32}) : Nil
        @svg_textures.shown(raster)
      end

      # Submits the next wanted picture, unless one is in flight. Called
      # at the top of each update and when a job lands.
      def pump_svgs! : Nil
        return if @svg_in_flight
        while request = @svg_wanted.shift?
          key = request.key
          next if @svg_textures.includes?({key, request.width})
          next if @svg_sizes[key]?.is_a?(ImageFailure)
          next if @puml_refusals.has_key?(key)
          submit_svg!(request, key)
          return
        end
      end

      # The bytes are read here, on the frame, and so are the answers to
      # the SVG's references: the jobs thread never reads the notebook.
      #
      # `burl.ui.svg_submit` (plan 418's "trace it"): the read is the
      # frame's share of the work.
      private def submit_svg!(request : PictureRequest, key : InlineImages::Key) : Nil
        Burl::Trace.tracer.span("burl.ui.svg_submit") do |span|
          span.attributes["burl.ui.svg.width"] = request.width
          submit_svg_read!(request, key)
        end
      end

      private def submit_svg_read!(request : SvgRequest, key : InlineImages::Key) : Nil
        bytes = attachment_image_bytes(request.attachment)
        unless bytes
          @svg_sizes[key] = ImageFailure::Unreadable
          @svg_generation += 1
          return
        end
        answers = @svg_answers[key]?
        collect = answers.nil? && String.new(bytes).includes?("href")
        epoch = @svg_epoch
        width = request.width
        paths = svg_font_paths
        @svg_in_flight = {key, width}
        @svg_submitted = true
        drawer = @svg_drawer
        @jobs.submit("svg") do
          landed = (collect ? SvgWorker.references_landed(key, width, bytes) : nil) ||
                   drawer.draw(key, width, bytes, paths, answers)
          -> { land_svg!(epoch, landed, request) }
        end
      end

      # A PlantUML fence (plan 1591): its text is the whole request, and the
      # child runs the shard and then resvg on what the shard drew. It names
      # no attachment, so nothing is read here.
      private def submit_svg_read!(request : PumlRequest, key : InlineImages::Key) : Nil
        epoch = @svg_epoch
        width = request.width
        bytes = request.text.to_slice
        paths = svg_font_paths
        @svg_in_flight = {key, width}
        @svg_submitted = true
        drawer = @svg_drawer
        @jobs.submit("svg") do
          landed = drawer.draw(key, width, bytes, paths, nil, puml: true)
          -> { land_svg!(epoch, landed, request) }
        end
      end

      # A job's result, on the frame. References come back first when the
      # SVG names any: answered here, against the request's attachments,
      # and the same picture is asked for again with them.
      #
      # `burl.ui.svg_land`: the upload is the frame's other share.
      private def land_svg!(epoch : Int32, landed : SvgWorker::Landed, request : PictureRequest) : Nil
        Burl::Trace.tracer.span("burl.ui.svg_land") do |span|
          span.attributes["burl.ui.svg.width"] = landed.width
          span.attributes["burl.ui.svg.stale"] = epoch != @svg_epoch
          apply_landed_svg!(epoch, landed, request)
        end
        pump_svgs!
      end

      private def apply_landed_svg!(epoch : Int32, landed : SvgWorker::Landed, request : PictureRequest) : Nil
        @svg_in_flight = nil
        if epoch == @svg_epoch
          key = landed.key
          if (refs = landed.refs) && (svg = request.as?(SvgRequest))
            @svg_answers[key] = refs.to_h { |href| {href, svg_picture_data(svg.pool, svg.attachment, href)} }
            @svg_wanted.unshift(request)
          elsif refused = landed.refused
            # A fence the shard would not draw (plan 1591): it shows as code.
            @puml_refusals[key] = request.is_a?(PumlRequest) ? request.as_written(refused) : refused
          elsif natural = landed.natural
            @svg_sizes[key] = natural
            @svg_parsed << key
            @svg_textures.store(key, landed.width, landed.raster, natural, landed.took)
          else
            # A timeout or a crash in the child says "could not be drawn"; resvg
            # refusing the document says "not an image" (plan 418).
            @svg_sizes[key] = landed.failure ? ImageFailure::NotDrawn : ImageFailure::Undecodable
          end
          @svg_generation += 1
        end
      end

      # Everything this window knows about SVGs, dropped: another notebook,
      # or a copy that changed what their references draw. The trees go on
      # the jobs thread, behind any job already queued there.
      def reset_svgs! : Nil
        @svg_textures.clear
        @svg_sizes.clear
        @svg_parsed.clear
        @svg_answers.clear
        @svg_wanted.clear
        @svg_epoch += 1
        @svg_generation += 1
        # A reset is not a landing: nothing new waits to be drawn for it.
        @svg_drawn_generation = @svg_generation
        return unless @svg_submitted
        @svg_submitted = false
        drawer = @svg_drawer
        @jobs.submit("svg") { drawer.clear; -> { } }
      end

      # The GPU's half only, for `#shutdown!`, which runs before the
      # window closes; the jobs thread is not asked for anything more.
      private def unload_svg_textures! : Nil
        @svg_textures.clear
        @svg_drawer.close
      end

      # For `#repaint_hint?`: a picture waits, or one landed since the
      # last draw, so an idle composited window draws it.
      private def svg_repaint_hint? : Bool
        !@svg_in_flight.nil? || !@svg_wanted.empty? || @svg_generation != @svg_drawn_generation
      end

      # The generation the body last drew with (`#begin_svg_wants!`).
      @svg_drawn_generation = 0

      # burl's own faces, which resvg loads before the host's.
      private def svg_font_paths : Array(String)
        [Fonts.default_path, Fonts.bold_default_path,
         Fonts.oblique_default_path, Fonts.bold_oblique_default_path].compact
      end
    end
  end
end
