require "base64"
require "uri"
require "./svg_raster"

module Burl
  module UI
    # The pictures an SVG names by path, for plan 418 slice 1b: when an
    # SVG is attached, burl offers to copy the local pictures it names in
    # as attachments of the same note, so the SVG still draws them (Paul,
    # 2026-10-14; frames 1b-1 to 1b-6 on the plan note).
    #
    # Raylib-free, so a spec holds it still. The references are found by
    # `SvgRaster.local_only`'s own scan, with a resolver that records each
    # one and answers nil, so "a reference" means exactly what the drawing
    # side blanks: an `href` (any prefix) whose value is not a `#fragment`
    # or a `data:` URI. An SVG that scan refuses (an `<!ENTITY`, say) has no
    # references here and gets no offer: it draws "not an image" anyway.
    module SvgRefs
      enum Kind
        # A path, relative to the SVG's folder or absolute: copyable.
        Path
        # A URL with a scheme (`https:` and the rest): listed and not
        # fetched. Fetching is a backlog item of its own on the plan.
        Remote
        # A file that exists and is not copied: not a picture by its
        # bytes, or a system file. `reason` says which, on its row. (A
        # file outside the SVG's folder is a `Path` not found instead:
        # Paul's ruling (b) says "not found".)
        Refused
      end

      # One reference, as written (`href`) and as understood. `path` is
      # the file it names, canonical (symlinks and `..` resolved) when it
      # exists, and `size` its byte count when it is a picture this offer
      # may copy; nil otherwise. `shown` is what the offer's row prints:
      # `path`, relative to the SVG's folder when the href was relative
      # (burl-ff's F1: the href as written can hide where it points).
      record Ref, href : String, kind : Kind, path : String? = nil, size : Int64? = nil,
        shown : String = "", reason : String? = nil do
        def found? : Bool
          kind.path? && !size.nil?
        end
      end

      # Where a copyable picture may live. Paul ruled (b) on plan 418,
      # 2026-10-15: pictures only from the SVG's own folder and its
      # subfolders, judged on the canonical path, so a symlink in the
      # folder that points out of it is outside. `AnyFolder` is what 1b
      # did before the ruling, kept so the predicate stays one line.
      enum Confinement
        AnyFolder
        SvgFolder
      end

      CONFINEMENT = Confinement::SvgFolder

      def self.place_allowed?(real : String, svg_dir : String?, confinement : Confinement = CONFINEMENT) : Bool
        case confinement
        in .any_folder?
          true
        in .svg_folder?
          return false unless svg_dir
          base = canonical(svg_dir)
          real == base || real.starts_with?(base.ends_with?('/') ? base : "#{base}/")
        end
      end

      # Files the kernel or a device makes up as they are read: `/proc`'s
      # report a size of 0 and then hand over the process's environment
      # (burl-ff measured /proc/self/cmdline: 0 B listed, 109 B copied).
      # Judged on the canonical path, so a symlink into them (`/dev/fd`,
      # `/dev/stdin`) is caught too.
      SYSTEM_ROOTS = ["/proc", "/sys", "/dev"]

      # Whether `path`, as the href spells it (expanded, not resolved), is
      # in the SVG's folder under `CONFINEMENT` -- against the folder as
      # given and as resolved, so a folder reached through a link (macOS's
      # /tmp is one) is still itself.
      def self.written_inside?(path : String, svg_dir : String?) : Bool
        return place_allowed?(path, svg_dir) unless CONFINEMENT.svg_folder? && svg_dir
        written = File.expand_path(path)
        place_allowed?(written, svg_dir) || place_allowed_under?(written, File.expand_path(svg_dir))
      end

      private def self.place_allowed_under?(path : String, base : String) : Bool
        path == base || path.starts_with?(base.ends_with?('/') ? base : "#{base}/")
      end

      def self.system_path?(real : String) : Bool
        SYSTEM_ROOTS.any? { |root| real == root || real.starts_with?("#{root}/") }
      end

      # Whether `head` (a file's first bytes) starts a picture an SVG can
      # draw: PNG, JPEG, GIF or WebP by their signatures, or an SVG by its
      # first element. Never by the name: F1's "fake.png" is text.
      # `.svgz` (gzip) is not accepted; nothing asked for it.
      SNIFF_BYTES = 1024

      def self.picture?(head : Bytes) : Bool
        !picture_mime(head).nil?
      end

      # The picture's type by its first bytes, or nil when they start none
      # of the five.
      def self.picture_mime(head : Bytes) : String?
        return "image/png" if head.size >= 8 && head[0, 8] == Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        return "image/jpeg" if head.size >= 3 && head[0, 3] == Bytes[0xFF, 0xD8, 0xFF]
        return "image/gif" if head.size >= 6 && {"GIF87a", "GIF89a"}.includes?(String.new(head[0, 6]))
        return "image/webp" if head.size >= 12 && String.new(head[0, 4]) == "RIFF" && String.new(head[8, 4]) == "WEBP"
        "image/svg+xml" if svg_start?(head)
      end

      # What an SVG's reference to another attachment draws: `bytes` as a
      # `data:` URI typed by those bytes, or nil when they are not a
      # picture (burl-p8-svgreview's S3: any attachment at all went in as
      # `application/octet-stream`, typed by its name).
      def self.data_uri(bytes : Bytes) : String?
        return nil unless mime = picture_mime(bytes[0, {bytes.size, SNIFF_BYTES}.min])
        "data:#{mime};base64,#{Base64.strict_encode(bytes)}"
      end

      private def self.svg_start?(head : Bytes) : Bool
        text = String.new(head).scrub
        text = text.lchop('﻿').lstrip
        text.starts_with?('<') && text.includes?("<svg")
      end

      # A file's first `SNIFF_BYTES`, or nil when it cannot be read.
      def self.head(path : String) : Bytes?
        File.open(path) do |file|
          buffer = Bytes.new(SNIFF_BYTES)
          buffer[0, file.read(buffer)]
        end
      rescue File::Error | IO::Error
        nil
      end

      private def self.canonical(path : String) : String
        File.realpath(path)
      rescue File::Error
        File.expand_path(path)
      end

      # Every distinct reference in `bytes`, in document order, read
      # relative to `svg_dir` (the folder the SVG was attached from); nil
      # when `local_only` refuses the document.
      #
      # Nil, too, past `MAX_REFS` distinct references (burl-p8-svgreview's
      # S4): each one is a stat and a read, the list was deduplicated with
      # `Array#includes?`, and 40,000 of them took 21.7 s on every note
      # open. An SVG naming that many pictures by path gets no offer.
      MAX_REFS = 256

      def self.of(bytes : Bytes, svg_dir : String?) : Array(Ref)?
        seen = Set(String).new
        order = [] of String
        record = ->(value : String) do
          order << value if seen.add?(value)
          nil.as(String?)
        end
        return nil unless SvgRaster.local_only(bytes, resolve: record)
        return nil if order.size > MAX_REFS
        order.map { |value| classify(value, svg_dir) }
      end

      # What one `href` value names. An entity in it (`&amp;`) is decoded
      # first, as an XML reader would; `file:` URLs are paths.
      #
      # A path that exists is judged on its canonical form, in this order:
      # a system file (`/proc`, `/sys`, `/dev`) is `Refused`; a place outside
      # `CONFINEMENT` is not found, as Paul's ruling (b) words it; a file
      # whose first bytes are not a picture is `Refused`. The offer reads this at open; Copy
      # reads it again, and sniffs the bytes it actually stores.
      def self.classify(href : String, svg_dir : String?) : Ref
        text = xml_unescape(href.strip)
        # A scheme of two letters or more is a URL; one letter is a
        # Windows drive (`C:\...`), which is a path.
        if !text.starts_with?("file:") && text.matches?(/\A[A-Za-z][A-Za-z0-9+.-]+:/)
          return Ref.new(href, Kind::Remote, shown: href)
        end
        relative = false
        path = if text.starts_with?("file:")
                 URI.parse(text).path
               elsif Path[text].absolute?
                 text
               elsif svg_dir
                 relative = true
                 File.expand_path(text, svg_dir)
               end
        return Ref.new(href, Kind::Path, shown: href) unless path
        info = File.info?(path)
        real = info ? canonical(path) : File.expand_path(path)
        shown = relative && svg_dir ? Path[real].relative_to(canonical(svg_dir)).to_s : real
        return Ref.new(href, Kind::Path, real, shown: shown) unless info
        # Confinement is judged on the canonical path (burl-ff's re-reads of
        # 4c991163 and d601a51e): the href's realpath inside the folder's,
        # so a picture named through another path to that same folder is in
        # it (macOS reaches /tmp and /var through /private). The system
        # check below runs only when the canonical path or the written one
        # is inside: a /proc path named outright from outside is "not
        # found", Paul's (b) wording, and a link INSIDE the folder that
        # lands in /proc says "a system file".
        unless written_inside?(path, svg_dir) || place_allowed?(real, svg_dir)
          return Ref.new(href, Kind::Path, real, shown: shown)
        end
        if system_path?(real)
          return Ref.new(href, Kind::Refused, real, shown: shown, reason: "a system file: not copied")
        end
        return Ref.new(href, Kind::Path, real, shown: shown) unless info.file?
        return Ref.new(href, Kind::Path, real, shown: shown) unless place_allowed?(real, svg_dir)
        # Not read: closing the descriptor `.head` opens would drop SQLite's
        # SHARED lock on the notebook (`Database.held_by_this_process?`).
        if Burl::Database.held_by_this_process?(real)
          return Ref.new(href, Kind::Refused, real, shown: shown, reason: "the notebook open here: not copied")
        end
        unless head = head(real)
          return Ref.new(href, Kind::Refused, real, shown: shown, reason: "can't be read: not copied")
        end
        unless picture?(head)
          return Ref.new(href, Kind::Refused, real, shown: shown, reason: "not a picture: not copied")
        end
        Ref.new(href, Kind::Path, real, info.size.to_i64, shown: shown)
      rescue ArgumentError | File::Error | URI::Error
        # No path (a zero byte in it, a `file:` URL that does not parse), or
        # one in a folder this user may not enter: not found.
        Ref.new(href, Kind::Path, shown: href)
      end

      private def self.xml_unescape(text : String) : String
        text.gsub("&lt;", "<").gsub("&gt;", ">").gsub("&quot;", "\"").gsub("&apos;", "'").gsub("&amp;", "&")
      end

      # How many references draw from inside the SVG itself (`data:`
      # URIs): 1b-5's summary counts them ("2 drawn inside the SVG").
      def self.inline_count(bytes : Bytes) : Int32
        String.new(bytes).scan(/\bhref\s*=\s*["']\s*data:/).size
      end

      # `bytes` with each `href` whose value (as written) is a key of
      # `names` rewritten to that name (frame 1b-6). Every other byte is
      # left as it was. Not a safety boundary: whatever this leaves, the
      # drawing still goes through `local_only`.
      def self.rewrite(bytes : Bytes, names : Hash(String, String)) : Bytes
        text = String.new(bytes)
        text.gsub(/(\b(?:[A-Za-z_][\w.-]*:)?href\s*=\s*)(["'])(.*?)\2/m) do |whole, match|
          if name = names[match[3]]?
            "#{match[1]}#{match[2]}#{name}#{match[2]}"
          else
            whole
          end
        end.to_slice
      end

      # The name a copied picture is attached under: its file name, or
      # with `-2`, `-3` ... before the extension when that name is already
      # taken by a different file (frame 1b-5). `taken` answers whether a
      # name is in use.
      def self.attachment_name(path : String, & : String -> Bool) : String
        base = File.basename(path)
        return base unless yield base
        ext = File.extname(base)
        stem = base[0, base.size - ext.size]
        n = 2
        loop do
          candidate = "#{stem}-#{n}#{ext}"
          return candidate unless yield candidate
          n += 1
        end
      end
    end
  end
end
