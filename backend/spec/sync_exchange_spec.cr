require "./spec_helper"

# The diff sync's exchange, home to phone (plan 247 slice B, note 1930).
# Helpers are prefixed `sx_`, since every backend spec shares one binary.

private SX_PEER = "SHA256:phone"

# A home with Work > Handoffs > Log and Work > Plans, edited and saved a
# few times so it names several checkpoints, and a phone fork of Work.
private def sx_home(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    work = notes.create(nil, "Work", body: "w1")
    handoffs = notes.create(work.id, "Handoffs", body: "h1")
    log = notes.create(handoffs.id, "Log", body: (1..40).map { |i| "line #{i}" }.join('\n'))
    notes.create(work.id, "Plans", body: "p1")
    notes.create(nil, "Elsewhere", body: "not forked")
    home.save
    notes.append_body(log.id, "line 41")
    home.save
    notes.set_body(handoffs.id, "h1\nh2")
    home.save
    with_scratch_path do |phone_path|
      result = Burl::Fork.write!(home, work.id, phone_path)
      phone = Burl::Database.open(phone_path)
      begin
        yield home, phone, work, log, result.root
      ensure
        phone.close
      end
    end
  end
end

# Every object `hash` reaches in `db`, through `edges_of`.
private def sx_closure(db : Burl::Database, hash : String, seen = Set(String).new) : Set(String)
  return seen unless seen.add?(hash)
  db.merkle.edges_of(hash).each { |child| sx_closure(db, child, seen) }
  seen
end

private def sx_sync!(home : Burl::Database, phone : Burl::Database, work : Burl::Note,
                     fork_root : String, sync_id : String) : Burl::SyncExchange::Payload
  payload = Burl::SyncExchange.down(home, SX_PEER, work.stable_id, held_roots: [fork_root])
  Burl::SyncExchange.apply!(phone, payload)
  Burl::SyncExchange.record!(home, SX_PEER, work.stable_id, sync_id, payload.versions.map(&.name))
  payload
end

describe Burl::SyncExchange do
  # Predicted: after the first sync the phone holds every version of Work
  # home names, with its whole closure, under a root of home's name; and
  # it holds nothing of the note home did not fork.
  it "carries every version of the scope note home holds on the first sync" do
    sx_home do |home, phone, work, _, fork_root|
      versions = Burl::SyncExchange.versions(home, work.stable_id)
      # The fixture fired: three saves name at least three checkpoints.
      versions.size.should be >= 3
      sx_sync!(home, phone, work, fork_root, "s1")
      versions.each do |v|
        phone.merkle.root_hash_named(v.name).should_not be_nil
        sx_closure(home, v.note).each { |h| phone.merkle.object_kind(h).should_not be_nil }
      end
      phone.db.scalar("SELECT count(*) FROM objects WHERE kind = 'note' AND instr(body, 'Elsewhere') > 0").as(Int64).should eq(0)
      # Every version of the deepest note home can restore, the phone can too.
      log = home.db.query_one("SELECT stable_id FROM notes WHERE title = 'Log'", as: String)
      home_versions = versions.flat_map { |v| sx_closure(home, v.note).to_a }.to_set &
                      home.merkle.note_object_hashes(log).to_set
      home_versions.size.should be >= 2
      (home_versions - phone.merkle.note_object_hashes(log).to_set).should be_empty
    end
  end

  # Predicted: with nothing new at home, a second sync sends nothing, and
  # the phone's file does not change.
  it "sends nothing when nothing changed" do
    sx_home do |home, phone, work, _, fork_root|
      sx_sync!(home, phone, work, fork_root, "s1")
      objects = phone.db.scalar("SELECT count(*) FROM objects").as(Int64)
      roots = phone.db.scalar("SELECT count(*) FROM merkle_roots").as(Int64)
      3.times do |i|
        payload = sx_sync!(home, phone, work, fork_root, "s#{i + 2}")
        payload.versions.should be_empty
        payload.objects.should be_empty
      end
      phone.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects)
      phone.db.scalar("SELECT count(*) FROM merkle_roots").as(Int64).should eq(roots)
    end
  end

  # Predicted: an edit at home after a sync travels as the new versions
  # only, and the long note's new list travels as a delta, much shorter
  # than the list.
  it "sends only what changed since, with a long list as a delta" do
    sx_home do |home, phone, work, log, fork_root|
      sx_sync!(home, phone, work, fork_root, "s1")
      Burl::Notes.new(home.db).append_body(log.id, "line 42")
      home.save
      payload = sx_sync!(home, phone, work, fork_root, "s2")
      payload.versions.size.should eq(1)
      log_object = payload.objects.find! { |o| o.kind == "note" && o.body.includes?("Log") }
      log_object.base.should_not be_nil
      full = home.merkle.edges_of(log_object.hash)
      # 42 lines, plus whatever else the note lists (its child notes, guidance).
      full.size.should be >= 42
      log_object.list.size.should be < 5
      phone.merkle.edges_of(log_object.hash).should eq(full)
    end
  end

  # Predicted: a root the phone has thinned since a sync is not sent back
  # to it, because home recorded the phone holding it.
  it "never sends back a root the phone has thinned" do
    sx_home do |home, phone, work, _, fork_root|
      first = sx_sync!(home, phone, work, fork_root, "s1")
      thinned = first.versions.first.name
      phone.db.exec "DELETE FROM merkle_roots WHERE name = ?", thinned
      payload = sx_sync!(home, phone, work, fork_root, "s2")
      payload.versions.map(&.name).should_not contain(thinned)
      phone.merkle.root_hash_named(thinned).should be_nil
    end
  end

  # Predicted: an object whose hash does not match what it came with
  # stops the whole payload, and nothing of it lands.
  it "lands a payload whole or not at all" do
    sx_home do |home, phone, work, _, fork_root|
      payload = Burl::SyncExchange.down(home, SX_PEER, work.stable_id, held_roots: [fork_root])
      objects = payload.objects.dup
      # Any object will do; a history that only rewords notes sends no new block.
      objects.empty?.should be_false
      i = 0
      bad = objects[i]
      objects[i] = Burl::SyncExchange::WireObject.new(bad.hash, bad.kind, bad.body + "x", bad.list, bad.base)
      before = phone.db.scalar("SELECT count(*) FROM objects").as(Int64)
      expect_raises(Burl::Merkle::Error, /hashes to/) do
        Burl::SyncExchange.apply!(phone, Burl::SyncExchange::Payload.new(payload.versions, objects))
      end
      phone.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
      phone.db.scalar("SELECT count(*) FROM merkle_roots WHERE reason = 'synced'").as(Int64).should eq(0)
    end
  end

  # Predicted: any list survives encode-then-expand against any base.
  it "round-trips a list delta through inserts, deletes and moves" do
    random = Random.new(247)
    hashes = (0...60).map { |i| Digest::SHA256.hexdigest("h#{i}") }
    with_test_db do |db|
      200.times do
        base = hashes.sample(random.rand(0..30), random)
        children = (base.select { random.rand < 0.8 } + hashes.sample(random.rand(0..5), random)).uniq.shuffle(random)
        children = children.sort_by { |h| base.index(h) || 100 } if random.rand < 0.5
        encoded = Burl::SyncExchange.encode(base, children)
        expanded = [] of String
        encoded.each do |entry|
          if entry.starts_with?('=')
            start, count = entry[1..].split(':').map(&.to_i)
            expanded.concat(base[start, count])
          else
            expanded << entry
          end
        end
        expanded.should eq(children)
      end
      db.should_not be_nil
    end
  end
