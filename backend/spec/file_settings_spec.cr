require "./spec_helper"

# Portable per-file settings (ADR-0040, ticket #49, slice 1).
#
# What this suite holds still is the part that is a *decision* rather
# than a table -- ADR-0040 §1 through §8 -- and every example names the
# section it holds. The drain's (§6) were pending until plan 1501 slice
# 3b built the merge, and were written for #205's reason: a list of
# intended assertions that lives outside the suite is the list that
# never gets written, and each `pending` prints in every run.

private def settings_for(db : Burl::Database, device : String = "dev-spec") : Burl::FileSettings
  Burl::FileSettings.new(db.db, db.merkle, device)
end

private def root_body(db : Burl::Database) : String
  db.merkle.object(db.merkle.root_hash).not_nil!
end

# Pin `key` on `db` as `device` did, at `at` when given. `updated_at` is
# outside the hash (§3), so setting it after the write moves nothing.
private def fs_pin(db : Burl::Database, key : String, value : String, device : String,
                   at : String? = nil) : Nil
  settings_for(db, device).set!(key, value)
  db.db.exec("UPDATE file_settings SET updated_at = ? WHERE key = ?", at, key) if at
end

private def fs_row(db : Burl::Database, key : String) : {String, String}?
  db.db.query_one?("SELECT value, device FROM file_settings WHERE key = ?", key, as: {String, String})
end

# §6 between two real copies: home with one note and `seed`'s pins,
# saved and copied out (the base), then `copy_side` and `home_side` each
# write their own, and the block drains or reports.
private def fs_pair(seed : Proc(Burl::Database, Nil), home_side : Proc(Burl::Database, Nil),
                    copy_side : Proc(Burl::Database, Nil), &)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "A note", body: "text")
    seed.call(home)
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_side.call(copy)
      ensure
        copy.save
        copy.close
      end
      home_side.call(home)
      yield home, copy_path
    end
  end
end

private FS_NONE = ->(_db : Burl::Database) { nil }

# ADR-0057 key rows, written raw (`FileSettings` refuses `key:` rows until
# the theme layer admits them), as `device`, at `at` when given, then the
# root republished as a real write would.
private def fs_keys(db : Burl::Database, rows : Hash(String, String), device : String, at : String? = nil) : Nil
  rows.each do |key, value|
    db.db.exec "INSERT INTO file_settings (key, value, device) VALUES (?, ?, ?) " \
               "ON CONFLICT(key) DO UPDATE SET value = excluded.value, device = excluded.device", key, value, device
    db.db.exec("UPDATE file_settings SET updated_at = ? WHERE key = ?", at, key) if at
  end
  db.merkle.update_root!
end

