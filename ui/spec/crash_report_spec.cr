require "./spec_helper"
require "file_utils"
require "../src/burl_ui/crash_report"

# The half of #312 that can be asserted with no window and no GPU.
#
# It is a large half on purpose. `crash_report.cr` requires nothing but
# `./version` -- no raylib, no cmark, no `Burl::Notes`, no database --
# precisely so that the decisions worth checking (what the file says,
# where it goes, that writing it cannot itself raise) are checkable in a
# bare `crystal spec` the way `platform_spec.cr` and `footer_spec.cr`
# already are. The wiring this cannot reach -- `at_exit`, the context
# read off a real `App`, the file landing on a real disk -- is what
# `checks.burl-crash-artifact` drives through the real binary.
#
# **Every example that touches the environment restores it.** These read
# `BURL_UI_CRASH_DIR`, `XDG_STATE_HOME` and `BURL_UI_CRASH_TEST`, all of
# which are process-global, and a leaked one would either send a later
# example's report somewhere real or arm a fault injection in a suite
# that is not expecting one.
private def with_env(pairs : Hash(String, String?), &)
  saved = {} of String => String?
  pairs.each_key { |key| saved[key] = ENV[key]? }
  pairs.each do |key, value|
    if value
      ENV[key] = value
    else
      ENV.delete(key)
    end
  end
  begin
    yield
  ensure
    saved.each do |key, value|
      if value
        ENV[key] = value
      else
        ENV.delete(key)
      end
    end
  end
end

# A real exception with a real backtrace: `Exception.new` on its own has
# `backtrace?` nil, and "the backtrace section when there is one" is the
# case that matters.
private def raised(message : String = "database disk image is malformed") : Exception
  raise ArgumentError.new(message)
rescue ex
  ex
end

# Named parameters rather than a `**overrides` splat: Crystal expands a
# double splat at compile time, so an override that repeats one of the
# explicit arguments below is a duplicate-key *compile error* rather than
# the override it reads as.
private def sample_context(
  buffer : String? = "half a sentence nobody has saved yet",
  mode : String = "EditBody",
  unsaved_body : Bool = true,
  in_memory : Bool = false,
  database_path : String? = "/home/someone/notes.burl",
  connection : Burl::UI::CrashReport::Connection? = nil,
)
  Burl::UI::CrashReport::Context.new(
    version: "1.24.0",
    database_path: database_path,
    in_memory: in_memory,
    mode: mode,
    selected_note_id: 42_i64,
    frame: 137,
    saving: true,
    unsaved_body: unsaved_body,
    buffer: buffer,
    connection: connection,
  )
end

# A connection in the ordinary mid-session shape (#563): open for hours,
# saving, WAL and shm present, inode unmoved. Every example that matters
# overrides one field of it and asserts the report *stops* saying the
# ordinary thing -- which is the only way to tell a live field from a
# field stuck on its boring answer.
private def sample_connection(
  current_inode : UInt64? = 4242_u64,
  inode_replaced : Bool? = false,
  wal_present : Bool? = true,
  wal_bytes : Int64? = 4096_i64,
  data_version : Int64? = 91_i64,
  page_count : Int64? = 10_368_i64,
  needs_compaction : Bool? = false,
  unreadable : Array(String) = [] of String,
)
  Burl::UI::CrashReport::Connection.new(
    opened_at: Time.local(2026, 9, 16, 9, 30, 0),
    open_for: 3.hours + 12.minutes + 5.seconds,
    external_changes_seen: 17,
    saves_issued: 214,
    compactions_issued: 2,
    migrated_at_open: false,
    opened_inode: 4242_u64,
    current_inode: current_inode,
    inode_replaced: inode_replaced,
    data_version: data_version,
    page_size: 4096_i64,
    page_count: page_count,
    freelist_count: 12_i64,
    schema_cookie: 61_i64,
    user_version: 25_i64,
    file_bytes: 42_479_767_i64,
    wal_present: wal_present,
    wal_bytes: wal_bytes,
    shm_present: true,
    shm_bytes: 32_768_i64,
    freelist_bytes: 49_152_i64,
    garbage_bytes: 3_335_511_i64,
    reclaimable_bytes: 3_384_663_i64,
    needs_compaction: needs_compaction,
    unreadable: unreadable,
  )
