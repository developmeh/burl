require "./spec_helper"

# ADR-0056 NH-1: a large file renamed in a copy, drained home. Written
# FIRST and run on hash-only code (tags and hash in, no rename
# recognition in the drain), as burl-coordinator required.
#
# Predicted before the first run, on hash-only code: a file only one note
# holds arrives renamed (the record drain_attachment_rename_spec kept went
# red on hash-only code: the drain deletes the old row, the orphaned
# `files` row is collected, and the add stores one under theirs' name);
# a file two notes share does NOT, because the `files` row is never
# orphaned, so the add reuses it with home's name.

private def dnh_drain(shared : Bool) : Array({String, Array(String)})
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    a = notes.create(nil, "A", body: "no links")
    b = notes.create(nil, "B", body: "no links")
    notes.attachments.add_chunked(a.id, "talk.pdf", "pdf bytes".to_slice)
    notes.attachments.add_chunked(b.id, "talk.pdf", "pdf bytes".to_slice) if shared
    home.save
    result = nil.as(Array({String, Array(String)})?)
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        # The copy's rename, as S1-2's rename-everywhere leaves it: the one
        # shared name, and every holder rehashed.
        copy.db.exec "UPDATE files SET name_hint = 'keynote.pdf'"
        held = copy.db.query_all("SELECT DISTINCT note_id FROM note_files", as: Int64)
        held.each { |id| copy.merkle.touch!(id) }
      ensure
        copy.save
        copy.close
      end
      home.import_from!(copy_path)
      after = Burl::Notes.new(home.db)
      ids = shared ? [a.id, b.id] : [a.id]
      result = ids.map { |id| {after.find(id).not_nil!.title, after.attachments.list(id).map(&.filename)} }
    end
    result.not_nil!
  end
end

describe "a large file renamed in a copy, drained home (ADR-0056 NH-1)" do
  it "arrives renamed when one note holds it" do
    dnh_drain(false).should eq([{"A", ["keynote.pdf"]}])
  end

  it "arrives renamed for every note when two notes share it" do
    dnh_drain(true).should eq([{"A", ["keynote.pdf"]}, {"B", ["keynote.pdf"]}])
  end
end

