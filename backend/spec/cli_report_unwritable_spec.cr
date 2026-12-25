require "./spec_helper"
require "../src/burl/cli"

# Plan 285, REVIEW 1604 Q20 (Paul, 2026-11-22): `burl-backend report` on a
# file this build cannot write refuses, with the one-line reason `merge`
# gives for the same file. A report must never describe a merge that cannot
# happen. These go through `Burl::CLI.run` on files at rest, the way a
# person meets them, and not through `Database#import_report`, which
# `drain_write_guard_spec.cr` already holds.

private record QRun, status : Int32, stdout : String, stderr : String

private def q20_cli(*argv : String) : QRun
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, captured_out, captured_err)
  QRun.new(status, captured_out.to_s, captured_err.to_s)
end

# Home and a copy of it that has moved, both at rest and closed.
private def q20_family(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      seed = Burl::Database.create(home_path)
      Burl::Notes.new(seed.db).create(nil, "Alpha", body: "one\ntwo\nthree")
      seed.save
      seed.publish_copy_to(copy_path)
      seed.close
      copy = Burl::Database.open(copy_path)
      begin
        sid = Burl::Blocks.new(copy.db).of(Burl::Notes.new(copy.db).all.find!(&.title.==("Alpha")).id)[1].stable_id
        Burl::Blocks.new(copy.db).set_text(sid, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end
      yield home_path, copy_path
    end
  end
end

private def q20_raw(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# Every note's object rewritten one tag ahead of this build, as
# `drain_write_guard_spec`'s file from the future is made.
private def q20_wind_tree_forward(path : String) : Nil
  q20_raw(path) do |db|
    future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
    db.query_all("SELECT hex(hash), body FROM objects WHERE kind = 'note'",
      as: {String, String}).each do |(hex, body)|
      ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index(',').not_nil! + 1)
      hash = Burl::Merkle.digest(ahead)
      db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
        Burl::Merkle.bin(hash), ahead.bytesize, ahead
      db.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
    end
  end
end

# The reason is a sentence: one line, no `refused`, which Paul's wording
# rule keeps out of app text, and nothing on stdout for a pipe to read.
private def q20_one_sentence(run : QRun) : Nil
  run.status.should eq(Burl::CLI::REFUSED)
  run.stdout.should be_empty
  run.stderr.lines.size.should eq(1)
  run.stderr.downcase.should_not contain("refused")
  run.stderr.should_not contain("Unhandled")
end

describe "burl-backend report on a file this build cannot write (Q20)" do
  {
    "a newer burl's tree"      => ->(home : String) { q20_wind_tree_forward(home) },
    "a schema it doesn't know" => ->(home : String) {
      q20_raw(home) do |raw|
        raw.exec "CREATE TABLE mystery_table (token TEXT PRIMARY KEY)"
        raw.exec "ALTER TABLE imports ADD COLUMN mystery_column TEXT"
      end
    },
  }.each do |what, arrange|
    it "says what to change, as merge does, for #{what}, and writes nothing" do
      q20_family do |home, copy|
        arrange.call(home)
        before = File.read(home)
        before_copy = File.read(copy)

        merge = q20_cli("merge", home, copy)
        merge.status.should eq(Burl::CLI::REFUSED)
        merge.stderr.lines.size.should eq(1)

        run = q20_cli("report", home, copy)
        q20_one_sentence(run)
        run.stderr.should eq(merge.stderr)
        (File.read(home) == before).should be_true
        (File.read(copy) == before_copy).should be_true
      end
    end
  end

  # The format number alone is bookkeeping (ADR-0025): a file stamped one
  # ahead that this build can read and write still previews, so the guard
  # is the file's contents and not the stamp.
  it "still previews a file stamped newer whose contents this build knows" do
    q20_family do |home, copy|
      q20_raw(home) { |raw| raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}" }
      run = q20_cli("report", home, copy)
      run.stderr.should be_empty
      [Burl::CLI::OK, Burl::CLI::CONFLICTS].should contain(run.status)
      run.stdout.should contain("Alpha")
    end
  end

  # An older file this build migrates is still previewed, and left as it
  # was: the migration happens on a mirror.
  it "still previews an older file, and leaves it as it was" do
    q20_family do |home, copy|
      q20_raw(home) do |raw|
        raw.exec "DROP TABLE note_seen"
        raw.exec "DROP TABLE note_seen_baseline"
        raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
      end
      before = File.read(home)
      run = q20_cli("report", home, copy)
      run.stderr.should be_empty
      [Burl::CLI::OK, Burl::CLI::CONFLICTS].should contain(run.status)
      run.stdout.should contain("Alpha")
      (File.read(home) == before).should be_true
    end
  end

  # A file that is not a notebook at all, as PATH and as COPY.
  it "names a PATH that is not a notebook, in one sentence, and writes nothing" do
    q20_family do |_, copy|
      with_scratch_path(".txt") do |text|
        File.write(text, "just some words, not a database\n" * 20)
        before = File.read(text)
        run = q20_cli("report", text, copy)
        q20_one_sentence(run)
        run.stderr.should contain(text)
        run.stderr.should contain("not a burl notebook")
        (File.read(text) == before).should be_true
      end
    end
  end

  it "names a COPY that is not a notebook, in one sentence, and writes nothing" do
    q20_family do |home, _|
      with_scratch_path(".txt") do |text|
        File.write(text, "just some words, not a database\n" * 20)
        before = File.read(home)
        run = q20_cli("report", home, text)
        q20_one_sentence(run)
        run.stderr.should contain(text)
        run.stderr.should contain("not a burl notebook")
        (File.read(home) == before).should be_true
      end
    end
  end
end
