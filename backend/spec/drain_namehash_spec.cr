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
        copy.db.exec "UPDATE note_files SET filename = 'keynote.pdf'"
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

  # v44 (#418-b, plan 280): a third note holding the same bytes under its
  # own name is not one the rename reaches. In the copy, S1-2's rename
  # leaves it alone; home's drain renames A and B and does not count C
  # among the holders the copy must have renamed (NH1), so it settles
  # rather than queuing, and C keeps its name.
  it "arrives renamed for the notes that showed the old name, and a note with its own name keeps it" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      a = notes.create(nil, "A", body: "no links")
      b = notes.create(nil, "B", body: "no links")
      c = notes.create(nil, "C", body: "no links")
      {a.id => "talk.pdf", b.id => "talk.pdf", c.id => "kept.pdf"}.each do |id, name|
        notes.attachments.add_chunked(id, name, "pdf bytes".to_slice)
      end
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          copy_a = Burl::Notes.new(copy.db).attachments
          copy_a.rename(copy_a.list(a.id).first, "keynote.pdf")
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path)
        after = Burl::Notes.new(home.db)
        {a.id => "keynote.pdf", b.id => "keynote.pdf", c.id => "kept.pdf"}.each do |id, name|
          after.attachments.list(id).map(&.filename).should eq([name])
        end
        Burl::Conflicts.pending_count(home).should eq(0)
      end
    end
  end

  # REVIEW 2402's case (Paul, 2026-12-08: "each note keeps its own name"):
  # home's R holds the bytes as x.pdf, the copy adds note S with the same
  # bytes as y.pdf, and the drain brings S home. Before v44, S came home
  # showing x.pdf and y.pdf was dropped without a word.
  it "brings a new note home under its own name for bytes another note holds under another" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      r = notes.create(nil, "R", body: "no links")
      notes.attachments.add_chunked(r.id, "x.pdf", "pdf bytes".to_slice)
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          s = copy_notes.create(nil, "S", body: "no links")
          copy_notes.attachments.add_chunked(s.id, "y.pdf", "pdf bytes".to_slice)
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path)
        s_id = home.db.query_one("SELECT id FROM notes WHERE title = 'S'", as: Int64)
        dnh_names(home, r.id).should eq(["x.pdf"])
        dnh_names(home, s_id).should eq(["y.pdf"])
        home.db.query_one("SELECT count(*) FROM files", as: Int64).should eq(1)
        Burl::Conflicts.pending_count(home).should eq(0)
      end
    end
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
  db.db.exec "UPDATE note_files SET filename = ?", name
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

  it "queues both renames and keeps home's; keep-yours settles it, and theirs takes the copy's name (NH-2)" do
    # Predicted: both renamed differently, so one attachment conflict;
    # home keeps mine.pdf. Keep yours resolves it with the file still
    # there. Until NH-2 take theirs was refused here; now it renames the
    # file to theirs.pdf (the second pair below), one stored file either way.
    dnh_pair(->(h : Burl::Database, _id : Int64) { dnh_rename(h, "mine.pdf") },
      ->(c : Burl::Database, _id : Int64) { dnh_rename(c, "theirs.pdf") }) do |home, id|
      dnh_names(home, id).should eq(["mine.pdf"])
      rows = Burl::Conflicts.pending(home)
      rows.size.should eq(1)
      Burl::Conflicts.resolve!(home, rows.first.id, Burl::Conflicts::Resolution::Mine)
      Burl::Conflicts.pending(home).should be_empty
      dnh_names(home, id).should eq(["mine.pdf"])
      home.db.scalar("SELECT count(*) FROM files").should eq(1)
    end
    dnh_pair(->(h : Burl::Database, _id : Int64) { dnh_rename(h, "mine.pdf") },
      ->(c : Burl::Database, _id : Int64) { dnh_rename(c, "theirs.pdf") }) do |home, id|
      Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Theirs)
      Burl::Conflicts.pending(home).should be_empty
      dnh_names(home, id).should eq(["theirs.pdf"])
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

