require "./spec_helper"
require "../src/burl/cli"
require "digest/sha256"

# `burl-backend repair-guidance` (plan 280, BUG GUIDANCEDUP AC 3): find a
# note whose guidance a drain doubled, and keep one of the two versions.
#
# The doubled shape is made the way Paul's Mac made it: both copies save
# a note's guidance with a burl from before the id-keeping fix
# (3ae70bc1), which gave every line a new id, and a drain then keeps
# every line of both, interleaved. `legacy_save` is that save.

private record Run, status : Int32, stdout : String, stderr : String

private def cli(*argv : String) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

# v1.70.0's `Guidance#set`: delete every row, insert each line under a new
# id, rehash.
private def legacy_save(db : Burl::Database, note_id : Int64, lines : Array(String)) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec "DELETE FROM guidance_blocks WHERE note_id = ?", note_id
    previous = nil.as(String?)
    lines.each do |text|
      previous = Burl::SortKey.key_between(previous, nil, "legacy-device")
      conn.exec "INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id) VALUES (?, ?, ?, ?)",
        note_id, previous, text, UUID.random.hexstring
    end
  end
  Burl::Merkle.new(db.db).touch!(note_id)
  db.save
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def rows(db : Burl::Database, note_id : Int64) : Array({String, String})
  Burl::Guidance.new(db.db).of(note_id).map { |line| {line.stable_id, line.text} }
end

private def guidance_hash(db : Burl::Database, note_id : Int64) : String
  Burl::Guidance.new(db.db).object_for(note_id).not_nil!.hash
end

private def sha(path : String) : String
  Digest::SHA256.hexdigest(File.read(path))
end

private HOME_RULES = ["rule one", "rule two", "rule three", "rule four"]
private COPY_RULES = ["rule one", "rule TWO", "rule three"]

# Today's `Guidance#set`, which keeps the id of every line it keeps.
private def current_save(db : Burl::Database, note_id : Int64, lines : Array(String)) : Nil
  Burl::Guidance.new(db.db).set(note_id, lines)
  db.save
end

# Home's G and Other notes, G's `base` guidance (none when nil), a
# published copy, a save on each side when asked (pre-fix unless
# `legacy` is false), and the copy drained into home. Yields home's path
# (closed), G's id, and the two versions as {hash, rows} from just before
# the drain.
private def with_drained(home_saves = true, copy_saves = true,
                         base : Array(String)? = ["rule one", "rule two", "rule three"],
                         home_lines = HOME_RULES, copy_lines = COPY_RULES, legacy = true,
                         copy_legacy = legacy, &)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      save = ->(db : Burl::Database, id : Int64, lines : Array(String)) do
        legacy ? legacy_save(db, id, lines) : current_save(db, id, lines)
      end
      home = Burl::Database.create(home_path)
      g = Burl::Notes.new(home.db).create(nil, "G", body: "carrier")
      Burl::Notes.new(home.db).create(nil, "Other", body: "untouched")
      base.try { |lines| save.call(home, g.id, lines) }
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      copy_note = note_titled(copy, "G")
      if copy_saves
        copy_legacy ? legacy_save(copy, copy_note.id, copy_lines) : current_save(copy, copy_note.id, copy_lines)
      end
      theirs = {guidance_hash(copy, copy_note.id), rows(copy, copy_note.id)}
      copy.close

      save.call(home, g.id, home_lines) if home_saves
      mine = {guidance_hash(home, g.id), rows(home, g.id)}
      home.import_from!(copy_path)
      home.save
      home.close
      yield home_path, g.id, mine, theirs
    end
  end
end

