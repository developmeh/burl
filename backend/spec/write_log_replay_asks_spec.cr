require "./spec_helper"

# WLOG-5 (plan 2320, ADR-0070 section 4): a kept save whose base is
# stale or unknown replays as a question, never as a clean overwrite.
# A stale base merges three ways and queues a line both sides changed.
# An unknown base takes Paul's force ruling of 2026-11-22: a line with
# text keeps it and the entry's version is queued as "sent", a line with
# no id is added, and nothing with text is deleted (coordinator,
# 2026-12-07). A queued line's time is when it was typed.

private AT = "2026-12-05T09:30:00.000Z"

private def wra_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

private def wra_keep(path : String, stable_id : String, base : String, change : Array({String?, String})) : Nil
  wra_raw(path) do |raw|
    raw.exec "INSERT INTO write_log (at, note, kind, base, change, writer) VALUES (?, ?, 'save', ?, ?, 'spec')",
      AT, stable_id, base, change.to_json
  end
end

private def wra_entries(path : String) : Int64
  wra_raw(path) { |raw| raw.scalar("SELECT COUNT(*) FROM write_log").as(Int64) }
end

# Every pending conflict row on the file: line, theirs, origin, created_at.
private def wra_queued(path : String) : Array({String, String, String, String})
  wra_raw(path) do |raw|
    raw.query_all("SELECT block_stable_id, theirs_text, origin, created_at FROM write_conflicts " \
                  "WHERE resolved_at IS NULL ORDER BY id", as: {String, String, String, String})
  end
end

# A file with note Alpha holding `body`, closed; yields its path, the
# note and its blocks.
private def wra_file(body : String, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    note = Burl::Notes.new(db.db).create(nil, "Alpha", body: body)
    blocks = Burl::Blocks.new(db.db).of(note.id)
    db.save
    db.close
    yield path, note, blocks
  end
end

private def wra_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
end

private def wra_pairs(blocks : Array(Burl::Blocks::Block)) : Array({String?, String})
  blocks.map { |block| {block.stable_id.as(String?), block.text} }
end

describe "replaying a kept save whose base is stale or unknown (WLOG-5)" do
  it "with a stale base: lands a line only the entry changed, and asks about one both changed" do
    wra_file("one\ntwo\nthree") do |path, note, blocks|
      ids = blocks.map(&.stable_id.as(String?))
      wra_keep(path, note.stable_id, Burl::WriteLog.base_of(blocks),
        [{ids[0], "ONE"}, {ids[1], "two"}, {ids[2], "THREE"}])
      wra_open(path) do |db, notes|
        # The newer burl changed line three after the entry was kept.
        notes.set_body_lines(note.id, [{ids[0], "one"}, {ids[1], "two"}, {ids[2], "3"}])
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(note.id).not_nil!.body.should eq("ONE\ntwo\n3")
        wra_queued(path).should eq([{ids[2].not_nil!, "THREE", "submitted", AT}])
        wra_entries(path).should eq(0)
      end
    end
  end

  it "with an unknown base from set_body: overwrites no text, asks about the changed line, duplicates nothing" do
    wra_file("one\ntwo") do |path, note, blocks|
      wra_keep(path, note.stable_id, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), "one"}, {nil.as(String?), "TWO"}])
      wra_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
        wra_queued(path).should eq([{blocks[1].stable_id, "TWO", "submitted", AT}])
        wra_entries(path).should eq(0)
      end
    end
  end

  it "with an unknown base from set_body: never deletes a line with text" do
    wra_file("one\ntwo\nthree") do |path, note, _blocks|
      # The older burl's set_body dropped "two".
      wra_keep(path, note.stable_id, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), "one"}, {nil.as(String?), "three"}])
      wra_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo\nthree")
        wra_entries(path).should eq(0)
      end
    end
  end

  it "with an unknown base from an append: the added lines land, and the rest is untouched" do
    wra_file("one\ntwo") do |path, note, blocks|
      wra_keep(path, note.stable_id, Burl::WriteLog::UNKNOWN_BASE,
        wra_pairs(blocks) + [{nil.as(String?), ""}, {nil.as(String?), "three"}])
      wra_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo\n\nthree")
        wra_queued(path).should be_empty
        wra_entries(path).should eq(0)
      end
    end
  end

  it "with an unknown base from set_body_lines: asks about a line with text, fills an empty one" do
    wra_file("one\n\nthree") do |path, note, blocks|
      ids = blocks.map(&.stable_id.as(String?))
      wra_keep(path, note.stable_id, Burl::WriteLog::UNKNOWN_BASE, [{ids[0], "ONE"}, {ids[1], "two"}, {ids[2], "three"}])
      wra_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo\nthree")
        wra_queued(path).should eq([{ids[0].not_nil!, "ONE", "submitted", AT}])
      end
    end
  end
end
