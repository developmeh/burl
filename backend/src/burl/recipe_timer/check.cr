module Burl
  module RecipeTimer
    module Check
      SQLITE_CORRUPT = 11
      SQLITE_NOTADB  = 26

      # One notebook, at wall-clock `now`. Every refusal is decided before
      # the notebook is opened for writing, and the write open happens only
      # when something is due, so a quiet check is a read.
      def self.check(path : String, now : Time, device : String = DeviceId.current) : Result
        return not_run(Reason::MISSING) unless File.file?(path)
        begin
          CLI.require_notebook_file!(path)
        rescue CLI::NotANotebook
          return not_run(Reason::DAMAGED)
        end
        stamped = Migrate.stamped_version(path)
        return not_run(Reason::DAMAGED) unless stamped
        # Never upgraded: opening it in burl does that, with a person there.
        return not_run(Reason::OLDER) if stamped < Migrate::CURRENT_VERSION
        return not_run(Reason::NEWER) if stamped > Migrate::CURRENT_VERSION
        # burl-ui answers on this socket while it has the file open, on
        # this computer, whatever its state (`Instance::Handoff#follow`). A
        # path too long for a socket can't be asked, so it is not run
        # rather than guessed at.
        return not_run(Reason::UNADDRESSABLE) unless Instance.addressable?(path)
        return skipped if Instance.holder?(path)
        due = count_due(path, now, device)
        return Result.new("nothing", due: 0) if due.zero?
        # Asked again: burl may have opened it while this read.
        return skipped if Instance.holder?(path)
        write(path, now, device, due)
      rescue ex : Database::OpenBusy | Database::CheckpointBusy
        not_run(Reason::BUSY, due)
      rescue ex : SQLite3::Exception
        code = ex.code & 0xff
        return not_run(Reason::BUSY, due) if code == Database::SQLITE_BUSY
        return not_run(Reason::DAMAGED, due) if code == SQLITE_CORRUPT || code == SQLITE_NOTADB
        not_run(Reason::ERROR, due, ex.message)
      rescue ex : File::Error
        not_run(Reason::ERROR, due, ex.message)
      end

      # Read-only, through the handle `recipes due` uses: never migrated,
      # never checkpointed on close.
      private def self.count_due(path : String, now : Time, device : String) : Int32
        db = CLI.open_source(path)
        begin
          due_in(db, now) + triggered_in(db, path, now, device)
        ensure
          db.close
        end
      end

      # How many `Trigger:` recipes have a change to run for. `recipes
      # run-due` does not ask: the command line starts none.
      private def self.triggered_in(db : Database, path : String, now : Time, device : String) : Int32
        notes = Notes.new(db.db)
        Recipe::Trigger.due_count(notes, Recipe::Acceptance.new(db.db, notes, device),
          Recipe::Trigger::RunLog.new(db.db), Recipe::Trigger::Seen.new(path), now, device)
      end

      # How many occurrences are due in an open notebook: what `count_due`
      # and `recipes run-due` ask before opening it for writing.
      def self.due_in(db : Database, now : Time) : Int32
        notes = Notes.new(db.db)
        acceptance = Recipe::Acceptance.new(db.db, notes)
        log = Recipe::Schedule::TableRunLog.new(db.db)
        read = Recipe::AcceptedRead.new(acceptance, notes)
        # A todo.txt entry is due work even when its run is recorded: the
        # line still has to be ticked, which is a write.
        Recipe::Schedule.pending(notes, acceptance, log, now, read).size +
          Recipe::TodoSchedule.entries(notes, acceptance, now.to_s("%F"), read).size
      end

      # The format was checked above, so `Database.open` finds nothing to
      # migrate. The save after the runs rewrites the file's tail, as every
      # burl save does.
      private def self.write(path : String, now : Time, device : String, due : Int32) : Result
        db = Database.open(path)
        begin
          return not_run(Reason::DAMAGED, due) if db.damaged
          notes = Notes.new(db.db)
          done = Recipe::TodoSchedule.run_all!(notes, Recipe::Acceptance.new(db.db, notes, device),
            Recipe::Schedule::TableRunLog.new(db.db, while_closed: true), now, device)
          done += Recipe::Trigger.run_due!(notes, Recipe::Acceptance.new(db.db, notes, device),
            Recipe::Trigger::RunLog.new(db.db, while_closed: true), Recipe::Trigger::Seen.new(path), now, device)
          begin
            db.save
          rescue Database::CheckpointBusy
            # The runs are committed; another reader only kept the tail from
            # being rewritten now, and the next save does it.
          end
          Result.new("ran", due: due, done: done)
        ensure
          db.close
        end
      end

      private def self.not_run(reason : String, due : Int32? = nil, detail : String? = nil) : Result
        Result.new("not_run", reason, due, detail: detail)
      end

      private def self.skipped : Result
        Result.new("skipped", Reason::OPEN)
      end
    end
  end
end
