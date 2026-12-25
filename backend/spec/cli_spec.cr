require "./spec_helper"
require "../src/burl/cli"

# The oldest schema burl reads, for the snapshot arm that copies one as it
# stands. migrate_spec reads the same file for its own ladder.
CLI_SPEC_SCHEMA_V0_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}

# `burl-backend`'s command surface (#149) — the display-less end of
# reintegration.
#
# Nothing here spawns a process, for `mcp_spec.cr`'s reason and one more.
# The reason: `Burl::CLI.run` is deliberately a function of `argv` and two
# `IO`s, so a spec can be the shell without there being a shell, and every
# example below is an assertion about the three things a script actually
# consumes — the status code, stdout, and stderr, kept apart. The extra
# reason: `crystal spec` in this repo runs from a checkout whose binary may
# not be built, and a suite that shelled out to `bin/burl-backend` would be
# green-because-absent exactly when somebody had not built it.
#
# What is therefore *not* covered here, and is covered nowhere: that
# `src/backend.cr` passes `ARGV` in and `exit`s with what comes out. That
# file is three statements long precisely so the untested part is a size a
# reader can check by looking.
#
# Fixtures go through the real verbs — `Notes`, `Blocks#set_text`,
# `publish_copy_to` — for the reason `import_spec.cr` gives at its head:
# the merge tiers are defined over block identity, and a forged fixture
# would prove nothing about the app.

private record Run, status : Int32, stdout : String, stderr : String

# One `burl-backend` invocation. Both streams are captured separately
# because keeping them apart is itself one of the things under test.
private def cli(*argv : String) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

# A published fork with **nothing open**: two files at rest, which is the
# state a CLI always finds and never the state a library spec starts from.
# That difference is load-bearing — `Import` refuses a source whose WAL is
# not empty — and it is why this helper closes rather than yielding
# handles the way `import_spec.cr`'s `with_fork` does.
private def with_fork(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "(A) task")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      home.close
      yield home_path, copy_path, copy_id
    end
  end
end

# Mutate a `.burl` and leave it at rest again, the way a second device
# would before handing the file back.
private def editing(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db), Burl::Blocks.new(db.db)
  ensure
    db.save
    db.close
  end
end

