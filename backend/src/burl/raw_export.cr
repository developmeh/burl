require "uri"
require "./attachment"
require "./attachment_destinations"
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
  # A note's text is otherwise exactly its own: no heading is added, and a
  # todo.txt or code note is written byte for byte. What an embed becomes,
  # whether a citation links its source, and what a `[[link]]` in a
  # non-markdown note becomes are not ruled yet (1521, items 1-3), so
  # embeds and citations go through `cite` unchanged from today and other
  # formats' links stay as written.
  #
  # Pure over values, as `HtmlExport` is: the caller passes the notes, each
  # note's attachments, a link resolver and the attachments' bytes.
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
      raise ArgumentError.new("refused to write #{path.inspect}: it is outside the export") unless full.starts_with?("#{root}/")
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
    def self.write(notes : Array(Note), directory : String,
                   attachments : Hash(Int64, Array(Attachment)),
                   resolve : WikiLinks::Ref -> Int64?,
                   cite : String -> String,
                   & : Attachment -> Bytes) : Nil
      places = places(notes, attachments)
      root = File.expand_path(directory)
      notes.each do |note|
        place = places[note.id]
        path = inside!(root, File.join(directory, place.file))
        Dir.mkdir_p(File.dirname(path))
        File.write(path, body_for(note, place, places, attachments, resolve, cite))
        place.attachments.each do |(attachment, name)|
          File.write(inside!(root, File.join(File.dirname(path), name)), yield attachment)
        end
      end
    end

    private def self.body_for(note : Note, place : Place, places : Hash(Int64, Place),
                              attachments : Hash(Int64, Array(Attachment)),
                              resolve : WikiLinks::Ref -> Int64?, cite : String -> String) : String
      return note.body unless note.format == "markdown"
      body = cite.call(note.body)
      body = map_attachments(body, note, place, attachments)
      link(body, place, places, resolve)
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
    private def self.link(body : String, place : Place, places : Hash(Int64, Place),
                          resolve : WikiLinks::Ref -> Int64?) : String
      refs = WikiLinks.extract(body)
      return body if refs.empty?
      code = MarkdownCode.ranges(body)
      from = Path.posix(place.file).parent
      String.build do |io|
        pos = 0
        refs.each do |ref|
          next if ref.transclude || MarkdownCode.inside?(code, ref.start) || escaped_embed?(body, ref)
          io << body[pos...ref.start]
          label = ref.display.gsub('\\', "\\\\").gsub('[', "\\[").gsub(']', "\\]")
          if (id = resolve.call(ref)) && (target = places[id]?)
            relative = Path.posix(target.file).relative_to(from).to_s
            io << '[' << label << "](<" << destination(relative) << ">)"
          else
            io << label
          end
          pos = ref.end_index
        end
        io << body[pos..]
      end
    end
  end
end
