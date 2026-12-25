require "burl-recipe"

module Burl
  module Recipe
    # Which notes of the notebook a run has changed, moved or deleted, for
    # the limit on a recipe that finds across it (note 3044).
    module FoundLimit
      # These take the notes under theirs with them.
      SUBTREE = {"delete.note", "note.archive", "note.move"}

      # Every note under the ids given as one JSON array, in one query.
      UNDER = <<-SQL
        WITH RECURSIVE under(id) AS (
            SELECT id FROM notes WHERE parent_id IN (SELECT value FROM json_each(?))
            UNION
            SELECT n.id FROM notes n JOIN under u ON n.parent_id = u.id
        )
        SELECT id FROM under
        SQL

      # Adds to `into` the notes `run` has changed so far. `session` is the
      # run's own write, so what it has written is what is counted.
      def self.changed(session : DB::Database | DB::Connection, run : Run, into : Set(Int64)) : Nil
        roots = [] of Int64
        run.records.flat_map(&.leaves).each do |leaf|
          next unless leaf.outcome.written?
          leaf.dones.each do |done|
            done.wrote.each_key { |id| into << id }
            next if leaf.changes.empty?
            into << done.note
            roots << done.note if SUBTREE.includes?(leaf.step.signature.name)
          end
        end
        return if roots.empty?
        session.query_each(UNDER, roots.to_json) { |row| into << row.read(Int64) }
      end
    end
  end
end
