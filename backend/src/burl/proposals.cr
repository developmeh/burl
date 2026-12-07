require "./drains"
require "./conflicts"

module Burl
  # A drain held as a proposal (ADR-0054; plan 280, SLICE MR-HOLD, note
  # 1065 Revision 1). Clean items land when a copy arrives; contested ones
  # wait as `merge_conflicts` rows of that drain, and the proposal is open
  # while any of them waits. Every read plans against home as it stands,
  # because a row's mine is read live (`Conflicts.pending`).
  #
  # No SQL of its own: the state is `Drains`', the rows are `Conflicts`'.
  # Every sender is guarded until MR-TRUST, so nothing here reads
  # `senders` or trust records.
  module Proposals
    # One open proposal: the drain, the copy it came from (nil for a
    # discovered source), how many of its rows wait, and the other open
    # proposals waiting on one of the same lines.
    record Proposal, import_id : String, copy_id : String?, waiting : Int32, overlaps : Array(String)

    # The open proposals, oldest first.
    def self.open(db : Database) : Array(Proposal)
      Drains.open(db.db).map do |(id, copy_id)|
        Proposal.new(id, copy_id, Conflicts.waiting_for(db.db, id), Conflicts.overlapping(db.db, id))
      end
    end

    # Takes the copy's side of row `id`. The last answer closes its
    # proposal and drops its two pins (`Conflicts.resolve!`).
    def self.accept!(db : Database, id : Int64) : Nil
      Conflicts.resolve!(db, id, Conflicts::Resolution::Theirs)
    end

    # Keeps home's side of row `id`. The answer is recorded, so a re-plan
    # never asks it again.
    def self.decline!(db : Database, id : Int64) : Nil
      Conflicts.resolve!(db, id, Conflicts::Resolution::Mine)
    end
  end
end
