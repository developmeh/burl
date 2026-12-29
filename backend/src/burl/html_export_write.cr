require "./html_export"

module Burl
  module HtmlExport
    # Writes `notes` to `directory` as an index plus one page each.
    #
    # Takes an `Array(Note)` rather than a `DB::Database` -- unlike
    # `SqlExport`, whose subject genuinely *is* a database. What gets
    # exported (everything, or one subtree) is `Database#export_html`'s
    # question to answer with `Notes`, and keeping it out of here is
    # what lets the whole exporter be specced over plain values, links
    # and all, with no SQLite in the way.
    #
    # `lines` is the same bargain for embeds: the lines the notes' embeds
    # name, keyed by line id, looked up by the caller (`.embedded_line_ids`
    # says which) so a line stays a plain value here too.
    def self.write(notes : Array(Note), directory : String, title : String,
                   lines : Hash(String, EmbeddedLine) = {} of String => EmbeddedLine,
                   base_url : String? = nil, stylesheet : String? = nil) : Nil
      write(notes, directory, title, lines, base_url, {} of Int64 => Array(Attachment), stylesheet: stylesheet) { }
    end

    # The same, with each note's attachments written beside the pages, in
    # `notes/<id>-files/`, and every `src` or `href` in a markdown body
    # that names one pointed at its file (BUG EXPORTIMG, plan 285).
    # `attachments` holds the ones to write, keyed by note id; the block
    # writes one attachment's bytes to the file it is handed, which keeps
    # reading the database with the caller, as `lines` does, and lets a
    # large file go through a chunk at a time rather than whole (plan 285
    # backlog).
    #
    # Two options the phone's engine uses (plan 1507, DROID-ENGINE), both
    # off for the desktop's publish. `answerable` marks the question cards
    # with the note, question and option they draw (`Site#answerable`).
    # `only` writes that one note's page and its attachments into an
    # existing tree and nothing else, which is how the phone redraws a page
    # after an answer without writing the whole notebook again. The site is
    # still built from every note, so the page's links resolve as before.
    #
    # `stylesheet` is a CSS file of the site's own: it is copied into
    # `directory` under its own name, and every page links it after burl's
    # stylesheet, so its rules win (design note 2172). Restyling the site
    # later is replacing that one file.
    #
    # `kept` writes into a tree written before (`Kept`), the phone's too.
    def self.write(notes : Array(Note), directory : String, title : String,
                   lines : Hash(String, EmbeddedLine), base_url : String?,
                   attachments : Hash(Int64, Array(Attachment)),
                   answerable : Bool = false, only : Int64? = nil,
                   stylesheet : String? = nil, kept : Kept? = nil,
                   & : Attachment, IO ->) : Nil
      # A page is UTF-8 throughout, whatever bytes the notes hold.
      notes = notes.map(&.scrubbed)
      lines = lines.transform_values { |line| EmbeddedLine.new(line.text.scrub, line.format, line.note_id) }
      title = title.scrub
      notes, furniture = answerable ? {notes, {} of Int64 => Furniture} : split_furniture(notes)
      furniture_ids = furniture.each_value.flat_map { |pair| [pair.header, pair.footer].compact.map(&.id) }.to_set
      site = Site.new(notes, lines, base_url.try { |url| url.ends_with?('/') ? url : "#{url}/" }, attachments, furniture_ids)
      site.furniture = furniture
      site.answerable = answerable
      site.title = title
      site.stylesheet = stylesheet.try { |path| stylesheet_name(path) }
      Dir.mkdir_p(File.join(directory, NOTES_DIR))
      if (path = stylesheet) && (name = site.stylesheet) && !only
        File.copy(path, File.join(directory, name))
      end
      put_page(kept, directory, INDEX_FILE, index_html(site, title)) unless only
      kept.try(&.drawn_by(renderer(site)))
      site.pages.each_value do |page|
        put_note(kept, directory, page, site) unless only && page.note.id != only
      end
      site.files.each do |note_id, entries|
        next if only && note_id != only
        folder = File.join(directory, NOTES_DIR, files_dir_for(note_id))
        Dir.mkdir_p(folder)
        entries.each do |(attachment, name)|
          path = File.join(NOTES_DIR, files_dir_for(note_id), name)
          put_file(kept, directory, path, attachment) { |file| yield attachment, file }
        end
      end
      only ? kept.try(&.finish_note) : kept.try(&.finish_tree)
    end
  end
end
