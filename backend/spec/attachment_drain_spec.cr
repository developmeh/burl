require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/serve"

# What a drain does with attachments (ADR-0055, plan 280, #588).
#
# Before this, a drain carried none: a copy that added, replaced or
# deleted an attachment merged as "no conflicts" and home's attachments
# did not move. Each example below names the ruling it holds, asserts
# its own setup on both files before draining, and then asserts what
# reached home.

private def fork_with_alpha(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "untouched")
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

# A fork whose base already holds `keep.bin` on Alpha, attached before
# the copy was published.
private def fork_with_keep(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "untouched")
      Burl::Attachments.new(home.db).add(alpha.id, "keep.bin", "base bytes".to_slice)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

private def note_of(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == title }.not_nil!
end

private def attachments_of(db : Burl::Database, title : String) : Array(Burl::Attachment)
  Burl::Attachments.new(db.db).list(note_of(db, title).id)
end

private def attachment?(db : Burl::Database, title : String, filename : String) : Burl::Attachment?
  attachments_of(db, title).find { |a| a.filename == filename }
end

private def text_of(db : Burl::Database, title : String, filename : String) : String?
  attachment?(db, title, filename).try { |a| String.new(Burl::Attachments.new(db.db).open_bytes(a)) }
end

private def attach(db : Burl::Database, title : String, filename : String, text : String) : Nil
  Burl::Attachments.new(db.db).add(note_of(db, title).id, filename, text.to_slice)
end

private def replace(db : Burl::Database, title : String, filename : String, text : String) : Nil
  Burl::Attachments.new(db.db).replace(attachment?(db, title, filename).not_nil!, text.to_slice)
end

private def detach(db : Burl::Database, title : String, filename : String) : Nil
  Burl::Attachments.new(db.db).remove(attachment?(db, title, filename).not_nil!)
end

private def attachment_rows(db : Burl::Database) : Int64
  db.db.scalar("SELECT (SELECT COUNT(*) FROM sqlar) + (SELECT COUNT(*) FROM note_files) + " \
               "(SELECT COUNT(*) FROM shortcuts)").as(Int64)
end

# Home drains the copy, which added `x.bin`, the way a drain before
# ADR-0055 did: the attachment is dropped and the import is unmarked.
# Then home moves on and the copy drains a snapshot of home back.
private def old_drain_then_back(carried : Bool, &)
  fork_with_alpha do |home, copy_path|
    with_scratch_path do |snap_path|
      with_copy(copy_path) { |copy| attach(copy, "Alpha", "x.bin", "only on the copy") }
      home.import_from!(copy_path)
      unless carried
        home.db.exec "DELETE FROM sqlar"

        # What the old drain's rebuild did: home's tree lists no `x.bin`.

        home.merkle.touch!(note_of(home, "Alpha").id)
        home.db.exec "UPDATE imports SET carried_attachments = 0"
      end
      Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home moved on")
      home.save
      home.publish_snapshot_to(snap_path)

      copy = Burl::Database.open(copy_path)
      begin
        text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
        yield copy, snap_path
      ensure
        copy.close
      end
    end
  end
end

# The copy adds `x.bin` to Alpha and home drains it the way a drain
# before ADR-0055 did, dropping `x.bin` and nothing else: every other
# attachment stays where both sides already had it.
private def old_drain_of_x(home : Burl::Database, copy_path : String) : Nil
  with_copy(copy_path) { |copy| attach(copy, "Alpha", "x.bin", "only on the copy") }
  home.import_from!(copy_path)
  home.db.exec "DELETE FROM sqlar WHERE filename = 'x.bin'"
  home.merkle.touch!(note_of(home, "Alpha").id)
  home.db.exec "UPDATE imports SET carried_attachments = 0"
  home.save
end

# The old drain's import row and home's save after it, put in one
# millisecond, as a fast machine puts them (plan 281, the drain's base
# choice). The save restamped `live` to the fork's tree after the import
# named the copy's, so the fork's tree is still the newest both files
# name; before named_trees_tie_spec's fix the tie went to the import row.
private def same_millisecond!(home : Burl::Database) : Nil
  home.db.exec "UPDATE merkle_roots SET created_at = (SELECT created_at FROM merkle_roots WHERE name = 'live') WHERE name LIKE 'import:%'"
  home.db.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name LIKE 'import:%' AND created_at = (SELECT created_at FROM merkle_roots WHERE name = 'live')")
    .as(Int64).should be > 0 # the fixture fired: an import row ties live
end

# A fork the way a pull makes one: a snapshot, which home drains as a
# discovered source, so each drain's base is the newest tree both files
# name rather than a stamped copy's pin.
private def snapshot_fork(with_keep : Bool, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "untouched")
      Burl::Attachments.new(home.db).add(alpha.id, "keep.bin", "base bytes".to_slice) if with_keep
      home.save
      home.publish_snapshot_to(copy_path)
      yield home, copy_path
    end
  end
end

# Home pulls the copy: drains a snapshot of it.
private def pull_home(home : Burl::Database, copy_path : String) : Nil
  with_scratch_path do |snap|
    with_copy(copy_path) { |copy| copy.publish_snapshot_to(snap) }
    home.import_from!(snap)
  end
end

# The copy pulls home.
private def pull_copy(home : Burl::Database, copy_path : String) : Nil
  home.save
  with_scratch_path do |snap|
    home.publish_snapshot_to(snap)
    with_copy(copy_path) { |copy| copy.import_from!(snap) }
  end
end

private def copy_text(copy_path : String, title : String, filename : String) : String?
  text = nil.as(String?)
  with_copy(copy_path) { |copy| text = text_of(copy, title, filename) }
  text
end

# A closed notebook's bytes, its write-ahead log included.
private def file_sha(path : String) : String
  wal = "#{path}-wal"
  Digest::SHA256.hexdigest(File.read(path) + (File.exists?(wal) ? File.read(wal) : ""))
end

# Alpha, Beta and Gamma on a fresh home.
private def three_notes(home : Burl::Database) : Nil
  notes = Burl::Notes.new(home.db)
  notes.create(nil, "Alpha", body: "one")
  notes.create(nil, "Beta", body: "untouched")
  notes.create(nil, "Gamma", body: "g")
  home.save
end

private def edit_gamma(path : String, text : String) : Nil
  with_copy(path) { |copy| Burl::Notes.new(copy.db).set_body(note_of(copy, "Gamma").id, text) }
end

private def edit_beta(path : String, text : String) : Nil
  with_copy(path) { |copy| Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, text) }
end

# Home drains `path` the way a drain before ADR-0055 did: the attachments
# it brought under `filename`, embedded or chunked, are dropped, every
# note's tree is rebuilt from rows, this import is unmarked, and no other
# import's record moves, since that drain wrote none.
private def old_drain_of(home : Burl::Database, path : String, filename : String) : Nil
  saved = home.db.query_all("SELECT import_id, skipped_attachments FROM imports", as: {String, String?})
  linked = home.db.query_all("SELECT rowid FROM note_files", as: Int64).to_set
  home.import_from!(path)
  home.db.exec "DELETE FROM sqlar WHERE filename = ?", filename
  home.db.query_all("SELECT nf.rowid FROM note_files nf JOIN files f ON f.id = nf.file_id " \
                    "WHERE f.name_hint = ?", filename, as: Int64).each do |rowid|
    home.db.exec("DELETE FROM note_files WHERE rowid = ?", rowid) unless linked.includes?(rowid)
  end
  Burl::Notes.new(home.db).all.each { |n| home.merkle.touch!(n.id) }
  home.db.exec "UPDATE imports SET carried_attachments = 0, skipped_attachments = NULL " \
               "WHERE rowid = (SELECT MAX(rowid) FROM imports)"
  saved.each { |(id, value)| home.db.exec("UPDATE imports SET skipped_attachments = ? WHERE import_id = ?", value, id) }
  home.save
