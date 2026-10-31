require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/fork"

# BUG FORGETFK (plan 280): `burl-backend forget` on a copy or fork that
# has been drained. Every drain writes an `imports` row naming the copy,
# and forgetting the copy has to leave that row, which is what
# `audit-drains` reads, saying which copy the drain came from.

private record Run, status : Int32, stdout : String, stderr : String

private def cli(*argv : String) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

private def editing(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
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

private def import_copy_ids(db : Burl::Database) : Array(String?)
  ids = [] of String?
  db.db.query("SELECT copy_id FROM imports ORDER BY started_at") do |rs|
    rs.each { ids << rs.read(String?) }
  end
  ids
end

# A whole-notebook copy, published from home. With `drain`, the copy
# writes a note and home drains it once.
private def with_copy(drain : Bool, &)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      home.close
      if drain
        editing(copy_path) { |_, notes| notes.create(nil, "Written on the road", body: "road") }
        cli("merge", home_path, copy_path).status.should eq(Burl::CLI::OK)
      end
      yield home_path, copy_path, copy_id
    end
  end
end

# A fork of one note (plan 412), edited in the fork and drained home once.
private def with_drained_fork(&)
  with_scratch_path do |home_path|
    with_scratch_path do |fork_path|
      home = Burl::Database.create(home_path)
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "plan line")
      notes.create(nil, "Left out", body: "left line")
      home.save
      copy_id = Burl::Fork.write!(home, plan.id, fork_path).copy_id
      home.close
      editing(fork_path) { |db, notes| notes.create(note_titled(db, "Plan").id, "Made in the fork") }
      cli("merge", home_path, fork_path).status.should eq(Burl::CLI::OK)
      yield home_path, fork_path, copy_id
    end
  end
end

# What forgetting has to do, whichever way the record was made.
private def forgets_it(home_path : String, copy_id : String) : Nil
  run = cli("forget", home_path, copy_id)
  run.stderr.should eq("")
  run.status.should eq(0)
  reading(home_path) do |home|
    home.published_copies.map(&.copy_id).should_not contain(copy_id)
    home.merkle.root_hash_named("fork:#{copy_id}").should be_nil
    home.merkle.root_hash_named("fork-written:#{copy_id}").should be_nil
  end
end

private def block_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

# A copy drained with one conflict queued: both sides rewrote Alpha's
# second line. Yields home's path, the copy id and the import id.
private def with_conflicted_drain(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      sid = block_sid(home, "Alpha", 1)
      home.close
      copy = Burl::Database.open(copy_path)
      Burl::Blocks.new(copy.db).set_text(sid, "THEIRS on the train")
      copy.save
      copy.close
      editing(home_path) { |db, _| Burl::Blocks.new(db.db).set_text(sid, "MINE at the desk") }
      cli("merge", home_path, copy_path).status.should eq(Burl::CLI::CONFLICTS)
      import_id = reading(home_path) { |db| db.db.query_one("SELECT import_id FROM imports", as: String) }
      yield home_path, copy_id, import_id
    end
  end
end

private def pin_names(db : Burl::Database) : Array(String)
  names = [] of String
  db.db.query("SELECT name FROM merkle_roots WHERE name IS NOT NULL ORDER BY name") do |rs|
    rs.each { names << rs.read(String) }
  end
  names
end

describe "burl-backend forget" do
  # The control: this worked before FORGETFK was fixed.
  it "forgets a copy that was never drained" do
    with_copy(drain: false) do |home_path, _, copy_id|
      forgets_it(home_path, copy_id)
    end
  end

  # A conflicted drain pins its base and theirs under the import's own
  # name, and `Conflicts.retire_pins_if_drained` retires them when the
  # last row resolves. Forget must not touch them, or a queued question
  # would lose a side before anybody answered it.
  it "leaves a queued conflict's pins, and the conflict still resolves" do
    with_conflicted_drain do |home_path, copy_id, import_id|
      conflict_pins = ["import:#{import_id}:base", "import:#{import_id}:theirs"]
      reading(home_path) { |home| pin_names(home).should contain(conflict_pins[0]) }

      cli("forget", home_path, copy_id).status.should eq(0)

      reading(home_path) do |home|
        (conflict_pins - pin_names(home)).should be_empty
        Burl::Conflicts.pending(home).size.should eq(1)
      end
      id = cli("conflicts", home_path).stdout.lines.first.split[1]
      cli("resolve", home_path, id, "theirs").status.should eq(Burl::CLI::OK)
      reading(home_path) do |home|
        Burl::Conflicts.pending(home).should be_empty
        note_titled(home, "Alpha").body.should eq("one\nTHEIRS on the train\nthree")
        (pin_names(home) & conflict_pins).should be_empty
      end
    end
  end

  it "forgets a copy that has been drained" do
    with_copy(drain: true) do |home_path, _, copy_id|
      reading(home_path) { |home| import_copy_ids(home).should eq([copy_id]) }
      forgets_it(home_path, copy_id)
    end
  end

  it "forgets a fork that has been drained" do
    with_drained_fork do |home_path, _, copy_id|
      reading(home_path) { |home| import_copy_ids(home).should eq([copy_id]) }
      forgets_it(home_path, copy_id)
    end
  end

  # Forgetting retires the record of the copy, not the record of what
  # its drains did (Paul's v30 answer on plan 280).
  it "keeps each drain's record, still naming the copy it came from" do
    with_copy(drain: true) do |home_path, _, copy_id|
      cli("forget", home_path, copy_id).status.should eq(0)
      reading(home_path) { |home| import_copy_ids(home).should eq([copy_id]) }

      run = cli("audit-drains", home_path)
      run.status.should eq(0)
      run.stdout.should contain("copy #{copy_id[0, 12]}")
      run.stdout.should contain("clean")
    end
  end

  # audit-drains says it cannot check a drain whose copy tree is gone.
  # After forget and compact!, that is the copy's tree, and the drain
  # must say so rather than read as clean.
  it "frees the drained tree at the next compact, and audit-drains says it cannot check it" do
    with_drained_fork do |home_path, _, copy_id|
      theirs = ""
      reading(home_path) do |home|
        theirs = Burl::Merkle.hex(home.db.query_one("SELECT theirs_root FROM imports", as: Bytes))
        home.merkle.root_hash_named("fork:#{copy_id}").should eq(theirs)
      end
      cli("forget", home_path, copy_id).status.should eq(0)
      editing(home_path) { |home, _| home.compact!(0, 0, 0, 0, 0, 0) }

      reading(home_path) do |home|
        home.merkle.root_hash_named("fork:#{copy_id}").should be_nil
        home.merkle.root_hash_named("fork-written:#{copy_id}").should be_nil
        home.db.query_one?("SELECT 1 FROM objects WHERE hash = ?", Burl::Merkle.bin(theirs), as: Int64).should be_nil
      end
      run = cli("audit-drains", home_path)
      run.stdout.should contain("copy #{copy_id[0, 12]}")
      run.stdout.should contain("cannot be checked")
    end
  end
end