end

describe Burl::UI::CrashReport do
  describe ".crashes_dir" do
    # The trap the ticket names explicitly: a test that leaves a
    # genuine-looking crash report in somebody's state directory is
    # worse than no test, because they will find it and believe it.
    # This is the override that makes every other example here safe,
    # so it is the first thing asserted.
    it "is redirected wholesale by BURL_UI_CRASH_DIR" do
      with_env({"BURL_UI_CRASH_DIR" => "/tmp/somewhere-else", "XDG_STATE_HOME" => "/xdg"}) do
        Burl::UI::CrashReport.crashes_dir.should eq "/tmp/somewhere-else"
      end
    end

    it "otherwise lives under XDG_STATE_HOME" do
      with_env({"BURL_UI_CRASH_DIR" => nil, "XDG_STATE_HOME" => "/xdg/state"}) do
        Burl::UI::CrashReport.crashes_dir.should eq "/xdg/state/burl/crashes"
      end
    end

    # State, not cache and not config: data burl produced that nobody
    # configured and that deleting loses something.
    it "falls back to the XDG default state directory" do
      with_env({"BURL_UI_CRASH_DIR" => nil, "XDG_STATE_HOME" => nil}) do
        Burl::UI::CrashReport.crashes_dir
          .should eq File.join(Path.home.to_s, ".local", "state", "burl", "crashes")
      end
    end

    it "ignores an empty override rather than writing to the working directory" do
      with_env({"BURL_UI_CRASH_DIR" => "", "XDG_STATE_HOME" => "/xdg/state"}) do
        Burl::UI::CrashReport.crashes_dir.should eq "/xdg/state/burl/crashes"
      end
    end
  end

  describe ".render" do
    # Priority 1 in the ticket, and the ordering is the one design
    # decision in the file: the buffer is the half a backtrace does not
    # cover and the half the person actually wants back.
    it "puts the open note's text ahead of the diagnostics" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      buffer_at = md.index("## The open note's text").not_nil!
      fault_at = md.index("## What failed").not_nil!
      state_at = md.index("## State at the crash").not_nil!
      buffer_at.should be < fault_at
      fault_at.should be < state_at
    end

    # ADR-0045 8: a crash while the guidance box is being edited keeps
    # THAT buffer, under its own heading, and claims neither of the
    # note's two sentences -- this file never reads the database, so
    # it cannot know whether the guidance was already written.
    it "keeps the guidance buffer under its own heading while guidance is edited" do
      md = Burl::UI::CrashReport.render(raised, sample_context(buffer: "## Rules\n\n- never deploy on a Friday", mode: "EditGuidance"))
      md.should contain "## The guidance being edited"
      md.should contain "## Rules\n\n- never deploy on a Friday"
      md.should_not contain "## The open note's text"
      md.should_not contain "This is the only copy."
      md.index("## The guidance being edited").not_nil!.should be < md.index("## What failed").not_nil!
    end

    it "keeps the buffer verbatim" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      md.should contain "half a sentence nobody has saved yet"
    end

    it "says when the buffer is the only copy" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      md.should contain "**Not yet written to the database.** This is the only copy."
    end

    it "says when it is not, rather than overstating what it recovered" do
      md = Burl::UI::CrashReport.render(raised, sample_context(unsaved_body: false))
      md.should contain "convenience copy"
    end

    it "says plainly that there is nothing to recover when no body was open" do
      md = Burl::UI::CrashReport.render(raised, sample_context(buffer: nil))
      md.should contain "nothing here to recover"
    end

    # A markdown notebook's notes contain fenced code blocks, so a
    # three-backtick fence around a recovered buffer would terminate at
    # the first one and silently truncate the thing this file exists to
    # save. CommonMark closes a fence at the first run of *at least* as
    # many backticks, so the fence has to outgrow its contents.
    it "opens a fence longer than any backtick run inside the buffer" do
      buffer = "before\n```crystal\nputs 1\n```\nafter"
      md = Burl::UI::CrashReport.render(raised, sample_context(buffer: buffer))
      md.should contain "````markdown\n"
      md.should contain "puts 1"
      md.should contain "after"
      # And the closing fence is the long one too, so the section ends
      # where it should.
      md.should contain "\n````\n"
    end

    it "grows the fence past a longer run as well" do
      md = Burl::UI::CrashReport.render(raised, sample_context(buffer: "a `````` b"))
      md.should contain "```````markdown\n"
    end

    # Priority 2. #311 would have been diagnosable from this alone.
    it "names the exception class and message" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      md.should contain "`ArgumentError`"
      md.should contain "database disk image is malformed"
    end

    it "includes the backtrace" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      md.should contain "### Backtrace"
      # Frames, not just the heading. Matched on the shape of a Crystal
      # frame rather than on this file's own name, which a `crystal
      # spec` of a copied file would not carry.
      md.split("### Backtrace").last.should match(/\.cr:\d+/)
    end

    it "says so rather than lying when there is no backtrace" do
      md = Burl::UI::CrashReport.render(Exception.new("never raised"), sample_context)
      md.should contain "None recorded."
    end

    # Crystal wraps exceptions and the outermost message is regularly
    # the least informative one.
    it "walks the cause chain" do
      inner = Exception.new("the real problem")
      outer = Exception.new("could not reload", cause: inner)
      md = Burl::UI::CrashReport.render(outer, sample_context)
      md.should contain "Caused by"
      md.should contain "the real problem"
    end

    it "reports the run's state" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      md.should contain "1.24.0"
      md.should contain "/home/someone/notes.burl"
      md.should contain "| mode | EditBody |"
      md.should contain "| selected note id | 42 |"
      md.should contain "| frame | 137 |"
      md.should contain "| save in flight | yes |"
    end

    it "marks an in-memory session as never written" do
      md = Burl::UI::CrashReport.render(
        raised, sample_context(in_memory: true, database_path: "/tmp/untitled.burl"))
      md.should contain "(in-memory, never written)"
    end

    # A `|` or a newline in an exception message would otherwise break
    # the row it lands in, which turns the state table into prose at
    # exactly the moment somebody is reading it in a hurry.
    it "keeps a pipe or a newline from breaking the table" do
      md = Burl::UI::CrashReport.render(raised("a | b\nc"), sample_context)
      md.should contain "a \\| b c"
    end

    # The privacy statement, and specifically that it is above the
    # notes rather than below them: the first thing somebody does with
    # a crash report is send it to whoever wrote the program.
    it "states the privacy position before the note text" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      notice_at = md.index("never transmitted").not_nil!
      notice_at.should be < md.index("## The open note's text").not_nil!
    end

    # **This example used to assert `"burl has no"` and `"telemetry"`,
    # and #563 made that claim false.** burl grew an exporter, and a
    # notice promising otherwise sits directly above somebody's verbatim
    # note text, in the document they are about to email.
    #
    # Same shape as the `1 spans` plural found the same day: an
    # assertion that pinned the thing which expired, holding the suite
    # green over it. So the replacement asserts the PROPERTY rather than
    # the sentence -- the old claim must be absent, and the new one must
    # say what tracing does not send. A refusal on its own would pass
    # over a notice somebody had simply deleted, which is why both
    # halves are here and in `crash-artifact-check.sh`.
    it "does not claim burl has no telemetry, and says what tracing sends" do
      md = Burl::UI::CrashReport.render(raised, sample_context)
      md.downcase.should_not contain "no telemetry"
      md.should contain "never any of this file's contents"
    end

    # A context that could not be built at all still has to produce a
    # report -- the exception is what somebody is waiting for, and the
    # state around it is a bonus.
    it "renders with no context at all" do
      md = Burl::UI::CrashReport.render(raised)
      md.should contain "## What failed"
      md.should contain "nothing here to recover"
    end

    # #563's section, and the acceptance question it is written against:
    # if `database disk image is malformed` happened again tomorrow,
    # would the report on disk let somebody name the cause? Every
    # example below is a case where a field says something other than
    # the boring answer, because the boring answer is also what a field
    # that has stopped working says.
    describe "the connection section" do
      it "says plainly when nothing was recorded, rather than omitting the section" do
        # An absent section and a section full of blanks read the same
        # in a rendered table and are different findings: this one means
        # burl never got as far as looking.
        md = Burl::UI::CrashReport.render(raised, sample_context)
        md.should contain "### The database connection"
        md.should contain "Not recorded."
      end

      it "reports the handle's age and what it has issued" do
        md = Burl::UI::CrashReport.render(raised, sample_context(connection: sample_connection))
        md.should contain "| handle open for | 3h 12m 5s |"
        md.should contain "| external changes seen | 17 |"
        md.should contain "| saves issued | 214 |"
        md.should contain "| compactions issued | 2 |"
      end

      it "calls out a file that was replaced under the open handle" do
        # The one fact the #563 specimen turned on. A matching pair is
        # rendered as "same file"; this is the other case, and without
        # it the row is two integers a reader compares by eye.
        md = Burl::UI::CrashReport.render(
          raised,
          sample_context(connection: sample_connection(
            current_inode: 999_u64, inode_replaced: true)))
        md.should contain "| inode at open | 4242 |"
        md.should contain "**REPLACED**"
      end

      it "says a matching pair is the same file" do
        md = Burl::UI::CrashReport.render(raised, sample_context(connection: sample_connection))
        md.should contain "(same file)"
        md.should_not contain "REPLACED"
      end

      it "calls out a sidecar that is gone from under the handle" do
        md = Burl::UI::CrashReport.render(
          raised, sample_context(connection: sample_connection(wal_present: false, wal_bytes: nil)))
        md.should contain "unlinked from under an open handle"
      end

      it "reports sidecar sizes when they are there" do
        md = Burl::UI::CrashReport.render(raised, sample_context(connection: sample_connection))
        md.should contain "| -wal | 4096 bytes |"
        md.should contain "| -shm | 32768 bytes |"
      end

      it "keeps the schema cookie and the user version apart" do
        # They are different pragmas and `Burl::Stats` calls the second
        # one `schema_version`, so a report that labelled them loosely
        # would be read wrong by somebody holding both.
        md = Burl::UI::CrashReport.render(raised, sample_context(connection: sample_connection))
        md.should contain "| schema_version (cookie) | 61 |"
        md.should contain "| user_version | 25 |"
      end

      it "distinguishes a gate that answered no from a gate nobody asked" do
        asked = Burl::UI::CrashReport.render(
          raised, sample_context(connection: sample_connection(needs_compaction: false)))
        asked.should contain "| needs compaction (last answer) | no |"

        never = Burl::UI::CrashReport.render(
          raised, sample_context(connection: sample_connection(needs_compaction: nil)))
        never.should contain "not asked this session"
      end

      it "names the reads that raised, beside the rows they left unknown" do
        # The property that makes the whole section quotable: a nil
        # because the database has stopped answering has to be
        # distinguishable from a nil because there was nothing to say.
        md = Burl::UI::CrashReport.render(
          raised,
          sample_context(connection: sample_connection(
            data_version: nil, page_count: nil,
            unreadable: ["data_version", "page_count"])))
        md.should contain "| data_version | unknown |"
        md.should contain "Could not be read: data_version, page_count."
      end
    end
  end

  describe ".write!" do
    it "writes report.md into a fresh timestamped directory under the crashes root" do
      root = File.tempname("burl-crash-spec")
      begin
        with_env({"BURL_UI_CRASH_DIR" => root}) do
          path = Burl::UI::CrashReport.write!(raised, sample_context)
          path.should_not be_nil
          path = path.not_nil!
          File.basename(path).should eq "report.md"
          File.dirname(File.dirname(path)).should eq root
          File.read(path).should contain "half a sentence nobody has saved yet"
        end
      ensure
        FileUtils.rm_rf(root) if Dir.exists?(root)
      end
    end

    # #563's most important property, at the end it can be asserted from:
    # the report still lands when nothing about the connection could be
    # read. `Burl::ConnectionState.of` is the half that turns a raising
    # PRAGMA into a nil field and a name in `unreadable`
    # (`backend/spec/connection_state_spec.cr` builds a genuinely broken
    # connection and asserts it); this is the half that proves such a
    # record still becomes a file. The case it exists for is precisely a
    # database that has stopped answering.
    it "writes the report when nothing about the connection could be read" do
      root = File.tempname("burl-crash-spec")
      begin
        with_env({"BURL_UI_CRASH_DIR" => root}) do
          blank = Burl::UI::CrashReport::Connection.new(
            unreadable: %w[data_version page_count user_version])
          path = Burl::UI::CrashReport.write!(
            raised, sample_context(connection: blank)).not_nil!
          body = File.read(path)
          # The buffer is the half the person wants back, and it is
          # still there -- the connection failing must not cost them
          # their unsaved text.
          body.should contain "half a sentence nobody has saved yet"
          body.should contain "| data_version | unknown |"
          body.should contain "Could not be read: data_version, page_count, user_version."
        end
      ensure
        FileUtils.rm_rf(root) if Dir.exists?(root)
      end
    end

    it "names the file it wrote on stderr, because that is the whole announcement" do
      root = File.tempname("burl-crash-spec")
      begin
        with_env({"BURL_UI_CRASH_DIR" => root}) do
          path = Burl::UI::CrashReport.write!(raised, sample_context).not_nil!
          # The stderr lines are the only thing that tells a person the
          # file exists (nothing is drawn and nothing is opened), so the
          # path has to be inside the root a caller asked for.
          path.should start_with root
        end
      ensure
        FileUtils.rm_rf(root) if Dir.exists?(root)
      end
    end

    # This runs from an `at_exit` handler with an unhandled exception
    # already in flight. An exception raised from here would replace the
    # one the person actually needs to see.
    it "returns nil instead of raising when the directory cannot be made" do
      file = File.tempname("burl-crash-spec")
      File.write(file, "not a directory")
      begin
        with_env({"BURL_UI_CRASH_DIR" => File.join(file, "nope")}) do
          Burl::UI::CrashReport.write!(raised, sample_context).should be_nil
        end
      ensure
        File.delete(file) if File.exists?(file)
      end
    end
  end

  describe ".stamp" do
    it "sorts by time and cannot collide between two burls in the same second" do
      at = Time.local(2026, 9, 2, 8, 22, 14)
      Burl::UI::CrashReport.stamp(at).should eq "20260902T082214-#{Process.pid}"
    end
  end

  describe ".inject_fault!" do
    it "does nothing at all when the variable is unset" do
      with_env({"BURL_UI_CRASH_TEST" => nil}) do
        Burl::UI::CrashReport.inject_fault!("startup")
        Burl::UI::CrashReport.inject_fault!("frame", 999)
      end
    end

    it "raises at the point it names" do
      with_env({"BURL_UI_CRASH_TEST" => "startup"}) do
        expect_raises(Burl::UI::CrashReport::InjectedFault, /startup/) do
          Burl::UI::CrashReport.inject_fault!("startup")
        end
      end
    end

    it "leaves every other point alone" do
      with_env({"BURL_UI_CRASH_TEST" => "startup"}) do
        Burl::UI::CrashReport.inject_fault!("frame", 999)
      end
    end

    it "waits for the frame it was given" do
      with_env({"BURL_UI_CRASH_TEST" => "frame:12"}) do
        Burl::UI::CrashReport.inject_fault!("frame", 11)
        expect_raises(Burl::UI::CrashReport::InjectedFault) do
          Burl::UI::CrashReport.inject_fault!("frame", 12)
        end
      end
    end

    # Read on the path a person's real burl also takes: refusing to open
    # their notes over a typo in an environment variable they did not
    # know they had set is not a trade this hook is worth. Same rule
    # `BURL_UI_WINDOW` already follows in `ui.cr`.
    it "ignores a malformed value rather than raising over a typo" do
      with_env({"BURL_UI_CRASH_TEST" => "frame:soon"}) do
        Burl::UI::CrashReport.inject_fault!("frame", 500)
      end
      with_env({"BURL_UI_CRASH_TEST" => "frame"}) do
        Burl::UI::CrashReport.inject_fault!("frame", 500)
      end
      with_env({"BURL_UI_CRASH_TEST" => "nonsense"}) do
        Burl::UI::CrashReport.inject_fault!("startup")
      end
    end
  end
end

describe "Burl::UI::CrashReport, when the handle was opened" do
  it "says the time it knows" do
    md = Burl::UI::CrashReport.render(raised, sample_context(connection: sample_connection))
    md.should contain "| handle opened | 2026-09-16 09:30:00 "
  end

  it "says unknown for a time it does not know" do
    blank = Burl::UI::CrashReport::Connection.new(unreadable: %w[data_version])
    md = Burl::UI::CrashReport.render(raised, sample_context(connection: blank))
    md.should contain "| handle opened | unknown |"
  end
end
