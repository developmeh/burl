require "./spec_helper"

# Portable per-file settings (ADR-0040, ticket #49, slice 1).
#
# What this suite holds still is the part that is a *decision* rather
# than a table -- ADR-0040 §1 through §8 -- and every example names the
# section it holds. The drain (§6) and revert (§7) examples are
# `pending` rather than written: the first waits on `Import.read_source`
# (#388) landing so theirs' pins can be read beside theirs' notes, the
# second on `Checkout.revert!`'s transaction being settled (#479, #480).
# They are here now, and not on the ticket, for #205's reason: a list of
# intended assertions that lives outside the suite is the list that
# never gets written, and each `pending` prints in every run.

private def settings_for(db : Burl::Database, device : String = "dev-spec") : Burl::FileSettings
  Burl::FileSettings.new(db.db, db.merkle, device)
end

private def root_body(db : Burl::Database) : String
  db.merkle.object(db.merkle.root_hash).not_nil!
end

# A `burl-tree-v1` root over the file's current top-level notes, planted
# as the live root the way every file written before v18 carries one:
# the notes under it are already `burl-note-v3`, so the note-tag guard
# reads it as current and only the root's own bytes say otherwise.
private def plant_v1_root!(db : Burl::Database) : String
  children = db.merkle.root_children(db.merkle.root_hash)
  text = String.build do |io|
    io << "12:burl-tree-v1,"
    count = children.size.to_s
    io << count.bytesize << ':' << count << ','
    children.each { |child| io << child.bytesize << ':' << child << ',' }
  end
  hash = Burl::Merkle.digest(text)
  db.db.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (:hash, 'root', :size, :body)",
    hash, text.bytesize, text)
  children.each_with_index do |child, seq|
    db.db.exec("INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (:p, :s, :c)",
      hash, seq.to_i64, child)
  end
  db.db.exec("UPDATE merkle_roots SET hash = :hash WHERE name = 'live'", hash)
  hash
end