end

# Home takes the Mac in, replaces its own x.bin, takes the Lenovo in and
# changes a note the Mac also changed before; then the Mac pulls home.
# With the times `tied`, home's save after the replace is put in the
# millisecond of its record of having taken the Mac in; otherwise the two
# are kept apart.
private def mac_pulls_after_a_third_notebook(tied : Bool, &)
  with_test_db do |home|
    with_scratch_path do |mac|
      with_scratch_path do |lenovo|
        three_notes(home)
        home.publish_snapshot_to(mac)
        old_drain_of_x(home, mac)
        edit_gamma(mac, "mac edit")
        pull_home(home, mac)
        # In one millisecond the two tie, and the next drain drops the record.
        sleep 5.milliseconds unless tied
        replace(home, "Alpha", "x.bin", "home's own")
        home.save
        if tied
          home.db.exec <<-SQL
            UPDATE merkle_roots SET created_at =
              (SELECT max(created_at) FROM merkle_roots WHERE name LIKE 'import:%:consumed')
            WHERE created_at >=
              (SELECT max(created_at) FROM merkle_roots WHERE name LIKE 'import:%:consumed')
            SQL
        end
        home.publish_snapshot_to(lenovo)
        edit_gamma(lenovo, "lenovo edit")
        pull_home(home, lenovo)
        note_of(home, "Gamma").body.should eq("lenovo edit")
        Burl::Notes.new(home.db).set_body(note_of(home, "Gamma").id, "home edit")
        pull_copy(home, mac)
        with_copy(mac) { |copy| yield copy }
      end
    end
  end
end

