require "./spec_helper"

# Plan 412, slice F2: importing a fork back. Every fork here is written by
# `Burl::Fork.write!` and drained with the import a person runs from
# *File > Import from a copy*, so these are F2's acceptance criteria run
# on the real writer and the real drain. `fork_base_spec.cr` proved the
# base on a hand-cut fork; this file is what a person meets.

private DEVICE = "fork-import-spec-device"

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def note_titled?(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |note| note.title == title }
end

private def block_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

private def edit(db : Burl::Database, title : String, text : String) : Nil
  Burl::Blocks.new(db.db).set_text(block_sid(db, title, 0), text)
end

# Home: Rules (with guidance) > Plan > Plan child, Second child. Plan links
# to Roadmap, which lives under Product, which the fork leaves out, as do
# Left out and Untouched.
private def seed(home : Burl::Database) : Nil
  notes = Burl::Notes.new(home.db)
  guidance = Burl::Guidance.new(home.db)
  rules = notes.create(nil, "Rules", body: "rules line")
  guidance.set(rules.id, ["never push"])
  guidance.accept!(rules.id)
  plan = notes.create(rules.id, "Plan", body: "plan line\nsee [[Roadmap]]")
  notes.create(plan.id, "Plan child", body: "child line")
  notes.create(plan.id, "Second child", body: "second line")
  product = notes.create(nil, "Product", body: "product line")
  notes.create(product.id, "Roadmap", body: "roadmap line")
  notes.create(nil, "Left out", body: "left line")
  notes.create(nil, "Untouched", body: "untouched line")
  home.save
end

# Home forks Plan with the dialog's starting boxes; the block gets home
# and the fork, open, and saves both before the import.
#
# After every example, home holds neither of the fork's own pins. Drains
# carry file settings since plan 1501 slice 3b, so this now holds by
# `FileSettings::COPY_LOCAL_KEYS`, not by absence (burl-support, F2a
# break pass, predicted the day it would otherwise break silently).
private def with_fork(&)
  with_test_db do |home|
    seed(home)
    with_scratch_path do |fork_path|
      Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
      fork = Burl::Database.open(fork_path)
      begin
        yield home, fork, fork_path
      ensure
        fork.close
      end
      home.db.scalar("SELECT count(*) FROM file_settings WHERE key IN ('fork_of', 'guidance_from_home', 'home_ids')").should eq(0)
    end
  end
end

private def save_both(home : Burl::Database, fork : Burl::Database) : Nil
  home.save
  fork.save
end

# Every note's title, parent title and body, to compare home before and
# after an import.
private def snapshot(db : Burl::Database, except : Array(String) = [] of String) : Array({String, String?, String})
  notes = Burl::Notes.new(db.db).all
  by_id = notes.index_by(&.id)
  notes.reject { |n| except.includes?(n.title) }
    .map { |n| {n.title, n.parent_id.try { |p| by_id[p].title }, n.body} }
    .sort_by { |(t, _, _)| t }
end

private def changed_titles(report : Burl::Import::Report) : Array(String)
  (report.notes.map(&.title) + report.blocks.map(&.note_title)).uniq.sort
end

