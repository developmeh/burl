module Burl
  module Serve
    # What a served copy carries beyond its notes, said before anybody
    # fetches it (#420, #433): `The copy includes 3 open conflicts; 1
    # shortcut stays on this machine`. A fetch hands over what Save As
    # writes, so this is the Save As hint's sentence (`Footer.
    # copy_carries` in burl-ui) for the two places that serve.
    #
    # One method for both because they are one claim in two places: the
    # Serve panel says it with "The copy" and `burl-backend serve` with
    # "a copy", on the line after the address (Paul approved both as
    # drawn on plan 285, sheets 6-7). `nil` when there is nothing to say,
    # and then neither place says anything -- the panel reads as it did
    # and the CLI prints no line. Deleted notes kept as history are not
    # named, on Paul's 2026-10-15 ruling for Save As (285).
    #
    # Shortcuts alone drop the subject, "1 shortcut stays on this
    # machine": a copy that "includes" only things that stay behind
    # would say the opposite of what it means.
    def self.carries(subject : String, conflicts : Int32, shortcuts : Int32) : String?
      included = if conflicts > 0
                   "#{subject} includes #{conflicts.format} open #{conflicts == 1 ? "conflict" : "conflicts"}"
                 end
      stays = if shortcuts > 0
                "#{shortcuts.format} #{shortcuts == 1 ? "shortcut stays" : "shortcuts stay"} on this machine"
              end
      parts = [included, stays].compact
      parts.empty? ? nil : parts.join("; ")
    end

    # The two counts `.carries` takes, read the way the Save As hint
    # reads them: both conflict queues, and the shortcut rows.
    #
    # A queue's table is asked for first. `burl-backend snapshot` reads
    # its source without migrating it, and a file older than a queue has
    # no table for it and so no conflicts in it: schema 0 has neither
    # (cli_spec, "copies a schema-0 file as it stands").
    def self.carry_counts(db : Database) : Tuple(Int32, Int32)
      merge = table?(db, "merge_conflicts") ? db.pending_conflict_count : 0
      write = table?(db, "write_conflicts") ? db.write_conflict_count : 0
      {merge + write, Strip.shortcut_count(db.db)}
    end

    private def self.table?(db : Database, name : String) : Bool
      db.db.scalar("SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = ?", name).as(Int64) > 0
    end
  end
end
