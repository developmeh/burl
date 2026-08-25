require "uri"
require "burl-backend/burl"

module Burl
  module UI
    # The raylib-free half of ticket #87: which attachment an
    # `![alt](outline.png)` names, and how big the thumbnail drawn for it
    # is allowed to be.
    #
    # Split from `app_images.cr` on exactly `external_links.cr`'s seam
    # and for its reason: everything here is a decision about strings and
    # integers, it is the part a spec can hold still, and it is the part
    # #244 (inline audio) and #93 (a chip for any attachment) reuse
    # without wanting a texture. `TextureCache` is the half that knows
    # what a GPU is; `App#image_span` is the half that knows what a pane
    # is wide.
    #
    # ## Resolution order, and what is deliberately not resolved
    #
    # A markdown image's `url` is a *source*, and burl's answer to "where
    # is that source" is the note's own attachment list and nothing else.
    # The order is:
    #
    #   1. the destination, matched against `Attachment#filename` exactly;
    #   2. its basename, so `![](img/outline.png)` finds an attachment
    #      called `outline.png` -- an author who typed a folder path is
    #      describing where the file came from, not where burl keeps it;
    #   3. the same two, case-insensitively, because the CONTEXT column's
    #      ATTACHMENTS list is what the author is reading the name off
    #      and `Outline.PNG` is a plausible transcription of it.
    #
    # Percent-escapes are decoded first (`%20` for a space is what every
    # markdown editor writes), which is the one piece of URL syntax an
    # attachment name can legitimately contain.
    #
    # **A destination with a scheme is refused before any of that.**
    # `http://example.com/a.png` is a network fetch, and burl does not
    # make one: a note that renders differently depending on whether a
    # host answers is a note that cannot be read offline, and every byte
    # burl draws should be a byte in the `.burl` (ADR-0010). Those
    # degrade to the same unavailable-image run a missing attachment
    # does, which says so rather than leaving the reader wondering.
    # An absolute path is refused for the narrower reason that it is not
    # an attachment either -- `shortcuts` is burl's way to point at a
    # file on disk, and it has a filename like every other attachment.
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
      # ADR-0029's use of it): `(note_id, filename, size, created_at)`.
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
      record Key, note_id : Int64, filename : String, size : Int64, created_at : String do
        def self.for(attachment : Burl::Attachment) : Key
          Key.new(
            note_id: attachment.note_id,
            filename: attachment.filename,
            # A shortcut has no size in the database. Its external file
            # does, and that is the field that moves when somebody edits
            # it in place, so it is worth a `stat` here -- once per cache
            # miss, never per frame.
            size: attachment.size || shortcut_size(attachment),
            created_at: attachment.created_at,
          )
        end

        private def self.shortcut_size(attachment : Burl::Attachment) : Int64
          path = attachment.external_path
          return -1_i64 unless path
          File.size(path).to_i64
        rescue
          # A shortcut is allowed to dangle -- that is the tier's whole
          # tradeoff (`Attachments#add_shortcut`) -- so a path that does
          # not stat is an ordinary state, and -1 is a perfectly good
          # identity for "there were no bytes here either".
          -1_i64
        end
      end

      # Whether `url` is something this file will even look for.
      #
      # A scheme (`https:`, `data:`, `file:`) or a leading `/` means the
      # author is naming something outside the note's attachments, which
      # is not a thing burl resolves -- see the module header.
      def self.attachment_reference?(url : String) : Bool
        return false if url.empty?
        return false if url.starts_with?('/')
        return false if url.matches?(/\A[a-zA-Z][a-zA-Z0-9+.\-]*:/)
        true
      end

      # The attachment `url` names, or nil.
      #
      # `attachments` is the note's own list, in `Attachments#list`
      # order; nothing here queries, so a caller that already has the
      # list (`App#refresh_attachments` keeps one per frame) pays
      # nothing to ask.
      def self.resolve(attachments : Array(Burl::Attachment), url : String) : Burl::Attachment?
        return nil unless attachment_reference?(url)
        name = decode(url)
        base = name.includes?('/') ? name.split('/').last : name
        return nil if base.empty?
        attachments.find { |a| a.filename == name } ||
          attachments.find { |a| a.filename == base } ||
          attachments.find { |a| a.filename.compare(base, case_insensitive: true).zero? }
      end

      # `URI.decode` with the one failure mode it has swallowed rather
      # than raised on since forever: a lone `%` is not an escape, and a
      # filename may well contain one. Nothing here is parsing a URL --
      # only undoing the escaping a markdown editor applied to a
      # filename -- so a string that does not decode is the string.
      private def self.decode(url : String) : String
        URI.decode(url)
      rescue
        url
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