end

describe "Burl::SyncExchange.switch!" do
  # Predicted: after home edits, attaches and syncs again, the phone's live
  # tree is the fresh fork's, the two files say the same thing by the fork
  # digest a fresh pull would compare, the phone keeps its file and its
  # history, and only the new attachment's bytes are asked for.
  it "moves the phone onto home's fresh fork, keeping its file and history" do
    sx_home do |home, phone, work, log, fork_root|
      plans = home.db.query_one("SELECT id FROM notes WHERE title = 'Plans'", as: Int64)
      Burl::Attachments.new(home.db).add(log.id, "kept.txt", "kept bytes".to_slice, "text/plain")
      home.save
      sx_sync!(home, phone, work, fork_root, "s1")
      notes = Burl::Notes.new(home.db)
      notes.append_body(log.id, "line 42")
      notes.set_body(plans, "p1\np2")
      Burl::Attachments.new(home.db).add(plans, "new.txt", "new bytes".to_slice, "text/plain")
      # A key and a retired remark: rows a fork carries and no hash covers.
      home.db.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:home-key', ?, 'home', 'root')",
        Bytes.new(32, 7_u8)
      line = notes.blocks.of(log.id)[0].stable_id
      remark = notes.annotate(log.id, line, "why line 1?", "SHA256:home-key")
      home.db.exec "UPDATE annotations SET retired_at = '2026-11-28T12:00:00.000Z' WHERE stable_id = ?", remark.stable_id
      home.save
      with_scratch_path do |fresh_path|
        result = Burl::Fork.write!(home, work.id, fresh_path)
        fresh = Burl::Database.open(fresh_path)
        begin
          # The fixture fired: the fresh fork carries both attachments.
          fresh.db.scalar("SELECT count(*) FROM sqlar").as(Int64).should eq(2)
          payload = Burl::SyncExchange.down(home, SX_PEER, work.stable_id,
            held_roots: [fork_root], fork: fresh, copy_id: result.copy_id)
          live = payload.live.not_nil!
          history_before = phone.db.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'history'").as(Int64)
          Burl::SyncExchange.apply!(phone, payload)
          # The phone already holds these bytes (as it would from an earlier
          # fork); the switch must reuse them, not ask.
          phone_log = phone.db.query_one("SELECT id FROM notes WHERE title = 'Log'", as: Int64)
          Burl::Attachments.new(phone.db).add(phone_log, "kept.txt", "kept bytes".to_slice, "text/plain")
          asked = [] of String
          kept_hash = Burl::Attachments.content_digest("kept bytes".to_slice)
          replaced = phone.merkle.root_hash
          Burl::SyncExchange.switch!(phone, live) do |hash|
            asked << hash
            name = fresh.db.query_one?("SELECT name FROM sqlar WHERE content_hash = ?", hash, as: String) || raise "no bytes for #{hash}"
            Burl::Attachments.new(fresh.db).sqlar_bytes?(name).not_nil!
          end
          asked.should_not contain(kept_hash)
          asked.size.should eq(1)
          phone.merkle.root_hash.should eq(fresh.merkle.root_hash)
          Burl::Fork::Fresh.of_copy(phone).should eq(Burl::Fork::Fresh.of_copy(fresh))
          # The rows no hash covers: each note's times and view.
          rows = "SELECT stable_id, created_at, updated_at, view FROM notes ORDER BY stable_id"
          phone.db.query_all(rows, as: {String, String, String, String?}).should eq(fresh.db.query_all(rows, as: {String, String, String, String?}))
          # The fixture fired: the fresh fork carries the key and the retirement.
          fresh.db.scalar("SELECT count(*) FROM identity_keys WHERE fingerprint = 'SHA256:home-key'").as(Int64).should eq(1)
          fresh.db.scalar("SELECT retired_at FROM annotations WHERE stable_id = ?", remark.stable_id).should eq("2026-11-28T12:00:00.000Z")
          phone.db.scalar("SELECT count(*) FROM identity_keys WHERE fingerprint = 'SHA256:home-key'").as(Int64).should eq(1)
          phone.db.scalar("SELECT retired_at FROM annotations WHERE stable_id = ?", remark.stable_id).should eq("2026-11-28T12:00:00.000Z")
          phone.merkle.root_hash_named("fork:#{result.copy_id}").should eq(result.root)
          phone.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'fork:%'").as(Int64).should eq(1)
          # The phone's write (the attachment) stays held, by the checkpoint
          # its save named, so the switch kept no second root for it.
          sx_other_roots(phone, replaced).should eq(1)
          phone.db.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'history'").as(Int64).should eq(history_before)
          phone.db.scalar("SELECT copy_id FROM published_copies WHERE is_copy = 1").as(String).should eq(result.copy_id)
          # Home's history from the first sync is still on the phone.
          Burl::SyncExchange.versions(home, work.stable_id).first(3).each do |v|
            phone.merkle.root_hash_named(v.name).should_not be_nil
          end
        ensure
          fresh.close
        end
      end
    end
  end
