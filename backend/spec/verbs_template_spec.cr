require "./spec_helper"

# Plan 430, slice 1c: note.from_template (Paul, 2026-11-18, S1-3 "Any
# note, with placeholders"; T-1 code copied as written; T-2 links follow
# the copy; T-3 attachments come along, a large file shared). Each
# example's prediction is written beside it, before the first run.

private def vt_args(json : String) : Burl::Verbs::Args
  Burl::Verbs::Args.new(JSON.parse(json))
end

private def vt_verb : Burl::Verbs::VerbForward
  Burl::Verbs.find("note.from_template").not_nil!
end

private def vt_on(day : String, &)
  was = Burl::Verbs::NoteFromTemplate.clock
  Burl::Verbs::NoteFromTemplate.clock = -> { Time.parse(day, "%Y-%m-%d", Time::Location.local) }
  begin
    yield
  ensure
    Burl::Verbs::NoteFromTemplate.clock = was
  end
end

private def vt_kids(notes : Burl::Notes, id : Int64) : Array(Burl::Note)
  notes.children(id)
end

describe "note.from_template (plan 430, slice 1c)" do
  it "copies a note and its children, filling {today}, {yesterday} and {title}, and the preview says so" do
    # Predicted: "Todo {today}" becomes "Todo 2026-11-18" under Days, a
    # todo.txt copy with both lines filled; its child "Notes for {title}"
    # becomes "Notes for Todo 2026-11-18" with yesterday's date; the
    # template is unchanged; the preview lists the two notes by path.
    vt_on("2026-11-18") do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        days = notes.create(nil, "Days")
        template = notes.create(nil, "Daily todo", format: "todotxt", body: "(A) Review {today}\nCall about {title}")
        notes.create(template.id, "Notes for {title}", body: "Written {yesterday}")
        json = %({"title":"Todo {today}","parent":#{days.id},"template":#{template.id}})
        preview = vt_verb.preview(notes, vt_args(json))
        preview.changes.map { |c| {c.field, c.before, c.after} }.should eq([
          {"created", "Todo 2026-11-18", "(A) Review 2026-11-18\nCall about Todo 2026-11-18"},
          {"created", "Todo 2026-11-18 > Notes for Todo 2026-11-18", "Written 2026-11-17"},
        ])
        made = vt_verb.call(notes, vt_args(json))
        copy = notes.find(made).not_nil!
        {copy.title, copy.format, copy.body, copy.parent_id}.should eq(
          {"Todo 2026-11-18", "todotxt", "(A) Review 2026-11-18\nCall about Todo 2026-11-18", days.id})
        kid = vt_kids(notes, made).first
        {kid.title, kid.body}.should eq({"Notes for Todo 2026-11-18", "Written 2026-11-17"})
        notes.find(template.id).not_nil!.body.should eq("(A) Review {today}\nCall about {title}")
        db.merkle.consistent?.should be_true
      end
    end
  end

  it "copies a placeholder inside code as written (T-1), and an unknown one as written" do
    # Predicted: only the prose {today} is filled.
    vt_on("2026-11-18") do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = "Date {today}\n```\n{today}\n```\nand `{title}` here {nope}, ``a `{today}` b``"
        template = notes.create(nil, "T", body: body)
        made = vt_verb.call(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
        notes.find(made).not_nil!.body.should eq(body.sub("Date {today}", "Date 2026-11-18"))
      end
    end
  end

  it "points the copy's links and embeds at the copy's own notes and lines (T-2)" do
    # Predicted: A's [[B]] and [[T]] bind to B's and T's copies, B's embed
    # of A's first line names the copy's first line, and [[Elsewhere]],
    # outside the template, is left as it was.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      elsewhere = notes.create(nil, "Elsewhere")
      template = notes.create(nil, "T")
      a = notes.create(template.id, "A", body: "see [[B]] and [[T]] and [[Elsewhere]]")
      line = notes.blocks.of(a.id).first.stable_id
      notes.create(template.id, "B", body: "![[A::#{line}]]")
      made = vt_verb.call(notes, vt_args(%({"title":"T2","parent":#{elsewhere.id},"template":#{template.id}})))
      copy = notes.find(made).not_nil!
      ca, cb = vt_kids(notes, made)
      refs = Burl::WikiLinks.extract(ca.body)
      refs.map(&.id).should eq([cb.stable_id, copy.stable_id, elsewhere.stable_id])
      Burl::WikiLinks.extract(cb.body).first.id.should eq(notes.blocks.of(ca.id).first.stable_id)
      Burl::WikiLinks.extract(notes.find(a.id).not_nil!.body).map(&.id).should_not contain(cb.stable_id)
    end
  end

  it "brings each note's attachments along, a large file as ONE shared row (T-3)" do
    # Predicted: the copy lists the same three names; talk.pdf is still
    # one `files` row, now attached to both notes, which is the sharer
    # set a large file's rename (S1-2, ADR-0056) renames everywhere.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      template = notes.create(nil, "T", body: "![](shot.png)")
      a = notes.attachments
      a.add_sqlar(template.id, "shot.png", "png".to_slice)
      a.add_chunked(template.id, "talk.pdf", "pdf bytes".to_slice)
      a.add_shortcut(template.id, "/tmp/burl-spec-elsewhere.mov", "clip.mov")
      made = vt_verb.call(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
      a.list(made).map(&.filename).sort.should eq(["clip.mov", "shot.png", "talk.pdf"])
      db.db.scalar("SELECT count(*) FROM files").should eq(1)
      file = a.list(made).find! { |x| x.filename == "talk.pdf" }.file_id
      db.db.scalar("SELECT count(*) FROM note_files WHERE file_id = ?", file).should eq(2)
      a.open_bytes(a.list(made).find! { |x| x.filename == "shot.png" }).should eq("png".to_slice)
      db.merkle.consistent?.should be_true
    end
  end

  it "copies a template under itself as it stood, once" do
    # Predicted: the copy is the template's last child, and holds the
    # template's one original child, not a copy of itself.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      template = notes.create(nil, "T")
      notes.create(template.id, "Kid")
      made = vt_verb.call(notes, vt_args(%({"title":"Again","parent":#{template.id},"template":#{template.id}})))
      vt_kids(notes, template.id).map(&.title).should eq(["Kid", "Again"])
      vt_kids(notes, made).map(&.title).should eq(["Kid"])
    end
  end

  it "takes the copy back whole, attachments and all, and refuses an undo after the copy is edited" do
    # Predicted: undo leaves the root hash and the note count as before;
    # an undo after an edit to the copy refuses and changes nothing.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      template = notes.create(nil, "T", body: "x")
      notes.create(template.id, "Kid", body: "y")
      notes.attachments.add_chunked(template.id, "talk.pdf", "pdf".to_slice)
      root, count = db.merkle.root_hash, notes.all.size
      done = vt_verb.run(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
      vt_verb.undo(notes, JSON.parse(done.undo.to_json))
      {db.merkle.root_hash, notes.all.size}.should eq({root, count})
      db.db.scalar("SELECT count(*) FROM note_files").should eq(1)
      again = vt_verb.run(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
      notes.append_body(again.note, "edited")
      expect_raises(Burl::Verbs::Refused, "changed since the run wrote it") do
        vt_verb.undo(notes, JSON.parse(again.undo.to_json))
      end
      notes.find(again.note).should_not be_nil
    end
  end

  it "refuses an archived parent and an empty title, writing nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      template = notes.create(nil, "T")
      shelf = notes.create(nil, "Shelf")
      Burl::Archive.archive!(notes, shelf.id)
      count = notes.all.size
      {
        %({"title":"C","parent":#{shelf.id},"template":#{template.id}})     => "is archived",
        %({"title":"  ","parent":#{template.id},"template":#{template.id}}) => "needs a title",
      }.each do |json, message|
        expect_raises(Burl::Verbs::Refused, message) { vt_verb.preview(notes, vt_args(json)) }
        expect_raises(Burl::Verbs::Refused, message) { vt_verb.call(notes, vt_args(json)) }
      end
      notes.all.size.should eq(count)
    end
  end

  # burl-support's break pass on 2c2244be, one example per finding.
  it "copies a large file held in two roles, and a small file and a link sharing a name (T1, T2)" do
    # Predicted: before the fix the second row of each refused the whole
    # copy; now the copy holds both roles of talk.pdf and both shot.png.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      template = notes.create(nil, "T")
      a = notes.attachments
      talk = a.add_chunked(template.id, "talk.pdf", "pdf bytes".to_slice)
      db.db.exec "INSERT INTO note_files (note_id, file_id, role, filename) VALUES (?, ?, 'cover', 'talk.pdf')", template.id, talk.file_id
      a.add_sqlar(template.id, "shot.png", "png".to_slice)
      a.add_shortcut(template.id, "/tmp/burl-spec-elsewhere.png", "shot.png")
      made = vt_verb.call(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
      db.db.scalar("SELECT count(*) FROM note_files WHERE note_id = ?", made).should eq(2)
      a.list(made).map { |x| {x.filename, x.kind.to_s} }.sort.should eq(
        [{"shot.png", "Shortcut"}, {"shot.png", "Sqlar"}, {"talk.pdf", "Chunked"}, {"talk.pdf", "Chunked"}])
    end
  end

  it "lets the parser say what is code: an indented block, a fence in a quote, an info-string closer, a span over two lines (T3)" do
    # Predicted: none of the four placeholders in code is filled; the one
    # in prose after the info-string line (still inside the fence) is not
    # filled either, and the prose ones are.
    vt_on("2026-11-18") do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = "Top {today}\n\n    indented {today}\n\n> ```\n> quoted {today}\n> ```\n\n```\n" \
               "fenced {today}\n```python\nstill code {today}\n```\n\nspan `a\n{today}` end {today}"
        template = notes.create(nil, "T", body: body)
        made = vt_verb.call(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
        expected = body.sub("Top {today}", "Top 2026-11-18").sub("` end {today}", "` end 2026-11-18")
        notes.find(made).not_nil!.body.should eq(expected)
      end
    end
  end

  it "keeps a title from closing or binding a [[link]] it is filled into (T4)" do
    # Predicted: a title ending in ::<32 hex>, or ::::<32 hex>, stays one
    # UNBOUND link (every run of colons is flattened); a title holding ]] stays one link with the ]]
    # dropped. Unfixed, the first reads as bound and the second splits.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      template = notes.create(nil, "T", body: "See [[{title}]] for {title}")
      {"N::0123456789abcdef0123456789abcdef", "N::::0123456789abcdef0123456789abcdef", "a]]b"}.each do |title|
        made = vt_verb.call(notes, vt_args(%({"title":#{title.to_json},"parent":#{template.id},"template":#{template.id}})))
        copy = notes.find(made).not_nil!
        refs = Burl::WikiLinks.extract(copy.body)
        refs.size.should eq(1)
        refs.first.id.should be_nil
        copy.body.should end_with("]] for #{copy.title}")
      end
    end
  end

  it "takes the copy back after an unrelated child is added under the same parent (T5)" do
    # Predicted: before the fix the undo refused, because the parent's
    # hash changed; now it deletes the copy and leaves the other child.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      days = notes.create(nil, "Days")
      template = notes.create(nil, "T", body: "x")
      done = vt_verb.run(notes, vt_args(%({"title":"C","parent":#{days.id},"template":#{template.id}})))
      other = notes.create(days.id, "Other")
      vt_verb.undo(notes, JSON.parse(done.undo.to_json))
      vt_kids(notes, days.id).map(&.id).should eq([other.id])
    end
  end

  it "fills around private-use characters a template already holds (M1)" do
    # Predicted: the template's own U+E000 0 U+E001 survives untouched and
    # {today} is filled; before the fix the fill wrote into those glyphs.
    vt_on("2026-11-18") do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        glyphs = "\u{E000}0\u{E001}"
        template = notes.create(nil, "T", body: "icon #{glyphs} on {today}")
        made = vt_verb.call(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
        notes.find(made).not_nil!.body.should eq("icon #{glyphs} on 2026-11-18")
      end
    end
  end

  # Plan 430 slice 6's dependency: the run's date, not the clock.
  it "fills one date across a run that spans midnight, from _run_today (slice 6)" do
    # Predicted: the clock reads 2026-11-19 for the second step, but both
    # steps carry the run's _run_today 2026-11-18, so both copies say the
    # 18th and yesterday the 17th.
    days = ["2026-11-18", "2026-11-19"]
    calls = 0
    was = Burl::Verbs::NoteFromTemplate.clock
    Burl::Verbs::NoteFromTemplate.clock = -> {
      Time.parse(days[{calls, 1}.min], "%Y-%m-%d", Time::Location.local).tap { calls += 1 }
    }
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        template = notes.create(nil, "T", body: "Day {today}, after {yesterday}")
        made = 2.times.map do
          vt_verb.call(notes, vt_args(%({"title":"C {today}","parent":#{template.id},"template":#{template.id},"_run_today":"2026-11-18"})))
        end.to_a
        made.map { |id| {notes.find(id).not_nil!.title, notes.find(id).not_nil!.body} }.should eq(
          [{"C 2026-11-18", "Day 2026-11-18, after 2026-11-17"}] * 2)
      end
    ensure
      Burl::Verbs::NoteFromTemplate.clock = was
    end
  end

  it "uses the clock without _run_today, and refuses a malformed one, writing nothing" do
    # Predicted: no _run_today -> the clock's day; "2026-02-30", "18/11/2026"
    # and a number are each refused by the sentence, and nothing is made.
    vt_on("2026-11-18") do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        template = notes.create(nil, "T", body: "{today}")
        made = vt_verb.call(notes, vt_args(%({"title":"C","parent":#{template.id},"template":#{template.id}})))
        notes.find(made).not_nil!.body.should eq("2026-11-18")
        count = notes.all.size
        ["\"2026-02-30\"", "\"18/11/2026\"", "20261118"].each do |bad|
          json = %({"title":"C","parent":#{template.id},"template":#{template.id},"_run_today":#{bad}})
          expect_raises(Burl::Verbs::Refused, "_run_today must be a date written YYYY-MM-DD") { vt_verb.call(notes, vt_args(json)) }
        end
        notes.all.size.should eq(count)
      end
    end
  end
end

# Predicted: a recipe answers no question, whatever a template says
# (burl-coordinator, 2026-12-22; note 2898). A person's own copy is as the
# template is, and a recipe copies a question nobody has answered.
describe "a template with a question in it" do
  it "is copied by a recipe only while no option is ticked" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      asks = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No"
      template = notes.create(nil, "Review").id
      page = notes.create(template, "Page", format: "markdown", body: asks.sub("[ ] Yes", "[x] Yes")).id
      home = notes.create(nil, "Home").id
      by_hand = %({"title":"By hand","parent":#{home},"template":#{template}})
      by_recipe = %({"title":"By recipe","parent":#{home},"template":#{template},"_run_today":"2026-12-22"})
      reason = "Page would have the question \"Ship it?\" answered, and a recipe does not answer a question"
      expect_raises(Burl::Verbs::Refused, reason) { vt_verb.preview(notes, vt_args(by_recipe)) }
      expect_raises(Burl::Verbs::Refused, reason) { vt_verb.run(notes, vt_args(by_recipe)) }
      vt_verb.run(notes, vt_args(by_hand))
      vt_kids(notes, home).map(&.title).should eq ["By hand"]
      notes.set_body(page, asks)
      vt_verb.run(notes, vt_args(by_recipe))
      vt_kids(notes, home).map(&.title).should eq ["By hand", "By recipe"]
    end
  end
end
