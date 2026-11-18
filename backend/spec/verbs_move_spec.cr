require "./spec_helper"

# Plan 430, S1-1's move (Paul, 2026-11-18: "make it a transclusion to the
# note at that line so the image still renders across"; mechanics approved
# by burl-coordinator). Each example's prediction is written beside it,
# before the first run.

private alias VmRow = {String, String, Bool, Array(String)}

private def vm_state(notes : Burl::Notes) : Hash(Int64, VmRow)
  notes.all.to_h { |n| {n.id, {n.title, n.body, n.archived?, notes.attachments.list(n.id).map(&.filename).sort!}} }
end

private def vm_args(json : String) : Burl::Verbs::Args
  Burl::Verbs::Args.new(JSON.parse(json))
end

private def vm_verb : Burl::Verbs::VerbForward
  Burl::Verbs.find("attachment.move").not_nil!
end

# Previews the move, runs it, and checks each body the preview predicted,
# with `<new line>` read as the id the run minted, is the body the run
# left. Returns the preview.
private def vm_preview_then_run(notes : Burl::Notes, json : String) : Burl::Verbs::Preview
  before = vm_state(notes)
  preview = vm_verb.preview(notes, vm_args(json))
  vm_state(notes).should eq(before)
  vm_verb.call(notes, vm_args(json))
  preview.changes.select { |c| c.field == "body" }.each do |c|
    after = notes.find(c.note_id).not_nil!.body
    minted = after.match(/::([0-9a-f]{32})[|\]]|#([0-9a-f]{32})\)/).try { |m| m[1]? || m[2]? }
    expected = c.after.not_nil!
    expected = expected.gsub("<new line>", minted) if minted
    after.should eq(expected)
  end
  preview
end

