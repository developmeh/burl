require "burl-backend/burl"

module Burl
  module UI
    # Make an arbitrary external write happen at a known frame (#543).
    #
    # ## Why this has to exist
    #
    # `App#detect_external_change!` is the whole of burl's answer to
    # "somebody else wrote to this file" -- `burl-mcp`, a drain, a
    # second burl, a person at `sqlite3`. Four separate fixes hang off
    # it (#129's shader trust, #338's write conflicts, #252's word list,
    # #507's saved-view band) and **not one of them has ever been
    # exercised on this path**. Each has coverage of its own -- specs for
    # shader trust, scenarios for the conflict, shader and dictionary
    # surfaces -- and none of it reaches the branch all four hang off,
    # because nothing in the project could make an external write happen
    # to a running app:
    #
    # - no `ui/spec` requires `app.cr`, so `App` is not in the spec
    #   binary's require graph at all;
    # - `BURL_UI_SCRIPT` runs entirely before the first frame and
    #   dispatches into `App#build_actions`, which is to say the app's
    #   *own* verbs -- and the in-app paths refresh these themselves, so
    #   a scripted write witnesses nothing.
    #
    # This is the missing half, and it is modelled on
    # `CrashReport.inject_fault!` deliberately: same environment-variable
    # trigger, same `frame:<n>` grammar, same injection point in
    # `ui.cr`'s loop **before `app.update`**, so that the frame it names
    # is the frame it acts on.
    #
    # It is not in `CrashReport` because that module carries an explicit
    # rule about what it is allowed to require -- no raylib, no cmark, no
    # database -- and this needs the backend. Different concern, and the
    # rule is the reason rather than tidiness.
    #
    # ## It takes SQL, not a verb
    #
    # `frame:3:INSERT INTO notes ...` rather than `frame:3:add-view`.
    # The four tickets above are four different tables, and a hook that
    # only knew how to add a view would serve #543 and leave the others
    # exactly where they are.
    # The exceptions are two renames, which no SQL can make (`REPLACE`,
    # `AWAY`).
    #
    # ## The correctness condition, which is the whole point
    #
    # **The write goes through a SEPARATE `Burl::Database`, opened and
    # closed around it.** `App`'s guard reads `PRAGMA data_version`, and
    # that is a *per-connection* observation of whether another
    # connection has committed -- a write issued through the app's own
    # handle does not move it and would simulate nothing. Anyone
    # "simplifying" this to reuse the open database has removed the only
    # thing it does.
    module ExternalWrite
      ENV_VAR = "BURL_UI_EXTERNAL_WRITE"

      # One parsed instruction: run `sql` once, on the first frame at or
      # after `frame`.
      record Due, frame : Int32, sql : String

      @@fired = false

      # The parse half, pure and total: every malformed spelling answers
      # `nil` rather than raising, because this runs inside the frame
      # loop of a real app and a typo in an environment variable is not a
      # reason to take somebody's editor down.
      #
      # `partition` twice rather than `split`, so a colon inside the SQL
      # -- a time literal, a `::` cast -- stays in the SQL.
      def self.parse(spec : String?) : Due?
        return nil unless spec
        point, _, rest = spec.partition(':')
        return nil unless point == "frame"
        at_s, separator, sql = rest.partition(':')
        return nil if separator.empty?
        return nil unless at = at_s.to_i?
        return nil if sql.strip.empty?
        Due.new(at, sql.strip)
      end

      # What `parse` says, once `frame` has caught up with it. Split from
      # `parse` so a spec can ask the two questions separately.
      def self.due(spec : String?, frame : Int32) : Due?
        return nil unless due = parse(spec)
        frame >= due.frame ? due : nil
      end

      # Fire at most once per process. A hook that re-ran every frame
      # past its number would write N times and make the thing it is
      # testing depend on how many frames a scenario happens to capture.
      def self.apply_if_due!(path : String, frame : Int32) : Nil
        return if @@fired
        return unless instruction = due(ENV[ENV_VAR]?, frame)
        @@fired = true
        write!(path, instruction.sql)
      end

      # Drops the fired-once latch. For specs; nothing in the app calls
      # it.
      def self.reset! : Nil
        @@fired = false
      end

      # Loud on failure and does **not** re-raise. A bad statement here
      # should fail the assertion that was waiting for its effect, with
      # the reason on stderr beside it -- where raising would kill the
      # app mid-scenario and surface as a geometry error a long way from
      # its cause.
      def self.write!(path : String, sql : String) : Nil
        return replace!(path) if sql == REPLACE
        return away!(path) if sql == AWAY
        database = Burl::Database.open(path)
        begin
          database.db.exec(sql)
        ensure
          database.close
        end
      rescue ex
        STDERR.puts "burl: #{ENV_VAR} could not run #{sql.inspect}: #{ex.message}"
      end

      # An instruction that is not SQL: `frame:<n>:replace` renames a
      # new, empty notebook onto the open one's path, as a sync tool or
      # git does (plan 285, A1). A rename cannot be written as SQL, and
      # "replace" alone is not a statement, so the two cannot be confused.
      REPLACE = "replace"

      private def self.replace!(path : String) : Nil
        other = "#{path}.replacement"
        Burl::Database.create(other).close
        File.rename(other, path)
      rescue ex
        STDERR.puts "burl: #{ENV_VAR} could not replace #{path}: #{ex.message}"
      end

      # `frame:<n>:away` renames the open notebook off its path, so nothing
      # is there (BUG A1-A3, lane-awaysave; the footer Paul picked on its
      # review, 2026-10-17). It goes beside, as `<path>.away`, which is
      # where a person who moved it would look for it.
      AWAY = "away"

      private def self.away!(path : String) : Nil
        File.rename(path, "#{path}.away")
      rescue ex
        STDERR.puts "burl: #{ENV_VAR} could not move #{path} away: #{ex.message}"
      end
    end
  end
end