describe "ADR-0055: a drain carries attachments" do
  # The control: a copy that changed a line and no attachment drains as
  # it always did, and the report says nothing about attachments.
  it "leaves a drain with no attachment change as it was" do
    fork_with_keep do |home, copy_path|
      with_copy(copy_path) do |copy|
        Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "edited")
      end
      text_of(home, "Alpha", "keep.bin").should eq("base bytes")

      report = home.import_report(copy_path)
      report.attachment_count.should eq(0)
      report.attachment_bytes.should eq(0)
      report.empty?.should be_false

      home.import_from!(copy_path).conflict_count.should eq(0)
      note_of(home, "Beta").body.should eq("edited")
      text_of(home, "Alpha", "keep.bin").should eq("base bytes")
      attachment_rows(home).should eq(1)
    end
  end

  # The bug as Paul found it: a copy adds an attachment, and it arrives.
  it "brings an attachment the copy added" do
    fork_with_alpha do |home, copy_path|
      with_copy(copy_path) { |copy| attach(copy, "Alpha", "new.bin", "fifty thousand") }
      attachment?(home, "Alpha", "new.bin").should be_nil

      home.import_from!(copy_path).conflict_count.should eq(0)
      text_of(home, "Alpha", "new.bin").should eq("fifty thousand")
    end
  end

  it "brings a chunked attachment the copy added, by its bytes" do
    fork_with_alpha do |home, copy_path|
      with_copy(copy_path) do |copy|
        Burl::Attachments.new(copy.db).add_chunked(note_of(copy, "Alpha").id, "big.bin", "chunked bytes".to_slice)
      end
      home.import_from!(copy_path)
      found = attachment?(home, "Alpha", "big.bin").not_nil!
      found.kind.chunked?.should be_true
      found.presence.present?.should be_true
      text_of(home, "Alpha", "big.bin").should eq("chunked bytes")
    end
  end

  it "brings a new note's attachment with the note" do
    fork_with_alpha do |home, copy_path|
      with_copy(copy_path) do |copy|
        gamma = Burl::Notes.new(copy.db).create(nil, "Gamma", body: "new")
        Burl::Attachments.new(copy.db).add(gamma.id, "g.txt", "gamma's".to_slice)
      end
      home.import_from!(copy_path)
      text_of(home, "Gamma", "g.txt").should eq("gamma's")
    end
  end

  # What serve hands a pull: a snapshot, unstamped, drained by discovery.
  it "brings an attachment from a snapshot of the copy" do
    fork_with_alpha do |home, copy_path|
      with_scratch_path do |snap_path|
        with_copy(copy_path) do |copy|
          attach(copy, "Alpha", "new.bin", "from a pull")
        end
        copy = Burl::Database.open(copy_path)
        begin
          copy.publish_snapshot_to(snap_path)
        ensure
          copy.close
        end
        home.import_from!(snap_path)
        text_of(home, "Alpha", "new.bin").should eq("from a pull")
      end
    end
  end

  describe "ruling 1: same name, different bytes" do
    it "keeps home's bytes and queues one attachment row" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| replace(copy, "Alpha", "keep.bin", "theirs") }
        replace(home, "Alpha", "keep.bin", "mine")
        home.save

        home.import_from!(copy_path).conflict_count.should eq(1)
        text_of(home, "Alpha", "keep.bin").should eq("mine")

        row = home.pending_conflicts.first
        row.attachment.should eq("keep.bin")
        row.scalar?.should be_false
        row.note_stable_id.should eq(note_of(home, "Alpha").stable_id)
      end
    end

    it "takes theirs' bytes when the row is answered theirs" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| replace(copy, "Alpha", "keep.bin", "theirs") }
        replace(home, "Alpha", "keep.bin", "mine")
        home.save
        home.import_from!(copy_path)

        home.resolve_conflict!(home.pending_conflicts.first.id, Burl::Conflicts::Resolution::Theirs)
        text_of(home, "Alpha", "keep.bin").should eq("theirs")
        attachments_of(home, "Alpha").size.should eq(1)
        # ADR-0071: the copy's parked bytes and home's replaced ones stay
        # while the answer can be undone, and go with its undo pins.
        home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(2)
        sleep 2.milliseconds
        Burl::Conflicts.prune_undo!(home, 0)
        home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(0)
      end
    end

    it "drops the parked bytes when the row is answered mine" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| replace(copy, "Alpha", "keep.bin", "theirs") }
        replace(home, "Alpha", "keep.bin", "mine")
        home.save
        home.import_from!(copy_path)
        home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(1)

        home.resolve_conflict!(home.pending_conflicts.first.id, Burl::Conflicts::Resolution::Mine)
        text_of(home, "Alpha", "keep.bin").should eq("mine")
        # ADR-0071: kept while the answer can be undone.
        home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(1)
        sleep 2.milliseconds
        Burl::Conflicts.prune_undo!(home, 0)
        home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(0)
      end
    end

    # The review's B4: two rows whose theirs is the same bytes share one
    # parked row, by digest. Keeping mine on one must leave the bytes the
    # other still needs, and the last answer drops them.
    it "keeps parked bytes another row still needs when one row is answered mine" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          notes.create(nil, "Alpha", body: "a")
          notes.create(nil, "Beta", body: "b")
          attach(home, "Alpha", "a.bin", "a base")
          attach(home, "Beta", "b.bin", "b base")
          home.save
          home.publish_copy_to(copy_path)
          with_copy(copy_path) do |copy|
            replace(copy, "Alpha", "a.bin", "shared theirs")
            replace(copy, "Beta", "b.bin", "shared theirs")
          end
          replace(home, "Alpha", "a.bin", "a mine")
          replace(home, "Beta", "b.bin", "b mine")
          home.save

          home.import_report(copy_path).attachment_count.should eq(0)
          home.import_from!(copy_path).conflict_count.should eq(2)
          home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(1)
          rows = home.pending_conflicts
          a_row = rows.find { |p| p.attachment == "a.bin" }.not_nil!
          b_row = rows.find { |p| p.attachment == "b.bin" }.not_nil!

          home.resolve_conflict!(a_row.id, Burl::Conflicts::Resolution::Mine)
          home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(1)
          home.resolve_conflict!(b_row.id, Burl::Conflicts::Resolution::Theirs)
          text_of(home, "Alpha", "a.bin").should eq("a mine")
          text_of(home, "Beta", "b.bin").should eq("shared theirs")
          # ADR-0071: both answers keep their bytes while they can be undone
          # (the shared theirs, and home's "b mine"); the prune drops them.
          sleep 2.milliseconds
          Burl::Conflicts.prune_undo!(home, 0)
          home.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(0)
        end
      end
    end

    it "queues nothing when both sides made the same change" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| replace(copy, "Alpha", "keep.bin", "same") }
        replace(home, "Alpha", "keep.bin", "same")
        home.save
        home.import_from!(copy_path).conflict_count.should eq(0)
        text_of(home, "Alpha", "keep.bin").should eq("same")
      end
    end

    it "takes theirs' bytes when home did not touch the attachment" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| replace(copy, "Alpha", "keep.bin", "theirs") }
        home.import_from!(copy_path).conflict_count.should eq(0)
        text_of(home, "Alpha", "keep.bin").should eq("theirs")
      end
    end
  end

  describe "ruling 2: a deletion applies only against an unchanged side" do
    it "deletes home's attachment when home left it alone" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| detach(copy, "Alpha", "keep.bin") }
        attachment?(home, "Alpha", "keep.bin").should_not be_nil
        home.import_from!(copy_path).conflict_count.should eq(0)
        attachment?(home, "Alpha", "keep.bin").should be_nil
      end
    end

    it "keeps home's changed attachment and queues nothing" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| detach(copy, "Alpha", "keep.bin") }
        replace(home, "Alpha", "keep.bin", "mine")
        home.save
        home.import_from!(copy_path).conflict_count.should eq(0)
        text_of(home, "Alpha", "keep.bin").should eq("mine")
      end
    end

    it "brings the copy's change back when home deleted it" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) { |copy| replace(copy, "Alpha", "keep.bin", "theirs") }
        detach(home, "Alpha", "keep.bin")
        home.save
        home.import_from!(copy_path).conflict_count.should eq(0)
        text_of(home, "Alpha", "keep.bin").should eq("theirs")
      end
    end

    # The absence control for the arm above: the copy did not touch it,
    # so home's deletion stands and nothing comes back.
    it "leaves home's deletion alone when the copy did not change it" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Alpha").id, "edited")
        end
        detach(home, "Alpha", "keep.bin")
        home.save
        home.import_from!(copy_path)
        note_of(home, "Alpha").body.should eq("edited")
        attachment?(home, "Alpha", "keep.bin").should be_nil
      end
    end
  end

  describe "ruling 3: a shortcut carries its path" do
    it "arrives as a shortcut with the copy's path and where it came from" do
      fork_with_alpha do |home, copy_path|
        with_copy(copy_path) do |copy|
          Burl::Attachments.new(copy.db).add_shortcut(note_of(copy, "Alpha").id, "/Users/paul/huge.mov")
        end
        bytes_before = home.db.scalar("SELECT (SELECT COUNT(*) FROM sqlar) + (SELECT COUNT(*) FROM files)").as(Int64)

        report = home.import_report(copy_path)
        report.attachment_count.should eq(1)
        report.attachment_bytes.should eq(0)

        home.import_from!(copy_path)
        found = attachment?(home, "Alpha", "huge.mov").not_nil!
        found.kind.shortcut?.should be_true
        found.external_path.should eq("/Users/paul/huge.mov")
        home.db.scalar("SELECT origin FROM shortcuts").should eq(File.basename(copy_path, ".burl"))
        home.db.scalar("SELECT (SELECT COUNT(*) FROM sqlar) + (SELECT COUNT(*) FROM files)").as(Int64).should eq(bytes_before)
      end
    end

    it "names the machine the caller gives it" do
      fork_with_alpha do |home, copy_path|
        with_copy(copy_path) do |copy|
          Burl::Attachments.new(copy.db).add_shortcut(note_of(copy, "Alpha").id, "/Users/paul/huge.mov")
        end
        Burl::Import.apply!(home, copy_path, origin: "paul-mac")
        home.db.scalar("SELECT origin FROM shortcuts").should eq("paul-mac")
        # D2: the list carries it, so burl-ui can show it and not open it.
        attachment?(home, "Alpha", "huge.mov").not_nil!.origin.should eq("paul-mac")
      end
    end

    # Paul's answer 6: the sender's name first, then the pull's host name,
    # then the file name. Plan 280 backlog, ruled 2026-12-08 by
    # burl-coordinator: the name is read through `Senders`, by the copy's
    # token, so a CLI merge, which passes no host name, gets it too (2b:
    # the name when the sender has one, else the file name, and no flag).
    it "names the sender a person has named, over the machine the caller gives" do
      fork_with_alpha do |home, copy_path|
        token = home.db.scalar("SELECT copy_id FROM published_copies").as(String)
        home.db.using_connection do |conn|
          Burl::Senders.record!(conn, token)
          Burl::Senders.name!(conn, token, "Paul's phone")
        end
        with_copy(copy_path) do |copy|
          Burl::Attachments.new(copy.db).add_shortcut(note_of(copy, "Alpha").id, "/Users/paul/huge.mov")
        end
        Burl::Import.apply!(home, copy_path, origin: "paul-mac")
        attachment?(home, "Alpha", "huge.mov").not_nil!.origin.should eq("Paul's phone")
      end
    end

    it "names the sender over the file name when the caller gives no machine" do
      fork_with_alpha do |home, copy_path|
        token = home.db.scalar("SELECT copy_id FROM published_copies").as(String)
        home.db.using_connection do |conn|
          Burl::Senders.record!(conn, token)
          Burl::Senders.name!(conn, token, "Paul's phone")
        end
        with_copy(copy_path) do |copy|
          Burl::Attachments.new(copy.db).add_shortcut(note_of(copy, "Alpha").id, "/Users/paul/huge.mov")
        end
        home.import_from!(copy_path)
        home.db.scalar("SELECT origin FROM shortcuts").should eq("Paul's phone")
      end
    end
  end

  describe "ruling 4: a light copy's absent attachment never overwrites bytes" do
    it "keeps home's bytes when the light copy edited the note carrying them" do
      fork_with_keep do |home, copy_path|
        with_scratch_path do |light_path|
          with_copy(copy_path) do |copy|
            Burl::Notes.new(copy.db).set_body(note_of(copy, "Alpha").id, "light edit")
          end
          copy = Burl::Database.open(copy_path)
          begin
            copy.publish_stripped_snapshot_to(light_path)
          ensure
            copy.close
          end
          light = Burl::Database.open(light_path)
          begin
            attachment?(light, "Alpha", "keep.bin").not_nil!.presence.absent?.should be_true
          ensure
            light.close
          end

          home.import_from!(light_path).conflict_count.should eq(0)
          note_of(home, "Alpha").body.should eq("light edit")
          text_of(home, "Alpha", "keep.bin").should eq("base bytes")
          attachment?(home, "Alpha", "keep.bin").not_nil!.presence.present?.should be_true
        end
      end
    end

    it "brings an attachment the light copy holds only as a handle, absent" do
      fork_with_alpha do |home, copy_path|
        with_scratch_path do |light_path|
          with_copy(copy_path) { |copy| attach(copy, "Alpha", "new.bin", "not carried") }
          copy = Burl::Database.open(copy_path)
          begin
            copy.publish_stripped_snapshot_to(light_path)
          ensure
            copy.close
          end

          report = home.import_report(light_path)
          report.attachment_count.should eq(1)
          report.attachment_bytes.should eq(0)

          home.import_from!(light_path)
          found = attachment?(home, "Alpha", "new.bin").not_nil!
          found.presence.absent?.should be_true
          Burl::Attachments.new(home.db).absent_handles.map(&.name_hint).should eq(["new.bin"])
        end
      end
    end

    it "queues a row Take theirs refuses until the bytes are fetched" do
      fork_with_keep do |home, copy_path|
        with_scratch_path do |light_path|
          with_copy(copy_path) { |copy| replace(copy, "Alpha", "keep.bin", "changed, not carried") }
          copy = Burl::Database.open(copy_path)
          begin
            copy.publish_stripped_snapshot_to(light_path)
          ensure
            copy.close
          end

          # Only what it changes (Paul, 2026-11-04): a queued row is in the
          # conflict count, not the attachment count.
          home.import_report(light_path).attachment_count.should eq(0)
          home.import_from!(light_path).conflict_count.should eq(1)
          text_of(home, "Alpha", "keep.bin").should eq("base bytes")
          row = home.pending_conflicts.first
          row.attachment.should eq("keep.bin")
          expect_raises(Burl::Conflicts::Refused, /fetch them with a rehydrate/i) do
            home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
          end
          text_of(home, "Alpha", "keep.bin").should eq("base bytes")

          handle = Burl::Attachments.new(home.db).absent_handles.first
          Burl::Attachments.new(home.db).fill!(handle, "changed, not carried".to_slice).should be_true
          home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
          text_of(home, "Alpha", "keep.bin").should eq("changed, not carried")
        end
      end
    end
  end

  # A light copy's absent handle names its bytes by digest, and a drain
  # copies that digest as the copy wrote it. Re-hydrating home then parks
  # a partial under the digest, so the digest has to be a content hash
  # before any path is made from it.
  describe "a drained absent handle whose digest is not a content hash" do
    it "makes no folder and writes no file when home is re-hydrated" do
      fork_with_alpha do |home, copy_path|
        with_scratch_path do |light_path|
          with_copy(copy_path) { |copy| attach(copy, "Alpha", "new.bin", "not carried") }
          copy = Burl::Database.open(copy_path)
          begin
            copy.publish_stripped_snapshot_to(light_path)
          ensure
            copy.close
          end
          outside = "burl-spec-made-#{Random::Secure.hex(6)}"
          bad = "../#{outside}/x"
          light = Burl::Database.open(light_path)
          begin
            light.db.exec "UPDATE files SET content_hash = ? WHERE name_hint = 'new.bin'", bad
            light.merkle.rebuild!
            light.save
          ensure
            light.close
          end

          home.import_from!(light_path)
          Burl::Serve::Rehydrate.plan(home).map(&.content_hash).should eq([bad])

          spool = Burl::Serve::Rehydrate.spool_for(home)
          made = File.join(File.dirname(home.path), outside)
          begin
            expect_raises(ArgumentError, /not a content hash/) do
              Burl::Serve::Rehydrate.apply!(home, "http://127.0.0.1:1", "code")
            end
            Dir.exists?(made).should be_false
            Dir.exists?(spool).should be_false
          ensure
            FileUtils.rm_rf(made)
            FileUtils.rm_rf(spool)
          end
        end
      end
    end
  end

  # Reading 2 of answer 3: a tree a drain consumed without carrying
  # attachments lists attachments the side that drained it never got.
  # A later drain from that base must not read their absence as a
  # deletion, in either direction.
  describe "a base from a drain that did not carry attachments" do
    it "does not delete from the copy an attachment home never received" do
      old_drain_then_back(carried: false) do |copy, snap_path|
        copy.import_from!(snap_path)
        note_of(copy, "Beta").body.should eq("home moved on")
        text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
      end
    end

    # The positive control for the arm above: with the import marked as
    # carrying attachments, home's deletion of `x.bin` is a real one, and
    # it reaches the copy. Without this the arm above would pass on a
    # drain that never deletes anything.
    it "does delete it when the base came from a drain that carried attachments" do
      old_drain_then_back(carried: true) do |copy, snap_path|
        home_deleted = Burl::Database.open(snap_path)
        begin
          detach(home_deleted, "Alpha", "x.bin")
          home_deleted.save
        ensure
          home_deleted.close
        end
        copy.import_from!(snap_path)
        attachment?(copy, "Alpha", "x.bin").should be_nil
      end
    end

    # The review's B1 (lane-attachdrain-review, 2026-11-04): recorded as
    # carrying, the first new drain's tree made the reverse drain delete
    # the copy's only `x.bin`. Since 2026-12-09 that drain brings `x.bin`
    # home (Paul: "Both ways: a kept-out file arrives wherever the other
    # side holds it, on a pull or a send"), and the copy still keeps its
    # own when it drains home back. Run with the copy moving on in Alpha
    # too, the note holding `x.bin`, and adding `y.bin` there, which makes
    # the drain visit the note; in Beta the drain does not visit Alpha,
    # and `x.bin` arrives by the record alone.
    %w[Beta Alpha].each do |moved|
      it "brings a skipped attachment home on the next drain and keeps the copy's (copy edits #{moved})" do
        fork_with_alpha do |home, copy_path|
          with_scratch_path do |snap_path|
            with_copy(copy_path) { |copy| attach(copy, "Alpha", "x.bin", "only on the copy") }
            home.import_from!(copy_path)
            home.db.exec "DELETE FROM sqlar"

            # What the old drain's rebuild did: home's tree lists no `x.bin`.

            home.merkle.touch!(note_of(home, "Alpha").id)
            home.db.exec "UPDATE imports SET carried_attachments = 0"
            home.save

            with_copy(copy_path) do |copy|
              Burl::Notes.new(copy.db).set_body(note_of(copy, moved).id, "copy moved on")
              attach(copy, "Alpha", "y.bin", "also on the copy") if moved == "Alpha"
            end
            home.import_from!(copy_path)
            note_of(home, moved).body.should eq("copy moved on")
            text_of(home, "Alpha", "x.bin").should eq("only on the copy")

            Burl::Notes.new(home.db).set_body(note_of(home, "Alpha").id, "home moved on")
            home.save
            home.publish_snapshot_to(snap_path)
            with_copy(copy_path) do |copy|
              text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
              copy.import_from!(snap_path)
              note_of(copy, "Alpha").body.should eq("home moved on")
              text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
            end
            # The old drain is settled with what it skipped, and the new
            # drain records it too; the new drain carried
            # attachments.
            home.db.query_all("SELECT carried_attachments FROM imports ORDER BY rowid", as: Int64)
              .should eq([0_i64, 1_i64])
            home.db.query_all("SELECT skipped_attachments FROM imports ORDER BY rowid", as: String?)
              .should eq([[[note_of(home, "Alpha").stable_id, "x.bin"]].to_json] * 2)
          end
        end
      end
    end

    # The no-standing case for the record above: an old drain that had no
    # attachment to drop is settled with an empty set, and the next
    # drain records none.
    it "records no skipped attachment when the old drain dropped none" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy edit")
        end
        home.import_from!(copy_path)
        home.db.exec "UPDATE imports SET carried_attachments = 0"
        home.save

        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Alpha").id, "copy moved on")
        end
        home.import_from!(copy_path)
        note_of(home, "Alpha").body.should eq("copy moved on")
        home.db.query_all("SELECT skipped_attachments FROM imports ORDER BY rowid", as: String?)
          .should eq(["[]", nil])
      end
    end

    # The review's B14, ruled by Paul on 2026-11-04 ("Narrow it"): only
    # what the older drain skipped is protected. `keep.bin`, which both
    # sides have held since the fork, is deleted on the copy while `x.bin`
    # is still skipped, and the deletion reaches home. The skipped `x.bin`
    # arrives in the same drain (2026-12-09): the record brings only what
    # it names, and `keep.bin` is not in it.
    it "carries the copy's deletion of an attachment the old drain did not skip" do
      fork_with_keep do |home, copy_path|
        old_drain_of_x(home, copy_path)
        text_of(home, "Alpha", "keep.bin").should eq("base bytes")
        with_copy(copy_path) do |copy|
          detach(copy, "Alpha", "keep.bin")
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
        end
        home.import_from!(copy_path)
        note_of(home, "Beta").body.should eq("copy moved on")
        attachment?(home, "Alpha", "keep.bin").should be_nil
        text_of(home, "Alpha", "x.bin").should eq("only on the copy")
      end
    end

    # B14 the other way: after a new drain has recorded what was skipped,
    # home deletes `keep.bin` and the copy drains a snapshot of home. The
    # copy loses `keep.bin` and keeps `x.bin`.
    it "carries home's deletion of an attachment the old drain did not skip to the copy" do
      fork_with_keep do |home, copy_path|
        with_scratch_path do |snap_path|
          old_drain_of_x(home, copy_path)
          with_copy(copy_path) do |copy|
            Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
          end
          home.import_from!(copy_path)
          detach(home, "Alpha", "keep.bin")
          Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home moved on")
          home.save
          home.publish_snapshot_to(snap_path)
          with_copy(copy_path) do |copy|
            text_of(copy, "Alpha", "keep.bin").should eq("base bytes")
            copy.import_from!(snap_path)
            note_of(copy, "Beta").body.should eq("home moved on")
            attachment?(copy, "Alpha", "keep.bin").should be_nil
            text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
          end
        end
      end
    end

    # A skipped attachment stays in the record after both sides hold it
    # (Paul, 2026-11-05, "Always ask, never replace"): `x.bin` arrives at
    # home on the first new drain (2026-12-09), the next drain still
    # records it, and Paul's later deletion of `x.bin` at home leaves the
    # copy's where it is.
    it "keeps protecting a skipped attachment after it arrives at home" do
      fork_with_keep do |home, copy_path|
        with_scratch_path do |snap_path|
          old_drain_of_x(home, copy_path)
          with_copy(copy_path) do |copy|
            Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy edit 1")
          end
          home.import_from!(copy_path)
          text_of(home, "Alpha", "x.bin").should eq("only on the copy")
          with_copy(copy_path) do |copy|
            Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy edit 2")
          end
          home.import_from!(copy_path)
          home.db.query_all("SELECT skipped_attachments FROM imports ORDER BY rowid", as: String?)
            .should eq([[[note_of(home, "Alpha").stable_id, "x.bin"]].to_json] * 3)

          detach(home, "Alpha", "x.bin")
          Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home moved on")
          home.save
          home.publish_snapshot_to(snap_path)
          with_copy(copy_path) do |copy|
            text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
            copy.import_from!(snap_path)
            note_of(copy, "Beta").body.should eq("home moved on")
            text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
          end
        end
      end
    end

    # The review's F4 route (a), its end-to-end stage 3. Three pulls after the
    # old drain: the third drain's base is home's own tree, which the copy
    # consumed. Under "Keep it out" `x.bin` had to stay out on every one;
    # since 2026-12-09 it arrives on the first, and the third moves nothing.
    it "brings a skipped attachment home on the first new drain, and the third drain moves nothing" do
      snapshot_fork(false) do |home, copy_path|
        old_drain_of_x(home, copy_path)
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
        end
        pull_home(home, copy_path)
        text_of(home, "Alpha", "x.bin").should eq("only on the copy")
        Burl::Notes.new(home.db).set_body(note_of(home, "Alpha").id, "home moved on")
        pull_copy(home, copy_path)
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved again")
        end
        counted = -1
        with_scratch_path do |snap|
          with_copy(copy_path) { |copy| copy.publish_snapshot_to(snap) }
          counted = home.import_report(snap).attachment_count
          home.import_from!(snap)
        end
        note_of(home, "Beta").body.should eq("copy moved again")
        counted.should eq(0)
        text_of(home, "Alpha", "x.bin").should eq("only on the copy")
        copy_text(copy_path, "Alpha", "x.bin").should eq("only on the copy")
      end
    end

    # Route (b), the review's R0d: the copy only attached `x.bin`, so home
    # after the old drain is the fork's tree again, and the first new
    # drain's base is that older shared tree rather than the one the old
    # drain consumed. What the old drain skipped is read off its own tree,
    # and since 2026-12-09 it arrives whatever that base lists.
    [false, true].each do |tied|
      it "brings home a skipped attachment when the base is an older shared tree#{tied ? " (the save in the old drain's millisecond)" : ""}" do
        snapshot_fork(false) do |home, copy_path|
          fork_tree = home.merkle.root_hash
          old_drain_of_x(home, copy_path)
          same_millisecond!(home) if tied
          home.merkle.root_hash.should eq(fork_tree)
          with_copy(copy_path) do |copy|
            Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
          end
          pull_home(home, copy_path)
          home.db.query_one("SELECT lower(hex(fork_root)) FROM imports ORDER BY rowid DESC LIMIT 1", as: String)
            .should eq(fork_tree)
          note_of(home, "Beta").body.should eq("copy moved on")
          text_of(home, "Alpha", "x.bin").should eq("only on the copy")
          Burl::Notes.new(home.db).set_body(note_of(home, "Alpha").id, "home moved on")
          pull_copy(home, copy_path)
          copy_text(copy_path, "Alpha", "x.bin").should eq("only on the copy")
        end
      end
    end

    # Route (b), the review's R7p: home deleting `keep.bin` returns its
    # tree to an older shared one. Read off the old drain's tree,
    # `keep.bin` looks skipped like `x.bin`: this is the case the
    # narrowing cannot reach (below). Under "Keep it out" neither came
    # home; since 2026-12-09 both do, and home's deletion of `keep.bin`
    # is undone, which Paul accepted: kept, never lost.
    it "brings both back when home's own deletion returns it to an older shared tree" do
      snapshot_fork(true) do |home, copy_path|
        old_drain_of_x(home, copy_path)
        detach(home, "Alpha", "keep.bin")
        home.save
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
        end
        pull_home(home, copy_path)
        note_of(home, "Beta").body.should eq("copy moved on")
        text_of(home, "Alpha", "keep.bin").should eq("base bytes")
        text_of(home, "Alpha", "x.bin").should eq("only on the copy")
      end
    end

    # An old drain's set is recorded on that drain once read, so a later
    # drain does not need the tree it consumed, which the next drain's pin
    # move lets go.
    it "settles an old drain by recording what it skipped" do
      snapshot_fork(false) do |home, copy_path|
        old_drain_of_x(home, copy_path)
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
        end
        pull_home(home, copy_path)
        home.db.query_all("SELECT skipped_attachments FROM imports ORDER BY rowid", as: String?)
          .should eq([[[note_of(home, "Alpha").stable_id, "x.bin"]].to_json] * 2)
      end
    end

    # The one place the narrowing cannot reach. With only the old drain
    # behind the base, which recorded nothing, what it skipped is read
    # off the trees as what the base lists and home lacks. A file home
    # deleted itself before any new drain reads the same, so it is kept
    # where the copy has it: kept, never lost. Telling the two apart needs
    # home's tree from before the old drain, which history may have
    # pruned.
    it "keeps on the copy an attachment home deleted before any new drain" do
      fork_with_keep do |home, copy_path|
        with_scratch_path do |snap_path|
          old_drain_of_x(home, copy_path)
          detach(home, "Alpha", "keep.bin")
          Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home moved on")
          home.save
          home.publish_snapshot_to(snap_path)
          with_copy(copy_path) do |copy|
            copy.import_from!(snap_path)
            note_of(copy, "Beta").body.should eq("home moved on")
            text_of(copy, "Alpha", "keep.bin").should eq("base bytes")
            text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
          end
        end
      end
    end

    # Theirs did not change `x.bin` since the base, so the drain does not
    # visit Alpha's attachments, and by the ordinary rule nothing about it
    # would move. This is the Mac's state (SYNCREFETCH, 2026-12-09): the
    # record alone brings it home.
    it "brings home an attachment it dropped when the copy moves on, though the copy never changed it" do
      fork_with_alpha do |home, copy_path|
        with_copy(copy_path) { |copy| attach(copy, "Alpha", "x.bin", "only on the copy") }
        home.import_from!(copy_path)
        home.db.exec "DELETE FROM sqlar"

        # What the old drain's rebuild did: home's tree lists no `x.bin`.

        home.merkle.touch!(note_of(home, "Alpha").id)
        home.db.exec "UPDATE imports SET carried_attachments = 0"
        home.save

        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Alpha").id, "copy moved on")
        end
        home.import_from!(copy_path)
        note_of(home, "Alpha").body.should eq("copy moved on")
        text_of(home, "Alpha", "x.bin").should eq("only on the copy")
      end
    end

    # The review's U5 (Paul, 2026-11-05, "Queue a conflict"). Home attaches
    # its own x.bin after an old drain skipped the copy's. Home never held
    # the copy's bytes, so the base listing them says nothing about a
    # change home made: these are two files under one name. Home's drain
    # moves nothing, since the copy left x.bin as the base has it, whether
    # or not it edited Alpha; the copy's drain queues the two rather than
    # replacing its only copy with home's. The copy's x.bin arrives on
    # home's first new drain (2026-12-09), and home then replaces it.
    [{"Beta", false}, {"Alpha", false}, {"Beta", true}, {"Alpha", true}].each do |moved, tied|
      it "queues a conflict when home replaces a skipped file with different bytes (copy edits #{moved})#{tied ? " (the save in the old drain's millisecond)" : ""}" do
        snapshot_fork(false) do |home, copy_path|
          old_drain_of_x(home, copy_path)
          same_millisecond!(home) if tied
          pull_home(home, copy_path)
          replace(home, "Alpha", "x.bin", "home's different file")
          with_copy(copy_path) do |copy|
            Burl::Notes.new(copy.db).set_body(note_of(copy, moved).id, "copy moved on")
          end
          pull_home(home, copy_path)
          note_of(home, moved).body.should eq("copy moved on")
          text_of(home, "Alpha", "x.bin").should eq("home's different file")
          home.pending_conflicts.should be_empty

          Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home moved on")
          pull_copy(home, copy_path)
          with_copy(copy_path) do |copy|
            note_of(copy, "Beta").body.should eq("home moved on")
            text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
            copy.pending_conflicts.map(&.attachment).should eq(["x.bin"])
            copy.db.scalar("SELECT COUNT(*) FROM files WHERE content_hash = ?",
              Digest::SHA256.hexdigest("home's different file")).as(Int64).should eq(1)
          end
        end
      end
    end

    # U5's control: with no old drain, home replacing the copy's x.bin is
    # home's change, and it reaches the copy as ruling 1 says.
    it "replaces the copy's attachment with home's when no old drain skipped it" do
      snapshot_fork(false) do |home, copy_path|
        with_copy(copy_path) do |copy|
          attach(copy, "Alpha", "x.bin", "the copy's original")
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
        end
        pull_home(home, copy_path)
        replace(home, "Alpha", "x.bin", "home's replacement")
        Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home moved on")
        pull_copy(home, copy_path)
        with_copy(copy_path) do |copy|
          note_of(copy, "Beta").body.should eq("home moved on")
          text_of(copy, "Alpha", "x.bin").should eq("home's replacement")
          copy.pending_conflicts.should be_empty
        end
      end
    end
  end

  # burl-coordinator's ruling, 2026-11-04: a record that does not parse
  # refuses the drain, naming the import and the value, and writes
  # nothing. Read as empty it would let the next drain delete what it
  # named (the review measured "[]" doing exactly that by hand; a valid
  # value is the person's choice and is taken as written).
  describe "an unreadable skipped_attachments record" do
    ["garbage", "null", "", "{}", %([["a"]]), "[[1,2]]"].each do |value|
      it "refuses the copy's drain of home when home's record is #{value.inspect}" do
        fork_with_alpha do |home, copy_path|
          with_scratch_path do |snap_path|
            old_drain_of_x(home, copy_path)
            with_copy(copy_path) do |copy|
              Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
            end
            home.import_from!(copy_path)
            home.db.exec "UPDATE imports SET skipped_attachments = ? WHERE carried_attachments = 1", value
            Burl::Notes.new(home.db).set_body(note_of(home, "Alpha").id, "home moved on")
            home.save
            home.publish_snapshot_to(snap_path)

            # The copy's bytes, against an open and close with no drain as
            # the control: a refusal writes nothing, adoption included.
            Burl::Database.open(copy_path).close
            sealed = file_sha(copy_path)
            Burl::Database.open(copy_path).close
            file_sha(copy_path).should eq(sealed)
            copy = Burl::Database.open(copy_path)
            begin
              expect_raises(Burl::Import::Refused,
                /in the notebook being drained records skipped_attachments #{Regex.escape(value.inspect)}.*Nothing was written/) do
                copy.import_from!(snap_path)
              end
            ensure
              copy.close
            end
            file_sha(copy_path).should eq(sealed)
            copy_text(copy_path, "Alpha", "x.bin").should eq("only on the copy")
          end
        end
      end
    end

    it "refuses home's own drain when home's record is unreadable" do
      fork_with_alpha do |home, copy_path|
        old_drain_of_x(home, copy_path)
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved on")
        end
        home.import_from!(copy_path)
        import_id = home.db.scalar("SELECT import_id FROM imports WHERE carried_attachments = 1").as(String)
        home.db.exec "UPDATE imports SET skipped_attachments = 'garbage' WHERE import_id = ?", import_id
        home.save
        with_copy(copy_path) do |copy|
          Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "copy moved again")
        end
        root = home.merkle.root_hash
        expect_raises(Burl::Import::Refused, /import #{import_id} in this notebook/) do
          home.import_from!(copy_path)
        end
        home.merkle.root_hash.should eq(root)
        home.db.scalar("SELECT COUNT(*) FROM imports").should eq(2)
        note_of(home, "Beta").body.should eq("copy moved on")
      end
    end
  end

  # The review's F5, Paul's three machines: home, a Mac and a Lenovo, each
  # a snapshot of home. A drain against a notebook that lacks a skipped
  # attachment, as home does, is not agreement on it: the record keeps it
  # for good. Since 2026-12-09 the Mac's x.bin also spreads: it reaches
  # home on home's first new drain of the Mac, and the Lenovo on its next
  # drain of home after that. It is never deleted from the Mac.
  describe "three notebooks" do
    {"the Mac drained new first" => true, "no new drain of the Mac first" => false}.each do |label, mac_first|
      it "keeps the Mac's only x.bin through a drain of the Lenovo, and spreads it (#{label})" do
        with_test_db do |home|
          with_scratch_path do |mac|
            with_scratch_path do |lenovo|
              notes = Burl::Notes.new(home.db)
              notes.create(nil, "Alpha", body: "one")
              notes.create(nil, "Beta", body: "untouched")
              notes.create(nil, "Gamma", body: "g")
              home.save
              home.publish_snapshot_to(mac)
              home.publish_snapshot_to(lenovo)
              old_drain_of_x(home, mac)
              if mac_first
                with_copy(mac) { |copy| Burl::Notes.new(copy.db).set_body(note_of(copy, "Gamma").id, "mac edit") }
                pull_home(home, mac)
              end
              with_copy(lenovo) { |copy| Burl::Notes.new(copy.db).set_body(note_of(copy, "Gamma").id, "lenovo edit") }
              pull_home(home, lenovo)
              note_of(home, "Gamma").body.should contain("lenovo edit")
              Burl::Notes.new(home.db).set_body(note_of(home, "Alpha").id, "home edit")
              pull_copy(home, mac)
              copy_text(mac, "Alpha", "x.bin").should eq("only on the copy")
              pull_copy(home, lenovo)
              with_copy(mac) { |copy| Burl::Notes.new(copy.db).set_body(note_of(copy, "Gamma").id, "mac edit 2") }
              pull_home(home, mac)
              text_of(home, "Alpha", "x.bin").should eq("only on the copy")
              # The Lenovo drained home before home held x.bin when the Mac
              # had not drained first.
              copy_text(lenovo, "Alpha", "x.bin").should eq(mac_first ? "only on the copy" : nil)
              copy_text(mac, "Alpha", "x.bin").should eq("only on the copy")
            end
          end
        end
      end
    end

    # T2: the old drain is home's of the Lenovo, which attached z.bin. A
    # drain of the Mac, which lacks it too, is not agreement that z.bin is
    # gone: it comes home from the Lenovo afterwards (2026-12-09; under
    # "Keep it out" it stayed out), and the Lenovo keeps its own.
    it "brings the Lenovo's skipped z.bin home after a drain of the Mac" do
      with_test_db do |home|
        with_scratch_path do |mac|
          with_scratch_path do |lenovo|
            notes = Burl::Notes.new(home.db)
            notes.create(nil, "Alpha", body: "one")
            notes.create(nil, "Beta", body: "untouched")
            notes.create(nil, "Gamma", body: "g")
            home.save
            home.publish_snapshot_to(mac)
            home.publish_snapshot_to(lenovo)
            with_copy(lenovo) { |copy| attach(copy, "Beta", "z.bin", "only on the lenovo") }
            home.import_from!(lenovo)
            home.db.exec "DELETE FROM sqlar WHERE filename = 'z.bin'"
            home.merkle.touch!(note_of(home, "Beta").id)
            home.db.exec "UPDATE imports SET carried_attachments = 0"
            home.save
            with_copy(mac) { |copy| Burl::Notes.new(copy.db).set_body(note_of(copy, "Gamma").id, "mac edit") }
            pull_home(home, mac)
            with_copy(lenovo) { |copy| Burl::Notes.new(copy.db).set_body(note_of(copy, "Gamma").id, "lenovo edit") }
            pull_home(home, lenovo)
            note_of(home, "Gamma").body.should contain("lenovo edit")
            text_of(home, "Beta", "z.bin").should eq("only on the lenovo")
            Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home edit")
            pull_copy(home, lenovo)
            copy_text(lenovo, "Beta", "z.bin").should eq("only on the lenovo")
          end
        end
      end
    end
  end

  # Paul, 2026-11-05, "Always ask, never replace" (burl-support's S1 and
  # S2). A name an older drain skipped stays protected for good: a later
  # change to it on either side queues, even after a drain found the same
  # bytes on both of its sides, because a third notebook may hold other
  # bytes under it. An answered pair of files is not asked again.
  describe "a name an older drain skipped, for good" do
    # K1c: home attaches its own x.bin and the Lenovo, a fresh snapshot of
    # home, holds the same. Home's drain of the Lenovo saw both hold the
    # same bytes and cleared the record, and the Mac's drain of home then
    # replaced its only copy.
    # The Mac's x.bin arrives on home's first new drain of the Mac
    # (2026-12-09), and home then replaces it with its own.
    it "queues on the Mac after home and a third notebook agree on other bytes" do
      mac_pulls_after_a_third_notebook(tied: false) do |copy|
        note_of(copy, "Gamma").body.should eq("home edit")
        text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
        copy.pending_conflicts.map(&.attachment).should eq(["x.bin"])
      end
    end

    # Known fault: the base of two files is picked by time. Home's record of
    # having taken the Mac in is dropped, and the Mac's old line comes back
    # beside home's new one, with nothing asked.
    pending "does not bring an old line back when home's two writes share a millisecond" do
      mac_pulls_after_a_third_notebook(tied: true) do |copy|
        note_of(copy, "Gamma").body.should eq("home edit")
      end
    end

    # K7, the ADR's old remedy: Paul re-attached the Mac's x.bin at home by
    # hand. Since 2026-12-09 it arrives at home on its own. The Lenovo, which
    # home's other old drain skipped, holds its own x.bin, and its drain of
    # home replaced it.
    it "queues on the Lenovo after the Mac's skipped bytes arrive at home" do
      with_test_db do |home|
        with_scratch_path do |mac|
          with_scratch_path do |lenovo|
            three_notes(home)
            home.publish_snapshot_to(mac)
            home.publish_snapshot_to(lenovo)
            with_copy(mac) { |copy| attach(copy, "Alpha", "x.bin", "the mac's") }
            with_copy(lenovo) { |copy| attach(copy, "Alpha", "x.bin", "the lenovo's") }
            old_drain_of(home, mac, "x.bin")
            old_drain_of(home, lenovo, "x.bin")
            edit_gamma(mac, "mac edit")
            pull_home(home, mac)
            text_of(home, "Alpha", "x.bin").should eq("the mac's")
            edit_gamma(mac, "mac edit 2")
            pull_home(home, mac)
            Burl::Notes.new(home.db).set_body(note_of(home, "Gamma").id, "home edit")
            pull_copy(home, lenovo)
            with_copy(lenovo) do |copy|
              note_of(copy, "Gamma").body.should eq("home edit")
              text_of(copy, "Alpha", "x.bin").should eq("the lenovo's")
              copy.pending_conflicts.map(&.attachment).should eq(["x.bin"])
            end
          end
        end
      end
    end

    # K3 and K4: each side answers its own row, then they drain each other
    # three more times. The answered pair is not asked again, whichever way
    # round the two files now sit, and both files are still held.
    # The copy's x.bin arrives on home's first new drain (2026-12-09),
    # and home then replaces it with its own.
    {"Theirs" => Burl::Conflicts::Resolution::Theirs, "Mine" => Burl::Conflicts::Resolution::Mine}.each do |label, answer|
      it "does not ask again after both sides answer #{label}" do
        snapshot_fork(false) do |home, copy_path|
          old_drain_of_x(home, copy_path)
          edit_beta(copy_path, "copy edit 0")
          pull_home(home, copy_path)
          replace(home, "Alpha", "x.bin", "home's own")
          Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home edit 0")
          pull_copy(home, copy_path)
          edit_beta(copy_path, "copy edit 1")
          pull_home(home, copy_path)
          home.pending_conflicts.map(&.attachment).should eq(["x.bin"])
          with_copy(copy_path) do |copy|
            copy.pending_conflicts.map(&.attachment).should eq(["x.bin"])
            copy.pending_conflicts.each { |row| copy.resolve_conflict!(row.id, answer) }
          end
          home.pending_conflicts.each { |row| home.resolve_conflict!(row.id, answer) }
          3.times do |i|
            Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home edit #{i + 1}")
            pull_copy(home, copy_path)
            edit_beta(copy_path, "copy edit #{i + 2}")
            pull_home(home, copy_path)
          end
          note_of(home, "Beta").body.should eq("copy edit 4")
          home.pending_conflicts.should be_empty
          with_copy(copy_path) { |copy| copy.pending_conflicts.should be_empty }
          held = [text_of(home, "Alpha", "x.bin"), copy_text(copy_path, "Alpha", "x.bin")]
          held.sort_by!(&.to_s).should eq(["home's own", "only on the copy"])
        end
      end
    end

    # burl-support's K11: U5 with chunked files. A tree names a chunked
    # file by its digest alone, and home, which lacked it, could not name
    # it, so the record held "\0<digest>" and protected nothing called
    # x.bin: the copy's drain of home replaced its only copy. The name is
    # now read off whichever side holds those bytes. K11c, the same steps
    # embedded, is U5 above.
    # The copy's x.bin arrives on home's first new drain (2026-12-09),
    # and home then replaces it with its own.
    it "queues on the copy when the skipped file is chunked" do
      snapshot_fork(false) do |home, copy_path|
        with_copy(copy_path) do |copy|
          Burl::Attachments.new(copy.db).add_chunked(note_of(copy, "Alpha").id, "x.bin", "only on the copy".to_slice)
        end
        old_drain_of(home, copy_path, "x.bin")
        attachment?(home, "Alpha", "x.bin").should be_nil
        edit_beta(copy_path, "copy edit 0")
        pull_home(home, copy_path)
        text_of(home, "Alpha", "x.bin").should eq("only on the copy")
        replace(home, "Alpha", "x.bin", "home's own")
        Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home edit 0")
        pull_copy(home, copy_path)
        with_copy(copy_path) do |copy|
          note_of(copy, "Beta").body.should eq("home edit 0")
          text_of(copy, "Alpha", "x.bin").should eq("only on the copy")
          copy.pending_conflicts.map(&.attachment).should eq(["x.bin"])
          copy.db.query_one("SELECT skipped_attachments FROM imports ORDER BY rowid DESC LIMIT 1", as: String)
            .should contain(%("x.bin"))
        end
      end
    end

    # burl-support's K12e (plan 280 backlog, K12; re-run 2026-11-20): K11
    # with the same bytes also under `y.bin` on Alpha. The record used to
    # name a linked base entry by the side's FIRST row with its digest, so
    # it could name `y.bin` instead of the skipped `x.bin`, and `x.bin`
    # came home over the copy's only copy. Since ADR-0056 NH-1 (`831a7045`)
    # a large file is one file per digest with one name: a note can no
    # longer hold the same chunked bytes under two names (note_files'
    # UNIQUE (note_id, file_id, role) refuses it, measured), so K12e's
    # copy-side variant cannot be built, and in the home-side variant the
    # drain carries home's name to the copy's file, as NH-1 rules.
    # K12's AC still holds and is asserted: the skipped `x.bin` never comes
    # home while home holds its bytes as `y.bin` (one name per digest, so
    # nothing arrives), home's own later `x.bin` never replaces the copy's
    # file, the copy keeps those bytes, and the record names `x.bin`. Since
    # 2026-12-09 home's own `x.bin` arrives at the copy beside them: the
    # copy's bytes are under `y.bin` there, so the name is free.
    it "keeps a skipped chunked x.bin out of home, and its bytes on the copy, when home holds the same bytes as y.bin (K12e)" do
      snapshot_fork(false) do |home, copy_path|
        with_copy(copy_path) do |copy|
          Burl::Attachments.new(copy.db).add_chunked(note_of(copy, "Alpha").id, "x.bin", "the same bytes".to_slice)
        end
        Burl::Attachments.new(home.db).add_chunked(note_of(home, "Alpha").id, "y.bin", "the same bytes".to_slice)
        home.save
        old_drain_of(home, copy_path, "x.bin")
        attachment?(home, "Alpha", "x.bin").should be_nil
        edit_beta(copy_path, "copy edit 0")
        # Home already holds those bytes, so nothing arrives and the
        # preview counts no attachment (Paul, "Only what it changes").
        with_scratch_path do |snap|
          with_copy(copy_path) { |copy| copy.publish_snapshot_to(snap) }
          home.import_report(snap).attachment_count.should eq(0)
        end
        pull_home(home, copy_path)
        attachment?(home, "Alpha", "x.bin").should be_nil
        Burl::Attachments.new(home.db).add_chunked(note_of(home, "Alpha").id, "x.bin", "home's own".to_slice)
        Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home edit 0")
        pull_copy(home, copy_path)
        with_copy(copy_path) do |copy|
          note_of(copy, "Beta").body.should eq("home edit 0")
          alpha = note_of(copy, "Alpha").id
          names = copy.db.query_all("SELECT f.name_hint FROM note_files nf JOIN files f ON f.id = nf.file_id " \
                                    "WHERE nf.note_id = ?", alpha, as: String?)
          names.compact.sort.should eq(["x.bin", "y.bin"])
          text_of(copy, "Alpha", "y.bin").should eq("the same bytes")
          text_of(copy, "Alpha", "x.bin").should eq("home's own")
          copy.db.query_one("SELECT skipped_attachments FROM imports ORDER BY rowid DESC LIMIT 1", as: String)
            .should contain(%("x.bin"))
        end
      end
    end

    # An answer covers those two files only. After the copy kept its own,
    # either side changes its x.bin, and the copy is asked again. Home
    # attaches y.bin to Alpha both times: a drain reaches a note's
    # attachments only when theirs moved, and home's x.bin does not in the
    # second.
    # The copy's x.bin arrives on home's first new drain (2026-12-09),
    # and home then replaces it with its own.
    {"home" => true, "the copy" => false}.each do |who, home_changes|
      it "asks again when #{who} changes its file after an answer" do
        snapshot_fork(false) do |home, copy_path|
          old_drain_of_x(home, copy_path)
          edit_beta(copy_path, "copy edit 0")
          pull_home(home, copy_path)
          replace(home, "Alpha", "x.bin", "home's own")
          Burl::Notes.new(home.db).set_body(note_of(home, "Beta").id, "home edit 0")
          pull_copy(home, copy_path)
          with_copy(copy_path) do |copy|
            copy.pending_conflicts.map(&.attachment).should eq(["x.bin"])
            copy.pending_conflicts.each { |row| copy.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine) }
          end
          if home_changes
            replace(home, "Alpha", "x.bin", "a second file")
          else
            with_copy(copy_path) { |copy| replace(copy, "Alpha", "x.bin", "a second file") }
          end
          attach(home, "Alpha", "y.bin", "a neighbour")
          home.save
          pull_copy(home, copy_path)
          with_copy(copy_path) do |copy|
            text_of(copy, "Alpha", "y.bin").should eq("a neighbour")
            text_of(copy, "Alpha", "x.bin").should eq(home_changes ? "only on the copy" : "a second file")
            copy.pending_conflicts.map(&.attachment).should eq(["x.bin"])
          end
        end
      end
    end
  end

  describe "ruling 5: the preview counts what the drain changes and the bytes that arrive" do
    it "counts two arrivals and a removal, and sizes the arrivals" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) do |copy|
          attach(copy, "Alpha", "a.bin", "12345")
          attach(copy, "Beta", "b.bin", "1234567890")
          detach(copy, "Alpha", "keep.bin")
        end
        report = home.import_report(copy_path)
        report.attachment_count.should eq(3)
        report.attachment_bytes.should eq(15)
        report.empty?.should be_false
        # The dry run wrote nothing.
        attachment_rows(home).should eq(1)
      end
    end

    it "says the same two numbers in burl_merge_report, and names the file in burl_conflict_list" do
      fork_with_keep do |home, copy_path|
        with_copy(copy_path) do |copy|
          attach(copy, "Beta", "b.bin", "1234567890")
          replace(copy, "Alpha", "keep.bin", "theirs")
        end
        replace(home, "Alpha", "keep.bin", "mine")
        home.save
        tools = Burl::MCP::Tools.new(Burl::Notes.new(home.db), home)
        report = JSON.parse(tools.call("burl_merge_report", JSON.parse(%({"path":#{copy_path.to_json}}))))
        report["attachment_count"].should eq(1)
        report["attachment_bytes"].should eq(10)
        report["empty"].should be_false

        home.import_from!(copy_path)
        listed = JSON.parse(tools.call("burl_conflict_list", JSON.parse("{}")))["conflicts"].as_a.first
        listed["attachment"].should eq("keep.bin")
        listed["theirs_present"].should be_true
      end
    end

    it "makes an attachment-only drain not empty" do
      fork_with_alpha do |home, copy_path|
        with_copy(copy_path) { |copy| attach(copy, "Alpha", "new.bin", "x") }
        report = home.import_report(copy_path)
        report.notes.should be_empty
        report.blocks.should be_empty
        report.empty?.should be_false
      end
    end
  end

  it "marks the import as one that carried attachments" do
    fork_with_alpha do |home, copy_path|
      with_copy(copy_path) do |copy|
        Burl::Notes.new(copy.db).set_body(note_of(copy, "Beta").id, "edited")
      end
      home.import_from!(copy_path)
      home.db.scalar("SELECT carried_attachments FROM imports").should eq(1)
    end
  end
end
