require "./drains"
require "./conflicts"
require "./conflicts_closed"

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

    # How many changes wait here that came from the computer that names the
    # trees `named` (its `/roots`). A send asks before anything goes (plan
    # 411): that computer would merge from the tree that was pulled, where
    # a line that clashed here reads as changed on this side only, so this
    # side's text would replace its own with no question there.
    #
    # An arrival counts when its tree is named, and also when a later one
    # that counts was merged from its tree. Those are two pulls from one
    # computer, and it may since have dropped the first tree and kept the
    # second, which holds the same line.
    #
    # Reads no `state`: `burl-backend send` opens a notebook an older burl
    # wrote as it is.
    def self.waiting_from(db : Database, named : Enumerable(String)) : Int32
      from = named.to_set
      Drains.all(db.db, newest_first: true).sum(0) do |row|
        next 0 unless from.includes?(row.theirs_root)
        from << row.fork_root # rule:sendwaitschain
        Conflicts.waiting_for(db.db, row.import_id)
      end
    end

    # What a send says when `waiting` changes hold it, or nil for none.
    def self.send_waits(waiting : Int32) : String?
      case waiting
      when 0 then nil
      when 1 then "1 change from that computer waits for you in Proposals. Answer it, then send again. Nothing was sent."
      else        "#{waiting} changes from that computer wait for you in Proposals. Answer them, then send again. Nothing was sent."
      end
    end

    # One closed proposal: an arrival a newer arrival from the same copy
    # replaced (Paul, REVIEW 2332 Q1). `replaced_at` is when the newer one
    # started. It is read only: `Conflicts.closed` has what it still had
    # waiting, and `Conflicts.decided` what was answered on it.
    record Closed, import_id : String, copy_id : String?, arrived_at : String,
      replaced_by : String, replaced_at : String

    # The closed proposals, oldest first.
    def self.closed(db : Database) : Array(Closed)
      Drains.superseded(db.db).map { |row| Closed.new(*row) }
    end

    # Takes the copy's side of row `id`. The last answer closes its
    # proposal and drops its two pins (`Conflicts.resolve!`).
    def self.accept!(db : Database, id : Int64) : Nil
      Conflicts.resolve!(db, id, Conflicts::Resolution::Theirs)
    end

    # Takes back the answer to row `id` (MR-UNDO, note 1066; Paul, REVIEW
    # 2339 Q1): that item goes back and waits again, and nothing else moves.
    # Raises `Conflicts::UndoNotAllowed` with the sentence to show.
    def self.undo!(db : Database, id : Int64) : Nil
      Conflicts.undo!(db, id)
    end

    ARRIVAL_LATER = "Another copy arrived after this one. Undo is not allowed."
    ARRIVAL_GONE  = "This arrival's history is no longer kept. Undo is not allowed."

    # Undoing a whole arrival is off: the next sync read what it took back as
    # deleted, and deleted it on the other computer.
    UNDO_ARRIVAL_ON = false
    ARRIVAL_OFF     = "Undo is turned off: a sync afterward could delete text on your other computer."

    # Takes back a whole arrival, its clean changes and its answers (Paul,
    # REVIEW 2339 Q2): home goes back to just before it, as reverting an
    # arrival does, and the proposal leaves the list. The copy's next
    # arrival asks again. Not allowed once any other drain has run after
    # it, whose clean changes the revert would take back without saying
    # so (burl-coordinator, 2026-12-07).
    def self.undo_arrival!(db : Database, import_id : String) : Nil
      raise Conflicts::UndoNotAllowed.new(ARRIVAL_OFF) unless UNDO_ARRIVAL_ON # rule:arrivalundooff
      state = Drains.state_of(db.db, import_id)
      unless state == "open" || state == "accepted"
        raise Conflicts::Error.new("no open or accepted proposal #{import_id}")
      end
      raise Conflicts::UndoNotAllowed.new(ARRIVAL_LATER) if Drains.later_than?(db.db, import_id)
      pre = Drains.pre_import_of(db.db, import_id).not_nil!
      raise Conflicts::UndoNotAllowed.new(ARRIVAL_GONE) unless db.merkle.object(pre)
      name = "undo-arrival:#{import_id}"
      db.merkle.pin!(name, pre)
      begin
        Checkout.revert!(db, name)
      ensure
        db.merkle.unpin!(name)
      end
    end

    # Keeps home's side of row `id`. The answer is recorded, so a re-plan
    # never asks it again.
    def self.decline!(db : Database, id : Int64) : Nil
      Conflicts.resolve!(db, id, Conflicts::Resolution::Mine)
    end
  end
end
