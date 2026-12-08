require "./import"
require "./senders"
require "./conflicts"

module Burl
  # A trusted sender's policy, settling contested items on arrival (plan
  # 280, SLICE MR-TRUST, note 1067; ADR-0054's policy table). Sender wins
  # takes the copy's side, home wins keeps home's and records the item as
  # declined, and primary machine takes the copy's side only when the
  # sender is the primary; any other sender's items wait, as guarded ones
  # do. It decides every kind of contested item, an edit to an archived
  # note and a file both sides changed among them (burl-coordinator,
  # 2026-12-08). It never decides a clean item, and never goes by time.
  module Import
    # Answers each item drain `import_id` left waiting, in the order the
    # drain queued them, as the sender's policy says. Each answer is the
    # one a person gives (`Conflicts.resolve!`), so it keeps its Undo and
    # names the policy in `decided_by`. True when it answered any.
    private def self.decide_by_policy!(db : Database, import_id : String, token : String) : Bool
      policy, theirs = Senders.side_for(db.db, token) || return false
      resolution = theirs ? Conflicts::Resolution::Theirs : Conflicts::Resolution::Mine
      # An item that was already waiting on the copy's earlier arrival,
      # and that the copy did not change again, stays waiting (REVIEW 2367).
      before = Conflicts.waiting_unchanged(db.db, import_id, Drains.superseded_of(db.db, import_id))
      rows = Conflicts.pending(db).select { |row| row.import_id == import_id && !before.includes?(row.id) }.sort_by!(&.id)
      rows.each { |row| Conflicts.resolve!(db, row.id, resolution, policy: policy) }
      !rows.empty?
    end
  end
end
