require "../database"

module Burl
  module Serve
    # Compacting a notebook that a serve or the router holds open (plan 280,
    # Paul 2026-11-22: "Only when serve stops or when the CLI backend says to
    # so a system unit can control it"). There is no idle timer: a compaction
    # happens when the process stops, or when something outside asks.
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

      # Compacts `db` when it needs it, or whenever `force`. Never raises
      # for a file that cannot be compacted right now (held by another
      # process, moved, replaced, a checkpoint that will not drain): that is
      # an answer, and a stopping process must still go on to close. Anything
      # else is a bug and propagates.
      def self.run(db : Database, force : Bool = false) : Outcome
        started = Time.instant
        begin
          before = file_size(db)
          unless force || db.needs_compaction?(walk: true)
            return Outcome.new(NOTHING, before, before, (Time.instant - started).total_seconds)
          end
          db.compact!
          Outcome.new(COMPACTED, before, file_size(db), (Time.instant - started).total_seconds)
        rescue ex : HeldElsewhereRefused
          refused("held by another process", db, started)
        rescue ex : ReplacedRefused | PathEmptyRefused | Database::NotFoundError
          refused("the file is not where it was opened", db, started)
        rescue ex : Database::CheckpointBusy
          refused("another process is reading the file", db, started)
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
