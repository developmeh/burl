require "cmark"
require "html"
require "uri"
require "./markdown_code"
require "./link_identity"
require "./note"
require "./wiki_links"
require "./citations"
require "./attachment"
require "./attachment_destinations"
require "./export_name"
require "./joiners"
require "./html_export_questions"
require "./html_export_todo"
require "./html_export_page"
require "./html_export_names"
require "./html_export_furniture"
require "./html_export_kept"

module Burl
  # "Export HTML...": a whole `.burl` (or one subtree of it) written out
  # as a small static site -- an `index.html` naming the tree, plus one
  # `notes/<id>-<title>.html` per note, with every `[[wikilink]]` that
  # resolves turned into a real `<a href>` between those files.
  #
  # This is D8 (ticket #6). It is deliberately the *second* half of that
  # ticket's title, and the paragraph below says why the first half is
  # not here.
  #
  # ## PDF is an explicit non-goal, not an omission
  #
  # `docs/design/0001-ui-overview.md` asks for "formatted PDF/HTML
  # export". Only HTML is implemented, and that is a decision rather
  # than a stopping point:
  #
  #   * Writing PDF from scratch in Crystal is not "emit a different
  #     string". A PDF is a laid-out document: it needs font embedding
  #     (subsetting a TTF, writing the font program and its width
  #     tables), a line breaker that knows real glyph metrics, and a
  #     pagination pass that decides where a page ends -- a layout
  #     engine, in other words, and burl already has exactly one of
  #     those (`app_structured_view.cr`) whose whole reason for existing
  #     is that it draws to a screen with raylib's metrics.
  #   * The usual escape -- shell out to `wkhtmltopdf`, `weasyprint` or
  #     a headless browser -- would put a runtime dependency on the far
  #     side of a `Process.run`, which is the one shape of dependency
  #     this project has never taken. Every native thing burl links
  #     (raylib, raygui, sqlite, cmark-gfm, even the font) is a nix
  #     store path with a real derivation behind it, present in the
  #     closure or absent at build time; an external *executable* is
  #     neither, and "export silently does nothing on a machine without
  #     weasyprint installed" is a worse feature than no export.
  #   * The HTML this writes prints. A browser's own "Print to PDF" is
  #     the same engine those tools wrap, already installed, and already
  #     the thing the user would have used.
  #
  # If PDF is ever really wanted, it wants its own ticket and its own
  # ADR, and the honest starting point is a Crystal PDF-writing shard
  # plus this exporter's HTML as the input -- not a print method bolted
  # onto this module.
  #
  # ## Where cmark lives, and why `backend/` grew a second consumer
  #
  # This is the one real design decision in the ticket. `cr-cmark-gfm`
  # was already in the tree, wrapped as `Burl::UI::Markdown`
  # (`ui/src/burl_ui/markdown.cr`) -- and `backend/` must not depend on
  # `ui/` (ADR-0012: `ui/` links `backend/` as a library, never the
  # reverse). Three ways out were considered:
  #
  #   1. **Move `Burl::UI::Markdown` into `backend/`** and have the UI
  #      require it from there. Rejected: that module is not a markdown
  #      library, it is an *AST inspection surface for a pixel
  #      renderer* -- `heading_level`, `bullet_list?`, `code_language`,
  #      a hand-walked `text` that exists because the C renderer's own
  #      plaintext output hard-wraps at a column. Every one of those is
  #      a question `app_markdown.cr` asks while laying out a
  #      line of glyphs, and none of them is a question this file has.
  #      Moving it would relocate a renderer's helper into the data
  #      layer to reach a library the data layer can simply depend on.
  #   2. **Render in the UI and pass HTML down**, or take a
  #      `Proc(String, String)` callback. Rejected for the same reason
  #      `Database#export_markdown` does not take one: what a note looks
  #      like when it is exported is a property of the document, not of
  #      the window that happens to be open, and a callback would make
  #      the export untestable in the shard that owns it -- every
  #      backend spec would be exercising a stub renderer, which is
  #      exactly the part worth proving.
  #   3. **Depend on `cmark` from `backend/` too.** Chosen. The shared
  #      thing is the *shard*, not a burl module: both consumers are
  #      thin wrappers over the same pinned C library, and they use it
  #      in genuinely different ways (walk the tree vs. hand it a string
  #      and take the HTML back). A `Burl::Markdown` module that both
  #      required would be a shim adding a name to a dependency they
  #      both already declare. `shards` flattens the duplicate into one
  #      `lib/cmark` for `ui/` anyway (`ui/shard.lock` already lists
  #      it), so this costs nothing at build time; it costs
  #      `backend/flake-module.nix` the same two-line archive vendoring
  #      `ui/flake-module.nix` already documents.
  #
  # ## No `Cmark::Node` ever crosses this module's boundary
  #
  # `Cmark.gfm_to_html` is one call: `String` in, `String` out. That is
  # not just convenience. `Cmark::Node`s are thin wrappers over C
  # pointers owned by the document node, which frees the entire tree
  # when it becomes collectable -- and HANDOFF.md records a real
  # segfault from exactly that, in `#markdown_lines` (app_markdown.cr), where a
  # walk kept using nodes after the local holding the document had
  # stopped being read. There is no walk here and no node to keep
  # alive, so the whole class of bug is structurally absent rather than
  # avoided by care.
  #
  # ## Wikilinks are rewritten in the *source*, before cmark sees it
  #
  # A `[[Target]]` has to become `<a href="notes/7-Target.html">` when
  # it resolves and stay literal text when it does not -- that is the
  # reason D8 waited for D7 (ticket #1). Two ways to do it:
  #
  #   * Walk the parsed AST and replace text nodes with link nodes.
  #     This is the version that would need the node-lifetime care above
  #     and would have to reimplement cmark's own inline splitting to
  #     find `[[` inside a text node it does not control.
  #   * Rewrite `[[Target|label]]` into ordinary markdown
  #     (`[label](<notes/7-Target.html>)`) in the body text, then parse
  #     once. Chosen: the substitution is `WikiLinks`' own character
  #     offsets, cmark does the linking, and a dangling `[[Target]]`
  #     needs no handling at all -- CommonMark leaves an unmatched
  #     shortcut reference as literal text, which is precisely the
  #     "stays plain text" requirement (verified in
  #     `backend/spec/html_export_spec.cr`, not assumed).
  #
  # A `[[link]]` inside code used to be rewritten here too, and came out
  # in the `<code>` as `[label](<...>)` -- or, dangling, as a literal
  # with its id gone. This comment called that a deliberate wart. #583
  # replaced it: Paul, 2026-09-26, "a [[link]] inside code IS a link",
  # written in the HTML as a link to the bound page. A link that starts
  # inside code is therefore written *after* cmark, as an anchor, and
  # `#markdown_with_links` says how. `WikiLinks` itself still does not
  # know where code is, and does not need to: `MarkdownCode` does.
  #
  # ## Resolution is *within the export*, not against the database
  #
  # `Notes#resolve_title` answers "which note in this `.burl` is called
  # that". This module deliberately asks a narrower question: "which
  # note *in this export* is called that", with the same rule -- and
  # "the same rule" is meant literally: `LinkIdentity.resolution_key`
  # decides what two titles being the same means here exactly as it
  # does there, with lowest id winning, so the oldest note is the
  # stable winner. For a whole-tree export the two answers are
  # identical. For a subtree export they are not, and the narrower one
  # is the correct one: a link to a note that was not exported has no
  # file to point at, and an `<a href>` to a page that does not exist
  # is worse than plain text -- it is a promise the export cannot keep.
  # Same output, then, for "no such note" and "not part of this
  # export", which is also what a reader of the exported page would say
  # about both.
  #
  # *Which* narrower question gets asked is `Site#resolve`'s business,
  # and it follows the app: a link carrying a stable id is looked up by
  # that id, an unbound one by its title. Ticket #57 is what happens
  # when it does not -- resolving a bound link by its text half exported
  # every link written before its target was renamed as literal text,
  # onto pages people had already shared, with nothing anywhere saying
  # so.
  #
  # ## Self-contained means self-contained per *file*
  #
  # Every page carries the whole stylesheet in its own `<style>` block
  # rather than linking a shared `style.css`. That is not an oversight
  # about duplication: a single note page mailed to someone, or opened
  # on its own out of the middle of the directory, has to look right,
  # and a `<link rel=stylesheet>` is an external asset by any definition
  # this project has used (the same instinct behind the ZIP tail's
  # README, the inline schema, and the font-as-store-path). The
  # stylesheet is ~1 KB; a note body is usually larger.
  #
  # Raw HTML typed into a note body is *not* passed through: cmark's
  # default is safe mode, so `<script>` in a note becomes a
  # `<!-- raw HTML omitted -->` comment. Left at the default
  # deliberately -- the export is a document meant to be opened in a
  # browser, sometimes by someone other than its author, and
  # `CMARK_OPT_UNSAFE` would make a note body a script-injection vector
  # into whatever machine opens it.
  module HtmlExport
    # Where the per-note pages go, relative to the export directory --
    # mirroring `Database#export_markdown`'s `notes/` prefix (which it
    # inherits from the ZIP tail's entry names), so the two exports of
    # the same database have the same shape.
    NOTES_DIR = "notes"

    INDEX_FILE = "index.html"

    # Characters a note title may legally contain that a filename may
    # not -- POSIX's one (`/`) plus the set Windows reserves, since an
    # export is a directory a user is expected to move around, zip up
    # and open somewhere else.
    #
    # `..` needs no special case *because* of this list: every filename
    # starts with the note's own id, so no component can ever be `.` or
    # `..` however the title is spelled, and a title of `../../etc`
    # collapses to the ordinary filename `7-..-..-etc.html`. It is a real
    # title, not a hypothetical one. `RawExport` (File > Export) names its
    # files from titles with no id in front, so it cleans names with this
    # same list and gives a title of `.` or `..` the name `untitled`.
    RESERVED_FILENAME_CHARS = {'/', '\\', ':', '*', '?', '"', '<', '>', '|'}

    # Long enough for any title someone would recognise, short enough
    # that `<id>-<title>.html` clears every filesystem's per-component
    # limit (255 bytes on ext4/APFS/NTFS) even for a title of
    # four-byte characters.
    MAX_TITLE_CHARS = 60

    # The line an embed (`![[Title::<line id>]]`) names, as the export
    # substitutes it for the reference (plan note 188, slice 2): its text
    # and the format of the note it is a line of, which decides whether
    # that text is markdown or has to be kept from reading as markdown.
    # `note_id` is the note the line is in, which a citation's footnote
    # links to (slice 6), and an embed quoted inside code links to (#583,
    # `#code_link`); nil where a caller did not say.
    record EmbeddedLine, text : String, format : String, note_id : Int64? = nil

    # One exported note and the file it went to, and the base URL every
    # href is written against: nil for relative paths (the default), or
    # the site's root -- ending in `/` -- for absolute ones, chosen at
    # export time (#583, Paul, 2026-09-26). Absolute rewrites EVERY
    # inter-page href the export writes, not only a body's links: a
    # published site that was half relative would break wherever it was
    # not served from its own root.
    private record Page, note : Note, filename : String, base : String? = nil do
      # The page's own `<a href>`, from a sibling page in `notes/`.
      # Percent-encoded, so a note called `Q & A #2` is still a working
      # link -- `URI.encode_path` escapes everything outside the
      # unreserved set except `/`, and a filename has had its `/`s
      # removed by the time it gets here.
      def href : String
        base ? index_href : URI.encode_path(filename)
      end

      # ...and from `index.html`, one directory up.
      def index_href : String
        "#{base}#{NOTES_DIR}/#{URI.encode_path(filename)}"
      end
    end

    # The export, resolved: which notes are in it, what file each went
    # to, which title and which stable id resolve to which of them, and
    # the tree the index draws. Built once from the note list and read by
    # every page -- a page needs to answer "does `[[Storage engine]]`
    # name something in here" for every link in its body, and that has to
    # be a hash lookup rather than a scan of the note list per link.
    private class Site
      getter pages : Hash(Int64, Page)

      getter base : String?

      # Each exported note's attachments and the name its file has in the
      # note's `<id>-files/` folder (`HtmlExport.files_dir_for`).
      getter files = {} of Int64 => Array({Attachment, String})

      # Whether question cards say which note, question and option they
      # draw, for the phone's engine to answer from a tap (plan 1507,
      # DROID-ENGINE; `HtmlExport.question_card`). Off for every desktop
      # publish, which therefore writes exactly the pages it always has.
      property answerable : Bool = false

      # The site's name, which leads every page's path line, and the file
      # name of the site's own stylesheet in the export's top folder, or nil
      # when it has none (`HtmlExport.write`'s `stylesheet`).
      property title : String = ""
      property stylesheet : String? = nil

      @page_hrefs : Set(String)? = nil

      # The Header and Footer notes under each top note, which have no page
      # here (`HtmlExport.split_furniture`).
      property furniture = {} of Int64 => Furniture

      def initialize(notes : Array(Note), @lines : Hash(String, EmbeddedLine) = {} of String => EmbeddedLine,
                     @base : String? = nil,
                     @attachments : Hash(Int64, Array(Attachment)) = {} of Int64 => Array(Attachment),
                     @keep_files : Set(Int64) = Set(Int64).new)
        @pages = {} of Int64 => Page
        @file_names = {} of Int64 => Hash(String, String)
        @by_title = {} of String => Int64
        @by_stable_id = {} of String => Int64
        @children = {} of Int64 => Array(Note)
        @roots = [] of Note

        notes.each do |note|
          @pages[note.id] = Page.new(note, HtmlExport.filename_for(note), @base)
          # No tie-break here, unlike titles below: `notes.stable_id` is
          # UNIQUE in the schema, so two notes in one export cannot
          # share one and there is no "oldest wins" question to answer.
          @by_stable_id[note.stable_id] = note.id
        end

        notes.each do |note|
          # `LinkIdentity.resolution_key`, never `String#downcase`
          # (ticket #278). Crystal's `#downcase` is a Unicode fold and
          # resolution's is SQLite NOCASE's ASCII-only one, so a
          # `#downcase` key here was a *second* normalization: it
          # agreed on every ASCII title and disagreed on the accented
          # ones, collapsing `École` and `école` into one link target
          # the app resolves as two, so `[[École]]` anchored at
          # whichever of the pair had the lower id and `[[école]]`
          # anchored at `École` when nothing was called `école` at all
          # -- an `<a href>` to a page the app itself calls dangling.
          # ADR-0030's "specify them as one function, not two agreeing
          # ones" governs this call exactly as it governs derivation.
          key = LinkIdentity.resolution_key(note.title)
          # Lowest id wins, the same tie-break `Notes#resolve_title`
          # makes, and for the same reason: titles are not unique, and a
          # rule that depended on the order rows came back in would move
          # a link from one page to another between two exports of an
          # unchanged database.
          existing = @by_title[key]?
          @by_title[key] = note.id if existing.nil? || note.id < existing
        end

        notes.each do |note|
          parent = note.parent_id
          # A note whose parent was not exported is a root *of this
          # export* -- which is exactly what the top of a subtree
          # export is, and the reason this is a membership test rather
          # than a `parent_id.nil?` test.
          if parent && @pages.has_key?(parent)
            (@children[parent] ||= [] of Note) << note
          else
            @roots << note
          end
        end

        @roots.sort_by! { |note| {note.sort_key, note.id} }
        @children.each_value { |list| list.sort_by! { |note| {note.sort_key, note.id} } }
        name_files
      end

      # Gives every attachment of an exported note a file name. Names are
      # cleaned as page names are, and two that clean to one name are told
      # apart by `-2`, `-3` before the extension, so no file overwrites
      # another.
      #
      # A note with no page here -- outside a subtree export, the source of a
      # line one of its pages embeds (plan 285, item 9) -- gets only the
      # files those embedded lines name, so the picture shows and nothing
      # else of a note nobody chose to export is written.
      # A site's Header and Footer notes (`@keep_files`) have no page but
      # keep all their files, since every page draws them.
      private def name_files : Nil
        named_by_lines = files_named_by_lines
        @attachments.each do |note_id, list|
          unless @pages.has_key?(note_id) || @keep_files.includes?(note_id)
            wanted = named_by_lines[note_id]? || next
            list = list.select { |attachment| wanted.includes?(attachment.filename) }
          end
          taken = Set(String).new
          names = {} of String => String
          entries = list.map do |attachment|
            name = HtmlExport.unique_file_name(HtmlExport.clean_file_name(attachment.filename), taken)
            taken << HtmlExport.name_key(name)
            names[attachment.filename] = name
            {attachment, name}
          end
          next if entries.empty?
          @files[note_id] = entries
          @file_names[note_id] = names
        end
      end

      # The attachment names each page-less source note's embedded lines
      # point at, by the same resolution a page uses.
      private def files_named_by_lines : Hash(Int64, Set(String))
        found = {} of Int64 => Set(String)
        @lines.each_value do |line|
          next unless source = line.note_id
          next if @pages.has_key?(source)
          next unless list = @attachments[source]?
          AttachmentDestinations.map(line.text) do |url|
            if attachment = AttachmentDestinations.resolve(list, url)
              (found[source] ||= Set(String).new) << attachment.filename
            end
            nil
          end
        end
        found
      end

      # Where a destination in note `note_id`'s body points once exported:
      # its attachment's file, or nil when it names none, which leaves the
      # destination as written. It resolves by `AttachmentDestinations`,
      # burl-ui's own rule, so the page shows the attachment the app draws
      # for the same text.
      def attachment_href(note_id : Int64, url : String) : String?
        return nil unless list = @attachments[note_id]?
        return nil unless attachment = AttachmentDestinations.resolve(list, url)
        return nil unless name = @file_names[note_id]?.try(&.[attachment.filename]?)
        relative = "#{HtmlExport.files_dir_for(note_id)}/#{URI.encode_path(name)}"
        base ? "#{base}#{NOTES_DIR}/#{relative}" : relative
      end

      def roots : Array(Note)
        @roots
      end

      def children_of(id : Int64) : Array(Note)
        @children[id]? || [] of Note
      end

      # The page a `[[link]]` names, or nil when this export has no page
      # for it.
      #
      # **A bound link resolves by id and only by id**, which is the
      # rule `Notes#resolve_ref` makes and is made here for the same
      # reason: the id is authoritative and the text is presentation
      # (ADR-0016), so a link written before its target was renamed
      # still names that target. Reading the text half instead -- which
      # this did until ticket #57 -- silently exported such a link as
      # literal text, and falling *back* to the text half when the id
      # misses would be worse still: in a subtree export it would anchor
      # at whatever other note happens to carry the stale title.
      #
      # The scope restriction is not a separate check in either branch,
      # it is the tables: both indexes are built from the exported notes
      # alone, so an id naming a note outside this export misses exactly
      # as a title outside it does, and the caller writes plain text.
      def resolve(ref : WikiLinks::Ref) : Page?
        id = if stable_id = ref.id
               @by_stable_id[stable_id]?
             else
               @by_title[LinkIdentity.resolution_key(ref.target)]?
             end
        return nil unless id
        @pages[id]?
      end

      def page(id : Int64) : Page?
        @pages[id]?
      end

      # Whether `href`, as a page of this export writes it, is a link to
      # another of its pages (`HtmlExport.note_link_names`).
      def page_href?(href : String) : Bool
        hrefs = @page_hrefs ||= @pages.each_value.flat_map { |page| [page.href, page.index_href] }.to_set
        hrefs.includes?(href)
      end

      # The site's stylesheet as a page links it: from `index.html`, or
      # with `nested` from a page in `notes/`.
      def stylesheet_href(nested : Bool) : String?
        return nil unless name = stylesheet
        "#{base || (nested ? "../" : "")}#{URI.encode_path(name)}"
      end

      # The line an embed names, or nil when it is not one or its line is
      # gone. **Not scoped to the export**, unlike `#resolve`: a subtree
      # export substitutes a line from a note outside the subtree too,
      # because the host reads with that line in it in burl and the page
      # is the host as it reads (the coordinator's ruling, 2026-09-26).
      # What is scoped is the link *to* the source, which the line's
      # text never carries.
      def line(ref : WikiLinks::Ref) : EmbeddedLine?
        return nil unless ref.transclude && (line_id = ref.id)
        @lines[line_id]?
      end

      # Whether any text that can join a page's markdown besides its body
      # holds `char`, for the code-link sentinels
      # (`HtmlExport.code_link_marks`): a line an embed brings in, and a
      # note's title, which a citation's footnote writes (`#footnotes`).
      def holds?(char : Char) : Bool
        @lines.each_value.any?(&.text.includes?(char)) ||
          @pages.each_value.any?(&.note.title.includes?(char)) # rule:codelinktitles
      end
    end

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
      site.pages.each_value do |page|
        next if only && page.note.id != only
        put_page(kept, directory, File.join(NOTES_DIR, page.filename), note_html(page, site))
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

    # The name a site's stylesheet takes in the export's top folder: its
    # own file name, cleaned as an attachment's is. A name the export
    # itself uses is refused rather than written over.
    def self.stylesheet_name(path : String) : String
      name = clean_file_name(File.basename(path))
      if name_key(name).in?(name_key(INDEX_FILE), name_key(NOTES_DIR))
        raise ArgumentError.new("a stylesheet cannot be called #{name}: the export writes that name itself")
      end
      name
    end

    # The folder a note's attachments go to, beside its page in `notes/`.
    # It starts with the note's id, as the page's name does, so no
    # attachment name or title can make it `.` or `..`.
    def self.files_dir_for(note_id : Int64) : String
      "#{note_id}-files"
    end

    # An attachment's name made safe as a file name, by `filename_for`'s
    # rules: reserved and control characters become `-`, and trailing dots
    # and spaces go. A name left empty becomes `attachment`. A name over
    # `MAX_FILE_NAME_BYTES` keeps its extension and loses the end of its
    # stem, cut on a character boundary: ext4, APFS and NTFS refuse a
    # component over 255 bytes, and one such name aborted the whole export
    # (burl-support's X2, a 300-character name).
    def self.clean_file_name(name : String) : String
      name = name.scrub
      cleaned = String.build do |io|
        Joiners.tidy(name).each_char do |char|
          io << (RESERVED_FILENAME_CHARS.includes?(char) || (char.control? && !Joiners.joiner?(char)) ? '-' : char)
        end
      end
      cleaned = cap_bytes(cleaned.rstrip(" .")).rstrip(" .")
      cleaned.empty? || cleaned == "." || cleaned == ".." ? "attachment" : cleaned
    end

    # Short enough that `unique_file_name`'s `-N` still fits under the 255
    # bytes a file name component may have.
    MAX_FILE_NAME_BYTES = 200

    # `name` cut to `MAX_FILE_NAME_BYTES`, keeping an extension of up to 16
    # bytes and cutting the stem on a character boundary.
    private def self.cap_bytes(name : String) : String
      return name if name.bytesize <= MAX_FILE_NAME_BYTES
      extension = File.extname(name)
      extension = "" if extension.bytesize > 16
      stem = name[0, name.size - extension.size]
      room = MAX_FILE_NAME_BYTES - extension.bytesize
      kept = String.build do |io|
        used = 0
        stem.each_char do |char|
          break if used + char.bytesize > room
          io << char
          used += char.bytesize
        end
      end
      "#{kept}#{extension}"
    end

    # A file name as the file systems burl's exports land on compare it:
    # lowercased, because macOS and Windows ignore case, and in Unicode NFC,
    # because APFS also ignores normalisation, so "Café" typed and "Café"
    # pasted with a combining accent would be one file (burl-support's E2).
    def self.name_key(name : String) : String
      name.unicode_normalize(:nfc).downcase
    end

    # `name`, or `name-2`, `name-3`... before its extension, whichever is
    # not in `taken`, a set of `name_key`s, and never a side file's name
    # (`ExportName.final`).
    def self.unique_file_name(name : String, taken : Set(String)) : String
      name = ExportName.final(name)
      extension = File.extname(name)
      stem = extension.empty? ? name : name[0, name.size - extension.size]
      ExportName.unique(stem, extension, taken)
    end

    # `<id>-<title>.html`, with everything a filesystem would object to
    # replaced by `-`. Public to the module (not `private`) because
    # `Site` builds it and specs assert on it: the filename *is* the
    # link target, so it is part of what this module promises rather
    # than an implementation detail.
    def self.filename_for(note : Note) : String
      cleaned = String.build do |io|
        Joiners.tidy(note.title).each_char do |char|
          io << (RESERVED_FILENAME_CHARS.includes?(char) || (char.control? && !Joiners.joiner?(char)) ? '-' : char)
        end
      end
      # Trailing dots and spaces are legal on POSIX and silently
      # stripped by Windows, which would turn "A note ." and "A note"
      # into one file on one platform and two on another.
      cleaned = cleaned[0, MAX_TITLE_CHARS].rstrip(" .")
      cleaned.empty? ? "#{note.id}.html" : "#{note.id}-#{cleaned}.html"
    end

    private def self.index_html(site : Site, title : String) : String
      body = String.build do |io|
        page_header(io, site, site.base || "", nil)
        io << "<main class=\"burl-main\">\n"
        io << "<h1 class=\"burl-index-title\">" << HTML.escape(title) << "</h1>\n"
        io << "<p class=\"burl-meta\">" << site.pages.size
        io << (site.pages.size == 1 ? " note" : " notes") << "</p>\n"
        if site.roots.empty?
          io << "<p class=\"burl-empty\">This export contains no notes.</p>\n"
        else
          write_tree(io, site, site.roots)
        end
        io << "</main>\n"
        page_footer(io, site, nil)
      end
      document(title, body, site.stylesheet_href(nested: false), "index", scripts: false)
    end

    # The page's header: the path line, led by the site's name as a link to
    # the index. burl writes a plain one, which a site restyles or hides,
    # or replaces with a Header note (Paul, design note 2172, REVIEW 2189). The
    # phone's page keeps "index" as the first link, as it always has.
    #
    # A site with a Header note gets that note's text here instead
    # (`HtmlExport::Furniture`); `note` is the page's note, nil on the index.
    private def self.page_header(io : IO, site : Site, home : String, note : Note?, & : IO ->) : Nil
      if header = furniture_note(site, note, footer: false)
        io << "<header class=\"burl-header\">\n" << furniture_html(header, site, !note.nil?) << "</header>\n"
        return
      end
      io << "<header class=\"burl-header\">\n"
      io << "<nav class=\"burl-nav\" aria-label=\"Path\"><a class=\"burl-nav-home\" href=\"" << home << INDEX_FILE << "\">"
      io << (site.answerable ? "index" : HTML.escape(site.title)) << "</a>"
      yield io
      io << "</nav>\n</header>\n"
    end

    private def self.page_header(io : IO, site : Site, home : String, note : Note?) : Nil
      page_header(io, site, home, note) { }
    end

    # The page's footer: one quiet line, left off the phone's page, where
    # the screen is small and the app is the frame. A site with a Footer
    # note gets that note's text instead.
    private def self.page_footer(io : IO, site : Site, note : Note?) : Nil
      return if site.answerable
      if footer = furniture_note(site, note, footer: true)
        io << "<footer class=\"burl-footer\">\n" << furniture_html(footer, site, !note.nil?) << "</footer>\n"
        return
      end
      io << "<footer class=\"burl-footer\"><p>Published with burl</p></footer>\n"
    end

    private def self.write_tree(io : IO, site : Site, notes : Array(Note)) : Nil
      io << "<ul class=\"burl-tree\">\n"
      notes.each do |note|
        io << "<li><a class=\"burl-link burl-link--note\" href=\"" << site.page(note.id).not_nil!.index_href << "\">"
        io << HTML.escape(note.title) << "</a>"
        children = site.children_of(note.id)
        unless children.empty?
          io << '\n'
          write_tree(io, site, children)
        end
        io << "</li>\n"
      end
      io << "</ul>\n"
    end

    # The pages above `note`, root first, as far as the export goes: the top
    # of a subtree has a `parent_id` whose page is not here, and the walk
    # stops there. A parent cycle (a notebook should not hold one) ends at
    # the first repeat rather than looping.
    private def self.ancestor_pages(note : Note, site : Site) : Array(Page)
      found = [] of Page
      seen = Set(Int64).new
      seen << note.id
      current = note.parent_id
      while current && !seen.includes?(current) && (above = site.page(current))
        seen << current
        found << above
        current = above.note.parent_id
      end
      found.reverse!
    end

    private def self.note_html(page : Page, site : Site) : String
      note = page.note
      body = String.build do |io|
        page_header(io, site, site.base || "../", note) do
          # The parent is a link only when it was exported too -- the top
          # of a subtree has a `parent_id` pointing at a page that is not
          # here.
          #
          # The phone's page (`answerable`) names every ancestor instead, root
          # first, each a link (DROID-TREENAV, plan 1507, Paul 2026-11-22; the
          # coordinator scoped it to the phone, so the desktop's export and
          # its goldens do not move).
          if site.answerable
            ancestor_pages(note, site).each do |ancestor|
              io << " / <a class=\"burl-link burl-link--note\" href=\"" << ancestor.href << "\">" << HTML.escape(ancestor.note.title) << "</a>"
            end
          elsif (parent_id = note.parent_id) && (parent = site.page(parent_id))
            io << " / <a class=\"burl-link burl-link--note\" href=\"" << parent.href << "\">"
            io << HTML.escape(parent.note.title) << "</a>"
          end
        end
        io << "<main class=\"burl-main\">\n"
        io << "<article class=\"burl-note\" data-note-id=\"" << HTML.escape(note.stable_id)
        io << "\" data-format=\"" << HTML.escape(note.format) << "\">\n"
        # A body that opens with its own `# heading` is the page's heading;
        # the title above it would say the same thing twice (note 2064,
        # gap 2).
        unless opens_with_heading?(note)
          io << "<h1 class=\"burl-note-title\">" << HTML.escape(note.title) << "</h1>\n"
        end
        io << "<div class=\"burl-note-body\">\n" << note_link_names(render_body(note, site), site) << "</div>\n</article>\n"

        children = site.children_of(note.id)
        unless children.empty?
          io << "<nav class=\"burl-children\" aria-label=\"Contains\"><h2>Contains</h2>\n<ul>\n"
          children.each do |child|
            io << "<li><a class=\"burl-link burl-link--note\" href=\"" << site.page(child.id).not_nil!.href << "\">"
            io << HTML.escape(child.title) << "</a></li>\n"
          end
          io << "</ul>\n</nav>\n"
        end
        io << "</main>\n"
        page_footer(io, site, note)
      end
      document(note.title, body, site.stylesheet_href(nested: true), "note", scripts: false)
    end

    # A note body as HTML, according to its `format`.
    #
    # Only `"markdown"` goes through cmark. Every other format in
    # `Burl::Note::FORMATS` becomes a `<pre>` of its own source, which is
    # exactly what they are: todo.txt is a line grammar whose alignment
    # carries meaning, and a richtext note's styling lives beside the
    # body in `notes.rich_spans`, not in it. Written as an `else` and
    # not as an arm per format, so a format added to that list is
    # exported as source without this method being touched -- the
    # conservative default, and the reason ticket #170 did not need to
    # list this file. Dropping that
    # styling on export is a stated, accepted v1 gap (HANDOFF.md) that
    # `#export_markdown` already takes; it is not this ticket's to
    # close, and rendering the spans would mean parsing a UI-owned JSON
    # format down here.
    #
    # Wikilinks are resolved in every format, because `WikiLinks` reads
    # bodies without caring what format they are -- a `[[link]]` in a
    # plain note is a link everywhere else in the app, so it is one
    # here.
    # `html`'s `data-sourcepos` lines, which name lines of the markdown
    # cmark was given, mapped back to the note's own lines through
    # `origin` (0-based, from `.question_cards`). Columns are left as cmark
    # wrote them; the phone reads only the lines.
    private def self.remap_sourcepos(html : String, origin : Array(Int32)) : String
      html.gsub(/data-sourcepos="(\d+):(\d+)-(\d+):(\d+)"/) do |_, m|
        from = origin[m[1].to_i - 1]?.try(&.+(1)) || m[1].to_i
        to = origin[m[3].to_i - 1]?.try(&.+(1)) || m[3].to_i
        %(data-sourcepos="#{from}:#{m[2]}-#{to}:#{m[4]}")
      end
    end

    private def self.render_body(note : Note, site : Site) : String
      if note.format == "markdown"
        # Footnotes only for a body that cites (slice 6), so every other
        # page renders exactly as it did: a `[^x]` a person typed stays text.
        citations = Citations.of(note.body)
        options = citations.empty? ? Cmark::Option::None : Cmark::Option::Footnotes
        # The phone's page names each block's source line (`data-sourcepos`),
        # so a remark finds its line and a line shows its remarks (slice
        # REMARKS; Paul, REVIEW 1908 items 5 and 6). The question cards'
        # sentinels take more lines than they replace, so the lines are
        # mapped back through them (html_export_sourcepos_spec).
        options |= Cmark::Option::Sourcepos if site.answerable
        anchors = [] of String
        body = map_attachments(note.body, note.id, site)
        body, cards, marks, origin = question_cards(body, note.id, site)
        links = code_link_marks(body, site)
        html = Cmark.gfm_to_html(markdown_with_links(body, site, anchors, links, citations), options)
        html = remap_sourcepos(html, origin) if origin && site.answerable
        html = put_question_cards(html, cards, marks) if marks
        html = put_code_links(html, anchors, links)
        task_names(heading_ids(html))
      elsif note.format == "todotxt"
        todo_html(note.body, site)
      else
        "<pre class=\"burl-source\">#{escaped_with_links(note.body, site)}</pre>\n"
      end
    end

    # `markdown` with each destination that names an attachment of note
    # `note_id` pointed at that attachment's exported file. A destination
    # that names none stays as written, so a missing attachment is a broken
    # image in the page, as it is in burl-ui.
    #
    # It runs on markdown, before wiki links become page links and before
    # embedded lines are inserted, so only destinations an author wrote are
    # resolved: a page href is never taken for an attachment of the same
    # name, and an embedded line is mapped against the note it is a line
    # of, by `#embedded_markdown` (burl-support's X1 and X3).
    private def self.map_attachments(markdown : String, note_id : Int64, site : Site) : String
      return markdown unless site.files.has_key?(note_id)
      AttachmentDestinations.map(markdown) { |url| site.attachment_href(note_id, url) }
    end

    # `[[Target|label]]` -> `[label](<notes-relative href>)` for links
    # this export can honour; untouched for the ones it cannot.
    #
    # The angle-bracket destination form (`(<...>)`) rather than a bare
    # one: the href is percent-encoded, so it has no spaces or
    # parentheses left in it, but the angle form is what makes that a
    # property of the *syntax* rather than of the encoder staying
    # correct forever.
    #
    # A citation (plan note 188, slice 6) is `[^cite-n]` where it sits, and its
    # definition joins the foot: see `#footnotes`.
    #
    # **A link inside code is the exception to both** (#583; Paul,
    # 2026-09-26: "a [[link]] inside code IS a link", and in the HTML "a
    # link to the bound page"). Rewritten here it would not be one --
    # cmark prints `[label](<href>)` verbatim in a `<code>`, and a `[^n]`
    # too. So a link that starts inside code (`MarkdownCode`) leaves a
    # sentinel in the markdown, and `#render_body` puts the anchor in its
    # place after cmark: the link as typed, id hidden (`#code_link`),
    # which is what the reading view draws in code too. Asked first, so a
    # citation-shaped embed quoted in code is a link, not a footnote. The
    # sentinel is two private-use characters around a number, which cmark
    # prints inside code untouched and nobody types.
    private def self.markdown_with_links(body : String, site : Site, anchors : Array(String),
                                         links : CodeLinkMarks,
                                         citations : Hash(String, WikiLinks::Ref) = {} of String => WikiLinks::Ref) : String
      numbers = citations.keys.each_with_index.to_h { |id, i| {id, i + 1} }
      code = MarkdownCode.ranges(body)
      text = substitute(body, site) do |ref, page|
        if MarkdownCode.inside?(code, ref.start)
          anchors << code_link(ref, page, site, body)
          "#{links.open}#{anchors.size - 1}#{links.close}"
        elsif Citations.citation?(body, ref) && (number = numbers[ref.id]?)
          "[^#{Citations.label(number)}]"
        elsif line = site.line(ref)
          embedded_markdown(line, site)
        else
          markdown_link(ref, page, body)
        end
      end
      citations.empty? ? text : text + footnotes(site, citations)
    end

    # Which references are citations, and their numbers, are `Burl::Citations`'
    # (`citations.cr`): the Markdown export and the ZIP tail number them the
    # same way.

    # The foot: one GFM footnote definition per citation, in number order,
    # holding the line as `#embedded_markdown` writes it in place and a link
    # to the note it is in -- or the title as written, when that note is not
    # in this export. A missing line is its label, saying so, as the greyed
    # card does. On one line each: a definition's body ends at the blank
    # line, and a line of a note is one line.
    private def self.footnotes(site : Site, citations : Hash(String, WikiLinks::Ref)) : String
      String.build do |io|
        io << "\n"
        citations.each_with_index do |(id, ref), i|
          io << "\n[^" << Citations.label(i + 1) << "]: "
          if line = site.line(ref)
            source = line.note_id.try { |note_id| site.page(note_id) }
            io << embedded_markdown(line, site) << " -- "
            io << (source ? "[#{escape_markdown(source.note.title)}](<#{source.href}>)" : escape_markdown(ref.target))
          else
            io << escape_markdown(ref.display) << " (line missing)"
          end
          io << "\n"
        end
      end
    end

    # The code-link sentinels: two private-use code points around an
    # anchor's number, picked per note from those its text and the lines an
    # embed can bring in do not hold (plan 285 backlog). They were fixed at
    # U+E000/U+E001, and text shaped like one (U+E000-U+F8FF is where icon
    # fonts keep their glyphs, so pasted text can hold either) raised for a
    # number past the anchors, or became a link it never was for a number
    # of a real one. This is the question cards' remedy (burl-support's Q1),
    # taken from the top of the range down where theirs is taken from the
    # bottom up, so the two do not meet.
    record CodeLinkMarks, open : Char, close : Char do
      def pattern : Regex
        Regex.new("#{Regex.escape(open.to_s)}(\\d+)#{Regex.escape(close.to_s)}")
      end
    end

    def self.code_link_marks(text : String, site : Site) : CodeLinkMarks
      free = (0xE002..0xF8FF).reverse_each.map(&.chr).reject { |c| text.includes?(c) || site.holds?(c) }.first(2).to_a
      raise ArgumentError.new("no two private-use code points are free in this note") if free.size < 2
      CodeLinkMarks.new(free[0], free[1]) # rule:codelinkfree
    end

    # `html` with each code-link sentinel replaced by its anchor. A number
    # with no anchor is left as written.
    def self.put_code_links(html : String, anchors : Array(String), links : CodeLinkMarks) : String
      return html if anchors.empty?
      html.gsub(links.pattern) { |whole, match| anchors[match[1].to_i]? || whole } # rule:codelinkguard
    end

    # One `[[link]]` inside code, as HTML: an anchor around the link as
    # typed minus its id when it resolves, the escaped literal when it
    # does not. An embed (`![[Title::<line id>]]`) links to the page of
    # the note its line is in -- inside code it is a reference, never an
    # expanded line (the coordinator's mechanics on #583, 2026-09-26).
    private def self.code_link(ref : WikiLinks::Ref, page : Page?, site : Site, body : String) : String
      page ||= site.line(ref).try(&.note_id).try { |id| site.page(id) }
      text = HTML.escape(ref.literal(body))
      page ? "<a href=\"#{page.href}\">#{text}</a>" : text
    end

    # Every line id an embed in `notes` names: what `.write`'s caller
    # looks up to build `lines`.
    def self.embedded_line_ids(notes : Array(Note)) : Set(String)
      ids = Set(String).new
      notes.each do |note|
        WikiLinks.extract(note.body).each do |ref|
          if ref.transclude && (line_id = ref.id)
            ids << line_id
          end
        end
      end
      ids
    end

    # An embed's line, in place of the reference (plan note 188, slice
    # 2), at **depth one**: an embed inside that line is written as its
    # literal, as the reading view draws it, and never expanded -- a line
    # embedding itself would otherwise never finish. Its plain links are
    # links, as they are anywhere else in the export.
    #
    # A line of a markdown note is markdown and goes in as written, so a
    # `## heading` line is a heading and a `- [ ] task` a task, as the
    # card keeps the line's look. Any other format's line is text, and
    # only its brackets are escaped, the same three characters a label
    # gets.
    private def self.embedded_markdown(line : EmbeddedLine, site : Site) : String
      return escape_markdown(line.text) unless line.format == "markdown"
      # A picture in the line is the source note's attachment, as the app
      # draws it in the embed's card, so it maps against that note.
      text = (source = line.note_id) ? map_attachments(line.text, source, site) : line.text
      substitute(text, site) do |ref, page|
        ref.transclude ? ref.literal(text) : markdown_link(ref, page, text)
      end
    end

    # One `[[link]]` as markdown: a link when `page` is, the literal
    # otherwise.
    private def self.markdown_link(ref : WikiLinks::Ref, page : Page?, body : String) : String
      if page
        "[#{escape_markdown(ref.display)}](<#{page.href}>)"
      else
        # `#literal`, not the raw slice: a link this export cannot
        # honour is left as plain text, and a `[[Text::id]]` bound by
        # ticket #43 would otherwise put a 32-hex id on an exported
        # page. The id is machinery and is never displayed. An embed
        # whose line is gone lands here too, and reads as it was typed.
        ref.literal(body)
      end
    end

    # The same walk for a body that is going into a `<pre>`: everything
    # HTML-escaped, resolved links turned into real anchors, and an
    # embed's line in place as its source text -- a `<pre>` shows
    # source, so any format's line goes in as written, at depth one as
    # `#embedded_markdown` explains.
    private def self.escaped_with_links(body : String, site : Site) : String
      substitute(body, site, escape: true) do |ref, page|
        if line = site.line(ref)
          substitute(line.text, site, escape: true) do |inner, inner_page|
            inner.transclude ? HTML.escape(inner.literal(line.text)) : escaped_link(inner, inner_page, line.text)
          end
        else
          escaped_link(ref, page, body)
        end
      end
    end

    private def self.escaped_link(ref : WikiLinks::Ref, page : Page?, body : String) : String
      if page
        "<a href=\"#{page.href}\">#{HTML.escape(ref.display)}</a>"
      else
        # See `#markdown_link` on why this is `#literal`.
        HTML.escape(ref.literal(body))
      end
    end

    # Walks `body`'s links once, handing each to the block along with
    # the page it resolves to (or nil), and stitching the untouched text
    # between them back in.
    #
    # `WikiLinks::Ref` offsets are *character* offsets and `String#[]`
    # with an `Int` range is character-indexed too, so these line up
    # without a `chars` array -- which matters, because this runs over
    # every note in the export.
    private def self.substitute(body : String, site : Site, escape : Bool = false, &block : WikiLinks::Ref, Page? -> String) : String
      refs = WikiLinks.extract(body)
      return escape ? HTML.escape(body) : body if refs.empty?

      String.build do |io|
        pos = 0
        refs.each do |ref|
          between = body[pos...ref.start]
          io << (escape ? HTML.escape(between) : between)
          io << block.call(ref, site.resolve(ref))
          pos = ref.end_index
        end
        tail = body[pos..]
        io << (escape ? HTML.escape(tail) : tail)
      end
    end

    # Enough backslash-escaping to keep a link label from ending the
    # label early. Only the three characters that could: `[`, `]` and
    # the escape itself. Anything else markdown-ish in a label
    # (`[[Target|*emph*]]`) is left to render as markdown, which is the
    # behaviour someone who typed it was asking for.
    private def self.escape_markdown(text : String) : String
      text.gsub('\\', "\\\\").gsub('[', "\\[").gsub(']', "\\]")
    end
  end
end
