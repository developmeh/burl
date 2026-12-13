require "db"
require "sqlite3"
require "uri"
require "./migrate"
require "./database"

module Burl
  # Brings a notebook OLDER than this build up to this build's format, on
  # purpose (plan 1723 UPGRADE; Paul, 2026-12-08: "add a upgrade and
  # upgrade all to the router vocab and ui", and "I have headless systems
  # and I can't migrate them manually in the ui").
  #
  # Opening a notebook migrates it, one way, so the router and
  # `serve --no-migrate` refuse a file in another format and leave it as it
  # was (`Migrate.no_migrate_refusal`; the 2026-11-18 v33 to v34 incident).
  # This is the deliberate way to say yes. It never touches a NEWER
  # notebook, skips one another program holds open, and by default keeps a
  # copy of the file as it was, beside it, under a name nothing opens as a
  # notebook (`#backup_path`).
  module Upgrade
    enum Verdict
      # Migrated to this build's format.
      Upgraded
      # Already this build's format: nothing to do.
      Current
      # Newer than this build: never touched.
      Newer
      # Not a notebook this build can read: no SQLite header.
      Unreadable
      # No file at the path.
      Missing
      # Another program has it open, so it was left as it was.
      HeldOpen
      # A backup from an earlier upgrade is already where this one would go.
      BackupExists
    end

    # What one notebook would be, before anything is written.
    record Plan, path : String, from : Int32?, to : Int32 do
      def verdict : Verdict
        if !File.exists?(path)
          Verdict::Missing
        elsif (stamped = from).nil?
          Verdict::Unreadable
        elsif stamped > to
          Verdict::Newer
        elsif stamped == to
          Verdict::Current
        else
          Verdict::Upgraded
        end
      end

      # `v38 -> v43`, or what the file is when it is not a candidate.
      def formats : String
        case verdict
        in .upgraded?                   then "v#{from} -> v#{to}"
        in .current?                    then "v#{to}, already this burl's format"
        in .newer?                      then "v#{from}, newer than this burl (v#{to})"
        in .unreadable?                 then "not a notebook this burl can read"
        in .missing?                    then "no file there"
        in .held_open?, .backup_exists? then "v#{from} -> v#{to}"
        end
      end
    end

    # What happened to one notebook. JSON-serializable so the router
    # service can answer with it over its control socket.
    record Outcome, path : String, from : Int32?, to : Int32, verdict : Verdict, backup : String? do
      include JSON::Serializable

      def upgraded? : Bool
        verdict.upgraded?
      end

      # Whether this outcome is one the command must report as a failure:
      # a candidate it could not upgrade, or a notebook it will never touch.
      def refused? : Bool
        verdict.newer? || verdict.unreadable? || verdict.held_open? || verdict.backup_exists?
      end

      # One line for a person, naming the file by `label` (its router name,
      # or the path).
      def sentence(label : String = path) : String
        case verdict
        in .upgraded?
          base = "#{label}: upgraded v#{from} -> v#{to}"
          if b = backup
            "#{base}; the file as it was is at #{b} (to go back, rename it to #{path})"
          else
            "#{base}; no backup was kept (--no-backup)"
          end
        in .current?       then "#{label}: already v#{to}, nothing to do"
        in .newer?         then "#{label}: format v#{from} is newer than this burl (v#{to}); update burl to use it"
        in .unreadable?    then "#{label}: #{path} is not a notebook this burl can read; nothing was changed"
        in .missing?       then "#{label}: no file at #{path}"
        in .held_open?     then "#{label}: skipped, #{path} is open in another program; close it and run the upgrade again"
        in .backup_exists? then "#{label}: skipped, #{backup} is already there from an earlier upgrade; move it away and run the upgrade again"
        end
      end
    end

    def self.plan(path : String) : Plan
      Plan.new(path, File.exists?(path) ? Migrate.stamped_version(path) : nil, Migrate::CURRENT_VERSION)
    end

    # Where the file as it was is kept: `notes.burl.v38-backup`. No
    # trailing `.burl`, so the router, discovery, sync and Open recent
    # never take it for a live notebook (burl-coordinator, 2026-12-08).
    def self.backup_path(path : String, from : Int32) : String
      "#{path}.v#{from}-backup"
    end

    # Upgrades `path` if it is older than this build, else says why not.
    # Nothing is written unless the answer is `Upgraded`.
    def self.run(path : String, backup : Bool = true) : Outcome
      plan = plan(path)
      verdict = plan.verdict
      return Outcome.new(path, plan.from, plan.to, verdict, nil) unless verdict.upgraded?
      from = plan.from.not_nil!
      return Outcome.new(path, from, plan.to, Verdict::HeldOpen, nil) if held_open?(path)
      kept = nil.as(String?)
      if backup
        target = backup_path(path, from)
        return Outcome.new(path, from, plan.to, Verdict::BackupExists, target) if File.exists?(target)
        write_backup(path, target)
        kept = target
      end
      # Opening migrates, in one transaction (`Migrate.run`): a failure
      # leaves the file as it was.
      Database.open(path).close
      Outcome.new(path, from, Migrate.stamped_version(path) || plan.to, Verdict::Upgraded, kept)
    end

    # Whether another program has `path` open. A connection that asks for
    # the file exclusively, without waiting, is refused while any other
    # connection holds it, even one open and idle in WAL mode (measured
    # 2026-12-08 with two sqlite3 processes, plan 1723). The lock is let
    # go before anything is written.
    #
    # On a raw handle, through `sqlite3_exec`, which prepares, steps and
    # finalizes each statement and returns SQLite's code. Through
    # crystal-db the refused `BEGIN EXCLUSIVE` was raised again when its
    # statement was finalized, at close, and the half-closed connection
    # went on holding the file, so the next probe found it held (measured
    # in `upgrade_spec`). `close_v2` lets the handle go whatever happened.
    def self.held_open?(path : String) : Bool
      code = LibSQLite3.open_v2(path, out handle, SQLite3::Flag::READWRITE, nil)
      begin
        return true unless code.zero?
        ["PRAGMA busy_timeout = 0", "PRAGMA locking_mode = EXCLUSIVE"].each do |pragma|
          LibSQLite3.exec(handle, pragma, nil, nil, nil)
        end
        held = !LibSQLite3.exec(handle, "BEGIN EXCLUSIVE", nil, nil, nil).zero?
        LibSQLite3.exec(handle, "ROLLBACK", nil, nil, nil) unless held
        held
      ensure
        LibSQLite3.close_v2(handle)
      end
    end

    # A consistent copy of `path` as it is now, its write-ahead log
    # included, in its own format: `VACUUM INTO` copies the pages a
    # reader sees and keeps the header's user_version.
    # The backup takes the notebook's permission bits, not the umask's.
    private def self.write_backup(path : String, target : String) : Nil
      PrivateTemp.empty_like!(target, path)
      raw(path) { |conn| conn.exec "VACUUM INTO ?", target }
    end

    private def self.raw_uri(path : String) : String
      "sqlite3://#{URI.encode_path(File.expand_path(path))}" \
      "?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1"
    end

    # One plain SQLite connection to `path`: no migration, no pool, and a
    # busy timeout of 0, so a lock someone else holds fails at once.
    private def self.raw(path : String, & : DB::Connection -> T) : T forall T
      DB.open(raw_uri(path)) do |db|
        db.using_connection do |conn|
          conn.exec "PRAGMA busy_timeout = 0"
          yield conn
        end
      end
    end
  end
end