describe "attachment.move keeps the source's pictures drawing (plan 430, S1-1)" do
  it "appends a picture line to a target that has none, and embeds it in the source" do
    # Predicted: Album gains "![beach](shot.png)" as its own paragraph;
    # Trip's picture becomes an embed of that line, labelled with its alt.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "A day out.\n\n![beach](shot.png)")
      album = notes.create(nil, "Album", format: "markdown", body: "Photos")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      preview = vm_preview_then_run(notes, %({"note":#{trip.id},"file":"shot.png","to":#{album.id}}))
      line = notes.blocks.of(album.id).last
      line.text.should eq("![beach](shot.png)")
      notes.find(album.id).not_nil!.body.should eq("Photos\n\n![beach](shot.png)")
      notes.find(trip.id).not_nil!.body.should eq("A day out.\n\n![[Album::#{line.stable_id}|beach]]")
      preview.unpredicted.should eq(["the id of the line appended to note #{album.id}, written <new line> here"])
      preview.changes.select { |c| c.field == "line" }.map { |c| {c.note_id, c.line, c.after} }.should eq([
        {trip.id, 2, "![[Album::<new line>|beach]]"},
        {album.id, 1, ""}, {album.id, 2, "![beach](shot.png)"},
      ])
      notes.attachments.list(album.id).map(&.filename).should eq(["shot.png"])
    end
  end

  it "points at a target line already showing the file, appending nothing" do
    # Predicted: Album's line 1 shows shot.png alone (it resolves once the
    # file arrives), so Trip's embed names it and Album is unchanged.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "![](shot.png)")
      album = notes.create(nil, "Album", format: "markdown", body: "Look: ![x](shot.png) here\n![](shot.png)")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      preview = vm_preview_then_run(notes, %({"note":#{trip.id},"file":"shot.png","to":#{album.id}}))
      line = notes.blocks.of(album.id)[1]
      notes.find(trip.id).not_nil!.body.should eq("![[Album::#{line.stable_id}]]")
      notes.find(album.id).not_nil!.body.should eq("Look: ![x](shot.png) here\n![](shot.png)")
      preview.unpredicted.should be_empty
    end
  end

  it "points a link and a reference definition at the line, as burl:// links" do
    # Predicted: the chip and the definition become burl://note/<Album>#<line>;
    # the picture inside a sentence becomes an embed (a citation).
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown",
        body: "See [the shot](shot.png) and ![](shot.png) too.\n\n[r]: shot.png\n\n[again][r]")
      album = notes.create(nil, "Album", format: "markdown", body: "")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      vm_preview_then_run(notes, %({"note":#{trip.id},"file":"shot.png","to":#{album.id}}))
      line = notes.blocks.of(album.id).last.stable_id
      link = "burl://note/#{album.stable_id}##{line}"
      notes.find(album.id).not_nil!.body.should eq("![](shot.png)")
      notes.find(trip.id).not_nil!.body.should eq(
        "See [the shot](#{link}) and ![[Album::#{line}]] too.\n\n[r]: #{link}\n\n[again][r]")
    end
  end

  it "leaves the source's text when the target is not markdown, naming each line, and still moves" do
    # Predicted: Log is plain, so its line could not draw the picture:
    # Trip keeps its text, kept names line 0 and why, the file moves.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "![](shot.png)")
      log = notes.create(nil, "Log", format: "plain", body: "entries")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      preview = vm_preview_then_run(notes, %({"note":#{trip.id},"file":"shot.png","to":#{log.id}}))
      preview.kept.size.should eq(1)
      preview.kept.first.should contain("is not markdown")
      notes.find(trip.id).not_nil!.body.should eq("![](shot.png)")
      notes.find(log.id).not_nil!.body.should eq("entries")
      notes.attachments.list(log.id).map(&.filename).should eq(["shot.png"])
    end
  end

  it "refuses a move it cannot rewrite safely, and the appended line is rolled back with it" do
    # Predicted: the two-line label cannot be located (S1-1's known
    # refusal), so preview and run refuse, and Album has no appended line:
    # the run wrote it in the same window and the refusal rolled it back.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "[a\nb](\nshot.png)")
      album = notes.create(nil, "Album", format: "markdown", body: "Photos")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      before = vm_state(notes)
      json = %({"note":#{trip.id},"file":"shot.png","to":#{album.id}})
      expect_raises(Burl::Verbs::Refused, "cannot rewrite safely, so nothing was moved") { vm_verb.preview(notes, vm_args(json)) }
      expect_raises(Burl::Verbs::Refused, "cannot rewrite safely, so nothing was moved") { vm_verb.call(notes, vm_args(json)) }
      vm_state(notes).should eq(before)
    end
  end

  it "takes the move back: the file, the source's text and the appended line" do
    # Predicted: undo restores both bodies under their own ids and the
    # file on Trip; the root is as before.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "Intro\n![beach](shot.png)")
      album = notes.create(nil, "Album", format: "markdown", body: "Photos")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      ids = {trip.id => notes.blocks.of(trip.id).map(&.stable_id), album.id => notes.blocks.of(album.id).map(&.stable_id)}
      root, before = db.merkle.root_hash, vm_state(notes)
      done = vm_verb.run(notes, vm_args(%({"note":#{trip.id},"file":"shot.png","to":#{album.id}})))
      vm_state(notes).should_not eq(before)
      vm_verb.undo(notes, JSON.parse(done.undo.to_json))
      vm_state(notes).should eq(before)
      db.merkle.root_hash.should eq(root)
      ids.each { |id, was| notes.blocks.of(id).map(&.stable_id).should eq(was) }
    end
  end

  # burl-support's break pass on fcf1d550, one example per finding.
  it "refuses a picture written by reference, or inside a link, which cannot become an embed (M1, M3)" do
    # Predicted: before the fix the first went blank (its definition
    # pointed at burl://) and the second became an embed inside a label;
    # now both refuse, naming why, and nothing changes.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      album = notes.create(nil, "Album", format: "markdown", body: "Photos")
      {"![a][r]\n\n[r]: shot.png", "[![](shot.png)](shot.png)"}.each do |body|
        trip = notes.create(nil, "Trip", format: "markdown", body: body)
        notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
        before = vm_state(notes)
        json = %({"note":#{trip.id},"file":"shot.png","to":#{album.id}})
        message = "written by reference (![a][r]) or sits inside a link"
        expect_raises(Burl::Verbs::Refused, message) { vm_verb.preview(notes, vm_args(json)) }
        expect_raises(Burl::Verbs::Refused, message) { vm_verb.call(notes, vm_args(json)) }
        vm_state(notes).should eq(before)
      end
    end
  end

  it "never points the embed at a definition line in the target (M2)" do
    # Predicted: the target shows the file only by reference, whose
    # destination is on a definition line that draws nothing, so the move
    # appends a picture line and the embed points at that, not line 2.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "![a](shot.png)")
      album = notes.create(nil, "Album", format: "markdown", body: "![p][r]\n\n[r]: shot.png")
      notes.attachments.add_sqlar(trip.id, "shot.png", "png".to_slice)
      vm_preview_then_run(notes, %({"note":#{trip.id},"file":"shot.png","to":#{album.id}}))
      line = notes.blocks.of(album.id).last
      line.text.should eq("![a](shot.png)")
      notes.find(trip.id).not_nil!.body.should eq("![[Album::#{line.stable_id}|a]]")
    end
  end
end
