require "burl-backend/burl"
require "./settings"

module Burl
  module UI
    # The choices behind "Convert to task..." on an Updates row (plan 369
    # slice 5, REVIEW 1587 C-1 to C-3), raylib-free so
    # `updates_convert_spec.cr` reads them without a window.
    module UpdatesConvert
      # The words the strip says after a conversion (frame C4).
      def self.line(question : String, note_stable_id : String, line_stable_id : String, today : Time) : String
        title = question.gsub(/\s+/, " ").strip
        "#{today.to_s("%Y-%m-%d")} Answer: #{title} #{Burl::NoteLink.for(note_stable_id, line_stable_id)}"
      end

      # The picker's rows: todo.txt notes only, most recently edited first,
      # narrowed by what has been typed (C3).
      def self.todo_notes(notes : Burl::Notes, query : String) : Array(Burl::Note)
        needle = query.strip.downcase
        rows = notes.all.select { |n| n.format == Burl::Tasks::FORMAT && (needle.empty? || n.title.downcase.includes?(needle)) }
        rows.sort_by! { |n| {n.updated_at, n.id} }
        rows.reverse!
      end

      # C-1: the note last converted into, by stable id, per notebook on
      # this machine (settings.json, not the file: ADR-0040 section 1).
      def self.remember(settings : Settings, notebook : String, note_stable_id : String) : Nil
        settings.updates_converts[notebook] = note_stable_id
      end

      def self.remembered(settings : Settings, notebook : String) : String?
        settings.updates_converts[notebook]?
      end
    end
  end
end
