module Burl
  module Mount
    # What a note is called in the mounted folder. All of naming is here.
    #
    # A note is `STEM.note.END`, and its children are in a folder `STEM`
    # beside it. The `.note.` keeps a title from becoming a file another
    # program obeys (`CLAUDE.md`, `settings.json`, `Makefile`), and no name
    # starts with a dot, a dash or a space, for the same reason on folders
    # (`.vscode`) and on command lines (`-rf`).
    #
    # The name is only a name: a file is its note by stable id.
    module Names
      # Stands in for `/`, which no file name can hold.
      SLASH = '∕'

      # Stands in for a leading dot, dash or space, and for a control
      # character.
      STAND_IN = '_'

      # A title that is empty.
      UNTITLED = "untitled"

      # The longest name Linux filesystems take, in bytes.
      MAX_BYTES = 255

      # The endings a `code` note may have. Its language is what somebody
      # typed, so only these are believed; anything else is `txt`. Left out on
      # purpose: endings a desktop or an editor acts on (`desktop`, `service`,
      # `command`, `url`, `code-workspace`, `tf`, project files).
      CODE_ENDINGS = %w[
        bash c cc cpp cr cs css csv diff el elm erl ex exs fish go h hpp hs
        html ini java jl js json jsx kt lisp lua md ml mjs nim nix php pl
        proto puml py r rb rs scala scss sh sql swift toml ts tsx txt vim xml
        yaml yml zig zsh
      ]

      # One note of a folder, as naming needs it.
      record Entry, stable_id : String, title : String, format : String,
        extension : String?

      # The names one note has: its file, and the folder of its children.
      record Named, file : String, folder : String

      def self.ending(format : String, extension : String?) : String
        case format
        when "markdown" then "md"
        when "recipe"   then "recipe"
        when "code"
          lang = extension.try(&.downcase.lchop('.'))
          lang && CODE_ENDINGS.includes?(lang) ? lang : "txt"
        else "txt"
        end
      end

      # The names of every note in one folder, by stable id. Unique across
      # files and folders together. Every note holds both of its names, with
      # children or without, so a first child renames nothing. Where two
      # would be the same, the oldest note (stable ids sort by age) keeps the
      # plain name and the others take a piece of their own id.
      # `reserved` names belong to the mount, and no note gets one.
      def self.folder(entries : Array(Entry),
                      reserved : Array(String) = [] of String) : Hash(String, Named)
        taken = reserved.to_set
        out = {} of String => Named
        entries.sort_by(&.stable_id).each do |entry|
          title = stem(entry.title)
          tail = ".note.#{ending(entry.format, entry.extension)}"
          named = named_with(title, "", tail)
          size = 8
          while taken.includes?(named.file) || taken.includes?(named.folder)
            piece = entry.stable_id[-{size, entry.stable_id.size}.min..]
            named = named_with(title, "~#{piece}", tail)
            break if size >= entry.stable_id.size
            size += 4
          end
          taken << named.file << named.folder
          out[entry.stable_id] = named
        end
        out
      end

      # The title made safe to be part of a file name.
      def self.stem(title : String, max_bytes : Int32) : String
        cut(stem(title), max_bytes)
      end

      private def self.cut(text : String, max_bytes : Int32) : String
        return text if text.bytesize <= max_bytes
        bytes = 0
        String.build do |io|
          text.each_char do |char|
            break if (bytes += char.bytesize) > max_bytes
            io << char
          end
        end
      end

      private def self.stem(title : String) : String
        leading = true
        safe = String.build do |io|
          title.scrub.each_char do |char|
            if leading && (char == '.' || char == '-' || char.whitespace? || char.control?)
              io << STAND_IN
              next
            end
            leading = false
            io << case
            when char == '/'                      then SLASH
            when char.control?                    then STAND_IN
            when char.in?('\u{2028}', '\u{2029}') then STAND_IN
            else                                       char
            end
          end
        end
        safe.empty? ? UNTITLED : safe
      end

      # Both names, the title cut at a character boundary so the longer of
      # the two fits.
      private def self.named_with(title : String, piece : String, tail : String) : Named
        room = MAX_BYTES - piece.bytesize - tail.bytesize
        cut = cut(title, room)
        Named.new("#{cut}#{piece}#{tail}", "#{cut}#{piece}")
      end
    end
  end
end
