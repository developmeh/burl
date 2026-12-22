require "./spec_helper"
require "../src/burl/mcp"

# Plan 285's read-only slice: an archived note takes only what Paul's
# allow-list names (2026-10-06), and no new note is made inside the
# Archive. Measured on master before `Burl::ReadOnly` existed: every one
# of these writes landed.
#
# Each refusal is asserted on the note's HASH, not on one column: a
# refused write that moved anything at all -- a block, a binding, a
# guidance row, an attachment -- moves the hash, so "the hash did not
# move" is the property "nothing was written" means.

private def archived_fixture(db : Burl::Database) : {Burl::Notes, Burl::Note, Burl::Note}
  notes = Burl::Notes.new(db.db)
  stale = notes.create(nil, "Retired handoff", body: "- [ ] an archived task\n\n| a | b |\n|---|---|\n| one | two |")
  live = notes.create(nil, "Current", body: "still live")
  Burl::Archive.archive!(notes, stale.id)
  # Setup control: the transition happened, so a refusal below is about
  # an archived note and not about a note that merely exists.
  notes.find(stale.id).not_nil!.archived?.should be_true
  {notes, notes.find(stale.id).not_nil!, live}
end

private MENTION = "see [[Plan of the year]] and [[Ghost]]"

private def deleted_mention(db : Burl::Database) : {Burl::Notes, Burl::Note, Int64, Int64}
  notes = Burl::Notes.new(db.db)
  ghost = notes.create(nil, "Ghost")
  folder = notes.create(nil, "Old folder")
  put_away = notes.create(folder.id, "Old mention", body: MENTION)
  live = notes.create(nil, "New mention", body: MENTION)
  Burl::Deleted.trash!(notes, folder.id)
  # Setup control: neither text is bound yet, so a make or a rename has a
  # link to bind in each.
  [put_away, live].each { |note| notes.find(note.id).not_nil!.body.should eq(MENTION) }
  notes.find(put_away.id).not_nil!.deleted?.should be_true
  {notes, ghost, put_away.id, live.id}
end

private def hash_of(notes : Burl::Notes, id : Int64) : String?
  notes.find_with_hash(id).try(&.[1])
end

private def refuses_without_writing(notes : Burl::Notes, id : Int64, &)
  before = hash_of(notes, id)
  before.should_not be_nil
  expect_raises(Burl::ReadOnly::Refused) { yield }
  hash_of(notes, id).should eq(before)
end

