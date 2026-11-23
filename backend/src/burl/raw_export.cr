require "uri"
require "./attachment"
require "./attachment_destinations"
require "./citations"
require "./html_export"
require "./markdown_code"
require "./note"
require "./wiki_links"

module Burl
  # File > Export: the notebook as plain files, each note in its own format
  # and extension, so it can be used as an ordinary folder or handed to
  # someone without burl (plan 285, BUG EXPORTRAW). Paul, 2026-11-18:
  # *"When we 'export' we are turning burl and its contents into a raw
  # filesystem rep with files of the correct format in their format and
  # extension"*. Publishing as a site is `HtmlExport`'s job.
  #
  # The layout and the rules are Paul's (REVIEW 1519, items 1b and 1c):
  #
  # - the tree as folders: a note with children is a folder named for it,
  #   holding its own file and its children (`Work/Work.md`,
  #   `Work/Plans/Plans.md`), and a note without children is its file;
  # - a note's attachments sit beside it, so a note with attachments is a
  #   folder too, and `![x](shot.png)` finds `shot.png` without a rewrite;
  # - two names that clash in one folder, ignoring case: the later in tree
  #   order gets `-2`, `-3` before its extension, and no id is in a name;
  # - a `[[link]]` in a markdown note is a relative markdown link to the
  #   other note's file, its id dropped, and a link to a note not exported
  #   is its label as plain text.
  #
  # And Paul's answers on 1521:
  #
  # - a standalone embed of a line is the line's text in its place, then a
  #   relative link to the note it is from: `text ([label](<Note.md>))`;
  # - a citation is a footnote, as in the `.burl`'s own tail, whose source
  #   title is a relative link to that note's file;
  # - a `[[link]]` in a todo.txt, plain or code note is its label alone, so
  #   the file stays valid in its own format with no burl syntax or ids.
  #
  # A note's text is otherwise exactly its own: no heading is added.
  #
  # Pure over values, as `HtmlExport` is: the caller passes the notes, each
  # note's attachments, a link resolver, a line lookup and the attachments'
  # bytes.
  module RawExport
    # Where one note goes, relative to the export directory: its file, and
    # the attachments written beside it with their names there.
    record Place, file : String, attachments : Array({Attachment, String})

    # A code note's own extension, as written into a file name: letters,
    # digits, `_`, `+` and `-`, at most 16, after an optional dot. Anything
    # else gets `.txt`. The extension arrives unchecked by MCP and by a drain
    # of someone else's copy, and `/../../.bashrc` would otherwise walk the
    # export out of its directory (burl-support's E1).
    SAFE_EXTENSION = /\A\.?[A-Za-z0-9_+\-]{1,16}\z/

    # The extension a note's file gets: its own for a code note, when safe,
    # `.md` for markdown, `.txt` otherwise.
    def self.extension_for(note : Note) : String
      case note.format
      when "markdown" then ".md"
      when "code"
        ext = note.extension
        ext && SAFE_EXTENSION.matches?(ext) ? (ext.starts_with?('.') ? ext : ".#{ext}") : ".txt"
      else ".txt"
      end
    end

    # Every note's place, by id.
    def self.places(notes : Array(Note), attachments : Hash(Int64, Array(Attachment))) : Hash(Int64, Place)
      ids = notes.map(&.id).to_set
      children = {} of Int64 => Array(Note)
      roots = [] of Note
      notes.each do |note|
        parent = note.parent_id
        if parent && ids.includes?(parent)
          (children[parent] ||= [] of Note) << note
        else
          roots << note
        end
      end
      order = ->(list : Array(Note)) { list.sort_by { |n| {n.sort_key, n.id} } }
      places = {} of Int64 => Place
      place_in("", order.call(roots), children, attachments, Set(String).new, places, order)
      places
    end

    private def self.place_in(dir : String, siblings : Array(Note), children : Hash(Int64, Array(Note)),
                              attachments : Hash(Int64, Array(Attachment)), taken : Set(String),
                              places : Hash(Int64, Place), order : Array(Note) -> Array(Note)) : Nil
      siblings.each do |note|
        # Cleaned as a published page's name is, so `../../etc` is one
        # name and never a way out of the export. A title that cleans to
        # nothing a person could read (blank, `.`, `..`, `///`) becomes
        # `untitled`.
        cleaned = HtmlExport.clean_file_name(note.title)
        base = note.title.strip.in?("", ".", "..") || cleaned.matches?(/\A[-\s.]*\z/) ? "untitled" : cleaned
        ext = extension_for(note)
        kids = children[note.id]?
        held = attachments[note.id]? || [] of Attachment
        if (kids && !kids.empty?) || !held.empty?
          folder = unique(base, "", taken)
          taken << HtmlExport.name_key(folder)
          inner_dir = join(dir, folder)
          file_name = "#{folder}#{ext}"
          inner = Set{HtmlExport.name_key(file_name)}
          place_in(inner_dir, order.call(kids || [] of Note), children, attachments, inner, places, order)
          named = held.map do |attachment|
            name = HtmlExport.unique_file_name(HtmlExport.clean_file_name(attachment.filename), inner)
            inner << HtmlExport.name_key(name)
            {attachment, name}
          end
          places[note.id] = Place.new(join(inner_dir, file_name), named)
        else
          name = unique(base, ext, taken)
          taken << HtmlExport.name_key(name)
          places[note.id] = Place.new(join(dir, name), [] of {Attachment, String})
        end
      end
    end

    # `path`, refused unless it resolves inside `root`, the export
    # directory. Every name is cleaned before it gets here; this is the
    # check that holds if one is ever missed (burl-support's E1).
    private def self.inside!(root : String, path : String) : String
      full = File.expand_path(path)
      raise ArgumentError.new("not allowed to write #{path.inspect}: it is outside the export") unless full.starts_with?("#{root}/")
      full
    end

    # `stem` + `ext`, or `stem-2` + `ext` and on, whichever is not taken,
    # compared as `HtmlExport.name_key` compares them.
    private def self.unique(stem : String, ext : String, taken : Set(String)) : String
      return "#{stem}#{ext}" unless taken.includes?(HtmlExport.name_key("#{stem}#{ext}"))
      n = 2
      while taken.includes?(HtmlExport.name_key("#{stem}-#{n}#{ext}"))
        n += 1
      end
      "#{stem}-#{n}#{ext}"
    end

    # A path as a link destination: `#` and `%` percent-encoded, because a
    # markdown viewer reads `#` as the start of a fragment and `%` as an
    # escape. A title such as "note ids (#354)" broke every link to it
    # until this. Spaces stay as they are, inside the `<...>` form.
    def self.destination(path : String) : String
      path.gsub('%', "%25").gsub('#', "%23")
    end

    # An embed written with its `!` escaped, `\\![[...]]`, is text in burl,
    # so its brackets are left as written rather than read as a link.
    private def self.escaped_embed?(body : String, ref : WikiLinks::Ref) : Bool
      ref.start >= 2 && body[ref.start - 2, 2] == "\\!"
    end

    private def self.join(dir : String, name : String) : String
      dir.empty? ? name : "#{dir}/#{name}"
    end

    # Writes every note and its attachments under `directory`.
    # `resolve` names the note a link points at, or nil; `cite` turns a
    # markdown body's citations into footnotes (or leaves it as it is).
    # The block writes one attachment's bytes to the file it is handed, so
    # a large one goes through a chunk at a time (plan 285 backlog).
    def self.write(notes : Array(Note), directory : String,
                   attachments : Hash(Int64, Array(Attachment)),
                   resolve : WikiLinks::Ref -> Int64?,
                   line : String -> {String, Int64, String}?,
                   & : Attachment, IO ->) : Nil
      places = places(notes, attachments)
      sources = Sources.new(places, resolve, line)
      root = File.expand_path(directory)
      notes.each do |note|
        place = places[note.id]
        path = inside!(root, File.join(directory, place.file))
        Dir.mkdir_p(File.dirname(path))
        File.write(path, body_for(note, place, attachments, sources))
        place.attachments.each do |(attachment, name)|
          File.open(inside!(root, File.join(File.dirname(path), name)), "w") { |file| yield attachment, file }
        end
      end
    end

    # What a note's text needs from the rest of the export: where every
    # note went, which note a `[[link]]` names, and an embedded line's
    # text, note id and that note's title.
    record Sources, places : Hash(Int64, Place), resolve : WikiLinks::Ref -> Int64?,
      line : String -> {String, Int64, String}?

    private def self.body_for(note : Note, place : Place,
                              attachments : Hash(Int64, Array(Attachment)), sources : Sources) : String
      return labels(note.body, code: note.format == "code") unless note.format == "markdown"
      body = cite(note.body, place, sources)
      body = embed(body, place, sources)
      body = map_attachments(body, note, place, attachments)
      link(body, place, sources)
    end

    # A todo.txt, plain or code note's text with each reference, `[[...]]`
    # or `![[...]]`, as its label alone (Paul, 1521).
    #
    # In a code note `[[...]]` is the language's own syntax as often as a
    # link: TOML's `[[bin]]`, bash's `[[ -f x ]]`, Lua's `a[[0]]`. And burl
    # binds a code note's brackets like any other's, so a Cargo.toml's
    # `[[bin]]` is stored as `[[bin::<id>]]` once a note is titled "bin".
    # So in code a reference loses only its id, brackets kept, and one with
    # no id is left byte for byte (burl-coordinator's ruling (A'), on 1521,
    # from Paul's aim that "the file stays valid in its own format").
    private def self.labels(body : String, code : Bool = false) : String
      refs = WikiLinks.extract(body)
      refs = refs.select(&.bound?) if code
      return body if refs.empty?
      String.build do |io|
        pos = 0
        refs.each do |ref|
          io << body[pos...ref.start] << (code ? without_id(body, ref) : ref.display)
          pos = ref.end_index
        end
        io << body[pos..]
      end
    end

    # Citations as footnotes, as the tail writes them, with the source's
    # title a link to its file (Paul, 1521).
    private def self.cite(body : String, place : Place, sources : Sources) : String
      return body unless body.includes?("![[")
      Citations.to_markdown_footnotes(body) do |line_id|
        sources.line.call(line_id).try do |(text, note_id, title)|
          Citations::Line.new(inert(text), note_link(title, note_id, place, sources))
        end
      end
    end

    # Each standalone embed of a line as `text ([label](<path>))`: the line,
    # then where it is from (Paul, 1521). A line that is gone reads
    # `label (line missing)`, as a citation's footnote does. An embed in
    # code, an escaped one, and one naming no line stay as written.
    private def self.embed(body : String, place : Place, sources : Sources) : String
      return body unless body.includes?("![[")
      refs = WikiLinks.extract(body)
      code = MarkdownCode.ranges(body)
      String.build do |io|
        pos = 0
        refs.each do |ref|
          next unless ref.transclude && (line_id = ref.id)
          next if MarkdownCode.inside?(code, ref.start) || escaped_embed?(body, ref)
          io << body[pos...ref.start]
          if found = sources.line.call(line_id)
            io << inert(found[0]) << " (" << note_link(ref.display, found[1], place, sources) << ')'
          else
            io << escape_label(ref.display) << " (line missing)"
          end
          pos = ref.end_index
        end
        io << body[pos..]
      end
    end

    # Each destination naming one of the note's attachments, pointed at its
    # file beside the note: just its name, encoded as a path.
    private def self.map_attachments(body : String, note : Note, place : Place,
                                     attachments : Hash(Int64, Array(Attachment))) : String
      return body if place.attachments.empty?
      list = attachments[note.id]? || [] of Attachment
      names = place.attachments.to_h { |(a, name)| {a.filename, name} }
      AttachmentDestinations.map(body) do |url|
        AttachmentDestinations.resolve(list, url).try { |a| names[a.filename]?.try { |n| destination(n) } }
      end
    end

    # Each `[[link]]` outside code, as a relative markdown link to its
    # note's file, or its label when that note is not in the export. An
    # embed (`![[...]]`) is left as written until 1521 item 1 is ruled.
    private def self.link(body : String, place : Place, sources : Sources) : String
      refs = WikiLinks.extract(body)
      return body if refs.empty?
      code = MarkdownCode.ranges(body)
      String.build do |io|
        pos = 0
        refs.each do |ref|
          next if ref.transclude || MarkdownCode.inside?(code, ref.start) || escaped_embed?(body, ref)
          io << body[pos...ref.start]
          if id = sources.resolve.call(ref)
            io << note_link(ref.display, id, place, sources)
          else
            io << escape_label(ref.display)
          end
          pos = ref.end_index
        end
        io << body[pos..]
      end
    end

    # A bound reference as written, with its `::<id>` taken out.
    private def self.without_id(body : String, ref : WikiLinks::Ref) : String
      written = body[ref.start...ref.end_index]
      id = ref.id
      id ? written.sub("::#{id}", "") : written
    end

    # A line put in another note's place, embedded or cited, with each embed
    # inside it as its label: depth one, as `HtmlExport` writes an embed's
    # line. Its plain `[[links]]` stay, for `.link` to write as any others.
    # Without this, `![[X::<id>]]` reached the file (burl-support's R2).
    private def self.inert(text : String) : String
      refs = WikiLinks.extract(text).select(&.transclude)
      return text if refs.empty?
      String.build do |io|
        pos = 0
        refs.each do |ref|
          io << text[pos...ref.start] << escape_label(ref.display)
          pos = ref.end_index
        end
        io << text[pos..]
      end
    end

    # `[label](<path>)` from `place`'s file to note `id`'s, or the label
    # alone when that note is not in the export.
    private def self.note_link(label : String, id : Int64, place : Place, sources : Sources) : String
      text = escape_label(label)
      return text unless target = sources.places[id]?
      relative = Path.posix(target.file).relative_to(Path.posix(place.file).parent).to_s
      "[#{text}](<#{destination(relative)}>)"
    end

    private def self.escape_label(label : String) : String
      label.gsub('\\', "\\\\").gsub('[', "\\[").gsub(']', "\\]")
    end
  end
end
