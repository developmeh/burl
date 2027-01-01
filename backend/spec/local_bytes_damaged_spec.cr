require "./spec_helper"
require "../src/burl/phone_engine"
require "compress/zlib"
require "digest/sha256"

# Contents looked up by digest come only from a whole copy: one that unpacks
# and is what the digest names. Each caller with no whole copy answers as it
# does for contents that are not here, except the copy kept of a file an
# answer replaces, which stops. Helpers are prefixed `lbd_`.

private WANTED = "wanted contents".to_slice

# An embedded row that does not unpack, and one that unpacks to other
# contents than its digest names.
private LBD_DAMAGE = {
  {"cannot be unpacked", "sz = 200, data = x'00112233445566778899'"},
  {"holds other contents", "sz = 5, data = CAST('other' AS BLOB)"},
}

private def lbd_digest(contents : Bytes) : String
  Digest::SHA256.hexdigest(contents)
end

private def lbd_note(db : Burl::Database, title : String) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
end

private def lbd_create(db : Burl::Database, title : String) : Int64
  Burl::Notes.new(db.db).create(nil, title, body: title.downcase).id
end

private def lbd_add(db : Burl::Database, title : String, name : String, contents : Bytes) : Nil
  Burl::Attachments.new(db.db).add(lbd_note(db, title), name, contents)
end

private def lbd_remove(db : Burl::Database, title : String, name : String) : Nil
  files = Burl::Attachments.new(db.db)
  files.remove(files.list(lbd_note(db, title)).find! { |a| a.filename == name })
end

private def lbd_damage(db : Burl::Database, name : String, sql : String) : Nil
  db.db.exec "UPDATE sqlar SET #{sql} WHERE filename = ?", name
end

private def lbd_rows(db : Burl::Database) : Array({String, Int64, Bytes})
  db.db.query_all("SELECT name, sz, data FROM sqlar ORDER BY name", as: {String, Int64, Bytes})
end

private def lbd_text(db : Burl::Database, title : String, name : String) : String
  files = Burl::Attachments.new(db.db)
  String.new(files.open_bytes(files.list(lbd_note(db, title)).find! { |a| a.filename == name }).not_nil!)
end

private def lbd_found(db : Burl::Database) : Bytes?
  Burl::Attachments.local_bytes(db.db, lbd_digest(WANTED))
end

# A notebook with `names` on one note each, all of the same contents.
private def lbd_holding(*names : String, &)
  with_test_db do |db|
    names.each do |name|
      lbd_create(db, name)
      lbd_add(db, name, name, WANTED)
    end
    yield db
  end
end

describe "contents looked up by digest" do
  LBD_DAMAGE.each do |(how, sql)|
    it "come from the second embedded copy where the first #{how}" do
      lbd_holding("one.bin", "two.bin") do |db|
        lbd_damage(db, "one.bin", sql)
        lbd_found(db).should eq(WANTED)
      end
    end

    it "come from the large record where the embedded copy #{how}" do
      lbd_holding("one.bin") do |db|
        lbd_damage(db, "one.bin", sql)
        db.db.using_connection { |conn| Burl::Attachments.store_file(conn, "kept.bin", WANTED, nil) }
        lbd_found(db).should eq(WANTED)
      end
    end

    it "are not here where the one copy #{how}" do
      lbd_holding("one.bin") do |db|
        lbd_damage(db, "one.bin", sql)
        lbd_found(db).should be_nil
      end
    end
  end

  {"x'00112233'", "CAST('other' AS BLOB)"}.each do |data|
    it "are not here where the one large record holds #{data}" do
      with_test_db do |db|
        db.db.using_connection { |conn| Burl::Attachments.store_file(conn, "kept.bin", WANTED, nil) }
        db.db.exec "UPDATE files SET codec = 'deflate'" if data.starts_with?('x')
        db.db.exec "UPDATE file_chunks SET data = #{data}"
        lbd_found(db).should be_nil
      end
    end
  end

  it "raise where the database fails to read a copy" do
    lbd_holding("one.bin") do |db|
      db.db.exec "ALTER TABLE sqlar RENAME TO sqlar_held"
      db.db.exec "CREATE VIEW sqlar AS SELECT name, filename, sz, " \
                 "json(CAST(data AS TEXT)) AS data, content_hash FROM sqlar_held"
      expect_raises(SQLite3::Exception, "malformed JSON") { lbd_found(db) }
    end
  end
