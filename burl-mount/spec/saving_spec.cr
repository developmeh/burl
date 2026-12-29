require "file_utils"
require "./spec_helper"
require "../src/burl_mount/saving"

private alias Mount = Burl::Mount

private def with_saving(part = false, &)
  root = File.tempname("saving")
  Dir.mkdir(root, 0o700)
  path = File.join(root, "notes.burl")
  Burl::Database.create(path).close
  writing = Mount::Writing.open(path, File.join(root, "state"))
  said = [] of String
  begin
    notes = Burl::Notes.new(writing.database.db)
    note = notes.create(nil, "A", "one")
    if part
      writing.close
      writing = Mount::Writing.open(path, File.join(root, "state"), part: note.stable_id)
      notes = Burl::Notes.new(writing.database.db)
    end
    given = Mount::Given.new(Mount::Given.path(File.join(root, "run"), path), boot: "boot",
      alive: ->(o : Mount::Given::Owner) { Mount::Saving.alive?(o) })
    keeper = Mount::NotSaved.new(File.join(root, "state"), path, ->(s : String) { said << s; nil })
    who = ->(tid : UInt32) { Mount::ReadLog::Caller.new(tid, tid.to_u64, "vim") }
    hooks = Mount::Saving.hooks(writing, given, keeper, ->(s : String) { said << s; nil }, who)
    tree = writing.notebook.tree.note(note.stable_id).not_nil!
    yield hooks, tree, notes, note, said, path
  ensure
    writing.close
    FileUtils.rm_rf(root)
  end
end

private def save_of(row, text : String)
  owner = Mount::Given::Owner.new(100_u32, 100_u64)
  Mount::Saver::Save.new(row.stable_id, text.to_slice, row.version, owner,
    [owner] of Mount::Given::Owner?, "vim")
end

describe Burl::Mount::Saving do
  it "saves what a program that read the note wrote back" do
    with_saving do |hooks, row, notes, note|
      hooks.read.call(hooks.who.call(100_u32), row.stable_id, row.version, row.body.to_slice)
      hooks.save.call(save_of(row, "one\ntwo\n")).outcome.should eq Mount::Saver::Outcome::Saved
      notes.find(note.id).not_nil!.body.should eq "one\ntwo"
    end
  end

  it "takes a version with no hash as one it cannot compare" do
    with_saving do |hooks, row|
      hooks.read.call(hooks.who.call(100_u32), row.stable_id, "", row.body.to_slice)
    end
  end

  it "refuses a save once the notebook at the path is another file" do
    with_saving do |hooks, row, _, _, _, path|
      File.rename(path, "#{path}.moved")
      expect_raises(Mount::Saver::Refusal, "NotWritable") { hooks.save.call(save_of(row, "two")) }
    end
  end

  it "calls an archived note shut, and another open" do
    with_saving do |hooks, row, notes, note|
      hooks.shut.call(row.stable_id).should be_false
      Burl::Archive.archive!(notes, note.id)
      hooks.shut.call(row.stable_id).should be_true
    end
  end

  it "refuses a save of a note moved out of the part, and shows no text of it" do
    with_saving(part: true) do |hooks, row, notes, note|
      hooks.save.call(save_of(row, "two")).outcome.should eq Mount::Saver::Outcome::Saved
      hooks.refused.call(row.stable_id, "lost".to_slice, Mount::Saver::Reason::Busy)
      hooks.kept.call.size.should eq 1
      top = notes.create(nil, "Top", "")
      child = notes.create(note.id, "Child", "")
      under = hooks.save.call(Mount::Saver::Save.new(child.stable_id, "x".to_slice, "", nil,
        [] of Mount::Given::Owner?, "vim"))
      under.outcome.should eq Mount::Saver::Outcome::Saved
      notes.move(child.id, top.id, "V")
      expect_raises(Mount::Saver::Refusal, "MovedOut") do
        hooks.save.call(Mount::Saver::Save.new(child.stable_id, "y".to_slice, "", nil,
          [] of Mount::Given::Owner?, "vim"))
      end
      hooks.refused.call(child.stable_id, "y".to_slice, Mount::Saver::Reason::MovedOut)
      hooks.kept.call.map(&.note).should eq [row.stable_id]
    end
  end

  it "shows no text of a note that is gone" do
    with_saving do |hooks, row, notes, note|
      hooks.refused.call(row.stable_id, "lost".to_slice, Mount::Saver::Reason::Busy)
      hooks.kept.call.size.should eq 1
      Burl::Deleted.trash!(notes, note.id)
      hooks.kept.call.should be_empty
    end
  end

  it "keeps the text of a refused save and says why" do
    with_saving do |hooks, row, _, _, said|
      hooks.refused.call(row.stable_id, "lost?".to_slice, Mount::Saver::Reason::Busy)
      said.size.should eq 1
      said.first.should start_with "note #{row.stable_id} was not saved: the notebook is busy. The text is in "
    end
  end

  it "knows a living process from one that is gone" do
    stat = File.read("/proc/#{Process.pid}/stat")
    start = stat[(stat.rindex!(')') + 1)..].split[19].to_u64
    Mount::Saving.alive?(Mount::Given::Owner.new(Process.pid.to_u32, start)).should be_true
    Mount::Saving.alive?(Mount::Given::Owner.new(Process.pid.to_u32, start + 1)).should be_false
    Mount::Saving.alive?(Mount::Given::Owner.new(0x7fff_fff0_u32, 1_u64)).should be_false
  end
end
