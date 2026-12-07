require "./spec_helper"
require "digest/sha256"
require "../src/burl/cli"
require "../src/burl/fork"
require "./support/fork_held_rig"

# Plan 280, ORPHANFORKS (Paul, 2026-11-19: "List only, I'll forget by
# hand"): `burl-backend forks PATH` lists the forks a serve made for a
# phone, with what each holds, and writes nothing.

# A closed home with two notes and a fork of each: one a serve made for a
# phone (SERVED_REASON on its pin), one a person made with `fork`. Two
# notes, because two forks of one note are one tree, which both pins hold,
# so neither would hold anything alone. Yields the home's path and the two
# copy ids.
private def with_forked_home(&)
  with_scratch_path do |home_path|
    with_scratch_path do |served_path|
      with_scratch_path do |person_path|
        db = Burl::Database.create(home_path)
        served = person = ""
        begin
          notes = Burl::Notes.new(db.db)
          active = notes.create(nil, "Active", body: "The subtree the phone holds.")
          other = notes.create(nil, "Other", body: "A fork somebody made by hand.")
          db.save
          served = Burl::Fork.write!(db, active.id, served_path, reason: Burl::Fork::SERVED_REASON).copy_id
          person = Burl::Fork.write!(db, other.id, person_path).copy_id
          db.save
        ensure
          db.close
        end
        yield home_path, served, person
      end
    end
  end
end

private def run_forks(path : String) : {Int32, String, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  code = Burl::CLI.run(["forks", path], stdout, stderr)
  {code, stdout.to_s, stderr.to_s}
end

private def digest(path : String) : String
  Digest::SHA256.new.file(path).final.hexstring
end

describe "burl-backend forks (plan 280, ORPHANFORKS)" do
  it "lists a fork served to a phone, with its note and what it holds, and the forget line" do
    with_forked_home do |home, served, _person|
      code, out, _err = run_forks(home)
      code.should eq(Burl::CLI::OK)
      line = out.lines.find(&.starts_with?(served)).not_nil!
      line.should contain("never drained")
      line.should contain(%(fork of "Active"))
      held = line.match(/holds (\d+) object\(s\), (\d+) bytes/).not_nil!
      held[1].to_i.should be > 0
      held[2].to_i.should be > 0
      out.should contain("burl-backend forget #{home} COPY_ID")
    end
  end

  # The absence control for the line above: the same kind of fork, made by
  # a person, is a copy `copies` lists and this does not.
  it "leaves out a fork a person made with fork" do
    with_forked_home do |home, _served, person|
      _code, out, _err = run_forks(home)
      out.should_not contain(person)
    end
  end

  it "leaves out a served fork once it is forgotten" do
    with_forked_home do |home, served, _person|
      db = Burl::Database.open(home)
      begin
        db.forget_copy!(served).should be_true
      ensure
        db.close
      end
      _code, out, _err = run_forks(home)
      out.should_not contain(served)
      out.should contain("no forks served to a phone")
    end
  end

  # What a fork "holds" is what forgetting it alone would free. Two served
  # forks of one note pin one tree, so each holds nothing by itself: the
  # other pin keeps it.
  it "counts as held only what no other root keeps: two forks of one note hold nothing alone" do
    with_scratch_path do |home|
      with_scratch_path do |first_path|
        with_scratch_path do |second_path|
          db = Burl::Database.create(home)
          first = second = ""
          begin
            note = Burl::Notes.new(db.db).create(nil, "Active", body: "One subtree, forked twice.")
            db.save
            first = Burl::Fork.write!(db, note.id, first_path, reason: Burl::Fork::SERVED_REASON).copy_id
            second = Burl::Fork.write!(db, note.id, second_path, reason: Burl::Fork::SERVED_REASON).copy_id
            db.save
          ensure
            db.close
          end
          _code, out, _err = run_forks(home)
          [first, second].each do |id|
            out.lines.find(&.starts_with?(id)).not_nil!.should contain("holds 0 object(s), 0 bytes")
          end
        end
      end
    end
  end

  # FORK-HELD-PARITY (plan 2184): a note edited since its fork keeps the
  # fork's version in the note log, which compaction keeps. The old count
  # took that version as freed; this one leaves it out, and matches what
  # forgetting and compacting actually free.
  it "counts as held only what forgetting frees: a version the note log keeps is not held" do
    with_scratch_path do |home|
      with_scratch_path do |fork_path|
        copy, now = ForkHeldRig.edited_after_fork(home, fork_path)
        _code, out, _err = run_forks(home)
        line = out.lines.find(&.starts_with?(copy)).not_nil!
        said = line.match(/holds (\d+) object\(s\), (\d+) bytes/).not_nil!
        held = {said[1].to_i64, said[2].to_i64}
        old = ForkHeldRig.old_held(home, copy)
        ForkHeldRig.freed_by_forget(home, copy, now).should eq(held)
        old[0].should be > held[0]
        old[1].should be > held[1]
      end
    end
  end

  it "writes nothing: the notebook's bytes are the same after listing" do
    with_forked_home do |home, _served, _person|
      before = digest(home)
      run_forks(home)[0].should eq(Burl::CLI::OK)
      digest(home).should eq(before)
      # SQLite may leave an empty -wal beside a WAL-mode file a reader
      # opened (it did when run after cli_spec); an empty one holds no
      # write. A frame in it would be a write, and this would fail.
      wal = "#{home}-wal"
      File.size(wal).should eq(0) if File.exists?(wal)
    end
  end
end

# The list burl-ui's "Held forks..." panel shows (plan 280, ORPHANFORKS;
# REVIEW 1589): the same rows `forks` prints, as values.
describe "Burl::Fork.held_forks" do
  it "lists a fork served to a phone with its note, its state and what it holds, and not one a person made" do
    with_forked_home do |home, served, person|
      db = Burl::Database.open(home)
      begin
        rows = Burl::Fork.held_forks(db)
        rows.map(&.copy_id).should eq([served])
        rows.first.note.should eq(%("Active"))
        rows.first.drained?.should be_false
        rows.first.bytes.should be > 0
        rows.map(&.copy_id).should_not contain(person)
      ensure
        db.close
      end
    end
  end

  it "is empty once the fork is forgotten" do
    with_forked_home do |home, served, _person|
      db = Burl::Database.open(home)
      begin
        db.forget_copy!(served).should be_true
        Burl::Fork.held_forks(db).should be_empty
      ensure
        db.close
      end
    end
  end

  # FORK-HELD-PARITY (plan 2184): the bytes File > Held forks shows
  # beside Forget are the bytes forgetting frees, a version the note log
  # keeps left out.
  it "shows as held only the bytes forgetting frees: a version the note log keeps is not held" do
    with_scratch_path do |home|
      with_scratch_path do |fork_path|
        copy, now = ForkHeldRig.edited_after_fork(home, fork_path)
        db = Burl::Database.open(home)
        bytes = begin
          Burl::Fork.held_forks(db).find! { |row| row.copy_id == copy }.bytes
        ensure
          db.close
        end
        old = ForkHeldRig.old_held(home, copy)[1]
        ForkHeldRig.freed_by_forget(home, copy, now)[1].should eq(bytes)
        old.should be > bytes
      end
    end
  end
end
