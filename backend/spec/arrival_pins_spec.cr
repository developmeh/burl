require "./spec_helper"

# The trees kept for taking a whole arrival back (note 3071, slice 2). They
# hold their objects and are nothing else: no base search reads them and
# nothing that leaves the notebook names them. Helpers are prefixed `apn_`,
# since every backend spec shares one binary.

private def apn_names(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT name FROM merkle_roots WHERE name LIKE 'arrival-pin:%' ORDER BY name", as: String)
end

private def apn_tree(db : Burl::Database, name : String) : String
  Burl::Merkle.hex(db.db.query_one("SELECT hash FROM merkle_roots WHERE name = ?", name, as: Bytes))
end

private def apn_merged(db : Burl::Database) : String
  Burl::Merkle.hex(db.db.query_one("SELECT merged_root FROM imports ORDER BY rowid DESC LIMIT 1", as: Bytes))
end

private def apn_write(path : String, line : String) : Nil
  copy = Burl::Database.open(path)
  begin
    notes = Burl::Notes.new(copy.db)
    notes.append_body(notes.all.find! { |n| n.title == "Alpha" }.id, line)
    copy.save
  ensure
    copy.close
  end
end

# Home and a published copy that have both written, the copy then taken in.
# Yields the tree the two parted at and home's tree from just before.
private def apn_arrived(&)
  with_test_db do |home|
    with_scratch_path do |path|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
      home.save
      base = home.merkle.root_hash
      home.publish_copy_to(path)
      apn_write(path, "from the copy")
      Burl::Notes.new(home.db).create(nil, "Beta", body: "home's own")
      home.save
      before = home.merkle.root_hash
      home.import_from!(path)
      home.save
      yield home, path, base, before
    end
  end
end

describe "the trees kept for taking an arrival back" do
  it "are the base it merged from and this notebook just before and just after" do
    apn_arrived do |home, _, base, before|
      apn_names(home).should eq(["arrival-pin:base", "arrival-pin:before", "arrival-pin:merged"])
      apn_tree(home, "arrival-pin:base").should eq(base)
      apn_tree(home, "arrival-pin:before").should eq(before)
      apn_tree(home, "arrival-pin:merged").should eq(apn_merged(home))
    end
  end

  it "are one set, moved to the newest arrival" do
    apn_arrived do |home, path, _, _|
      apn_write(path, "written later")
      before = home.merkle.root_hash
      home.import_from!(path)
      home.save
      apn_names(home).size.should eq(3)
      apn_tree(home, "arrival-pin:before").should eq(before)
      apn_tree(home, "arrival-pin:merged").should eq(apn_merged(home))
    end
  end

  it "are in no file made from this notebook" do
    apn_arrived do |home, _, _, before|
      home.merkle.pin!("arrival-pin:pressed:x", before)
      home.merkle.pin!("arrival-pin:result:x", before)
      {false, true}.each do |lineage|
        with_scratch_path do |out_path|
          lineage ? home.publish_copy_to(out_path) : home.publish_snapshot_to(out_path)
          copy = Burl::Database.open(out_path)
          begin
            apn_names(copy).should be_empty
          ensure
            copy.close
          end
        end
      end
      apn_names(home).size.should eq(5)
    end
  end

  it "are in neither a sync's upload nor the roots a computer is told" do
    apn_arrived do |home, _, _, before|
      home.merkle.pin!("arrival-pin:pressed:x", before)
      home.merkle.pin!("arrival-pin:result:x", before)
      sent = Burl::SyncExchange.up(home, [] of String).roots + Burl::SyncExchange.root_rows(home, nil)
      sent.should_not be_empty
      sent.map(&.name).select(&.starts_with?("arrival-pin:")).should be_empty
    end
  end

  it "name no tree to merge from" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one")
      only_pinned = home.merkle.root_hash
      home.merkle.pin!("arrival-pin:merged", only_pinned)
      notes.create(nil, "Beta", body: "two")
      bytes = Burl::Merkle.bin(only_pinned)
      home.db.exec("DELETE FROM merkle_roots WHERE hash = ? AND name NOT LIKE 'arrival-pin:%'", bytes)
      home.db.query_all("SELECT name FROM merkle_roots WHERE hash = ?", bytes, as: String)
        .should eq(["arrival-pin:merged"])

      home.merkle.named_rows.map(&.[1]).should_not contain(only_pinned)
      home.merkle.named_trees.map(&.hash).should_not contain(only_pinned)
      expect_raises(Burl::Import::Refused, "no shared root") { Burl::Import.shared_base(home, [only_pinned]) }
    end
  end

  # A tree only a pin names is one nobody holds: replacing it keeps it.
  it "do not stand in for the History of a tree a phone switches away from" do
    with_test_db do |home|
      log = Burl::Notes.new(home.db).create(nil, "Log", body: "l1")
      home.save
      with_scratch_path do |phone_path|
        Burl::Fork.write!(home, log.id, phone_path)
        phone = Burl::Database.open(phone_path)
        begin
          Burl::Notes.new(home.db).set_body(log.id, "l1\nl2")
          home.save
          with_scratch_path do |fresh_path|
            result = Burl::Fork.write!(home, log.id, fresh_path)
            fresh = Burl::Database.open(fresh_path)
            begin
              payload = Burl::SyncExchange.down(home, "SHA256:phone", log.stable_id,
                held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
              Burl::SyncExchange.apply!(phone, payload)
              replaced = phone.merkle.root_hash
              phone.merkle.pin!("arrival-pin:merged", replaced)
              phone.db.exec("DELETE FROM merkle_roots WHERE hash = ? AND kind <> 'live' AND name NOT LIKE 'arrival-pin:%'",
                Burl::Merkle.bin(replaced))
              kept = Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| raise "asked for #{hash}" }
              kept.should_not be_nil
              phone.merkle.root_hash_named(kept.not_nil!).should eq(replaced)
            ensure
              fresh.close
            end
          end
        ensure
          phone.close
        end
      end
    end
  end

  it "are not among the trees counted as shared with another computer" do
    apn_arrived do |home, _, _, _|
      home.merkle.pin!("arrival-pin:pressed:x", home.merkle.root_hash)
      apn_names(home).size.should eq(4)
      home.merkle.roots.map(&.name).select(&.starts_with?("arrival-pin:")).should be_empty
      home.merkle.roots("pin").map(&.name).select(&.starts_with?("arrival-pin:")).should be_empty
    end
  end

  it "hold their trees through a compaction" do
    apn_arrived do |home, _, _, _|
      trees = apn_names(home).map { |name| apn_tree(home, name) }
      trees.size.should eq(3)
      home.merkle.prune_history!(200, 90)
      home.merkle.gc!
      trees.each { |tree| home.merkle.object(tree).should_not be_nil }
      apn_names(home).size.should eq(3)
    end
  end

  it "go when History drops the arrival, an undo's pins staying" do
    apn_arrived do |home, _, _, _|
      home.merkle.pin!("arrival-pin:pressed:x", home.merkle.root_hash)
      home.merkle.prune_history!(0, 90)
      apn_names(home).should eq(["arrival-pin:pressed:x"])
    end
  end

  it "are dropped with History's age" do
    apn_arrived do |home, _, _, _|
      apn_names(home).size.should eq(3)
      home.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' WHERE name LIKE 'arrival-pin:%'")
      home.merkle.pin!("arrival-pin:pressed:x", home.merkle.root_hash)
      home.merkle.prune_history!(200, 90)
      apn_names(home).should eq(["arrival-pin:pressed:x"])
    end
  end
end
