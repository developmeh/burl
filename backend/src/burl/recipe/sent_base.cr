module Burl
  module Recipe
    # Which notes a sent run needs the hash of (security-coordinator,
    # 2026-12-23): each note it changes or removes text of that stood there
    # when the run started. A run that only adds or makes needs none.
    module SentBase
      # The verbs whose tools change text without a base: a new title or
      # file name rewritten into the links naming it, and an Archive, which
      # closes its open questions.
      NO_BASE = Set{"note.retitle", "attachment.rename", "attachment.move", "note.archive"}

      # The notes `records` changed text of, or deleted.
      def self.needed(records : Array(Run::Record)) : Set(Int64)
        needed = Set(Int64).new
        records.flat_map(&.leaves).each do |leaf|
          next unless leaf.outcome.written?
          verb = leaf.step.signature.name
          next if NO_BASE.includes?(verb)
          if verb == "delete.note"
            leaf.dones.each { |done| needed << done.note }
            next
          end
          leaf.changes.each { |change| needed << change.note_id if takes?(change) }
        end
        needed
      end

      # Whether a change removes or rewrites a line that says something.
      def self.takes?(change : BurlRecipe::Change) : Bool
        return false unless change.field == "body"
        if runs = change.runs
          return runs.any? { |run| !kept?(run.went, run.came) }
        end
        !kept?(change.went, change.came)
      end

      # Whether each line of `went` that says something is in `came`, in
      # order.
      private def self.kept?(went : Array(String), came : Array(String)) : Bool
        at = 0
        went.all? do |line|
          next true if line.blank?
          found = came.index(line, at)
          at = found + 1 if found
          !found.nil?
        end
      end
    end
  end
end