end

describe "the write conflicts Burl::SyncExchange.switch! takes" do
  it "leaves out a row whose note or line id is not 32 hex characters" do
    sx_home do |home, phone, work, log, fork_root|
      Burl::Notes.new(home.db).append_body(log.id, "home edit")
      home.save
      with_scratch_path do |fresh_path|
        result = Burl::Fork.write!(home, work.id, fresh_path)
        fresh = Burl::Database.open(fresh_path)
        begin
          payload = Burl::SyncExchange.down(home, SX_PEER, work.stable_id,
            held_roots: [fork_root], fork: fresh, copy_id: result.copy_id)
          Burl::SyncExchange.apply!(phone, payload)
          line = Burl::Notes.new(home.db).blocks.of(log.id).first.stable_id
          odd = "Q" * 32
          rows = [{log.stable_id, line, "kept"}, {odd, line, "odd note"}, {log.stable_id, odd, "odd line"}].map do |(note, block, text)|
            Burl::SyncExchange::ConflictRow.new(note, block, nil, text, "submitted", "2026-12-24T00:00:00.000Z")
          end
          live = payload.live.not_nil!.copy_with(write_conflicts: rows)
          Burl::SyncExchange.switch!(phone, live) { |hash| raise "no bytes asked for, got #{hash}" }
          phone.db.query_all("SELECT theirs_text FROM write_conflicts", as: String).should eq(["kept"])
        ensure
          fresh.close
        end
      end
    end
  end