private def reading(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def block_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

# A fork already drained through the CLI, leaving exactly one block
# conflict on the queue: both sides rewrote the same line in ways no
# character-region merge can compose.
private def with_queued_conflict(&)
  with_fork do |home_path, copy_path, copy_id|
    sid = reading(home_path) { |db| block_sid(db, "Alpha", 1) }
    editing(copy_path) { |_, _, blocks| blocks.set_text(sid, "THEIRS on the train") }
    editing(home_path) { |_, _, blocks| blocks.set_text(sid, "MINE at the desk") }

    run = cli("merge", home_path, copy_path)
    run.status.should eq(Burl::CLI::CONFLICTS)
    yield home_path, copy_path, copy_id
  end
end

describe Burl::CLI do
  describe "the argument surface" do
    it "refuses an unknown verb with the usage on stderr and nothing on stdout" do
      run = cli("frobnicate", "x.burl")
      run.status.should eq(Burl::CLI::REFUSED)
      run.stderr.should contain("usage: burl-backend")
      run.stdout.should be_empty
    end

    it "answers --version on stdout with no database (plan 282 slice A)" do
      run = cli("--version")
      run.status.should eq(Burl::CLI::OK)
      run.stdout.should eq("burl-backend #{Burl::VERSION}\n")
      run.stderr.should be_empty
      cli("-v").stdout.should eq(run.stdout)
    end

    it "refuses --version with anything after it" do
      cli("--version", "x.burl").status.should eq(Burl::CLI::REFUSED)
    end

    it "refuses no arguments at all rather than indexing past the end" do
      Burl::CLI.run([] of String, IO::Memory.new, IO::Memory.new)
        .should eq(Burl::CLI::REFUSED)
    end

    # Each verb's arity is its own `unless`, so each one can be wrong on
    # its own. Both directions, because a surface that only checks "too
    # few" silently ignores a third argument somebody meant to matter.
    it "refuses the wrong number of arguments, per verb, in both directions" do
      [
        {"open"}, {"open", "a", "b"},
        {"report", "a"}, {"report", "a", "b", "c"},
        {"merge", "a"}, {"merge", "a", "b", "c"},
        {"conflicts"}, {"conflicts", "a", "b"},
        {"resolve", "a", "1"}, {"resolve", "a", "1", "mine", "extra"},
      ].each do |argv|
        buffer = IO::Memory.new
        Burl::CLI.run(argv.to_a, buffer, IO::Memory.new).should eq(Burl::CLI::REFUSED)
        buffer.to_s.should be_empty
      end
    end

    it "still creates and counts, which is what this binary did before #149" do
      with_scratch_path do |path|
        create = cli("create", path)
        create.status.should eq(Burl::CLI::OK)
        create.stdout.should contain("0 note(s)")

        editing(path) { |_, notes, _| notes.create(nil, "One") }
        cli("open", path).stdout.should contain("1 note(s)")
      end
    end
  end

  describe "refusals" do
    # The one property that matters about every gate in `Burl::Import`:
    # the message reaches a person and the backtrace does not. A refusal
    # that stack-traced would still exit non-zero, so the status code
    # alone cannot tell these apart.
    it "prints the engine's own message, not a backtrace, and writes no stdout" do
      with_fork do |home_path, _, _|
        with_scratch_path do |stranger_path|
          Burl::Database.create(stranger_path).close
          run = cli("merge", home_path, stranger_path)
          run.status.should eq(Burl::CLI::REFUSED)
          run.stdout.should be_empty
          run.stderr.should start_with("burl-backend: ")
          run.stderr.lines.size.should eq(1)
        end
      end
    end

    it "refuses a database that is not there" do
      cli("open", "/nonexistent/nowhere.burl").status.should eq(Burl::CLI::REFUSED)
      cli("conflicts", "/nonexistent/nowhere.burl").status.should eq(Burl::CLI::REFUSED)
    end

    it "refuses to drain a database into itself" do
      with_fork do |home_path, _, _|
        run = cli("merge", home_path, home_path)
        run.status.should eq(Burl::CLI::REFUSED)
        run.stderr.should contain("this database")
      end
    end
  end

  describe "merge" do
    it "drains a clean copy, reports it, and leaves the file self-contained" do
      with_fork do |home_path, copy_path, copy_id|
        editing(copy_path) do |_, notes, _|
          notes.create(nil, "Written on the road", body: "only the copy has this")
        end

        run = cli("merge", home_path, copy_path)
        run.status.should eq(Burl::CLI::OK)
        run.stderr.should be_empty
        run.stdout.should contain("merged #{copy_path} into #{home_path}")
        run.stdout.should contain("no conflicts")

        reading(home_path) do |home|
          note_titled(home, "Written on the road").body.should eq("only the copy has this")
          home.db.scalar(
            "SELECT consumed_root FROM published_copies WHERE copy_id = :id", copy_id)
            .should_not be_nil
        end

        # The save the CLI owes the file: with no autosave cycle behind
        # it, a `.burl` whose committed pages were still in the `-wal`
        # sidecar would be a file you could not mail. `Database.open`
        # would fold the WAL in on the next open and hide this, so the
        # sidecar is asked about directly.
        File.exists?("#{home_path}-wal").should be_false
      end
    end

    it "exits 2 when it queued conflicts, and says where to find them" do
      with_fork do |home_path, copy_path, _|
        sid = reading(home_path) { |db| block_sid(db, "Alpha", 1) }
        editing(copy_path) { |_, _, blocks| blocks.set_text(sid, "THEIRS on the train") }
        editing(home_path) { |_, _, blocks| blocks.set_text(sid, "MINE at the desk") }

        run = cli("merge", home_path, copy_path)
        run.status.should eq(Burl::CLI::CONFLICTS)
        run.stdout.should contain("1 conflict(s) queued")
        run.stdout.should contain("burl-backend conflicts #{home_path}")
        # The engine keeps mine and parks theirs; the exit code says a
        # person is needed, not that anything failed.
        reading(home_path) { |home| note_titled(home, "Alpha").body.should eq("one\nMINE at the desk\nthree") }
      end
    end

    it "treats an unmoved copy as the friendly non-event, not a refusal" do
      with_fork do |home_path, copy_path, _|
        editing(copy_path) { |_, notes, _| notes.create(nil, "Road") }
        cli("merge", home_path, copy_path).status.should eq(Burl::CLI::OK)

        again = cli("merge", home_path, copy_path)
        again.status.should eq(Burl::CLI::OK)
        again.stdout.should contain("nothing to do:")
        again.stderr.should be_empty
      end
    end
  end

  describe "conflicts" do
    it "says so, and exits 0, when the queue is empty" do
      with_fork do |home_path, _, _|
        run = cli("conflicts", home_path)
        run.status.should eq(Burl::CLI::OK)
        run.stdout.should eq("no conflicts\n")
      end
    end

    it "lists all three sides on stdout and exits 2" do
      with_queued_conflict do |home_path, _, _|
        run = cli("conflicts", home_path)
        run.status.should eq(Burl::CLI::CONFLICTS)
        run.stderr.should be_empty
        run.stdout.should contain(%(note "Alpha"))
        run.stdout.should contain("base   | two")
        run.stdout.should contain("mine   | MINE at the desk")
        run.stdout.should contain("theirs | THEIRS on the train")
      end
    end

    it "prints a control character in a side as its escape, and a tab as it is" do
      with_fork do |home_path, copy_path, _|
        sid = reading(home_path) { |db| block_sid(db, "Alpha", 1) }
        editing(copy_path) { |_, _, blocks| blocks.set_text(sid, "THEIRS\e[2J on\tthe train") }
        editing(home_path) { |_, _, blocks| blocks.set_text(sid, "MINE at the desk") }
        cli("merge", home_path, copy_path).status.should eq(Burl::CLI::CONFLICTS)

        run = cli("conflicts", home_path)
        run.stdout.should contain("theirs | THEIRS\\e[2J on\tthe train")
        run.stdout.should_not contain('\e')
      end
    end

    # Plan 1009, TABLE-RESOLVE: a table cell's row names the cell, and its
    # three sides are that cell's values rather than the whole row.
    it "names a table cell's conflict by column and row, with the cell's values as its sides" do
      with_scratch_path do |home_path|
        with_scratch_path do |copy_path|
          home = Burl::Database.create(home_path)
          Burl::Notes.new(home.db).create(nil, "Releases",
            body: "| Version | Owner |\n| --- | --- |\n| v1.69.0 | burl-fb |")
          home.save
          home.publish_copy_to(copy_path)
          home.close
          sid = reading(home_path) { |db| block_sid(db, "Releases", 2) }
          editing(copy_path) { |_, _, blocks| blocks.set_text(sid, "| v1.69.0 | lane-tbl |") }
          editing(home_path) { |_, _, blocks| blocks.set_text(sid, "| v1.69.0 | Paul |") }
          cli("merge", home_path, copy_path).status.should eq(Burl::CLI::CONFLICTS)

          run = cli("conflicts", home_path)
          run.stdout.should contain(%(table cell Owner of row "v1.69.0", block))
          run.stdout.should contain("base   | burl-fb")
          run.stdout.should contain("mine   | Paul")
          run.stdout.should contain("theirs | lane-tbl")
        end
      end
    end

    # The `id` in the header is the argument `resolve` takes, so it has to
    # be readable back out of the listing by a script rather than only by
    # a person. This is the round trip, made without a database in between.
    it "prints an id the resolve verb accepts" do
      with_queued_conflict do |home_path, _, _|
        id = cli("conflicts", home_path).stdout.lines.first.split[1]
        cli("resolve", home_path, id, "mine").status.should eq(Burl::CLI::OK)
      end
    end

    it "gives a multi-line side one gutter per line" do
      with_fork do |home_path, copy_path, _|
        sid = reading(home_path) { |db| block_sid(db, "Alpha", 1) }
        editing(copy_path) { |_, _, blocks| blocks.set_text(sid, "THEIRS on the train") }
        # `set_text` keeps the block's identity, so one block now holds
        # two lines of text — the shape the listing has to lay out, and
        # one a body-level edit would never produce (`set_body` splits on
        # newlines and mints a block per line).
        editing(home_path) { |_, _, blocks| blocks.set_text(sid, "MINE at the desk\nand a second line") }
        cli("merge", home_path, copy_path).status.should eq(Burl::CLI::CONFLICTS)

        listing = cli("conflicts", home_path).stdout
        listing.should contain("  mine   | MINE at the desk\n         | and a second line\n")
      end
    end
  end

  describe "resolve" do
    it "keeps mine, retires the row, and exits 0 once the queue is drained" do
      with_queued_conflict do |home_path, _, _|
        id = reading(home_path) { |home| home.pending_conflicts.first.id }

        run = cli("resolve", home_path, id.to_s, "mine")
        run.status.should eq(Burl::CLI::OK)
        run.stdout.should contain("resolved conflict #{id} as mine")
        run.stdout.should contain("no conflicts")

        reading(home_path) do |home|
          home.pending_conflict_count.should eq(0)
          note_titled(home, "Alpha").body.should eq("one\nMINE at the desk\nthree")
        end
      end
    end

    it "takes theirs, writing the incoming text over the block" do
      with_queued_conflict do |home_path, _, _|
        id = reading(home_path) { |home| home.pending_conflicts.first.id }
        cli("resolve", home_path, id.to_s, "theirs").status.should eq(Burl::CLI::OK)
        reading(home_path) do |home|
          note_titled(home, "Alpha").body.should eq("one\nTHEIRS on the train\nthree")
        end
        File.exists?("#{home_path}-wal").should be_false
      end
    end

    it "exits 2 while rows are still queued, so a loop knows to come back" do
      with_fork do |home_path, copy_path, _|
        second = reading(home_path) { |db| block_sid(db, "Alpha", 1) }
        third = reading(home_path) { |db| block_sid(db, "Alpha", 2) }
        editing(copy_path) do |_, _, blocks|
          blocks.set_text(second, "THEIRS on the train (2)")
          blocks.set_text(third, "THEIRS on the train (3)")
        end
        editing(home_path) do |_, _, blocks|
          blocks.set_text(second, "MINE at the desk (2)")
          blocks.set_text(third, "MINE at the desk (3)")
        end
        cli("merge", home_path, copy_path).stdout.should contain("2 conflict(s) queued")

        ids = reading(home_path) { |home| home.pending_conflicts.map(&.id) }
        first = cli("resolve", home_path, ids[0].to_s, "mine")
        first.status.should eq(Burl::CLI::CONFLICTS)
        first.stdout.should contain("1 conflict(s) still queued")
        cli("resolve", home_path, ids[1].to_s, "mine").status.should eq(Burl::CLI::OK)
      end
    end

    # Both of these are shell typos, and neither should cost a file open —
    # which is why they are checked against a path that does not exist:
    # if the order ever inverted, `Database.open` would refuse first and
    # the message would name the wrong mistake.
    it "refuses a non-numeric id before touching the database" do
      run = cli("resolve", "/nonexistent/nowhere.burl", "seventeen", "mine")
      run.status.should eq(Burl::CLI::REFUSED)
      run.stderr.should contain("is not a conflict id")
    end

    it "refuses a side that is neither mine nor theirs" do
      run = cli("resolve", "/nonexistent/nowhere.burl", "1", "both")
      run.status.should eq(Burl::CLI::REFUSED)
      run.stderr.should contain("use mine or theirs")
    end

    it "refuses an id that names no unresolved row" do
      with_fork do |home_path, _, _|
        run = cli("resolve", home_path, "999", "mine")
        run.status.should eq(Burl::CLI::REFUSED)
        run.stderr.should contain("999")
        run.stdout.should be_empty
      end
    end
  end

  # The dry run. Split in two deliberately: the rendering is a pure
  # function of a `Report` and is specced by handing it ones built here —
  # including the shapes a fixture pair is tedious to manoeuvre into — and
  # the end-to-end example asserts the one property the verb exists to
  # keep, which is that it changes nothing.
  describe "report" do
    it "renders the changes, the counts, and says nothing was written" do
      report = Burl::Import::Report.new(
        copy_id: "8f2c1d34", base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [Burl::Import::NoteChange.new("n1" + "0" * 30, "Written on the road", "created")],
        blocks: [
          Burl::Import::BlockChange.new("n2" + "0" * 30, "Old idea", "b1" + "0" * 30,
            "merged", "(A) task +tag"),
          Burl::Import::BlockChange.new("n2" + "0" * 30, "Old idea", "b2" + "0" * 30,
            "conflict", "the incoming line"),
        ],
        conflict_count: 1)

      buffer = IO::Memory.new
      Burl::CLI.render_report(report, "home.burl", "copy.burl", buffer).should eq(Burl::CLI::CONFLICTS)
      text = buffer.to_s
      text.should contain("copy.burl -> home.burl")
      text.should contain("copy 8f2c1d34")
      text.should contain("created   Written on the road")
      text.should contain("conflict  Old idea / ")
      text.should contain("1 note change(s), 2 block change(s), 1 conflict(s)")
      text.should end_with("nothing was written\n")
    end

    # #430. Two hashes say what was diffed and not *why* that tree was
    # the answer, and a base chosen wrongly prints exactly what a base
    # chosen rightly prints. So the row that named it goes underneath —
    # and is omitted rather than printed empty when there is no row,
    # which is a `Report` built by hand and a base whose row has been
    # pruned since.
    it "430: names the row the base was discovered from, when there is one" do
      base = Burl::Import::Report.new(
        copy_id: nil, base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [Burl::Import::NoteChange.new("n1", "Written on the road", "created")],
        blocks: [] of Burl::Import::BlockChange,
        conflict_count: 0)

      named = IO::Memory.new
      Burl::CLI.render_report(
        base.copy_with(base_name: "checkpoint:9f1c", base_kind: "checkpoint",
          base_created_at: "2026-09-07T09:31:02.114Z"),
        "home.burl", "copy.burl", named)
      named.to_s.should contain(
        "from checkpoint:9f1c (checkpoint) at 2026-09-07T09:31:02.114Z")

      bare = IO::Memory.new
      Burl::CLI.render_report(base, "home.burl", "copy.burl", bare)
      bare.to_s.should_not contain("\n     from ")
    end
    # #195's shape of report: a source burl never stamped, whose base
    # was discovered from a root both files name. There is no id to
    # print, and printing an empty one would read as a bug — so the line
    # says how the base was arrived at instead.
    it "says where the base came from when the source carries no id" do
      report = Burl::Import::Report.new(
        copy_id: nil, base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [Burl::Import::NoteChange.new("n1", "Written on the road", "created")],
        blocks: [] of Burl::Import::BlockChange,
        conflict_count: 0)
      buffer = IO::Memory.new
      Burl::CLI.render_report(report, "home.burl", "copy.burl", buffer).should eq(Burl::CLI::OK)
      buffer.to_s.should contain("base discovered from a shared root")
      buffer.to_s.should_not contain("copy \n")
    end

    # ADR-0055 ruling 5: the CLI's preview is a preview too, so it prints
    # the count line the UI draws, under the counts, and none at zero.
    it "prints the attachment line under the counts, and none when nothing moves" do
      report = Burl::Import::Report.new(
        copy_id: nil, base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [Burl::Import::NoteChange.new("n1", "Written on the road", "created")],
        blocks: [] of Burl::Import::BlockChange,
        conflict_count: 0, attachment_count: 3, attachment_bytes: 12_i64 * 1024 * 1024)
      buffer = IO::Memory.new
      Burl::CLI.render_report(report, "home.burl", "copy.burl", buffer)
      buffer.to_s.should contain("1 note change(s), 0 block change(s), 0 conflict(s)\n" \
                                 "3 attachments, 12 MB\nnothing was written")

      none = IO::Memory.new
      Burl::CLI.render_report(report.copy_with(attachment_count: 0, attachment_bytes: 0_i64),
        "home.burl", "copy.burl", none)
      none.to_s.should_not contain("attachment")
    end

    # An attachment-only drain is not empty, so it reaches the counts
    # rather than "nothing would change".
    it "prints the attachment line for a drain that changes only an attachment" do
      report = Burl::Import::Report.new(
        copy_id: nil, base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [] of Burl::Import::NoteChange, blocks: [] of Burl::Import::BlockChange,
        conflict_count: 0, attachment_count: 1, attachment_bytes: 51_i64)
      buffer = IO::Memory.new
      Burl::CLI.render_report(report, "home.burl", "copy.burl", buffer)
      buffer.to_s.should_not contain("nothing would change")
      buffer.to_s.should contain("\n1 attachment, 51 B\n")
    end

    # So is a drain that changes only shaders or bindings.
    it "prints the decoration rows for a drain that changes nothing else" do
      report = Burl::Import::Report.new(
        copy_id: nil, base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [] of Burl::Import::NoteChange, blocks: [] of Burl::Import::BlockChange,
        conflict_count: 0, attachment_count: 0, attachment_bytes: 0_i64,
        decoration: ["drift changed"])
      report.empty?.should be_false
      buffer = IO::Memory.new
      Burl::CLI.render_report(report, "home.burl", "copy.burl", buffer)
      buffer.to_s.should_not contain("nothing would change")
      buffer.to_s.should contain("\n1 decoration change:\n  drift changed\n")
    end

    it "exits 0 when nothing it found would conflict" do
      report = Burl::Import::Report.new(
        copy_id: "c", base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [Burl::Import::NoteChange.new("n1", "Road", "created")],
        blocks: [] of Burl::Import::BlockChange,
        conflict_count: 0)
      Burl::CLI.render_report(report, "h", "c", IO::Memory.new).should eq(Burl::CLI::OK)
    end

    # A preview whose block text ran to two lines would otherwise emit two
    # rows for one change, which is the one thing a `while read` loop over
    # this listing cannot survive.
    it "flattens a multi-line preview onto the change's own line" do
      report = Burl::Import::Report.new(
        copy_id: "c", base_root: "a" * 64, theirs_root: "b" * 64,
        nothing_to_do: false, detail: nil,
        notes: [] of Burl::Import::NoteChange,
        blocks: [Burl::Import::BlockChange.new("n", "Note", "b", "added", "first\nsecond")],
        conflict_count: 0)
      buffer = IO::Memory.new
      Burl::CLI.render_report(report, "h", "c", buffer)
      buffer.to_s.should contain("first second")
      buffer.to_s.lines.count { |line| line.starts_with?("  added") }.should eq(1)
    end

    it "names the import that consumed an unmoved copy" do
      report = Burl::Import::Report.new(
        copy_id: "c", base_root: "a" * 64, theirs_root: "a" * 64,
        nothing_to_do: true, detail: "import 8f2c consumed it at 2026-08-23",
        notes: [] of Burl::Import::NoteChange,
        blocks: [] of Burl::Import::BlockChange,
        conflict_count: 0)
      buffer = IO::Memory.new
      Burl::CLI.render_report(report, "h", "c", buffer).should eq(Burl::CLI::OK)
      buffer.to_s.should eq("nothing to do: import 8f2c consumed it at 2026-08-23\n")
    end

    it "writes to neither database" do
      with_fork do |home_path, copy_path, copy_id|
        editing(copy_path) do |_, notes, _|
          notes.create(nil, "Written on the road", body: "only the copy has this")
        end

        before_copy = Digest::SHA256.hexdigest(File.read(copy_path))
        before = reading(home_path) do |home|
          {home.merkle.root_hash, home.pending_conflict_count,
           home.db.scalar("SELECT COUNT(*) FROM imports").as(Int64),
           home.db.scalar(
             "SELECT COUNT(*) FROM published_copies WHERE copy_id = :id AND consumed_at IS NOT NULL",
             copy_id).as(Int64)}
        end

        run = cli("report", home_path, copy_path)
        run.stderr.should be_empty
        run.stdout.should_not be_empty
        [Burl::CLI::OK, Burl::CLI::CONFLICTS].should contain(run.status)

        # The copy is checked byte-for-byte and home semantically: a
        # `merge` writes a `consumed_at` back onto the copy
        # (`Import.record_consumption_on_copy`), so the copy's own bytes
        # are the sharpest available statement that this verb is not that
        # one. Home cannot be hashed the same way — opening a `.burl` at
        # all can rewrite its lean tail — so what is asserted there is
        # every trace an import leaves.
        Digest::SHA256.hexdigest(File.read(copy_path)).should eq(before_copy)
        reading(home_path) do |home|
          {home.merkle.root_hash, home.pending_conflict_count,
           home.db.scalar("SELECT COUNT(*) FROM imports").as(Int64),
           home.db.scalar(
             "SELECT COUNT(*) FROM published_copies WHERE copy_id = :id AND consumed_at IS NOT NULL",
             copy_id).as(Int64)}.should eq(before)
        end
      end
    end

    # Plan 285 backlog, "`burl-backend report` migrates and saves an
    # older-schema PATH": home one schema behind this build, with three
    # checkpoints from the same day three days ago. Opening it to write
    # would migrate it and save, and the save would thin those
    # checkpoints to one. Asserted byte for byte, so either write is red.
    it "leaves an older-schema PATH byte-identical" do
      with_scratch_path do |home_path|
        with_scratch_path do |copy_path|
          home = Burl::Database.create(home_path)
          notes = Burl::Notes.new(home.db)
          note = notes.create(nil, "Alpha", body: "one")
          notes.set_body(note.id, "two")
          notes.set_body(note.id, "three")
          home.save
          home.publish_copy_to(copy_path)
          home.close
          editing(copy_path) do |_, copy_notes, _|
            copy_notes.create(nil, "Written on the road", body: "only the copy has this")
          end

          DB.open("sqlite3://#{home_path}") do |raw|
            raw.exec "UPDATE merkle_roots SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-3 days', '-' || rowid || ' minutes') " \
                     "WHERE kind = 'checkpoint'"
            raw.exec "DROP TABLE note_seen"
            raw.exec "DROP TABLE note_seen_baseline"
            raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
          end
          checkpoints = ->(file : String) do
            DB.open("sqlite3://#{file}") do |raw|
              raw.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'checkpoint'").as(Int64)
            end
          end
          seeded = checkpoints.call(home_path)
          seeded.should be >= 3
          before = File.read(home_path)
          before_copy = File.read(copy_path)

          run = cli("report", home_path, copy_path)
          run.stderr.should be_empty
          [Burl::CLI::OK, Burl::CLI::CONFLICTS].should contain(run.status)
          run.stdout.should contain("Written on the road")

          checkpoints.call(home_path).should eq(seeded)
          DB.open("sqlite3://#{home_path}") do |raw|
            raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION - 1)
          end
          (File.read(home_path) == before).should be_true
          (File.read(copy_path) == before_copy).should be_true
        end
      end
    end

    # A PATH a crash left with committed frames in its -wal and nothing
    # holding it open. A read-write reader is then the last connection,
    # and SQLite checkpoints on its close, rewriting PATH. The fixture
    # copies a live file and its -wal while a Database still holds them,
    # so the pair has frames no connection will ever backfill.
    it "leaves a PATH with crash-left WAL frames byte-identical" do
      with_scratch_path do |live|
        with_scratch_path do |home_path|
          with_scratch_path do |copy_path|
            db = Burl::Database.create(live)
            Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
            db.save
            db.publish_copy_to(copy_path)
            Burl::Notes.new(db.db).create(nil, "Crash", body: "only in the WAL")
            File.copy(live, home_path)
            File.copy("#{live}-wal", "#{home_path}-wal")
            db.close
            begin
              File.size("#{home_path}-wal").should be > 0
              before = File.read(home_path)
              before_wal = File.read("#{home_path}-wal")

              run = cli("report", home_path, copy_path)
              run.stderr.should be_empty
              [Burl::CLI::OK, Burl::CLI::CONFLICTS].should contain(run.status)

              (File.read(home_path) == before).should be_true
              (File.read("#{home_path}-wal") == before_wal).should be_true
            ensure
              {"-wal", "-shm"}.each { |suffix| File.delete?(home_path + suffix) }
            end
          end
        end
      end
    end
  end

  # --- copies / forget: the fork-pin lifecycle -------------------------
  #
  # ADR-0026 asks who retires a fork pin and leaves it open. Nothing did,
  # which is why these two verbs exist: a pin is a root, a root keeps a
  # whole tree reachable, and `garbage_bytes` reports none of it because
  # reachable is the definition of not-garbage.
  describe "copies and forget" do
    it "lists a published copy and says what pinning it costs" do
      with_fork do |home_path, _, copy_id|
        run = cli("copies", home_path)
        run.status.should eq(0)
        run.stdout.should contain(copy_id)
        run.stdout.should contain("never drained")
        run.stdout.should contain("cannot free")
        # A Save As copy is the whole notebook, not a fork of one note.
        run.stdout.should_not contain("fork of")
      end
    end

    it "says so plainly when there are none" do
      with_scratch_path do |path|
        Burl::Database.create(path).close
        run = cli("copies", path)
        run.status.should eq(0)
        run.stdout.should contain("no published copies")
      end
    end

    # The copy has to have actually moved. A drain of a copy that has not
    # is `nothing_to_do` and deliberately records nothing, so a fixture
    # that skipped the edit would be asserting "drained" against a merge
    # that never happened — which is how the first draft of this example
    # managed to fail for the right reason and pass for the wrong one.
    it "reports a drained copy as drained" do
      with_fork do |home_path, copy_path, _|
        editing(copy_path) do |_, notes, _|
          notes.create(nil, "Written on the road", body: "only the laptop has this")
        end
        cli("merge", home_path, copy_path).status.should eq(0)
        cli("copies", home_path).stdout.should contain("drained ")
      end
    end

    # The point of the verb: the pin goes, and what it was holding
    # becomes ordinary garbage that `#compact!` can free. Before this,
    # those objects could never *become* garbage.
    it "releases the pin and lets the tree it held become collectable" do
      with_fork do |home_path, _, copy_id|
        reading(home_path) do |home|
          home.merkle.root_hash_named("fork:#{copy_id}").should_not be_nil
        end

        run = cli("forget", home_path, copy_id)
        run.status.should eq(0)
        run.stdout.should contain("nothing here holds its fork tree")

        reading(home_path) do |home|
          home.merkle.root_hash_named("fork:#{copy_id}").should be_nil
          home.published_copies.should be_empty
        end
      end
    end

    # Forgetting is not reversible, and the refusal a later drain gets is
    # the same one a stranger's file gets -- which is honest, because
    # after this it *is* one.
    #
    # #195 narrowed what the verb can promise, and this says so rather
    # than papering over it. Reach is a property of the two stores'
    # roots now, not of `published_copies`, so `forget` drops the stamp
    # and releases the pin -- it cannot un-share a tree something else
    # still names. **Home edits here for exactly that reason:** with home
    # still sitting on the tree it forked at, its own live root names it,
    # and the drain stays discoverable however thoroughly the
    # bookkeeping was dropped. That case is a pure fast-forward of the
    # copy's work onto an unchanged home, which is hard to call the
    # accident the warning is about; the accident is draining a stale
    # stick onto a database that has moved on, and moving on is what
    # takes the last name off the fork tree.
    it "still drains through the checkpoint tier once home has moved off the fork tree (#195)" do
      # Before ticket #195 this was exactly the gap ADR-0026's amendment
      # named and left open: forgetting drops the sync pin, and a
      # divergence of pure edits and creates -- no deletes on either
      # side -- named nothing new for `discover_base` to fall back to,
      # so the drain refused with "no common root" even though both
      # stores still held the fork tree as garbage. Every save now
      # checkpoints the live root unconditionally (`Merkle#publish_root!`),
      # so the pre-fork state stays *named* on both sides regardless of
      # the pin, and the drain finds it instead of refusing.
      with_fork do |home_path, copy_path, copy_id|
        editing(copy_path) do |_, notes, _|
          notes.create(nil, "Written on the road", body: "only the laptop has this")
        end
        editing(home_path) do |_, notes, _|
          notes.create(nil, "Written at the desk", body: "only home has this")
        end
        cli("forget", home_path, copy_id).status.should eq(0)

        run = cli("merge", home_path, copy_path)
        run.status.should eq(Burl::CLI::OK)

        # Both sides' work landed, with nothing to conflict over -- two
        # different notes, created independently.
        reading(home_path) do |home|
          note_titled(home, "Written on the road").body.should eq("only the laptop has this")
          note_titled(home, "Written at the desk").body.should eq("only home has this")
        end
      end
    end

    it "refuses an id it never published, and points at the listing" do
      with_fork do |home_path, _, _|
        run = cli("forget", home_path, "0123456789abcdef0123456789abcdef")
        run.status.should eq(1)
        run.stderr.should contain("no published copy")
        run.stderr.should contain("burl-backend copies")
      end
    end

    # Plan 412 F2, Paul's ruling on item 2 ("Command line only"): a fork's
    # line names the note it was forked from, so a record whose file never
    # came back can be told apart and forgotten from here.
    describe "a fork's record" do
      # Renamed at home after the fork, so home's title and the fork's
      # differ and the line can only be naming it from home.
      it "names the note the fork was forked from, as home calls it now" do
        with_scratch_path do |home_path|
          with_scratch_path do |fork_path|
            home = Burl::Database.create(home_path)
            begin
              notes = Burl::Notes.new(home.db)
              plan = notes.create(nil, "Plan", body: "plan line")
              home.save
              Burl::Fork.write!(home, plan.id, fork_path)
              notes.rename(plan.id, "Plan, renamed at home")
              home.save
            ensure
              home.close
            end
            stdout = cli("copies", home_path).stdout
            stdout.should contain(%(fork of "Plan, renamed at home"))
            stdout.should_not contain("not in this notebook now")
          end
        end
      end

      it "names it from the fork, and says so, when home no longer has the note" do
        with_scratch_path do |home_path|
          with_scratch_path do |fork_path|
            home = Burl::Database.create(home_path)
            begin
              notes = Burl::Notes.new(home.db)
              plan = notes.create(nil, "Plan", body: "plan line")
              home.save
              Burl::Fork.write!(home, plan.id, fork_path)
              notes.delete(plan.id)
              home.save
            ensure
              home.close
            end
            cli("copies", home_path).stdout.should contain(%(fork of "Plan" (not in this notebook now)))
          end
        end
      end

      # burl-support on 15bb800c: a drain moves home's pin to the tree it
      # read, so the tree the fork was written as is held by nothing, and
      # `compact!` frees it. The record still names its fork, read off
      # the pin. The fork also moved Plan under a note of its own and home
      # deleted Plan, so the name comes from deep in the pinned tree.
      it "still names a drained fork after compaction, from the tree its pin holds" do
        with_scratch_path do |home_path|
          with_scratch_path do |fork_path|
            home = Burl::Database.create(home_path)
            begin
              notes = Burl::Notes.new(home.db)
              plan = notes.create(nil, "Plan", body: "plan line")
              home.save
              written = Burl::Fork.write!(home, plan.id, fork_path)

              fork = Burl::Database.open(fork_path)
              begin
                fork_notes = Burl::Notes.new(fork.db)
                folder = fork_notes.create(nil, "Fork's own folder", body: "made in the fork")
                fork_plan = fork_notes.all.find! { |n| n.title == "Plan" }
                fork_notes.move(fork_plan.id, folder.id, fork_notes.next_sort_key(folder.id))
                fork.save
              ensure
                fork.close
              end
              notes.delete(plan.id)
              home.save
              home.import_from!(fork_path)
              # The drain pins the tree the fork was written as since F2b;
              # a home before F2b did not, and that is the case here.
              home.merkle.unpin!("fork-written:#{written.copy_id}")
              home.save
              home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
                checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
              # The fixture fired: the tree the fork was written as is gone.
              home.db.query_one?("SELECT 1 FROM objects WHERE hash = :h", Burl::Merkle.bin(written.root), as: Int64).should be_nil
            ensure
              home.close
            end
            cli("copies", home_path).stdout.should contain(%(fork of "Plan" (not in this notebook now)))
          end
        end
      end
    end
  end
