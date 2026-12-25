require "./spec_helper"
require "../src/burl/to_accept"

# "Not now" on a row of the bell's To accept list: the row is put off on
# this machine until what it asks for changes. It is kept in a file of
# burl's state folder, never in the notebook, and it is never an accept.

private NN_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private NN_BY_HAND   = "Recipe: r\n  Archive [[Inbox]]"
private NN_TODAY     = "2099-01-05"
private NN_BOOK      = "0123456789abcdef0123456789abcdef"
private NN_OTHER     = "fedcba9876543210fedcba9876543210"

private alias NnKind = Burl::ToAccept::Kind
private alias NnEntry = Burl::ToAccept::NotNow::Entry

private def nn_store(&)
  with_scratch_path(".not-now") do |path|
    File.delete(path) if File.exists?(path)
    yield Burl::ToAccept::NotNow.new(path), path
  end
end

private def nn_entry(n : Int32, book = NN_BOOK, kind = NnKind::Recipe, key : String? = nil) : NnEntry
  NnEntry.new(book, n.to_s(16).rjust(32, '0'), kind, key || n.to_s(16).rjust(64, 'a'))
end

private def nn_notebook(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox")
      yield db, notes, Burl::Recipe::Acceptance.new(db.db, notes), Burl::Guidance.new(db.db)
    ensure
      db.close
    end
  end
end

# Puts `now` in the stored body of the guidance line that reads `was`,
# under the name that body had, as a file from elsewhere could hold it.
private def nn_rewrite_stored!(db : Burl::Database, note : Burl::Note, was : String, now : String) : Nil
  store = Burl::Merkle.new(db.db)
  object = Burl::Guidance.new(db.db).object_for(note.id).not_nil!
  key = object.blocks.find { |hash| store.block_object(hash).text == was }.not_nil!
  block = store.block_object(key)
  body = Burl::Merkle.serialize_block(block.stable_id, now, block.rich_spans)
  db.db.exec("UPDATE objects SET body = ?, size = ? WHERE hash = ?", body, body.bytesize, Burl::Merkle.bin(key))
  store.block_object(key).text.should eq(now)
end

describe Burl::ToAccept::NotNow do
  it "keeps an entry, finds it by notebook, note and kind, and replaces it when put again" do
    nn_store do |store, path|
      store.entries.should be_empty
      store.put!(nn_entry(1)).should be_true
      store.put!(nn_entry(2, kind: NnKind::Guidance)).should be_true
      store.find(NN_BOOK, nn_entry(1).stable_id, NnKind::Recipe).should eq(nn_entry(1))
      store.find(NN_BOOK, nn_entry(1).stable_id, NnKind::Guidance).should be_nil
      store.find(NN_OTHER, nn_entry(1).stable_id, NnKind::Recipe).should be_nil
      store.put!(nn_entry(1, key: "b" * 64)).should be_true
      store.entries.size.should eq(2)
      store.find(NN_BOOK, nn_entry(1).stable_id, NnKind::Recipe).not_nil!.key.should eq("b" * 64)
      File.info(path).permissions.value.should eq(0o600)
    end
  end

  it "drops the entries it is told are stale when it writes" do
    nn_store do |store, _|
      store.put!(nn_entry(1))
      store.put!(nn_entry(2))
      store.put!(nn_entry(3), drop: [nn_entry(1)])
      store.entries.should eq([nn_entry(2), nn_entry(3)])
    end
  end

  it "keeps two thousand entries at most, the oldest going first" do
    nn_store do |store, path|
      File.write(path, (1..2000).map { |n| Burl::ToAccept::NotNow.line(nn_entry(n)) }.join)
      store.entries.size.should eq(2000)
      store.put!(nn_entry(5000))
      store.entries.size.should eq(2000)
      store.entries.first.should eq(nn_entry(2))
      store.entries.last.should eq(nn_entry(5000))
    end
  end

  it "reads a missing file as nothing put off" do
    nn_store do |store, path|
      File.exists?(path).should be_false
      store.entries.should be_empty
      File.exists?(path).should be_false
    end
  end

  it "reads a damaged, overlong or oversized file as nothing put off, and leaves it as it is" do
    good = Burl::ToAccept::NotNow.line(nn_entry(1))
    {
      good + "not an entry\n",
      good + good.chomp + ("a" * 400) + "\n",
      good.sub("\tr\t", "\tx\t"),
      good.chomp,
      good * 2001,
      good + "\xFF\xFE\n",
      "x" * (Burl::ToAccept::NotNow::MAX_BYTES + 1),
    }.each do |text|
      nn_store do |store, path|
        File.write(path, text)
        store.entries.should be_empty
        store.find(NN_BOOK, nn_entry(1).stable_id, NnKind::Recipe).should be_nil
        File.read(path).should eq(text)
      end
    end
  end

  it "starts again from nothing when a press finds the file damaged" do
    nn_store do |store, path|
      File.write(path, "junk\n")
      store.put!(nn_entry(7)).should be_true
      store.entries.should eq([nn_entry(7)])
    end
  end

  it "says no, and raises nothing, when the file cannot be written" do
    with_scratch_path(".dir") do |dir|
      File.write(dir, "a file where a folder is wanted")
      store = Burl::ToAccept::NotNow.new(File.join(dir, "deeper", "to-accept-not-now"))
      store.put!(nn_entry(1)).should be_false
      store.entries.should be_empty
    end
  end
end

describe "Burl::ToAccept.key" do
  it "changes for a recipe when its text changes, and not when another note does" do
    nn_notebook do |_, notes, acceptance, guidance|
      tidy = notes.create(nil, "Tidy", body: NN_SCHEDULED, format: "recipe")
      row = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, NN_TODAY).recipes.first
      key = Burl::ToAccept.key(row, notes, guidance, acceptance).not_nil!
      key.should match(/\A[0-9a-f]{64}\z/)
      notes.create(nil, "Elsewhere", body: "text")
      Burl::ToAccept.key(row, notes, guidance, acceptance).should eq(key)
      notes.set_body(tidy.id, NN_SCHEDULED + "\n  Archive [[Inbox]]")
      Burl::ToAccept.key(row, notes, guidance, acceptance).should_not eq(key)
    end
  end

  it "changes for guidance when its text changes" do
    nn_notebook do |_, notes, acceptance, guidance|
      work = notes.create(nil, "Work")
      guidance.set(work.id, ["be brief"])
      row = Burl::ToAccept.read(notes, Set{work.id}, acceptance, NN_TODAY).guidance.first
      key = Burl::ToAccept.key(row, notes, guidance, acceptance).not_nil!
      Burl::ToAccept.key(row, notes, guidance, acceptance).should eq(key)
      guidance.set(work.id, ["be brief", "and kind"])
      Burl::ToAccept.key(row, notes, guidance, acceptance).should_not eq(key)
    end
  end

  it "changes for guidance when the text that is read changes under the name stored for it" do
    nn_notebook do |db, notes, acceptance, guidance|
      work = notes.create(nil, "Work")
      guidance.set(work.id, ["be brief", "ask first"])
      db.save
      row = Burl::ToAccept.read(notes, Set{work.id}, acceptance, NN_TODAY).guidance.first
      key = Burl::ToAccept.key(row, notes, guidance, acceptance).not_nil!
      stored = guidance.stored_hash_unchecked(work.id).not_nil!
      nn_rewrite_stored!(db, work, "ask first", "never ask")
      guidance.stored_hash_unchecked(work.id).should eq(stored)
      Burl::ToAccept.key(row, notes, guidance, acceptance).should_not eq(key)
      Burl::ToAccept.key(row, notes, Burl::Guidance.new(db.db), acceptance).should_not eq(key)
    end
  end

  it "shows a guidance row again when its text changes under the name stored for it" do
    nn_notebook do |db, notes, acceptance, guidance|
      nn_store do |store|
        work = notes.create(nil, "Work")
        guidance.set(work.id, ["be brief", "ask first"])
        db.save
        list = Burl::ToAccept.read(notes, Set{work.id}, acceptance, NN_TODAY)
        row = list.guidance.first
        keyed = ->(r : Burl::ToAccept::Row) { Burl::ToAccept.key(r, notes, Burl::Guidance.new(db.db), acceptance) }
        store.put!(NnEntry.new(NN_BOOK, row.stable_id, row.kind, keyed.call(row).not_nil!)).should be_true
        Burl::ToAccept.visible(list, store, NN_BOOK, &keyed).list.guidance.should be_empty
        nn_rewrite_stored!(db, work, "ask first", "never ask")
        seen = Burl::ToAccept.visible(list, store, NN_BOOK, &keyed)
        seen.list.guidance.should eq([row])
        seen.hidden.should be_empty
        seen.stale.size.should eq(1)
      end
    end
  end

  it "tells one removal of guidance from a later one of another text" do
    nn_notebook do |_, notes, acceptance, guidance|
      work = notes.create(nil, "Work")
      guidance.set(work.id, ["be brief"])
      guidance.accept!(work.id)
      guidance.set(work.id, [] of String)
      row = Burl::ToAccept.read(notes, Set{work.id}, acceptance, NN_TODAY).guidance.first
      first = Burl::ToAccept.key(row, notes, guidance, acceptance).not_nil!
      guidance.set(work.id, ["be long"])
      guidance.accept!(work.id)
      guidance.set(work.id, [] of String)
      Burl::ToAccept.key(row, notes, guidance, acceptance).should_not eq(first)
    end
  end

  it "changes for dated lines when one waiting line is swapped for another, the count staying the same" do
    nn_notebook do |_, notes, acceptance, guidance|
      tidy = notes.create(nil, "Tidy", body: NN_BY_HAND, format: "recipe")
      acceptance.accept!(tidy.id).should be_true
      todo = notes.create(nil, "Todo", body: "Run [[Tidy]] due:2099-01-05", format: "todotxt")
      row = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, NN_TODAY).lines.first
      key = Burl::ToAccept.key(row, notes, guidance, acceptance).not_nil!
      notes.set_body(todo.id, "Run [[Tidy]] now due:2099-01-04")
      again = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, NN_TODAY).lines.first
      again.word.should eq(row.word)
      Burl::ToAccept.key(again, notes, guidance, acceptance).should_not eq(key)
    end
  end

  it "is nil for a note that is gone" do
    nn_notebook do |_, notes, acceptance, guidance|
      gone = Burl::ToAccept::Row.new(999_999_i64, "0" * 32, "Gone", "schedule", 999_999_i64)
      Burl::ToAccept.key(gone, notes, guidance, acceptance).should be_nil
    end
  end
