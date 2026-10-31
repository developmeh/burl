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
