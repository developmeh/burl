require "burl-recipe"

module Burl
  module Recipe
    # Which notes of the notebook a run has changed, moved or deleted, for
    # the limit on a recipe that finds across it (note 3044).
    module FoundLimit
      # These take the notes under theirs with them.
      SUBTREE = {"delete.note", "note.archive", "note.move"}

      # Adds to `into` the notes `run` has changed so far.
      def self.changed(notes : Notes, run : Run, into : Set(Int64)) : Nil
        run.records.flat_map(&.leaves).each do |leaf|
          next unless leaf.outcome.written?
          leaf.dones.each do |done|
            done.wrote.each_key { |id| into << id }
            next if leaf.changes.empty?
            into << done.note
            next unless SUBTREE.includes?(leaf.step.signature.name)
            into.concat(notes.subtree(done.note, Int32::MAX).map(&.id))
          end
        end
      end
    end
  end
end
