require "compress/gzip"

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
          @options = LibResvg.resvg_options_create
          font_paths.each do |path|
            LibResvg.resvg_options_load_font_file(@options, path) if File.exists?(path)
          end
          LibResvg.resvg_options_load_system_fonts(@options) if system
          # The structural half of `.local_only`: whatever that scan misses,
          # resvg itself reads no file an href names. Verified against
          # usvg 0.48's two href callers, `image.rs:142` and
          # `filter.rs:860`, both through `get_href_data`: any resvg bump
          # must re-read those call sites before trusting this.
          LibResvg.resvg_options_refuse_external_images(@options)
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
        def render(width : Int32) : Raster?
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
      def self.parse(bytes : Bytes, fonts : Fonts) : Tree?
        return nil if bytes.empty?
        source = local_only(bytes)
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
      # can claim to unpack into.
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
      def self.local_only(bytes : Bytes) : Bytes?
        if bytes.size >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
          bytes = inflate(bytes)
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
        depth = 0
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
            i = start_tag(src, i, sink) || return nil
            if closing
              # Never below zero (coordinator's review, 2026-10-14): a stray
              # end tag early in the text would otherwise bank credit that
              # later start tags spend, so real nesting past MAX_DEPTH went
              # uncounted by that much. Clamped, the count can only err
              # high, which refuses rather than crashes.
              depth -= 1 if depth > 0
            elsif src[i - 2] != '/'.ord
              depth += 1
              return nil if depth > MAX_DEPTH
            end
          end
        end
        sink.to_s.to_slice
      end

      private def self.inflate(bytes : Bytes) : Bytes?
        io = IO::Memory.new
        Compress::Gzip::Reader.open(IO::Memory.new(bytes)) do |gz|
          IO.copy(gz, io, MAX_INFLATED_BYTES + 1)
        end
        return nil if io.size > MAX_INFLATED_BYTES
        io.to_slice
      rescue
        nil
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
      private def self.start_tag(src : Bytes, i : Int32, sink : IO) : Int32?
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
              # resume at the closing one: the value is dropped.
              sink.write(src[i, value_start - i])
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