end

# The `snapshot` verb (#333, ADR-0037). Its own `describe` rather than
# lines inside the reintegration ones, because it is the only verb here
# that *writes a file* and every example is about what landed on disk.
describe Burl::CLI do
  describe "snapshot" do
    it "writes a whole .burl and reports no attachment work when asked for one" do
      with_scratch_path do |path|
        with_scratch_path do |destination|
          db = Burl::Database.create(path)
          Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
          db.save
          db.close

          run = cli("snapshot", path, destination)
          run.status.should eq(Burl::CLI::OK)
          File.exists?(destination).should be_true

          reported = JSON.parse(run.stdout)
          reported["snapshot"].as_s.should eq(destination)
          reported["bytes"].as_i64.should eq(File.size(destination))
          # Null rather than a report of zeroes: nothing was stripped
          # because nothing was asked for, and a zeroed report would read
          # as "there were no attachments".
          reported["attachments"].raw.should be_nil
        end
      end
    end

    it "leaves the attachment bytes behind and says what that cost" do
      with_scratch_path do |path|
        with_scratch_path do |destination|
          db = Burl::Database.create(path)
          note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
          # Incompressible on purpose: a highly compressible attachment can
          # strip to a file that is not measurably smaller, because what
          # leaves is `length(data)` -- a few hundred bytes -- and the
          # handle rows it is replaced by cost pages of their own.
          random = Random.new(99)
          Burl::Attachments.new(db.db).add(note.id, "blob.bin", Bytes.new(200_000) { random.rand(256).to_u8 })
          db.save
          before = File.size(path)
          db.close

          run = cli("snapshot", path, destination, "--without-attachments=true")
          run.status.should eq(Burl::CLI::OK)

          reported = JSON.parse(run.stdout)["attachments"]
          reported["attachments"].as_i.should eq(1)
          reported["handles"].as_i.should eq(1)
          reported["collapsed"].as_i.should eq(0)
          reported["bytes_named"].as_i64.should eq(200_000)
          reported["bytes_left_behind"].as_i64.should be > 0

          # The source is untouched, which is the promise, and the
          # snapshot is smaller, which is the point.
          File.size(path).should eq(before)
          File.size(destination).should be < before
        end
      end
    end

    # #420: a shortcut is a path on this machine, so the copy has a row
    # that can never open. Every snapshot counts them, stripped or not,
    # and says what they are when there are any.
    {false, true}.each do |without|
      it "counts shortcuts and says they do not travel (#{without ? "stripped" : "whole"})" do
        with_scratch_path do |path|
          with_scratch_path do |destination|
            db = Burl::Database.create(path)
            note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
            Burl::Attachments.new(db.db).add_shortcut(note.id, "/home/somebody/talk.pdf")
            db.save
            db.close

            run = without ? cli("snapshot", path, destination, "--without-attachments=true") : cli("snapshot", path, destination)
            run.status.should eq(Burl::CLI::OK)

            reported = JSON.parse(run.stdout)
            reported["shortcuts"].as_i.should eq(1)
            reported["shortcuts_note"].as_s.should eq("1 shortcut points at a file on this machine and does not travel with the copy")
            reported["attachments"]["shortcuts"].as_i.should eq(1) if without
          end
        end
      end
    end

    it "says nothing about shortcuts when there are none" do
      with_scratch_path do |path|
        with_scratch_path do |destination|
          db = Burl::Database.create(path)
          Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
          db.save
          db.close

          reported = JSON.parse(cli("snapshot", path, destination).stdout)
          reported["shortcuts"].as_i.should eq(0)
          reported["shortcuts_note"]?.should be_nil
        end
      end
    end

    # #433: a snapshot carries both conflict queues, so it says so in
    # `Serve.carries`' words -- the clause `burl-backend serve` prints.
    # Three rows across the two queues, so a count of either queue alone
    # (2 or 1) cannot pass. Shortcuts keep their own `shortcuts_note`.
    {false, true}.each do |without|
      it "says how many open conflicts the copy includes (#{without ? "stripped" : "whole"})" do
        with_scratch_path do |path|
          with_scratch_path do |destination|
            db = Burl::Database.create(path)
            note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
            line = Burl::Blocks.new(db.db).of(note.id).first.stable_id
            db.db.exec "INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) " \
                       "VALUES ('spec-433', 'git', x'00', x'00', x'00')"
            {"spec-433-1", "spec-433-2"}.each do |block|
              db.db.exec "INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) " \
                         "VALUES ('spec-433', ?, ?, x'00')", note.stable_id, block
            end
            db.db.exec "INSERT INTO write_conflicts (note_stable_id, block_stable_id, theirs_text) " \
                       "VALUES (?, ?, 'theirs')", note.stable_id, line
            Burl::Serve.carry_counts(db).should eq({3, 0})
            db.save
            db.close

            run = without ? cli("snapshot", path, destination, "--without-attachments=true") : cli("snapshot", path, destination)
            run.status.should eq(Burl::CLI::OK)

            reported = JSON.parse(run.stdout)
            reported["conflicts_note"].as_s.should eq("a copy includes 3 open conflicts")
          end
        end
      end
    end

    # Rows that exist and must not count: a resolved import conflict and
    # a write conflict on a line that is gone. Counting rows instead of
    # open conflicts turns this red.
    it "says nothing about conflicts when there are none open" do
      with_scratch_path do |path|
        with_scratch_path do |destination|
          db = Burl::Database.create(path)
          note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
          Burl::Attachments.new(db.db).add_shortcut(note.id, "/home/somebody/talk.pdf")
          db.db.exec "INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) " \
                     "VALUES ('spec-433', 'git', x'00', x'00', x'00')"
          db.db.exec "INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash, resolved_at, resolution) " \
                     "VALUES ('spec-433', ?, 'spec-433-1', x'00', '2026-10-16T00:00:00.000Z', 'mine')", note.stable_id
          db.db.exec "INSERT INTO write_conflicts (note_stable_id, block_stable_id, theirs_text) " \
                     "VALUES (?, 'spec-433-gone', 'theirs')", note.stable_id
          db.db.scalar("SELECT (SELECT count(*) FROM merge_conflicts) + (SELECT count(*) FROM write_conflicts)").should eq(2)
          db.save
          db.close

          reported = JSON.parse(cli("snapshot", path, destination).stdout)
          reported["conflicts_note"]?.should be_nil
          # Nothing else is new either: the keys a snapshot printed
          # before #433, and no more.
          reported.as_h.keys.sort.should eq(%w[attachments bytes shortcuts shortcuts_note snapshot source])
        end
      end
    end

    it "refuses a destination that already exists, before writing anything" do
      with_scratch_path do |path|
        with_scratch_path do |destination|
          db = Burl::Database.create(path)
          db.save
          db.close
          File.write(destination, "not a burl")

          run = cli("snapshot", path, destination)
          run.status.should eq(Burl::CLI::REFUSED)
          run.stderr.should contain("already exists")
          # `rename(2)` clobbers unconditionally, so the refusal has to
          # come before the publish rather than out of it.
          File.read(destination).should eq("not a burl")
        end
      end
    end

    # Plan 285 backlog, "`burl-backend snapshot` migrates its source": a
    # file one schema behind this build, with three checkpoints from the
    # same day three days ago. Opening it to write would migrate it to
    # the current schema and save, and the save would thin those three
    # checkpoints to one. Asserted byte for byte, so either write is red.
    {false, true}.each do |without|
      it "leaves an older-schema source byte-identical (#{without ? "stripped" : "whole"})" do
        with_scratch_path do |path|
          with_scratch_path do |destination|
            db = Burl::Database.create(path)
            notes = Burl::Notes.new(db.db)
            note = notes.create(nil, "Alpha", body: "one")
            notes.set_body(note.id, "two")
            notes.set_body(note.id, "three")
            db.save
            db.close

            DB.open("sqlite3://#{path}") do |raw|
              raw.exec "UPDATE merkle_roots SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-3 days', '-' || rowid || ' minutes') " \
                       "WHERE kind = 'checkpoint'"
              raw.exec "DROP TABLE note_seen"
              raw.exec "DROP TABLE note_seen_baseline"
              raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
            end
            checkpoints = ->(file : String) do
              DB.open("sqlite3://#{file}") do |raw|
                raw.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'checkpoint'").as(Int64)
              end
            end
            seeded = checkpoints.call(path)
            seeded.should be >= 3
            before = File.read(path)

            run = without ? cli("snapshot", path, destination, "--without-attachments=true") : cli("snapshot", path, destination)
            run.status.should eq(Burl::CLI::OK)

            checkpoints.call(path).should eq(seeded)
            DB.open("sqlite3://#{path}") do |raw|
              raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION - 1)
            end
            (File.read(path) == before).should be_true
          end
        end
      end
    end

    # A source a crash left with committed frames in its -wal and nothing
    # holding it open. A read-write reader is then the last connection,
    # and SQLite checkpoints on its close: PATH is rewritten and truncated
    # to page_count * page_size, which cuts the zip tail off the `.burl`.
    # The fixture copies a live file and its -wal while a Database still
    # holds them, so the pair has frames no connection will ever backfill.
    {false, true}.each do |without|
      it "leaves a source with crash-left WAL frames byte-identical, and copies the frames (#{without ? "stripped" : "whole"})" do
        with_scratch_path do |live|
          with_scratch_path do |path|
            with_scratch_path do |destination|
              db = Burl::Database.create(live)
              Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
              db.save
              Burl::Notes.new(db.db).create(nil, "Crash", body: "only in the WAL")
              File.copy(live, path)
              File.copy("#{live}-wal", "#{path}-wal")
              db.close
              begin
                File.size("#{path}-wal").should be > 0
                before = File.read(path)

                run = without ? cli("snapshot", path, destination, "--without-attachments=true") : cli("snapshot", path, destination)
                run.status.should eq(Burl::CLI::OK)

                (File.read(path) == before).should be_true
                DB.open("sqlite3://#{destination}?mode=ro") do |copy|
                  copy.scalar("SELECT count(*) FROM notes WHERE title = 'Crash'").as(Int64).should eq(1)
                end
              ensure
                {path, destination}.each do |file|
                  {"-wal", "-shm"}.each { |suffix| File.delete?(file + suffix) }
                end
              end
            end
          end
        end
      end
    end

    # The oldest schema burl has read (`schema_v0.sql`, migrate_spec's
    # fixture): the copy's strip and tail steps read only tables and
    # columns that schema already has, so a snapshot of it works and the
    # source keeps its version.
    {false, true}.each do |without|
      it "copies a schema-0 file as it stands (#{without ? "stripped" : "whole"})" do
        with_scratch_path do |path|
          with_scratch_path do |destination|
            replay_sql_script(CLI_SPEC_SCHEMA_V0_SQL, into: path)
            DB.open("sqlite3://#{path}") do |raw|
              raw.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 1.0, 'Welcome', 'Start here')"
            end
            before = File.read(path)

            run = without ? cli("snapshot", path, destination, "--without-attachments=true") : cli("snapshot", path, destination)
            run.status.should eq(Burl::CLI::OK)

            (File.read(path) == before).should be_true
            DB.open("sqlite3://#{destination}?mode=ro") do |copy|
              copy.scalar("PRAGMA user_version").as(Int64).should eq(0)
              copy.scalar("SELECT title FROM notes").should eq("Welcome")
            end
            {path, destination}.each do |file|
              {"-wal", "-shm"}.each { |suffix| File.delete?(file + suffix) }
            end
          end
        end
      end
    end

    it "refuses a bare switch, because every flag here takes a value" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        db.save
        db.close

        run = cli("snapshot", path, "#{path}.out", "--without-attachments")
        run.status.should eq(Burl::CLI::REFUSED)
        run.stderr.should contain("takes a value")
        File.exists?("#{path}.out").should be_false
      end
    end
  end
