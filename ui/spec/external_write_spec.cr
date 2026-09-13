require "./spec_helper"
require "file_utils"
require "../src/burl_ui/external_write"

# The half of #543's hook that can be asserted with no window and no GPU
# -- which, as with `crash_report_spec.cr`, is most of it.
#
# `external_write.cr` requires the backend and nothing else: no raylib,
# no `App`. That is what lets the decisions worth checking (when it
# fires, what it refuses, and **that an already-open connection sees the
# write**) be checked in a bare `crystal spec`. What this cannot reach is
# the wiring in `ui.cr`'s loop and what `App` then does with it; the
# render scenario `views-external-write` is that half.
private def with_env(name : String, value : String?, &)
  previous = ENV[name]?
  value ? (ENV[name] = value) : ENV.delete(name)
  begin
    yield
  ensure
    previous ? (ENV[name] = previous) : ENV.delete(name)
  end
end

describe Burl::UI::ExternalWrite do
  describe ".parse" do
    it "reads a frame number and the statement after it" do
      due = Burl::UI::ExternalWrite.parse("frame:3:INSERT INTO notes (title) VALUES ('x')")
      due.should_not be_nil
      due.not_nil!.frame.should eq(3)
      due.not_nil!.sql.should eq("INSERT INTO notes (title) VALUES ('x')")
    end

    it "leaves colons inside the statement alone" do
      # The reason `parse` partitions twice instead of splitting: a time
      # literal or a cast is ordinary SQL, and a `split(':')` would have
      # truncated the statement at the first one and then run it.
      due = Burl::UI::ExternalWrite.parse("frame:1:UPDATE notes SET body = '12:30'")
      due.not_nil!.sql.should eq("UPDATE notes SET body = '12:30'")
    end

    it "refuses every malformed spelling rather than raising" do
      # This runs inside a real app's frame loop, so a typo in an
      # environment variable must not take somebody's editor down.
      {
        nil,            # unset
        "",             # empty
        "nonsense",     # no grammar at all
        "frame",        # the point alone
        "frame:3",      # a number but no statement
        "frame:3:",     # a separator but no statement
        "frame:3:   ",  # whitespace is not a statement
        "frame:soon:X", # #312's own malformed case, borrowed
        "startup:3:X",  # a point this hook does not answer to
      }.each do |spec|
        Burl::UI::ExternalWrite.parse(spec).should be_nil
      end
    end
  end

  describe ".due" do
    it "waits for the frame it names and then stays due" do
      spec = "frame:5:SELECT 1"
      Burl::UI::ExternalWrite.due(spec, 4).should be_nil
      Burl::UI::ExternalWrite.due(spec, 5).should_not be_nil
      Burl::UI::ExternalWrite.due(spec, 6).should_not be_nil
    end
  end

  describe ".apply_if_due!" do
    it "fires once, however many frames go past it" do
      # The latch is the difference between "an external write happened"
      # and "an external write happened once per frame for the rest of
      # the run", which would make what a scenario sees depend on how
      # many frames it captured.
      #
      # **`hex(randomblob(16))` rather than a fixed id, and that is the
      # whole design of this example.** `notes.stable_id` is `UNIQUE`, so
      # a repeated insert with a constant id would violate the constraint
      # and be swallowed by `#write!`'s rescue -- leaving exactly one row
      # whether the latch works or not. The assertion would have been
      # unable to fail. A random id per execution makes a second firing
      # a second row.
      directory = File.tempname("external-write-spec", "")
      Dir.mkdir_p(directory)
      path = File.join(directory, "notes.burl")
      begin
        Burl::Database.create(path).close
        Burl::UI::ExternalWrite.reset!
        with_env("BURL_UI_EXTERNAL_WRITE",
          "frame:2:INSERT INTO notes (title, sort_key, stable_id) " \
          "VALUES ('Once', 'm', hex(randomblob(16)))") do
          Burl::UI::ExternalWrite.apply_if_due!(path, 1) # before its frame
          Burl::UI::ExternalWrite.apply_if_due!(path, 2) # fires here
          Burl::UI::ExternalWrite.apply_if_due!(path, 3) # latched
          Burl::UI::ExternalWrite.apply_if_due!(path, 9)
        end
        database = Burl::Database.open(path)
        begin
          Burl::Notes.new(database.db).all
            .count { |note| note.title == "Once" }.should eq(1)
        ensure
          database.close
        end
      ensure
        # Left clean for whatever runs next: the latch is process-wide,
        # so an example that fired it would otherwise silently disarm any
        # later one.
        Burl::UI::ExternalWrite.reset!
        FileUtils.rm_rf(directory)
      end
    end
  end

  describe ".write!" do
    it "is seen by a connection that was already open" do
      # **The assertion the whole hook exists for.** `App`'s guard reads
      # `PRAGMA data_version`, which only moves for writes committed by
      # *another* connection -- so a hook that reused the app's handle
      # would simulate nothing while looking identical from the outside.
      #
      # `open` here stands in for the running app: it is holding the file
      # when the write arrives, exactly as burl is.
      directory = File.tempname("external-write-spec", "")
      Dir.mkdir_p(directory)
      path = File.join(directory, "notes.burl")
      begin
        Burl::Database.create(path).close
        app_side = Burl::Database.open(path)
        begin
          before = app_side.data_version
          Burl::UI::ExternalWrite.write!(path,
            "INSERT INTO notes (title, sort_key, stable_id) " \
            "VALUES ('From elsewhere', 'm', '00000000000000000000000000000001')")
          app_side.data_version.should_not eq(before)
          Burl::Notes.new(app_side.db).all
            .map(&.title).should contain("From elsewhere")
        ensure
          app_side.close
        end
      ensure
        FileUtils.rm_rf(directory)
      end
    end

    it "reports a bad statement rather than taking the app down" do
      directory = File.tempname("external-write-spec", "")
      Dir.mkdir_p(directory)
      path = File.join(directory, "notes.burl")
      begin
        Burl::Database.create(path).close
        # Does not raise: the assertion waiting on its effect is what
        # should fail, with the reason on stderr beside it.
        Burl::UI::ExternalWrite.write!(path, "THIS IS NOT SQL")
      ensure
        FileUtils.rm_rf(directory)
      end
    end
  end
end
