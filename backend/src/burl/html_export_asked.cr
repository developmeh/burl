require "digest/sha256"
require "json"
require "./html_export"
require "./version"

module Burl
  # What a page is drawn from, beside its own note: every question it asks
  # the site. A publish into the folder of the last one asks them again, and
  # draws the page only if an answer or the note differs (`Kept#stands?`).
  module HtmlExport
    # The files that draw a page. They read no clock, environment or file.
    DRAWING_FILES = %w[html_export.cr html_export_asked.cr html_export_furniture.cr
      html_export_names.cr html_export_page.cr html_export_questions.cr html_export_todo.cr
      attachment_destinations.cr bad_dates.cr citations.cr export_name.cr joiners.cr
      link_identity.cr markdown_code.cr note.cr wiki_links.cr]

    # Which build drew a page. The app's engine is built with its own nix
    # output path, which differs whenever anything it is made from does; the
    # digest of the drawing sources covers a build made without one.
    # The second expression stays on one line: muta-cr puts one name in its place.
    RENDERER = Digest::SHA256.hexdigest(
      {{ env("BURL_BUILD_STAMP") || "" }} + VERSION +
      {{ (DRAWING_FILES + %w[html_export_kept.cr html_export_write.cr]).map { |name| read_file("#{__DIR__}/#{name.id}") }.join("") }})

    # The build and the choices of this export that every page shows.
    private def self.renderer(site : Site) : String
      {RENDERER, site.answerable, site.base, site.stylesheet}.to_json
    end

    private def self.own_digest(note : Note) : String
      Digest::SHA256.hexdigest({note.id, note.parent_id, note.stable_id, note.format, note.title, note.body}.to_json)
    end

    # One note's page written into `directory`, or left as it stands there.
    private def self.put_note(kept : Kept?, directory : String, page : Page, site : Site) : Nil
      path = File.join(NOTES_DIR, page.filename)
      return put_page(nil, directory, path, note_html(page, site)) unless kept
      own = own_digest(page.note)
      return if kept.stands?(path, own) { |questions| site.answers(questions) }
      html, questions = site.drawing { note_html(page, site) }
      kept.page(path, html, own, questions, site.answers(questions))
    end

    private class Site
      @asking : Set(Array(String))? = nil
      @holds = {} of Char => Bool

      # What the block draws, and the questions it asked on the way.
      def drawing(& : -> String) : {String, Array(Array(String))}
        asked = @asking = Set(Array(String)).new
        html = yield
        {html, asked.to_a}
      ensure
        @asking = nil
      end

      private def ask(*question : String) : Nil
        @asking.try(&.<<(question.to_a))
      end

      # One digest of the answers to `questions`, as they are now.
      def answers(questions : Array(Array(String))) : String
        Digest::SHA256.hexdigest(questions.map { |question| answer(question) }.to_json)
      end

      private def answer(question : Array(String)) : String
        kind, about = question[0], question[1]
        case kind
        when "r" then describe(@by_stable_id[about]?)
        when "t" then describe(@by_title[about]?)
        when "p" then describe(about.to_i64)
        when "c" then children_of(about.to_i64).map { |note| describe(note.id) }.to_json
        when "l" then @lines[about]?.try { |line| {line.text, line.format, line.note_id}.to_json } || "null"
        when "a" then attachment_href(about.to_i64, question[2]).to_json
        when "h" then page_href?(about).to_s
        when "x" then holds?(about.to_i.chr).to_s
        when "f" then files?(about.to_i64).to_s
        else          raise ArgumentError.new("no such question: #{kind}")
        end
      end

      # A page as another one shows it.
      private def describe(id : Int64?) : String
        return "null" unless id && (page = @pages[id]?)
        {page.note.id, page.note.parent_id, page.note.title, page.filename}.to_json
      end
    end
  end
end
