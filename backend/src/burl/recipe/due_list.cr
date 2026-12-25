module Burl
  module Recipe
    # A due check in two parts, so a window finds what is due off its frame:
    # `.read` reads the notebook once and writes nothing, so it may run on a
    # read-only handle of its own, and `#land_next!` runs one thing a call on
    # the handle that writes.
    #
    # A list is good only within the minute it was read for, since what it says
    # of an occurrence (skip it, late) was true then, and only while nothing
    # has written since but its own runs (`Stamp`). A run still reads its recipe and verb notes again,
    # by id, and its accept (`DueRead`), and a line still has to stand as it
    # was listed. A claim is made when a run lands and not before, so a list
    # that is dropped leaves everything due.
    class DueList
      # How one landing ended: it handled one thing; or the list is old and
      # was dropped, with nothing run; or nothing was left.
      enum Landed
        Ran
        Stale
        Done
      end

      # What says whether the file was written since. `version` is SQLite's
      # `data_version`, which only another connection's writes move; `changes`
      # is `total_changes()`, which only this connection's writes move.
      record Stamp, version : Int64, changes : Int64

      # The stamp of the handle `notes` writes on. A list is compared with
      # the stamp of the handle it lands on, so one read on another handle is
      # given that handle's.
      def self.stamp(notes : Notes) : Stamp
        Stamp.new(notes.session.scalar("PRAGMA data_version").as(Int64),
          notes.session.scalar("SELECT total_changes()").as(Int64))
      end

      # What is due at wall-clock `now`: the scheduled recipes' occurrences,
      # then the due todo.txt lines.
      def self.read(notes : Notes, acceptance : Acceptance, log : Schedule::RunLog, now : Time,
                    device : String = DeviceId.current, stamp : Stamp = DueList.stamp(notes)) : DueList
        read = AcceptedRead.new(acceptance, notes)
        scheduled = Schedule.pending(notes, acceptance, log, now, read)
        lines = TodoSchedule.entries(notes, acceptance, now.to_s("%F"), read)
        new(read.all, scheduled, lines, !acceptance.lines.unsettled.empty?, device, stamp, Schedule.stamp(now))
      end

      def initialize(@all : Array(Note), @scheduled : Array(Schedule::Pending), @lines : Array(TodoSchedule::Entry),
                     @settle : Bool, @device : String, @stamp : Stamp, @minute : String)
        @held = Set(Int64).new
      end

      # How many occurrences and lines are left to land.
      def size : Int32
        @scheduled.size + @lines.size
      end

      # Whether there is nothing for a landing to do.
      def idle? : Bool
        size == 0 && !@settle
      end

      # Runs the next thing on the handle that writes. `pass` keeps a run the
      # lock stops, or one that stands before a list the window works out; the
      # rest of the list is dropped then, and the next check reads again.
      def land_next!(notes : Notes, acceptance : Acceptance, log : Schedule::TableRunLog, now : Time,
                     pass : Schedule::Pass) : Landed
        unless Schedule.stamp(now) == @minute && DueList.stamp(notes) == @stamp
          drop!
          return Landed::Stale
        end
        if @settle
          acceptance.lines.settle!
          @settle = false
        end
        landed = land_scheduled!(notes, acceptance, log, now, pass) || land_line!(notes, acceptance, log, now, pass)
        drop! if pass.suspended?
        # Only the count of this handle's own writes is taken again: another
        # program's write, one made while this run landed too, leaves the
        # version unlike the read's.
        @stamp = @stamp.copy_with(changes: DueList.stamp(notes).changes)
        landed ? Landed::Ran : Landed::Done
      end

      private def drop! : Nil
        @scheduled.clear
        @lines.clear
        @settle = false
      end

      private def land_scheduled!(notes, acceptance, log, now, pass) : Bool
        due = @scheduled.shift? || return false
        Schedule.run_occurrence(notes, acceptance, log, due.note, due.due.scheduled_for, Schedule.stamp(now), @device,
          due.due.action.skip?, due.due.late, pass, list: @all)
        true
      end

      private def land_line!(notes, acceptance, log, now, pass) : Bool
        while entry = @lines.shift?
          next if @held.includes?(entry.recipe.id)
          TodoSchedule.run_entry!(notes, acceptance, log, entry, now, @device, pass, @held, @all)
          return true
        end
        false
      end
    end
  end
end