describe Burl::FileSettings do
  # §4 -- the chain, and the opt-in that keeps today's behaviour for
  # every key nobody pinned.
  describe "the chain" do
    it "answers nil for a key nobody pinned, so the caller falls back one step" do
      with_test_db do |db|
        settings = settings_for(db)
        settings.get("font_size").should be_nil
        settings.size.should eq(0)
      end
    end

    it "pins a key for this file, and says whether the row changed" do
      with_test_db do |db|
        settings = settings_for(db)
        settings.set!("font_size", "14").should be_true
        settings.get("font_size").should eq("14")
        # The same value again is not a change: `App` turns the answer
        # into "the file is dirty", and a `true` here would be a
        # whole-file save per repeated click (`Dictionary#learn`'s rule).
        settings.set!("font_size", "14").should be_false
        settings.set!("font_size", "16").should be_true
        settings.get("font_size").should eq("16")
        settings.size.should eq(1)
      end
    end

    it "unpins with a DELETE, and the key falls back to the per-user value" do
      with_test_db do |db|
        settings = settings_for(db)
        settings.set!("wrap_at", "80")
        settings.unset!("wrap_at").should be_true
        settings.get("wrap_at").should be_nil
        settings.unset!("wrap_at").should be_false
      end
    end

    it "refuses a key outside PORTABLE_KEYS, so an observed value cannot be pinned" do
      with_test_db do |db|
        settings = settings_for(db)
        expect_raises(ArgumentError, /not a portable setting/) do
          settings.set!("recent_paths", "[]")
        end
        expect_raises(ArgumentError) { settings.set!("context_pane_width", "300") }
        # `theme` by shipped id only: `custom` names colours that stay in
        # settings.json and would pin nothing on the next machine.
        expect_raises(ArgumentError, /custom theme/) { settings.set!("theme", "custom") }
        settings.size.should eq(0)
        settings.set!("theme", "solarized-light").should be_true
        settings.size.should eq(1)
        Burl::FileSettings.portable?("font_size").should be_true
        Burl::FileSettings.portable?("idle_fps").should be_false
      end
    end

    it "preserves a key it does not know through a read and a rewrite" do
      with_test_db do |db|
        # A newer burl pinned something this build has no reader for.
        db.db.exec("INSERT INTO file_settings (key, value, device) VALUES ('ligatures', 'on', 'dev-future')")
        settings = settings_for(db)
        settings.get("ligatures").should be_nil
        settings.all.map(&.key).should eq(["ligatures"])
        settings.set!("font_size", "14")
        settings.pairs.should eq([{"font_size", "14"}, {"ligatures", "on"}])
        # And a person may unpin it, known or not.
        settings.unset!("ligatures").should be_true
      end
    end
  end

  # §3 -- what is hashed and what is evidence.
  describe "the hash" do
    it "moves the live root when a pin is written, and not when the same value is written again" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "A note", body: "so the root has a child")
        before = db.merkle.root_hash
        settings = settings_for(db)
        settings.set!("font_size", "14")
        after = db.merkle.root_hash
        after.should_not eq(before)
        db.merkle.consistent?.should be_true

        settings.set!("font_size", "14")
        db.merkle.root_hash.should eq(after)

        settings.unset!("font_size")
        db.merkle.root_hash.should eq(before)
        db.merkle.consistent?.should be_true
      end
    end

    it "hashes key and value only: two files whose pins agree have equal settings objects whatever their updated_at and device" do
      with_test_db do |one|
        with_test_db do |two|
          settings_for(one, "dev-a").set!("font_size", "14")
          settings_for(one, "dev-a").set!("wrap_at", "80")
          # The other file, another device, the other order, later.
          settings_for(two, "dev-b").set!("wrap_at", "80")
          settings_for(two, "dev-b").set!("font_size", "14")
          a = one.merkle.root_settings(one.merkle.root_hash).not_nil!
          b = two.merkle.root_settings(two.merkle.root_hash).not_nil!
          a.hash.should eq(b.hash)
          a.pairs.should eq([{"font_size", "14"}, {"wrap_at", "80"}])
          # And the evidence differs, as it should.
          settings_for(one).all.map(&.device).uniq.should eq(["dev-a"])
          settings_for(two).all.map(&.device).uniq.should eq(["dev-b"])
        end
      end
    end

    it "stamps updated_at and this device on every write, as the evidence LWW will read" do
      with_test_db do |db|
        settings_for(db, "dev-first").set!("tab_size", "2")
        first = settings_for(db).all.first
        first.device.should eq("dev-first")
        first.updated_at.should match(/\A\d{4}-\d\d-\d\dT/)
        sleep 0.01.seconds
        settings_for(db, "dev-second").set!("tab_size", "4")
        second = settings_for(db).all.first
        second.device.should eq("dev-second")
        (second.updated_at > first.updated_at).should be_true
      end
    end
  end

  # §5 -- a field of the root, not a child.
  describe "the root" do
    it "a file with no pins carries an empty settings field and no settings object" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "A note")
        root_body(db).should start_with("12:burl-tree-v2,-")
        db.merkle.root_settings(db.merkle.root_hash).should be_nil
        db.merkle.root_object(db.merkle.root_hash).settings.should be_nil
        db.db.scalar("SELECT COUNT(*) FROM objects WHERE kind = 'settings'").should eq(0)
      end
    end

    it "root_children still returns note hashes only when a settings object is present" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "One")
        notes.create(nil, "Two")
        settings_for(db).set!("font_size", "14")
        root = db.merkle.root_hash
        root_body(db).should start_with("12:burl-tree-v2,+")
        children = db.merkle.root_children(root)
        children.size.should eq(2)
        children.each { |child| db.merkle.object_kind(child).should eq("note") }
        settings = db.merkle.root_settings(root).not_nil!
        db.merkle.object_kind(settings.hash).should eq("settings")
        settings.pairs.should eq([{"font_size", "14"}])
      end
    end

    it "the settings object is reachable from the live root through object_edges, so gc! keeps it" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "A note")
        settings_for(db).set!("font_size", "14")
        settings_hash = db.merkle.root_settings(db.merkle.root_hash).not_nil!.hash
        db.merkle.gc!
        db.merkle.object_kind(settings_hash).should eq("settings")
        # Unpin, and the old root's settings object is garbage once
        # nothing names that root -- the same lifetime a note object has.
        db.db.exec "DELETE FROM merkle_roots WHERE kind <> 'live'"
        settings_for(db).unset!("font_size")
        db.db.exec "DELETE FROM merkle_roots WHERE kind <> 'live'"
        db.merkle.gc!
        db.merkle.object_kind(settings_hash).should be_nil
      end
    end

    it "Merkle#consistent? is false when file_settings changes behind Merkle's back" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "A note")
        db.merkle.consistent?.should be_true
        db.db.exec("INSERT INTO file_settings (key, value, device) VALUES ('font_size', '14', 'dev-raw')")
        db.merkle.consistent?.should be_false
        db.merkle.update_root!
        db.merkle.consistent?.should be_true
      end
    end

    it "reads a burl-tree-v1 root as a forest with no pins, so an older pin or checkpoint is still a base" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Kept")
        current = db.merkle.root_hash
        v1 = plant_v1_root!(db)
        db.merkle.root_children(v1).should eq(db.merkle.root_children(current))
        db.merkle.root_settings(v1).should be_nil
        db.merkle.root_object(v1).settings.should be_nil
        # Stale, not unreadable: a v1 root the parser reads is reported
        # -- the measurement is of what is written -- under the number
        # that means "rehash pending", not the one that means defect.
        rows = db.merkle.tag_mismatches
        rows.map(&.hash).should eq([v1])
        rows.first.status.should eq(Burl::Merkle::TagMismatch::Status::Stale)
        rows.count(&.unreadable?).should eq(0)
        Burl::Merkle.accepted_tags("root").should eq(["burl-tree-v2", "burl-tree-v1"])
        # Current first, then every superseded tag a reader still
        # accepts -- v4 (#60) added itself to the front and pushed v3
        # into the list rather than replacing v2.
        Burl::Merkle.accepted_tags("note")
          .should eq(["burl-note-v4", "burl-note-v3", "burl-note-v2"])
        Burl::Merkle.accepted_tags("nonsense").should be_empty
      end
    end
  end

  # §6 -- the drain, per key. Written once `Import.read_source` (#388)
  # has landed and theirs' pins can be read beside theirs' notes.
  pending "a drain carries a pin theirs added and mine never touched"
  pending "a drain keeps a pin mine changed and theirs never touched"
  pending "a drain unpins a key theirs unpinned, with no tombstone row anywhere"
  pending "both sides pinning the same key to the same value is not a conflict and consults no timestamp"
  pending "both sides pinning the same key to different values takes the later updated_at, and the greater device on a tie"
  pending "a settings-only difference between two copies is not nothing_to_do"
  pending "a drain queues no merge_conflicts row for a settings difference"
  pending "Import.report counts the pins a drain would carry, and report and apply! agree"

  # §7 -- revert.
  describe "revert" do
    it "restores the target root's pins, so the rebuilt root is the target and consistent? holds" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "A note", body: "text")
        settings_for(db, "dev-then").set!("font_size", "14")
        settings_for(db, "dev-then").set!("wrap_at", "80")
        checkpoint = db.merkle.retain!("before the pins moved")
        target = db.merkle.root_hash

        settings_for(db, "dev-now").set!("font_size", "18")
        settings_for(db, "dev-now").unset!("wrap_at")
        db.merkle.root_hash.should_not eq(target)

        # Without `Checkout.restore_settings` this refuses: the rebuilt
        # root would carry font_size=18 and no wrap_at, not the target's.
        Burl::Checkout.revert!(db, checkpoint, device: "dev-now")
        db.merkle.stored_root_hash.should eq(target)
        settings = settings_for(db)
        settings.get("font_size").should eq("14")
        settings.get("wrap_at").should eq("80")
        settings.all.map(&.device).uniq.should eq(["dev-now"])
        db.merkle.consistent?.should be_true
      end
    end

    # #479 landed `Merkle#restated`: a target recorded under an older tag
    # is compared by what it means, not by its bytes. A `burl-tree-v1`
    # root is the first case that check meets in every existing file's
    # retained history, since `to_v18` is the first serialisation bump
    # after the equality was written.
    it "reverts to a burl-tree-v1 root: the rebuilt v2 root is the restated target" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Kept", body: "under the old root")
        v1 = plant_v1_root!(db)
        old = db.merkle.retain!("recorded before v18", v1)
        # Diverge: a new note and a pin, both to be undone.
        notes.create(nil, "Later")
        settings_for(db).set!("font_size", "14")
        db.merkle.root_hash.should_not eq(v1)

        Burl::Checkout.revert!(db, old, device: "dev-revert")
        notes.all.map(&.title).should eq(["Kept"])
        settings_for(db).size.should eq(0)
        live = db.merkle.stored_root_hash.not_nil!
        live.should_not eq(v1)
        db.merkle.object(live).not_nil!.should start_with("12:burl-tree-v2,-")
        db.merkle.restated(v1).should eq(live)
        db.merkle.consistent?.should be_true
      end
    end

    it "restated keeps a v2 root's settings field, so a stale target with pins still compares equal" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "A note")
        settings_for(db).set!("font_size", "14")
        root = db.merkle.root_hash
        # Current objects restate to themselves -- pins included. Without
        # the settings field in `#restated`'s root arm this would be a
        # different forest, one with no pins.
        db.merkle.restated(root).should eq(root)
        settings_hash = db.merkle.root_settings(root).not_nil!.hash
        db.merkle.restated(settings_hash).should eq(settings_hash)
      end
    end
  end

  # §8 -- the migration, and the claim it corrects. The `objects.kind`
  # widening on a file arriving from below v18 is held by
  # `migrate_spec.cr`'s fresh-versus-migrated `sqlite_schema`
  # comparison, which is the spec that would catch a CHECK spelled
  # differently by `#widen_object_kinds` than by `schema.sql`.
  describe "to_v18" do
    it "a file whose live root is burl-tree-v1 is rebuilt on open even though its first note carries the current note tag" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Already v3", body: "the note guard is satisfied")
        plant_v1_root!(db)
        root_body(db).should start_with("12:burl-tree-v1,")
        # Nothing else is stale: no table missing, the notes current.
        # Only the root's own bytes say this file needs work.
        Burl::Migrate.run(db.db).should be_true
        root_body(db).should start_with("12:burl-tree-v2,")
        db.merkle.consistent?.should be_true
        # And now current, so the open is idempotent.
        Burl::Migrate.run(db.db).should be_false
      end
    end

    it "creates file_settings on a file that lacks it, and folds existing pins into the rebuilt root" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "A note")
        db.db.exec "DROP TABLE file_settings"
        db.db.exec "PRAGMA user_version = 17"
        plant_v1_root!(db)
        Burl::Migrate.run(db.db).should be_true
        # The ladder ran to the head, whatever the head is: a literal here
        # is only right while 18 is the newest step, and the next bump fails
        # this example about a feature it did not touch. What proves `to_v18`
        # itself is the table and the folded pins asserted below.
        db.db.scalar("PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION.to_i64)
        settings = settings_for(db)
        settings.size.should eq(0)
        settings.set!("font_size", "14").should be_true
        db.merkle.root_settings(db.merkle.root_hash).not_nil!.pairs.should eq([{"font_size", "14"}])
        db.merkle.consistent?.should be_true
      end
    end
  end
end