end

describe "Burl::ToAccept.visible" do
  it "hides a row put off under its key, shows it again when the key differs, and names the stale entry" do
    nn_notebook do |_, notes, acceptance, guidance|
      nn_store do |store, _|
        tidy = notes.create(nil, "Tidy", body: NN_SCHEDULED, format: "recipe")
        notes.create(nil, "Sweep", body: NN_SCHEDULED, format: "recipe")
        list = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, NN_TODAY)
        row = list.recipes.first
        key = Burl::ToAccept.key(row, notes, guidance, acceptance).not_nil!
        entry = NnEntry.new(NN_BOOK, row.stable_id, row.kind, key)
        store.put!(entry).should be_true
        keyed = ->(r : Burl::ToAccept::Row) { Burl::ToAccept.key(r, notes, guidance, acceptance) }
        seen = Burl::ToAccept.visible(list, store, NN_BOOK, &keyed)
        seen.list.recipes.map(&.title).should eq(["Sweep"])
        seen.hidden.map(&.title).should eq(["Tidy"])
        seen.stale.should be_empty
        Burl::ToAccept.visible(list, store, NN_OTHER, &keyed).list.count.should eq(2)
        notes.set_body(tidy.id, NN_SCHEDULED + "\n  Archive [[Inbox]]")
        list = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, NN_TODAY)
        seen = Burl::ToAccept.visible(list, store, NN_BOOK, &keyed)
        seen.list.recipes.map(&.title).should eq(["Tidy", "Sweep"])
        seen.hidden.should be_empty
        seen.stale.should eq([entry])
      end
    end
  end

  it "asks for a key only of a row that has an entry" do
    nn_notebook do |_, notes, acceptance, _|
      nn_store do |store, _|
        3.times { |i| notes.create(nil, "Tidy #{i}", body: NN_SCHEDULED, format: "recipe") }
        list = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, NN_TODAY)
        store.put!(NnEntry.new(NN_BOOK, list.recipes[1].stable_id, NnKind::Recipe, "c" * 64))
        asked = [] of String
        Burl::ToAccept.visible(list, store, NN_BOOK) do |row|
          asked << row.title
          ("c" * 64).as(String?)
        end
        asked.should eq(["Tidy 1"])
      end
    end
  end

  it "never makes a recipe count as accepted" do
    nn_notebook do |db, notes, acceptance, guidance|
      nn_store do |store, _|
        tidy = notes.create(nil, "Tidy", body: NN_SCHEDULED, format: "recipe")
        row = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, NN_TODAY).recipes.first
        before = db.db.scalar("SELECT total_changes()").as(Int64)
        store.put!(NnEntry.new(NN_BOOK, row.stable_id, row.kind, Burl::ToAccept.key(row, notes, guidance, acceptance).not_nil!))
        db.db.scalar("SELECT total_changes()").as(Int64).should eq(before)
        acceptance.accepted?(tidy.id).should be_false
        Burl::Recipe::Schedule.unaccepted(notes, acceptance).map(&.id).should eq([tidy.id])
      end
    end
  end
