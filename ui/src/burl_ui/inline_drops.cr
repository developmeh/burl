require "uri"

module Burl
  module UI
    # The raylib-free half of ticket #269: the markdown tag a dropped file
    # becomes, and whether that tag is worth writing at all.
    #
    # Split from `app_attachments.cr`'s drop handling on `inline_images.cr`'s
    # own seam, and for its own reason: everything here is a decision about
    # strings, it is the part a spec can hold still, and it is the part the
    # producer half of #269 shares with every future drop target. Nothing
    # here touches a pipe or a GPU.
    #
    # ## What a drop becomes
    #
    # A dropped file is attached with the real threshold policy
    # (`Attachments#add_file`), and the body gets the tag that renders it:
    # `![filename](filename)` for a *dropped* file. The filename is the
    # resolver's own match key (`AttachmentRefs.resolve` looks a bare filename
    # up exactly, then by basename, then case-insensitively), so a tag
    # written here resolves on the very next layout pass -- the picture is
    # on screen the frame after the drop lands, read back out of the
    # database's bytes, never from the path it came in on.
    #
    # **Non-images still get a tag, and that is deliberate.** #245/#244's
    # inline video and audio and #260's SVG degrade to alt text -- the
    # designed failure mode -- but the attachment row and the tag both
    # exist, so the note says the file is here even before those tickets
    # teach the body pane to draw it. Writing nothing would make the drop a
    # silent no-op in the body for every format raylib cannot decode.
    #
    # ## The filename rules
    #
    #   - **Percent-escapes are re-encoded** (`URI.encode_path`), the same
    #     escaping every markdown editor writes -- `%20` for a space -- and
    #     `.resolve`'s `.decode` undoes. A literal `(`, `)` or `]` in a
    #     filename would otherwise end the markdown destination early and
    #     splice the rest of the name into the prose.
    #   - **A name the app cannot render as a tag is refused**: empty,
    #     or one that escapes to something unresolvable. `#usable_name?`
    #     is the one gate, so a drop that would produce a broken tag
    #     produces a footer message instead.
    module InlineDrops
      # The markdown tag for a dropped file named `filename`.
      #
      # The alt text is the raw filename and the destination is the escaped
      # one; the resolver decodes the destination back to the raw name, so
      # the pair round-trips by construction. No newline: a filename with
      # one in it is not attachable in the first place, and the tag is
      # single-line grammar.
      def self.image_tag(filename : String) : String
        "![#{filename}](#{URI.encode_path(filename)})"
      end

      # Whether `filename` can become a tag at all.
      #
      # A destination must survive escaping without turning empty, must not
      # contain a raw newline (a tag is one line; a dropped file's name is
      # a single path component by construction anyway), and the alt text
      # must not contain a `]` that would end it early -- markdown has no
      # escape for that inside alt text, so a tag around such a name would
      # be malformed however it was written. The attachment still lands
      # when this says no; only the *tag* does not.
      def self.usable_name?(filename : String) : Bool
        return false if filename.empty?
        return false if filename.includes?('\n') || filename.includes?('\r')
        return false if filename.includes?(']')
        # `%` is legal in a destination -- `.decode` swallows the lone-%
        # case -- but a name escaping to nothing is not.
        URI.encode_path(filename).size > 0
      rescue
        false
      end
    end
  end
end
