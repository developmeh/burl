require "./spec_helper"

# WLOG-7 (plan 2320, ADR-0070 sections 2 and 4): a move, a delete and a
# restore made on a file a newer burl upgraded are kept in the write log,
# and a burl that can write replays them. A kept save or rename whose
# note went to Deleted, the Archive or was purged meanwhile is not
# dropped (coordinator's rulings, 2026-12-08):
# - in Deleted, it lands there;
# - archived, the lines it changed wait as "sent" conflicts and the lines
#   it added go in;
# - purged, its text becomes a new top-level note, titled by a kept
#   rename of it, else by its first non-empty line.
# A kept move of a note deleted since is dropped: the later deletion wins.

private def wlg_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

private def wlg_kinds(path : String) : Array(String)
  wlg_raw(path) { |raw| raw.query_all("SELECT kind FROM write_log ORDER BY seq", as: String) }
end

# A file with a "Folder" holding "Alpha" ("one\ntwo"), and "Beta" at the
# top. Yields its path and the three notes.
private def wlg_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    folder = notes.create(nil, "Folder", body: "a folder")
    alpha = notes.create(folder.id, "Alpha", body: "one\ntwo")
    beta = notes.create(nil, "Beta", body: "beta")
    db.save
    db.close
    yield path, folder, alpha, beta
  end
end

