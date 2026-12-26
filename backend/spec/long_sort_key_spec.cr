require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/phone_engine"

# Keys that stay short, and what is done about a long one. `#after` and
# `#before` grow with the logarithm of what is added at one end; burl makes
# no note key over `SortKey::NOTE_MADE` where a shorter one is to be had;
# and a note key over `SortKey::NOTE_LIMIT` is not taken from outside the
# file. Helpers are prefixed `lsk_`, since every backend spec shares one
# binary.

# As long as a key taken from outside may be, and one longer. A run of the
# top digit, and a run of the bottom one.
private LSK_HIGH = "z" * (Burl::SortKey::NOTE_LIMIT - 1) + "V"
private LSK_LOW  = "0" * (Burl::SortKey::NOTE_LIMIT - 1) + "1"
private LSK_OVER = "z" * Burl::SortKey::NOTE_LIMIT + "V"

private def lsk_position_ok(key : String, result : String) : Nil
  result.ends_with?('0').should be_false
  result.should_not eq(key)
end

private def lsk_id(db : Burl::Database, title : String) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
end

private def lsk_key(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT sort_key FROM notes WHERE title = ?", title, as: String)
end

# Writes `key` over a note's key, as a writer other than burl could.
private def lsk_set(db : Burl::Database, title : String, key : String) : Nil
  db.db.exec("UPDATE notes SET sort_key = ? WHERE title = ?", key, title)
  db.merkle.rebuild!
  db.save
end

private def lsk_titles(db : Burl::Database, parent : Int64) : Array(String)
  Burl::Notes.new(db.db).children(parent).map(&.title)
end

# A home with a note "Box" holding "Odd", and a copy of it.
private def lsk_pair(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    box = notes.create(nil, "Box")
    notes.create(box.id, "Odd")
    home.save
    with_scratch_path do |path|
      home.publish_snapshot_to(path)
      copy = Burl::Database.open(path)
      begin
        yield home, copy
      ensure
        copy.close
      end
    end
  end
end

private def lsk_merge(into : Burl::Database, from : Burl::Database) : Nil
  from.save
  with_scratch_path do |snapshot|
    from.publish_snapshot_to(snapshot)
    into.import_from!(snapshot)
  end
  into.save
end

# `sender`'s changes, sent by objects as `/sync/up` takes them.
private def lsk_up(sender : Burl::Database, home : Burl::Database) : Nil
  held = home.merkle.roots.map(&.hash)
  up = Burl::SyncExchange.up(sender, held, true)
  Burl::SyncExchange.lacking(home, up).should eq([] of String)
  pin = Burl::SyncExchange.ingest_up!(home, up)
  begin
    Burl::Import.apply_objects!(home, up, "sender")
  ensure
    Burl::SyncExchange.release_up!(home, pin)
  end
  home.save
end

describe "a key at the end of a list" do
  it "stays short through 100,000 appends" do
    key = Burl::SortKey.after(nil)
    100_000.times do
      following = Burl::SortKey.after(key)
      (following > key).should be_true
      key = following
    end
    key.size.should be <= 5
    key.ends_with?('0').should be_false
  end

  it "stays short through 100,000 prepends" do
    key = Burl::SortKey.after(nil)
    100_000.times do
      earlier = Burl::SortKey.before(key)
      (earlier < key).should be_true
      key = earlier
    end
    key.size.should be <= 5
    key.ends_with?('0').should be_false
  end

  it "is the next digit while the first is below the top one" do
    Burl::SortKey.after("V").should eq("W")
    Burl::SortKey.after("Vabc").should eq("W")
    Burl::SortKey.after("y").should eq("z01")
    Burl::SortKey.before("V").should eq("U")
    Burl::SortKey.before("1").should eq("0zz")
  end

  it "holds its order against any key made before" do
    random = Random.new(5)
    digits = ['0', '1', 'y', 'z', 'V']
    keys = Array.new(5000) do
      String.build do |io|
        random.rand(0..24).times { io << digits.sample(random) }
        io << 'V'
      end
    end
    keys.concat(["z", "zz", "z" * 20, "0" * 20 + "1", "4z", "z4z", "01", "001"])
    keys.each do |key|
      following = Burl::SortKey.after(key)
      earlier = Burl::SortKey.before(key)
      (following > key).should be_true
      (earlier < key).should be_true
      key.starts_with?(earlier).should be_false
      lsk_position_ok(key, following)
      lsk_position_ok(key, earlier)
    end
  end

  it "adds a few characters once to a key that is one long run" do
    key = "z" * 1500
    following = Burl::SortKey.after(key)
    following.size.should be <= 1508
    Burl::SortKey.after(following).size.should eq(following.size)
  end

  it "stays short in a note of 20,000 lines written at once" do
    with_test_db do |db|
      body = String.build { |io| 20_000.times { |i| io << "line " << i << '\n' } }
      note = Burl::Notes.new(db.db).create(nil, "Long", body: body)
      db.db.query_one("SELECT max(length(ordinal)) FROM blocks WHERE note_id = ?", note.id, as: Int64)
        .should be <= 5 + Burl::SortKey::SUFFIX_SIZE
    end
  end
end

describe "a note key burl makes beside a very long one" do
  {LSK_HIGH, LSK_LOW}.each do |strange|
    it "is short after, before and beside it (#{strange[0]})" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        box = notes.create(nil, "Box")
        notes.create(box.id, "First")
        notes.create(box.id, "Odd")
        lsk_set(db, "Odd", strange)
        others = lsk_key(db, "First")
        low, high = [others, strange].sort!

        {notes.next_sort_key(box.id),
         notes.sort_key_between(nil, strange, under: box.id),
         notes.sort_key_between(low, high, under: box.id),
         notes.sort_key_between(strange, nil, under: box.id)}.each do |key|
          key.size.should be <= Burl::SortKey::NOTE_MADE
          {others, strange}.should_not contain(key)
        end
      end
    end
  end

  it "puts an appended note beside the long one, the nearest place there is" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      notes.create(box.id, "First")
      notes.create(box.id, "Odd")
      lsk_set(db, "Odd", LSK_HIGH)
      notes.create(box.id, "New")
      lsk_titles(db, box.id).should eq(["First", "New", "Odd"])
    end
  end

  it "gives two notes made while the notebook is held two keys" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        box = notes.create(nil, "Box")
        notes.create(box.id, "Odd")
        lsk_set(db, "Odd", LSK_HIGH)
        Burl::WriteQueue.attach(db.db, path)
        notes.show_waiting!
        holding_the_write_lock(path) do
          {"One", "Two"}.each do |title|
            expect_raises(Burl::Queued) do
              Burl::WriteTransaction.with_busy_timeout(0) { notes.create(box.id, title) }
            end
          end
          made = notes.children(box.id).reject { |note| note.title == "Odd" }
          made.size.should eq(2)
          made.map(&.sort_key).uniq!.size.should eq(2)
        end
      ensure
        Burl::WriteQueue.detach(db.db)
        db.close
        File.delete?(Burl::WriteQueue.path_for(path))
      end
    end
  end
end

describe "two notes that share a very long key" do
  it "are repaired alike in two copies, which then merge with nothing to ask" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      box = notes.create(nil, "Box")
      notes.create(box.id, "One")
      notes.create(box.id, "Two")
      home.save
      lsk_set(home, "One", LSK_HIGH)
      lsk_set(home, "Two", LSK_HIGH)
      with_scratch_path do |path|
        home.publish_snapshot_to(path)
        home.db.using_connection { |conn| Burl::SortTwins.repair!(conn) }
        home.save
        copy = Burl::Database.open(path)
        begin
          copy.db.using_connection { |conn| Burl::SortTwins.repair!(conn) }
          copy.save
          keys = {"One", "Two"}.map { |title| lsk_key(home, title) }
          keys.should eq({"One", "Two"}.map { |title| lsk_key(copy, title) })
          keys.map(&.size).to_a.sort!.should eq(
            [Burl::SortKey::NOTE_MADE + Burl::SortKey::SUFFIX_SIZE, Burl::SortKey::NOTE_LIMIT])
          lsk_merge(home, copy)
          home.db.scalar("SELECT count(*) FROM merge_conflicts").should eq(0)
          home.merkle.root_hash.should eq(copy.merkle.root_hash)
        ensure
          copy.close
        end
      end
    end
  end

  it "start no triggered recipe when they are repaired" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      watched = notes.create(nil, "Watched")
      notes.create(watched.id, "One")
      notes.create(watched.id, "Two")
      lsk_set(db, "One", LSK_HIGH)
      lsk_set(db, "Two", LSK_HIGH)
      entry = Burl::Recipe::Trigger.look(notes, notes.find(watched.id).not_nil!)
      db.db.using_connection { |conn| Burl::SortTwins.repair!(conn) }
      Burl::Recipe::Trigger.changes(notes, entry).keys.should be_empty
    end
  end
end

describe "a note key over the limit from outside the file" do
  {"a file", "/sync/up"}.each do |road|
    it "is taken at exactly the limit, by #{road}" do
      lsk_pair do |home, copy|
        lsk_set(copy, "Odd", LSK_HIGH)
        road == "a file" ? lsk_merge(home, copy) : lsk_up(copy, home)
        lsk_key(home, "Odd").should eq(LSK_HIGH)
      end
    end

    it "is not taken by #{road}, and is once the note has been moved" do
      lsk_pair do |home, copy|
        before = lsk_key(home, "Odd")
        lsk_set(copy, "Odd", LSK_OVER)
        expect_raises(Burl::Import::Refused, /note "Odd" sorts by a key over 4096/) do
          road == "a file" ? lsk_merge(home, copy) : lsk_up(copy, home)
        end
        lsk_key(home, "Odd").should eq(before)

        notes = Burl::Notes.new(copy.db)
        odd = lsk_id(copy, "Odd")
        box = lsk_id(copy, "Box")
        notes.move(odd, box, notes.next_sort_key(box))
        copy.save
        lsk_key(copy, "Odd").size.should be <= Burl::SortKey::NOTE_MADE
        road == "a file" ? lsk_merge(home, copy) : lsk_up(copy, home)
        lsk_key(home, "Odd").should eq(lsk_key(copy, "Odd"))
      end
    end
  end

  it "leaves syncing as it was after home adds beside one and it is then deleted" do
    lsk_pair do |home, copy|
      lsk_set(copy, "Odd", LSK_HIGH)
      lsk_merge(home, copy)
      notes = Burl::Notes.new(home.db)
      notes.create(lsk_id(home, "Box"), "New")
      home.save
      lsk_up(home, copy)
      notes.delete(lsk_id(home, "Odd"))
      home.save
      lsk_up(home, copy)
      lsk_titles(copy, lsk_id(copy, "Box")).should eq(["New"])
    end
  end
end

describe "line keys in a payload burl_note_restore is given" do
  {"V0", "a b"}.each do |key|
    it "restores nothing when one is #{key.inspect}" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        expect_raises(Burl::MCP::Tools::ToolFailure, /which burl never writes/) do
          tools.call("burl_note_restore", JSON.parse({
            notes:  [{id: 900, title: "Work", body: "one", stable_id: Burl::Notes.new_stable_id}],
            blocks: [{note_id: 900, ordinal: key, text: "one", stable_id: "a" * 32}],
          }.to_json))
        end
        notes.all.map(&.title).should_not contain("Work")
      end
    end
  end
end

describe "note keys in a payload burl_note_restore is given" do
  {
    {"V0", /which burl never writes/},
    {"a b", /which burl never writes/},
    {"", /which burl never writes/},
    {LSK_OVER, /a sort key over 4096 characters/},
  }.each do |(key, said)|
    it "restores nothing when one is #{key.size > 8 ? "over the limit" : key.inspect}" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        expect_raises(Burl::MCP::Tools::ToolFailure, said) do
          tools.call("burl_note_restore", JSON.parse({
            notes:  [{id: 900, title: "Work", body: "one", sort_key: key, stable_id: Burl::Notes.new_stable_id}],
            blocks: [] of String,
          }.to_json))
        end
        notes.all.map(&.title).should_not contain("Work")
      end
    end
  end

  it "takes one of exactly the limit" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      Burl::MCP::Tools.new(notes, db).call("burl_note_restore", JSON.parse({
        notes:  [{id: 900, title: "Work", body: "one", sort_key: LSK_HIGH, stable_id: Burl::Notes.new_stable_id}],
        blocks: [] of String,
      }.to_json))
      notes.all.find! { |note| note.title == "Work" }.sort_key.should eq(LSK_HIGH)
    end
  end
end
