require "./spec_helper"
require "../src/burl/mcp"

# A whole-document guidance save keeps the id of every line it keeps
# (plan 280, BUG GUIDANCEDUP AC 2).
#
# The drain merges guidance by line id. When `Guidance#set` gave every
# line a new id on each save, two copies that both saved after their
# common point had no line in common, and a drain kept every line of
# both, interleaved, reporting no conflicts. Paul's copy of Work's
# guidance came home with 178 rows for 80 texts that way.
#
# The drain examples are `guidancedup-repro.sh`'s cases (attached to note
# 1127), with the same three base lines and the same edits, drained with
# `Database#import_from!` rather than a serve and a fetch. Case 1 is the
# control: one side saved, so nothing has to pair, and it passed before
# the fix too. Every write goes through `Guidance#set`, the verb both
# `burl_guidance_write` and the guidance editor call.

private BASE_RULES = ["rule one", "rule two", "rule three"]

private def with_saved_rules(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      note = Burl::Notes.new(home.db).create(nil, "G", body: "carrier")
      Burl::Guidance.new(home.db).set(note.id, BASE_RULES)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path, note.id
    end
  end
end

# The copy's note is found by title: a published copy numbers its notes
# itself, so home's id names nothing there.
private def save_on_copy(copy_path : String, lines : Array(String)) : Nil
  copy = Burl::Database.open(copy_path)
  begin
    note = Burl::Notes.new(copy.db).all.find { |n| n.title == "G" }.not_nil!
    Burl::Guidance.new(copy.db).set(note.id, lines)
  ensure
    copy.save
    copy.close
  end
end

private def rules_on(db : Burl::Database, note_id : Int64) : Array(String)
  Burl::Guidance.new(db.db).of(note_id).map(&.text)
end

private def ids_on(db : Burl::Database, note_id : Int64) : Array(String)
  Burl::Guidance.new(db.db).of(note_id).map(&.stable_id)
end

describe "a guidance save drained against another copy's save" do
  it "case 1: takes the copy's rewrite when home did not save (the control)" do
    with_saved_rules do |home, copy_path, id|
      save_on_copy(copy_path, ["rule one", "rule TWO", "rule three"])

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(0)
      rules_on(home, id).should eq(["rule one", "rule TWO", "rule three"])
    end
  end

  it "case 2: merges home's added line with the copy's rewrite, once each" do
    with_saved_rules do |home, copy_path, id|
      Burl::Guidance.new(home.db).set(id, ["rule one", "rule two", "rule three", "rule four"])
      home.save
      save_on_copy(copy_path, ["rule one", "rule TWO", "rule three"])

      result = home.import_from!(copy_path)
      # One merged text and no conflict: home left "rule two" as the base
      # had it, so the copy's rewrite of that line wins, and "rule four" is
      # home's own insert, which the copy never saw.
      result.conflict_count.should eq(0)
      rules_on(home, id).should eq(["rule one", "rule TWO", "rule three", "rule four"])
    end
  end

  it "case 3: keeps one of each line when both copies re-save the same text" do
    with_saved_rules do |home, copy_path, id|
      Burl::Guidance.new(home.db).set(id, BASE_RULES)
      home.save
      save_on_copy(copy_path, BASE_RULES)

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(0)
      rules_on(home, id).should eq(BASE_RULES)
    end
  end

  # Both copies rewrote the same line, differently. The save pairs each
  # rewrite with the line it replaced, so the drain sees one line edited
  # on both sides and queues it. Without the pairing each side deleted
  # "rule two" and added its own line, and both were kept, silently.
  it "queues a conflict when both copies rewrite the same line differently" do
    with_saved_rules do |home, copy_path, id|
      Burl::Guidance.new(home.db).set(id, ["rule one", "rule two, said home", "rule three"])
      home.save
      save_on_copy(copy_path, ["rule one", "rule two, said the copy", "rule three"])

      home.import_from!(copy_path)
      rows = home.pending_conflicts
      rows.size.should eq(1)
      rows.first.guidance?.should be_true
      rows.first.theirs_text.should eq("rule two, said the copy")
      rules_on(home, id).should eq(["rule one", "rule two, said home", "rule three"])
    end
  end
end

describe "Guidance#set keeps line identity" do
  it "keeps the id of every line whose text it keeps, and gives inserts new ones" do
    with_test_db do |db|
      id = Burl::Notes.new(db.db).create(nil, "G").id
      guidance = Burl::Guidance.new(db.db)
      guidance.set(id, ["a", "b", "c"])
      before = ids_on(db, id)

      guidance.set(id, ["top", "a", "b", "middle", "c", "end"])

      rows = guidance.of(id)
      rows.map(&.text).should eq(["top", "a", "b", "middle", "c", "end"])
      [rows[1], rows[2], rows[4]].map(&.stable_id).should eq(before)
      ([rows[0], rows[3], rows[5]].map(&.stable_id) & before).should be_empty
    end
  end

  it "keeps the id of a line edited in place" do
    with_test_db do |db|
      id = Burl::Notes.new(db.db).create(nil, "G").id
      guidance = Burl::Guidance.new(db.db)
      guidance.set(id, ["a", "b", "c"])
      before = ids_on(db, id)

      guidance.set(id, ["a", "B", "c"])

      rules_on(db, id).should eq(["a", "B", "c"])
      ids_on(db, id).should eq(before)
    end
  end

  it "deletes a line that went and keeps its neighbours" do
    with_test_db do |db|
      id = Burl::Notes.new(db.db).create(nil, "G").id
      guidance = Burl::Guidance.new(db.db)
      guidance.set(id, ["a", "b", "c"])
      before = ids_on(db, id)

      guidance.set(id, ["a", "c"])

      rules_on(db, id).should eq(["a", "c"])
      ids_on(db, id).should eq([before[0], before[2]])
    end
  end

  it "leaves an unchanged save's hash, and this machine's acceptance, as they were" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "G")
      guidance = Burl::Guidance.new(db.db)
      guidance.set(note.id, ["a", "b"])
      accepted = guidance.accept!(note.id).not_nil!

      guidance.set(note.id, ["a", "b"])

      guidance.object_for(note.id).not_nil!.hash.should eq(accepted)
      guidance.accepted?(note.stable_id, accepted).should be_true
    end
  end
end

describe "burl_guidance_write's accepted field" do
  # Both arms, because the field used to be the constant false: a write
  # of the text already accepted reports true, and a changed one false.
  it "reads acceptance after the write rather than assuming it moved" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "G")
      tools = Burl::MCP::Tools.new(notes, db)
      Burl::Guidance.new(db.db).set(note.id, ["a", "b"])
      Burl::Guidance.new(db.db).accept!(note.id)

      same = JSON.parse(tools.call("burl_guidance_write", JSON.parse(%({"id":#{note.id},"lines":["a","b"]}))))
      same["accepted"].as_bool.should be_true
      changed = JSON.parse(tools.call("burl_guidance_write", JSON.parse(%({"id":#{note.id},"lines":["a","c"]}))))
      changed["accepted"].as_bool.should be_false
    end
  end
end
