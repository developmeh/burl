require "base64"
require "./app"
require "./attachment_refs"
require "./inline_images"
require "./inline_drops"
require "./texture_cache"
require "./svg_cache"
require "./app_svg_jobs"

module Burl
  module UI
    # `![alt](outline.png)` in a markdown note, drawn (ticket #87).
    #
    # The half of that ticket that knows what a pane is wide and where an
    # attachment's bytes come from. The two halves either side of it are
    # deliberately elsewhere: `inline_images.cr` is the string and integer
    # arithmetic (which attachment a destination names, how big a
    # thumbnail is allowed to be), and `texture_cache.cr` is the GPU
    # resource with a lifetime. ADR-0029 argues the split; the short
    # version is that only the middle one of the three needs an `App`.
    #
    # ## What this adds to the layout model, which is nothing
    #
    # #84 landed `SpanBox`: a span that pins its own origin and paints a
    # rectangle where its glyphs would have gone, advancing the pen by
    # its own declared width. `StyledSpan`'s own header predicted this
    # ticket as "that block plus a texture", and that is exactly what it
    # is -- `SpanImage` rides alongside the box and decides what gets
    # painted inside it. There is no second line kind, no variable row
    # height, and no second placement pass. `#place_structured` is still
    # the one loop both the drawing and the hit test read.
    #
    # The one thing an image needs that a table rule did not is *height*:
    # a rule fits inside its row band and a thumbnail does not. It takes
    # the rows under it, reserved as empty `StyledLine`s by
    # `#reserve_image_rows` after the wrap has decided which row the
    # image landed on. That keeps virtualisation a row count rather than
    # a running sum of heights, which is the property `#place_structured`
    # is written to protect.
    #
    # ## What a click on one does
    #
    # `App#open_attachment`, through the ordinary named-action path --
    # the span carries `"open-attachment:<i>"` and `#build_actions`
    # resolves it, exactly as #176's checkbox carries `"todo-toggle:<i>"`.
    # So a click on a thumbnail and the scripted step a render scenario
    # uses are one code path, and the thing the click reaches is the
    # `xdg-open` handoff burl has had since attachments landed rather
    # than a viewer this project would have had to write (ADR-0019,
    # rejected).
    @[Part("window")]
    class App
      # A texture to paint inside a span's `SpanBox`, and enough to say
      # what happened when there isn't one.
      #
      # `texture` is nil for every failure mode, and a nil texture is not
      # an error state this record is holding open for later: it is the
      # *ordinary* case of a body that names a file which is not
      # attached, and the span it rides on is a plain text run saying so.
      # Carrying the failure here rather than dropping it is what lets
      # `app_manifest.cr` report an unavailable image at the rectangle
      # the apology was drawn in -- so a render scenario can assert that
      # a broken image said something, which is the difference between
      # degrading and being silent.
      #
      # `name` is the attachment's filename, or the destination as
      # written when nothing resolved. It is what the manifest names the
      # image by and what #244/#245 would name a player by.
      #
      # `raster` is a drawn SVG's key in `SvgTextures`, which drawing it
      # reports, so a raster on screen is never evicted (BUG SVGBLINK).
      record SpanImage, name : String, state : String, texture : Raylib::Texture2D? = nil,
        svg : PictureRequest? = nil, raster : {InlineImages::Key, Int32}? = nil

      # One inline image the body pane drew this frame, at the rectangle
      # it drew it in -- `DrawnLink`'s contract (app_structured_view.cr)
      # for the same reason: the manifest is render-harness ground truth,
      # and an image burl claims to have drawn somewhere it did not is
      # the one thing a golden cannot say out loud.
      record DrawnImage, name : String, state : String,
        x : Int32, y : Int32, w : Int32, h : Int32

      # Every inline image the body pane drew this frame, in draw order.
      # Declared here with a default rather than in `app.cr`'s
      # `initialize`, on the standing precedent `@drawn_body_links` sets.
      @drawn_body_images = [] of DrawnImage

      getter drawn_body_images : Array(DrawnImage)

      # #93's chips, on `DrawnImage`'s contract exactly: recorded at the
      # moment one is drawn, from the rectangle it was drawn into, so
      # the manifest cannot claim a chip the pixels do not have.
      #
      # No rectangle on this one, unlike `DrawnImage`. An image's
      # recorded box is what proves the *scale* setting reached the
      # drawing (#261 asserts `body_image_size` against it); a chip's
      # size is a function of its own label and answers no question
      # anybody is asking. `body_chips` reports what it points at and
      # what clicking it will do, which is the whole of what #93 says a
      # chip has to say out loud.
      record DrawnChip, name : String, state : String

      @drawn_body_chips = [] of DrawnChip

      getter drawn_body_chips : Array(DrawnChip)

      # The one texture cache, owned by `App` (ADR-0029).
      #
      # Owned here and not by the markdown view, which is the file that
      # asks it for things, because its lifetime is the *app's*: it has
      # to be emptied when File > Open replaces the database (a
      # `note_id` means a row in one file, and after a handover the same
      # id is a different note) and it has to be emptied before
      # `Raylib.close_window`. Neither of those is a fact the body pane
      # knows. #93's chips and #244's players would take from the same
      # instance for the same reason.
      @textures = TextureCache.new

      getter textures : TextureCache

      # The pixel indent of the markdown block currently being laid out,
      # live only for the duration of one layout pass (ticket #262).
      #
      # Here rather than in `app_markdown.cr` for the reason
      # `@md_table_index` and friends are in `app_table_cell.cr`: they
      # are per-render markdown state that exists *for one feature*, and
      # this one exists for `#image_max_width`. `#append_block` is the
      # only writer -- it is the one method that recurses over blocks
      # and therefore the only one that knows an indent -- and
      # `#append_image`, several frames of inline recursion below it, is
      # the only reader.
      #
      # Zero is the honest default and not a sentinel: a producer that
      # is not `#markdown_lines` (todo.txt, rich text) lays out no
      # images at all, and if one ever does, an unindented line is
      # exactly what it would have.
      @md_indent : Int32 = 0

      # The states `SpanImage#state` can hold, as the manifest spells
      # them. `"drawn"` and the three `ImageFailure` labels;
      # named here rather than written out at each call site so that
      # `expect/*.rules` and this file cannot drift.
      IMAGE_STATE_DRAWN = "drawn"

      # `#build_actions` registers this many `open-attachment:<i>`
      # entries, on `MAX_TODO_TOGGLES`' pattern and for its reason: an
      # action is a *name*, so the table has to hold every name a body
      # could produce before that body is parsed.
      #
      # 128 rather than the 512 todo toggles get, because the axis is
      # different: a todo.txt note is a list and 512 tasks is a plausible
      # one, while this counts *attachments on a single note*, and the
      # CONTEXT column lists them one row each in a column 420 pixels
      # tall. A note past this has stopped being a note.
      MAX_ATTACHMENT_OPENS = 128

      # The action name a thumbnail carries, and the name a scripted
      # `open-attachment:0` resolves. A helper rather than the string
      # spelled at both call sites, on `App.todo_toggle_action`'s pattern
      # and for its reason: the producer that writes the name onto a span
      # and the table that registers it must not be able to disagree.
      def self.attachment_open_action(index : Int32) : String
        "open-attachment:#{index}"
      end

      # How wide a thumbnail may be drawn.
      #
      # **The pane less the line's own `indent`** (ticket #262). It was
      # `@body_pane_width - 16` under #87 -- a fixed inset covering one
      # list level -- because this method is reached from
      # `#append_inline`, which is several frames of recursion below the
      # block that knows the indent. So an image inside anything deeper
      # was measured against a width its line does not have, drawn into
      # the right margin, and clipped by the body pane's scissor
      # (`app_draw.cr`). `#wrapped_spans` wraps every other run on that
      # line against exactly `@body_pane_width - indent`, and this is
      # now the same number.
      #
      # The indent arrives through `@md_indent` rather than through a
      # parameter, and #262 named two shapes for that without picking
      # one. Threading it puts one more argument on `#append_inline`,
      # the hottest method in `app_markdown.cr`, for the benefit of one
      # arm of its `case`; moving the fit out to `#place_structured`
      # collides with `#wrap_rows`, which needs the drawn width to
      # decide whether a box fits on a row, so the fit would have to
      # happen twice. A field owned by the one method that recurses over
      # blocks is the third, and it is the shape `@md_table_index`,
      # `@md_table_cell_ordinal` and `@md_source_lines` already set in
      # this file for this exact problem: per-render markdown state the
      # block walk writes and the inline walk reads.
      #
      # `Settings#image_scale_percent` then scales it (#261). That can
      # only reduce, so the text's right edge stays the ceiling.
      #
      # Inside an embed card the card's own text width is the edge
      # (`@card_image_width`, set by `#embed_rows`): the card wraps its
      # line at that width, and a picture wider than the words beside it
      # would run out of the band (plan 188, frame IMG-2's callout).
      #
      # Outside a card the bound is `#body_text_width`, the width the
      # text wraps at, not the whole pane (plan 285, lane-imgclip). A
      # picture is drawn from `#body_text_x`, which is in by the remark
      # gutter on a markdown note, and the body's scissor stops at the
      # pane's edge, so a picture fitted to the pane lost its right 16 px
      # (burl-66, 2026-10-14: `body-image-indented`'s border cut;
      # `body_image_right_edge` sees it).
      private def image_max_width : Int32
        InlineImages.scaled_bound(
          @card_image_width || InlineImages.max_width(body_text_width, @md_indent),
          @settings.image_scale_percent_clamped)
      end

      # And how tall. The bound the ticket calls non-negotiable: a single
      # photo may not push the rest of a note off screen, whatever its
      # aspect ratio.
      #
      # #261's scale multiplies it and **cannot raise it**: `Settings`
      # clamps the percentage to 100 on read as well as on write, so
      # eight rows is still the most a thumbnail can ever take and the
      # preference only ever buys a smaller one.
      private def image_max_height : Int32
        InlineImages.scaled_bound(
          ROW_HEIGHT * InlineImages::MAX_ROWS,
          @settings.image_scale_percent_clamped)
      end

      # An `image` node from cmark, as spans.
      #
      # Split out of `#append_inline`'s arm (app_markdown.cr), which
      # until this ticket coloured an image as if it were a link. Two
      # shapes come out of here and only two: a `SpanBox` carrying a
      # texture, or a run of text saying why there isn't one. Nothing
      # raises -- attachment bytes are arbitrary user input and every way
      # they can disappoint is an ordinary state, enumerated in
      # `ImageFailure`.
      private def append_image(spans : Array(StyledSpan), node : Markdown::Node,
                               size : Int32, face : Fonts::Face, strike : Bool) : Nil
        append_image_source(spans, node.url, image_alt(node, size),
          size, face, strike)
      end

      # The same thing for a caller that has a source and a label rather
      # than a markdown node (#91).
      #
      # **Extracted rather than copied**, and that is #91's own
      # instruction: *"use whatever layout model #84 landed rather than
      # inventing a second"*. Everything below the first two lines of
      # `#append_image` was already format-agnostic -- resolution,
      # absence, the texture cache, the fit, and all four failure
      # labels -- and a richtext image span differs from a markdown one
      # only in where the source string came from.
      #
      # A second implementation would be a second set of failure states
      # to keep in step, and `body_images`' manifest contract would then
      # have two producers that have to agree about `state` rather than
      # one that cannot disagree with itself.
      private def append_image_source(spans : Array(StyledSpan), url : String?,
                                      alt : String, size : Int32,
                                      face : Fonts::Face, strike : Bool) : Nil
        # In a card, the SOURCE note's attachments (plan 188, Paul
        # 2026-10-05: "a card draws the SOURCE note's image"): a card is
        # another note's line, and the file its image names is attached
        # there, not to the note the card sits in.
        attachment = AttachmentRefs.resolve(@card_attachments || @attachments, url)
        unless attachment
          spans << unavailable_image_span(alt, url.presence || "(no source)",
            ImageFailure::Missing, size, face, strike)
          return
        end
        # Asked of the row, before the cache and before any read (#335,
        # ADR-0037 SS4). An absent attachment has a handle and no bytes,
        # and every other surface in this app learns that by asking
        # rather than by trying: the CONTEXT column reads
        # `Attachment#absent?`, the click does, and so does this.
        #
        # Below this line it would be indistinguishable from a read that
        # failed -- `#attachment_image_bytes` returns nil, `#decode`
        # turns nil into `Unreadable`, and the body pane would draw
        # `file missing` over a file nothing is wrong with. It also
        # keeps the texture cache from taking an entry for a picture
        # that can never be uploaded.
        if attachment.absent?
          spans << unavailable_image_span(alt, attachment.filename,
            ImageFailure::Absent, size, face, strike)
          return
        end
        if InlineImages.svg?(attachment.filename)
          append_svg(spans, attachment, alt, size, face, strike)
          return
        end
        entry = @textures.get(attachment) { attachment_image_bytes(attachment) }
        case entry
        in ImageFailure
          spans << unavailable_image_span(alt, attachment.filename, entry, size, face, strike)
        in ImageTexture
          w, h = InlineImages.fit(entry.natural_w, entry.natural_h,
            image_max_width, image_max_height)
          if w <= 0 || h <= 0
            spans << unavailable_image_span(alt, attachment.filename,
              ImageFailure::Undecodable, size, face, strike)
            return
          end
          # `Raylib::WHITE` is the *tint* `#draw_structured` passes to
          # `DrawTexturePro`, not a fill: a box carrying a texture never
          # reaches the `draw_rectangle` branch. It is white rather than
          # anything else because tinting a photograph is not a thing
          # this feature does.
          spans << StyledSpan.new("", Raylib::WHITE, size,
            box: SpanBox.new(dy: 0, w: w, h: h),
            image: SpanImage.new(name: attachment.filename, state: IMAGE_STATE_DRAWN,
              texture: entry.texture),
            action: @card_attachments ? embed_image_slot(attachment) : attachment_action_for(attachment))
        end
      end

      # An SVG attachment (plan 418), drawn into the same `SpanBox` a
      # raster image is, under a different bound: the line's width as
      # every image has, and the body pane's visible height in place of
      # #87's eight rows (Paul, 2026-10-14: "Fit to the line's width, no
      # row cap, at most the pane's height"). Note 413's frames are 1280
      # wide with 11 px text, and eight rows would draw that text at
      # 2.3 px. #261's scale reduces both bounds, as it does a photo's.
      #
      # Fitted from the SVG's natural size, then rasterised at that width
      # rounded up to `SvgRaster::WIDTH_STEP` and drawn scaled down to it:
      # the raster's width is in the cache key, so a resize makes a new
      # one only when it crosses a step.
      #
      # Nothing here parses or rasterises (lane-svgbudget). The size is
      # the root tag's (`#svg_natural`), and a raster not made yet is a
      # waiting box at the picture's size, which asks for its raster when
      # it is drawn (app_svg_jobs.cr). An SVG the probe cannot size waits
      # in a box `SVG_PROVISIONAL_ROWS` tall until its parse says.
      private def append_svg(spans : Array(StyledSpan), attachment : Burl::Attachment,
                             alt : String, size : Int32, face : Fonts::Face, strike : Bool) : Nil
        natural = svg_natural(attachment) || {image_max_width.to_f, (ROW_HEIGHT * SVG_PROVISIONAL_ROWS).to_f}
        if natural.is_a?(ImageFailure)
          spans << unavailable_image_span(alt, attachment.filename, natural, size, face, strike)
          return
        end
        w, h = InlineImages.fit_svg(natural[0], natural[1], image_max_width, svg_max_height)
        unless w > 0 && h > 0
          spans << unavailable_image_span(alt, attachment.filename, ImageFailure::Undecodable, size, face, strike)
          return
        end
        key = InlineImages::Key.for(attachment)
        width = svg_textures.width_for(key, SvgRaster.raster_width(w))
        entry = svg_textures.cached(key, width)
        if entry.is_a?(ImageFailure)
          spans << unavailable_image_span(alt, attachment.filename, entry, size, face, strike)
          return
        end
        image = if entry
                  SpanImage.new(name: attachment.filename, state: IMAGE_STATE_DRAWN, texture: entry.texture,
                    raster: {key, width})
                else
                  SpanImage.new(name: attachment.filename, state: IMAGE_STATE_DRAWING,
                    svg: SvgRequest.new(attachment, width, @card_attachments || @attachments, alt))
                end
        spans << StyledSpan.new("", Raylib::WHITE, size,
          box: SpanBox.new(dy: 0, w: w, h: h), image: image,
          action: @card_attachments ? embed_image_slot(attachment) : attachment_action_for(attachment))
      end

      # The height an SVG waits at when its root tag gives no size.
      SVG_PROVISIONAL_ROWS = 4

      # How an SVG draws the pictures it names (plan 418 slice 1b): a
      # reference that names another attachment of the same note -- or of
      # the card's source note, inside a card -- is answered with that
      # attachment's bytes as a `data:` URI, so the copy Paul's offer
      # makes is what draws. `SvgRaster.local_only` uses only a `data:`
      # answer; every other reference is blanked as before, and no file is
      # read off disk. A linked SVG, whose bytes burl never rewrites,
      # draws its pictures through this alone (coordinator's ruling (a)).
      #
      # `pool` is the note's attachments, or the card's source note's,
      # carried in from the layout by the `SvgRequest`. Answered on the
      # frame, before the parse is submitted (app_svg_jobs.cr).
      private def svg_picture_data(pool : Array(Burl::Attachment), svg : Burl::Attachment, href : String) : String?
        return nil unless named = AttachmentRefs.resolve(pool, href)
        return nil if named.filename == svg.filename
        return nil unless bytes = attachment_image_bytes(named)
        SvgRefs.data_uri(bytes)
      end

      # The body pane's visible height, as #261's scale leaves it: what
      # an SVG may be at most (Paul, 2026-10-14), so one frame never
      # needs scrolling to see whole.
      #
      # Inside an embed card (`@card_image_width`, as `#image_max_width`
      # asks) it is #87's 8 rows instead, as for every picture in a card
      # (Paul, 2026-10-14, plan 418: "8 rows, as every picture in a
      # card"): a card stays card-sized, and a click opens the picture.
      private def svg_max_height : Int32
        return image_max_height if @card_image_width
        InlineImages.scaled_bound(ROW_HEIGHT * body_visible_rows,
          @settings.image_scale_percent_clamped)
      end

      # The named action for a thumbnail, or nil past the table's bound.
      #
      # An index into `@attachments`, which is the same list
      # `#open_attachment` indexes and the same list the CONTEXT column
      # draws -- so the thumbnail and the ATTACHMENTS row open the same
      # file by construction rather than by two lookups agreeing.
      private def attachment_action_for(attachment : Burl::Attachment) : String?
        index = @attachments.index { |a| a.filename == attachment.filename && a.kind == attachment.kind }
        return nil unless index && index < MAX_ATTACHMENT_OPENS
        App.attachment_open_action(index)
      end

      # The run drawn where a thumbnail could not be.
      #
      # **Alt text, and then what went wrong, in one span.** The ticket
      # asks for two things that pull in opposite directions -- degrade
      # to the alt text, and do not be silent -- and a run reading
      # `Diagram [image not attached: outline.png]` is the only shape
      # that does both. Alt text alone is silent: a reader who wrote
      # `![Diagram](outline.png)` and sees the word "Diagram" has no way
      # to tell a picture that failed from a caption they typed. The
      # reason alone throws away the sentence the author wrote for
      # exactly this case.
      #
      # `Palette.muted`, and deliberately **not** `Palette.link`, which
      # is what this arm painted before this ticket. Blue says "this
      # goes somewhere" and a broken image goes nowhere; a reader
      # clicking it and getting nothing is a second small lie on top of
      # the first.
      #
      # ASCII square brackets rather than any nicer glyph: the atlas bakes
      # only `Fonts::CODEPOINTS` and anything outside it draws as `?`,
      # which is the same constraint `#append_list`'s marker and #84's
      # table rules work under.
      private def unavailable_image_span(alt : String, name : String,
                                         failure : ImageFailure,
                                         size : Int32, face : Fonts::Face, strike : Bool) : StyledSpan
        marker = "[image #{failure.label}: #{name}]"
        text = alt.empty? ? marker : "#{alt} #{marker}"
        StyledSpan.new(text, Palette.muted, size,
          image: SpanImage.new(name: name, state: failure.label),
          face: face, strike: strike)
      end

      # An image node's alt text: its inline children, flattened.
      #
      # Through `#inline_spans` rather than a bespoke walk, so that
      # `![a **bold** caption](x.png)` degrades to the words somebody
      # typed rather than to a subset of them. The colour handed in is
      # discarded -- only `#text` is read -- but it has to be *a* colour,
      # and `Palette.muted` is the one the run this ends up in is drawn
      # in anyway.
      private def image_alt(node : Markdown::Node, size : Int32) : String
        inline_spans(node, Palette.muted, size).map(&.text).join.strip
      end

      # The bytes behind an attachment, or nil.
      #
      # Both embedded tiers go through `Attachments#open_bytes`, which
      # already knows the difference between a `sqlar` blob and a chunked
      # one. A `shortcut` is the case that has no bytes in the database
      # at all: it names a file on the user's filesystem, which is the
      # tier's whole point and also the reason it can dangle. Read
      # binary-safe (`#getb_to_end`, not `File.read`, which would decode
      # a PNG as UTF-8 and mangle it).
      #
      # The size ceiling is the one guard against a decode bomb this
      # process can actually make: raylib decodes into memory before
      # anything here can look at the result, so a header claiming
      # 60000x60000 is already a 14 GB allocation by the time
      # `LoadImageFromMemory` returns. Refusing implausibly large
      # *sources* does not close that hole and is not pretending to --
      # it closes the ordinary version of it, which is somebody writing
      # `![](video.mov)` and burl trying to decode 900 MB.
      # An **absent** attachment (#333, ADR-0037) is nil for the same
      # reason an oversized or a dangling one is, and it is the case this
      # method most needed to grow. Without it, opening a stripped
      # `.burl` on a note whose body says `![](outline.png)` would raise
      # `Attachments::AbsentError` **inside `#draw`, sixty times a
      # second** -- a crash on a file that is not damaged, which is
      # exactly the failure this whole feature is arranged to avoid. Nil
      # puts the alt text where the thumbnail would have gone, which is
      # what the reader of a light copy should see. Asked of the row
      # rather than caught off the read, on ADR-0037's "a named state,
      # not a failed read" rule.
      # `#append_image` now answers the absent case above this method and
      # never reaches the line below with one, so this guard no longer
      # decides what a reader sees -- and it stays, because what it
      # prevents is `Attachments#open_bytes` raising `AbsentError` from
      # inside `#draw`. That is the crash #333 was written to close, this
      # is a `Bytes?`-returning method with a `TextureCache` block
      # between it and its caller, and a guard whose only cost is one
      # comparison is the wrong thing to trim.
      private def attachment_image_bytes(attachment : Burl::Attachment) : Bytes?
        if attachment.embedded?
          return nil if attachment.absent?
          size = attachment.size
          return nil if size && size > TextureCache::MAX_SOURCE_BYTES
          @attachment_store.open_bytes(attachment)
        else
          # A shortcut a drain brought in names a path another machine
          # chose, so it is never read; it draws as an unreadable picture
          # (D2, burl-coordinator, 2026-12-01).
          return nil if attachment.origin
          attachment.external_path.try { |path| read_linked_picture(path) }
        end
      end

      # The bytes at a link's `path`, or nil when it cannot be opened or
      # read. A body is laid out in a frame, where nothing else answers it.
      private def read_linked_picture(path : String) : Bytes?
        return nil unless File.exists?(path)
        return nil if File.size(path) > TextureCache::MAX_SOURCE_BYTES
        # A link row can name the notebook itself (written by another
        # program, or the link's target since replaced). Not read:
        # closing the descriptor would drop SQLite's SHARED lock on it.
        return nil if Burl::Database.held_by_this_process?(path)
        File.open(path) { |f| f.getb_to_end }
      rescue IO::Error | ArgumentError # ArgumentError: a zero byte in the path
        nil
      end

      # The empty rows an image reserves under itself.
      #
      # Run after the wrap rather than before it, because the wrap is
      # what decides which row an image lands on: `text ![a](x.png)`
      # puts the thumbnail at the end of a line of prose, and a
      # reservation computed before that would have guessed. A line with
      # two images on it reserves for the taller of the two, which is
      # what "the row grid does not learn variable heights" means in
      # practice.
      #
      # Whole `ROW_HEIGHT` rows, and always at least the one the image
      # is on: `#place_structured` puts row *i* at `i * ROW_HEIGHT` and
      # #84 decided that stays true. The cost is that a thumbnail can
      # leave up to 21 pixels of air under it, which is the same
      # rounding a heading's larger glyphs already live with.
      private def reserve_image_rows(lines : Array(StyledLine)) : Array(StyledLine)
        return lines unless lines.any? { |line| line.spans.any? { |s| s.image && s.box } }
        out = [] of StyledLine
        lines.each do |line|
          out << line
          image_rows_under(line.spans).times do
            out << StyledLine.new([] of StyledSpan, line.indent)
          end
        end
        out
      end

      # How many rows one laid-out row's tallest thumbnail needs
      # *underneath* it -- zero for a row with no picture on it.
      #
      # Split out of `#reserve_image_rows` above for #262, because that
      # method is not the only thing that has to ask. `#append_table`
      # builds its grid by hand through `#wrap_rows` and owns its own
      # heights, so an image in a cell never reached the pane wrapper's
      # reservation at all and was drawn over the rows beneath it. What
      # it needed was not a second mechanism but this one number, which
      # is why this is a method and not a copy: "how far down does this
      # line's tallest picture reach" now has one answer, and a table
      # cell and a paragraph cannot start disagreeing about it.
      #
      # A row with two images on it reserves for the taller, which is
      # what "the grid does not learn variable heights" means in
      # practice. Boxes carrying no `image` -- #84's column rules and
      # header separator, #213's focus band and cell hit targets -- are
      # skipped: they are drawn inside their row's own `ROW_HEIGHT`
      # band by construction and reserve nothing.
      private def image_rows_under(spans : Array(StyledSpan)) : Int32
        tallest = 0
        spans.each do |span|
          next unless span.image
          next unless box = span.box
          tallest = box.dy + box.h if box.dy + box.h > tallest
        end
        return 0 if tallest.zero?
        InlineImages.rows(tallest, ROW_HEIGHT) - 1
      end

      # An SVG still waiting for its raster: asked for when any of its box
      # is inside the pane, so a picture scrolled past costs nothing.
      #
      # It is drawn as Paul ruled on plan 418's REVIEW 2026-10-17 ("Its
      # caption and "[image drawing: name]" in a box at the picture's
      # size"): a one-pixel box in the rule grey, at the size the picture
      # will take, holding the caption and then the failure line's marker
      # with the `drawing` label, both in muted grey. Each line is cut to
      # the box, and a line scrolled above the pane is not drawn.
      private def draw_svg_waiting(request : PictureRequest, placed : PlacedSpan, box : SpanBox, size : Int32) : Nil
        top = placed.y + box.dy
        return if top + box.h <= body_text_top
        want_svg!(request)
        shown = {top, body_text_top}.max
        draw_thin_outline(placed.x, shown, box.w, top + box.h - shown, Chrome.rule)
        # A fence names no file: "[diagram drawing]" (REVIEW 2157 G).
        marker = request.is_a?(PumlRequest) ? "[diagram #{IMAGE_STATE_DRAWING}]" : "[image #{IMAGE_STATE_DRAWING}: #{request.label}]"
        lines = request.alt.empty? ? [marker] : [request.alt, marker]
        room = box.w - 2 * SVG_WAITING_PAD
        lines.each_with_index do |line, i|
          y = top + SVG_WAITING_PAD + i * ROW_HEIGHT
          next if y < body_text_top
          break if y + ROW_HEIGHT > top + box.h
          draw_text(elide_to(line, room, size), placed.x + SVG_WAITING_PAD, y, size, Palette.muted)
        end
      end

      # The waiting box's inset, measured off the frame Paul approved.
      SVG_WAITING_PAD = 14

      # `text` cut from the right, with an ellipsis, to fit `width`.
      private def elide_to(text : String, width : Int32, size : Int32) : String
        return text if measure_text(text, size) <= width
        chars = text.chars
        (chars.size - 1).downto(0) do |keep|
          candidate = chars[0, keep].join + "…"
          return candidate if measure_text(candidate, size) <= width
        end
        ""
      end

      # One thumbnail, painted into the rectangle `#place_structured`
      # put its span in.
      #
      # `DrawTexturePro`'s *source* rectangle is what keeps a
      # part-scrolled image honest. An image eight rows tall whose first
      # row has scrolled above the pane is still mostly on screen, and
      # the alternatives were both wrong: drawing it whole would put ink
      # above `body_text_top`, into the pixels the tab strip owns and
      # outside what the render rules would accept, and refusing to draw
      # it at all would make a picture vanish the instant one wheel notch
      # moved its top row past the edge. Sampling only the part of the
      # texture that is still inside the pane costs one subtraction and
      # is what the primitive is for.
      #
      # Nothing is clipped at the *bottom*: the body pane's scissor
      # (`app_draw.cr`) is the pane's own edge and an image running past
      # it meets it there, exactly as an over-wide table does.
      private def draw_span_texture(texture : Raylib::Texture2D, placed : PlacedSpan,
                                    box : SpanBox) : Nil
        top = placed.y + box.dy
        hidden = body_text_top - top
        hidden = 0 if hidden < 0
        return if hidden >= box.h
        visible = box.h - hidden
        # In texture space, not pane space: the texture was uploaded at
        # whatever `InlineImages::TEXTURE_MAX_DIM` allowed, and `box.h`
        # is what it is being drawn at, so the hidden fraction has to be
        # scaled between the two.
        src_hidden = (texture.height * hidden / box.h).to_f32
        Raylib.draw_texture_pro(texture,
          Raylib::Rectangle.new(x: 0f32, y: src_hidden,
            width: texture.width.to_f32, height: texture.height.to_f32 - src_hidden),
          Raylib::Rectangle.new(x: placed.x.to_f32, y: (top + hidden).to_f32,
            width: box.w.to_f32, height: visible.to_f32),
          Raylib::Vector2.new(x: 0f32, y: 0f32), 0f32, Raylib::WHITE)
      end
    end
  end
end
