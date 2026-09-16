require "./spec_helper"
require "file_utils"
require "../src/burl_ui/scenario_seed"

# The half of #538's fixture seed that can be asserted with no window and
# no GPU, on `external_write_spec.cr`'s reasoning and deliberately beside
# it: `scenario_seed.cr` requires the backend and nothing else, so when it
# fires, what it refuses, and **that it does not look like another
# writer** are all reachable from a bare `crystal spec`. What this cannot
# reach is the placement in `ui.cr` -- that it runs before `App.new` --
# and the render scenarios `archive-collapsed` and `archive-expanded` are
# that half.
private def with_seed_database(&)
  directory = File.tempname("scenario-seed-spec", "")
  Dir.mkdir_p(directory)
  path = File.join(directory, "notes.burl")
  begin
    Burl::Database.create(path).close
    database = Burl::Database.open(path)
    begin
      yield database
    ensure
      database.close
    end
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe Burl::UI::ScenarioSeed do
  describe ".parse" do
    it "reads one statement per line, in order" do
      statements = Burl::UI::ScenarioSeed.parse(
        "INSERT INTO notes (title) VALUES ('first')\n" \
        "INSERT INTO notes (title) VALUES ('second')")
      statements.should eq([
        "INSERT INTO notes (title) VALUES ('first')",
        "INSERT INTO notes (title) VALUES ('second')",
      ])
    end

    it "skips blank lines and -- comments" do
      # A seed file is read by people deciding whether a scenario's world
      # is the one its `.rules` describes, so it has to be able to say so
      # in its own margin.
      statements = Burl::UI::ScenarioSeed.parse(
        "-- the Archive section\n" \
        "\n" \
        "INSERT INTO notes (title) VALUES ('Archive')\n" \
        "   \n" \
        "-- and a note under it\n" \
        "INSERT INTO notes (title) VALUES ('Archived note')\n")
      statements.size.should eq(2)
      statements.first.should eq("INSERT INTO notes (title) VALUES ('Archive')")
      statements.last.should eq("INSERT INTO notes (title) VALUES ('Archived note')")
    end

    it "answers no statements for nothing at all" do
      Burl::UI::ScenarioSeed.parse(nil).should be_empty
      Burl::UI::ScenarioSeed.parse("").should be_empty
      Burl::UI::ScenarioSeed.parse("\n\n   \n").should be_empty
      Burl::UI::ScenarioSeed.parse("-- only a comment").should be_empty
    end

    it "does NOT borrow ExternalWrite's frame grammar" do
      # **This example is a guard, not a description.** The tidy-up this
      # module's own comment warns about is giving `ExternalWrite` a
      # `frame:0` and deleting this file; the first visible step of it is
      # teaching one of the two to read the other's spelling.
      #
      # A seed has no frame to name -- it fires once, before `App.new` --
      # so `frame:2:` here is not a schedule, it is the beginning of a
      # statement, and SQLite will say so when it fails to run. Asserting
      # that keeps the two grammars from quietly converging.
      statements = Burl::UI::ScenarioSeed.parse("frame:2:INSERT INTO notes (title) VALUES ('x')")
      statements.should eq(["frame:2:INSERT INTO notes (title) VALUES ('x')"])
    end
  end

  describe ".apply!" do
    it "runs every statement, in order, on the handle it is given" do
      with_seed_database do |database|
        Burl::UI::ScenarioSeed.apply!(database,
          "INSERT INTO notes (title, sort_key, stable_id) " \
          "VALUES ('Archive', 'z', '00000000000000000000000000000538')\n" \
          "INSERT INTO notes (title, sort_key, stable_id) " \
          "VALUES ('Under it', 'm', '00000000000000000000000000000539')")
        titles = Burl::Notes.new(database.db).all.map(&.title)
        titles.should contain("Archive")
        titles.should contain("Under it")
      end
    end

    it "does NOT look like another writer to the handle it ran on" do
      # **The assertion this hook exists for, and it is the exact mirror
      # of `external_write_spec.cr`'s "is seen by a connection that was
      # already open".** Read the two together: #543 requires
      # `data_version` to MOVE, because its whole purpose is to make
      # `App#detect_external_change!` fire; this requires it to stay put,
      # because a seed that announced itself as a stranger would drag
      # `#reload_from_disk!` -- and its `@tree.reveal(selected_id)` --
      # into every scenario that used one, silently expanding ancestors
      # of the selection in frames whose whole point is what is collapsed.
      #
      # So the two modules cannot be merged without one of these two
      # examples going red, whatever the merged version's comment says.
      with_seed_database do |database|
        before = database.data_version
        Burl::UI::ScenarioSeed.apply!(database,
          "INSERT INTO notes (title, sort_key, stable_id) " \
          "VALUES ('Seeded', 'm', '00000000000000000000000000000540')")
        Burl::Notes.new(database.db).all.map(&.title).should contain("Seeded")
        database.data_version.should eq(before)
      end
    end

    it "reports a bad statement, does not raise, and runs the rest" do
      # Continuing past a failure is the design and not laziness. A seed
      # is several statements building one world; stopping at the first
      # failure would leave a half-built fixture that renders perfectly
      # well, and the scenario would then fail somewhere downstream with
      # a shape nobody could trace back to a line of SQL. Running on means
      # the `.rules` waiting on the missing piece names it.
      #
      # The two good statements bracket the bad one, so this example can
      # tell "ran on" from "stopped" -- with the failure last, it would
      # pass either way.
      with_seed_database do |database|
        Burl::UI::ScenarioSeed.apply!(database,
          "INSERT INTO notes (title, sort_key, stable_id) " \
          "VALUES ('Before', 'm', '00000000000000000000000000000541')\n" \
          "THIS IS NOT SQL\n" \
          "INSERT INTO notes (title, sort_key, stable_id) " \
          "VALUES ('After', 'm', '00000000000000000000000000000542')")
        titles = Burl::Notes.new(database.db).all.map(&.title)
        titles.should contain("Before")
        titles.should contain("After")
      end
    end
  end
end