end

# Plan 285 (lane-busywrites, 2026-10-07): a guidance write from the CLI
# while another connection holds the write lock. The open itself needs
# the lock (`Database::OpenBusy`, after busy_timeout), so that is the arm
# a held lock reaches; it refuses in one line on stderr, with
# a non-zero status and nothing on stdout, like every other refusal this
# surface makes, rather than an unhandled exception and a backtrace.
describe "burl-backend guidance under a held write lock (plan 285)" do
  {% for verb in %w(accept unaccept stop unstop) %}
    it "refuses {{verb.id}} in one line and a non-zero status" do
      with_short_busy_timeout do
        with_scratch_path do |path|
          db = Burl::Database.create(path)
          note = Burl::Notes.new(db.db).create(nil, "Guided", "body")
          Burl::Guidance.new(db.db).set(note.id, ["a rule"])
          db.save
          db.close
          holder = Burl::Database.open(path)
          holder.db.exec "BEGIN IMMEDIATE"
          begin
            run = cli("guidance", path, note.id.to_s, {{verb}})
            run.status.should_not eq(0)
            run.stdout.should eq("")
            run.stderr.lines.size.should eq(1)
            run.stderr.should contain("is busy")
          ensure
            holder.db.exec "ROLLBACK"
            holder.close
          end
        end
      end
    end
  {% end %}
