require "./app"
require "./jobs"

module Burl
  module UI
    # The window's due check in two parts (`Recipe::DueList`): what is due is
    # read off the frame, on a read-only handle of its own, and lands one run
    # a frame, the window reading what a run wrote on the frame after it.
    class App
      DUE_JOB = Jobs::DUE

      # What the last read found and has not landed yet.
      @due_list : Burl::Recipe::DueList? = nil
      # A landing wrote, and the window has not read it yet.
      @due_reload = false

      # Whether a read is out or what it found is still landing.
      def due_landing? : Bool
        !@due_list.nil? || @jobs.busy?(DUE_JOB)
      end

      private def forget_due_list! : Nil
        @due_list = nil
        @due_reload = false
      end

      # Asks what is due at `now`. The stamp is taken here, on the handle the
      # list lands on, so what is written from now on makes the list old.
      private def ask_due!(now : Time) : Nil
        db = @db
        stamp = Burl::Recipe::DueList.stamp(@notes)
        if db.in_memory?
          list = Burl::Recipe::DueList.read(@notes, Burl::Recipe::Acceptance.new(db.db, @notes),
            Burl::Recipe::Schedule::TableRunLog.new(db.db), now, stamp: stamp)
          return due_read_landed!(db, list)
        end
        path = db.path
        @jobs.submit(DUE_JOB) do
          begin
            list = App.due_read(path, now, stamp)
            -> { due_read_landed!(db, list) }
          rescue ex
            -> { due_read_failed!(db, ex) }
          end
        end
        async_changed!
      end

      # The work, off the frame. A class method, so it cannot reach an `App`
      # ivar by accident.
      def self.due_read(path : String, now : Time, stamp : Burl::Recipe::DueList::Stamp) : Burl::Recipe::DueList
        reader = Burl::Database.open_reader(path, read_only: true)
        begin
          notes = Burl::Notes.new(reader.db)
          Burl::Recipe::DueList.read(notes, Burl::Recipe::Acceptance.new(reader.db, notes),
            Burl::Recipe::Schedule::TableRunLog.new(reader.db), now, stamp: stamp)
        ensure
          reader.close
        end
      end

      # On the frame. A list of a notebook no longer open is dropped.
      private def due_read_landed!(db : Burl::Database, list : Burl::Recipe::DueList) : Nil
        return unless db.same?(@db)
        return finish_due! if list.idle?
        @due_list = list
        async_changed!
      end

      private def due_read_failed!(db : Burl::Database, ex : Exception) : Nil
        dispatch_guarded("run due recipes", -> { raise ex }) if db.same?(@db)
      end

      # One frame's part of a list: what the last landing wrote is read, or
      # the next run lands.
      private def land_due!(list : Burl::Recipe::DueList, now : Time) : Nil
        async_changed!
        if @due_reload
          @due_reload = false
          if list.size > 0
            reload_from_disk!
            return
          end
          @due_list = nil
          return finish_due!
        end
        dispatch_guarded("run due recipes", -> { land_due_run!(list, now); nil })
      end

      private def land_due_run!(list : Burl::Recipe::DueList, now : Time) : Nil
        @due_pass.off_window = lists_shown_first? && @db.path != ":memory:"
        refusing("run due recipes") do
          acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
          log = Burl::Recipe::Schedule::TableRunLog.new(@db.db)
          run = -> { list.land_next!(@notes, acceptance, log, now, @due_pass) }
          case (queue = @write_queue) ? queue.refusing { run.call } : run.call
          in .ran?
            @due_reload = true
          in .stale?
            # Something else wrote, or the minute passed: it is read again.
            forget_due_list!
            recipe_due_recheck!
          in .done?
            @due_list = nil
            finish_due!
          end
        rescue ex
          forget_due_list!
          raise ex unless Burl::WriteQueue.lock?(ex)
          due_after_lock!
        end
        return unless @due_pass.suspended?
        forget_due_list!
        recipe_work_due!
      end

      # Says what the runs since the last word did, once.
      private def finish_due! : Nil
        by_hand = take_due_by_hand!
        refusing("run due recipes") do
          say_due!(@due_pass.take_done!.reject(&.held), by_hand)
        end
      end
    end
  end
end