describe Burl::ReadOnly do
  # The allow-list is a decision about every kind of write, so it is
  # asserted as a whole: a `Write` added later fails here until somebody
  # puts it on one side or the other.
  it "allows exactly Paul's list on an archived note and refuses the rest" do
    allowed = Burl::ReadOnly::Write.values.select { |w| Burl::ReadOnly.allowed_on_archived?(w) }
    allowed.map(&.to_s).sort!.should eq(%w(Delete Format Icon MoveOut RemoveAttachment View))
    refused = Burl::ReadOnly::Write.values.reject { |w| Burl::ReadOnly.allowed_on_archived?(w) }
    refused.map(&.to_s).sort!.should eq(%w(Attach Body Guidance MoveWithin Rename))
  end

  describe "a refused write to an archived note writes nothing" do
    it "refuses the body, by every body writer" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        refuses_without_writing(notes, stale.id) { notes.set_body(stale.id, "rewritten") }
        refuses_without_writing(notes, stale.id) { notes.append_body(stale.id, "more") }
        refuses_without_writing(notes, stale.id) { notes.set_body_lines(stale.id, [{nil.as(String?), "x"}]) }
        refuses_without_writing(notes, stale.id) do
          # Same line count as the base: since BODYIDSHIFT a body of another
          # length is refused for that reason first, before the archive's.
          base = Burl::Blocks.new(db.db).of(stale.id)
          notes.merge_body(stale.id, Burl::Blocks.join(base.map(&.text).tap { |t| t[0] = "merged" }), base)
        end
        refuses_without_writing(notes, stale.id) { notes.set_rich_spans(stale.id, "[]") }
      end
    end

    it "refuses a task tick, which reaches the body through TaskWrite" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        chores = notes.create(nil, "Chores", "(A) Call Mom\n", format: "todotxt")
        Burl::Archive.archive!(notes, chores.id)
        task = Burl::Tasks.new(db.db).of(chores.id).first
        refuses_without_writing(notes, chores.id) do
          Burl::TaskWrite.new(notes).complete(Burl::LineAddress.of(task), true, "2026-10-06")
        end
      end
    end

    it "refuses guidance, a rename, an attach and a move inside the Archive" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        refuses_without_writing(notes, stale.id) { Burl::Guidance.new(db.db).set(stale.id, ["a rule"]) }
        refuses_without_writing(notes, stale.id) { notes.rename(stale.id, "Renamed") }
        refuses_without_writing(notes, stale.id) do
          Burl::Attachments.new(db.db).add(stale.id, "late.txt", "late".to_slice, "text/plain")
        end
        section = notes.archive_section!
        refuses_without_writing(notes, stale.id) do
          notes.move(stale.id, section.id, notes.next_sort_key(section.id))
        end
      end
    end

    # Removing a remark is a write to the note (it moves the hash), so an
    # archived note refuses it. `Annotations#act` asks for itself rather
    # than through `ReadOnly`; this pins that it does (2dca0a85's remove).
    it "refuses removing or restoring a remark" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Remarked", body: "a line")
        annotations = Burl::Annotations.new(db.db)
        line = Burl::Blocks.new(db.db).of(note.id).first.stable_id
        remark = annotations.annotate(note.id, line, "a remark")
        Burl::Archive.archive!(notes, note.id)
        before = hash_of(notes, note.id)
        expect_raises(Burl::Annotations::Error, /archived/) { annotations.remove(remark.stable_id) }
        annotations.of(note.id).first.removed?.should be_false
        hash_of(notes, note.id).should eq(before)
      end
    end

    it "names the note and says nothing was changed" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        ex = expect_raises(Burl::ReadOnly::Refused) { notes.set_body(stale.id, "x") }
        ex.note_id.should eq(stale.id)
        ex.write.should eq(Burl::ReadOnly::Write::Body)
        ex.message.not_nil!.should contain(%("Retired handoff"))
        ex.message.not_nil!.should contain("Nothing was changed")
      end
    end
  end

  # The positive controls: the guard is not a blanket refusal, and each
  # allowed write really does land on the archived note.
  describe "an allowed write to an archived note still lands" do
    it "takes an icon, a format, a view and a language" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        notes.set_icon(stale.id, "marker:dot")
        notes.set_format(stale.id, "todotxt")
        notes.set_view(stale.id, "matrix")
        notes.set_extension(stale.id, "rb")
        back = notes.find(stale.id).not_nil!
        {back.icon, back.format, back.view, back.extension}.should eq({"marker:dot", "todotxt", "matrix", "rb"})
        back.archived?.should be_true
      end
    end

    it "loses an attachment" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Kept")
        attachments.add(note.id, "kept.txt", "hello".to_slice, "text/plain")
        Burl::Archive.archive!(notes, note.id)
        attachments.remove(attachments.list(note.id).first)
        attachments.list(note.id).should be_empty
      end
    end

    it "is deleted, and moved out of the Archive" do
      with_test_db do |db|
        notes, stale, live = archived_fixture(db)
        notes.move(stale.id, nil, notes.next_sort_key(nil))
        notes.find(stale.id).not_nil!.parent_id.should be_nil
        notes.delete(stale.id)
        notes.find(stale.id).should be_nil
        notes.find(live.id).should_not be_nil
      end
    end
  end

  # The other half of every refusal above: the same writes on a live
  # note land, so the guard is asking about `archived`, not about the
  # verb.
  it "refuses none of those writes on a live note" do
    with_test_db do |db|
      notes, _, live = archived_fixture(db)
      notes.set_body(live.id, "rewritten")
      notes.rename(live.id, "Renamed")
      Burl::Guidance.new(db.db).set(live.id, ["a rule"])
      Burl::Attachments.new(db.db).add(live.id, "late.txt", "late".to_slice, "text/plain")
      back = notes.find(live.id).not_nil!
      {back.title, back.body}.should eq({"Renamed", "rewritten"})
    end
  end

  # Paul, in burl, 2026-10-06: "refuse every new note inside the
  # Archive" -- at its top level, beside an archived note, and under one.
  describe "a new note inside the Archive" do
    it "is refused under an archived note, at the section's top level, and beside one" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        section = notes.archive_section!
        count = notes.count
        expect_raises(Burl::ReadOnly::Refused) { notes.create(stale.id, "Child") }
        # Beside an archived note is under its parent, which is the
        # section: the same refusal by the same question.
        expect_raises(Burl::ReadOnly::Refused) { notes.create(stale.parent_id, "Beside") }
        expect_raises(Burl::ReadOnly::Refused) { notes.create(section.id, "Top level") }
        notes.count.should eq(count)
      end
    end

    it "is refused under a LIVE note that sits inside the section" do
      with_test_db do |db|
        notes, _, live = archived_fixture(db)
        section = notes.archive_section!
        # A live note can be inside the section -- a file archived before
        # #564, or a drain's flag-only write -- so the question is
        # ancestry, not the parent's own flag. A move in is refused now,
        # so the state is made through a bypassed handle, as a drain's.
        Burl::Notes.new(db.db, bypass: Burl::ReadOnly::Bypass::Drain)
          .move(live.id, section.id, notes.next_sort_key(section.id))
        notes.find(live.id).not_nil!.archived?.should be_false
        expect_raises(Burl::ReadOnly::Refused) { notes.create(live.id, "Under a live note in the Archive") }
      end
    end

    it "is made anywhere outside the Archive" do
      with_test_db do |db|
        notes, _, live = archived_fixture(db)
        notes.create(nil, "Root").parent_id.should be_nil
        notes.create(live.id, "Child of a live note").parent_id.should eq(live.id)
      end
    end

    it "is refused over the MCP" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        tools = Burl::MCP::Tools.new(notes, db)
        section = notes.archive_section!
        count = notes.count
        expect_raises(Exception, /inside the Archive/) do
          tools.call("burl_note_create", JSON.parse(%({"parent_id":#{section.id},"title":"Sneaked in"})))
        end
        expect_raises(Exception) do
          tools.call("burl_note_create", JSON.parse(%({"parent_id":#{stale.id},"title":"Child"})))
        end
        notes.count.should eq(count)
      end
    end
  end

  # burl-ff, 2026-10-06, measured: renaming a note bound `[[Title]]`
  # INSIDE an archived note through `#resync_referrers!`.
  describe "a rename's binding" do
    it "leaves an archived referrer's text alone and still binds a live one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Ghost")
        stale = notes.create(nil, "Old mention", body: "see [[Ghost]]")
        fresh = notes.create(nil, "New mention", body: "see [[Ghost]]")
        Burl::Archive.archive!(notes, stale.id)
        before = hash_of(notes, stale.id)

        notes.rename(target.id, "Spectre")

        notes.find(stale.id).not_nil!.body.should eq("see [[Ghost]]")
        hash_of(notes, stale.id).should eq(before)
        # Control: the same rename did bind the live referrer, so the
        # archived one was skipped rather than nothing being bound.
        notes.find(fresh.id).not_nil!.body.should eq("see [[Ghost::#{target.stable_id}]]")
      end
    end
  end

  # Paul's notebook, 2026-12-22: no note titled "Plan" could be made, from
  # a recipe or over MCP, because a note in Deleted linked "[[PLAN -- ...".
  # A title is looked for in every note with a link that starts with it, and
  # any link of such a note is bound. Only archived notes were left alone.
  describe "a title that a link in Deleted starts with" do
    # A folder put in Deleted with a note inside it, and a live note with
    # the same text. The text links Ghost, which exists and is not bound
    # yet, and "Plan of the year", which does not exist.
    it "can be given to a new note, and the note in Deleted keeps its bytes" do
      with_test_db do |db|
        notes, ghost, put_away, live = deleted_mention(db)
        before = hash_of(notes, put_away)

        made = notes.create(nil, "Plan")

        notes.find(made.id).not_nil!.title.should eq("Plan")
        notes.find(put_away).not_nil!.body.should eq(MENTION)
        hash_of(notes, put_away).should eq(before)
        # Control: the same make bound the live note's link to Ghost.
        notes.find(live).not_nil!.body.should eq(MENTION.sub("Ghost", "Ghost::#{ghost.stable_id}"))
      end
    end

    it "can be given to a note by a rename, and taken from one" do
      with_test_db do |db|
        notes, ghost, put_away, live = deleted_mention(db)
        before = hash_of(notes, put_away)

        other = notes.create(nil, "Something else")
        notes.rename(other.id, "Plan")
        notes.rename(ghost.id, "Spectre")

        notes.find(other.id).not_nil!.title.should eq("Plan")
        notes.find(ghost.id).not_nil!.title.should eq("Spectre")
        notes.find(put_away).not_nil!.body.should eq(MENTION)
        hash_of(notes, put_away).should eq(before)
        notes.find(live).not_nil!.body.should eq(MENTION.sub("Ghost", "Ghost::#{ghost.stable_id}"))
      end
    end

    it "is previewed without the note in Deleted" do
      with_test_db do |db|
        notes, ghost, put_away, live = deleted_mention(db)
        _, bodies = notes.rename_preview(ghost.id, "Spectre")
        bodies.keys.should eq([live])
        bodies.has_key?(put_away).should be_false
      end
    end

    # The rename bound a live note, which went to Deleted before the undo.
    it "is taken back by an undo that leaves the note in Deleted alone" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        ghost = notes.create(nil, "Ghost")
        mention = notes.create(nil, "Mention", body: MENTION)
        _, bindings = notes.recording_bindings { notes.rename(ghost.id, "Spectre") }
        bindings.size.should eq(1)
        Burl::Deleted.trash!(notes, mention.id)
        bound = notes.find(mention.id).not_nil!.body
        before = hash_of(notes, mention.id)

        notes.unbind!(bindings)

        bound.should contain("Ghost::")
        notes.find(mention.id).not_nil!.body.should eq(bound)
        hash_of(notes, mention.id).should eq(before)
      end
    end
  end

  # DELETEDMOVE (plan 285's backlog, filed from WLOG-7's mutants): moving
  # out is allowed on an archived note, because that is how one comes back
  # to life, and a note in Deleted used to share that allowance. A guarded
  # `Notes#move` then took it out of the section still flagged deleted:
  # read-only, and no longer where Deleted is. Restore is the way out.
  describe "a note in Deleted" do
    it "is refused a move out, and stays under the section" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        alpha = notes.create(nil, "Alpha", body: "one")
        Burl::Deleted.trash!(notes, alpha.id)
        section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID)
        expect_raises(Burl::ReadOnly::Refused, /in Deleted/) do
          notes.move(alpha.id, nil, notes.next_sort_key(nil))
        end
        notes.find(alpha.id).not_nil!.parent_id.should eq(section)
      end
    end

    it "still comes back through Restore, and an archived note still moves out" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        alpha = notes.create(nil, "Alpha", body: "one")
        Burl::Deleted.trash!(notes, alpha.id)
        Burl::Deleted.restore!(notes, alpha.id)
        notes.find(alpha.id).not_nil!.parent_id.should be_nil
        notes.move(stale.id, nil, notes.next_sort_key(nil))
        notes.find(stale.id).not_nil!.parent_id.should be_nil
      end
    end
  end

  # Every `ReadOnly::Bypass` is a path that writes an archived note
  # without asking, so each is shown still landing -- and the list is
  # asserted whole, so a bypass added without an example here fails.
  describe "the named bypasses" do
    it "names exactly the six this file has an example for" do
      Burl::ReadOnly::Bypass.values.map(&.to_s).sort!.should eq(%w(Checkout ConflictResolver Drain Replay Restore Transition))
    end

    it "Restore: an undo of a delete puts the archived note back inside the Archive" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        blocks = Burl::Blocks.new(db.db).of(stale.id)
        notes.delete(stale.id)
        notes.restore(stale, blocks: blocks)
        back = notes.find(stale.id).not_nil!
        back.archived?.should be_true
        back.parent_id.should eq(notes.archive_section!.id)
      end
    end

    it "Transition: an archived note is un-archived and archived again" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        notes.move(stale.id, nil, notes.next_sort_key(nil))
        notes.set_archived(stale.id, false)
        notes.find(stale.id).not_nil!.archived?.should be_false
        Burl::Archive.archive!(notes, stale.id)
        notes.find(stale.id).not_nil!.archived?.should be_true
      end
    end

    it "ConflictResolver: a title conflict on an archived note resolves" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          alpha = notes.create(nil, "Alpha")
          home.save
          home.publish_copy_to(copy_path)
          notes.rename(alpha.id, "Home title")
          Burl::Archive.archive!(notes, alpha.id)
          copy = Burl::Database.open(copy_path)
          begin
            cnotes = Burl::Notes.new(copy.db)
            cnotes.rename(cnotes.all.find! { |n| n.title == "Alpha" }.id, "Copy title")
          ensure
            copy.save
            copy.close
          end
          home.import_from!(copy_path)
          row = Burl::Conflicts.pending(home).find! { |p| p.note_stable_id == alpha.stable_id }
          Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
          back = notes.find(alpha.id).not_nil!
          back.title.should eq("Copy title")
          back.archived?.should be_true
        end
      end
    end

    # The example reverts between two archived states, the case this
    # bypass is for. Reverting across the archive itself (to a root from
    # before it, or after it) is `checkout_archive_spec.cr`'s: until
    # lane-285b (plan 285) checkout did not write `archived`, and the
    # equality gate refused it. The setup's second body needs a bypassing
    # handle because a guarded one would refuse it -- which is the point.
    it "Checkout: a revert rewrites an archived note's body to the root's" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        alpha = notes.create(nil, "Alpha", body: "one")
        Burl::Archive.archive!(notes, alpha.id)
        db.save
        target = db.merkle.retain!("archived, one")
        Burl::Notes.new(db.db, bypass: Burl::ReadOnly::Bypass::ConflictResolver).set_body(alpha.id, "two")
        db.save
        notes.find(alpha.id).not_nil!.body.should eq("two")

        Burl::Checkout.revert!(db, target)
        back = notes.find(alpha.id).not_nil!
        back.body.should eq("one")
        back.archived?.should be_true
      end
    end

    # WLOG-7: a change an older burl kept in the write log while the note
    # was live lands after the note went to the Archive. Here a kept
    # save's added line; its changed lines wait as conflicts instead
    # (write_log_gone_spec.cr).
    it "Replay: a kept save's added line goes into an archived note" do
      with_test_db do |db|
        notes, stale, _ = archived_fixture(db)
        lines = Burl::Blocks.new(db.db).of(stale.id).map { |b| {b.stable_id.as(String?), b.text} }
        current = Burl::Blocks.new(db.db).of(stale.id)
        expect_raises(Burl::ReadOnly::Refused) do
          notes.merge_body_lines(stale.id, lines + [{nil.as(String?), "added"}], current, Burl::Blocks::Side::Theirs)
        end
        Burl::Notes.new(db.db, bypass: Burl::ReadOnly::Bypass::Replay)
          .merge_body_lines(stale.id, lines + [{nil.as(String?), "added"}], current, Burl::Blocks::Side::Theirs)
        back = notes.find(stale.id).not_nil!
        back.body.lines.last.should eq("added")
        back.archived?.should be_true
      end
    end

    it "Drain: a peer's body edit lands on a note archived here" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          alpha = notes.create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          Burl::Archive.archive!(notes, alpha.id)
          copy = Burl::Database.open(copy_path)
          begin
            cnotes = Burl::Notes.new(copy.db)
            cnotes.set_body(cnotes.all.find! { |n| n.title == "Alpha" }.id, "one\ntwo")
          ensure
            copy.save
            copy.close
          end
          home.import_from!(copy_path)
          back = notes.find(alpha.id).not_nil!
          back.body.should eq("one\ntwo")
          back.archived?.should be_true
        end
      end
    end
  end
end