end

# Plan 285 backlog (burl-ff, read while breaking lane-reportro): report
# and snapshot open PATH with `Database.open_reader`, which does not turn
# SQLITE_BUSY into `Database::OpenBusy` as `Database.open` does: without
# `CLI.with_source`'s conversion a busy PATH ends in a backtrace. Each
# arm wants what every other refusal on this surface gives: one line on
# stderr naming PATH, a non-zero status and nothing on stdout. Then, with
# the hold released, the same verb runs, so the refusal was the hold's
# and not the fixture's.
private def expect_busy_line(run, path : String) : Nil
  run.status.should eq(Burl::CLI::REFUSED)
  run.stdout.should eq("")
  run.stderr.lines.size.should eq(1)
  run.stderr.should contain(path)
  run.stderr.should contain("is busy")
  # These verbs did open PATH; it was the read that waited out the lock.
  # So the line says what to do, not that the file was never opened.
  run.stderr.should contain("try again")
  run.stderr.should_not contain("not opened")
end

# A reader is blocked only by a writer that has the file exclusively,
# which in WAL mode never happens: so PATH is put back in a rollback
# journal, as open_busy_spec's #578 arm does, and held with
# `BEGIN EXCLUSIVE` while the block runs.
private def holding_exclusive(path : String, &)
  uri = "sqlite3://#{URI.encode_path(File.expand_path(path))}"
  DB.open(uri) { |db| db.exec "PRAGMA journal_mode=DELETE" }
  DB.open(uri) { |db| db.scalar("PRAGMA journal_mode").should eq("delete") }
  DB.open(uri) do |holder|
    holder.using_connection do |conn|
      conn.exec "BEGIN EXCLUSIVE"
      begin
        yield
      ensure
        conn.exec "ROLLBACK"
      end
    end
  end
