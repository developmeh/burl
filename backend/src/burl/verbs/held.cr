require "./line_runs"

module Burl
  module Verbs
    # A list call worked out on a read-only handle and not written yet
    # (note 2897 unit 4). `waiting` is what each step since the last landing
    # gave as its undo, filled once the lines are written.
    class Held
      alias Book = {Int64, Array(Blocks::Block), Array(LineRuns::Line)}

      def initialize(@books : Array(Book), @waiting : Array(Hash(String, JSON::Any)))
      end

      # Writes what the list made, in one write, merged with what somebody
      # wrote since it was read: their text stays. A note that is gone or
      # archived by now is left alone. Undo takes back what this changed.
      def land(notes : Notes) : Nil
        notes.atomically do
          befores = @books.compact_map { |id, base, lines| merge(notes, id, base, lines) }
          next if befores.empty? || @waiting.empty?
          @waiting.last.merge!(LineRuns.record(notes, befores[0][0], befores).undo.as_h)
        end
      end

      private def merge(notes : Notes, id : Int64, base : Array(Blocks::Block),
                        lines : Array(LineRuns::Line)) : {Int64, Array(LineRuns::Line)}?
        note = notes.find(id)
        return nil if note.nil? || note.deleted? || note.archived?
        before = LineRuns.read(notes, id)
        here = before.compact_map(&.[0]).to_set
        read = base.map(&.stable_id).to_set
        # A line somebody deleted stays deleted, though the merge alone would
        # bring back one the list left as it was.
        lines = lines.reject { |(own, _)| own && read.includes?(own) && !here.includes?(own) }
        notes.merge_body_lines(id, lines, base, Blocks::Side::Theirs)
        {id, before}
      end
    end
  end
end
