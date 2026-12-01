require "uri"
require "burl-backend/burl"

module Burl
  module UI
    # The raylib-free half of ticket #87: how big the thumbnail drawn
    # for an `![alt](outline.png)` is allowed to be.
    #
    # Split from `app_images.cr` on exactly `external_links.cr`'s seam
    # and for its reason: everything here is a decision about strings and
    # integers, it is the part a spec can hold still, and it is the part
    # #244 (inline audio) reuses without wanting a texture.
    # `TextureCache` is the half that knows what a GPU is;
    # `App#image_span` is the half that knows what a pane is wide.
    #
    # **Which attachment a destination names is `AttachmentRefs` now**
    # (#93). This header used to name "#93 (a chip for any attachment)"
    # as a future reuser of it, and that reuser arriving is what moved
    # it: `docs/design/0004-bounded-contexts.md` keeps a boundary
    # documented until a second consumer exists, and #87 plus #93 are
    # two. Nothing about the resolving changed in the move.
    module InlineImages
      # How large a decoded image is allowed to be *on the GPU*, in each
      # dimension, before it is resized down on the CPU.
      #
      # This is ADR-0029's "decode once, resize once, scale at draw" in a
      # number. It is deliberately **not** the size the thumbnail is
      # drawn at: the drawn size follows the pane, which moves with the
      # splitter and with the font size, and resizing to it would
      # re-upload every image in the note on every drag of the divider.
      # 512 is comfortably above any thumbnail bound below, so the scale
      # applied at draw time is always a reduction and never a blur.
      TEXTURE_MAX_DIM = 512

      # The height cap, as a count of `App::ROW_HEIGHT` body rows.
      #
      # The one bound the ticket says is not negotiable: fit to the pane
      # width, never scale *up* past natural size, and cap the height so
      # a single photo cannot push the rest of a note off screen. Eight
      # rows is a little over a third of a default window's body pane --
      # enough that a screenshot in a note is legible, little enough that
      # the paragraph after it is still on the same screen.
      MAX_ROWS = 8

      # An attachment's identity for cache purposes (ADR-0019's key,
      # ADR-0029's use of it): `(note_id, filename, size, created_at)`,
      # and a shortcut's modification time beside its size.
      #
      # **What makes an attachment change, not only what names it.**
      # Remove `outline.png` and attach a different `outline.png` and the
      # note and the name have not moved while the bytes have; a key of
      # the first two alone would serve the old picture until something
      # else evicted it. It is deliberately still not a content hash --
      # hashing means reading every attachment's whole blob on every
      # body rebuild, which is the cost `#refresh_attachments`' own
      # comment spent #65 removing from this exact path.
      #
      # Here rather than in `texture_cache.cr` because it is a fact about
      # attachments and not about the GPU -- which is also what lets a
      # spec hold it still without a GL context, and what makes it the
      # key #244's audio and #93's chips would use unchanged.
      #
      # **And which row holds the bytes** (plan 418 backlog): a rename or a
      # move of an attachment keeps its size and created_at
      # (`AttachmentNames`), so deleting `a.png` and renaming a same-size
      # `b.png` attached in the same millisecond to `a.png` gave the old
      # key and served the old picture. `row` is the `sqlar` rowid, the
      # `files` id (one per content, `files.content_hash` is UNIQUE) or the
      # shortcut's id -- read with the listing, so no blob is opened. Left
      # open: a remove-then-add in one millisecond that reuses the last
      # rowid, which a content hash in `sqlar_list_idx` would close at the
      # cost of a schema step.
      record Key, note_id : Int64, filename : String, size : Int64, created_at : String,
        modified : Int64 = 0_i64, row : Int64 = 0_i64 do
        def self.for(attachment : Burl::Attachment) : Key
          size, modified = attachment.size.try { |s| {s, 0_i64} } || shortcut_stamp(attachment)
          Key.new(
            note_id: attachment.note_id,
            filename: attachment.filename,
            # A shortcut has no size in the database. Its external file
            # does, and that is the field that moves when somebody edits
            # it in place, so it is worth a `stat` here -- once per cache
            # miss, never per frame.
            size: size,
            created_at: attachment.created_at,
            # ...and its modification time, from the same `stat`: a text
            # SVG edited in place very often keeps its length (`#ff0000`
            # to `#00ff00`), which size alone served stale (burl-3a, S1
            # on plan 418 slice 1). An embedded attachment cannot change
            # in place, so it carries 0.
            modified: modified,
            row: attachment.row_id || attachment.file_id || attachment.shortcut_id || 0_i64, # rule:keyrow
          )
        end

        private def self.shortcut_stamp(attachment : Burl::Attachment) : {Int64, Int64}
          path = attachment.external_path
          return {-1_i64, 0_i64} unless path
          # A drained shortcut's path is never stat'ed either (D2).
          return {-1_i64, 0_i64} if attachment.origin
          info = File.info(path)
          {info.size.to_i64, info.modification_time.to_unix_ns.to_i64}
        rescue
          # A shortcut is allowed to dangle -- that is the tier's whole
          # tradeoff (`Attachments#add_shortcut`) -- so a path that does
          # not stat is an ordinary state, and -1 is a perfectly good
          # identity for "there were no bytes here either".
          {-1_i64, 0_i64}
        end
      end

      # The drawn size of an image whose natural size is `nw` x `nh`,
      # inside a box `max_w` x `max_h`, preserving aspect and **never
      # scaling up**.
      #
      # Integer arithmetic on purpose, and rounded rather than truncated:
      # this number decides both how many rows the image reserves and
      # where the pen lands after it, and a half-pixel disagreement
      # between those two is the cursor-misalignment bug wearing a
      # picture. A degenerate input (a zero dimension, which a corrupt
      # header can produce) fits to nothing rather than dividing by it.
      def self.fit(nw : Int32, nh : Int32, max_w : Int32, max_h : Int32) : {Int32, Int32}
        return {0, 0} if nw <= 0 || nh <= 0 || max_w <= 0 || max_h <= 0
        return {nw, nh} if nw <= max_w && nh <= max_h
        scale = {max_w / nw.to_f, max_h / nh.to_f}.min
        w = {(nw * scale).round.to_i, 1}.max
        h = {(nh * scale).round.to_i, 1}.max
        {w, h}
      end

      # Whether `filename` names an SVG, which is rasterised by resvg
      # rather than decoded by raylib (plan 418). By extension, as
      # `TextureCache#format_hint` picks raylib's decoder: `.svgz` is the
      # gzipped form, which resvg reads too.
      def self.svg?(filename : String) : Bool
        ext = File.extname(filename).downcase
        ext == ".svg" || ext == ".svgz"
      end

      # The drawn size of an SVG whose natural size is `nw` x `nh`
      # (Paul, 2026-10-14: "Fit to the line's width, no row cap, at most
      # the pane's height"). The bounds are the caller's: the line's
      # width, and the body pane's visible height in place of `MAX_ROWS`.
      # Aspect kept, and never larger than the SVG's own size (Paul,
      # 2026-10-14: "Never larger than its own size"): an icon stays an
      # icon, as `.fit` rules for every picture.
      def self.fit_svg(nw : Float64, nh : Float64, max_w : Int32, max_h : Int32) : {Int32, Int32}
        return {0, 0} unless nw.finite? && nh.finite?
        fit(nw.round.clamp(0, Int32::MAX).to_i, nh.round.clamp(0, Int32::MAX).to_i, max_w, max_h)
      end

      # The same reduction applied on the CPU before upload: no larger
      # than `TEXTURE_MAX_DIM` in either dimension, and never enlarged.
      def self.texture_size(nw : Int32, nh : Int32) : {Int32, Int32}
        fit(nw, nh, TEXTURE_MAX_DIM, TEXTURE_MAX_DIM)
      end

      # How wide a thumbnail on a line indented `indent` pixels may be
      # drawn (ticket #262).
      #
      # **The line's own indent, not a fixed inset.** `#wrapped_spans`
      # wraps every other run on that line against exactly
      # `pane_width - indent`, so this is what makes an image obey the
      # same right margin its neighbouring words do. It used to be
      # `pane_width - 16`, which is one list level's worth of marker and
      # was chosen because the fit happens several frames of recursion
      # below the block that knows the indent -- so a picture inside
      # anything deeper was measured against a width its line does not
      # have, drawn into the right margin, and clipped by the body
      # pane's scissor. #187's soft tabs made indented structure
      # considerably more common than it was when that inset was
      # written.
      #
      # Here rather than inline in `App#image_max_width` because it is
      # arithmetic about a pane and an indent with no raylib in it, and
      # `checks.burl-ui-spec` builds `ui/spec/` without a GPU on purpose
      # -- the same seam `.fit` and `.rows` are on this side of.
      #
      # At least one pixel, on `#wrap_rows`' own precedent (`max_width =
      # {max_width, 1}.max`): a pane narrower than its own indent is a
      # degenerate layout, not an error, and `.fit` treats a
      # non-positive bound as "fits to nothing".
      def self.max_width(pane_width : Int32, indent : Int32) : Int32
        {pane_width - indent, 1}.max
      end

      # One of the bounds above, reduced to `percent` of itself
      # (ticket #261).
      #
      # **This is a draw-time number and it stays one.** It multiplies
      # what `App#image_max_width` and `App#image_max_height` hand to
      # `.fit`, and deliberately *not* `TEXTURE_MAX_DIM`: that is the
      # upload bound, and ADR-0029 keeps the two independent because
      # resizing to the exact drawn size would re-upload every image in
      # a note on every window resize and every font-size change. A
      # scale setting is a decision about how big the picture looks, not
      # about how many texels are on the GPU.
      #
      # Floored rather than rounded, which is the one place this file
      # departs from `.fit`'s rounding note and does it deliberately:
      # this number is a *bound*, and a bound that rounds up can exceed
      # the thing it bounds. At 100 it is an identity by construction,
      # which is what makes the default cost nothing and move no
      # committed golden.
      #
      # Never below one pixel, again for `.fit`'s reason: a zero bound
      # fits to nothing at all, and "the smallest scale hides images"
      # would be a mode change disguised as a number. `Settings` clamps
      # the percentage on read as well as on write, so a hand-edited
      # file cannot reach here with a value that would *raise* a bound
      # rather than lower it.
      def self.scaled_bound(bound : Int32, percent : Int32) : Int32
        return bound if percent == 100
        return 1 if bound <= 0 || percent <= 0
        {bound * percent // 100, 1}.max
      end

      # How many `row_height` body rows an image `h` pixels tall occupies.
      #
      # At least one, and always a whole number: `#place_structured` puts
      # row *i* at `i * ROW_HEIGHT` and ticket #84 decided that grid does
      # not learn variable heights. An image is therefore a span on one
      # row plus this many minus one empty rows reserved under it, which
      # is the shape `StyledSpan`'s own header already predicted for #87.
      def self.rows(h : Int32, row_height : Int32) : Int32
        return 1 if h <= 0 || row_height <= 0
        {(h + row_height - 1) // row_height, 1}.max
      end
    end
  end
end