end

describe "report and snapshot on a busy PATH (plan 285, lane-busyline)" do
  it "report refuses in one line naming PATH" do
    with_short_busy_timeout do
      with_fork do |home_path, copy_path, _|
        holding_exclusive(home_path) do
          expect_busy_line(cli("report", home_path, copy_path), home_path)
        end
        [Burl::CLI::OK, Burl::CLI::CONFLICTS].should contain(cli("report", home_path, copy_path).status)
      end
    end
  end

  it "snapshot refuses in one line naming PATH, and writes no copy" do
    with_short_busy_timeout do
      with_fork do |home_path, _, _|
        with_scratch_path do |destination|
          holding_exclusive(home_path) do
            expect_busy_line(cli("snapshot", home_path, destination), home_path)
          end
          File.exists?(destination).should be_false
          cli("snapshot", home_path, destination).status.should eq(Burl::CLI::OK)
        end
      end
    end
  end
end

# Plan 285 Backlog, "a read-only `Database` open". report and snapshot
# opened PATH read-write, with `query_only` off for `VACUUM INTO`, so a
# write through that handle committed: measured on ac839e92, an INSERT
# succeeded and its frame stayed in `-wal`, where the next ordinary open
# adopted it, while the main file stayed byte-identical. The byte-identical
# specs above could not see it.
describe "Burl::CLI.open_source" do
  it "is the handle report and snapshot open, and it refuses a write but still copies" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Kept", "body")
      db.save
      path = db.path
      db.close
      before = File.read(path).to_slice.dup
      copy = "#{path}.copy"

      source = Burl::CLI.open_source(path)
      begin
        expect_raises(SQLite3::Exception, "attempt to write a readonly database") do
          source.db.exec("INSERT INTO notes (title, body, sort_key, stable_id, format) " \
                         "VALUES ('Written', '', 'z', 'deadbeefdeadbeefdeadbeefdeadbeef', 'markdown')")
        end
        source.db.exec("VACUUM INTO '#{copy}'")
      ensure
        source.close
      end

      File.exists?(copy).should be_true
      File.read(path).to_slice.should eq(before)
      reopened = Burl::Database.open(path)
      begin
        reopened.db.scalar("SELECT COUNT(*) FROM notes WHERE title = 'Written'").should eq(0)
      ensure
        reopened.close
      end
      File.delete(copy)
    end
  end
