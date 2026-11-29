require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/mcp"

# `burl-backend`'s read verbs (#308) — `stats`, `tasks` and `export`, the
# first three on this surface that ask burl what is *in* a file rather
# than what draining a copy into it would do.
#
# Nothing here spawns a process, for `cli_spec.cr`'s two reasons. What
# this file adds to that one is a different question: `cli_spec.cr` is
# about a shell reading prose, and these verbs exist to be read by a
# program, so almost every example below parses the output rather than
# matching it. An assertion that only `should contain`ed a substring
# would pass just as well against a line with a stray `puts` in front of
# it, and "nothing else on stdout" is the whole contract.
#
# The one example worth naming in advance is
# "is byte-identical to what burl_task_list writes": it drives *both*
# front-ends against the same database and compares their task objects.
# That is the assertion #308 was actually filed to make possible — two
# consumers of one read path, so that neither one's assumptions can
# quietly become the path's contract — and it is the reason this file
# requires `mcp` at all.

private record Run, status : Int32, stdout : String, stderr : String

private def cli(argv : Array(String)) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

private def cli(*argv : String) : Run
  cli(argv.to_a)
end

# stdout as parsed records, with the NDJSON contract asserted on the way
# past: every line is a complete JSON object and there are no other
# lines. Every example that reads output goes through this rather than
# through `JSON.parse` directly, so a verb that ever printed a bare
# progress line to stdout fails every one of them at once.
private def records(run : Run) : Array(JSON::Any)
  run.stdout.lines.map do |line|
    parsed = JSON.parse(line)
    parsed.as_h? || raise "not a JSON object: #{line.inspect}"
    parsed
  end
end

# A tab *and* a newline in one body, which is the argument for JSON in
# this surface reduced to a fixture: this is the value a TSV column and a
# line-oriented reader both get wrong, and it is an ordinary thing to
# type into a note.
private ALPHA_BODY = "one\ttwo\nthree"

private CHORES_BODY = "Call Mom @Phone +Family\n\n" \
                      "(A) Pay rent +Home due:2026-09-01\n" \
                      "x 2026-08-20 Old thing +Home"

# One adopted markdown item (burl wrote it — the creation date says so,
# #292) and one that is prose with a box on it.
private ROADMAP_BODY = "# Plan\n\n- [ ] 2026-08-01 Ship it +Home\n- [ ] Buy milk"

private PLAIN_BODY = "no tasks live here"

