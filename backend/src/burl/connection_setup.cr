require "db"

module Burl
  # The one installer of crystal-db's per-connection hook.
  #
  # crystal-db keeps one hook per pool, and `DB::Database#setup_connection`
  # replaces it (`@setup_connection = proc`), so two callers that each
  # install a step silently undo each other. Every step goes through
  # `.set` under a name instead. Setting a name again replaces only that
  # step, and the hook runs every step in the order the names were first
  # set. `connection_setup_spec.cr` fails if anything else in `src/`
  # calls `setup_connection`.
  #
  # crystal-db also runs the hook over the pool's idle connections each
  # time it is installed, so every step must be safe to run twice on one
  # connection.
  module ConnectionSetup
    alias Step = DB::Connection -> Nil

    # Keyed by the pool itself rather than its `object_id`: an id can be
    # reused by a later pool once this one is collected, and that pool
    # would inherit these steps.
    @@steps = {} of DB::Database => Hash(String, Step)
    @@mutex = Mutex.new

    def self.set(db : DB::Database, name : String, &step : Step) : Nil
      @@mutex.synchronize { (@@steps[db] ||= {} of String => Step)[name] = step }
      db.setup_connection { |conn| run(db, conn) }
    end

    # Drops `db`'s steps, so a closed pool is not kept alive by this table.
    def self.forget(db : DB::Database) : Nil
      @@mutex.synchronize { @@steps.delete(db) }
    end

    # The steps are copied out before any runs, so a step may call `.set`.
    private def self.run(db : DB::Database, conn : DB::Connection) : Nil
      steps = @@mutex.synchronize { @@steps[db]?.try(&.values) }
      steps.try &.each(&.call(conn))
    end
  end
end
