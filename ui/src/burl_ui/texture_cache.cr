require "raylib-cr"
require "burl-backend/burl"
require "./inline_images"
require "./lru_budget"
require "./image_decode"

module Burl
  module UI
    # What went wrong on the way to a texture, in the words the body view
    # puts on screen (ticket #87).
    #
    # Each of these is a state a real `.burl` can be in, not a defensive
    # branch: `Missing` is a body naming a file that was never attached
    # (or was detached since), `Unreadable` is a `shortcut` whose external
    # path has moved -- or an attachment too large to be worth decoding --
    # and `Undecodable` is bytes raylib will not accept, including the
    # honest majority case of an attachment that is simply not an image.
    #
    # A failure is *cached*, on exactly the terms a success is. The
    # caller asking is the body view's line builder, which runs whenever
    # the note's lines are rebuilt; an uncached failure would be a decode
    # attempt per rebuild on bytes that will never decode.
    enum ImageFailure
      Missing
      Unreadable
      Undecodable

      # A picture the drawing child could not finish: it ran out of time
      # or died (plan 418 slice 2, Paul: "One new phrase for both: 'could
      # not be drawn'"). A malformed SVG, which resvg refuses, stays
      # `Undecodable`.
      NotDrawn

      # A handle whose bytes were left behind by a stripped export
      # (#335, ADR-0037). Not a failure in the sense the other three
      # are, and it is in this enum anyway because what the reader sees
      # is the same shape: the alt text where the picture would have
      # been, with a reason after it.
      #
      # **It exists because the reason was the wrong word.** An absent
      # attachment reaches `App#attachment_image_bytes`, which returns
      # nil rather than raising -- that guard is the whole of what #333
      # fixed, and without it a stripped `.burl` crashed inside `#draw`
      # sixty times a second. Nil then arrives at `#decode` as a read
      # that produced nothing, which is `Unreadable`, which says **file
      # missing**. ADR-0037 SS5 rules that word out by name: git-annex
      # and git-lfs have called this state absent for years, and
      # "missing" says something went wrong when nothing did. So the
      # CONTEXT column said `absent`, the footer said `this copy was
      # exported without attachment bytes`, and the body pane said the
      # file was gone.
      Absent

      # ASCII, for `footer.cr`'s reason: the atlas bakes only
      # `Fonts::CODEPOINTS`, and anything outside it draws as `?`. These
      # strings reach `expect/*.rules` through the manifest's
      # `body_images`, so they are part of an interface rather than
      # phrasing.
      def label : String
        case self
        in Missing     then "not attached"
        in Unreadable  then "file missing"
        in Undecodable then "not an image"
        in NotDrawn    then "could not be drawn"
        in Absent      then "absent"
        end
      end
    end

    # A successfully uploaded texture, with the size it had *before* the
    # upload reduction.
    #
    # `natural_w`/`natural_h` are the layout's number and `texture` is
    # the drawing's. The thumbnail is fitted from the natural size, so a
    # 4000-pixel-wide photo and a 400-pixel-wide one lay out at the ratio
    # the author would expect and neither is ever scaled *up* past what
    # it really is -- while what is actually sampled is the reduced
    # upload. Keeping both is what makes "never scale up past natural
    # size" a rule about the image rather than about whatever this
    # happened to upload.
    record ImageTexture, texture : Raylib::Texture2D, natural_w : Int32, natural_h : Int32

    alias ImageEntry = ImageTexture | ImageFailure

    # burl's first GPU resource with a lifetime (ADR-0029).
    #
    # Everything else this app puts on the GPU is loaded once and lives
    # as long as the process: `Fonts.load` rasterises two atlases at
    # startup and never frees them, which is fine because there are
    # exactly two and both are wanted for every frame. An attachment's
    # texture is neither -- there can be any number, they are wanted only
    # while a note is on screen, and they are decoded from bytes a user
    # chose.
    #
    # The policy above it (`LruBudget`) knows nothing about raylib and is
    # spec'd without one; this class is the part that does, and it is
    # deliberately three short methods of it.
    #
    # ## The rules this class is the enforcement of
    #
    # **Decode once, resize once, upload once, scale at draw.** `#get`
    # decodes the bytes, reduces the CPU image to
    # `InlineImages::TEXTURE_MAX_DIM`, uploads it, and frees the CPU copy
    # in the same breath. The size a thumbnail is *drawn* at follows the
    # pane and the font size, and so moves several times a second while
    # somebody drags the splitter; resizing the texture to it would
    # re-upload every image in the note on every one of those frames.
    #
    # **Eviction unloads, and so does teardown.** `App#shutdown!` calls
    # `#clear`, and `ui.cr` runs that *before* `Raylib.close_window`.
    # That ordering is the point: `UnloadTexture` after the window is
    # gone is a call into a destroyed GL context -- the trap
    # `app_context_menu.cr` documented for `UnloadNuklear` before
    # ADR-0018 deleted the toolkit that needed it. It is also why this
    # class has no `finalize`: a finalizer runs whenever the collector
    # feels like it, which is exactly the guarantee that cannot be made
    # about the window.
    class TextureCache < LruBudget(InlineImages::Key, ImageEntry)
      # How much GPU memory the cache keeps *between* body rebuilds, in
      # bytes -- not a ceiling on one rebuild (#477, and `LruBudget`'s
      # header for the mechanism).
      #
      # A byte budget rather than an entry count, because the resource
      # being spent is memory and an entry is not a fixed amount of it --
      # `TEXTURE_MAX_DIM` bounds one entry at 512x512x4 = 1 MiB, but a
      # note full of thin banners costs a fraction of that each and there
      # is no reason to evict those at the same count. 32 MiB is roughly
      # thirty full-size thumbnails.
      #
      # **This used to say that was "more images than any note this
      # project has met", and that stopped being true** -- note 83 in this
      # repo's own notebook carries about seventy. A note past the budget
      # is where #477 lived: the rebuild evicted thumbnails it had already
      # laid out, and the first one drew a later picture.
      #
      # **So the working set of one note is unbounded, on purpose.**
      # Every texture the current rebuild fetched stays resident until
      # the next rebuild begins: a note with N full-size images holds N
      # MiB of texture while it is on screen -- 36 MiB for the #477
      # scenario, about 70 for note 83, 200 MiB for a note of two hundred
      # -- and drops back to this budget at the first rebuild that no
      # longer asks for them. The alternative was a hard cap with a
      # placeholder past it, which nobody has asked for; it is a line on
      # the Open list rather than a guess made here.
      BUDGET_BYTES = 32_i64 * 1024 * 1024

      # The largest source an image is decoded from, in bytes.
      #
      # Read by `App#attachment_image_bytes`, which is where the bytes
      # come from; it lives here because it is a property of what this
      # class is willing to decode rather than of where a file was
      # stored. See that method for what it does and does not close.
      MAX_SOURCE_BYTES = 64_i64 * 1024 * 1024

      # And the largest decoded image, in texels. A texture that size
      # would be 256 MB of GPU memory on its own -- eight times the whole
      # cache budget -- so an attachment claiming it is refused rather
      # than uploaded. Checked on the size the header declares
      # (`ImageDecode`) before the decoder is asked, so a small file
      # declaring a huge image allocates nothing, and again on what
      # decoded.
      MAX_PIXELS = 64_000_000_i64

      def budget : Int64
        BUDGET_BYTES
      end

      # Four bytes a texel at the *uploaded* size, which is the whole
      # point of reducing before upload. A cached failure costs nothing
      # and so is never the reason anything is evicted.
      def cost(value : ImageEntry) : Int64
        return 0_i64 unless value.is_a?(ImageTexture)
        value.texture.width.to_i64 * value.texture.height.to_i64 * 4
      end

      # The one call in burl that hands memory back to the driver.
      #
      # Guarded on the id rather than called unconditionally: raylib will
      # happily ask the driver to delete texture 0, and 0 is what a
      # failed upload leaves behind. `#decode` never stores one -- it
      # turns that into `ImageFailure::Undecodable` -- so this is belt
      # and braces on the one line in this file that talks to a driver.
      def release(value : ImageEntry) : Nil
        return unless value.is_a?(ImageTexture)
        Raylib.unload_texture(value.texture) unless value.texture.id.zero?
      end

      # The texture for `attachment`, or the reason there isn't one.
      #
      # `bytes` is a block rather than a `Bytes` argument so that a hit
      # never reads the blob: `Attachments#open_bytes` inflates a whole
      # zlib stream, and the caller here is a body-view rebuild.
      def get(attachment : Burl::Attachment, &bytes : -> Bytes?) : ImageEntry
        fetch(InlineImages::Key.for(attachment)) do
          decode(attachment.filename, bytes)
        end
      end

      # Bytes in, texture or reason out. Nothing here raises.
      #
      # Four failure modes, all ordinary rather than exotic: the caller
      # could not produce bytes at all (a `shortcut` whose external file
      # has gone, a read that raised, a source past
      # `MAX_SOURCE_BYTES`); raylib refused the bytes, which is
      # everything from a truncated PNG to somebody writing
      # `![](notes.pdf)`; the header decoded to a degenerate or
      # implausible size; or the upload failed and left texture id 0.
      #
      # The extension is handed to `LoadImageFromMemory` as the format
      # hint, which is how raylib picks a decoder. A file with no
      # extension gets `.png` and either decodes or joins the list above.
      #
      # `burl.ui.image_decode` (plan 418's "and on image decode", plan 285
      # BUG FRAMETRACE), around the blob's read as well, since inflating it
      # is part of the cost. The format hint, never the name.
      private def decode(filename : String, read : -> Bytes?) : ImageEntry
        Burl::Trace.tracer.span("burl.ui.image_decode") do |span|
          span.attributes["burl.ui.image.format"] = format_hint(filename)
          entry = decode_image(filename, read)
          case entry
          in ImageTexture
            span.attributes["burl.ui.image.width"] = entry.natural_w
            span.attributes["burl.ui.image.height"] = entry.natural_h
            span.attributes["burl.ui.image.decoded"] = true
          in ImageFailure
            span.attributes["burl.ui.image.decoded"] = false
            span.attributes["burl.ui.image.failure"] = entry.to_s
          end
          entry
        end
      end

      private def decode_image(filename : String, read : -> Bytes?) : ImageEntry
        raw = begin
          read.call
        rescue
          nil
        end
        return ImageFailure::Unreadable unless raw
        return ImageFailure::Undecodable if raw.empty?

        image = ImageDecode.load(format_hint(filename), raw, MAX_PIXELS) || return ImageFailure::Undecodable
        return ImageFailure::Undecodable if image.data.null?
        if image.width <= 0 || image.height <= 0 ||
           image.width.to_i64 * image.height.to_i64 > MAX_PIXELS
          Raylib.unload_image(image)
          return ImageFailure::Undecodable
        end

        natural_w = image.width
        natural_h = image.height
        tw, th = InlineImages.texture_size(natural_w, natural_h)
        Raylib.image_resize(pointerof(image), tw, th) unless tw == natural_w && th == natural_h
        texture = Raylib.load_texture_from_image(image)
        # Freed immediately, which is ADR-0029's rule and not an
        # optimisation: `LoadTextureFromImage` copies to the GPU, so from
        # this line on the CPU pixels are a duplicate nothing reads.
        Raylib.unload_image(image)
        return ImageFailure::Undecodable if texture.id.zero?
        ImageTexture.new(texture: texture, natural_w: natural_w, natural_h: natural_h)
      end

      # raylib takes the *extension*, dot included, as its format hint.
      private def format_hint(filename : String) : String
        ext = File.extname(filename).downcase
        ext.empty? ? ".png" : ext
      end
    end
  end
end
