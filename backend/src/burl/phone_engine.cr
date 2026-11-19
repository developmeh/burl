require "file_utils"
require "burl-md"
require "./database"
require "./notes"
require "./attribution"

module Burl
  # What burl's Android app asks of the engine (plan 1507, SLICE
  # DROID-ENGINE): open the phone's copy of a notebook, publish it as pages
  # the app's WebView shows, and answer a question on one of those pages.
  # The JNI glue in `android/src/libburl.cr` is a thin wrapper over this
  # class, which lives here so it is specced on the desktop like the rest
  # of the engine.
  #
  # Nothing here is a second write path. A page is `Database#export_html`
  # with `answerable` set, so it draws what the desktop's publish draws.
  # An answer is `BurlMd.answer`, the edits burl-ui makes for the same tap,
  # written through `Notes#set_body_lines`, the body writer that keeps the
  # rows, links, hash and attribution together. So an answer typed on the
  # phone drains home like any other write.
  class PhoneEngine
    # Why an answer was not written, in words the app can show.
    class Refused < Exception
    end

    getter db : Database

    # The directory the pages were last published into.
    getter pages_dir : String? = nil

    def initialize(@db : Database)
    end

    # Opens the copy at `path`, recording every write it makes as a
    # person's from burl-ui (`client ui`) on a machine called `host`. The
    # phone has to name itself: Android's hostname is `localhost`, which a
    # phone-written file measured on Paul's S24 recorded on 2026-11-18.
    # Unsigned until the phone holds its own key (SLICE DROID-KEY).
    #
    # The copy is migrated to this engine's format if it is older, as any
    # burl does; a newer one is refused by `Database.open`.
    #
    # `app_dir`, when given, is the app's own data directory, and `HOME`
    # and the XDG directories `Paths` reads are pointed inside it. An
    # Android app has no usable `HOME`: on Paul's S24 the first answer was
    # refused with "Unable to create directory: '/data/.cache'", because
    # `Database#save` takes its locks in `Paths.cache_dir` (2026-11-18).
    def self.open(path : String, host : String, app_dir : String? = nil) : PhoneEngine
      name = host.strip
      raise ArgumentError.new("the phone needs a name for its writes") if name.empty?
      app_dir.try { |dir| home!(dir) }
      ENV[Attribution::HOST_ENV_VAR] = name
      Attribution.process = Attribution.person("ui")
      new(Database.open(path))
    end

    # The environment `Paths` reads, all inside `dir`.
    def self.home!(dir : String) : Nil
      ENV["HOME"] = dir
      {"XDG_CONFIG_HOME" => "config", "XDG_CACHE_HOME" => "cache",
       "XDG_STATE_HOME" => "state", "XDG_DATA_HOME" => "data"}.each do |var, sub|
        full = File.join(dir, sub)
        Dir.mkdir_p(full)
        ENV[var] = full
      end
    end

    # Publishes the whole copy into `directory`, replacing what was there,
    # and returns the path of its index page.
    def publish(directory : String) : String
      FileUtils.rm_rf(directory)
      @db.export_html(directory, answerable: true)
      @pages_dir = directory
      File.join(directory, HtmlExport::INDEX_FILE)
    end

    # Answers option `option` of question `question` (its place among the
    # note's questions, as the card names it) on note `note_id`, then
    # writes that note's page again. Returns the page's path. A stale
    # question, a missing note or question, or an open field (answered with
    # text, not a tap) is refused with `Refused`, and nothing is written.
    #
    # `want` is the state the tap asks for: true to choose the option,
    # false to take it back. When the option already has it, nothing is
    # written. So a tap delivered twice cannot undo itself, as a bare
    # toggle would: `BurlMd.answer` toggles a `{multi}` option (burl-support2's
    # break pass, 2026-11-19). A `{single}` choice is never taken back by a
    # tap, here as in burl-ui: `BurlMd.answer` makes no edit for a tap on
    # the chosen option, and another option is how the choice changes.
    def answer(note_id : Int64, question : Int32, option : Int32, want : Bool = true) : String
      notes = Notes.new(@db.db)
      note = notes.find(note_id) || raise Refused.new("note #{note_id} is not in this copy")
      body = note.body
      found = BurlMd.questions(body)[question]? || raise Refused.new("that question is no longer on this note")
      raise Refused.new("this question is closed") if found.state.stale?
      item = found.items[option]? || raise Refused.new("that option is no longer on this question")
      return page(note_id) if item.checked? == want
      edits = begin
        BurlMd.answer(body, found, option)
      rescue ex : BurlMd::Error
        raise Refused.new(ex.message || "that option cannot be chosen with a tap")
      end
      unless edits.empty?
        blocks = notes.blocks.of(note_id)
        lines = blocks.map { |b| {b.stable_id.as(String?), b.text} }
        edits.each do |edit|
          raise Refused.new("the note changed under the answer") unless lines[edit.line]?.try(&.[1]) == edit.before
          lines[edit.line] = {lines[edit.line][0], edit.after}
        end
        notes.set_body_lines(note_id, lines)
        # Saved at once (`Database#save` checkpoints the WAL into the
        # file): Android can kill the app at any moment after a tap, and
        # a copy taken off the phone must already hold the answer.
        @db.save
      end
      page(note_id)
    end

    # The page for `note_id`, written again into the published tree.
    def page(note_id : Int64) : String
      directory = @pages_dir || raise Refused.new("nothing is published yet")
      @db.republish_html_page(directory, note_id)
      notes = Notes.new(@db.db)
      note = notes.find(note_id) || raise Refused.new("note #{note_id} is not in this copy")
      File.join(directory, HtmlExport::NOTES_DIR, HtmlExport.filename_for(note))
    end

    # Closes the copy. Calling it twice is harmless: the app closes on
    # every pause, and a pause can follow a close.
    def close : Nil
      return if @closed
      @closed = true
      @db.close
    end

    @closed = false

    def closed? : Bool
      @closed
    end
  end
end