# Every key row `db` holds, key to value.
private def fs_keys_of(db : Burl::Database) : Hash(String, String)
  db.db.query_all("SELECT key, value FROM file_settings WHERE key LIKE 'key:%' ORDER BY key", as: {String, String}).to_h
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
  # A `burl-tree-v1` body is self-contained, so its hash is still the
  # digest of its own bytes (#542) -- the preimage and the body are the
  # same thing for an object written before edges were the only copy.
  # The edges are written anyway, because the guard this fixture is for
  # reads the live root's TAG and the collector reads its edges, and a
  # planted root with no edges would be a different defect.
  hash = Burl::Merkle.digest(text)
  db.db.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (:hash, 'root', :size, :body)",
    hash_bin(hash), text.bytesize, text)
  children.each_with_index do |child, seq|
    db.db.exec("INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (:p, :s, :c)",
      hash_bin(hash), seq.to_i64, hash_bin(child))
  end
  db.db.exec("UPDATE merkle_roots SET hash = :hash WHERE name = 'live'", hash_bin(hash))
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
        root_body(db).should start_with("12:burl-tree-v3,-")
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
        root_body(db).should start_with("12:burl-tree-v3,+")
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

    # **"reads a burl-tree-v1 root as a forest with no pins" lived here,
    # and #542 removed its subject.** `.parse_root_object` reads exactly
    # one tag now: migration 21 clears the object store and rebuilds the
    # live tree, so a migrated file holds no `burl-tree-v1` or
    # `burl-tree-v2` root to read forward, and keeping an arm for bytes
    # that cannot be there would be #542 rule 4 with an exception in it.
    #
    # It also asserted `accepted_tags` listing the superseded tags.
    # `accepted_tags` still exists and still answers one tag per kind --
    # `merkle_spec`'s "refuses every superseded note tag, v6 included"
    # and "refuses every superseded tree tag" are the direct form of
    # what this was checking sideways.
  end

  # §6 -- the drain, per key, between two real copies (plan 1501 slice
  # 3b). Each prediction was written before the first run.
  # Plan 285 SETTINGSCOUNT: how the import preview names a change.
  it "names each change for the import preview, a key it has no label for by its raw name" do
    {
      {"font_size", "23"}                => "font size 23",
      {"wrap_at", nil}                   => "wrap width unpinned",
      {"tab_size", "4"}                  => "tab size 4",
      {"theme", "dark"}                  => "theme dark",
      {"guidance_enable", "false"}       => "guidance off",
      {"changes_enable", "true"}         => "what changed on",
      {"key:tree:ctrl+l", "next-action"} => "key:tree:ctrl+l next-action",
    }.each do |(key, value), want|
      Burl::FileSettings.phrase(key, value).should eq(want)
    end
    # Every portable key a person sets has a label; the copy-local ones,
    # which never reach the preview (ADR-0040 §6), need none.
    (Burl::FileSettings::PORTABLE_KEYS - Burl::FileSettings::COPY_LOCAL_KEYS - Burl::FileSettings::PHRASE_LABELS.keys).should be_empty
  end

  describe "the drain" do
    it "a drain carries a pin theirs added and mine never touched" do
      # Predicted: home gains font_size 23 with theirs' device, and the
      # merged root is consistent.
      fs_pair(FS_NONE, FS_NONE, ->(c : Burl::Database) { fs_pin(c, "font_size", "23", "dev-copy") }) do |home, path|
        home.import_from!(path)
        fs_row(home, "font_size").should eq({"23", "dev-copy"})
        home.merkle.consistent?.should be_true
      end
    end

    it "a drain keeps a pin mine changed and theirs never touched" do
      # Predicted: home keeps its 16 though theirs still holds the base's 14.
      fs_pair(->(h : Burl::Database) { fs_pin(h, "font_size", "14", "dev-base") },
        ->(h : Burl::Database) { fs_pin(h, "font_size", "16", "dev-home") },
        ->(c : Burl::Database) { Burl::Notes.new(c.db).create(nil, "Copy note", body: "x"); nil }) do |home, path|
        home.import_from!(path)
        fs_row(home, "font_size").should eq({"16", "dev-home"})
      end
    end

    it "a drain unpins a key theirs unpinned, with no tombstone row anywhere" do
      # Predicted: no font_size row at home after, and no row of any kind
      # standing for the deletion: the table holds only wrap_at.
      fs_pair(->(h : Burl::Database) { fs_pin(h, "font_size", "14", "dev-base"); fs_pin(h, "wrap_at", "80", "dev-base") },
        FS_NONE, ->(c : Burl::Database) { settings_for(c).unset!("font_size"); nil }) do |home, path|
        home.import_from!(path)
        home.db.query_all("SELECT key FROM file_settings ORDER BY key", as: String).should eq(["wrap_at"])
        home.merkle.consistent?.should be_true
      end
    end

    it "both sides pinning the same key to the same value is not a conflict and consults no timestamp" do
      # Predicted: home's row stands, evidence and all, although theirs'
      # is later: equal values never reach the timestamp.
      fs_pair(FS_NONE,
        ->(h : Burl::Database) { fs_pin(h, "font_size", "18", "dev-home", "2026-01-01T00:00:00.000Z") },
        ->(c : Burl::Database) { fs_pin(c, "font_size", "18", "dev-copy", "2026-06-01T00:00:00.000Z") }) do |home, path|
        result = home.import_from!(path)
        fs_row(home, "font_size").should eq({"18", "dev-home"})
        result.settings_carried.should eq(0)
        result.conflict_count.should eq(0)
      end
    end

    it "both sides pinning the same key to different values takes the later updated_at, and the greater device on a tie" do
      # Predicted: wrap_at goes to theirs' later 100; font_size, written
      # at one instant on both, goes to "dev-z", the greater device:
      # theirs here, so the tie-break, not the default, decides it.
      at = "2026-03-01T00:00:00.000Z"
      fs_pair(FS_NONE,
        ->(h : Burl::Database) {
          fs_pin(h, "wrap_at", "72", "dev-home", "2026-01-01T00:00:00.000Z")
          fs_pin(h, "font_size", "20", "dev-a", at)
        },
        ->(c : Burl::Database) {
          fs_pin(c, "wrap_at", "100", "dev-copy", "2026-02-01T00:00:00.000Z")
          fs_pin(c, "font_size", "12", "dev-z", at)
        }) do |home, path|
        home.import_from!(path)
        fs_row(home, "wrap_at").should eq({"100", "dev-copy"})
        fs_row(home, "font_size").should eq({"12", "dev-z"})
      end
    end

    it "a settings-only difference between two copies is not nothing_to_do" do
      # Predicted: the copy changed only a pin; the drain applies it and
      # says so, rather than answering "already consumed".
      fs_pair(FS_NONE, FS_NONE, ->(c : Burl::Database) { fs_pin(c, "theme", "dark", "dev-copy") }) do |home, path|
        result = home.import_from!(path)
        result.nothing_to_do.should be_false
        result.settings_carried.should eq(1)
        fs_row(home, "theme").should eq({"dark", "dev-copy"})
      end
    end

    it "a drain queues no merge_conflicts row for a settings difference" do
      # Predicted: two different values for one key, and nothing queued.
      fs_pair(FS_NONE, ->(h : Burl::Database) { fs_pin(h, "tab_size", "2", "dev-home") },
        ->(c : Burl::Database) { fs_pin(c, "tab_size", "8", "dev-copy") }) do |home, path|
        home.import_from!(path)
        home.db.scalar("SELECT count(*) FROM merge_conflicts").should eq(0)
        Burl::Conflicts.pending(home).should be_empty
      end
    end

    it "Import.report counts the pins a drain would carry, and report and apply! agree" do
      # Predicted: 2 -- theirs' new font_size and theirs' unpin of
      # wrap_at; home's own theme is not a carry. The report writes
      # nothing, so home still holds wrap_at until the drain.
      fs_pair(->(h : Burl::Database) { fs_pin(h, "wrap_at", "80", "dev-base") },
        ->(h : Burl::Database) { fs_pin(h, "theme", "dark", "dev-home") },
        ->(c : Burl::Database) { fs_pin(c, "font_size", "23", "dev-copy"); settings_for(c).unset!("wrap_at"); nil }) do |home, path|
        report = home.import_report(path)
        report.settings_count.should eq(2)
        # Plan 285 SETTINGSCOUNT: named, with the value, nil for the unpin;
        # the line names them all for the CLI, or counts past `shown`.
        report.settings.should eq([{"font_size", "23"}, {"wrap_at", nil}])
        report.settings_line.should eq("2 file settings: font size 23, wrap width unpinned")
        report.settings_line(1).should eq("2 file settings: font size 23, and 1 more")
        report.settings_line(0).should eq("2 file settings")
        report.empty?.should be_false
        fs_row(home, "wrap_at").should_not be_nil
        home.import_from!(path).settings_carried.should eq(report.settings_count)
        home.db.query_all("SELECT key FROM file_settings ORDER BY key", as: String).should eq(["font_size", "theme"])
      end
    end

    it "carries a key this build does not read, as a newer burl's notebook key row would arrive" do
      # Predicted: ADR-0057's `key:tree:ctrl+l` row, which no build reads
      # yet, arrives as written; §3 says an unknown key is preserved
      # through every drain, and the merge treats it as any other.
      fs_pair(FS_NONE, FS_NONE, ->(c : Burl::Database) {
        c.db.exec "INSERT INTO file_settings (key, value, device) VALUES ('key:tree:ctrl+l', 'next-action', 'dev-copy')"
        c.merkle.update_root!
        nil
      }) do |home, path|
        home.import_from!(path)
        fs_row(home, "key:tree:ctrl+l").should eq({"next-action", "dev-copy"})
        home.merkle.consistent?.should be_true
      end
    end

    it "keeps a pin one side changed and the other deleted, as a note's edit outlives its deletion" do
      # Predicted: theirs deleted font_size and home changed it, so
      # home's 16 stays; a deletion has no updated_at to compare.
      fs_pair(->(h : Burl::Database) { fs_pin(h, "font_size", "14", "dev-base") },
        ->(h : Burl::Database) { fs_pin(h, "font_size", "16", "dev-home") },
        ->(c : Burl::Database) { settings_for(c).unset!("font_size"); nil }) do |home, path|
        home.import_from!(path)
        fs_row(home, "font_size").should eq({"16", "dev-home"})
      end
    end

    it "classifies every key Fork.write! sets as copy-local, so the next one cannot drain home by accident" do
      # Predicted: a fork of a note with guidance from home sets exactly
      # fork_of, guidance_from_home and home_ids, all COPY_LOCAL_KEYS.
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        rules = notes.create(nil, "Rules", body: "rules")
        guidance = Burl::Guidance.new(home.db)
        guidance.set(rules.id, ["never push"])
        guidance.accept!(rules.id)
        plan = notes.create(rules.id, "Plan", body: "plan")
        home.save
        with_scratch_path do |path|
          Burl::Fork.write!(home, plan.id, path)
          fork = Burl::Database.open(path)
          begin
            set = fork.db.query_all("SELECT key FROM file_settings ORDER BY key", as: String)
            set.should eq(["fork_of", "guidance_from_home", "home_ids"])
            (set - Burl::FileSettings::COPY_LOCAL_KEYS).should be_empty
          ensure
            fork.close
          end
        end
      end
      # And by source, for a key set on a path this fixture does not take:
      # `decor_base` is set only for a home with decoration (plan 1857
      # FORKDECOR, `fork_decoration_spec.cr`), in `fork_carry.cr`, which
      # holds `Fork`'s copy steps that outgrew `fork.cr`. `guidance_enable`
      # is set only for a home with guidance turned off, in
      # `fork_guidance.cr`, and is home's own pin rather than one about the
      # fork, so it is not in the list: a drain keeps home's by what home
      # recorded of the fork, and a Save As copy still carries it
      # (`fork_guidance_spec.cr`).
      source = %w[fork.cr fork_carry.cr fork_guidance.cr].join { |name| File.read(File.join(__DIR__, "..", "src", "burl", name)) }
      named = source.scan(/\.set!\("([a-z_:]+)"/).map(&.[1]).uniq.sort
      named.should eq(["decor_base", "fork_of", "guidance_enable", "guidance_from_home", "home_ids"])
      (named - Burl::FileSettings::COPY_LOCAL_KEYS).should eq(["guidance_enable"])
    end
  end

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
    # **"reverts to a burl-tree-v1 root" lived here, and it is the same
    # disposition as the example above plus `Merkle#restated`'s.** A
    # revert to a root in a superseded tag is a revert to a root that
    # cannot be in a migrated file; `#restated`'s header carries the
    # ledger, and the example below -- current objects restating to
    # themselves, pins included -- is what still holds the settings arm
    # of `#restated` up.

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
        root_body(db).should start_with("12:burl-tree-v3,")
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

  # ADR-0057 §3 and its 2026-11-18 amendment: after the per-key merge,
  # `FileSettings.after_merge` fixes every action the merge left with no
  # notebook key, given the build's own key table (key bindings plan,
  # slice 4). Built in the tree mode, whose own chords are the build's:
  # `tasks` is accel+t, `find` accel+g, `icon` accel+i. The notebook's
  # chords accel+k and accel+u are no action's own. Key rows are written
  # raw, as a newer burl or a copy would hand them over: `FileSettings`
  # still refuses to write them itself (§1).
  describe "fixing a stranded action (ADR-0057 §3, amended)" do
    # Copy A (theirs) moves `tasks` from accel+k to accel+u; home (mine)
    # gives accel+u to `icon`, later. The per-key merge leaves accel+k
    # empty and accel+u on `icon`: `tasks` is stranded.
    strand_base = ->(extra : Hash(String, String)) {
      ->(h : Burl::Database) { fs_keys(h, {"key:tree:accel+k" => "tasks"}.merge(extra), "dev-base"); nil }
    }
    strand_copy = ->(c : Burl::Database) {
      fs_keys(c, {"key:tree:accel+k" => "", "key:tree:accel+u" => "tasks"}, "dev-copy", "2026-11-20T10:00:00.000Z"); nil
    }
    strand_home = ->(extra : Hash(String, String)) {
      ->(h : Burl::Database) { fs_keys(h, {"key:tree:accel+u" => "icon"}.merge(extra), "dev-home", "2026-11-20T11:00:00.000Z"); nil }
    }

    it "gives a stranded action its own key back by deleting the notebook's empty row on it" do
      # Predicted: the base had unbound accel+t (tasks' own key), and no
      # copy changed that row, so step 2 deletes it and tasks has accel+t.
      fs_pair(strand_base.call({"key:tree:accel+t" => ""}), strand_home.call({} of String => String), strand_copy) do |home, path|
        home.import_from!(path)
        fs_keys_of(home).should eq({"key:tree:accel+k" => "", "key:tree:accel+u" => "icon"})
      end
    end

    it "keeps a row on a stranded action's own key that either copy added or changed since the base, in steps 2 and 3 alike: copy B gives X's own key to Y on purpose while copy A strands X, and after A drains B, Y keeps the chord and X ends with no key, listed as unbound" do
      # Step 2's case (step 3's is the next example): home gives accel+t (tasks' own) to find, whose own
      # accel+g is free, so find has another key and step 2 would delete it.
      fs_pair(strand_base.call({} of String => String), strand_home.call({"key:tree:accel+t" => "find"}), strand_copy) do |home, path|
        home.import_from!(path)
        keys = fs_keys_of(home)
        keys["key:tree:accel+t"]?.should eq("find")
        keys.values.should_not contain("tasks") # tasks has no key at all
      end
    end

    # The same AC, step 3's case: find's own accel+g is unbound in the
    # base, so find has no other key and step 3 would delete the row and
    # repair find. Its own example, so the exception is witnessed in each
    # step separately.
    it "keeps a row on a stranded action's own key that a copy changed since the base when step 3 would take it, and X ends with no key" do
      fs_pair(strand_base.call({"key:tree:accel+g" => ""}), strand_home.call({"key:tree:accel+t" => "find"}), strand_copy) do |home, path|
        home.import_from!(path)
        keys = fs_keys_of(home)
        keys["key:tree:accel+t"]?.should eq("find")
        keys["key:tree:accel+g"]?.should eq("")
        keys.values.should_not contain("tasks")
      end
    end

    # Step 3 where nothing protects the row: the base gave tasks' own
    # accel+t to find and unbound find's own accel+g. tasks strands, the
    # default wins on accel+t, and find, left with no key, is repaired the
    # same way: its own accel+g comes back.
    it "lets the default win on a stranded action's own key, and repairs the action that loses it the same way" do
      fs_pair(strand_base.call({"key:tree:accel+t" => "find", "key:tree:accel+g" => ""}), strand_home.call({} of String => String), strand_copy) do |home, path|
        home.import_from!(path)
        fs_keys_of(home).should eq({"key:tree:accel+k" => "", "key:tree:accel+u" => "icon"})
      end
    end

    # burl-support2's M1 on e197985e: a row on a stranded action's own
    # chord that names an action this build does not know (a newer build's
    # "spellcheck-2027") is not a row the key layer reads (reading 1), so
    # the repair leaves it. Deleting it would drain the deletion back to
    # the newer copy that wrote it.
    it "leaves a row on a stranded action's own chord that names an action this build does not know" do
      fs_pair(strand_base.call({"key:tree:accel+t" => "spellcheck-2027"}), strand_home.call({} of String => String), strand_copy) do |home, path|
        home.import_from!(path)
        keys = fs_keys_of(home)
        keys["key:tree:accel+t"]?.should eq("spellcheck-2027")
        keys.values.should_not contain("tasks") # the fixture fired: tasks is stranded
      end
    end

    it "fixes the same three versions the same way in the drain and in Import.report's preview" do
      fs_pair(strand_base.call({"key:tree:accel+t" => ""}), strand_home.call({} of String => String), strand_copy) do |home, path|
        report = home.import_report(path)
        # The repair's deletion of accel+t is a carry too: home held it.
        report.settings.should eq([{"key:tree:accel+k", ""}, {"key:tree:accel+t", nil}])
        result = home.import_from!(path)
        result.settings_carried.should eq(report.settings_count)
        fs_keys_of(home).should eq({"key:tree:accel+k" => "", "key:tree:accel+u" => "icon"})
      end
    end

    it "only deletes rows, and recomputes Merged#carried from the rows it leaves" do
      pin = ->(key : String, value : String, device : String) { Burl::FileSettings::Pin.new(key, value, "2026-11-20T10:00:00.000Z", device) }
      base = {"key:tree:accel+k" => "tasks", "key:tree:accel+t" => "", "font_size" => "14"}
      mine = {"key:tree:accel+k" => pin.call("key:tree:accel+k", "tasks", "dev-home"),
              "key:tree:accel+t" => pin.call("key:tree:accel+t", "", "dev-home"),
              "key:tree:accel+u" => Burl::FileSettings::Pin.new("key:tree:accel+u", "icon", "2026-11-20T11:00:00.000Z", "dev-home"),
              "font_size"        => pin.call("font_size", "14", "dev-home")}
      theirs = {"key:tree:accel+k" => pin.call("key:tree:accel+k", "", "dev-copy"),
                "key:tree:accel+t" => pin.call("key:tree:accel+t", "", "dev-copy"),
                "key:tree:accel+u" => pin.call("key:tree:accel+u", "tasks", "dev-copy"),
                "font_size"        => pin.call("font_size", "16", "dev-copy")}
      merged = Burl::FileSettings.merge(base, mine, theirs)
      fixed = Burl::FileSettings.after_merge(base, mine, theirs, merged, Burl::Keys::Keymap.default)
      (fixed.rows.keys - merged.rows.keys).should be_empty           # nothing added
      fixed.rows.each { |key, row| row.should eq(merged.rows[key]) } # nothing rewritten
      fixed.rows.has_key?("key:tree:accel+t").should be_false        # the fixture fired: one row went
      fixed.carried.should eq(["font_size", "key:tree:accel+k", "key:tree:accel+t"])
      merged.carried.should_not contain("key:tree:accel+t") # the merge alone did not carry it
    end
  end
end
