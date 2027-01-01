require "./app"
require "./hold_lock"

module Burl
  module UI
    # **A second notebook for a script to open, and another program's
    # lock on it** (plan note 284, slice 4).
    #
    # `external/<name>.hold` (`HoldLock`) holds the file burl-ui was
    # LAUNCHED on, which is the relaunch's case. Slice 4 is the other
    # one: a running burl opening a notebook somebody else is writing,
    # by File > Open, Open recent or a link. That needs a second file in
    # the scenario's directory, and a lock on it taken partway through
    # the script, after the steps that put it in the recent list. These
    # are steps rather than actions, so no person can reach them, and
    # the lock is SQLite's own -- the open meets a real `SQLITE_BUSY`.
    @[Part("window")]
    class App
      # **Every write to this ivar is in this file** (`checks.burl-seams`).
      #
      # The locks this script took, held until the process exits.
      @script_holds = [] of HoldLock

      # "make-other:NAME", "hold-other:NAME" and "hold-other-behind:NAME"
      # beside the open file: true when `step` was one.
      #
      # - `make-other` creates NAME with one note, "Other notebook", if it
      #   is not there.
      # - `hold-other` makes it if needed and takes its write lock.
      # - `hold-other-behind` does the same after marking it one schema
      #   version older than this build, which is the one held file
      #   `Database.open_or_hold` cannot hold.
      #
      # And "os-open:ENTRY": what macOS hands a running burl when a person
      # opens a `.burl` or a `burl://` link from the desktop
      # (`MacOpen.take` -> `#receive_os_open!`, ui.cr). That is the only
      # caller, so on any other platform the path is unreachable except
      # here. A bare file name is taken as beside the open file, like the
      # three above; anything else is passed through as the entry.
      #
      # And "release-other": gives back every lock `hold-other` took, as the
      # other program finishing would, so a held notebook opened by name
      # can reach its upgrade (HELDRAISE's long-name scenarios).
      private def run_other_notebook_step?(step : String) : Bool
        if step == "release-other"
          @script_holds.each(&.release!)
          return true
        end
        verb, _, name = step.partition(':')
        if verb == "os-open"
          plain = !name.includes?('/') && !name.includes?(':')
          receive_os_open!(plain ? File.join(File.dirname(@db.path), name) : name)
          return true
        end
        return false unless verb.in?("make-other", "hold-other", "hold-other-behind")
        path = File.join(File.dirname(@db.path), name)
        make_other_notebook!(path)
        return true if verb == "make-other"
        if verb == "hold-other-behind"
          DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
            db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
          end
        end
        hold = HoldLock.new(nil)
        hold.hold!(path)
        @script_holds << hold
        true
      end

      private def make_other_notebook!(path : String) : Nil
        return if File.exists?(path)
        database = Burl::Database.create(path)
        Burl::Notes.new(database.db).create(nil, "Other notebook")
        database.close
      end
    end
  end
end