# A `.burl` at rest holding one note of every format these verbs have to
# tell apart, closed before it is yielded — which is the state a CLI
# always finds and never the state a library spec starts from.
private def with_read_db(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    alpha = notes.create(nil, "Alpha", body: ALPHA_BODY)
    child = notes.create(alpha.id, "Alpha child", body: "under alpha")
    notes.create(child.id, "Alpha grandchild", body: "deeper still")
    notes.create(nil, "Chores", body: CHORES_BODY, format: Burl::Tasks::FORMAT)
    notes.create(nil, "Roadmap", body: ROADMAP_BODY, format: Burl::Tasks::MARKDOWN_FORMAT)
    notes.create(nil, "Readme", body: PLAIN_BODY, format: "plain")
    db.save
    db.close
    yield path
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

private def note_titled(path : String, title : String) : Burl::Note
  reading(path) do |db|
    Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
      raise "no note titled #{title.inspect}"
  end
end

# A fork drained through the CLI, leaving one conflict on the queue —
# `cli_spec.cr` has the same shape for the reintegration verbs, and this
# file needs it for one property only: that a read verb does not gate on
# it.
private def with_queued_conflict(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)
      home.close

      sid = reading(home_path) do |db|
        note = Burl::Notes.new(db.db).all.first
        Burl::Blocks.new(db.db).of(note.id)[1].stable_id
      end
      [{copy_path, "THEIRS"}, {home_path, "MINE"}].each do |path, text|
        db = Burl::Database.open(path)
        Burl::Blocks.new(db.db).set_text(sid, text)
        db.save
        db.close
      end

      cli("merge", home_path, copy_path).status.should eq(Burl::CLI::CONFLICTS)
      yield home_path
    end
  end
end

describe Burl::CLI do
  describe "the option surface" do
    # Both directions per verb, for `cli_spec.cr`'s reason: a surface
    # that only checks "too few" silently ignores an argument somebody
    # meant to matter. `stats` is the interesting one here — it takes no
    # options at all, and still has to say so rather than accept them.
    it "refuses the wrong number of positional arguments, per verb" do
      [
        ["stats"], ["stats", "a", "b"],
        ["tasks"], ["tasks", "a", "b"],
        ["export", "a"], ["export", "a", "b", "c"],
      ].each do |argv|
        run = cli(argv)
        run.status.should eq(Burl::CLI::REFUSED)
        run.stdout.should be_empty
        run.stderr.should contain("usage: burl-backend")
      end
    end

    # The failure this is really about is not the error message. An
    # unknown option accepted as a *positional* argument is a run that
    # opens a file named `--projekt=Home`, or worse succeeds against the
    # right file with the filter silently dropped — a report quietly
    # about every task instead of some of them, which a CI job would
    # publish without suspecting anything.
    it "refuses an unknown option instead of treating it as a path" do
      with_read_db do |path|
        run = cli("tasks", path, "--projekt=Home")
        run.status.should eq(Burl::CLI::REFUSED)
        run.stdout.should be_empty
        run.stderr.should contain("--projekt")
        run.stderr.should contain("--project")
      end
    end

    it "refuses an option on a verb that takes none" do
      with_read_db do |path|
        run = cli("stats", path, "--depth=2")
        run.status.should eq(Burl::CLI::REFUSED)
        run.stderr.should contain("takes no options")
      end
    end

    it "refuses a bare switch, a repeat, and a value that is not one" do
      with_read_db do |path|
        cli("tasks", path, "--project").stderr.should contain("takes a value")
        cli("tasks", path, "--project=a", "--project=b").stderr.should contain("twice")
        cli("tasks", path, "--done=yes").stderr.should contain("true or false")
        cli("tasks", path, "--due-before=soon").stderr.should contain("YYYY-MM-DD")
        cli("tasks", path, "--source=md").stderr.should contain("todotxt")
        cli("tasks", path, "--note=Chores").stderr.should contain("note id")
        cli("export", path, "1", "--depth=-1").stderr.should contain("--depth")

        [
          ["tasks", path, "--project"], ["tasks", path, "--done=yes"],
          ["export", path, "1", "--depth=deep"],
        ].each do |argv|
          run = cli(argv)
          run.status.should eq(Burl::CLI::REFUSED)
          run.stdout.should be_empty
          run.stderr.lines.size.should eq(1)
          run.stderr.should start_with("burl-backend: ")
        end
      end
    end

    it "refuses a database that is not there, before parsing anything" do
      %w[stats tasks].each do |verb|
        cli(verb, "/nonexistent/nowhere.burl").status.should eq(Burl::CLI::REFUSED)
      end
      cli("export", "/nonexistent/nowhere.burl", "1").status.should eq(Burl::CLI::REFUSED)
    end

    # The rule `copies` set and these three inherit: a script asking what
    # is in a file is asking a question, not checking a gate. A `stats`
    # that exited 2 would abort every `set -e` run against a database
    # somebody had not finished merging.
    it "exits OK from a read verb even with conflicts queued" do
      with_queued_conflict do |path|
        cli("conflicts", path).status.should eq(Burl::CLI::CONFLICTS)
        cli("stats", path).status.should eq(Burl::CLI::OK)
        cli("tasks", path).status.should eq(Burl::CLI::OK)
      end
    end
  end

  describe "stats" do
    it "answers with exactly one JSON object and nothing on stderr" do
      with_read_db do |path|
        run = cli("stats", path)
        run.status.should eq(Burl::CLI::OK)
        run.stderr.should be_empty
        records(run).size.should eq(1)
      end
    end

    it "counts the notes and the blocks behind them" do
      with_read_db do |path|
        stats = records(cli("stats", path))[0]
        stats["notes"].as_i.should eq(6)
        # Derived from the bodies rather than re-read out of `blocks`,
        # which would be the same query this is checking.
        expected = [ALPHA_BODY, "under alpha", "deeper still",
                    CHORES_BODY, ROADMAP_BODY, PLAIN_BODY]
          .sum { |body| Burl::Blocks.split(body).size }
        stats["blocks"].as_i.should eq(expected)
        stats["path"].as_s.should eq(path)
        stats["schema_version"].as_i.should be > 0
      end
    end

    # The store is what #306 wants counted: objects minted per edit, and
    # the edges that cascade with them. Split by kind because a note
    # edit and a block edit mint different things, and a total alone
    # cannot tell an assertion which one moved.
    it "reports the object store split by kind, with its edges" do
      with_read_db do |path|
        objects = records(cli("stats", path))[0]["objects"]
        %w[note block root].each do |kind|
          objects["by_kind"][kind]["count"].as_i.should be > 0
        end
        objects["count"].as_i.should eq(
          objects["by_kind"].as_h.sum { |_, group| group["count"].as_i })
        objects["bytes"].as_i.should eq(
          objects["by_kind"].as_h.sum { |_, group| group["bytes"].as_i })
        records(cli("stats", path))[0]["object_edges"].as_i.should be > 0
        # A count of rows, present even when no list is stored as a delta.
        records(cli("stats", path))[0]["edge_copies"].as_i.should be >= 0
      end
    end

    it "reports the named roots, one of which is always live" do
      with_read_db do |path|
        roots = records(cli("stats", path))[0]["roots"]
        roots["by_kind"]["live"].as_i.should eq(1)
        roots["count"].as_i.should eq(roots["by_kind"].as_h.sum { |_, count| count.as_i })
      end
    end

    # The gap between the two is ADR-0011's lean tail: a `.burl` whose
    # file is no larger than its database is a polyglot that never got
    # one, which is exactly what a saveless exit would leave behind.
    it "reports a file larger than the database inside it" do
      with_read_db do |path|
        stats = records(cli("stats", path))[0]
        stats["database_bytes"].as_i.should eq(
          stats["page_size"].as_i * stats["page_count"].as_i)
        stats["file_bytes"].as_i.should be > stats["database_bytes"].as_i
        stats["file_bytes"].as_i.should eq(File.size(path))
      end
    end

    it "reports the compaction gate's verdict and both of its thresholds" do
      with_read_db do |path|
        reclaim = records(cli("stats", path))[0]["reclaim"]
        reclaim["needs_compaction"].as_bool.should be_false
        reclaim["bytes"].as_i.should eq(
          reclaim["freelist_bytes"].as_i + reclaim["garbage_bytes"].as_i)
        reclaim["min_bytes"].as_i.should eq(Burl::Database::COMPACT_MIN_BYTES)
        reclaim["min_ratio"].as_f.should eq(Burl::Database::COMPACT_MIN_RATIO)
      end
    end
  end

  # `.render_stats` is a pure function of a `Stats` for `.render_report`'s
  # reason: the interesting shapes are the ones a fixture cannot be
  # manoeuvred into.
  describe ".render_stats" do
    it "reports a share above the ratio with a false verdict, readably" do
      # The state a report that printed the verdict alone would make
      # unreadable: a third of the file reclaimable and the gate still
      # saying no, because the byte floor is the half that answered.
      stats = Burl::Stats.new(
        path: "small.burl", schema_version: 11_i64, file_bytes: 40_000_i64,
        page_size: 4096_i64, page_count: 9_i64, notes: 1_i64, blocks: 1_i64,
        objects: {"note" => Burl::Stats::Objects.new(count: 1_i64, bytes: 10_i64)},
        roots: {"live" => 1_i64}, object_edges: 0_i64,
        freelist_bytes: 12_288_i64, garbage_bytes: 0_i64, needs_compaction: false,
        compact_min_bytes: Burl::Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Burl::Database::COMPACT_MIN_RATIO)

      buffer = IO::Memory.new
      Burl::CLI.render_stats(stats, buffer).should eq(Burl::CLI::OK)
      reclaim = JSON.parse(buffer.to_s)["reclaim"]
      reclaim["share"].as_f.should be > Burl::Database::COMPACT_MIN_RATIO
      reclaim["needs_compaction"].as_bool.should be_false
      reclaim["bytes"].as_i.should be < reclaim["min_bytes"].as_i
      # GATESIZE: the verdict is no, so no rule fired; the size rule's
      # threshold is printed beside the other two.
      reclaim["rule"].raw.should be_nil
      reclaim["min_size_bytes"].as_i64.should eq(Burl::Database::COMPACT_SIZE_BYTES)
    end

    it "names the rule that fired" do
      stats = Burl::Stats.new(
        path: "big.burl", schema_version: 36_i64, file_bytes: 400_i64 * 1_048_576,
        page_size: 4096_i64, page_count: 102_400_i64, notes: 1_i64, blocks: 1_i64,
        objects: {"note" => Burl::Stats::Objects.new(count: 1_i64, bytes: 10_i64)},
        roots: {"live" => 1_i64}, object_edges: 0_i64,
        freelist_bytes: 0_i64, garbage_bytes: 62_i64 * 1_048_576, needs_compaction: true,
        compact_min_bytes: Burl::Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Burl::Database::COMPACT_MIN_RATIO,
        compaction_rule: "size")
      buffer = IO::Memory.new
      Burl::CLI.render_stats(stats, buffer).should eq(Burl::CLI::OK)
      reclaim = JSON.parse(buffer.to_s)["reclaim"]
      reclaim["needs_compaction"].as_bool.should be_true
      reclaim["rule"].as_s.should eq("size")
    end

    # No mirror of schema.sql's `CHECK (kind IN (...))` lives in
    # `Burl::Stats`, so a kind with no rows is absent rather than zero.
    # Asserted because the alternative is attractive and would rot
    # silently: a padded zero for a kind the file is full of reads
    # exactly like a file that has none of it.

    # #387. The report is where this invariant is *visible*, and the
    # field is always present so that "checked, none" and "this binary
    # never looked" stay different answers.
    it "387: always reports tag_mismatches, empty in the ordinary case" do
      stats = Burl::Stats.new(
        path: "clean.burl", schema_version: 16_i64, file_bytes: 40_000_i64,
        page_size: 4096_i64, page_count: 9_i64, notes: 1_i64, blocks: 1_i64,
        objects: {"note" => Burl::Stats::Objects.new(count: 1_i64, bytes: 10_i64)},
        roots: {"live" => 1_i64}, object_edges: 0_i64,
        freelist_bytes: 0_i64, garbage_bytes: 0_i64, needs_compaction: false,
        compact_min_bytes: Burl::Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Burl::Database::COMPACT_MIN_RATIO)

      buffer = IO::Memory.new
      Burl::CLI.render_stats(stats, buffer).should eq(Burl::CLI::OK)
      section = JSON.parse(buffer.to_s)["tag_mismatches"]
      section["count"].as_i.should eq(0)
      section["objects"].as_a.should be_empty
    end

    # #445, beside #387's and for the identical reason: the field is
    # always present so that "checked, none" and "this binary never
    # looked" stay different answers. A report that omits a clean
    # section teaches a reader to treat its absence as good news.
    it "445: always reports body_mismatches, empty in the ordinary case" do
      stats = Burl::Stats.new(
        path: "clean.burl", schema_version: 16_i64, file_bytes: 40_000_i64,
        page_size: 4096_i64, page_count: 9_i64, notes: 1_i64, blocks: 1_i64,
        objects: {"note" => Burl::Stats::Objects.new(count: 1_i64, bytes: 10_i64)},
        roots: {"live" => 1_i64}, object_edges: 0_i64,
        freelist_bytes: 0_i64, garbage_bytes: 0_i64, needs_compaction: false,
        compact_min_bytes: Burl::Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Burl::Database::COMPACT_MIN_RATIO)

      buffer = IO::Memory.new
      Burl::CLI.render_stats(stats, buffer).should eq(Burl::CLI::OK)
      section = JSON.parse(buffer.to_s)["body_mismatches"]
      section["count"].as_i.should eq(0)
      section["differs"].as_i.should eq(0)
      section["unhashed"].as_i.should eq(0)
      section["notes"].as_a.should be_empty
    end

    # And the shape a person acts on. Unlike a tag mismatch, the handle
    # here is the **note** -- they can open it and look -- so the id and
    # the stable id are what the row leads with, and the hash is the
    # third field rather than the only one.
    it "445: names the note, not only the hash, and says which reason" do
      stats = Burl::Stats.new(
        path: "drifted.burl", schema_version: 16_i64, file_bytes: 40_000_i64,
        page_size: 4096_i64, page_count: 9_i64, notes: 2_i64, blocks: 2_i64,
        objects: {"note" => Burl::Stats::Objects.new(count: 2_i64, bytes: 20_i64)},
        roots: {"live" => 1_i64}, object_edges: 0_i64,
        freelist_bytes: 0_i64, garbage_bytes: 0_i64, needs_compaction: false,
        compact_min_bytes: Burl::Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Burl::Database::COMPACT_MIN_RATIO,
        body_mismatches: [
          Burl::Merkle::BodyMismatch.new(7_i64, "s" * 32, "a" * 64,
            Burl::Merkle::BodyMismatch::Reason::Differs),
          Burl::Merkle::BodyMismatch.new(9_i64, "t" * 32, nil,
            Burl::Merkle::BodyMismatch::Reason::Unhashed),
        ])

      buffer = IO::Memory.new
      Burl::CLI.render_stats(stats, buffer).should eq(Burl::CLI::OK)
      section = JSON.parse(buffer.to_s)["body_mismatches"]
      section["count"].as_i.should eq(2)
      # Split, because the two are different questions and one number
      # over both would be unreadable the moment either is non-zero.
      section["differs"].as_i.should eq(1)
      section["unhashed"].as_i.should eq(1)
      rows = section["notes"].as_a
      rows[0]["note_id"].as_i.should eq(7)
      rows[0]["stable_id"].as_s.should eq("s" * 32)
      rows[0]["hash"].as_s.should eq("a" * 64)
      rows[0]["reason"].as_s.should eq("differs")
      rows[1]["note_id"].as_i.should eq(9)
      rows[1]["hash"].raw.should be_nil
      rows[1]["reason"].as_s.should eq("unhashed")
    end

    # And the shape a person actually has to act on: what is stored,
    # what a reader would have accepted, and the hash -- which is the
    # only handle there is on an object the parser refuses to read.
    it "387: names the hash, what was written and what was expected" do
      stats = Burl::Stats.new(
        path: "affected.burl", schema_version: 16_i64, file_bytes: 40_000_i64,
        page_size: 4096_i64, page_count: 9_i64, notes: 1_i64, blocks: 1_i64,
        objects: {"note" => Burl::Stats::Objects.new(count: 1_i64, bytes: 10_i64)},
        roots: {"live" => 1_i64}, object_edges: 0_i64,
        freelist_bytes: 0_i64, garbage_bytes: 0_i64, needs_compaction: false,
        compact_min_bytes: Burl::Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Burl::Database::COMPACT_MIN_RATIO,
        tag_mismatches: [Burl::Merkle::TagMismatch.new(
          hash: "f7c4e393", kind: "note", tag: "burl-note-v2")])

      buffer = IO::Memory.new
      Burl::CLI.render_stats(stats, buffer).should eq(Burl::CLI::OK)
      section = JSON.parse(buffer.to_s)["tag_mismatches"]
      section["count"].as_i.should eq(1)
      row = section["objects"].as_a.first
      row["hash"].as_s.should eq("f7c4e393")
      row["kind"].as_s.should eq("note")
      row["tag"].as_s.should eq("burl-note-v2")
      row["expected"].as_s.should eq(Burl::Merkle::NOTE_TAG)
      # #387's own object: unreadable the day it was found, *stale* once
      # `parse_note` learned to read `burl-note-v2` forward -- and
      # **unreadable again since #542**, which is rule 4 rather than a
      # change to this instrument. `.parse_note` reads exactly one tag
      # now, so a v2 body is a defect and not a rehash pending.
      #
      # The split itself is untouched and both categories stay:
      # `TagMismatch::Status` keeps `Stale` for the next bump that does
      # not carry a rebuild-and-drop, and `Merkle.accepted_tags`' header
      # ledgers that its population is empty today. **This example is
      # what would notice if that ever stopped being true**, which is
      # why it asserts the counts on both sides rather than only the
      # one that moved.
      row["status"].as_s.should eq("unreadable")
      section["unreadable"].as_i.should eq(1)
      section["stale"].as_i.should eq(0)
    end

    it "does not invent kinds the database has no rows for" do
      stats = Burl::Stats.new(
        path: "empty.burl", schema_version: 11_i64, file_bytes: 0_i64,
        page_size: 4096_i64, page_count: 0_i64, notes: 0_i64, blocks: 0_i64,
        objects: {} of String => Burl::Stats::Objects, roots: {} of String => Int64,
        object_edges: 0_i64, freelist_bytes: 0_i64, garbage_bytes: 0_i64,
        needs_compaction: false,
        compact_min_bytes: Burl::Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Burl::Database::COMPACT_MIN_RATIO)

      buffer = IO::Memory.new
      Burl::CLI.render_stats(stats, buffer)
      parsed = JSON.parse(buffer.to_s)
      parsed["objects"]["by_kind"].as_h.should be_empty
      parsed["roots"]["by_kind"].as_h.should be_empty
      # A database with no pages divides by nothing rather than by zero.
      parsed["reclaim"]["share"].as_f.should eq(0.0)
    end
  end

  describe "tasks" do
    it "lists every task in the file, one JSON object per line" do
      with_read_db do |path|
        run = cli("tasks", path)
        run.status.should eq(Burl::CLI::OK)
        run.stderr.should be_empty
        rows = records(run)
        rows.size.should eq(5)
        rows.map { |row| row["source"].as_s }.tally
          .should eq({Burl::Tasks::FORMAT => 3, Burl::Tasks::MARKDOWN_FORMAT => 2})
      end
    end

    it "filters exactly as Tasks does, sigils stripped and case kept" do
      with_read_db do |path|
        # Two todotxt lines carry +Home, and so does the one markdown
        # item burl has written — the unadopted one's `+Home`-less prose
        # is not vocabulary at all (#292).
        records(cli("tasks", path, "--project=Home")).size.should eq(3)
        records(cli("tasks", path, "--project=home")).size.should eq(0)
        records(cli("tasks", path, "--context=Phone")).size.should eq(1)
        records(cli("tasks", path, "--done=true")).size.should eq(1)
        records(cli("tasks", path, "--done=false")).size.should eq(4)
        records(cli("tasks", path, "--due-before=2026-09-02")).size.should eq(1)
      end
    end

    # `Tasks#all` has taken a `source` since #273 and no front-end has
    # ever passed one but the UI's task panel. #308's whole premise in
    # one example: a parameter with one caller is a parameter shaped to
    # that caller.
    it "restricts the scan to one grammar with --source" do
      with_read_db do |path|
        records(cli("tasks", path, "--source=todotxt")).size.should eq(3)
        records(cli("tasks", path, "--source=markdown")).size.should eq(2)
      end
    end

    it "scopes to one note, and reports the line index into its body" do
      with_read_db do |path|
        chores = note_titled(path, "Chores")
        rows = records(cli("tasks", path, "--note=#{chores.id}"))
        rows.size.should eq(3)
        # Lines of the *body*, blanks counted -- not positions in this
        # list, which is the whole distinction `Burl::Tasks` exists to
        # keep. `CHORES_BODY` has a blank line at index 1.
        rows.map { |row| row["line"].as_i }.should eq([0, 2, 3])
        rows.each { |row| row["note_id"].as_i64.should eq(chores.id) }
      end
    end

    # An empty list from a note no grammar reads is a lie a script will
    # believe. Same rule `MCP::Tools#task_note` keeps, through the same
    # `Tasks.reads?`.
    it "refuses a note whose format holds no tasks, naming the format" do
      with_read_db do |path|
        run = cli("tasks", path, "--note=#{note_titled(path, "Readme").id}")
        run.status.should eq(Burl::CLI::REFUSED)
        run.stdout.should be_empty
        run.stderr.should contain("\"plain\"")
      end
    end

    it "refuses a note id that names nothing" do
      with_read_db do |path|
        cli("tasks", path, "--note=999999").status.should eq(Burl::CLI::REFUSED)
      end
    end

    # The assertion #308 exists to make possible. Both front-ends, one
    # database, one comparison — so a second serialiser on either side
    # fails here rather than in somebody's script six months later.
    it "writes the task objects burl_task_list writes, field for field" do
      with_read_db do |path|
        from_cli = records(cli("tasks", path))

        from_mcp = reading(path) do |db|
          tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db), db)
          # `include_done`, because the CLI verb caps and splits
          # nothing: since #539 the tool's default withholds the done
          # rows, and comparing a full listing against a partial one
          # would report a difference in the rows rather than in the
          # serialiser -- which is the one thing this example is for.
          answer = JSON.parse(tools.call("burl_task_list",
            JSON.parse(%({"include_done":true}))))
          answer["open"]["truncated"].as_bool.should be_false
          answer["done"]["truncated"].as_bool.should be_false
          (answer["open"]["tasks"].as_a + answer["done"]["tasks"].as_a)
            .sort_by { |task| {task["note_id"].as_i64, task["line"].as_i} }
        end

        from_cli.should eq(from_mcp)
      end
    end
  end

  describe "export" do
    it "writes one note as one JSON object, body and all" do
      with_read_db do |path|
        alpha = note_titled(path, "Alpha")
        run = cli("export", path, alpha.id.to_s)
        run.status.should eq(Burl::CLI::OK)
        run.stderr.should be_empty

        rows = records(run)
        rows.size.should eq(1)
        rows[0]["id"].as_i64.should eq(alpha.id)
        rows[0]["stable_id"].as_s.should eq(alpha.stable_id)
        rows[0]["parent_id"].raw.should be_nil
        rows[0]["title"].as_s.should eq("Alpha")
        rows[0]["format"].as_s.should eq("markdown")
      end
    end

    # The reason this surface is JSON at all, asserted rather than
    # argued: a body carrying a tab and a newline comes back byte for
    # byte, and it still occupies exactly one line of output.
    it "round-trips a body containing a tab and a newline" do
      with_read_db do |path|
        run = cli("export", path, note_titled(path, "Alpha").id.to_s)
        run.stdout.lines.size.should eq(1)
        records(run)[0]["body"].as_s.should eq(ALPHA_BODY)
      end
    end

    it "takes a stable id, which is what survives a copy" do
      with_read_db do |path|
        alpha = note_titled(path, "Alpha")
        by_stable_id = records(cli("export", path, alpha.stable_id))
        by_stable_id.should eq(records(cli("export", path, alpha.id.to_s)))
      end
    end

    it "exports the note alone by default and the subtree on demand" do
      with_read_db do |path|
        alpha = note_titled(path, "Alpha").id.to_s
        records(cli("export", path, alpha)).map { |row| row["title"].as_s }
          .should eq(["Alpha"])
        records(cli("export", path, alpha, "--depth=1")).map { |row| row["title"].as_s }
          .should eq(["Alpha", "Alpha child"])
        records(cli("export", path, alpha, "--depth=all")).map { |row| row["title"].as_s }
          .should eq(["Alpha", "Alpha child", "Alpha grandchild"])
      end
    end

    # `parent_id` rather than a path, so a caller can rebuild the tree
    # without this verb having to pick a separator no title contains.
    it "carries parent_id, so the subtree is reassemblable" do
      with_read_db do |path|
        alpha = note_titled(path, "Alpha")
        rows = records(cli("export", path, alpha.id.to_s, "--depth=all"))
        rows[1]["parent_id"].as_i64.should eq(alpha.id)
        rows[2]["parent_id"].as_i64.should eq(rows[1]["id"].as_i64)
      end
    end

    it "refuses a note that is not there and a string that is no address" do
      with_read_db do |path|
        cli("export", path, "999999").status.should eq(Burl::CLI::REFUSED)
        run = cli("export", path, "Alpha")
        run.status.should eq(Burl::CLI::REFUSED)
        run.stdout.should be_empty
        run.stderr.should contain("stable id")
      end
    end
  end

  # #583, the coordinator's ruling (2026-09-26): the HTML export as a
  # verb, and relative or absolute links between its pages.
  describe "export-html" do
    # "Publish HTML..." (Paul, REVIEW 1519). publish-html is the name;
    # export-html, used by every example below, stays as its alias.
    it "is publish-html too, writing the same site" do
      with_read_db do |path|
        with_scratch_path(".site") do |dir|
          run = cli("publish-html", path, dir)
          run.status.should eq(Burl::CLI::OK)
          run.stderr.should be_empty
          File.read(File.join(dir, "index.html")).should contain("href=\"notes/")
        end
      end
    end

    it "writes the site into a new directory, relative links by default" do
      with_read_db do |path|
        with_scratch_path(".site") do |dir|
          run = cli("export-html", path, dir)
          run.status.should eq(Burl::CLI::OK)
          run.stderr.should be_empty
          File.exists?(File.join(dir, "index.html")).should be_true
          index = File.read(File.join(dir, "index.html"))
          index.should contain("href=\"notes/")
          index.should_not contain("https://")
        end
      end
    end

    it "writes every link under --base-url with --links=absolute" do
      with_read_db do |path|
        with_scratch_path(".site") do |dir|
          run = cli("export-html", path, dir, "--links=absolute", "--base-url=https://example.org/notes-site")
          run.status.should eq(Burl::CLI::OK)
          File.read(File.join(dir, "index.html")).should contain("href=\"https://example.org/notes-site/notes/")
        end
      end
    end

    # Paul, 2026-09-26: "export absolute to the export location" -- the
    # directory the person named, never the hidden sibling the tree is
    # written into before it is renamed there.
    it "writes --links=absolute with no --base-url under the directory's own absolute path" do
      with_read_db do |path|
        with_scratch_path(".site") do |dir|
          cli("export-html", path, dir, "--links=absolute").status.should eq(Burl::CLI::OK)
          index = File.read(File.join(dir, "index.html"))
          index.should contain("href=\"#{URI.encode_path(File.expand_path(dir))}/notes/")
          index.should_not contain(".html-")
          index.should_not contain("href=\"notes/")
        end
      end
    end

    it "exports --root and its subtree only" do
      with_read_db do |path|
        with_scratch_path(".site") do |dir|
          alpha = note_titled(path, "Alpha")
          cli("export-html", path, dir, "--root=#{alpha.stable_id}", "--depth=1").status.should eq(Burl::CLI::OK)
          Dir.children(File.join(dir, "notes")).map { |name| name.sub(/^\d+-/, "") }.sort
            .should eq(["Alpha child.html", "Alpha.html"])
        end
      end
    end

    it "refuses what it cannot honour, and writes nothing" do
      with_read_db do |path|
        with_scratch_path(".site") do |dir|
          [["--base-url=https://example.org"], ["--links=sideways"], ["--depth=1"]].each do |flags|
            run = cli(["export-html", path, dir] + flags)
            run.status.should eq(Burl::CLI::REFUSED)
            run.stderr.should_not be_empty
            File.exists?(dir).should be_false
          end
        end
      end
    end

    it "refuses a directory that already exists" do
      with_read_db do |path|
        with_scratch_path(".site") do |dir|
          Dir.mkdir(dir)
          run = cli("export-html", path, dir)
          run.status.should eq(Burl::CLI::REFUSED)
          run.stderr.should contain("already exists")
        end
      end
    end
  end
end
