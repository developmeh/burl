require "html"
require "./link_identity"
require "./note"

module Burl
  # A site's own header and footer (Paul, REVIEW 2189 item 2, answering
  # design note 2172): two notes titled Header and Footer, directly under
  # the top note of the export. Their text is written in place of the plain
  # header and footer burl writes, on every page, and they get no page of
  # their own, nor any line in the index or a Contains list.
  #
  # The phone's page (`answerable`) keeps its own path line and a page for
  # every note, as it always has: the app is its frame.
  module HtmlExport
    # The two notes under one top note, either of which may be missing.
    record Furniture, header : Note?, footer : Note?

    # `notes` without the Header and Footer notes under each top note and
    # without anything under them, and those two notes by their top note's
    # id. A top note is one whose parent is not in `notes`, as the index
    # reads it. Titles compare as a link compares them, so "header" counts;
    # when two notes qualify, the lower id wins, as a link's does.
    def self.split_furniture(notes : Array(Note)) : {Array(Note), Hash(Int64, Furniture)}
      ids = notes.map(&.id).to_set
      tops = notes.reject { |note| (parent = note.parent_id) && ids.includes?(parent) }.map(&.id).to_set
      found = {} of Int64 => Hash(String, Note)
      notes.sort_by(&.id).each do |note|
        next unless (parent = note.parent_id) && tops.includes?(parent)
        key = LinkIdentity.resolution_key(note.title)
        next unless key == "header" || key == "footer"
        (found[parent] ||= {} of String => Note)[key] ||= note
      end
      return {notes, {} of Int64 => Furniture} if found.empty?

      dropped = found.each_value.flat_map(&.values).map(&.id).to_set
      loop do
        more = notes.select { |note| !dropped.includes?(note.id) && (parent = note.parent_id) && dropped.includes?(parent) }
        break if more.empty?
        more.each { |note| dropped << note.id }
      end
      kept = notes.reject { |note| dropped.includes?(note.id) }
      {kept, found.transform_values { |pair| Furniture.new(pair["header"]?, pair["footer"]?) }}
    end

    # The Header or Footer note for `note`'s page: its top note's, found by
    # walking up the exported pages. For the index (`note` nil), the only
    # top note's, or none when the export has several.
    private def self.furniture_note(site : Site, note : Note?, footer : Bool) : Note?
      top = note ? top_of(note, site) : (site.roots.size == 1 ? site.roots.first : nil)
      return nil unless top && (pair = site.furniture[top.id]?)
      footer ? pair.footer : pair.header
    end

    private def self.top_of(note : Note, site : Site) : Note
      seen = Set(Int64).new
      current = note
      while (parent_id = current.parent_id) && !seen.includes?(parent_id) && (above = site.page(parent_id))
        seen << parent_id
        current = above.note
      end
      current
    end

    # A Header or Footer note's text as HTML, its links named as a page's
    # are. Its links are written for a page in `notes/`; on the index,
    # one folder up, every relative one is pointed into `notes/`.
    private def self.furniture_html(note : Note, site : Site, nested : Bool) : String
      html = note_link_names(render_body(note, site), site)
      nested ? html : into_notes(html)
    end

    # `html` with every relative `href` and `src` led by `notes/`. A link
    # with a scheme, an absolute path or only a fragment is left alone.
    def self.into_notes(html : String) : String
      html.gsub(/\b(href|src)="([^"]*)"/) do |whole, match|
        value = match[2]
        next whole if value.empty? || value.starts_with?('/') || value.starts_with?('#') || value.matches?(/\A[A-Za-z][A-Za-z0-9+.-]*:/)
        %(#{match[1]}="#{NOTES_DIR}/#{value}")
      end
    end
  end
end
