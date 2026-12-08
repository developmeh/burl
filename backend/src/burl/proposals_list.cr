require "./drains"
require "./conflicts_closed"

module Burl
  module Proposals
    # How many closed proposals the pane keeps listed for the record
    # (burl-coordinator, 2026-12-07). Nothing is deleted: older ones only
    # drop off the list.
    CLOSED_LISTED = 10

    # One row of the proposal pane's list (plan 280, MR-PANE, note 1068;
    # REVIEW 1045 and REVIEW 2332). `state` is `open` or `accepted` for a
    # row of its own, and `superseded` for an earlier arrival listed under
    # the row that replaced it (`under`). `waiting` counts what waits;
    # `closed_at` is when an accepted proposal closed, and `replaced_at`
    # when a superseded arrival was replaced.
    record Entry, import_id : String, copy_id : String?, state : String, arrived_at : String,
      waiting : Int32, closed_at : String? = nil, replaced_at : String? = nil, under : String? = nil

    # The pane's list, in order of arrival: each open proposal, and the
    # `CLOSED_LISTED` closed most recently, each followed by the earlier
    # arrivals of its copy that it replaced, oldest first.
    def self.list(db : Database) : Array(Entry)
      heads = Drains.open_arrivals(db.db).map do |(id, copy_id, at)|
        Entry.new(id, copy_id, "open", at, Conflicts.waiting_for(db.db, id))
      end
      heads.concat(recently_closed(db))
      heads.sort_by!(&.arrived_at)
      replaced = closed(db).group_by { |c| head_of(db, c.replaced_by) }
      heads.flat_map do |head|
        under = (replaced[head.import_id]? || [] of Closed).sort_by(&.arrived_at).map do |c|
          Entry.new(c.import_id, c.copy_id, "superseded", c.arrived_at, 0,
            replaced_at: c.replaced_at, under: head.import_id)
        end
        [head] + under
      end
    end

    # One clean change an arrival applied, as the preview names it
    # (REVIEW 1045, the untrusted frame's item 4): `created`, `modified`,
    # `moved` or `deleted`, and the note's title.
    record Applied, kind : String, title : String

    # What arrival `import_id` applied when it arrived, from the tree just
    # before it to the tree it left; nil once either tree is no longer
    # kept (burl-coordinator, 2026-12-07: the pane then says so).
    def self.applied(db : Database, import_id : String) : Array(Applied)?
      row = Drains.all(db.db).find { |d| d.import_id == import_id } || return nil
      merged = row.merged_root || return nil
      store = db.merkle
      return nil unless store.object(row.pre_import_root) && store.object(merged)
      Merkle::Diff.between_roots(store, row.pre_import_root, store, merged).compact_map do |change|
        note = change.other || change.base || next
        kind = case change.kind
               in .added?    then "created"
               in .removed?  then "deleted"
               in .modified? then change.moved? ? "moved" : "modified"
               end
        Applied.new(kind, note.title)
      end
    rescue Merkle::Error
      nil
    end

    # The `CLOSED_LISTED` proposals closed most recently: each closed with
    # its last answer, or on arrival when nothing waited. Read from the
    # newest arrivals, a few more than are kept, so one answered late still
    # finds its place.
    private def self.recently_closed(db : Database) : Array(Entry)
      Drains.accepted(db.db, CLOSED_LISTED * 5).map do |(id, copy_id, at, finished)|
        closed = Conflicts.last_answered_at(db.db, id) || finished || at
        Entry.new(id, copy_id, "accepted", at, 0, closed_at: closed)
      end.sort_by!(&.closed_at.not_nil!).last(CLOSED_LISTED)
    end

    # The arrival at the end of a chain of replacements starting at
    # `import_id`: the one row the earlier arrivals are listed under.
    private def self.head_of(db : Database, import_id : String) : String
      seen = Set(String).new
      at = import_id
      while seen.add?(at) && (next_id = Drains.superseded_by(db.db, at))
        at = next_id
      end
      at
    end
  end
end