end

describe "Burl::ToAccept.unaccepted_guidance" do
  it "keeps a note whose guidance is not accepted and drops one whose text is" do
    nn_notebook do |_, notes, _, guidance|
      work = notes.create(nil, "Work")
      play = notes.create(nil, "Play")
      guidance.set(work.id, ["be brief"])
      guidance.set(play.id, ["be merry"])
      guidance.accept!(play.id)
      Burl::ToAccept.unaccepted_guidance(notes, guidance, Set{work.id, play.id}).should eq(Set{work.id})
    end
  end

  it "keeps a note whose accepted text changed under the name stored for it" do
    nn_notebook do |db, notes, _, guidance|
      work = notes.create(nil, "Work")
      guidance.set(work.id, ["be brief", "ask first"])
      guidance.accept!(work.id)
      db.save
      Burl::ToAccept.unaccepted_guidance(notes, guidance, Set{work.id}).should be_empty
      nn_rewrite_stored!(db, work, "ask first", "never ask")
      Burl::ToAccept.unaccepted_guidance(notes, Burl::Guidance.new(db.db), Set{work.id}).should eq(Set{work.id})
    end
  end

  it "keeps a note that holds no guidance now, as one whose removal waits" do
    nn_notebook do |_, notes, _, guidance|
      work = notes.create(nil, "Work")
      Burl::ToAccept.unaccepted_guidance(notes, guidance, Set{work.id}).should eq(Set{work.id})
    end
  end
end