end

# A PATH that a program stopped writing mid-transaction, in a rollback
# journal: a hot `-journal` beside it, and nobody holding a lock. It is
# made by copying PATH and its `-journal` while a writer's transaction is
# open, then rolling the writer back. `cache_size` is small so the
# transaction spills: the journal is synced and dirty pages reach PATH, so
# the copy differs from PATH at rest and recovering it rewrites the copy.
# Without the spill the journal's record count stays 0 and recovery would
# put nothing back, and the byte-identical assert below could not fail.
private def with_hot_journal(home_path : String, &)
  uri = "sqlite3://#{URI.encode_path(File.expand_path(home_path))}"
  DB.open(uri) { |db| db.exec "PRAGMA journal_mode=DELETE" }
  with_scratch_path do |hot_path|
    DB.open(uri) do |writer|
      writer.using_connection do |conn|
        conn.exec "PRAGMA cache_size=2"
        conn.exec "BEGIN IMMEDIATE"
        begin
          conn.exec "CREATE TABLE stopped_midway (x BLOB)"
          conn.exec "WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 64) " \
                    "INSERT INTO stopped_midway SELECT randomblob(4000) FROM c"
          File.copy(home_path, hot_path)
          File.copy("#{home_path}-journal", "#{hot_path}-journal")
        ensure
          conn.exec "ROLLBACK"
        end
      end
    end
    # The fixture fired: a journal with pages in it, and a PATH the spill
    # changed, so a recovery has something to put back.
    File.size("#{hot_path}-journal").should be > 4096
    File.read(hot_path).should_not eq(File.read(home_path))
    yield hot_path
  end
end

private def expect_hot_journal_line(run, path : String) : Nil
  run.status.should eq(Burl::CLI::REFUSED)
  run.stdout.should eq("")
  run.stderr.lines.size.should eq(1)
  run.stderr.should contain(path)
  run.stderr.should contain("unfinished transaction")
  run.stderr.should contain("open it in burl")
end

# R1, burl-p0-support's break pass on lane-readonlyopen. A READONLY handle
# cannot roll back a hot journal, so SQLite refuses even a SELECT. The
# read-write open this lane replaced rolled it back silently, which wrote
# PATH. Ruled by the coordinator: stay read-only, refuse in one line,
# never recover. Run through `CLI.run`, not `CLI.open_source`, so a
# `with_source` that stopped opening read-only goes red here too (R2).
describe "report and snapshot on a PATH with a hot journal (plan 285, lane-readonlyopen)" do
  # PATH is asserted before the line: never writing it is the promise, and
  # a handle that recovered the journal would go on to succeed, so the
  # status would hide which promise broke.
  it "report leaves PATH and its journal alone, and refuses in one line naming PATH" do
    with_fork do |home_path, copy_path, _|
      with_hot_journal(home_path) do |hot_path|
        before = File.read(hot_path).to_slice.dup
        journal = File.read("#{hot_path}-journal").to_slice.dup
        run = cli("report", hot_path, copy_path)
        File.read(hot_path).to_slice.should eq(before)
        File.read("#{hot_path}-journal").to_slice.should eq(journal)
        expect_hot_journal_line(run, hot_path)
      end
    end
  end

  it "snapshot leaves PATH and its journal alone, writes no copy, and refuses in one line naming PATH" do
    with_fork do |home_path, _, _|
      with_hot_journal(home_path) do |hot_path|
        with_scratch_path do |destination|
          before = File.read(hot_path).to_slice.dup
          journal = File.read("#{hot_path}-journal").to_slice.dup
          run = cli("snapshot", hot_path, destination)
          File.read(hot_path).to_slice.should eq(before)
          File.read("#{hot_path}-journal").to_slice.should eq(journal)
          File.exists?(destination).should be_false
          expect_hot_journal_line(run, hot_path)
        end
      end
    end
  end
end

# A WAL notebook with no `-wal` or `-shm`, alone in a folder made
# read-only: SQLite must create those to read it, even through a
# read-only handle, and cannot (SQLITE_READONLY_DIRECTORY, 1544). With
# `stale_journal` a 4096-byte zeroed `-journal` sits beside it too, which
# is not a hot journal: its first byte is 0, and PATH is not in rollback
# mode. Before D1 that file was what decided "hot journal".
private def with_read_only_folder(home_path : String, stale_journal : Bool, &)
  with_scratch_path do |folder|
    Dir.mkdir(folder)
    path = File.join(folder, "notebook.burl")
    File.copy(home_path, path)
    File.write("#{path}-journal", Bytes.new(4096)) if stale_journal
    File.chmod(folder, 0o555)
    begin
      # The fixture fired: the folder refuses writes, PATH is in WAL mode
      # (header bytes 18 and 19 are 2), and it has no sidecars.
      File::Info.writable?(folder).should be_false
      File.read(path).to_slice[18, 2].should eq(Bytes[2, 2])
      File.exists?("#{path}-wal").should be_false
      File.exists?("#{path}-shm").should be_false
      File.exists?("#{path}-journal").should eq(stale_journal)
      yield path
    ensure
      File.chmod(folder, 0o755)
      FileUtils.rm_rf(folder)
    end
  end
end

private def expect_read_only_folder_line(run, path : String) : Nil
  run.status.should eq(Burl::CLI::REFUSED)
  run.stdout.should eq("")
  run.stderr.lines.size.should eq(1)
  run.stderr.should contain(path)
  run.stderr.should contain("folder holding it is not writable")
  run.stderr.should_not contain("unfinished transaction")
end

# D1, burl-p0-support's delta pass on 94f74413: "hot journal" was decided
# by finding a non-empty `-journal`, so a stale one beside a WAL notebook
# in a read-only folder was reported as an unfinished transaction, and
# "open it in burl" would not have helped. SQLite's extended code says
# which it is, and the folder gets its own line (ruled in by the
# coordinator) in place of a raw `SQLite3::Exception`.
describe "report and snapshot on a WAL PATH in a read-only folder (plan 285, lane-readonlyopen)" do
  it "report says the folder is the problem" do
    with_fork do |home_path, copy_path, _|
      with_read_only_folder(home_path, stale_journal: false) do |path|
        before = File.read(path).to_slice.dup
        run = cli("report", path, copy_path)
        File.read(path).to_slice.should eq(before)
        expect_read_only_folder_line(run, path)
      end
    end
  end

  it "snapshot says the folder is the problem, and writes no copy" do
    with_fork do |home_path, _, _|
      with_read_only_folder(home_path, stale_journal: false) do |path|
        with_scratch_path do |destination|
          run = cli("snapshot", path, destination)
          File.exists?(destination).should be_false
          expect_read_only_folder_line(run, path)
        end
      end
    end
  end

  it "report does not call a stale zeroed -journal an unfinished transaction" do
    with_fork do |home_path, copy_path, _|
      with_read_only_folder(home_path, stale_journal: true) do |path|
        before = File.read(path).to_slice.dup
        run = cli("report", path, copy_path)
        File.read(path).to_slice.should eq(before)
        File.read("#{path}-journal").to_slice.should eq(Bytes.new(4096))
        expect_read_only_folder_line(run, path)
      end
    end
  end
