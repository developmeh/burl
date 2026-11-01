require "./spec_helper"
require "../src/burl/cli"
require "digest/sha256"

# `burl-backend audit-drains` (BUG MERKLEORPHAN, plan 280): the notes a
# past drain deleted that both sides still had. The fixture is the bug's
# own shape -- a copy moves Holder, which has children, under a note it
# made -- drained for real.

private record Run, status : Int32, stdout : String, stderr : String

private def cli(*argv : String) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

# Home has Holder > Plan > Plan child, Second child. The copy moves Holder
# under Wrapper, and home drains it. Yields home's path, closed.
private def with_drained_home(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      notes = Burl::Notes.new(home.db)
      holder = notes.create(nil, "Holder", body: "holder line")
      plan = notes.create(holder.id, "Plan", body: "plan line")
      notes.create(plan.id, "Plan child", body: "child line")
      notes.create(plan.id, "Second child", body: "second line")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      copy_notes = Burl::Notes.new(copy.db)
      wrapper = copy_notes.create(nil, "Wrapper")
      copy_notes.move(note_titled(copy, "Holder").id, wrapper.id, copy_notes.next_sort_key(wrapper.id))
      copy.save
      copy.close

      home.import_from!(copy_path)
      home.save
      home.close
      yield home_path
    end
  end
end

# What the drain did before the fix: delete Plan and its children at
# home, and record the tree that left as the drain's merged root.
private def lose_the_children(path : String) : Nil
  home = Burl::Database.open(path)
  begin
    Burl::Notes.new(home.db).delete(note_titled(home, "Plan").id)
    root = home.merkle.rebuild!
    home.db.exec("UPDATE imports SET merged_root = :root", Burl::Merkle.bin(root))
    home.save
  ensure
    home.close
  end
end

private def file_bytes(path : String) : String
  Digest::SHA256.hexdigest(File.read(path))
end

# Opening a WAL-mode file, even read-only, leaves SQLite's `-wal` beside
# it, as `report` and `snapshot` do through the same opener. A write
# would be a frame in it.
private def wal_frames?(path : String) : Bool
  File.exists?("#{path}-wal") && File.size("#{path}-wal") > 0
end

describe "burl-backend audit-drains" do
  it "finds nothing lost after the drain that used to lose Plan and its children" do
    with_drained_home do |path|
      run = cli("audit-drains", path)
      run.stdout.should contain("clean")
      run.stdout.should contain("1 drain(s): 0 with lost notes, 0 that may have, 1 clean, 0 partly checked with nothing missing, 0 cannot be checked")
      run.status.should eq(Burl::CLI::OK)
    end
  end

  it "names each note a drain deleted that both sides had, and whether its text is kept" do
    with_drained_home do |path|
      lose_the_children(path)
      run = cli("audit-drains", path)
      run.stdout.should contain("lost 3 note(s)")
      ["Plan", "Plan child", "Second child"].each do |title|
        run.stdout.should match(/#{Regex.escape(title.inspect)}  text kept in the tree before the drain; not in the notebook now/)
      end
      run.stdout.should_not contain(%("Holder"))
      run.status.should eq(Burl::CLI::LOST)

      audit = Burl::Database.open_reader(path)
      begin
        lost = Burl::DrainAudit.run(audit).first.lost
        lost.find { |l| l.title == "Plan child" }.not_nil!.text.should eq("child line")
      ensure
        audit.close
      end
    end
  end

  it "says a drain whose trees are gone cannot be checked, rather than clean" do
    with_drained_home do |path|
      home = Burl::Database.open(path)
      begin
        home.db.exec("UPDATE imports SET merged_root = :root, theirs_root = :root", Burl::Merkle.bin("ab" * 32))
        home.save
      ensure
        home.close
      end
      run = cli("audit-drains", path)
      run.stdout.should contain("cannot be checked: the copy and merged trees are no longer kept")
      run.stdout.should contain("0 clean, 0 partly checked with nothing missing, 1 cannot be checked")
      run.status.should eq(Burl::CLI::OK)
    end
  end

  # Only the tree after the drain is gone: the notes both sides had that
  # the notebook lacks now are named, as possibly lost.
  it "names the notes both sides had that are gone now, when only the merged tree is gone" do
    with_drained_home do |path|
      lose_the_children(path)
      home = Burl::Database.open(path)
      begin
        home.db.exec("UPDATE imports SET merged_root = :root", Burl::Merkle.bin("ab" * 32))
        home.save
      ensure
        home.close
      end
      run = cli("audit-drains", path)
      run.stdout.should contain("the merged tree is no longer kept; 3 note(s) both sides had are not in the notebook now")
      run.stdout.should contain(%("Plan child"  text kept in the tree before the drain; not in the notebook now))
      run.stdout.should contain("0 with lost notes, 1 that may have")
      run.status.should eq(Burl::CLI::LOST)
    end
  end

  it "control: names nothing when only the merged tree is gone and every note is still here" do
    with_drained_home do |path|
      home = Burl::Database.open(path)
      begin
        home.db.exec("UPDATE imports SET merged_root = :root", Burl::Merkle.bin("ab" * 32))
        home.save
      ensure
        home.close
      end
      run = cli("audit-drains", path)
      run.stdout.should contain("0 note(s) both sides had are not in the notebook now")
      run.stdout.should contain("0 that may have, 0 clean, 1 partly checked with nothing missing")
      run.status.should eq(Burl::CLI::OK)
    end
  end

  it "writes nothing to the notebook it reads" do
    with_drained_home do |path|
      lose_the_children(path)
      before = file_bytes(path)
      wal_frames?(path).should be_false
      cli("audit-drains", path).status.should eq(Burl::CLI::LOST)
      file_bytes(path).should eq(before)
      wal_frames?(path).should be_false
    end
  end
end

# Plan 280 backlog (b), lane-auditdamaged: a drain's trees that hold a
# damaged note. A tree whose object does not parse used to read as one
# that was collected, so a drain whose trees were all kept was reported
# "no longer kept", and no note was named.

# The object home stores Second child as, which the fixture's drain never
# changed, so its pre-import, copy and merged trees all name it.
private def second_child_hash(home : Burl::Database) : String
  Burl::Merkle.hex(home.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?",
    note_titled(home, "Second child").id, as: Bytes))
end

# The object's edges dropped, so it no longer parses: the damage
# `Merkle#unreadable_note_reason` names, in a note tag this build reads.
private def drop_edges!(home : Burl::Database, hash : String) : Nil
  home.db.exec("DELETE FROM object_edges WHERE parent_hash = ?", Burl::Merkle.bin(hash))
  home.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
end

private def roots_held?(home : Burl::Database) : Bool
  roots = home.db.query_one("SELECT pre_import_root, theirs_root, merged_root FROM imports",
    as: {Bytes, Bytes, Bytes})
  roots.all? { |root| home.merkle.object(Burl::Merkle.hex(root)) }
end

describe "burl-backend audit-drains over a damaged note" do
  it "names a note the drain's trees hold that cannot be read, and says it may have lost notes" do
    with_drained_home do |path|
      id = 0_i64
      home = Burl::Database.open(path)
      begin
        id = note_titled(home, "Second child").id
        drop_edges!(home, second_child_hash(home))
        # The fixture fired: the object is damaged and every tree is kept.
        roots_held?(home).should be_true
        home.save
      ensure
        home.close
      end
      run = cli("audit-drains", path)
      run.stdout.should contain(%(cannot be checked: note #{id} "Second child" is stored in a form this burl cannot read))
      run.stdout.should_not contain("no longer kept")
      run.stdout.should contain("0 with lost notes, 1 that may have, 0 clean")
      run.status.should eq(Burl::CLI::LOST)
    end
  end

  it "says what it knows of a damaged object that no note here is stored as" do
    with_drained_home do |path|
      home = Burl::Database.open(path)
      hash = ""
      begin
        hash = second_child_hash(home)
        # Home moves on from that version, so no note is stored as it.
        Burl::Notes.new(home.db).rename(note_titled(home, "Second child").id, "Second child, renamed")
        home.db.query_one("SELECT count(*) FROM note_hashes WHERE hash = ?", Burl::Merkle.bin(hash), as: Int64).should eq(0)
        drop_edges!(home, hash)
        roots_held?(home).should be_true
        home.save
      ensure
        home.close
      end
      run = cli("audit-drains", path)
      run.stdout.should contain("cannot be checked: an object these trees name (#{hash[0, 12]}…) cannot be read, " \
                                "and no note in this notebook is stored as it")
      run.status.should eq(Burl::CLI::LOST)
    end
  end

  # The no-standing case: home's live object damaged after the drain,
  # the way `unreadable_note_actions_spec` damages one. The drain's own
  # trees still name the intact object, so there is nothing to report.
  it "control: still reads clean when only home's live object is damaged since" do
    with_drained_home do |path|
      home = Burl::Database.open(path)
      begin
        id = note_titled(home, "Second child").id
        body = home.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                                 "WHERE nh.note_id = ?", id, as: String)
        twin = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
        home.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
          Burl::Merkle.bin(twin), body.bytesize, body
        home.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(twin), id
        home.merkle.update_root!
        home.merkle.unreadable_note_reason(twin).not_nil!.should contain("edge(s)")
        home.save
      ensure
        home.close
      end
      run = cli("audit-drains", path)
      run.stdout.should contain("1 clean")
      run.status.should eq(Burl::CLI::OK)
    end
  end

  # burl-support's A1: with only the merged tree damaged, the trees before
  # it still name the notes both sides had that are not here now, as the
  # merged-tree-gone case does. The copy renames Plan child and home edits
  # its text, so the drain writes a version of it no earlier tree holds;
  # home deletes Second child after the drain.
  it "still names the notes both sides had that are gone now, when only the merged tree is damaged" do
    with_scratch_path do |path|
      with_scratch_path do |copy_path|
        home = Burl::Database.create(path)
        notes = Burl::Notes.new(home.db)
        holder = notes.create(nil, "Holder", body: "holder line")
        plan = notes.create(holder.id, "Plan", body: "plan line")
        notes.create(plan.id, "Plan child", body: "child line")
        notes.create(plan.id, "Second child", body: "second line")
        home.save
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        Burl::Notes.new(copy.db).rename(note_titled(copy, "Plan child").id, "Plan child, renamed")
        copy.save
        copy.close
        blocks = Burl::Blocks.new(home.db)
        blocks.set_text(blocks.of(note_titled(home, "Plan child").id).first.stable_id, "child line, home")
        home.import_from!(copy_path).conflict_count.should eq(0)
        merged = note_titled(home, "Plan child, renamed")
        merged.body.should eq("child line, home")
        notes.delete(note_titled(home, "Second child").id)
        drop_edges!(home, Burl::Merkle.hex(home.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?",
          merged.id, as: Bytes)))
        home.save
        home.close

        run = cli("audit-drains", path)
        run.stdout.should contain(%(cannot be checked: note #{merged.id} "Plan child, renamed" is stored in a form this burl cannot read; ) +
                                  "1 note(s) both sides had are not in the notebook now, deleted by the drain or since")
        run.stdout.should contain(%("Second child"  text kept in the tree before the drain; not in the notebook now))
        run.status.should eq(Burl::CLI::LOST)
      end
    end
  end

  # burl-support's A2: a collected object earlier in the walk no longer
  # hides a damaged one after it.
  it "names a damaged note in a tree that has also lost an object to collection" do
    with_drained_home do |path|
      id = 0_i64
      home = Burl::Database.open(path)
      begin
        gone = second_child_hash(home)
        id = note_titled(home, "Plan child").id
        Burl::Notes.new(home.db).delete(note_titled(home, "Second child").id)
        home.db.exec("DELETE FROM objects WHERE hash = ?", Burl::Merkle.bin(gone))
        home.merkle.object(gone).should be_nil
        drop_edges!(home, Burl::Merkle.hex(home.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?",
          id, as: Bytes)))
        home.save
      ensure
        home.close
      end
      run = cli("audit-drains", path)
      run.stdout.should contain(%(cannot be checked: note #{id} "Plan child" is stored in a form this burl cannot read))
      run.status.should eq(Burl::CLI::LOST)
    end
  end
end
