require "./spec_helper"

# A move a newer burl kept in the write log, replayed when the notebook
# opens, follows the window queue's rules for a move that cannot land
# (Paul, REVIEW 2781 item 1, 2026-12-21: "As a waiting move does since
# REVIEW 2768"): the note, then the parent, gone, in Deleted or in the
# Archive since, or the parent now under the note, and the move is not
# made, the note stays where the notebook has it, and the entry leaves the
# log. Why is kept, with both titles, for the window to say once
# (`WriteLog.take_not_moved`, item 2: "The waiting move's line, word for
# word").

private alias WlnmWhy = Burl::WriteQueue::NotMoved::Why

private def wlnm_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

private def wlnm_entries(path : String) : Int64
  wlnm_raw(path) { |raw| raw.scalar("SELECT count(*) FROM write_log").as(Int64) }
end

# A file with a "Folder" holding "Alpha", and "Beta" at the top. Yields its
# path and the three notes.
private def wlnm_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    folder = notes.create(nil, "Folder", body: "a folder")
    alpha = notes.create(folder.id, "Alpha", body: "one")
    beta = notes.create(nil, "Beta", body: "beta")
    db.save
    db.close
    yield path, folder, alpha, beta
  end
end

# Keeps one move of `id` under `parent_id` in the write log, as a newer
# burl's file makes this build do.
private def wlnm_keep_move(path : String, id : Int64, parent_id : Int64?) : Nil
  db = Burl::Database.open(path)
  begin
    wlnm_raw(path) { |raw| raw.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
    notes = Burl::Notes.new(db.db)
    expect_raises(Burl::KeptInLog) { notes.move(id, parent_id, "zz") }
  ensure
    db.close
  end
  wlnm_raw(path) { |raw| raw.exec "DROP TABLE from_a_newer_burl" }
end

private def wlnm_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
end

private def wlnm_purge!(notes : Burl::Notes, id : Int64) : Nil
  Burl::Deleted.trash!(notes, id)
  Burl::Deleted.purge!(notes, id)
end

describe "a kept move the notebook cannot take when it opens (WLOG-7, REVIEW 2781)" do
  it "does not make a move under a parent deleted since, and says why with both titles" do
    wlnm_file do |path, folder, alpha, beta|
      wlnm_keep_move(path, alpha.id, beta.id)
      wlnm_open(path) do |db, notes|
        Burl::Deleted.trash!(notes, beta.id)
        Burl::WriteLog.replay!(db.db).should eq(1)
        # Left in Folder, where the notebook has it: not put at the top.
        notes.find(alpha.id).not_nil!.parent_id.should eq(folder.id)
        wlnm_entries(path).should eq(0)
        Burl::WriteLog.take_not_moved(db.db).should eq([
          Burl::WriteQueue::NotMoved.new(alpha.stable_id, WlnmWhy::ParentDeleted, beta.stable_id, "Alpha", "Beta"),
        ])
      end
    end
  end

  it "does not make a move under a parent archived since, which used to wait in the log for good" do
    wlnm_file do |path, folder, _alpha, beta|
      wlnm_keep_move(path, beta.id, folder.id)
      wlnm_open(path) do |db, notes|
        Burl::Archive.archive!(notes, folder.id)
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(beta.id).not_nil!.parent_id.should be_nil
        wlnm_entries(path).should eq(0)
        Burl::WriteLog.take_not_moved(db.db).map(&.why).should eq([WlnmWhy::ParentArchived])
      end
    end
  end

  it "does not move a note deleted, archived or gone since, nor under a parent gone or now under it" do
    {
      WlnmWhy::Deleted     => ->(notes : Burl::Notes, alpha : Burl::Note, _beta : Burl::Note) { Burl::Deleted.trash!(notes, alpha.id); nil },
      WlnmWhy::Archived    => ->(notes : Burl::Notes, alpha : Burl::Note, _beta : Burl::Note) { Burl::Archive.archive!(notes, alpha.id); nil },
      WlnmWhy::Gone        => ->(notes : Burl::Notes, alpha : Burl::Note, _beta : Burl::Note) { wlnm_purge!(notes, alpha.id); nil },
      WlnmWhy::ParentGone  => ->(notes : Burl::Notes, _alpha : Burl::Note, beta : Burl::Note) { wlnm_purge!(notes, beta.id); nil },
      WlnmWhy::ParentUnder => ->(notes : Burl::Notes, alpha : Burl::Note, beta : Burl::Note) { notes.move(beta.id, alpha.id, notes.next_sort_key(alpha.id)); nil },
    }.each do |why, since|
      wlnm_file do |path, _folder, alpha, beta|
        wlnm_keep_move(path, alpha.id, beta.id)
        wlnm_open(path) do |db, notes|
          since.call(notes, alpha, beta)
          before = notes.find(alpha.id).try(&.parent_id)
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes.find(alpha.id).try(&.parent_id).should eq(before)
          wlnm_entries(path).should eq(0)
          Burl::WriteLog.take_not_moved(db.db).map(&.why).should eq([why])
        end
      end
    end
  end

  it "makes a kept move of an archived note out of the Archive, as the window's queue does" do
    wlnm_file do |path, _folder, alpha, _beta|
      wlnm_open(path) { |_db, notes| Burl::Archive.archive!(notes, alpha.id) }
      wlnm_keep_move(path, alpha.id, nil)
      wlnm_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(alpha.id).not_nil!.parent_id.should be_nil
        Burl::WriteLog.take_not_moved(db.db).should be_empty
      end
    end
  end

  it "says nothing for a note a later kept move did move" do
    wlnm_file do |path, folder, _alpha, beta|
      wlnm_keep_move(path, beta.id, folder.id)
      wlnm_keep_move(path, beta.id, nil)
      wlnm_open(path) do |db, notes|
        Burl::Deleted.trash!(notes, folder.id)
        Burl::WriteLog.replay!(db.db).should eq(2)
        notes.find(beta.id).not_nil!.parent_id.should be_nil
        Burl::WriteLog.take_not_moved(db.db).should be_empty
      end
    end
  end

  it "hands what it did not move over once" do
    wlnm_file do |path, folder, _alpha, beta|
      wlnm_keep_move(path, beta.id, folder.id)
      wlnm_open(path) do |db, notes|
        Burl::Deleted.trash!(notes, folder.id)
        Burl::WriteLog.replay!(db.db)
        Burl::WriteLog.take_not_moved(db.db).size.should eq(1)
        Burl::WriteLog.take_not_moved(db.db).should be_empty
      end
    end
  end
end