end

# CANTOPENWAL (D2, burl-p0-support's delta pass on lane-readonlyopen): a
# WAL notebook with its `-wal` and no `-shm`, in `folder`. SQLite has to
# create the `-shm` to read it, even read-only, and in a 0555 folder it
# cannot: a plain SQLITE_CANTOPEN (14) on the first read, with no
# extended reason. With `frames` the `-wal` holds a committed note the
# main file does not ("Only in the wal"); without, it is empty. With
# `unreadable_wal` the `-wal` is mode 000, which gives the same 14 (W1).
private def with_wal_without_shm(home_path : String, frames : Bool, read_only : Bool,
                                 unreadable_wal : Bool = false, &)
  with_scratch_path do |folder|
    Dir.mkdir(folder)
    path = File.join(folder, "notebook.burl")
    if frames
      home = Burl::Database.open(home_path)
      Burl::Notes.new(home.db).create(nil, "Only in the wal", body: "two")
      File.copy(home_path, path)
      File.copy("#{home_path}-wal", "#{path}-wal")
      home.close
    else
      File.copy(home_path, path)
      File.write("#{path}-wal", Bytes.empty)
    end
    File.chmod("#{path}-wal", 0o000) if unreadable_wal
    File.chmod(folder, 0o555) if read_only
    begin
      # The fixture fired: the sidecars are as named, and so is the folder.
      File.exists?("#{path}-wal").should be_true
      File::Info.readable?("#{path}-wal").should eq(!unreadable_wal)
      (File.size("#{path}-wal") > 0).should eq(frames)
      File.exists?("#{path}-shm").should be_false
      File::Info.writable?(folder).should eq(!read_only)
      yield path
    ensure
      File.chmod(folder, 0o755)
      File.chmod("#{path}-wal", 0o644) if File.exists?("#{path}-wal")
      FileUtils.rm_rf(folder)
    end
  end
end

private def expect_wal_without_shm_line(run, path : String) : Nil
  run.status.should eq(Burl::CLI::REFUSED)
  run.stdout.should eq("")
  run.stderr.lines.size.should eq(1)
  run.stderr.should contain(path)
  run.stderr.should contain("its -wal is beside it but its -shm is not")
  run.stderr.should contain("Copy the file and its -wal together")
  # The fixture names the file notebook.burl: the line names it, not NAME.
  run.stderr.should contain("keeping their names matched (notebook.burl and notebook.burl-wal)")
end

private def count_titled(path : String, title : String) : Int64
  db = Burl::Database.open(path)
  begin
    db.db.scalar("SELECT COUNT(*) FROM notes WHERE title = ?", title).as(Int64)
  ensure
    db.close
  end
end

describe "report and snapshot on a -wal with no -shm in a read-only folder (plan 285, CANTOPENWAL)" do
  it "report refuses in one line, and only a copy with a matched -wal keeps the change" do
    with_fork do |home_path, copy_path, _|
      with_wal_without_shm(home_path, frames: true, read_only: true) do |path|
        before = File.read(path).to_slice.dup
        wal = File.read("#{path}-wal").to_slice.dup
        run = cli("report", path, copy_path)
        File.read(path).to_slice.should eq(before)
        File.read("#{path}-wal").to_slice.should eq(wal)
        expect_wal_without_shm_line(run, path)

        # The advice, checked: the note is only in the -wal, and SQLite
        # finds a -wal only as NAME-wal (W2). A renamed pair keeps it; the
        # file renamed beside a -wal still named for the old file loses it.
        with_scratch_path do |elsewhere|
          Dir.mkdir(elsewhere)
          begin
            renamed = File.join(elsewhere, "renamed.burl")
            File.copy(path, renamed)
            File.copy("#{path}-wal", "#{renamed}-wal")
            count_titled(renamed, "Only in the wal").should eq(1)

            mismatched = File.join(elsewhere, "mismatched.burl")
            File.copy(path, mismatched)
            File.copy("#{path}-wal", File.join(elsewhere, "notebook.burl-wal"))
            count_titled(mismatched, "Only in the wal").should eq(0)
          ensure
            FileUtils.rm_rf(elsewhere)
          end
        end
      end
    end
  end

  it "snapshot refuses in one line on an empty -wal, and writes no copy" do
    with_fork do |home_path, _, _|
      with_wal_without_shm(home_path, frames: false, read_only: true) do |path|
        with_scratch_path do |destination|
          run = cli("snapshot", path, destination)
          File.exists?(destination).should be_false
          expect_wal_without_shm_line(run, path)
        end
      end
    end
  end

  # W1: a -wal that cannot be read gives the same 14, and the line's
  # advice to copy it would fail, so the line is not printed: SQLite's
  # own 14 goes through as it is. Pinned as that exception rather than as
  # an absence, so a run that silently succeeded would go red too.
  it "report lets SQLite's 14 through, not this line, when the -wal cannot be read" do
    with_fork do |home_path, copy_path, _|
      with_wal_without_shm(home_path, frames: true, read_only: true, unreadable_wal: true) do |path|
        ex = expect_raises(SQLite3::Exception, "unable to open database file") do
          cli("report", path, copy_path)
        end
        ex.code.should eq(14)
      end
    end
  end

  # The control: the same files in a folder that can be written are read,
  # because SQLite makes the -shm. The folder is the whole problem.
  it "report reads the same files in a writable folder" do
    with_fork do |home_path, copy_path, _|
      with_wal_without_shm(home_path, frames: true, read_only: false) do |path|
        [Burl::CLI::OK, Burl::CLI::CONFLICTS].should contain(cli("report", path, copy_path).status)
      end
    end
  end
end

# UNKNOWNSCHEMA (plan 285). A notebook whose schema holds tables or columns
# this build does not know was written by a newer burl, and every write to
# it is refused. A write verb says so in one line and exits REFUSED, as
# burl-mcp already does, rather than ending in a backtrace; the file is left
# as it was.
private def add_unknown_schema(path : String) : Nil
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    raw.exec "ALTER TABLE imports ADD COLUMN mystery_column TEXT"
    raw.exec "CREATE TABLE mystery_table (token TEXT PRIMARY KEY)"
  ensure
    raw.close
  end
end

private def expect_unknown_schema_line(run) : Nil
  run.status.should eq(Burl::CLI::REFUSED)
  run.stdout.should be_empty
  run.stderr.lines.size.should eq(1)
  run.stderr.should start_with("burl-backend: this file's schema includes 2 objects this build does not recognize")
end

describe "write verbs on a notebook whose schema this build does not know (UNKNOWNSCHEMA)" do
  it "refuses resolve in one line, and leaves the conflict queued" do
    with_queued_conflict do |home_path, _, _|
      id = reading(home_path) { |home| home.pending_conflicts.first.id }
      add_unknown_schema(home_path)
      reading(home_path) { |home| Burl::SchemaKnowledge.unknown_objects_for(home.db).size.should eq(2) }
      before = File.read(home_path)

      expect_unknown_schema_line(cli("resolve", home_path, id.to_s, "mine"))
      File.read(home_path).should eq(before)
      reading(home_path) { |home| home.pending_conflict_count.should eq(1) }
    end
  end

  it "refuses merge in one line" do
    with_fork do |home_path, copy_path, _|
      sid = reading(home_path) { |db| block_sid(db, "Alpha", 1) }
      editing(copy_path) { |_, _, blocks| blocks.set_text(sid, "THEIRS on the train") }
      add_unknown_schema(home_path)
      before = File.read(home_path)

      expect_unknown_schema_line(cli("merge", home_path, copy_path))
      File.read(home_path).should eq(before)
    end
  end

  # The dry run works on a temporary copy of home and writes nothing to
  # it, but the import it previews would be refused, so it says so.
  it "refuses report in one line" do
    with_fork do |home_path, copy_path, _|
      sid = reading(home_path) { |db| block_sid(db, "Alpha", 1) }
      editing(copy_path) { |_, _, blocks| blocks.set_text(sid, "THEIRS on the train") }
      add_unknown_schema(home_path)
      before = File.read(home_path)

      expect_unknown_schema_line(cli("report", home_path, copy_path))
      File.read(home_path).should eq(before)
    end
  end
end
