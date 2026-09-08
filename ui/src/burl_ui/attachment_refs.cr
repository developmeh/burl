require "uri"
require "burl-backend/burl"

module Burl
  module UI
    # Which attachment of a note a markdown destination names.
    #
    # ## Why this is its own module, and why only now (#93)
    #
    # It was `InlineImages`' until this ticket, and moving it is
    # `docs/design/0004-bounded-contexts.md`'s rule rather than taste:
    # **a boundary stays documented until a second consumer exists.**
    # #87 was the first consumer -- `![alt](outline.png)` resolving to a
    # thumbnail -- and #93 is the second, where `[label](notes.pdf)`
    # resolves to a chip that hands the file to the OS. The bar is met
    # now and was not before, which is exactly when 0004 says to move.
    #
    # Nothing here was ever image-specific except the module it lived
    # in. `InlineImages`' own header already named "#93 (a chip for any
    # attachment)" as a reuser, and `inline_images_spec.cr` has been
    # resolving `talk.pdf` -- a PDF, not an image -- since it was
    # written. The behaviour and the coverage were general; the name was
    # not, which is the drift this move removes rather than the
    # capability it adds.
    # ## Resolution order, and what is deliberately not resolved
    #
    # A markdown destination is a *source*, and burl's answer to "where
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
    module AttachmentRefs
      # A body run pointing at an attachment of the note it is in (#93).
      #
      # **The destination as written, not the attachment it resolves
      # to.** `WikiLinks::Ref` keeps its `target` and `ExternalLinks::Ref`
      # keeps its `url` on the same terms: a `Ref` is a value produced by
      # reading text, and what it names may resolve to different things
      # -- or to nothing -- as attachments are added and removed while
      # the app is open. Resolving is `.resolve` below, at the moment
      # somebody asks, against the list the note has *then*.
      #
      # `start`/`size` and the two half-open questions mirror the other
      # two `LinkTarget` members exactly, because the source view's token
      # scanning asks the same things of all three.
      record Ref, destination : String, label : String?,
        start : Int32 = -1, size : Int32 = 0 do
        # Character index one past the last character of the run.
        def end_index : Int32
          start + size
        end

        # Is `pos` *inside* this run? Half-open, which is what a click
        # asks -- `ExternalLinks::Ref#on?`'s split, for its reason.
        def on?(pos : Int32) : Bool
          pos >= start && pos < end_index
        end

        # What a reader should see: the label when there is one, the
        # destination otherwise -- `WikiLinks::Ref#display`'s rule, so a
        # chip drawn with no label still says something a person can
        # read.
        def display : String
          label || destination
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
    end
  end
end