# ADR-0056 NH-2 (Paul, REVIEW 1538): the N1 row asks which name the file
# keeps. Home attaches the bytes as x.pdf to A (and B when `shared`), A's
# body linking it; the copy attaches them as y.pdf to A. Home drains, and
# the block gets home, the copy's path and A's and B's ids.
private def nh2_pair(shared : Bool, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    a = notes.create(nil, "A", format: "markdown", body: "see ![](x.pdf)")
    b = notes.create(nil, "B", body: "b")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        cid = Burl::Notes.new(copy.db).all.find! { |n| n.title == "A" }.id
        Burl::Notes.new(copy.db).attachments.add_chunked(cid, "y.pdf", "same bytes".to_slice)
      ensure
        copy.save
        copy.close
      end
      notes.attachments.add_chunked(a.id, "x.pdf", "same bytes".to_slice)
      notes.attachments.add_chunked(b.id, "x.pdf", "same bytes".to_slice) if shared
      home.save
      home.import_from!(copy_path).conflict_count.should eq(1)
      yield home, copy_path, a.id, b.id
    end
  end
end

describe "choosing which name a shared file keeps (ADR-0056 NH-2)" do
  it "names the notes the copy's name reaches, renames it in all of them with their links, and both copies agree after" do
    # Predicted: the choice lists A and B and one link (A's); Use renames
    # x.pdf to y.pdf in both and rewrites A's link; the row is resolved;
    # the copy's next drain from home and home's from the copy ask nothing,
    # and the copy keeps y.pdf.
    nh2_pair(shared: true) do |home, copy_path, a, b|
      row = Burl::Conflicts.pending(home).first
      choice = Burl::Conflicts.name_choice(home, row).not_nil!
      {choice.holders.sort, choice.links, choice.refused}.should eq({["A", "B"], 1, nil})
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
      {dnh_names(home, a), dnh_names(home, b)}.should eq({["y.pdf"], ["y.pdf"]})
      Burl::Notes.new(home.db).find(a).not_nil!.body.should eq("see ![](y.pdf)")
      Burl::Conflicts.pending(home).should be_empty
      home.merkle.consistent?.should be_true
      home.save
      copy = Burl::Database.open(copy_path)
      begin
        copy.import_from!(home.path).conflict_count.should eq(0)
        cid = Burl::Notes.new(copy.db).all.find! { |n| n.title == "A" }.id
        dnh_names(copy, cid).should eq(["y.pdf"])
        copy.save
      ensure
        copy.close
      end
      home.import_from!(copy_path).conflict_count.should eq(0)
    end
  end

  it "refuses the copy's name by S1-2's words when a note sharing the file is archived, and Keep yours still settles it" do
    # Predicted: B archived; the choice carries the refusal naming B and
    # "Move it out of the Archive"; Use raises the same and writes
    # nothing; Keep yours resolves the row, x.pdf everywhere.
    nh2_pair(shared: true) do |home, _copy_path, a, b|
      Burl::Archive.archive!(Burl::Notes.new(home.db), b)
      row = Burl::Conflicts.pending(home).first
      choice = Burl::Conflicts.name_choice(home, row).not_nil!
      choice.refused.should eq("\"B\" (note #{b}) also attaches it and is archived, so read-only. " \
                               "Move it out of the Archive to use the copy's name.")
      expect_raises(Burl::Conflicts::Refused, /Move it out of the Archive/) do
        Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
      end
      {dnh_names(home, a), dnh_names(home, b)}.should eq({["x.pdf"], ["x.pdf"]})
      Burl::Conflicts.pending(home).size.should eq(1)
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Mine)
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  # Plan 280 RENAMEDBOTHNIL (found as burl-support2's F1 on 4358687b): mine
  # renamed after the row was queued. Both sides were looked up by mine's
  # old name, live, so the row read with neither (`{nil, nil}`, pinned
  # here until this fix). They are now read by the bytes mine's object
  # recorded when the row was queued.
  it "keeps asking which name, under mine's new name, when mine's file was renamed since the row was queued" do
    # Predicted: mine shows z.pdf, theirs y.pdf, one digest; still a
    # same-file row, reaching A and B; Use renames z.pdf to y.pdf in both.
    nh2_pair(shared: true) do |home, _copy_path, a, b|
      att = Burl::Notes.new(home.db).attachments.list(a).find! { |x| x.filename == "x.pdf" }
      Burl::Notes.new(home.db).attachments.rename(att, "z.pdf")
      row = Burl::Conflicts.pending(home).first
      {row.attachment_mine.try(&.filename), row.attachment_theirs.try(&.filename)}.should eq({"z.pdf", "y.pdf"})
      Burl::Conflicts.same_file?(row).should be_true
      Burl::Conflicts.name_choice(home, row).not_nil!.holders.sort.should eq(["A", "B"])
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
      {dnh_names(home, a), dnh_names(home, b)}.should eq({["y.pdf"], ["y.pdf"]})
    end
  end

  # RENAMEDBOTHNIL on an ADR-0055 row (one name, different bytes): mine
  # renamed away from the queued name still shows, under its new name, and
  # Take theirs brings theirs' file in under the queued name beside it.
  it "shows a different-bytes row's renamed mine under its new name, and take-theirs lands beside it" do
    # Predicted: mine z.pdf (mine's bytes), theirs x.pdf (theirs' bytes);
    # Take theirs leaves A holding both z.pdf and x.pdf.
    dnh_pair(->(h : Burl::Database, id : Int64) { Burl::Notes.new(h.db).attachments.add_sqlar(id, "x.pdf", "mine".to_slice); nil },
      ->(c : Burl::Database, id : Int64) { Burl::Notes.new(c.db).attachments.add_sqlar(id, "x.pdf", "theirs".to_slice); nil },
      attach_first: false) do |home, id|
      att = Burl::Notes.new(home.db).attachments.list(id).find! { |x| x.filename == "x.pdf" }
      Burl::Notes.new(home.db).attachments.rename(att, "z.pdf")
      row = Burl::Conflicts.pending(home).first
      {row.attachment_mine.try(&.filename), row.attachment_theirs.try(&.filename)}.should eq({"z.pdf", "x.pdf"})
      Burl::Conflicts.same_file?(row).should be_false
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
      dnh_names(home, id).should eq(["x.pdf", "z.pdf"])
    end
  end

  # F1's sibling (Q1): a name already taken in a holder AND an archived
  # holder. The archived sentence would send the person to the Archive,
  # and after that Use would still refuse for a reason never shown.
  it "shows the verb's refusal, not the archived sentence, when the copy's name is also taken (Q1)" do
    # Predicted: A already holds another file named y.pdf, B is archived;
    # the choice names the taken name, not the Archive.
    nh2_pair(shared: true) do |home, _copy_path, a, b|
      Burl::Notes.new(home.db).attachments.add_sqlar(a, "y.pdf", "other".to_slice)
      Burl::Archive.archive!(Burl::Notes.new(home.db), b)
      row = Burl::Conflicts.pending(home).first
      refused = Burl::Conflicts.name_choice(home, row).not_nil!.refused.not_nil!
      refused.should contain("y.pdf")
      refused.should_not contain("Archive")
    end
  end

  # Q4: the note the row was queued on is gone. Predicted by the break pass:
  # Use drawn disabled with no reason. Measured instead: deleting the note
  # takes mine's side with it, so the row is no longer a same-file row and
  # the panel shows it as an ordinary attachment row (ADR-0055), as before
  # NH-2. `NAME_CHOICE_GONE` guards only a deletion between the two reads.
  it "stops treating the row as a name choice when the note it was queued on is deleted (Q4)" do
    nh2_pair(shared: true) do |home, _copy_path, a, _b|
      Burl::Notes.new(home.db).delete(a)
      row = Burl::Conflicts.pending(home).first
      {row.attachment_mine.nil?, row.attachment_theirs.try(&.filename)}.should eq({true, "y.pdf"})
      Burl::Conflicts.same_file?(row).should be_false
      Burl::Conflicts.name_choice(home, row).should be_nil
    end
  end

  it "offers no name choice on a row whose two sides are different files" do
    # Predicted: two different files under one name is ADR-0055's row, with
    # no name to choose.
    dnh_pair(->(h : Burl::Database, id : Int64) { Burl::Notes.new(h.db).attachments.add_chunked(id, "x.pdf", "mine".to_slice); nil },
      ->(c : Burl::Database, id : Int64) { Burl::Notes.new(c.db).attachments.add_chunked(id, "x.pdf", "theirs".to_slice); nil },
      attach_first: false) do |home, _id|
      row = Burl::Conflicts.pending(home).first
      Burl::Conflicts.same_file?(row).should be_false
      Burl::Conflicts.name_choice(home, row).should be_nil
    end
  end
end