end

describe "History reverting to a file whose one copy is damaged" do
  LBD_DAMAGE.each do |(how, sql)|
    it "says the contents are not in this file, and changes nothing, where it #{how}" do
      with_test_db do |db|
        lbd_create(db, "Files")
        lbd_create(db, "Other")
        lbd_add(db, "Files", "a.txt", WANTED)
        lbd_add(db, "Other", "kept.txt", WANTED)
        db.save
        db.merkle.pin!("lbd", db.merkle.root_hash)
        lbd_remove(db, "Files", "a.txt")
        lbd_damage(db, "kept.txt", sql)
        db.save
        before = {db.merkle.root_hash, lbd_rows(db)}

        expect_raises(Burl::Checkout::Error, "attachments the checkout cannot restore") { db.revert_to!("lbd") }

        {db.merkle.root_hash, lbd_rows(db)}.should eq(before)
      end
    end
  end
end

private def lbd_take_theirs(db : Burl::Database) : Int64
  row = Burl::Conflicts.pending(db).first
  Burl::Conflicts.resolve!(db, row.id, Burl::Conflicts::Resolution::Theirs)
  db.save
  row.id
end

# A home with a question about Alpha's f.bin: home holds "mine", the copy
# sent "theirs".
private def lbd_asked(&)
  with_test_db do |home|
    lbd_create(home, "Alpha")
    lbd_add(home, "Alpha", "f.bin", "base".to_slice)
    home.save
    with_scratch_path do |path|
      home.publish_snapshot_to(path)
      copy = Burl::Database.open(path)
      begin
        lbd_remove(copy, "Alpha", "f.bin")
        lbd_add(copy, "Alpha", "f.bin", "theirs".to_slice)
        copy.save
      ensure
        copy.close
      end
      lbd_remove(home, "Alpha", "f.bin")
      lbd_add(home, "Alpha", "f.bin", "mine".to_slice)
      home.save
      home.import_from!(path)
      home.save
      yield home
    end
  end
end

# An embedded copy of "mine" on another note, holding other contents: the
# first copy a lookup by digest meets.
private def lbd_wrong_copy(db : Burl::Database) : Nil
  lbd_create(db, "Beside")
  lbd_add(db, "Beside", "beside.bin", "mine".to_slice)
  lbd_damage(db, "beside.bin", LBD_DAMAGE[1][1])
  db.save
end

describe "Undo of an answer, with a damaged copy of the earlier file" do
  it "writes the whole copy, and no other contents" do
    lbd_asked do |home|
      id = lbd_take_theirs(home)
      lbd_wrong_copy(home)

      Burl::Conflicts.undo!(home, id)

      lbd_text(home, "Alpha", "f.bin").should eq("mine")
    end
  end

  it "says the history is gone, and writes nothing, where no copy is whole" do
    lbd_asked do |home|
      id = lbd_take_theirs(home)
      lbd_wrong_copy(home)
      home.db.exec "DELETE FROM file_chunks"

      expect_raises(Burl::Conflicts::UndoNotAllowed, Burl::Conflicts::UNDO_GONE) { Burl::Conflicts.undo!(home, id) }

      lbd_text(home, "Alpha", "f.bin").should eq("theirs")
    end
  end
end

describe "an answer that replaces a file that cannot be unpacked" do
  it "stops, and removes nothing" do
    lbd_asked do |home|
      lbd_damage(home, "f.bin", LBD_DAMAGE[0][1])
      home.save
      before = lbd_rows(home)

      expect_raises(Compress::Zlib::Error) { lbd_take_theirs(home) }

      lbd_rows(home).should eq(before)
      Burl::Conflicts.pending(home).size.should eq(1)
    end
  end
end

