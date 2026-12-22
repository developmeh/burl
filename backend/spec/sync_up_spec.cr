require "./spec_helper"
require "../src/burl/phone_engine"

# The up direction by diff (plan 247 slice B, design note 1930, "Up by
# diff"): a phone's upload and the desk's send, drained from objects
# (`Import.apply_objects!`). Each example is held to the drain of a file
# the same side would have sent. Helpers are prefixed `su_`, since every
# backend spec shares one binary.

SU_QUESTION = <<-MD
  Some text.

  ## Which stack? {single}

  - [ ] Option A
  - [ ] Option B
  MD

private def su_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

private def su_body(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT body FROM notes WHERE title = ?", title, as: String)
end

private def su_append(db : Burl::Database, title : String, line : String) : Nil
  id = db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
  Burl::Notes.new(db.db).append_body(id, line)
  db.save
end

# What `sender` sends home by objects, holding `held`: stored, drained and
# released, as the route does it.
private def su_up!(sender : Burl::Database, home : Burl::Database, held : Array(String),
                   whole_identity : Bool = false) : Burl::SyncExchange::Up
  up = Burl::SyncExchange.up(sender, held, whole_identity)
  Burl::SyncExchange.lacking(home, up).should eq([] of String)
  pin = Burl::SyncExchange.ingest_up!(home, up)
  begin
    Burl::Import.apply_objects!(home, up, "sender")
  ensure
    Burl::SyncExchange.release_up!(home, pin)
  end
  home.save
  up
end

# The rows of `table` as text, for comparing two homes.
private def su_table(db : Burl::Database, table : String) : Array(String)
  columns = db.db.query_all("SELECT name FROM pragma_table_info(?) ORDER BY cid", table, as: String)
  out = [] of String
  db.db.query("SELECT #{columns.join(", ")} FROM #{table}") do |rs|
    rs.each { out << columns.map { (v = rs.read).is_a?(Bytes) ? v.hexstring : v.to_s }.join("|") }
  end
  out.sort
end

# A home with a few notes, attributed, and a desk that is a plain
# snapshot of it, as sync_tree_spec's `st_pair`.
private def su_desk(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  begin
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work = notes.create(nil, "Work", body: "w1")
      notes.create(work.id, "Log", body: (1..30).map { |i| "line #{i}" }.join('\n'))
      notes.create(nil, "Other", body: "o1")
      home.save
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          yield home, desk
        ensure
          desk.close
        end
      end
    end
  ensure
    Burl::Attribution.process = saved
  end
end

# A pull and its merge on the desk, as `pull` then `merge` run them.
private def su_pull_and_merge(home : Burl::Database, desk : Burl::Database, after_pull : Proc(Nil)? = nil) : Nil
  with_scratch_path do |dest|
    plan = Burl::SyncExchange.plan_pull(desk, su_rows(home))
    tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
    Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
    after_pull.try &.call
    desk.import_from!(dest)
    Burl::SyncExchange.keep_pulled!(desk, dest)
    desk.save
  end
end

# The desk's held set: the hashes of home's roots it names.
private def su_desk_held(home : Burl::Database, desk : Burl::Database) : Array(String)
  Burl::SyncExchange.plan_pull(desk, su_rows(home)).held
end

# A home with a note and a phone that is a fork of it, open as the app
# opens it.
private def su_phone(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    folder = notes.create(nil, "Folder", body: "f1")
    review = notes.create(folder.id, "Review", body: SU_QUESTION)
    notes.create(nil, "Elsewhere", body: "untouched")
    home.save
    with_scratch_path do |path|
      Burl::Fork.write!(home, review.id, path)
      with_scratch_path(".pages") do |pages|
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        engine = Burl::PhoneEngine.open(path, "SM-S921U")
        begin
          engine.publish(pages)
          yield home, engine, review.stable_id
        ensure
          engine.close unless engine.closed?
          Burl::Attribution.process = previous_process
          if previous_host
            ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host
          else
            ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
      end
    end
  end
end

# The phone's held set: the fork home pinned for it.
private def su_phone_held(phone : Burl::Database) : Array(String)
  [Burl::Merkle.hex(phone.db.query_one("SELECT fork_root FROM published_copies WHERE is_copy = 1", as: Bytes))]
end

# Drains the phone into two snapshots of `home`, once as today's upload
# (its lean copy, as a file) and once from objects, and yields both.
private def su_both_ways(home : Burl::Database, phone : Burl::Database, &)
  with_scratch_path do |by_file_path|
    with_scratch_path do |by_objects_path|
      home.publish_snapshot_to(by_file_path)
      home.publish_snapshot_to(by_objects_path)
      by_file = Burl::Database.open(by_file_path)
      by_objects = Burl::Database.open(by_objects_path)
      begin
        with_scratch_path do |lean|
          Burl::PhoneEngine.lean_copy(phone, lean)
          Burl::Import.apply!(by_file, lean, origin: "sender")
          by_file.save
        end
        up = su_up!(phone, by_objects, su_phone_held(phone), whole_identity: true)
        yield by_file, by_objects, up
      ensure
        by_file.close
        by_objects.close
      end
    end
  end
end

describe "the up direction by diff" do
  # The base hazard from B3-pull (design note 1930, "Ruled by
  # burl-coordinator"), for the send by objects: home's rows reach the
  # desk only at the merge, so the base the send finds is the state the
  # desk merged. Were it home's newer live tree, home's edit after the
  # pull would read as the desk deleting it.
  # Predicted: home ends with all three lines, as a whole-snapshot send
  # leaves it, and the same live tree.
  it "lands home's and the desk's edits when home edits after a pull (base)" do
    su_desk do |home, desk|
      su_append(home, "Log", "home before the pull")
      su_append(desk, "Log", "desk edit")
      su_pull_and_merge(home, desk, -> { su_append(home, "Log", "home after the pull"); nil })
      with_scratch_path do |whole_path|
        home.publish_snapshot_to(whole_path)
        whole = Burl::Database.open(whole_path)
        begin
          with_scratch_path do |snapshot|
            desk.publish_snapshot_to(snapshot)
            whole.import_from!(snapshot)
            whole.save
          end
          su_up!(desk, home, su_desk_held(home, desk))
          log = su_body(home, "Log")
          log.should contain("desk edit")
          log.should contain("home before the pull")
          log.should contain("home after the pull")
          home.merkle.root_hash.should eq(whole.merkle.root_hash)
        ensure
          whole.close
        end
      end
    end
  end

  # Predicted: after a pull and merge, a one-line desk edit sends the
  # objects of that change only, none of which home held, and a send
  # with nothing new sends none.
  it "sends only the objects home lacks" do
    su_desk do |home, desk|
      su_pull_and_merge(home, desk)
      unchanged = Burl::SyncExchange.up(desk, su_desk_held(home, desk))
      unchanged.objects.should be_empty
      su_append(desk, "Log", "desk edit")
      up = Burl::SyncExchange.up(desk, su_desk_held(home, desk))
      up.objects.size.should be > 0
      up.objects.size.should be <= 6
      up.objects.each { |o| home.merkle.object_kind(o.hash).should be_nil }
    end
  end

  # Predicted: a phone's edit drains from objects to the live tree its
  # lean copy drains to, and the fork pin moves on to the phone's root.
  it "drains a phone's edit to the tree its file would" do
    su_phone do |home, engine, stable_id|
      notes = Burl::Notes.new(engine.db.db)
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      notes.append_body(id, "phone line")
      engine.db.save
      su_both_ways(home, engine.db) do |by_file, by_objects, up|
        su_body(by_objects, "Review").should contain("phone line")
        by_objects.merkle.root_hash.should eq(by_file.merkle.root_hash)
        copy_id = up.claims.first.copy_id
        by_objects.merkle.root_hash_named("fork:#{copy_id}").should eq(up.root)
        by_objects.merkle.root_hash_named("fork:#{copy_id}").should eq(by_file.merkle.root_hash_named("fork:#{copy_id}"))
      end
    end
  end

  # rule:upheldreach. A phone's edit that brings a note back to a state
  # home once held re-sends objects home already has, a held note with
  # its held line under it. Home held the line's text "Some text, again"
  # before the fork, and the phone writes it again. Predicted: the
  # upload drains from objects like any edit. Before the rule, the held
  # line read as a stray and the upload was refused ("is not one the
  # sent root reaches"), so the phone fell back to its whole file.
  it "drains an edit that brings a note back to a state home once held" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      review = notes.create(nil, "Review", body: "Some text.\nsecond")
      notes.create(nil, "Elsewhere", body: "untouched")
      line = notes.blocks.of(review.id)[0].stable_id
      notes.blocks.set_text(line, "Some text, again")
      home.save
      notes.blocks.set_text(line, "Some text.")
      home.save
      with_scratch_path do |path|
        Burl::Fork.write!(home, review.id, path)
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        engine = Burl::PhoneEngine.open(path, "SM-S921U")
        begin
          Burl::Blocks.new(engine.db.db).set_text(line, "Some text, again")
          engine.db.save
          up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
          up.objects.any? { |o| home.merkle.object_kind(o.hash) }.should be_true
          su_up!(engine.db, home, su_phone_held(engine.db), whole_identity: true)
          su_body(home, "Review").should eq("Some text, again\nsecond")
        ensure
          engine.close unless engine.closed?
          Burl::Attribution.process = previous_process
          if previous_host
            ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host
          else
            ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
      end
    end
  end

  # rule:upscope, with rule:upheldreach beside it (burl-coordinator,
  # 2026-12-02): following a held object's lists must not open an oracle.
  # A phone scoped to one note sends a line home holds outside that scope,
  # and then one home has never held. Predicted: both are refused alike,
  # each named as a stray, so the answer says nothing about what home
  # holds beyond the phone's root.
  it "refuses a sent object outside the root alike, whether home holds it or not" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      outside = home.db.query_one(
        "SELECT b.stable_id FROM blocks b JOIN notes n ON n.id = b.note_id WHERE n.title = 'Elsewhere'", as: String)
      held = Burl::Merkle::Blob.of("block", Burl::Merkle.serialize_block(outside, "untouched", nil), [] of String)
      unheld = Burl::Merkle::Blob.of("block", Burl::Merkle.serialize_block(outside, "never written anywhere", nil), [] of String)
      home.merkle.object_kind(held.hash).should eq("block")
      home.merkle.object_kind(unheld.hash).should be_nil
      refusals = {held, unheld}.map do |blob|
        up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
        extra = Burl::SyncExchange::WireObject.new(blob.hash, blob.kind, blob.text, [] of String)
        stray = Burl::SyncExchange::Up.new(up.root, up.objects + [extra], up.claims, up.roots, up.notes,
          up.ordinals, up.retired, up.identity, up.settings, up.skips, up.drains)
        ex = expect_raises(Burl::SyncExchange::Error) { Burl::SyncExchange.ingest_up!(home, stray) }
        (ex.message || "").sub(blob.hash, "<sent>")
      end
      refusals[0].should contain("<sent> is not one the sent root")
      refusals[0].should eq(refusals[1])
    end
  end

  # The phone's answers (design note 1930; burl-coordinator's brief):
  # the writes an answer typed on the phone makes reach home as its
  # file's drain carries them. Predicted: home holds the phone's write
  # (client ui, host SM-S921U) and the attribution naming it, and both
  # identity tables match the file drain's row for row.
  it "carries the phone's answer and its attribution writes home intact" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      engine.answer(id, 0, 1)
      engine.db.save
      su_both_ways(home, engine.db) do |by_file, by_objects, _up|
        su_body(by_objects, "Review").should contain("- [x] Option B")
        writer = by_objects.db.query_all(<<-SQL, as: String)
          SELECT w.write_id FROM attribution_writes w
          JOIN line_attributions l ON l.write_id = w.write_id
          WHERE w.client = 'ui' AND w.host = 'SM-S921U'
          SQL
        writer.should_not be_empty
        {"attribution_writes", "line_attributions"}.each do |table|
          su_table(by_objects, table).should eq(su_table(by_file, table))
        end
      end
    end
  end

  # Predicted: an attachment home lacks is answered by its digest before
  # anything is ingested; once its bytes are here, it drains as the file
  # drain does.
  it "names the attachment bytes home lacks, and drains them once they arrive" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      bytes = "a picture, as bytes".to_slice
      Burl::Attachments.new(engine.db.db).add(id, "pic.png", bytes, "image/png")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      digest = Burl::Attachments.content_digest(bytes)
      Burl::SyncExchange.lacking(home, up).should eq([digest])
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Attachments.store_file(conn, "pic.png", bytes, "image/png") }
      Burl::SyncExchange.lacking(home, up).should be_empty
      su_both_ways(home, engine.db) do |by_file, by_objects, _up|
        by_objects.merkle.root_hash.should eq(by_file.merkle.root_hash)
        su_table(by_objects, "note_files").size.should eq(su_table(by_file, "note_files").size)
      end
    end
  end

  # Predicted: a child that neither arrived nor is held refuses the whole
  # upload, and nothing it carried is left in the store or pinned.
  it "refuses an upload whose objects name a child that is not here" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      block = up.objects.find! { |o| o.kind == "block" }
      broken = up.copy_with(objects: up.objects.reject { |o| o.hash == block.hash })
      before = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
      expect_raises(Burl::SyncExchange::Error, /edge \d+ names no object where a block object belongs/) do
        Burl::SyncExchange.ingest_up!(home, broken)
      end
      home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
      home.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'sync-up:%'").as(Int64).should eq(0)
      # The control: the whole upload is stored.
      pin = Burl::SyncExchange.ingest_up!(home, up)
      home.merkle.root_hash_named(pin).should eq(up.root)
    end
  end

  # The /sync/up break pass on 7c88b1e95 (C1, H1, H2, L1, L2): the drain
  # from objects makes, over the parsed upload, every check the file
  # drain makes over a file (design note 1930, "What the object path
  # checks"). Each example is the attack itself; each is refused before
  # anything is written, by `SyncExchange::Error`, the route's 409.

  # C1: an identity "table" is a name from the JSON. Predicted: one not in
  # the format's identity tables is refused, and no row lands in it; the
  # control, the same upload with its own identity rows, drains.
  it "refuses an identity table that is not one, and a column home's table lacks" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      forged_root = Burl::SyncExchange::IdentityTable.new("merkle_roots", ["name", "hash", "kind", "created_at"],
        [[JSON::Any.new("fork:evil"), JSON::Any.new({"b64" => JSON::Any.new(Base64.strict_encode(Bytes.new(32, 7_u8)))}),
          JSON::Any.new("pin"), JSON::Any.new("2026-11-29T00:00:00.000Z")]])
      expect_raises(Burl::SyncExchange::Error, /merkle_roots/) do
        Burl::SyncExchange.ingest_up!(home, up.copy_with(identity: up.identity + [forged_root]))
      end
      expect_raises(Burl::SyncExchange::Error, /merkle_roots/) do
        Burl::Import.apply_objects!(home, up.copy_with(identity: up.identity + [forged_root]), "sender")
      end
      home.merkle.root_hash_named("fork:evil").should be_nil
      writes = up.identity.find! { |t| t.table == "attribution_writes" }
      injected = writes.copy_with(columns: writes.columns.map_with_index { |c, i| i.zero? ? "#{c}) VALUES (NULL); DROP TABLE notes; --" : c })
      expect_raises(Burl::SyncExchange::Error, /attribution_writes/) do
        Burl::SyncExchange.ingest_up!(home, up.copy_with(identity: up.identity.map { |t| t.table == "attribution_writes" ? injected : t }))
      end
      home.db.scalar("SELECT count(*) FROM notes").as(Int64).should be > 0
      su_up!(engine.db, home, su_phone_held(engine.db), whole_identity: true)
      su_body(home, "Review").should contain("phone line")
    end
  end

  # H1: a filename is the JSON's. Predicted: "../evil.png" is refused
  # before anything is stored, and no attachment of that name lands.
  it "refuses an attachment name that is not a filename" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      bytes = "a picture".to_slice
      Burl::Attachments.new(engine.db.db).add(id, "pic.png", bytes, "image/png")
      engine.db.save
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Attachments.store_file(conn, "pic.png", bytes, "image/png") }
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      evil = up.copy_with(notes: up.notes.map { |n| n.copy_with(attachments: n.attachments.map { |a| a.copy_with(filename: "../evil.png") }) })
      before = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
      expect_raises(Burl::SyncExchange::Error, /evil/) { Burl::SyncExchange.ingest_up!(home, evil) }
      expect_raises(Burl::SyncExchange::Error, /evil/) { Burl::Import.apply_objects!(home, evil, "sender") }
      home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
      home.db.scalar("SELECT count(*) FROM sqlar WHERE filename LIKE '%..%'").as(Int64).should eq(0)
    end
  end

  it "takes a stored attachment name with a control character, unchanged on both sides" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      bytes = "a picture".to_slice
      Burl::WriteTransaction.open(engine.db.db) do |conn|
        Burl::Attachments.new(engine.db.db).insert_unhashed(conn, id, "a\eb.png", bytes, "image/png")
        Burl::Merkle.new(conn).touch!(id)
      end
      engine.db.save
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Attachments.store_file(conn, "a\eb.png", bytes, "image/png") }
      su_both_ways(home, engine.db) do |by_file, by_objects, _up|
        {by_file, by_objects, engine.db}.each do |db|
          note = db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
          Burl::Attachments.new(db.db).list(note).map(&.filename).should contain("a\eb.png")
        end
        by_objects.merkle.root_hash.should eq(by_file.merkle.root_hash)
      end
    end
  end

  # H2: an object's kind is not in its hash. Predicted: a block sent as a
  # settings object is refused, and nothing it carried is stored.
  it "refuses an object sent under another kind" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      block = up.objects.find! { |o| o.kind == "block" }
      forged = up.copy_with(objects: up.objects.map { |o| o.hash == block.hash ? o.copy_with(kind: "settings") : o })
      expect_raises(Burl::SyncExchange::Error, /#{block.hash}/) { Burl::SyncExchange.ingest_up!(home, forged) }
      home.merkle.object_kind(block.hash).should be_nil
    end
  end

  # Scope: only the root's closure is taken, as a file drain adopts only
  # that. Predicted: an object nothing in the upload reaches is refused.
  it "refuses an object the sent root does not reach" do
    su_phone do |home, engine, _stable_id|
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      stray = Burl::Merkle::Blob.of("block", Burl::Merkle.serialize_block("01a2bad0000000000000000000000001", "stray", nil), [] of String)
      extra = up.copy_with(objects: up.objects + [Burl::SyncExchange::WireObject.new(stray.hash, stray.kind, stray.text, [] of String)])
      expect_raises(Burl::SyncExchange::Error, /#{stray.hash}/) { Burl::SyncExchange.ingest_up!(home, extra) }
      home.merkle.object_kind(stray.hash).should be_nil
    end
  end

  # L2: a list delta's run is the JSON's. Predicted: a run that is not two
  # numbers, or falls outside its base, is refused as an Error, not raised
  # as an ArgumentError or an IndexError (a 500 at the route).
  it "refuses a malformed list delta as the upload's error" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      delta = up.objects.find { |o| o.base } || up.objects.find! { |o| o.kind == "note" }
      base = delta.base || su_phone_held(engine.db).first
      ["=a:b", "=0:999999", "=-1:2"].each do |run|
        bad = up.copy_with(objects: up.objects.map { |o| o.hash == delta.hash ? o.copy_with(base: base, list: [run]) : o })
        expect_raises(Burl::SyncExchange::Error) { Burl::SyncExchange.ingest_up!(home, bad) }
      end
    end
  end

  # L1: an absent handle names a digest and no bytes. Predicted: one of
  # size 0 for bytes that are not empty is refused, and home still counts
  # that digest as lacking afterwards, so an honest upload sends it.
  it "refuses an absent handle of size 0, which would pass for the empty file" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      bytes = "a picture".to_slice
      Burl::Attachments.new(engine.db.db).add(id, "pic.png", bytes, "image/png")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      digest = Burl::Attachments.content_digest(bytes)
      forged = up.copy_with(notes: up.notes.map { |n| n.copy_with(attachments: n.attachments.map { |a| a.copy_with(kind: "chunked", present: false, size: 0_i64) }) })
      expect_raises(Burl::SyncExchange::Error, /size/) { Burl::Import.apply_objects!(home, forged, "sender") }
      Burl::SyncExchange.lacking(home, up).should eq([digest])
      # And a forged row already here, size 0 with no chunks, is not taken
      # for those bytes.
      Burl::WriteTransaction.open(home.db) do |conn|
        conn.exec "INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec) VALUES (?, 'pic.png', NULL, 0, 0, 'stored')", digest
      end
      Burl::SyncExchange.lacking(home, up).should eq([digest])
    end
  end

  # The /sync/up break pass's second re-run, on ea60c7056.

  # HIGH: an attachment's digest named a spool file by path. Predicted: a
  # digest that is not 64 hex digits is refused before anything reads a
  # file by it.
  it "refuses an attachment digest that is not a hash" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Attachments.new(engine.db.db).add(id, "pic.png", "a picture".to_slice, "image/png")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      ["../../dev/zero", "a\0b"].each do |digest|
        evil = up.copy_with(notes: up.notes.map { |n| n.copy_with(attachments: n.attachments.map { |a| a.copy_with(digest: digest) }) })
        expect_raises(Burl::SyncExchange::Error, /digest/) { Burl::SyncExchange.validate_up!(home, evil) }
      end
    end
  end

  # MEDIUM: a child's kind came from the sender before the store. Predicted:
  # a held block resent as a "note", under a new root that names it as a
  # note, is refused, as is one hash sent twice.
  it "takes a held child's kind from the store, and refuses a hash sent twice" do
    su_phone do |home, engine, _stable_id|
      block = home.db.query_all("SELECT hash FROM objects WHERE kind = 'block' LIMIT 1", as: Bytes).first
      held = Burl::Merkle.hex(block)
      body = home.merkle.object(held).not_nil!
      root = Burl::Merkle::Blob.of("root", Burl::Merkle.serialize_root(1, false), [held])
      forged = Burl::SyncExchange::Up.new(root.hash,
        [Burl::SyncExchange::WireObject.new(held, "note", body, [] of String),
         Burl::SyncExchange::WireObject.new(root.hash, "root", root.text, [held])],
        [] of Burl::SyncExchange::ClaimRow, [] of Burl::SyncExchange::RootRow, [] of Burl::SyncExchange::UpNote,
        [] of Burl::SyncExchange::Ordinals, [] of Burl::SyncExchange::RetiredRow, [] of Burl::SyncExchange::IdentityTable,
        [] of Burl::SyncExchange::SettingRow, [] of {String, String}, [] of {String, String})
      expect_raises(Burl::SyncExchange::Error, /#{root.hash}/) { Burl::SyncExchange.ingest_up!(home, forged) }
      home.merkle.object_kind(root.hash).should be_nil
      twice = forged.copy_with(objects: [forged.objects[1], forged.objects[1]])
      expect_raises(Burl::SyncExchange::Error, /twice/) { Burl::SyncExchange.ingest_up!(home, twice) }
    end
  end

  # MEDIUM-LOW: the scope walk followed a resent held object's list as
  # sent. Predicted: home's own live root resent with a list naming a
  # stray block does not make that block reached.
  it "walks a held object by its stored list, not the one sent" do
    su_phone do |home, _engine, _stable_id|
      live = home.merkle.root_hash
      stray = Burl::Merkle::Blob.of("block", Burl::Merkle.serialize_block("01a2bad0000000000000000000000002", "stray", nil), [] of String)
      forged = Burl::SyncExchange::Up.new(live,
        [Burl::SyncExchange::WireObject.new(stray.hash, stray.kind, stray.text, [] of String),
         Burl::SyncExchange::WireObject.new(live, "root", home.merkle.object(live).not_nil!, [stray.hash])],
        [] of Burl::SyncExchange::ClaimRow, [] of Burl::SyncExchange::RootRow, [] of Burl::SyncExchange::UpNote,
        [] of Burl::SyncExchange::Ordinals, [] of Burl::SyncExchange::RetiredRow, [] of Burl::SyncExchange::IdentityTable,
        [] of Burl::SyncExchange::SettingRow, [] of {String, String}, [] of {String, String})
      expect_raises(Burl::SyncExchange::Error, /#{stray.hash}/) { Burl::SyncExchange.ingest_up!(home, forged) }
      home.merkle.object_kind(stray.hash).should be_nil
    end
  end

  # MEDIUM-LOW: an absent handle here of the wrong size made the fill
  # return without filling. Predicted: the verified bytes fill it, and its
  # size becomes theirs.
  it "fills an absent handle of the wrong size with the verified bytes" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      bytes = Random.new(9).random_bytes(200_000)
      Burl::Attachments.new(engine.db.db).add_chunked(id, "big.bin", bytes, "application/octet-stream")
      engine.db.save
      digest = Burl::Attachments.content_digest(bytes)
      handle = Burl::WriteTransaction.open(home.db) do |conn|
        conn.scalar("INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec) VALUES (?, 'big.bin', NULL, 999, 0, 'stored') RETURNING id", digest).as(Int64)
      end
      with_scratch_path(".spool") do |spool|
        Dir.mkdir_p(spool)
        File.write(File.join(spool, digest), bytes)
        up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
        pin = Burl::SyncExchange.ingest_up!(home, up)
        begin
          Burl::Import.apply_objects!(home, up, "sender", spool: spool)
        ensure
          Burl::SyncExchange.release_up!(home, pin)
        end
      end
      Burl::Attachments.file_bytes?(home.db, handle).should eq(bytes)
      home.db.query_one("SELECT size_raw FROM files WHERE id = ?", handle, as: Int64).should eq(bytes.size)
    end
  end

  # LOW: these were 500s. Predicted: a table's key column left out, a list
  # entry that is not a hash, and identity cells that are not cells are
  # each the upload's error.
  it "refuses a missing key column, a list entry that is not a hash, and a cell that is not one" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      table, keys = Burl::Migrate::IDENTITY_KEYS.first
      columns = home.db.query_all("SELECT name FROM pragma_table_info(?)", table, as: String) - keys
      keyless = up.copy_with(identity: [Burl::SyncExchange::IdentityTable.new(table, columns, [] of Array(JSON::Any))])
      expect_raises(Burl::SyncExchange::Error, /key/) { Burl::SyncExchange.validate_up!(home, keyless) }
      note = up.objects.find! { |o| o.kind == "note" }
      not_hex = up.copy_with(objects: up.objects.map { |o| o.hash == note.hash ? o.copy_with(base: nil, list: ["zz"]) : o })
      expect_raises(Burl::SyncExchange::Error, /zz/) { Burl::SyncExchange.validate_up!(home, not_hex) }
      writes = up.identity.find! { |t| t.table == "attribution_writes" && !t.rows.empty? }
      [JSON::Any.new({"b64" => JSON::Any.new(5_i64)}), JSON::Any.new({"x" => JSON::Any.new("y")}),
       JSON::Any.new({"b64" => JSON::Any.new("not base64!")}), JSON::Any.new([JSON::Any.new(1_i64)])].each do |cell|
        bad = writes.copy_with(rows: [[cell] + writes.rows.first[1..]])
        expect_raises(Burl::SyncExchange::Error, /cell/) do
          Burl::SyncExchange.validate_up!(home, up.copy_with(identity: [bad]))
        end
      end
    end
  end

  # The third break pass, on 3ac53a8a7.

  # MEDIUM-HIGH: a list delta's runs were bounded one by one, not in
  # total, so runs repeating a held base's whole list allocated runs times
  # its length before any hash was checked. Predicted: a list that expands
  # past its own length plus its base's is refused before it is built, on
  # /sync/up and on a phone applying home's payload alike.
  it "refuses a list delta that expands past its runs' bound, both directions" do
    su_phone do |home, engine, _stable_id|
      base = home.merkle.root_hash
      width = home.merkle.edges_of(base).size
      width.should be > 0
      runs = Array.new(20_000) { "=0:#{width}" }
      bomb = Burl::SyncExchange::WireObject.new("ab" * 32, "root", "x", runs, base)
      up = Burl::SyncExchange::Up.new(bomb.hash, [bomb],
        [] of Burl::SyncExchange::ClaimRow, [] of Burl::SyncExchange::RootRow, [] of Burl::SyncExchange::UpNote,
        [] of Burl::SyncExchange::Ordinals, [] of Burl::SyncExchange::RetiredRow, [] of Burl::SyncExchange::IdentityTable,
        [] of Burl::SyncExchange::SettingRow, [] of {String, String}, [] of {String, String})
      expect_raises(Burl::SyncExchange::Error, /longer than/) { Burl::SyncExchange.ingest_up!(home, up) }
      # Down: the same list against the phone's own live tree.
      width_here = engine.db.merkle.edges_of(engine.db.merkle.root_hash).size
      payload = Burl::SyncExchange::Payload.new([] of Burl::SyncExchange::Version,
        [bomb.copy_with(base: engine.db.merkle.root_hash, list: Array.new(20_000) { "=0:#{width_here}" })])
      expect_raises(Burl::SyncExchange::Error, /longer than/) { Burl::SyncExchange.apply!(engine.db, payload) }
    end
  end

  # MEDIUM: ordinals are the sender's, and the merge hands them to
  # SortKey. Predicted: an empty one, one with a character outside
  # SortKey's digits, one ending in "0", and two lines sharing one are each
  # the upload's error.
  it "refuses ordinals SortKey would not have made" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      ords = up.ordinals.find! { |o| o.lines.size >= 2 }
      bad = [
        ords.lines.map_with_index { |(sid, key), i| {sid, i.zero? ? "" : key} },
        ords.lines.map_with_index { |(sid, key), i| {sid, i.zero? ? "V!" : key} },
        ords.lines.map_with_index { |(sid, key), i| {sid, i.zero? ? "V0" : key} },
        ords.lines.map { |(sid, _)| {sid, ords.lines.first[1]} },
      ]
      bad.each do |lines|
        forged = up.copy_with(ordinals: up.ordinals.map { |o| o.stable_id == ords.stable_id ? o.copy_with(lines: lines) : o })
        expect_raises(Burl::SyncExchange::Error, /ordinal/) { Burl::SyncExchange.validate_up!(home, forged) }
      end
    end
  end

  # The same gap on the file drain, on master before this lane: a copy
  # file's block ordinal is its own to write. Predicted: one ending in "0"
  # refuses the drain, nothing written, rather than raising SortKey::Error
  # out of the merge (a 500 at /receive) or being stored.
  it "refuses a copy file whose ordinal SortKey would not have made" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      key = engine.db.db.query_one("SELECT ordinal FROM blocks WHERE note_id = ? ORDER BY ordinal DESC LIMIT 1", id, as: String)
      engine.db.db.exec("UPDATE blocks SET ordinal = ? WHERE note_id = ? AND ordinal = ?", key + "0", id, key)
      before = home.db.scalar("SELECT count(*) FROM imports").as(Int64)
      with_scratch_path do |copy|
        engine.db.publish_snapshot_to(copy)
        expect_raises(Burl::Import::Refused, /ordinal/) { Burl::Import.apply!(home, copy, origin: "sender") }
      end
      home.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(before)
    end
  end

  # The fourth break pass, on 6f31e75bf.

  # L1: sent ordinals are paired with a note's lines by position, so ones
  # that do not ascend in the tree's order would sort the rows against the
  # note's hash. Predicted: a note's sent ordinals reversed are refused.
  it "refuses sent ordinals that do not ascend in the tree's order" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      Burl::Notes.new(engine.db.db).append_body(id, "phone line")
      engine.db.save
      up = Burl::SyncExchange.up(engine.db, su_phone_held(engine.db), true)
      ords = up.ordinals.find! { |o| o.lines.size >= 2 }
      keys = ords.lines.map(&.[1]).reverse
      reversed = ords.lines.map_with_index { |(sid, _), i| {sid, keys[i]} }
      forged = up.copy_with(ordinals: up.ordinals.map { |o| o.stable_id == ords.stable_id ? o.copy_with(lines: reversed) : o })
      pin = Burl::SyncExchange.ingest_up!(home, forged)
      begin
        expect_raises(Burl::SyncExchange::Error, /ascend/) { Burl::Import.apply_objects!(home, forged, "sender") }
      ensure
        Burl::SyncExchange.release_up!(home, pin)
      end
    end
  end

  # L2: a run that is not two numbers, or overflows, raised past the down
  # path's caller. Predicted: on a phone applying home's payload, "=x:1"
  # and "=2147483647:1" are each the payload's error.
  it "refuses a malformed run on the down path as the payload's error" do
    su_phone do |_home, engine, _stable_id|
      base = engine.db.merkle.root_hash
      ["=x:1", "=2147483647:1", "=1"].each do |run|
        object = Burl::SyncExchange::WireObject.new("cd" * 32, "root", "x", [run], base)
        payload = Burl::SyncExchange::Payload.new([] of Burl::SyncExchange::Version, [object])
        expect_raises(Burl::SyncExchange::Error) { Burl::SyncExchange.apply!(engine.db, payload) }
      end
    end
  end

  # NIT 4, on master before this lane: a copy file's ordinal that is not
  # TEXT failed the drain's read with a type error, a 500 at /receive.
  # Predicted: it refuses the drain.
  it "refuses a copy file whose ordinal is not text" do
    su_phone do |home, engine, stable_id|
      id = engine.db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
      key = engine.db.db.query_one("SELECT ordinal FROM blocks WHERE note_id = ? ORDER BY ordinal LIMIT 1", id, as: String)
      with_scratch_path do |copy|
        engine.db.publish_snapshot_to(copy)
        # The crafted file: blocks without STRICT, so a BLOB can sit there.
        raw = DB.open("sqlite3://#{copy}")
        begin
          raw.exec "PRAGMA writable_schema = ON"
          raw.exec "UPDATE sqlite_schema SET sql = replace(sql, ') STRICT', ')') WHERE name = 'blocks'"
        ensure
          raw.close
        end
        raw = DB.open("sqlite3://#{copy}")
        begin
          raw.exec "UPDATE blocks SET ordinal = X'41' WHERE note_id = ? AND ordinal = ?", id, key
          raw.scalar("SELECT typeof(ordinal) FROM blocks WHERE note_id = ? AND ordinal = X'41'", id).should eq("blob")
        ensure
          raw.close
        end
        expect_raises(Burl::Import::Refused, /ordinal/) { Burl::Import.apply!(home, copy, origin: "sender") }
      end
    end
  end
end
