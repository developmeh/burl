require "./spec_helper"

# #450 (plan 280 backlog): `Import::Result` carries `Report`'s counts --
# notes, blocks, attachments -- described by the same `describe_pass` at
# the same points, so preview-versus-applied can compare more than
# conflicts. With no write in between, a drain's counts are its
# preview's; a write that lands in between shows as a difference.

private def rc_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def rc_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "untouched")
      notes.create(nil, "Gamma", body: "g1\ng2")
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

# Line `index` of the note retyped in place, every line keeping its id --
# an edit, not the delete-and-add a whole-body `set_body` makes of it.
private def rc_set_line(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  note = rc_note(db, title)
  ids = [] of String
  db.db.query("SELECT stable_id FROM blocks WHERE note_id = ? ORDER BY ordinal", note.id) do |rs|
    rs.each { ids << rs.read(String) }
  end
  texts = note.body.split("\n")
  texts[index] = text
  Burl::Notes.new(db.db).set_body_lines(note.id, ids.zip(texts).map { |sid, t| {sid.as(String?), t} })
end

# Theirs: a line of Alpha edited, a note created, Gamma renamed, a
# 10-byte attachment added. `alpha_line` is what theirs writes on line 2.
private def rc_edit_copy(copy_path : String, alpha_line : String = "TWO") : Nil
  copy = Burl::Database.open(copy_path)
  begin
    n = Burl::Notes.new(copy.db)
    alpha = rc_note(copy, "Alpha")
    rc_set_line(copy, "Alpha", 1, alpha_line)
    n.create(nil, "Delta", body: "d1")
    n.rename(rc_note(copy, "Gamma").id, "Gamma renamed")
    Burl::Attachments.new(copy.db).add(alpha.id, "new.bin", "0123456789".to_slice)
    copy.save
  ensure
    copy.close
  end
end

private def rc_counts(report : Burl::Import::Report) : {Int32, Int32, Int32, Int64, Int32}
  {report.notes.size, report.block_change_count, report.attachment_count, report.attachment_bytes, report.conflict_count}
end

private def rc_counts(result : Burl::Import::Result) : {Int32, Int32, Int32, Int64, Int32}
  {result.note_count, result.block_count, result.attachment_count, result.attachment_bytes, result.conflict_count}
end

describe "Import::Result's counts against the preview's (#450)" do
  it "equals the preview's counts for a drain nothing came between" do
    rc_fork do |home, copy_path|
      rc_edit_copy(copy_path)
      # Mine edits another line of Alpha, so the merge is clean.
      rc_set_line(home, "Alpha", 2, "THREE")
      report = home.import_report(copy_path)
      # Predicted: Delta created and Gamma renamed (2 notes); Alpha's
      # line 2 (1 block; Delta's line arrives with it); 1 attachment of
      # 10 bytes; no conflict.
      rc_counts(report).should eq({2, 1, 1, 10_i64, 0})
      result = Burl::Import.apply!(home, copy_path)
      rc_counts(result).should eq(rc_counts(report))
    end
  end

  it "equals the preview's counts for a drain that queues a conflict" do
    rc_fork do |home, copy_path|
      rc_edit_copy(copy_path, alpha_line: "theirs")
      rc_set_line(home, "Alpha", 1, "mine")
      report = home.import_report(copy_path)
      # Predicted: the same 2 notes; Alpha's line 2 is a conflict row,
      # not a change (mine stands); 1 attachment; 1 conflict.
      rc_counts(report).should eq({2, 1, 1, 10_i64, 1})
      result = Burl::Import.apply!(home, copy_path)
      rc_counts(result).should eq(rc_counts(report))
    end
  end

  it "differs from the preview when a write lands between them" do
    rc_fork do |home, copy_path|
      rc_edit_copy(copy_path)
      report = home.import_report(copy_path)
      rc_counts(report)[0].should eq(2)
      # After the preview, mine makes theirs' rename itself: the drain
      # then has no rename to make, so it touches one note, not two.
      Burl::Notes.new(home.db).rename(rc_note(home, "Gamma").id, "Gamma renamed")
      result = Burl::Import.apply!(home, copy_path)
      result.note_count.should eq(1)
      result.block_count.should eq(report.block_change_count)
    end
  end
end