describe "a forked copy of a note whose file is damaged" do
  LBD_DAMAGE.each do |(how, sql)|
    it "is not made, with the sentence for a file that changed, where it #{how}" do
      with_test_db do |home|
        note = lbd_create(home, "Alpha")
        lbd_add(home, "Alpha", "f.bin", WANTED)
        lbd_damage(home, "f.bin", sql)
        home.save
        with_scratch_path do |path|
          expect_raises(Burl::Fork::Error, "changed while the copy was built") { Burl::Fork.write!(home, note, path) }
          File.exists?(path).should be_false
        end
      end
    end
  end
end

describe "a phone's pull onto a damaged file" do
  LBD_DAMAGE.each do |(how, sql)|
    it "asks home for the contents where the phone's copy #{how}" do
      with_test_db do |home|
        note = lbd_create(home, "Alpha")
        lbd_add(home, "Alpha", "f.bin", WANTED)
        home.save
        stable_id = home.db.query_one("SELECT stable_id FROM notes WHERE id = ?", note, as: String)
        with_scratch_path do |phone_path|
          Burl::Fork.write!(home, note, phone_path)
          phone = Burl::Database.open(phone_path)
          begin
            Burl::Notes.new(home.db).append_body(note, "more")
            home.save
            with_scratch_path do |fresh_path|
              result = Burl::Fork.write!(home, note, fresh_path)
              fresh = Burl::Database.open(fresh_path)
              begin
                payload = Burl::SyncExchange.down(home, "SHA256:phone", stable_id,
                  held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
                Burl::SyncExchange.apply!(phone, payload)
                lbd_damage(phone, "f.bin", sql)
                asked = [] of String
                Burl::SyncExchange.switch!(phone, payload.live.not_nil!) do |hash|
                  asked << hash
                  WANTED
                end
                asked.should eq([lbd_digest(WANTED)])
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
  end
end

describe "a whole-notebook pull over a damaged file" do
  LBD_DAMAGE.each do |(how, sql)|
    it "fetches a renamed file's contents where the desk's copy #{how}" do
      with_test_db do |home|
        note = lbd_create(home, "Alpha")
        lbd_add(home, "Alpha", "f.bin", WANTED)
        home.save
        with_scratch_path do |desk_path|
          home.publish_snapshot_to(desk_path)
          desk = Burl::Database.open(desk_path)
          begin
            lbd_damage(desk, "f.bin", sql)
            desk.save
            files = Burl::Attachments.new(home.db)
            files.rename(files.list(note).first, "g.bin")
            home.save
            rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
            plan = Burl::SyncExchange.plan_pull(desk, rows)
            tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
            with_scratch_path do |dest_path|
              fetched = [] of String
              Burl::SyncExchange.rebuild!(desk, tree, plan, dest_path) do |hash|
                fetched << hash
                WANTED
              end
              fetched.should eq([lbd_digest(WANTED)])
              dest = Burl::Database.open(dest_path)
              begin
                lbd_text(dest, "Alpha", "g.bin").should eq(String.new(WANTED))
              ensure
                dest.close
              end
            end
          ensure
            desk.close
          end
        end
      end
    end
  end
end

# `db` served on loopback, with an app folder and a config of their own.
private def lbd_served(db : Burl::Database, &)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      Burl::PhoneEngine.home!(app)
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
        receive_enabled: true, forks_enabled: true)
      host.sync_enabled = true
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield host.base_url, gate
      ensure
        host.close
        saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
        Burl::Attribution.process = previous
      end
    end
  end
end

describe "a send of a notebook with a damaged file" do
  LBD_DAMAGE.each do |(how, sql)|
    it "says it does not hold the contents home asks for where the file #{how}" do
      with_test_db do |home|
        lbd_create(home, "Alpha")
        home.save
        with_scratch_path do |path|
          home.publish_snapshot_to(path)
          sender = Burl::Database.open(path)
          begin
            lbd_add(sender, "Alpha", "f.bin", WANTED)
            lbd_damage(sender, "f.bin", sql)
            sender.save
            before = home.merkle.root_hash
            lbd_served(home) do |url, gate|
              expect_raises(Exception, "which this notebook does not hold") do
                Burl::Serve::Client.send_up(url, gate.code, sender, home.merkle.roots.map(&.hash).uniq!)
              end
            end
            home.merkle.root_hash.should eq(before)
          ensure
            sender.close
          end
        end
      end
    end
  end
end
