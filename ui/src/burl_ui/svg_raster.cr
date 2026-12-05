require "base64"
require "compress/gzip"
require "burl-backend/burl/trace"

module Burl
  module UI
    # resvg's C API, the part burl calls (plan 418, ticket #260).
    #
    # **Linked statically**, by Paul's ruling (2026-10-11): nixpkgs builds
    # `libresvg.a` beside `libresvg.so` in the same directory, so a bare
    # `-lresvg` would pick the shared object and add a run-time store path.
    # `-l:libresvg.a` names the archive. A Rust static library leaves its
    # own runtime's system libraries to the final link; these are the ones
    # its `std` calls into on Linux.
    #
    # **Darwin names the archive by absolute path** (plan 282, Mac run of
    # 2026-10-15). `-l:<file>` is GNU ld's alone, and Apple's ld64 failed
    # on it with `library not found for -l:libresvg.a`. A bare `-lresvg`
    # is no answer there either: ld64 takes a directory's `.dylib` before
    # its `.a`, and raylib-cr puts `-L/opt/homebrew/lib` ahead of
    # LIBRARY_PATH. The path is baked at compile time, like the fonts;
    # `packages.burl-ui` and the ui devShell export it on darwin only.
    # The rest is `rustc --print native-static-libs` for resvg-capi 0.48.0
    # on aarch64-apple-darwin, rustc 1.97.1, measured 2026-10-15:
    # `-liconv -lSystem -lc -lm`, and no frameworks.
    {% if flag?(:darwin) %}
      {% unless env("BURL_RESVG_ARCHIVE") %}
        {% raise "BURL_RESVG_ARCHIVE is unset: on darwin it names resvg's libresvg.a, and ui/flake-module.nix sets it" %}
      {% end %}
      @[Link(ldflags: {{ env("BURL_RESVG_ARCHIVE") + " -liconv -lSystem -lc -lm" }})]
    {% else %}
      @[Link(ldflags: "-l:libresvg.a -lpthread -ldl -lm -lgcc_s")]
    {% end %}
    lib LibResvg
      RESVG_OK = 0

      struct Transform
        a : Float32
        b : Float32
        c : Float32
        d : Float32
        e : Float32
        f : Float32
      end

      struct Size
        width : Float32
        height : Float32
      end

      type Options = Void*
      type RenderTree = Void*

      fun resvg_options_create : Options
      fun resvg_options_load_font_file(opt : Options, path : LibC::Char*) : Int32
      fun resvg_options_load_system_fonts(opt : Options)
      fun resvg_options_set_sans_serif_family(opt : Options, family : LibC::Char*)
      # Not in upstream resvg: added by `ui/resvg-refuse-external-images.patch`
      # (plan 418). Every non-`data:` href resolves to nothing, so no file is
      # read whatever spelling reaches resvg.
      fun resvg_options_refuse_external_images(opt : Options)
      fun resvg_parse_tree_from_data(data : LibC::Char*, len : LibC::SizeT, opt : Options, tree : RenderTree*) : Int32
      fun resvg_is_image_empty(tree : RenderTree) : Bool
      fun resvg_get_image_size(tree : RenderTree) : Size
      fun resvg_tree_destroy(tree : RenderTree)
      fun resvg_render(tree : RenderTree, transform : Transform, width : UInt32, height : UInt32, pixmap : LibC::Char*)
    end

    # SVG bytes to straight-alpha RGBA pixels, with no raylib in it.
    #
    # On `inline_images.cr`'s side of the GPU seam for its reason:
    # `checks.burl-ui-spec` builds `ui/spec/` without a GPU, and parsing,
    # sizing and rasterising are the parts a spec can hold still.
    # `TextureCache` turns the pixels into a texture.
    #
    # Parse and render are separate calls because they cost differently
    # and are wanted at different times. Measured 2026-10-11 on note 413's
    # frames at 1280 wide (plan 418): resvg parses in 165-259 ms, text
    # layout included, and renders in 18-29 ms. A parsed `Tree` is kept
    # and rendered again at a new width; parsing again for one would cost
    # ten times the render.
    module SvgRaster
      # The most pixels one raster may have. A source's own `width` and
      # `height` are arbitrary user input, and the raster is sized from
      # them, so an SVG claiming `height="1e6"` must not become a
      # gigabyte pixmap. 4096 x 4096 is 64 MiB of RGBA, twice the whole
      # texture cache's budget, and a raster this large is never wanted
      # by a pane: it is the hostile-input bound, not a layout one.
      MAX_PIXELS = 4096_i64 * 4096

      # How a raster width is rounded before it is used, in pixels.
      #
      # The width a picture is fitted to moves with the pane, by one pixel
      # per frame while somebody drags the splitter. Rasterising at every
      # one of those widths would mean a render per frame, which is
      # ADR-0029's reason for scaling at draw. So the raster is made at
      # the fitted width rounded UP to a multiple of this, and drawn
      # scaled down from it: a drag re-rasterises once per 64 pixels of
      # width, and the scale at draw is always a reduction (64 px of
      # 800 is 8%, which is no blur).
      WIDTH_STEP = 64

      # A raster at `width` x `height`, four bytes a pixel, straight
      # (not premultiplied) alpha: what raylib's R8G8B8A8 expects.
      record Raster, width : Int32, height : Int32, pixels : Bytes

      # Which SVGs were expensive to rasterise, and at what width.
      #
      # A raster is made on the frame (slice 1; slice 2 moves it off), so
      # its cost is a stall. Paid once at first sight, that is the cost
      # this slice accepts. Paid again at every `WIDTH_STEP` of a splitter
      # drag and at every zoom, it is not (coordinator, 2026-10-14). The
      # case that showed it was burl-ff's: a 219-byte SVG whose blur
      # filter spans 2e6 units took 1.5 s at 448 wide and 6.3 s at 832.
      # So a raster that took `EXPENSIVE` or longer is remembered, and
      # while it is still cached that texture is drawn, scaled, at every
      # other width instead of a new one being made. Cheap ones are
      # re-rasterised as before and stay sharp.
      #
      # Raylib-free, so a spec holds the decision still; `SvgTextures`
      # does the timing and owns one.
      class CostMemo(K)
        # Six frames at 60 Hz. Note 413's frames render in tens of
        # milliseconds and stay under it.
        EXPENSIVE = 100.milliseconds

        def initialize
          @widths = {} of K => Int32
        end

        # The width to rasterise `key` at: `wanted`, unless an expensive
        # raster of it was made at a width at least as wide and `cached`
        # says that one is still held, in which case that width -- so the
        # draw is a reduction, as `WIDTH_STEP` promises of every draw. A
        # held raster narrower than `wanted` is never enlarged (burl-3a,
        # S2): it is forgotten, `wanted` is rasterised once, and `#record`
        # holds the new width if that raster was expensive too. A
        # remembered width whose texture has gone is forgotten the same
        # way, so the next raster is timed afresh.
        def width_for(key : K, wanted : Int32, & : Int32 -> Bool) : Int32
          if width = @widths[key]?
            return width if width >= wanted && yield width
            @widths.delete(key)
          end
          wanted
        end

        # Records how long rasterising `key` at `width` took.
        def record(key : K, width : Int32, took : Time::Span) : Nil
          @widths[key] = width if took >= EXPENSIVE
        end

        def clear : Nil
          @widths.clear
        end
      end

      # The width a picture fitted `fitted` pixels wide is rasterised at.
      def self.raster_width(fitted : Int32) : Int32
        return WIDTH_STEP if fitted <= 0
        (fitted + WIDTH_STEP - 1) // WIDTH_STEP * WIDTH_STEP
      end

      # The height a raster `width` wide has for a source `nw` x `nh`,
      # or nil when that raster would be degenerate or past `MAX_PIXELS`.
      def self.raster_height(nw : Float64, nh : Float64, width : Int32) : Int32?
        return nil unless nw > 0 && nh > 0 && nw.finite? && nh.finite? && width > 0
        h = (nh * width / nw).round
        return nil unless h >= 1 && h.finite? && h <= MAX_PIXELS
        return nil if width.to_i64 * h.to_i64 > MAX_PIXELS
        h.to_i
      end

      # One set of options for the process: loading the system fonts is
      # the expensive part (124 ms cold, 10-15 ms warm, plan 418), and it
      # is the same set for every picture.
      #
      # **burl's own faces first, then the system's.** An SVG asking for
      # DejaVu Sans (note 413's frames do) gets the font burl draws its
      # own text in; anything else falls through to whatever the host
      # has. **No resources directory**: an attachment's bytes have no
      # directory that is theirs to read from. Leaving it unset does NOT
      # stop resvg reading files (it still resolves an absolute `href`, and
      # a relative one against the working directory); `.local_only` is
      # what does.
      class Fonts
        # Never freed while burl runs, like `Fonts.load`'s two atlases:
        # there is one, and every SVG wants it.
        getter options : LibResvg::Options

        def initialize(font_paths : Array(String), system : Bool = true)
          @options = Fonts.load(font_paths, system)
        end

        # `burl.ui.svg_fonts` (plan 285, BUG FRAMETRACE): the first SVG a
        # window draws loads every system font first, on the frame.
        def self.load(font_paths : Array(String), system : Bool) : LibResvg::Options
          Burl::Trace.tracer.span("burl.ui.svg_fonts") do |span|
            span.attributes["burl.ui.svg.system_fonts"] = system
            span.attributes["burl.ui.svg.font_files"] = font_paths.size
            options_with(font_paths, system)
          end
        end

        # The family name inside burl's regular face (`Fonts.default_path`).
        SANS_SERIF = "DejaVu Sans"

        private def self.options_with(font_paths : Array(String), system : Bool) : LibResvg::Options
          options = LibResvg.resvg_options_create
          font_paths.each do |path|
            LibResvg.resvg_options_load_font_file(options, path) if File.exists?(path)
          end
          LibResvg.resvg_options_load_system_fonts(options) if system
          # A generic `sans-serif` is burl's own face. resvg's default is
          # Arial, which a Linux host or the nix sandbox rarely has, and a
          # family nothing matches draws no text at all: burl's PlantUML
          # shard names `sans-serif` on every label (plan 1591), and it
          # measures its text with DejaVu Sans's metrics.
          LibResvg.resvg_options_set_sans_serif_family(options, SANS_SERIF)
          # The structural half of `.local_only`: whatever that scan misses,
          # resvg itself reads no file an href names. Verified against
          # usvg 0.48's two href callers, `image.rs:142` and
          # `filter.rs:860`, both through `get_href_data`: any resvg bump
          # must re-read those call sites before trusting this.
          LibResvg.resvg_options_refuse_external_images(options)
          options
        end
      end

      # A parsed SVG: its natural size, and the tree to render from. The
      # tree is resvg's memory, freed by `#destroy`, so whoever holds one
      # owns that call.
      class Tree
        getter natural_w : Float64
        getter natural_h : Float64

        def initialize(@tree : LibResvg::RenderTree, @natural_w : Float64, @natural_h : Float64)
        end

        # The tree drawn `width` pixels wide, aspect kept, or nil when
        # that raster would be degenerate or past `MAX_PIXELS`.
        #
        # `burl.ui.svg_rasterise` (plan 418's "put a span on rasterise",
        # plan 285 BUG FRAMETRACE): the size asked for and drawn.
        def render(width : Int32) : Raster?
          Burl::Trace.tracer.span("burl.ui.svg_rasterise") do |span|
            span.attributes["burl.ui.svg.width"] = width
            raster = rasterise(width)
            span.attributes["burl.ui.svg.height"] = raster.height if raster
            span.attributes["burl.ui.svg.rendered"] = !raster.nil?
            raster
          end
        end

        private def rasterise(width : Int32) : Raster?
          height = SvgRaster.raster_height(@natural_w, @natural_h, width)
          return nil unless height
          scale = width / @natural_w
          sy = height / @natural_h
          transform = LibResvg::Transform.new(a: scale.to_f32, b: 0_f32, c: 0_f32, d: sy.to_f32, e: 0_f32, f: 0_f32)
          pixels = Bytes.new(width * height * 4)
          LibResvg.resvg_render(@tree, transform, width.to_u32, height.to_u32, pixels.to_unsafe.as(LibC::Char*))
          SvgRaster.unpremultiply!(pixels)
          Raster.new(width, height, pixels)
        end

        def destroy : Nil
          LibResvg.resvg_tree_destroy(@tree)
        end
      end

      # `bytes` parsed, or nil for anything resvg will not read as an SVG
      # with something in it: not UTF-8, malformed XML, a root that is not
      # `<svg>`, a broken gzip, a zero or negative size, or no drawable
      # node at all. External references are blanked first (`.local_only`).
      #
      # `burl.ui.svg_parse` (plan 285, BUG FRAMETRACE): the source's size,
      # and whether it parsed.
      def self.parse(bytes : Bytes, fonts : Fonts, resolve : Proc(String, String?)? = nil) : Tree?
        Burl::Trace.tracer.span("burl.ui.svg_parse") do |span|
          span.attributes["burl.ui.svg.source_bytes"] = bytes.size
          tree = parse_tree(bytes, fonts, resolve)
          span.attributes["burl.ui.svg.parsed"] = !tree.nil?
          tree
        end
      end

      private def self.parse_tree(bytes : Bytes, fonts : Fonts, resolve : Proc(String, String?)?) : Tree?
        return nil if bytes.empty?
        # A scan that raises -- a resolver's error, or a String::Builder
        # past its limit (burl-p8-svgreview's S3 ended burl that way) -- is
        # this picture failing to draw, never the process ending.
        source = begin
          local_only(bytes, resolve: resolve)
        rescue IO::Error | ArgumentError | OverflowError
          nil
        end
        return nil unless source
        tree = uninitialized LibResvg::RenderTree
        rc = LibResvg.resvg_parse_tree_from_data(source.to_unsafe.as(LibC::Char*), source.size, fonts.options, pointerof(tree))
        return nil unless rc == LibResvg::RESVG_OK
        natural = natural(LibResvg.resvg_get_image_size(tree))
        if LibResvg.resvg_is_image_empty(tree) || natural.nil?
          LibResvg.resvg_tree_destroy(tree)
          return nil
        end
        Tree.new(tree, *natural)
      end

      # A tree's size as burl will lay it out, or nil when it is not a
      # size: zero, negative, or not finite. resvg reports `float`s
      # straight from the source's `width`, `height` and `viewBox`, which
      # are user input.
      def self.natural(size : LibResvg::Size) : {Float64, Float64}?
        nw, nh = size.width.to_f64, size.height.to_f64
        return nil unless nw > 0 && nh > 0 && nw.finite? && nh.finite?
        {nw, nh}
      end

      # The most an `.svgz` may inflate to. Its compressed size is already
      # bounded by `TextureCache::MAX_SOURCE_BYTES`; this bounds what that
      # can claim to unpack into. It is one budget for the whole document,
      # nested payloads included (`Budget`).
      MAX_INFLATED_BYTES = 64_i64 * 1024 * 1024

      # The deepest element nesting passed to resvg. Measured by burl-ff,
      # 2026-10-14, on 0.48.0: nested `<g>` at depth 1,000 draws, 2,000 to
      # 10,000 come back refused, and 15,000 or more overflow resvg's
      # stack (SIGSEGV) before its own limit is checked. burl parses on
      # the main thread while laying out the note, so that crash would
      # recur on every launch that shows the note. Refused here, at a
      # depth resvg itself accepts, it costs no picture resvg would have
      # drawn.
      MAX_DEPTH = 1000

      # `bytes` with every reference outside the document blanked, or nil
      # when that cannot be done safely.
      #
      # **Leaving resvg's resources directory unset does not do this.**
      # Measured 2026-10-14 on 0.48.0, with no resources directory: an
      # `<image href="/abs/red.png">` drew the file off disk, and a
      # relative `href="red.png"` drew it too, resolved against the
      # process's working directory. Only a `data:` URI and a `#fragment`
      # are the document's own. Anything else would let an attachment
      # someone sent show any picture on this machine, and resvg's C API
      # has no hook to refuse a reference, so they are blanked before it
      # parses.
      #
      # The scan is deliberately crude and errs towards blanking. Inside
      # each start tag, an attribute whose local name is `href`
      # (`xlink:href` and any other prefix) keeps its value only if the
      # value as written begins with `#` or `data:`. An entity-encoded
      # value (`&#47;etc/...`) is therefore blanked rather than decoded.
      # Comments, CDATA and processing instructions are copied untouched.
      # Any `<!ENTITY` or `<!ATTLIST` is refused (see below), and so is
      # element nesting past `MAX_DEPTH`.
      # A gzip stream (`.svgz`) is inflated first, and handed on inflated.
      # A `data:` href is kept, re-encoded by `.nested_data`, and an SVG
      # inside one is put through this same scan (`level`, `depth` and
      # `budget` carry what the levels outside it have used).
      #
      # `resolve` (plan 418 slice 1b) is asked about each reference that
      # would be blanked, with its value as written, and may answer with a
      # replacement: the picture an attachment of the same note holds, as
      # a `data:` URI. **Only a `data:` answer is used** -- anything else
      # is blanked as before -- so no resolver, however wrong, can hand
      # resvg a path. It is also how `SvgRefs` lists the references: a
      # resolver that records and answers nil. Only the document itself
      # is asked; a nested payload's references are blanked.
      #
      # **Asked once per distinct value** (burl-p8-svgreview's S3: twenty
      # hrefs to one 16 MB attachment were twenty reads and twenty
      # encodings). The memo saves the work, never the charge: every
      # occurrence an answer stands in for goes through `.resolved_data`,
      # and so through `.nested_data` and `budget`, like a payload written
      # in the document.
      def self.local_only(bytes : Bytes, budget : Budget = Budget.new, level : Int32 = 0, depth : Int32 = 0,
                          resolve : Proc(String, String?)? = nil) : Bytes?
        if asked = resolve
          memo = {} of String => String?
          resolve = ->(value : String) do
            memo.has_key?(value) ? memo[value] : (memo[value] = asked.call(value))
          end
        end
        if bytes.size >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
          # The document's own stream is capped by itself, as it always
          # was; only what is nested in it shares `budget` (burl-fb's
          # ruling, 2026-10-15: an .svgz inflating to 53 MiB around a
          # 40 MiB PNG drew on master, and must still).
          bytes = inflate(bytes, level == 0 ? Budget.new : budget)
          return nil unless bytes
        end
        text = String.new(bytes)
        return nil unless text.valid_encoding?
        # Declarations are refused anywhere in the text, comments
        # included, rather than parsed. An internal `ENTITY` whose text is
        # markup expands into elements this scan never saw (burl-ff,
        # 2026-10-14: `<!ENTITY e "<image href='/abs/red.png' .../>">` drew
        # the file); an `ATTLIST` can default an `href` onto an element.
        # Looking only inside a DOCTYPE would trust this scan to find the
        # DOCTYPE's end, which a `]` or `>` in a comment inside its subset
        # can fool. Matching the whole text fails closed: an SVG whose
        # comment quotes `<!ENTITY` is refused too.
        return nil if text.includes?("<!ENTITY") || text.includes?("<!ATTLIST")
        sink = String::Builder.new(text.bytesize)
        # Nesting is counted from the element a nested payload sits in, so
        # an SVG inside an SVG is limited by MAX_DEPTH as one document.
        base = depth
        i = 0
        n = text.bytesize
        src = text.to_slice
        while i < n
          lt = src[i, n - i].index('<'.ord.to_u8)
          unless lt
            sink.write(src[i, n - i])
            break
          end
          sink.write(src[i, lt])
          i += lt
          rest = src[i, n - i]
          if starts?(rest, "<!--")
            i = copy_through(src, i, "-->", sink) || return nil
          elsif starts?(rest, "<![CDATA[")
            i = copy_through(src, i, "]]>", sink) || return nil
          elsif starts?(rest, "<?")
            i = copy_through(src, i, "?>", sink) || return nil
          elsif starts?(rest, "<!")
            close = declaration_end(src, i) || return nil
            sink.write(src[i, close - i])
            i = close
          else
            closing = rest.size > 1 && rest[1] == '/'.ord
            i = start_tag(src, i, sink, budget, level, depth + 1, resolve) || return nil
            if closing
              # Never below zero (coordinator's review, 2026-10-14): a stray
              # end tag early in the text would otherwise bank credit that
              # later start tags spend, so real nesting past MAX_DEPTH went
              # uncounted by that much. Clamped, the count can only err
              # high, which refuses rather than crashes.
              depth -= 1 if depth > base
            elsif src[i - 2] != '/'.ord
              depth += 1
              return nil if depth > MAX_DEPTH
            end
          end
        end
        sink.to_s.to_slice
      end

      private def self.inflate(bytes : Bytes, budget : Budget) : Bytes?
        io = IO::Memory.new
        Compress::Gzip::Reader.open(IO::Memory.new(bytes)) do |gz|
          IO.copy(gz, io, budget.left + 1)
        end
        return nil unless budget.take(io.size)
        io.to_slice
      rescue
        nil
      end

      # Bytes the `data:` payloads in one document may decode to, shared by
      # every level of it: each payload once, a gzip one as what it
      # inflates to (`.nested_data` says why once). Without it a gzip bomb
      # one `data:` level down was inflated with no cap at all
      # (burl-p8-svgreview, 2026-10-15: 4 GB in 17 s on the frame thread).
      # The document's own `.svgz` has a cap of its own, the same size. So
      # the worst a document can make `.local_only` hold is about
      # 128 MiB of decoded bytes: 64 MiB its own stream inflates to and
      # 64 MiB of nested payloads (burl-fb, 2026-10-15). On top of that
      # are the source itself (`TextureCache::MAX_SOURCE_BYTES`, 64 MiB)
      # and the scan's output, which re-encodes the nested payloads as
      # base64 (4/3 of them).
      class Budget
        getter left : Int64

        def initialize(@left : Int64 = MAX_INFLATED_BYTES)
        end

        def take(n : Int) : Bool
          return false if n > @left
          @left -= n
          true
        end
      end

      # The most SVGs one document may hold one inside another through
      # `data:` payloads, itself included (it is level 0). Each level is a
      # whole resvg parse called from inside the level around it, so
      # levels cost stack beyond the elements MAX_DEPTH counts. Not a
      # measured edge: 40 levels of a small SVG drew on 0.48.0 without a
      # crash (2026-10-15), and 8 is a bound with room under that, far
      # above any picture made to be drawn.
      MAX_NESTING = 8

      # A kept `data:` href, `raw` as written in the attribute, as the
      # value to write in its place: re-encoded as base64 under the MIME
      # type resvg will act on, so resvg is handed exactly the bytes
      # checked here and never decodes a spelling this did not. "" blanks
      # it; nil refuses the whole document.
      #
      # **Why** (plan 418, N1 and N2, burl-p8-svgreview, 2026-10-15): usvg
      # 0.48 parses an `image/svg+xml` payload as a document of its own
      # (`load_sub_svg` -> `Tree::from_data_nested`), gzip included and
      # unbounded, and a `text/plain` one too unless it starts like a
      # PNG, JPEG, GIF or WebP (`default_data_resolver`). Those bytes
      # never passed this scan, so an SVG nested 15,000 deep inside a
      # `data:` URI overflowed resvg's stack, and a nested `.svgz` bomb
      # inflated without a cap. An SVG payload is therefore put through
      # `.local_only` again: one level further in, its depth counted on
      # from this element's, inflating and producing out of the same
      # `budget`. A payload that fails refuses the document, rather than
      # drawing it without the picture, because a document carrying one
      # was made to.
      #
      # Parsed as usvg's data-url crate 0.3.2 does (`pretend_parse_data_url`,
      # `find_comma_before_fragment`, `parse_header`,
      # `decode_without_base64`): XML references decoded first (the
      # attribute's value is what usvg reads), C0 controls and spaces
      # trimmed from both ends, the header ending at the first `,` -- and
      # no data URI at all when a `#` comes first -- `;base64` the last
      # header parameter, no MIME type read as `text/plain`, and the body
      # cut at `#`, percent-decoded, with every tab, CR and LF dropped from
      # it before base64. Where this reads a URI differently from usvg, it
      # still decides what usvg is handed: the re-encoding is the guard,
      # not the parse.
      #
      # Walked as bytes throughout (burl-ff, 2026-10-15): char-indexed
      # `index` and slicing on a String that is not ASCII-only walk from its
      # start each time, which made a legitimate payload of N x
      # "é&amp;amp;" take 41 s at 110 KB.
      #
      # **Charged once** (burl-fb's ruling, 2026-10-15): each decoded
      # payload is taken from `budget` once, and for a gzip payload what it
      # inflates to is that charge (`.inflate` makes it). The nested scan's
      # output of those same bytes is not charged again: charging it
      # refused a 48 MiB SVG holding a 36 MiB nested one, which master drew.
      # Every decoded payload is charged, not only the inflated ones, so
      # the work within one parse is bounded too: each level down is a
      # fresh scan of what it decodes, and a chain of payloads each 3/4 the
      # size of the last took 4 s to refuse at 38 MB when only the level
      # count stopped it (measured). **That bound is per parse, not per
      # draw:** usvg resolves a `data:` href again for every `<use>` of the
      # element holding it, with no cache, so 1,000 uses of one payload
      # cost 5.4 s, on master as here (burl-ff, 2026-10-15). It is recorded
      # on plan 418 for slice 2's child process.
      def self.nested_data(raw : String, budget : Budget, level : Int32, depth : Int32) : String?
        url = xml_unescape(raw) || return nil
        s, e = 0, url.size
        while s < e && url[s] <= 0x20
          s += 1
        end
        while e > s && url[e - 1] <= 0x20
          e -= 1
        end
        # `raw` began with "data:" as written, and no reference can stand
        # in front of it, so the header starts five bytes in.
        s += 5
        comma = nil
        (s...e).each do |j|
          break if url[j] == '#'.ord
          if url[j] == ','.ord
            comma = j
            break
          end
        end
        return "" unless comma
        header = String.new(url[s, comma - s]).delete("\t\n\r").strip(' ').split(';')
        base64 = header.size > 1 && header.last.strip(' ').compare("base64", case_insensitive: true) == 0
        header.pop if base64
        mime = header.first.strip(' ').downcase
        mime = "text/plain" unless (slash = mime.index('/')) && 0 < slash < mime.size - 1
        raster = case mime
                 when "image/jpg", "image/jpeg", "image/png", "image/gif", "image/webp" then mime
                 when "image/svg+xml", "text/plain"                                     then nil
                 else                                                                        return "" # usvg draws nothing for any other type
                 end
        data = body_bytes(url[comma + 1, e - comma - 1])
        if base64
          text = String.new(data)
          text = text.delete(" \t\n\r\f") if data.any? { |b| b <= 0x20 }
          data = begin
            Base64.decode(text)
          rescue
            return ""
          end
        end
        raster ||= raster_mime(data) if mime == "text/plain"
        if raster
          return nil unless budget.take(data.size)
          return "data:#{raster};base64,#{Base64.strict_encode(data)}"
        end
        return nil if level + 1 >= MAX_NESTING
        gzip = data.size >= 2 && data[0] == 0x1f && data[1] == 0x8b
        return nil unless gzip || budget.take(data.size)
        inner = local_only(data, budget, level + 1, depth) || return nil
        "data:image/svg+xml;base64,#{Base64.strict_encode(inner)}"
      end

      # A resolver's answer -- an attachment of the note the SVG names, as
      # a `data:` URI (plan 418 slice 1b) -- in the reference's place.
      # Through `.nested_data` like a payload written in the document, so
      # it is re-encoded, an SVG one is scanned one level down (an
      # attachment nested 15,000 deep is refused, not handed to resvg),
      # and every occurrence is charged to `budget`.
      #
      # One rule differs (burl-fb's ruling (A), 2026-10-15): an answer the
      # budget cannot hold is BLANKED and the rest of the SVG draws, where
      # an inline payload over budget refuses the document. The answer is
      # a separate attachment the SVG names, not its own content, and an
      # SVG naming one big photo twenty times should still draw its frame.
      # Judged before the call, by the payload's decoded size from its
      # base64 length (`SvgRefs.data_uri` always answers base64). A gzip
      # SVG answer that then inflates past what is left is refused inside
      # `.nested_data`, as is anything else it refuses: too deep, too many
      # levels, an entity.
      private def self.resolved_data(answer : String, budget : Budget, level : Int32, depth : Int32) : String?
        comma = answer.byte_index(',') || return ""
        body = answer.bytesize - comma - 1
        # Exact for base64: three bytes per four characters, less the `=`
        # padding (counting it blanked an answer that exactly fit).
        padding = answer.ends_with?("==") ? 2 : (answer.ends_with?('=') ? 1 : 0)
        decoded = body.to_i64 // 4 * 3 - padding
        return "" if decoded > budget.left
        nested_data(answer, budget, level, depth)
      end

      # A data URI's body as data-url's `decode_without_base64` reads it:
      # cut at the first `#`, every tab, CR and LF dropped, `%XX` decoded,
      # and a `%` not followed by two hex digits kept as written.
      private def self.body_bytes(src : Bytes) : Bytes
        out = IO::Memory.new(src.size)
        run = 0 # the start of the bytes not yet written, copied in one go
        i = 0
        while i < src.size
          c = src[i]
          break if c == '#'.ord
          if c == '%'.ord && i + 2 < src.size &&
             (hi = src[i + 1].chr.to_i?(16)) && (lo = src[i + 2].chr.to_i?(16))
            out.write(src[run, i - run])
            out.write_byte((hi * 16 + lo).to_u8)
            i += 3
            run = i
          elsif c == '\t'.ord || c == '\n'.ord || c == '\r'.ord
            out.write(src[run, i - run])
            i += 1
            run = i
          else
            i += 1
          end
        end
        out.write(src[run, i - run])
        out.to_slice
      end

      # The raster type usvg sniffs `data` as for a `text/plain` payload
      # (imagesize's magic for the four it draws), or nil: then usvg
      # parses it as an SVG.
      private def self.raster_mime(data : Bytes) : String?
        if starts?(data, "\x89PNG\r\n\x1a\n")
          "image/png"
        elsif data.size >= 3 && data[0] == 0xff && data[1] == 0xd8 && data[2] == 0xff
          "image/jpeg"
        elsif starts?(data, "GIF8")
          "image/gif"
        elsif data.size >= 12 && starts?(data, "RIFF") && data[8, 4] == "WEBP".to_slice
          "image/webp"
        end
      end

      # An attribute value as written, as an XML parser hands it on: a
      # literal tab, CR or LF normalised to a space, and character
      # references and the five predefined entities decoded (a `&#10;`
      # stays a newline, which data-url then drops). Any other entity is
      # nil: no declaration can define one (they are refused), so the
      # document would not parse. Bytes in, bytes out, for the reason
      # `.nested_data` gives.
      private def self.xml_unescape(raw : String) : Bytes?
        src = raw.to_slice
        out = IO::Memory.new(src.size)
        run = 0 # the start of the bytes not yet written, copied in one go
        i = 0
        while i < src.size
          c = src[i]
          if c == '&'.ord
            out.write(src[run, i - run])
            rel = src[i, src.size - i].index(';'.ord.to_u8) || return nil
            name = String.new(src[i + 1, rel - 1])
            case name
            when "lt"   then out << '<'
            when "gt"   then out << '>'
            when "amp"  then out << '&'
            when "quot" then out << '"'
            when "apos" then out << '\''
            else
              code = if name.starts_with?("#x")
                       name[2..].to_i?(16)
                     elsif name.starts_with?('#')
                       name[1..].to_i?
                     end
              return nil if code.nil? || code <= 0 || code > Char::MAX_CODEPOINT || 0xd800 <= code <= 0xdfff
              out << code.chr
            end
            i += rel + 1
            run = i
          elsif c == '\t'.ord || c == '\n'.ord || c == '\r'.ord
            out.write(src[run, i - run])
            out.write_byte(' '.ord.to_u8)
            i += 1
            run = i
          else
            i += 1
          end
        end
        out.write(src[run, i - run])
        out.to_slice
      end

      private def self.starts?(s : Bytes, prefix : String) : Bool
        s.size >= prefix.bytesize && s[0, prefix.bytesize] == prefix.to_slice
      end

      # Copies from `i` through the end of `terminator`, returning the
      # index after it, or nil when the document ends first.
      private def self.copy_through(src : Bytes, i : Int32, terminator : String, sink : IO) : Int32?
        rel = String.new(src[i, src.size - i]).byte_index(terminator)
        return nil unless rel
        stop = i + rel + terminator.bytesize
        sink.write(src[i, stop - i])
        stop
      end

      # The index after a `<!...>` declaration, its `[...]` internal
      # subset included, or nil when it never closes.
      private def self.declaration_end(src : Bytes, i : Int32) : Int32?
        depth = 0
        quote = 0_u8
        j = i + 2
        while j < src.size
          c = src[j]
          if quote != 0
            quote = 0_u8 if c == quote
          elsif c == '"'.ord || c == '\''.ord
            quote = c
          elsif c == '['.ord
            depth += 1
          elsif c == ']'.ord
            depth -= 1
          elsif c == '>'.ord && depth <= 0
            return j + 1
          end
          j += 1
        end
        nil
      end

      # Copies one tag (start, end or empty-element) from `i`, blanking
      # every non-local `href` value, and returns the index after its
      # `>`, or nil when it never closes. A `>` inside a quoted value is
      # part of the value, which is why quotes are walked rather than
      # searched past.
      private def self.start_tag(src : Bytes, i : Int32, sink : IO, budget : Budget, level : Int32, depth : Int32,
                                 resolve : Proc(String, String?)? = nil) : Int32?
        j = i + 1
        while j < src.size
          c = src[j]
          if c == '>'.ord
            sink.write(src[i, j + 1 - i])
            return j + 1
          elsif c == '"'.ord || c == '\''.ord
            close = src[j + 1, src.size - j - 1].index(c)
            return nil unless close
            value_start = j + 1
            value_end = j + 1 + close
            value = String.new(src[value_start, value_end - value_start]).lstrip
            if attribute_name(src, i, j).try(&.split(':').last.==("href")) &&
               !(value.starts_with?('#') || value.starts_with?("data:"))
              # Everything up to and including the opening quote, then
              # resume at the closing one: the value is dropped, or
              # replaced by what `resolve` answers when that is a `data:`
              # URI.
              sink.write(src[i, value_start - i])
              # A quote in it would close the attribute early; base64 never
              # holds one, and a replacement that does is refused.
              if (replacement = resolve.try(&.call(value))) && replacement.starts_with?("data:") &&
                 !replacement.includes?('"') && !replacement.includes?('\'')
                sink << (resolved_data(replacement, budget, level, depth) || return nil)
              end
              i = value_end
            elsif attribute_name(src, i, j).try(&.split(':').last.==("href")) && value.starts_with?("data:")
              # Re-encoded, its payload scanned too (`.nested_data`); nil
              # refuses the whole document.
              sink.write(src[i, value_start - i])
              sink << (nested_data(value, budget, level, depth) || return nil)
              i = value_end
            end
            j = value_end + 1
          else
            j += 1
          end
        end
        nil
      end

      # The name of the attribute whose value opens with the quote at
      # `quote`, read backwards over `name = `; nil when the quote does
      # not follow an `=`.
      private def self.attribute_name(src : Bytes, tag_start : Int32, quote : Int32) : String?
        k = quote - 1
        while k > tag_start && ascii_space?(src[k])
          k -= 1
        end
        return nil unless k > tag_start && src[k] == '='.ord
        k -= 1
        while k > tag_start && ascii_space?(src[k])
          k -= 1
        end
        name_end = k + 1
        while k > tag_start && !ascii_space?(src[k])
          k -= 1
        end
        String.new(src[k + 1, name_end - k - 1])
      end

      private def self.ascii_space?(c : UInt8) : Bool
        c == ' '.ord || c == '\t'.ord || c == '\n'.ord || c == '\r'.ord
      end

      # resvg writes premultiplied RGBA; raylib blends straight alpha. A
      # premultiplied pixel drawn as straight darkens every anti-aliased
      # edge, which on text is all of it. Opaque and fully transparent
      # pixels are unchanged, so a frame with a solid background costs
      # only its edges.
      def self.unpremultiply!(pixels : Bytes) : Nil
        i = 0
        while i < pixels.size
          a = pixels[i + 3]
          if a != 0 && a != 255
            3.times do |c|
              pixels[i + c] = {(pixels[i + c].to_i * 255 + a // 2) // a, 255}.min.to_u8
            end
          end
          i += 4
        end
      end
    end
  end
end