end

# Home edits, writes a fresh fork, and the phone switches onto it, as
# `PhoneEngine#sync` does. Returns the tree the phone held before.
private def sx_switch_onto_fresh!(home : Burl::Database, phone : Burl::Database, work : Burl::Note,
                                  log : Burl::Note, fork_root : String) : String
  Burl::Notes.new(home.db).append_body(log.id, "home edit")
  home.save
  replaced = phone.merkle.root_hash
  with_scratch_path do |fresh_path|
    result = Burl::Fork.write!(home, work.id, fresh_path)
    fresh = Burl::Database.open(fresh_path)
    begin
      payload = Burl::SyncExchange.down(home, SX_PEER, work.stable_id,
        held_roots: [fork_root], fork: fresh, copy_id: result.copy_id)
      Burl::SyncExchange.apply!(phone, payload)
      Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| raise "no bytes asked for, got #{hash}" }
      phone.merkle.root_hash.should eq(fresh.merkle.root_hash)
    ensure
      fresh.close
    end
  end
  replaced
end

private def sx_revert_roots(phone : Burl::Database) : Array(String)
  phone.db.query_all("SELECT hex(hash) FROM merkle_roots WHERE kind = 'history' AND reason LIKE 'revert to fork:%'",
    as: String).map(&.downcase)
end

# Every root but the live one that names `hash`.
private def sx_other_roots(phone : Burl::Database, hash : String) : Int64
  phone.db.scalar("SELECT count(*) FROM merkle_roots WHERE hash = ? AND name <> ?",
    Burl::Merkle.bin(hash), Burl::Merkle::LIVE_ROOT).as(Int64)
end

# The tree a switch replaces is kept only when nothing else on the phone
# holds it (coordinator, from burl-phonecompact's finding in note 1930: a
# week of hourly syncs kept 168 "revert to fork:" roots, 3.06x home's size).
# Item 5 (a): the phone's own states stay on the phone.
describe "Burl::SyncExchange.switch! and the tree it replaces" do
  # Predicted: a phone that wrote nothing holds exactly its fork, which the
  # old fork pin holds; the switch keeps no root for it.
  it "keeps no root for an untouched copy, which was home's fork" do
    sx_home do |home, phone, work, log, fork_root|
      # The fixture fired: the phone's tree is its fork pin's.
      sx_other_roots(phone, phone.merkle.root_hash).should eq(1)
      phone.merkle.root_hash.should eq(fork_root)
      sx_switch_onto_fresh!(home, phone, work, log, fork_root)
      sx_revert_roots(phone).should be_empty
    end
  end

  # Predicted: a phone that wrote and saved holds its state under a
  # checkpoint; the switch keeps that checkpoint and adds no second root.
  it "keeps no second root for a phone state a checkpoint holds" do
    sx_home do |home, phone, work, log, fork_root|
      plans = phone.db.query_one("SELECT id FROM notes WHERE title = 'Plans'", as: Int64)
      Burl::Notes.new(phone.db).set_body(plans, "p1\nwritten on the phone")
      phone.save
      edited = phone.merkle.root_hash
      # The fixture fired: a checkpoint holds the phone's edit.
      edited.should_not eq(fork_root)
      phone.db.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'checkpoint' AND hash = ?", Burl::Merkle.bin(edited)).as(Int64).should eq(1)
      sx_switch_onto_fresh!(home, phone, work, log, fork_root).should eq(edited)
      sx_revert_roots(phone).should be_empty
      sx_other_roots(phone, edited).should eq(1)
    end
  end

  # Predicted: a phone state no other root holds is kept as the history
  # root a revert retains, so the switch never loses an edit.
  it "keeps the replaced tree when nothing else on the phone holds it" do
    sx_home do |home, phone, work, log, fork_root|
      plans = phone.db.query_one("SELECT id FROM notes WHERE title = 'Plans'", as: Int64)
      Burl::Notes.new(phone.db).set_body(plans, "p1\nwritten on the phone")
      edited = phone.merkle.update_root!
      # Every save checkpoints its tree (`Merkle#checkpoint!`), so a state
      # goes unheld only once its checkpoint is thinned; drop it here.
      phone.db.exec "DELETE FROM merkle_roots WHERE kind = 'checkpoint' AND hash = ?", Burl::Merkle.bin(edited)
      # The fixture fired: only the live root names the edit.
      edited.should_not eq(fork_root)
      sx_other_roots(phone, edited).should eq(0)
      sx_switch_onto_fresh!(home, phone, work, log, fork_root).should eq(edited)
      sx_revert_roots(phone).should eq([edited])
    end
  end
end