# Home and a published copy, each with note A holding talk.pdf; `home_side`
# and `copy_side` change each before the drain. Returns A's names at home,
# and the open conflict rows.
private def dnh_pair(home_side : Proc(Burl::Database, Int64, Nil), copy_side : Proc(Burl::Database, Int64, Nil),
                     attach_first : Bool = true, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    a = notes.create(nil, "A", body: "no links")
    notes.attachments.add_chunked(a.id, "talk.pdf", "pdf bytes".to_slice) if attach_first
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_side.call(copy, a.id)
      ensure
        copy.save
        copy.close
      end
      home_side.call(home, a.id)
      home.import_from!(copy_path)
      yield home, a.id
    end
  end
end

private def dnh_rename(db : Burl::Database, name : String) : Nil
  db.db.exec "UPDATE files SET name_hint = ?", name
  db.db.query_all("SELECT DISTINCT note_id FROM note_files", as: Int64).each { |id| db.merkle.touch!(id) }
end

private def dnh_names(db : Burl::Database, id : Int64) : Array(String)
  Burl::Notes.new(db.db).attachments.list(id).map(&.filename)
end

describe "a large file named differently on the two sides (ADR-0056 NH-1)" do
  it "keeps home's own rename when the copy changed the note's attachments otherwise (D1b)" do
    # Predicted: the base names it talk.pdf, home renamed it, theirs did
    # not but added a picture to the same note (so the drain reads its
    # attachments): home's name stands, the picture arrives, and nothing
    # is queued.
    dnh_pair(->(h : Burl::Database, _id : Int64) { dnh_rename(h, "mine.pdf") },
      ->(c : Burl::Database, id : Int64) { Burl::Notes.new(c.db).attachments.add_sqlar(id, "pic.png", "png".to_slice); nil }) do |home, id|
      dnh_names(home, id).sort.should eq(["mine.pdf", "pic.png"])
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  it "queues both renames, keeps home's, and refuses take-theirs until NH-2 while keep-yours works" do
    # Predicted: both renamed differently, so one attachment conflict;
    # home keeps mine.pdf; take theirs is refused by its sentence; keep
    # yours resolves it and the file is still there.
    dnh_pair(->(h : Burl::Database, _id : Int64) { dnh_rename(h, "mine.pdf") },
      ->(c : Burl::Database, _id : Int64) { dnh_rename(c, "theirs.pdf") }) do |home, id|
      dnh_names(home, id).should eq(["mine.pdf"])
      rows = Burl::Conflicts.pending(home)
      rows.size.should eq(1)
      expect_raises(Burl::Conflicts::Refused) { Burl::Conflicts.resolve!(home, rows.first.id, Burl::Conflicts::Resolution::Theirs) }
      Burl::Conflicts.resolve!(home, rows.first.id, Burl::Conflicts::Resolution::Mine)
      Burl::Conflicts.pending(home).should be_empty
      dnh_names(home, id).should eq(["mine.pdf"])
      home.db.scalar("SELECT count(*) FROM files").should eq(1)
    end
  end

  it "queues the same bytes attached under two names in two copies (Paul's N1), keeping home's" do
    # Predicted: no base entry; home has x.pdf, the copy y.pdf; one
    # conflict, home keeps x.pdf, where today the copy's name dropped
    # silently.
    dnh_pair(->(h : Burl::Database, id : Int64) { Burl::Notes.new(h.db).attachments.add_chunked(id, "x.pdf", "same bytes".to_slice); nil },
      ->(c : Burl::Database, id : Int64) { Burl::Notes.new(c.db).attachments.add_chunked(id, "y.pdf", "same bytes".to_slice); nil },
      attach_first: false) do |home, id|
      dnh_names(home, id).should eq(["x.pdf"])
      Burl::Conflicts.pending(home).size.should eq(1)
      # The row names each side by its own name, one digest (the resolver
      # showed theirs under mine's name before; burl-coordinator, 2026-11-18).
      row = Burl::Conflicts.pending(home).first
      {row.attachment_mine.not_nil!.filename, row.attachment_theirs.not_nil!.filename}.should eq({"x.pdf", "y.pdf"})
      row.attachment_mine.not_nil!.digest.should eq(row.attachment_theirs.not_nil!.digest)
    end
  end

  # burl-support's break pass on 771f9eb7.
  it "queues theirs' rename when home has a holder the copy does not, whose link would break (NH1)" do
    # Predicted: C shares the file at home only and links to talk.pdf; the
    # copy renamed it for its holders. Applying the rename would leave C's
    # link naming a file no longer called that, so it is queued, home
    # keeps talk.pdf, and C's link still resolves.
    dnh_pair(->(h : Burl::Database, _id : Int64) {
      n = Burl::Notes.new(h.db)
      c = n.create(nil, "C", format: "markdown", body: "[deck](talk.pdf)")
      n.attachments.add_chunked(c.id, "talk.pdf", "pdf bytes".to_slice)
      nil
    }, ->(c : Burl::Database, _id : Int64) { dnh_rename(c, "keynote.pdf") }) do |home, id|
      dnh_names(home, id).should eq(["talk.pdf"])
      c = Burl::Notes.new(home.db).all.find! { |n| n.title == "C" }
      dnh_names(home, c.id).should eq(["talk.pdf"])
      Burl::Conflicts.pending(home).size.should eq(1)
    end
  end

  it "queues theirs' rename when a holder already has an attachment by the new name (NH2)" do
    # Predicted: home's A gained a small keynote.pdf; the rename would give
    # A two attachments of that name, so it is queued and home keeps both
    # as they were.
    dnh_pair(->(h : Burl::Database, id : Int64) { Burl::Notes.new(h.db).attachments.add_sqlar(id, "keynote.pdf", "small".to_slice); nil },
      ->(c : Burl::Database, _id : Int64) { dnh_rename(c, "keynote.pdf") }) do |home, id|
      dnh_names(home, id).sort.should eq(["keynote.pdf", "talk.pdf"])
      Burl::Conflicts.pending(home).size.should eq(1)
    end
  end
end

describe "Import.base_attachments names a large file in a base (ADR-0056 decision 4)" do
  it "takes the base's own name, borrows only an agreed one, and never mine's alone" do
    # Predicted: named base -> its name; unnamed base with both sides
    # agreeing -> that name; unnamed with the sides disagreeing -> the
    # digest placeholder, which matches no row.
    entry = ->(name : String?) { Burl::Merkle::LinkedEntry.new("d1", "embedded", nil, name) }
    row = ->(name : String) { Burl::Import::AttachmentRow.new(name, Burl::Attachment::Kind::Chunked, "d1", 1_i64, nil, true) }
    base = ->(name : String?) {
      Burl::Merkle::NoteObject.new("h", "sid", nil, "k", "T", "markdown", nil, nil, nil, false,
        [] of String, [] of String, Burl::Merkle::Attached.new([] of Burl::Merkle::FileEntry, [entry.call(name)], [] of Burl::Merkle::ShortcutEntry))
    }
    Burl::Import.base_attachments(base.call("b.pdf"), [row.call("x.pdf")]).first.filename.should eq("b.pdf")
    Burl::Import.base_attachments(base.call(nil), [row.call("x.pdf"), row.call("x.pdf")]).first.filename.should eq("x.pdf")
    Burl::Import.base_attachments(base.call(nil), [row.call("x.pdf"), row.call("y.pdf")]).first.filename.should eq("\0d1")
  end
end

# 1c meets NH-1 (burl-coordinator): a template copy makes a large-file
# sharer, one `files` row, which is exactly what a rename renames
# everywhere and what NH-1's pre-check reads.
private def dnh_template_copy(db : Burl::Database, template : Int64, under : Int64) : Int64
  args = Burl::Verbs::Args.new(JSON.parse(%({"title":"Copy","parent":#{under},"template":#{template}})))
  Burl::Verbs.find("note.from_template").not_nil!.call(Burl::Notes.new(db.db), args)
end

describe "a template copy's shared large file, renamed in a copy and drained (1c with NH-1)" do
  it "renames it for the template and its copy when both were in the copy" do
    # Predicted: the copy holds both notes, renames the one file, and the
    # drain renames it at home for both: the pre-check passes.
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      template = notes.create(nil, "Template", body: "no links")
      notes.attachments.add_chunked(template.id, "talk.pdf", "pdf bytes".to_slice)
      made = dnh_template_copy(home, template.id, template.id)
      home.db.scalar("SELECT count(*) FROM files").should eq(1)
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          dnh_rename(copy, "keynote.pdf")
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path)
        {template.id, made}.each { |id| dnh_names(home, id).should eq(["keynote.pdf"]) }
        Burl::Conflicts.pending(home).should be_empty
      end
    end
  end

  it "queues it when home made the template copy after the base, a holder the copy lacks (NH1)" do
    # Predicted: home's copy shares the file but is not in the copy, so
    # renaming everywhere would leave its links behind: queued, and both
    # home notes keep talk.pdf.
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      template = notes.create(nil, "Template", body: "no links")
      notes.attachments.add_chunked(template.id, "talk.pdf", "pdf bytes".to_slice)
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        made = dnh_template_copy(home, template.id, template.id)
        copy = Burl::Database.open(copy_path)
        begin
          dnh_rename(copy, "keynote.pdf")
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path)
        {template.id, made}.each { |id| dnh_names(home, id).should eq(["talk.pdf"]) }
        Burl::Conflicts.pending(home).size.should eq(1)
      end
    end
  end
end
