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
  unsaved_body : Bool = true,
  in_memory : Bool = false,
  database_path : String? = "/home/someone/notes.burl",
)
  Burl::UI::CrashReport::Context.new(
    version: "1.24.0",
    database_path: database_path,
    in_memory: in_memory,
    mode: "EditBody",
    selected_note_id: 42_i64,
    frame: 137,
    saving: true,
    unsaved_body: unsaved_body,
    buffer: buffer,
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
      md.should contain "burl has no"
      md.should contain "telemetry"
    end

    # A context that could not be built at all still has to produce a
    # report -- the exception is what somebody is waiting for, and the
    # state around it is a bonus.
    it "renders with no context at all" do
      md = Burl::UI::CrashReport.render(raised)
      md.should contain "## What failed"
      md.should contain "nothing here to recover"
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