private def with_db(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

# Raw rows on a closed file, for setting up states no burl write makes.
private def with_raw(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# The file put back to schema 32, the format Paul's Mac is at: v33's three
# changes undone, as `schema_v33_spec.cr` does.
private def to_v32!(path : String) : Nil
  with_raw(path) do |raw|
    raw.exec "DROP TABLE merge_conflicts"
    raw.exec Burl::Migrate::MERGE_CONFLICTS_V31
    raw.exec Burl::Migrate::MERGE_CONFLICTS_ONE_PER_CELL
    raw.exec "ALTER TABLE shortcuts DROP COLUMN origin"
    raw.exec "ALTER TABLE imports DROP COLUMN skipped_attachments"
    raw.exec "ALTER TABLE imports DROP COLUMN carried_attachments"
    raw.exec "PRAGMA user_version = 32"
    raw.exec "PRAGMA wal_checkpoint(TRUNCATE)"
  end
end

private def user_version(path : String) : Int64
  with_raw(path) { |raw| raw.scalar("PRAGMA user_version").as(Int64) }
end

# The same number off the file's header (bytes 60-63), with no connection.
private def header_user_version(path : String) : Int32
  File.open(path) do |file|
    file.seek(60)
    file.read_bytes(Int32, IO::ByteFormat::BigEndian)
  end
end

describe "Burl::GuidanceRepair.scan" do
  it "finds the doubled note, and the two versions it is made of" do
    with_drained do |path, id, mine, theirs|
      with_db(path) do |db|
        rows(db, id).size.should eq(7) # the fixture fired: both sides, whole
        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.size.should eq(1)
        found = scan.doubled.first
        found.note_id.should eq(id)
        found.line_count.should eq(7)
        found.halves.map(&.hash).to_a.sort.should eq([mine[0], theirs[0]].sort)
        found.halves.find { |half| half.hash == theirs[0] }.not_nil!.origin.should start_with("arrived with the drain of ")
        found.halves.find { |half| half.hash == mine[0] }.not_nil!.origin.should start_with("this file's own before the drain of ")
        scan.hints.should be_empty
      end
    end
  end

  it "reports nothing when only the copy saved (the merge took one side)" do
    with_drained(home_saves: false) do |path, id, _mine, theirs|
      with_db(path) do |db|
        rows(db, id).map(&.[1]).should eq(COPY_RULES)
        # Home's version and the copy's share no line id here either, so
        # the union is what tells this apart from a doubling.
        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.should be_empty
        scan.hints.should be_empty
        scan.carriers.should eq(1)
      end
    end
  end

  it "reports nothing on a notebook with no doubled guidance" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Plain", body: "x")
      Burl::Guidance.new(db.db).set(note.id, ["one", "", "two", ""])
      scan = Burl::GuidanceRepair.scan(db)
      scan.doubled.should be_empty
      scan.hints.should be_empty # repeated blank lines are not a hint
      scan.carriers.should eq(1)
    end
  end

  it "does not call a guidance doubled once a line was added after the doubling" do
    with_drained do |path, id, _mine, _theirs|
      with_db(path) do |db|
        Burl::Guidance.new(db.db).set(id, rows(db, id).map(&.[1]) + ["rule five"])
        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.should be_empty
        scan.hints.map(&.note_id).should eq([id])
        scan.hints.first.joined_at.should_not be_nil
      end
    end
  end

  it "does not call a guidance doubled once a line's text changed after the doubling" do
    with_drained do |path, id, _mine, _theirs|
      with_db(path) do |db|
        Burl::Guidance.new(db.db).set_line(rows(db, id).first[0], "rule zero")
        Burl::GuidanceRepair.scan(db).doubled.should be_empty
      end
    end
  end

  it "does not call a guidance doubled when one version's lines are out of their order" do
    with_drained do |path, id, mine, _theirs|
      with_raw(path) do |raw|
        a, b = mine[1][0][0], mine[1][1][0]
        oa = raw.scalar("SELECT ordinal FROM guidance_blocks WHERE stable_id = ?", a).as(String)
        ob = raw.scalar("SELECT ordinal FROM guidance_blocks WHERE stable_id = ?", b).as(String)
        raw.exec "UPDATE guidance_blocks SET ordinal = 'tmp' WHERE stable_id = ?", a
        raw.exec "UPDATE guidance_blocks SET ordinal = ? WHERE stable_id = ?", oa, b
        raw.exec "UPDATE guidance_blocks SET ordinal = ? WHERE stable_id = ?", ob, a
      end
      with_db(path) do |db|
        Burl::Merkle.new(db.db).touch!(id)
        Burl::GuidanceRepair.scan(db).doubled.should be_empty
      end
    end
  end

  it "gives a hint, and no repair, when every id was re-minted after the doubling" do
    with_drained do |path, id, _mine, _theirs|
      with_db(path) do |db|
        legacy_save(db, id, rows(db, id).map(&.[1]))
        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.should be_empty
        scan.hints.map(&.note_id).should eq([id])
      end
    end
  end

  it "refuses to name versions when two drains' versions both explain the guidance" do
    with_drained do |path, id, _mine, _theirs|
      with_db(path) do |db|
        doubled = Burl::Guidance.new(db.db).of(id)
        merkle = Burl::Merkle.new(db.db)
        # Two more trees whose versions split the same lines another way,
        # the first three rows and the rest, and a drain recorded as having
        # joined them over the same base.
        roots = {doubled[0, 3], doubled[3..], doubled}.map do |part|
          Burl::WriteTransaction.open(db.db) do |conn|
            conn.exec "DELETE FROM guidance_blocks WHERE note_id = ?", id
            part.each do |line|
              conn.exec "INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id) VALUES (?, ?, ?, ?)",
                id, line.ordinal, line.text, line.stable_id
            end
          end
          merkle.touch!(id)
          merkle.pin!("spec:#{UUID.random.hexstring}")
          merkle.root_hash
        end
        db.db.exec <<-SQL, Burl::Merkle.bin(roots[1]), Burl::Merkle.bin(roots[0])
          INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root, merged_root, state)
          SELECT 'second', 'copy', fork_root, ?, ?, merged_root, 'accepted' FROM imports LIMIT 1
          SQL
        db.save
        rows(db, id).should eq(doubled.map { |line| {line.stable_id, line.text} })

        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.should be_empty
        scan.ambiguous.map(&.note_id).should eq([id])
      end
    end
  end

  it "reports nothing when each side added lines to no guidance at all (burl-support P1)" do
    with_drained(base: nil, home_lines: ["home rule a", "home rule b"],
      copy_lines: ["copy rule c", "copy rule d"], legacy: false) do |path, id, _mine, _theirs|
      with_db(path) do |db|
        rows(db, id).size.should eq(4) # the fixture fired: both sides, interleaved
        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.should be_empty
        scan.unconfirmed.should be_empty
        scan.hints.should be_empty
      end
    end
  end

  it "reports nothing when each side added a line to a shared guidance (burl-support P1b)" do
    with_drained(base: ["shared"], home_lines: ["shared", "home add"],
      copy_lines: ["copy add", "shared"], legacy: false) do |path, id, _mine, _theirs|
      with_db(path) do |db|
        rows(db, id).map(&.[1]).sort.should eq(["copy add", "home add", "shared"])
        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.should be_empty
        scan.hints.should be_empty
      end
    end
  end

  it "reports nothing for two additions whose recorded base is older than their common point" do
    with_drained(base: ["shared"], home_lines: ["shared", "home add"],
      copy_lines: ["copy add", "shared"], legacy: false) do |path, id, _mine, _theirs|
      # A base tree older than the guidance both copies started from, as
      # checkpoint thinning can leave a merge (plan 280's thinning finding):
      # it shares no id with either side, and the two sides share "shared".
      with_db(path) do |db|
        merged = Burl::Guidance.new(db.db).of(id)
        legacy_save(db, id, ["an older rule"])
        older = db.merkle.root_hash
        db.merkle.pin!("spec:older")
        Burl::WriteTransaction.open(db.db) do |conn|
          conn.exec "DELETE FROM guidance_blocks WHERE note_id = ?", id
          merged.each do |line|
            conn.exec "INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id) VALUES (?, ?, ?, ?)",
              id, line.ordinal, line.text, line.stable_id
          end
        end
        db.merkle.touch!(id)
        db.save
        db.db.exec "UPDATE imports SET fork_root = ?", Burl::Merkle.bin(older)
      end
      with_db(path) do |db|
        rows(db, id).map(&.[1]).sort.should eq(["copy add", "home add", "shared"])
        Burl::GuidanceRepair.scan(db).doubled.should be_empty
      end
    end
  end

  it "reports nothing when the copy edited the base's lines while home replaced them" do
    with_drained(base: ["rule one", "rule two"], home_lines: ["home one", "home two"],
      copy_lines: ["rule one, edited", "rule two, edited"], copy_legacy: false) do |path, id, _mine, _theirs|
      with_db(path) do |db|
        rows(db, id).map(&.[1]).sort.should eq(["home one", "home two", "rule one, edited", "rule two, edited"]) # the drain kept the edits
        Burl::GuidanceRepair.scan(db).doubled.should be_empty
      end
    end
  end

  it "finds the doubling when both sides saved the same text (burl-support P10)" do
    same = ["rule one", "rule two", "rule three"]
    with_drained(home_lines: same, copy_lines: same) do |path, id, mine, theirs|
      with_db(path) do |db|
        rows(db, id).size.should eq(6)
        Burl::GuidanceRepair.scan(db).doubled.first.halves.map(&.hash).to_a.sort.should eq([mine[0], theirs[0]].sort)
      end
    end
  end

  it "cannot confirm a doubling whose base tree is gone, and offers no repair" do
    with_drained do |path, id, mine, theirs|
      with_raw(path) { |raw| raw.exec "UPDATE imports SET fork_root = zeroblob(32)" }
      with_db(path) do |db|
        scan = Burl::GuidanceRepair.scan(db)
        scan.doubled.should be_empty
        scan.unconfirmed.map(&.note_id).should eq([id])
        scan.unconfirmed.first.hashes.to_a.sort.should eq([mine[0], theirs[0]].sort)
      end
    end
  end
end

describe "burl-backend repair-guidance PATH (the dry run)" do
  it "prints both versions, exits 3, and leaves a v32 file byte for byte as it was" do
    with_drained do |path, id, mine, theirs|
      to_v32!(path)
      user_version(path).should eq(32)
      before = sha(path)
      File.exists?("#{path}-wal").should be_false

      run = cli("repair-guidance", path)
      run.status.should eq(3)
      run.stdout.should contain(%(note #{id} "G"))
      run.stdout.should contain("guidance is two versions interleaved, 7 lines")
      run.stdout.should contain("#{mine[0][0, 12]}  4 lines")
      run.stdout.should contain("#{theirs[0][0, 12]}  3 lines")
      run.stdout.should contain(%(only in #{mine[0][0, 12]}: 2 lines, first: "rule two"))
      run.stdout.should contain(%(only in #{theirs[0][0, 12]}: 1 line, first: "rule TWO"))
      run.stdout.should contain("to keep one: burl-backend repair-guidance #{path} --keep=HASH")
      run.stdout.should contain("nothing written")

      # Read before anything else opens the file: a read-write close would
      # tidy away the `-wal` and `-shm` a read-only open leaves behind.
      sha(path).should eq(before)
      header_user_version(path).should eq(32)
      File.size("#{path}-wal").should eq(0) if File.exists?("#{path}-wal")
      user_version(path).should eq(32)

      # The control: an ordinary open of the same file migrates it, so the
      # unchanged version above is the dry run's doing.
      Burl::Database.open(path).close
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "says nothing is doubled, and exits 0, on an undoubled notebook" do
    with_drained(home_saves: false) do |path, _id, _mine, _theirs|
      run = cli("repair-guidance", path)
      run.status.should eq(0)
      run.stdout.should eq("no doubled guidance (1 note carries guidance)\nnothing written\n")
    end
  end

  it "prints the hint for a doubling it cannot split" do
    with_drained do |path, id, _mine, _theirs|
      with_db(path) { |db| legacy_save(db, id, rows(db, id).map(&.[1])) }
      run = cli("repair-guidance", path)
      run.status.should eq(0)
      run.stdout.should contain(%(note #{id} "G": 2 non-blank lines repeat; no two earlier versions explain it, so nothing can be repaired automatically))
    end
  end
end

describe "burl-backend repair-guidance PATH --keep=HASH (the apply)" do
  it "keeps home's version: its rows, and its hash exactly" do
    with_drained do |path, id, mine, _theirs|
      other_before = with_db(path) { |db| note_titled(db, "Other").body }
      run = cli("repair-guidance", path, "--keep=#{mine[0][0, 12]}")
      run.stderr.should eq("")
      run.status.should eq(0)
      run.stdout.should contain(%(note "G": kept #{mine[0][0, 12]} (4 lines), removed 3 lines))
      with_db(path) do |db|
        rows(db, id).should eq(mine[1])
        guidance_hash(db, id).should eq(mine[0])
        note_titled(db, "Other").body.should eq(other_before)
        Burl::GuidanceRepair.scan(db).doubled.should be_empty
      end
    end
  end

  it "keeps the copy's version when that is the one named" do
    with_drained do |path, id, _mine, theirs|
      cli("repair-guidance", path, "--keep=#{theirs[0]}").status.should eq(0)
      with_db(path) do |db|
        rows(db, id).should eq(theirs[1])
        guidance_hash(db, id).should eq(theirs[0])
      end
    end
  end

  it "pins the doubled tree before writing, so the removed version can be recovered" do
    with_drained do |path, id, mine, theirs|
      doubled = with_db(path) { |db| guidance_hash(db, id) }
      cli("repair-guidance", path, "--keep=#{mine[0]}").status.should eq(0)
      with_db(path) do |db|
        merkle = Burl::Merkle.new(db.db)
        pin = db.db.query_one("SELECT hex(hash) FROM merkle_roots WHERE kind = 'pin' AND name LIKE 'guidance-repair:%'", as: String).downcase
        g = merkle.root_children(pin).map { |hash| merkle.note_object(hash) }.find { |note| note.title == "G" }.not_nil!
        g.guidance.should eq(doubled)
        merkle.guidance_object(doubled).blocks.size.should eq(7)
      end
    end
  end

  it "refuses a hash that is not one of the two versions, and writes nothing" do
    with_drained do |path, _id, _mine, _theirs|
      before = sha(path)
      run = cli("repair-guidance", path, "--keep=0123456789ab")
      run.status.should eq(1)
      run.stderr.should contain("0123456789ab is not one of the two versions of any doubled guidance")
      sha(path).should eq(before)
    end
  end

  it "refuses a hash shorter than the twelve characters the dry run prints" do
    with_drained do |path, _id, mine, _theirs|
      run = cli("repair-guidance", path, "--keep=#{mine[0][0, 6]}")
      run.status.should eq(1)
      run.stderr.should contain("at least 12")
    end
  end

  it "refuses on a notebook with no doubled guidance" do
    with_drained(home_saves: false) do |path, _id, _mine, theirs|
      run = cli("repair-guidance", path, "--keep=#{theirs[0]}")
      run.status.should eq(1)
      run.stderr.should contain("is not one of the two versions of any doubled guidance")
    end
  end

  it "refuses a file below this build's format, and leaves it as it was" do
    with_drained do |path, _id, mine, _theirs|
      to_v32!(path)
      before = sha(path)
      run = cli("repair-guidance", path, "--keep=#{mine[0]}")
      run.status.should eq(1)
      run.stderr.should contain("upgrade burl on this machine first, then run this again")
      sha(path).should eq(before)
      user_version(path).should eq(32)
    end
  end

  it "refuses an archived note's guidance" do
    with_drained do |path, id, mine, _theirs|
      with_db(path) { |db| Burl::Archive.archive!(Burl::Notes.new(db.db), id); db.save }
      run = cli("repair-guidance", path, "--keep=#{mine[0]}")
      run.status.should eq(1)
      with_db(path) { |db| rows(db, id).size.should eq(7) }
    end
  end

  it "writes nothing when the rows left would not be the kept version exactly" do
    with_drained do |path, id, mine, _theirs|
      # A span on one kept row that the kept version never had: removing
      # the other version's rows would leave guidance that is neither.
      with_raw(path) do |raw|
        raw.exec %(UPDATE guidance_blocks SET rich_spans = '[{"start":0,"end":4,"bold":true}]' WHERE stable_id = ?), mine[1][0][0]
      end
      run = cli("repair-guidance", path, "--keep=#{mine[0]}")
      run.status.should eq(1)
      run.stderr.should contain("would not be #{mine[0][0, 12]}")
      with_db(path) do |db|
        rows(db, id).size.should eq(7)
        db.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'guidance-repair:%'").should eq(0)
      end
    end
  end
end

describe "burl-backend repair-guidance (burl-support's findings)" do
  it "says why it cannot repair a doubling whose base tree is gone, and refuses --keep" do
    with_drained do |path, id, mine, _theirs|
      with_raw(path) { |raw| raw.exec "UPDATE imports SET fork_root = zeroblob(32)" }
      run = cli("repair-guidance", path)
      run.status.should eq(0)
      run.stdout.should contain(%(note #{id} "G": its guidance is the two versions))
      run.stdout.should contain("the tree before that drain is gone, so a doubling cannot be told from two real additions")
      # GUIDANCEREPAIR cosmetics (b): the first line does not read as all clear.
      run.stdout.lines.first.should eq("nothing can be repaired automatically, but 1 note's guidance looks doubled (1 note carries guidance):")
      run.stdout.should_not contain("no doubled guidance")
      # (a): --keep with a hash this dry run printed says why it cannot be kept.
      kept = cli("repair-guidance", path, "--keep=#{mine[0]}")
      kept.status.should eq(1)
      kept.stderr.should contain("#{mine[0]} is one of the two versions in note #{id} \"G\"")
      kept.stderr.should contain("neither version can be kept by hash; nothing written")
      kept.stderr.should_not contain("is not one of the two versions")
    end
  end

  it "prints a hint for a doubled guidance edited since, when its versions share no text" do
    with_drained(home_lines: ["alpha", "beta", "gamma"], copy_lines: ["one", "TWO", "three"]) do |path, id, _mine, _theirs|
      with_db(path) do |db|
        rows(db, id).size.should eq(6)
        current_save(db, id, rows(db, id).map(&.[1]).reject { |text| text == "TWO" })
      end
      run = cli("repair-guidance", path)
      run.status.should eq(0)
      run.stdout.should contain(%(note #{id} "G": it holds lines of two versions the drain of ))
      run.stdout.should contain("edited since, so nothing can be repaired automatically")
    end
  end

  it "says --keep must be lowercase" do
    with_drained do |path, _id, mine, _theirs|
      # Plan 280 FLAKY KEEPCASE: twelve hex characters are all digits about
      # one run in 280, and then upcase changes nothing and the command
      # succeeds. `--keep` takes any prefix of twelve or more, so the
      # prefix grows until it holds a letter (all 64 digits: ~1 in 10^13),
      # and the control says the upcased argument really differs.
      length = (12..mine[0].size).find { |n| mine[0][0, n].matches?(/[a-f]/) } || mine[0].size
      prefix = mine[0][0, length]
      prefix.upcase.should_not eq(prefix)
      run = cli("repair-guidance", path, "--keep=#{prefix.upcase}")
      run.status.should eq(1)
      run.stderr.should contain("lowercase")
    end
  end

  it "reports the repair as written when a reader stops only the checkpoint (burl-support P5)" do
    with_short_busy_timeout do
      with_drained do |path, id, mine, _theirs|
        other = Burl::Database.open(path)
        begin
          other.db.exec "BEGIN"
          other.db.scalar("SELECT count(*) FROM guidance_blocks WHERE note_id = ?", id).should eq(7)
          run = cli("repair-guidance", path, "--keep=#{mine[0][0, 12]}")
          other.db.exec "COMMIT"
          run.stderr.should eq("")
          run.status.should eq(0)
          run.stdout.should contain(%(note "G": kept #{mine[0][0, 12]} (4 lines), removed 3 lines))
          run.stdout.should contain("the repair is written, but another program holds #{path} open")
          rows(other, id).should eq(mine[1])
        ensure
          other.close
        end
      end
    end
  end
end
