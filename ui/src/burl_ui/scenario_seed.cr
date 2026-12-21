require "burl-backend/burl"

module Burl
  module UI
    # Give a render scenario a world its script can act on (#538).
    #
    # ## Why this has to exist
    #
    # Every render scenario opens the same fixture: `burl-ui` seeds
    # `demo_seed.cr`'s demo tree into a fresh temp `.burl`, and there is
    # no per-scenario variation of it. A scenario needing state the demo
    # tree does not carry has had exactly two options, and #538's archive
    # section can use neither:
    #
    # - **put it in `demo_seed.cr`**, which every scenario opens, so one
    #   scenario's fixture need moves every golden in the suite;
    # - **`ExternalWrite`**, which fires *inside the frame loop* and so
    #   arrives after `BURL_UI_SCRIPT` has already run to completion.
    #
    # The second is the one that looks like it should work and does not.
    # `run_script` dispatches the whole script **before the first
    # `#update`** (see `App#run_script`), so a row that arrives at frame 2
    # cannot be expanded, clicked, renamed or selected by any script step:
    # every step ran while it did not exist. #538 needs a collapsed
    # Archive section photographed *and* the same section photographed
    # open, and the second of those is a scripted expansion of a row that
    # therefore has to be there before frame 1.
    #
    # ## It is NOT `ExternalWrite` with a different number, and must not
    # ## become it
    #
    # The two hooks look alike -- an environment variable carrying SQL,
    # a per-scenario file in `ui/spec/render/` -- and the obvious tidy-up
    # is to give `ExternalWrite` a `frame:0` and delete this. **That
    # would silently destroy what #543 exists to prove**, because the
    # resemblance is the whole of what they have in common. They differ
    # in both of the things that matter:
    #
    # |  | `ScenarioSeed` (#538) | `ExternalWrite` (#543) |
    # |---|---|---|
    # | fires | before `App.new` | inside the frame loop |
    # | connection | the app's own | a **separate** one |
    # | grammar | statements, no frame | `frame:<n>:<sql>` |
    #
    # The connection is the sharper half. #543's correctness condition is
    # that the write is committed by *another* connection, because
    # `App#detect_external_change!` reads `PRAGMA data_version` and that
    # is a per-connection observation -- a write through the app's handle
    # does not move it and would simulate nothing. This hook wants the
    # exact opposite: it runs **before `App.new`**, on the connection the
    # app is about to be built from, precisely so that no external-change
    # event fires and the app simply opens onto a world that was already
    # there. A seed that announced itself as a stranger would drag
    # `#reload_from_disk!` -- and its `@tree.reveal(selected_id)` -- into
    # every scenario that used one.
    #
    # **And the difference is asserted rather than described**, because a
    # comment saying "do not merge these" is not a check and this repo has
    # sixteen accurate, inoperative ones to prove it. Two render scenarios
    # hold it from both sides:
    #
    # - `archive-expanded` seeds an Archive section and *expands it in the
    #   script*. Merged into the frame loop, the seed would land after
    #   `expand-all` and the expansion would find nothing: red.
    # - `views-external-write-not-yet` names a frame beyond the captured
    #   one and asserts its write has **not** arrived. Given seed
    #   semantics -- fire once, up front, frame number ignored -- it would
    #   arrive: red.
    #
    # Either direction of the merge breaks one of them.
    #
    # ## The grammar is statements, one per line
    #
    # Deliberately not `frame:<n>:<sql>`: there is no frame to name, and
    # borrowing the spelling is how the two get confused in the first
    # place. A seed is usually several statements -- a section, a note
    # under it, a column set on the note -- so blank lines and `--`
    # comments are skipped and every other line is one statement, run in
    # order. One statement per line rather than a `;`-separated script so
    # that a failure can name the line that failed.
    module ScenarioSeed
      ENV_VAR = "BURL_UI_SEED_SQL"

      # The statements a spec carries, in order. Pure and total: anything
      # that is not a statement -- a blank line, a comment, a missing
      # variable -- contributes nothing rather than raising, on
      # `ExternalWrite.parse`'s reasoning one step earlier in the process.
      def self.parse(spec : String?) : Array(String)
        return [] of String unless spec
        spec.lines.compact_map do |line|
          statement = line.strip
          next if statement.empty? || statement.starts_with?("--")
          statement
        end
      end

      # Run every statement on `database`, in order.
      #
      # Takes the open `Burl::Database` rather than a path, which is the
      # design rather than a convenience: it is the app's own handle, and
      # handing this a path would let somebody reach for
      # `Burl::Database.open` and quietly reintroduce the second
      # connection this hook exists not to have.
      #
      # Loud on failure and does **not** re-raise, for `ExternalWrite`'s
      # reason: the assertion waiting on the effect is what should fail,
      # with the cause on stderr beside it. A raise here would take the
      # app down before `InitWindow` and reach the harness as "burl-ui
      # exited nonzero", a long way from a bad line of SQL.
      def self.apply!(database : Burl::Database, spec : String? = ENV[ENV_VAR]?) : Nil
        # Plan 2623 slice 4: a queue file a close left, before the window
        # attaches its queue (`.queue!`, scenario_seed_queue.cr).
        queue!(database)
        statements = parse(spec)
        return if statements.empty?

        statements.each do |statement|
          next damage_blocks!(database) if statement == DAMAGE_BLOCKS
          next File.chmod(database.path, 0o444) if statement == READ_ONLY_FILE
          database.db.exec(statement)
        rescue ex
          STDERR.puts "burl: #{ENV_VAR} could not run #{statement.inspect}: #{ex.message}"
        end

        # **A seed changes the file, so the facts cached *about* the file
        # have to be recomputed** (#563).
        #
        # `SchemaKnowledge.remember!` runs once inside `Database.open` --
        # before this -- and caches two answers for the life of the pool:
        # whether the schema holds anything this build does not
        # recognise, and whether the live tree was written by a newer
        # burl. A seed can make either true.
        #
        # Without this, a scenario planting a `burl-note-v99` object gets
        # a frame whose footer says the file is fine while
        # `WriteTransaction` refuses every write -- the two halves of the
        # app disagreeing, which is worse than either answer alone and
        # exactly the state #563 is about.
        #
        # Unconditional rather than "only when the seed touched
        # `objects`": deciding which statements could matter is another
        # hand-kept list of the kind this repo keeps being caught by, and
        # the recompute is two queries against a fixture-sized database.
        SchemaKnowledge.remember!(database.db)
      end

      # The one line that is not SQL: `damage-blocks` leaves the file as a
      # damaged page would, so every read of a note's text raises SQLite's
      # own "database disk image is malformed" (REVIEW 2026 item 2, the
      # `damaged-read-only` scenario). The tree, which does not read
      # `blocks`, still opens. Not a statement, because it is four, and
      # `writable_schema` holds only on the connection that set it: they
      # run together on one connection, which a line per statement through
      # the pool would not promise.
      DAMAGE_BLOCKS = "damage-blocks"

      # The other line that is not SQL: `read-only-file` takes write
      # permission off the notebook's file, as `chmod 444` does (RO-CRASH,
      # the `read-only-on-disk` scenario). Its folder stays writable. The
      # `SchemaKnowledge.remember!` below then finds it as an open would.
      READ_ONLY_FILE = "read-only-file"

      private def self.damage_blocks!(database : Burl::Database) : Nil
        database.db.using_connection do |c|
          index = c.scalar("SELECT rootpage FROM sqlite_master WHERE type = 'index' AND tbl_name = 'blocks' LIMIT 1").as(Int64)
          version = c.scalar("PRAGMA schema_version").as(Int64)
          c.exec("PRAGMA writable_schema = ON")
          c.exec("UPDATE sqlite_master SET rootpage = ? WHERE name = 'blocks'", index)
          c.exec("PRAGMA schema_version = #{version + 1}")
          c.exec("PRAGMA writable_schema = OFF")
        end
      end
    end
  end
end

require "./scenario_seed_queue"
