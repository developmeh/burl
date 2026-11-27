require "../database"

module Burl
  module Serve
    # Compacting a notebook that a serve or the router holds open (plan 280,
    # Paul 2026-11-22: "Only when serve stops or when the CLI backend says to
    # so a system unit can control it"). Serve and the router have no idle
    # timer: a compaction happens when the process stops, or when something
    # outside asks. burl-mcp does have one (`MCP::IdleCompactor`, plan 247),
    # because the fleet's writes arrive there and nothing else ever
    # compacted them; the router's is plan 247's backlog item ROUTERCOMPACT.
    #
    # **A compaction freezes the whole process.** `Database#compact!` prunes,
    # collects, VACUUMs and rebuilds the tail inside one exclusive file lock,
    # on this process's own connection, and serve and the router are one
    # thread: every fiber waits, so for a router that is every notebook it
    # serves and not only the one compacted. A request that arrives meanwhile
    # is not dropped. It waits in the accept queue and is answered once the
    # compaction returns, and fails only if the asker's own timeout is
    # shorter. VACUUM alone took 4.9 s on a copy of a 654 MB notebook
    # (2026-11-22, laptop); the prune and the tail come on top.
    #
    # The gate is `Database#needs_compaction?`, as burl-ui's close uses it,
    # so a clean file costs nothing and a stop does not spend its unit's
    # stop timeout on a notebook with nothing to give back.
    module Compaction
      # `state` is COMPACTED, NOTHING, or why it was refused; the byte counts are the file's size
      # before and after, and `seconds` how long the call took.
      record Outcome, state : String, bytes_before : Int64, bytes_after : Int64, seconds : Float64 do
        def compacted? : Bool
          state == COMPACTED
        end

        # One line for a terminal or a journal.
        def sentence(name : String) : String
          case state
          when COMPACTED
            "#{name}: compacted, #{bytes_before} -> #{bytes_after} bytes, #{seconds.round(1)} s"
          when NOTHING
            "#{name}: nothing worth compacting"
          else
            "#{name}: not compacted (#{state})"
          end
        end
      end

      COMPACTED = "compacted"
      NOTHING   = "nothing to compact"
      # `defer_to_others`' two refusals, and a write lock met inside the run.
      WINDOW_OPEN = "burl has it open"
      WRITING     = "another process is writing"

      # Compacts `db` when it needs it, or whenever `force`. Never raises
      # for a file that cannot be compacted right now (held by another
      # process, moved, replaced, a checkpoint that will not drain, a write
      # lock it waited out): that is an answer, and a stopping process must
      # still go on to close. Anything else is a bug and propagates.
      #
      # `defer_to_others` is burl-mcp's idle compactor (plan 247,
      # COMPACTMCP), which nobody asked to run. Once the gate says yes, it
      # refuses rather than compacting under burl-ui
      # (`Database#interactive_elsewhere?`) or under a process holding the
      # write lock right now (`Database.write_lock_free?`). Both are asked
      # after the gate, as close to the compaction as they can be.
      def self.run(db : Database, force : Bool = false, defer_to_others : Bool = false) : Outcome
        started = Time.instant
        begin
          before = file_size(db)
          unless force || db.needs_compaction?(walk: true)
            return Outcome.new(NOTHING, before, before, (Time.instant - started).total_seconds)
          end
          if defer_to_others
            return refused(WINDOW_OPEN, db, started) if db.interactive_elsewhere?
            return refused(WRITING, db, started) unless Database.write_lock_free?(db.path)
          end
          db.compact!
          Outcome.new(COMPACTED, before, file_size(db), (Time.instant - started).total_seconds)
        rescue ex : HeldElsewhereRefused
          refused("held by another process", db, started)
        rescue ex : ReplacedRefused | PathEmptyRefused | Database::NotFoundError
          refused("the file is not where it was opened", db, started)
        rescue ex : Database::CheckpointBusy
          refused("another process is reading the file", db, started)
        rescue ex : SQLite3::Exception
          # A writer that took the lock after the probe, met by a prune's
          # write window (`WriteRefused`) or by the VACUUM, after
          # `busy_timeout`. Every step before it is idempotent and the
          # VACUUM rolls back whole, so this is a later try, not a failure.
          raise ex unless (ex.code & 0xff) == Database::SQLITE_BUSY
          refused(WRITING, db, started)
        end
      end

      # What a stopping `serve` does: compacts `db` if it needs it and says so
      # on `io`, naming the notebook. Silent when there was nothing to do, so
      # an ordinary stop prints nothing new.
      def self.on_stop(db : Database, io : IO, name : String) : Outcome
        done = run(db)
        unless done.state == NOTHING
          io.puts done.sentence(name)
          io.flush
        end
        done
      end

      private def self.file_size(db : Database) : Int64
        File.exists?(db.path) ? File.size(db.path).to_i64 : 0_i64
      end

      private def self.refused(why : String, db : Database, started : Time::Instant) : Outcome
        size = file_size(db)
        Outcome.new(why, size, size, (Time.instant - started).total_seconds)
      end
    end
  end
end