describe "importing a fork back (plan 412, F2)" do
  it "lists exactly the fork's changes, and leaves home's edit and every note it did not carry alone" do
    with_fork do |home, fork, fork_path|
      edit(fork, "Plan", "plan line, edited in the fork")
      edit(fork, "Roadmap", "roadmap line, edited in the fork")
      Burl::Notes.new(fork.db).create(note_titled(fork, "Plan").id, "Made in the fork", body: "new")
      edit(home, "Left out", "left line, edited at home")
      save_both(home, fork)
      before = snapshot(home, except: ["Plan", "Roadmap"])

      report = home.import_report(fork_path)
      changed_titles(report).should eq(["Made in the fork", "Plan", "Roadmap"])
      report.notes.map { |c| {c.kind, c.title} }.should eq([{"created", "Made in the fork"}])
      report.conflict_count.should eq(0)

      home.import_from!(fork_path)
      snapshot(home, except: ["Plan", "Roadmap", "Made in the fork"]).should eq(before)
      note_titled(home, "Plan").body.lines.first.should eq("plan line, edited in the fork")
      note_titled(home, "Plan").parent_id.should eq(note_titled(home, "Rules").id)
      note_titled(home, "Roadmap").body.should eq("roadmap line, edited in the fork")
      note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Product").id)
      note_titled(home, "Made in the fork").parent_id.should eq(note_titled(home, "Plan").id)
      note_titled(home, "Left out").body.should eq("left line, edited at home")
    end
  end

  it "queues a line both sides edited, keeping home's" do
    with_fork do |home, fork, fork_path|
      edit(fork, "Plan child", "child line, the fork's")
      edit(home, "Plan child", "child line, home's")
      save_both(home, fork)

      home.import_report(fork_path).conflict_count.should eq(1)
      home.import_from!(fork_path)
      note_titled(home, "Plan child").body.should eq("child line, home's")
      Burl::Conflicts.pending(home).size.should eq(1)
    end
  end

  it "says there is nothing to do the second time" do
    with_fork do |home, fork, fork_path|
      edit(fork, "Plan child", "child line, the fork's")
      save_both(home, fork)
      home.import_from!(fork_path)

      home.import_report(fork_path).nothing_to_do.should be_true
      home.import_from!(fork_path).nothing_to_do.should be_true
    end
  end

  it "deletes a note the fork deleted, unless home edited it since" do
    with_fork do |home, fork, fork_path|
      fork_notes = Burl::Notes.new(fork.db)
      fork_notes.delete(note_titled(fork, "Second child").id)
      fork_notes.delete(note_titled(fork, "Plan child").id)
      edit(home, "Plan child", "child line, edited at home")
      save_both(home, fork)

      report = home.import_report(fork_path)
      report.notes.map { |c| {c.kind, c.title} }.should eq([{"deleted", "Second child"}])
      home.import_from!(fork_path)
      note_titled?(home, "Second child").should be_nil
      note_titled(home, "Plan child").body.should eq("child line, edited at home")
    end
  end

  # The AC's last deletion sentence. A linked note sits in the folder in
  # the fork's base and elsewhere at home, so home reads as having moved
  # it; this asks whether the fork's deletion still reaches it. Red on
  # `2dae1e75`: nothing is deleted and the preview has no row. Paul's
  # item 3, "Yes, as item 5 ruled", made it the rule (F2b,
  # `Import.unplace`; the rest of its arms are in fork_linked_spec).
  it "deletes the linked notes when the fork deletes the Linked from home folder" do
    with_fork do |home, fork, fork_path|
      Burl::Notes.new(fork.db).delete(note_titled(fork, Burl::Fork::LINKED_FOLDER).id)
      save_both(home, fork)

      report = home.import_report(fork_path)
      report.notes.map { |c| {c.kind, c.title} }.should eq([{"deleted", "Roadmap"}])
      home.import_from!(fork_path)
      note_titled?(home, "Roadmap").should be_nil
      note_titled?(home, "Product").should_not be_nil
    end
  end

  # The forked note sits at the top of the fork's base and under Rules at
  # home, the same mismatch as a linked note's; Paul's item 5 asks for the
  # deletion to reach home.
  it "deletes the forked note and its children when the fork deletes it" do
    with_fork do |home, fork, fork_path|
      Burl::Notes.new(fork.db).delete(note_titled(fork, "Plan").id)
      save_both(home, fork)

      report = home.import_report(fork_path)
      report.notes.map { |c| {c.kind, c.title} }.sort.should eq([{"deleted", "Plan"}, {"deleted", "Plan child"}, {"deleted", "Second child"}])
      home.import_from!(fork_path)
      note_titled?(home, "Plan").should be_nil
      note_titled?(home, "Rules").should_not be_nil
    end
  end

  # burl-support's F1 on F2a: the fork's own placement of the forked note
  # is as fork-local as the base's. A fork that files Plan under a note it
  # made must not move home's Plan out of Rules; on master this queued a
  # conflict, and with only home's side set aside it moved silently.
  it "keeps the forked note where home has it when the fork moves it under a note of its own" do
    with_fork do |home, fork, fork_path|
      notes = Burl::Notes.new(fork.db)
      folder = notes.create(nil, "Fork's own folder")
      notes.move(note_titled(fork, "Plan").id, folder.id, notes.next_sort_key(folder.id))
      save_both(home, fork)

      home.import_from!(fork_path)
      note_titled(home, "Plan").parent_id.should eq(note_titled(home, "Rules").id)
      note_titled(home, "Plan child").parent_id.should eq(note_titled(home, "Plan").id)
    end
  end

  # The same move when both sides also edited the note: both changes
  # stand, so the drain merges the note field by field from the objects,
  # and the fork's placement must not collide there either. The fork's
  # rename comes home, home's body edit stays, nothing is queued, and Plan
  # stays under Rules.
  it "keeps the forked note where home has it when both sides also edited it" do
    with_fork do |home, fork, fork_path|
      edit(home, "Plan", "plan line, edited at home")
      notes = Burl::Notes.new(fork.db)
      folder = notes.create(nil, "Fork's own folder")
      plan = note_titled(fork, "Plan")
      notes.rename(plan.id, "Plan, renamed in the fork")
      notes.move(plan.id, folder.id, notes.next_sort_key(folder.id))
      save_both(home, fork)

      home.import_from!(fork_path)
      plan = note_titled(home, "Plan, renamed in the fork")
      plan.parent_id.should eq(note_titled(home, "Rules").id)
      plan.body.should start_with("plan line, edited at home")
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  # The placement is set aside only where a fork put it, at the top of
  # the base. A whole-notebook copy that pins `fork_of` on a nested note
  # treats home's real move of that note as it would without the pin.
  # Since BUG DELETEOVERMOVE a move alone no longer beats the copy's
  # deletion (Paul, 2026-10-31: "Deletion wins"), so the note goes; the
  # gate's other arm, both sides changing the note, is the next example.
  it "deletes a note home only moved when the copy deletes it, even if pinned as forked" do
    with_test_db do |home|
      seed(home)
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::FileSettings.new(copy.db, copy.merkle).set!("fork_of", note_titled(copy, "Plan child").stable_id)
          Burl::Notes.new(copy.db).delete(note_titled(copy, "Plan child").id)
          copy.save
        ensure
          copy.close
        end
        notes = Burl::Notes.new(home.db)
        product = note_titled(home, "Product")
        notes.move(note_titled(home, "Plan child").id, product.id, notes.next_sort_key(product.id))
        note_titled(home, "Plan child").parent_id.should eq(product.id)
        home.save

        home.import_from!(copy_path)
        Burl::Notes.new(home.db).all.find { |n| n.title == "Plan child" }.should be_nil
      end
    end
  end

  # The same gate on the arm that merges from the objects: both sides
  # edited the pinned nested note and each moved it somewhere else, so the
  # parent is a real collision and is queued, as it would be without the
  # pin.
  it "still queues a real parent collision on a note the base does not have at its top, even if pinned as forked" do
    with_test_db do |home|
      seed(home)
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::FileSettings.new(copy.db, copy.merkle).set!("fork_of", note_titled(copy, "Plan child").stable_id)
          copy_notes = Burl::Notes.new(copy.db)
          left = note_titled(copy, "Left out")
          copy_notes.move(note_titled(copy, "Plan child").id, left.id, copy_notes.next_sort_key(left.id))
          edit(copy, "Plan child", "child line, edited in the copy")
          copy.save
        ensure
          copy.close
        end
        notes = Burl::Notes.new(home.db)
        product = note_titled(home, "Product")
        notes.move(note_titled(home, "Plan child").id, product.id, notes.next_sort_key(product.id))
        home.save

        home.import_from!(copy_path)
        Burl::Conflicts.pending(home).map(&.asked_fields).flatten.should contain("parent")
      end
    end
  end

  # The control for deleting the forked note: an edit home made to it
  # still beats the fork's deletion of it (item 5, "unless home edited it
  # meanwhile"). Its children stay with it, as they would from a copy: a
  # folder one side deleted and the other edited comes back whole (Paul,
  # 2026-10-31, "Whole folder comes back"; BUG RESURRECTSUBTREE).
  it "control: keeps the forked note and its children when home edited it, as a copy's drain would" do
    with_fork do |home, fork, fork_path|
      edit(home, "Plan", "plan line, edited at home")
      Burl::Notes.new(fork.db).delete(note_titled(fork, "Plan").id)
      save_both(home, fork)

      report = home.import_report(fork_path)
      report.notes.select(&.kind.==("deleted")).should be_empty
      report.notes.select(&.kind.==("kept")).map(&.title)
        .should eq(["Plan -- the fork deleted it; something under it changed here"])
      home.import_from!(fork_path)
      note_titled(home, "Plan").body.should start_with("plan line, edited at home")
      note_titled(home, "Plan").parent_id.should eq(note_titled(home, "Rules").id)
      note_titled(home, "Plan child").parent_id.should eq(note_titled(home, "Plan").id)
      note_titled(home, "Second child").parent_id.should eq(note_titled(home, "Plan").id)
    end
  end

  # A fork's base holds only what the fork carried, so a home note it
  # did not carry reads as added at home, and keeps the note the fork
  # deleted above it. The preview words that keep as F2b words a linked
  # note's (burl-support's break pass on RESURRECTSUBTREE, F1).
  it "says why it keeps a forked note with a home note under it the fork never saw" do
    with_fork do |home, fork, fork_path|
      Burl::Notes.new(home.db).create(note_titled(home, "Plan").id, "Made at home", body: "home")
      Burl::Notes.new(fork.db).delete(note_titled(fork, "Plan").id)
      save_both(home, fork)

      home.import_report(fork_path).notes.select(&.kind.==("kept")).map(&.title)
        .should eq(["Plan -- has notes under it the fork never saw"])
      home.import_from!(fork_path)
      note_titled(home, "Made at home").parent_id.should eq(note_titled(home, "Plan").id)
    end
  end

  it "lands an edit inside the folder where home keeps the note, and never brings the folder home" do
    with_fork do |home, fork, fork_path|
      edit(fork, "Roadmap", "roadmap line, edited in the fork")
      save_both(home, fork)

      home.import_from!(fork_path)
      note_titled(home, "Roadmap").body.should eq("roadmap line, edited in the fork")
      note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Product").id)
      note_titled?(home, Burl::Fork::LINKED_FOLDER).should be_nil
    end
  end

  # burl-support's break pass on F1: the base carries home's cascade
  # flattened onto Plan and a `guidance_from_home` pin. Diffed from it,
  # home's own guidance on Plan (none) reads as home's edit and the
  # missing pin as home's unpin. Neither may come back from the base.
  it "keeps home's guidance home's own, and pins nothing from the fork" do
    with_fork do |home, fork, fork_path|
      edit(fork, "Plan", "plan line, edited in the fork")
      save_both(home, fork)
      guidance = Burl::Guidance.new(home.db)
      plan_before = guidance.text(note_titled(home, "Plan").id)
      cascade_before = guidance.cascade(note_titled(home, "Plan").id).text

      home.import_from!(fork_path)
      guidance.text(note_titled(home, "Plan").id).should eq(plan_before)
      guidance.text(note_titled(home, "Rules").id).should eq("never push")
      guidance.cascade(note_titled(home, "Plan").id).text.should eq(cascade_before)
      home.db.scalar("SELECT count(*) FROM file_settings WHERE key IN ('guidance_from_home', 'fork_of', 'home_ids')").should eq(0)
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  # ADR-0040 §6, `COPY_LOCAL_KEYS`, in the direction that needs it: the
  # FORK drains HOME. The base is the fork's written tree, which holds both
  # pins; home holds neither; so merged per key it reads as "theirs
  # unpinned" and the fork would lose both, and with `guidance_from_home`
  # gone, its copy of home's guidance becomes editable. Measured with the
  # exclusion removed (plan 1501 slice 3b, 2026-11-18): the drain carried
  # 2 and the fork held no pin at all. Home draining the fork is safe
  # without the exclusion, because there the base holds the pins too.
  it "keeps the fork's own pins when the fork drains home, so home's guidance stays read-only in the fork" do
    with_fork do |home, fork, _fork_path|
      edit(home, "Left out", "left line, edited at home")
      save_both(home, fork)
      fork.import_from!(home.path).settings_carried.should eq(0)
      fork.db.query_all("SELECT key FROM file_settings ORDER BY key", as: String).should eq(["fork_of", "guidance_from_home", "home_ids"])
      expect_raises(Burl::ReadOnly::FromHomeRefused) do
        Burl::Guidance.new(fork.db).set(note_titled(fork, "Plan").id, ["loosened in the fork"])
      end
    end
  end

  # The same, when the fork's copy of home's guidance did change: a burl
  # older than F1 ignores `guidance_from_home` and lets it be edited.
  # Guidance from home does not drain back (Paul, 2026-10-11).
  it "never drains the fork's copy of home's guidance back, even edited" do
    with_fork do |home, fork, fork_path|
      top = note_titled(fork, "Plan")
      fork.db.exec("UPDATE guidance_blocks SET text = 'loosened in the fork' WHERE note_id = :id", top.id)
      fork.merkle.rebuild!
      save_both(home, fork)
      guidance = Burl::Guidance.new(home.db)
      plan_before = guidance.text(note_titled(home, "Plan").id)

      home.import_from!(fork_path)
      guidance.text(note_titled(home, "Plan").id).should eq(plan_before)
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  # The positive control for the two above: a carried note's own guidance
  # is editable in the fork (Paul, F1 review item 1) and does come home.
  it "control: brings home an edit to a carried child's own guidance" do
    with_fork do |home, fork, fork_path|
      Burl::Guidance.new(fork.db).set(note_titled(fork, "Plan child").id, ["child rule from the fork"])
      save_both(home, fork)

      home.import_from!(fork_path)
      Burl::Guidance.new(home.db).text(note_titled(home, "Plan child").id).should eq("child rule from the fork")
    end
  end

  # The fork-preview frame's two lines: "a fork of "Plan", 4 notes" and
  # "the 4 notes outside the fork are not touched". Home has eight notes;
  # the fork carried Plan, its two children and Roadmap, and the folder
  # is the fork's own, so it is not counted.
  it "names the forked note in the report, with the notes carried and left alone" do
    with_fork do |home, fork, fork_path|
      edit(fork, "Plan child", "child line, edited in the fork")
      save_both(home, fork)

      summary = home.import_report(fork_path).fork.not_nil!
      summary.note_title.should eq("Plan")
      summary.carried.should eq(4)
      summary.outside.should eq(4)
    end
  end

  # "Outside" is the notes a person sees at home: an archived note is not
  # one of them (burl-support's L2 on F2a). Untouched is archived at home
  # after the fork, so three are left outside, not four.
  it "counts only notes a person sees as outside the fork" do
    with_fork do |home, fork, fork_path|
      Burl::Notes.new(home.db).set_archived(note_titled(home, "Untouched").id, true)
      edit(fork, "Plan child", "child line, edited in the fork")
      save_both(home, fork)

      home.import_report(fork_path).fork.not_nil!.outside.should eq(3)
    end
  end

  it "control: a whole-notebook copy's report names no fork" do
    with_test_db do |home|
      seed(home)
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          edit(copy, "Plan child", "child line, edited in the copy")
          copy.save
        ensure
          copy.close
        end
        home.import_report(copy_path).fork.should be_nil
      end
    end
  end

  describe "offline: home moved on while the fork was away" do
    it "brings back whole a note home deleted while the fork edited it" do
      with_fork do |home, fork, fork_path|
        edit(fork, "Second child", "second line, edited in the fork")
        Burl::Notes.new(home.db).delete(note_titled(home, "Second child").id)
        save_both(home, fork)

        home.import_from!(fork_path)
        back = note_titled(home, "Second child")
        back.body.should eq("second line, edited in the fork")
        back.parent_id.should eq(note_titled(home, "Plan").id)
      end
    end

    # A note made inside a note home deleted brings that note back, with
    # the new note under it: adding to a folder is editing something in
    # it (Paul, 2026-10-31, "Whole folder comes back"; BUG
    # RESURRECTSUBTREE).
    it "brings back a note home deleted when the fork made a note under it" do
      with_fork do |home, fork, fork_path|
        Burl::Notes.new(fork.db).create(note_titled(fork, "Plan child").id, "Under the child", body: "new")
        Burl::Notes.new(home.db).delete(note_titled(home, "Plan child").id)
        save_both(home, fork)

        home.import_from!(fork_path)
        note_titled(home, "Plan child").parent_id.should eq(note_titled(home, "Plan").id)
        note_titled(home, "Under the child").parent_id.should eq(note_titled(home, "Plan child").id)
      end
    end
  end
end