# The file is a newer burl's while the block runs (a table this build
# does not know), and this build's again after.
private def wlg_on_newer(path : String, &)
  db = Burl::Database.open(path)
  begin
    wlg_raw(path) { |raw| raw.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
  wlg_raw(path) { |raw| raw.exec "DROP TABLE from_a_newer_burl" }
end

private def wlg_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
end

private def wlg_pairs(notes : Burl::Notes, id : Int64) : Array({String?, String})
  notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
end

describe "a move, a delete, a restore, and a note gone or archived since (WLOG-7)" do
  describe "kept, and replayed" do
    it "keeps a move with its old place, and replay puts the note where it was moved" do
      wlg_file do |path, folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { notes.move(alpha.id, nil, "zz") }
          notes.find(alpha.id).not_nil!.parent_id.should eq(folder.id)
        end
        row = wlg_raw(path) do |raw|
          raw.query_one("SELECT kind, from_parent, from_sort_key, change FROM write_log", as: {String, String?, String?, String})
        end
        {row[0], row[1], row[2]}.should eq({"move", folder.stable_id, alpha.sort_key})
        Burl::WriteLog::Placed.from_json(row[3]).parent.should be_nil
        wlg_open(path) do |db, notes|
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes.find(alpha.id).not_nil!.parent_id.should be_nil
        end
      end
    end

    # Paul, REVIEW 2781 item 1: a kept move whose new parent was deleted
    # meanwhile is not made, as a waiting move is not; it used to put the
    # note at the top of the tree. write_log_not_moved_spec.cr has the rest.
    it "leaves a moved note where it was when its new parent was deleted meanwhile" do
      wlg_file do |path, folder, alpha, beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { notes.move(alpha.id, beta.id, "zz") }
        end
        wlg_open(path) do |db, notes|
          Burl::Deleted.trash!(notes, beta.id)
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes.find(alpha.id).not_nil!.parent_id.should eq(folder.id)
          wlg_kinds(path).should be_empty
        end
      end
    end

    # Plan 2623 (burl-coordinator, 2026-12-21): a kept move under a note
    # since put under the moved one would be a cycle. It raised out of the
    # replay, so every open of the file crashed, before the first frame.
    # The move is not made, the note stays where it is, and the entry
    # leaves the log. The window says why, word for word as for a waiting
    # move (Paul, REVIEW 2781 item 2; write_log_not_moved_spec.cr).
    it "does not make a kept move under a note since put under the moved one, and empties the log" do
      wlg_file do |path, folder, _alpha, beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { notes.move(folder.id, beta.id, "zz") }
        end
        wlg_open(path) do |db, notes|
          notes.move(beta.id, folder.id, notes.next_sort_key(folder.id))
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes.find(folder.id).not_nil!.parent_id.should be_nil
          notes.find(beta.id).not_nil!.parent_id.should eq(folder.id)
          wlg_kinds(path).should be_empty
        end
      end
    end

    it "drops a kept move of a note deleted since: the later deletion wins" do
      wlg_file do |path, _folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { notes.move(alpha.id, nil, "zz") }
        end
        wlg_open(path) do |db, notes|
          Burl::Deleted.trash!(notes, alpha.id)
          section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID)
          notes.find(alpha.id).not_nil!.parent_id.should eq(section)
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes.find(alpha.id).not_nil!.parent_id.should eq(section) # still in Deleted, not moved out
          wlg_kinds(path).should be_empty
        end
      end
    end

    it "keeps a delete with its old place, and replays it once" do
      wlg_file do |path, folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { Burl::Deleted.trash!(notes, alpha.id) }
          Burl::Deleted.deleted?(notes, alpha.id).should be_false
        end
        wlg_raw(path) { |raw| raw.query_one("SELECT from_parent FROM write_log", as: String?) }.should eq(folder.stable_id)
        wlg_open(path) do |db, notes|
          Burl::WriteLog.replay!(db.db).should eq(1)
          Burl::Deleted.deleted?(notes, alpha.id).should be_true
          Burl::WriteLog.replay!(db.db).should eq(0)
        end
      end
    end

    it "keeps a restore, and replay brings the note back from Deleted" do
      wlg_file do |path, folder, alpha, _beta|
        wlg_open(path) { |_db, notes| Burl::Deleted.trash!(notes, alpha.id) }
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { Burl::Deleted.restore!(notes, alpha.id) }
        end
        wlg_kinds(path).should eq(["restore"])
        wlg_open(path) do |db, notes|
          Burl::WriteLog.replay!(db.db).should eq(1)
          Burl::Deleted.deleted?(notes, alpha.id).should be_false
          notes.find(alpha.id).not_nil!.parent_id.should eq(folder.id)
        end
      end
    end

    it "keeps an undone delete as a restore, and replay brings the note back" do
      wlg_file do |path, _folder, alpha, _beta|
        trashed = nil.as(Burl::Deleted::Trashed?)
        wlg_open(path) { |_db, notes| trashed = Burl::Deleted.trash!(notes, alpha.id) }
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { Burl::Deleted.untrash!(notes, trashed.not_nil!) }
        end
        wlg_kinds(path).should eq(["restore"])
        wlg_open(path) do |db, notes|
          Burl::WriteLog.replay!(db.db).should eq(1)
          Burl::Deleted.deleted?(notes, alpha.id).should be_false
        end
      end
    end
  end

  describe "a save or rename whose note is gone or archived since" do
    it "lands a save to a note in Deleted there" do
      wlg_file do |path, _folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          read = notes.blocks.of(alpha.id)
          expect_raises(Burl::KeptInLog) { notes.merge_body(alpha.id, "ONE\ntwo", read) }
        end
        wlg_open(path) do |db, notes|
          Burl::Deleted.trash!(notes, alpha.id)
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes.find(alpha.id).not_nil!.body.should eq("ONE\ntwo")
          Burl::Deleted.deleted?(notes, alpha.id).should be_true
        end
      end
    end

    it "renames a note in Deleted there" do
      wlg_file do |path, _folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { notes.rename(alpha.id, "Renamed") }
        end
        wlg_open(path) do |db, notes|
          Burl::Deleted.trash!(notes, alpha.id)
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes.find(alpha.id).not_nil!.title.should eq("Renamed")
        end
      end
    end

    it "queues the lines a save changed in an archived note as sent, and adds the lines it added" do
      wlg_file do |path, _folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          read = notes.blocks.of(alpha.id)
          lines = [{read[0].stable_id.as(String?), "ONE"}, {read[1].stable_id.as(String?), "two"}, {nil.as(String?), "three"}]
          expect_raises(Burl::KeptInLog) { notes.merge_body_lines(alpha.id, lines, read, Burl::Blocks::Side::Mine) }
        end
        wlg_open(path) do |db, notes|
          first = notes.blocks.of(alpha.id)[0].stable_id
          Burl::Archive.archive!(notes, alpha.id)
          Burl::WriteLog.replay!(db.db).should eq(1)
          note = notes.find(alpha.id).not_nil!
          note.archived?.should be_true
          note.body.should eq("one\ntwo\nthree")
          queued = wlg_raw(path) do |raw|
            raw.query_all("SELECT block_stable_id, base_text, theirs_text, origin FROM write_conflicts WHERE resolved_at IS NULL",
              as: {String, String?, String, String})
          end
          queued.should eq([{first, "one", "ONE", "submitted"}])
          wlg_kinds(path).should be_empty
        end
      end
    end

    it "brings a purged note's kept save back as a new top-level note, titled by its first line" do
      wlg_file do |path, _folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { notes.set_body(alpha.id, "\n  First words  \nmore") }
        end
        wlg_open(path) do |db, notes|
          Burl::Deleted.trash!(notes, alpha.id)
          Burl::Deleted.purge!(notes, alpha.id)
          Burl::WriteLog.replay!(db.db).should eq(1)
          back = notes.all.find { |n| n.title == "First words" }.not_nil!
          back.parent_id.should be_nil
          back.body.should eq("\n  First words  \nmore")
          wlg_kinds(path).should be_empty
        end
      end
    end

    it "titles a purged note's kept save by a kept rename of it, whichever was kept first" do
      wlg_file do |path, _folder, alpha, _beta|
        wlg_on_newer(path) do |_db, notes|
          expect_raises(Burl::KeptInLog) { notes.rename(alpha.id, "Kept Title") }
          expect_raises(Burl::KeptInLog) { notes.set_body(alpha.id, "body words") }
        end
        wlg_open(path) do |db, notes|
          Burl::Deleted.trash!(notes, alpha.id)
          Burl::Deleted.purge!(notes, alpha.id)
          Burl::WriteLog.replay!(db.db)
          back = notes.all.find { |n| n.title == "Kept Title" }.not_nil!
          back.body.should eq("body words")
          wlg_kinds(path).should be_empty
        end
      end
    end
  end

  it "still refuses a write the log does not keep, with no entry" do
    wlg_file do |path, _folder, alpha, _beta|
      wlg_on_newer(path) do |_db, notes|
        expect_raises(Burl::UnknownSchemaRefused) do
          notes.annotate(alpha.id, notes.blocks.of(alpha.id).first.stable_id, "a remark")
        end
      end
      wlg_kinds(path).should be_empty
    end
  end
end
