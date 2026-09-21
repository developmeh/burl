require "./spec_helper"

# The resolution surface over `Burl::Import`'s queue (#149, ADR-0026).
#
# `import_spec.cr` proves the engine *queues* the right rows; this proves
# they can be read back and retired. The two halves are specced apart
# because they fail apart: an engine that queued a wrong hash and a
# resolver that resolved the wrong side both show up as "the text is
# wrong afterwards", and only separate examples say which.
#
# Fixtures go through the real verbs for `import_spec.cr`'s reason — the
# tiers are defined over block identity, so a forged fixture would prove
# nothing about the app.

private def with_queued_conflict(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      copy_id = home.publish_copy_to(copy_path)

      # Both sides rewrite the *same* block, in ways no character-region
      # merge can compose: `Diff3` conflicts and the row queues with mine
      # left in place.
      copy = Burl::Database.open(copy_path)
      begin
        copy_blocks = Burl::Blocks.new(copy.db)
        copy_note = Burl::Notes.new(copy.db).all.find { |n| n.title == "Alpha" }.not_nil!
        copy_blocks.set_text(copy_blocks.of(copy_note.id)[0].stable_id, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end

      home_blocks = Burl::Blocks.new(home.db)
      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      home_blocks.set_text(home_blocks.of(home_note.id)[0].stable_id, "MINE at the desk")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, copy_id, home_note.id
    end
  end
end

# Repoints a queued row's `theirs_hash` at a planted object carrying a
# retired note tag, reproducing what a `NOTE_TAG` bump leaves behind:
# the object is **present** and the parser refuses it on the tag.
#
# **Scalar rows only, and that is the mechanism rather than a
# convenience.** A scalar row's three sides are note objects and a note
# tag bump supersedes them; a block row's are `BLOCK_TAG` objects,
# which such a bump does not touch. Stranding every unresolved row
# would model no bump that can actually happen -- and in a mixed
# fixture it would leave no readable row, which is the state an arm
# asserting "beside a stranded one" needs to exist.
private def strand(db, tag = "burl-note-v6") : Nil
  body = "#{tag.bytesize}:#{tag},"
  hash = Burl::Merkle.digest(body)
  db.db.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?,?,?,?)",
    Burl::Merkle.bin(hash), "note", body.bytesize, body)
  db.db.exec(<<-SQL, Burl::Merkle.bin(hash))
    UPDATE merge_conflicts SET theirs_hash = ?
     WHERE resolved_at IS NULL AND note_stable_id = block_stable_id
    SQL
end

# One drain queuing **both** shapes: a scalar row on Alpha (both sides
# set a different extension) and a block row on Beta (both sides retype
# the same line).
#
# It exists because a note-tag bump strands a scalar row and **cannot**
# strand a block row -- a block's three sides are `BLOCK_TAG` objects,
# which a `NOTE_TAG` bump does not move. So this is the minimum fixture
# in which "one stranded row beside one readable row" is constructible
# at all, and a one-row fixture cannot express it however it is
# stranded.
private def with_queued_mixed_conflicts(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "alpha line")
      notes.create(nil, "Beta", body: "beta line")
      home.save
      copy_id = home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_blocks = Burl::Blocks.new(copy.db)
        alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        beta = copy_notes.all.find { |n| n.title == "Beta" }.not_nil!
        copy_notes.set_extension(alpha.id, "cr")
        copy_blocks.set_text(copy_blocks.of(beta.id)[0].stable_id, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end

      home_blocks = Burl::Blocks.new(home.db)
      alpha = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      beta = notes.all.find { |n| n.title == "Beta" }.not_nil!
      notes.set_extension(alpha.id, "py")
      home_blocks.set_text(home_blocks.of(beta.id)[0].stable_id, "MINE at the desk")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(2)
      yield home, copy_id
    end
  end
end

private BOLD   = %([{"start":0,"end":6,"kind":"bold"}])
private ITALIC = %([{"start":0,"end":4,"kind":"italic"}])

# `with_queued_conflict` with formatting on one or both sides (#506).
# Either side styling a line is what makes the drain queue the row
# without a text merge (the rich-spans carve-out), so the texts differ
# too, the way they would in the fixture above. Yields the block's
# stable id, which is what the assertions read back.
private def with_queued_formatting_conflict(mine : String?, theirs : String?, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)
      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      sid = Burl::Blocks.new(home.db).of(home_note.id)[0].stable_id
      copy = Burl::Database.open(copy_path)
      begin
        copy_blocks = Burl::Blocks.new(copy.db)
        copy_blocks.set_text(sid, "THEIRS on the train")
        copy_blocks.set_rich_spans(sid, theirs) if theirs
      ensure
        copy.save
        copy.close
      end
      home_blocks = Burl::Blocks.new(home.db)
      home_blocks.set_text(sid, "MINE at the desk")
      home_blocks.set_rich_spans(sid, mine) if mine
      home.save
      home.import_from!(copy_path).conflict_count.should eq(1)
      yield home, sid
    end
  end
end

# A note-scalar row whose only contested field is the note-level
# formatting (#506): both sides restyle a note that was published with
# `base` spans. With `home_edits_body`, home also rewrites a line, so
# after the drain the note's text is home's and not theirs' -- the case
# the resolver must refuse rather than reposition.
private def with_queued_spans_conflict(base : String?, mine : String?, theirs : String?,
                                       home_edits_body : Bool = false, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.set_rich_spans(alpha.id, base) if base
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_notes.set_rich_spans(copy_alpha.id, theirs)
      ensure
        copy.save
        copy.close
      end
      notes.set_rich_spans(alpha.id, mine)
      if home_edits_body
        blocks = Burl::Blocks.new(home.db)
        blocks.set_text(blocks.of(alpha.id)[0].stable_id, "one, rewritten at home")
      end
      home.save
      home.import_from!(copy_path).conflict_count.should eq(1)
      yield home, alpha.id
    end
  end
end

private def with_queued_scalar_conflict(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      copy_id = home.publish_copy_to(copy_path)

      # Both sides change the same scalar field differently — no block
      # to diff, so this queues the note-scalar shape of a row rather
      # than the block shape `with_queued_conflict` sets up.
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_note = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_notes.set_extension(copy_note.id, "cr")
      ensure
        copy.save
        copy.close
      end

      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      notes.set_extension(home_note.id, "py")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, copy_id, home_note.id
    end
  end
end

# The tree-move cycle of #358, and the third shape a fixture here can
# set up: not a block conflict, and not a scalar conflict either side
# *typed*, but one the two trees simply cannot both have. Mine moves
# Beta under Alpha; theirs moves Alpha under Beta. Neither side edited a
# word, and there is no arrangement holding both.
#
# It is queued as a note-scalar row on Alpha, which is what the engine
# has to get right for anything below to be readable at all — the row
# used to carry theirs' tree root where a note object belongs, and
# `#pending_conflicts` raised on it.
private def with_queued_cycle_conflict(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "alpha")
      beta = notes.create(nil, "Beta", body: "beta")
      home.save
      copy_id = home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_beta = copy_notes.all.find { |n| n.title == "Beta" }.not_nil!
        copy_notes.move(copy_alpha.id, copy_beta.id, copy_alpha.sort_key)
      ensure
        copy.save
        copy.close
      end

      notes.move(beta.id, alpha.id, beta.sort_key)
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, copy_id, alpha, beta
    end
  end
end

# #360, and the field that matters is the one nobody contested. Both
# sides move `extension` off unset, which is the whole of the question
# the row queues. Beside it home renames the note and the copy never
# touches the title: a change made on exactly one side, which the merge
# settled in home's favour before the row existed.
private def with_uncontested_local_rename(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_note = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_notes.set_extension(copy_note.id, "cr")
      ensure
        copy.save
        copy.close
      end

      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      notes.set_extension(home_note.id, "py")
      notes.rename(home_note.id, "Home-only title")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, home_note.id
    end
  end
end

# The same shape, on the one pair of scalars that travel together. The
# icon is the collision that queues the row; beside it home moves Alpha
# under Gamma and the copy only reorders Alpha where it already was.
# Neither of those two is a question, and `parent` and `sort_key` are
# one move -- so a resolution that reads the destination off theirs
# because the *sort key* was contested undoes home's move.
private def with_uncontested_local_move(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      gamma = notes.create(nil, "Gamma", body: "gamma")
      alpha = notes.create(nil, "Alpha", body: "alpha")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_notes.set_icon(copy_alpha.id, "theirs-icon")
        copy_notes.move(copy_alpha.id, nil, Burl::SortKey.after(copy_alpha.sort_key))
      ensure
        copy.save
        copy.close
      end

      notes.set_icon(alpha.id, "mine-icon")
      notes.move(alpha.id, gamma.id, notes.find(alpha.id).not_nil!.sort_key)
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, alpha, gamma
    end
  end
end

# #385, and the field nobody is being asked about but everybody is being
# shown. `extension` collides, which is what queues the row. Beside it
# the *copy* renames the note and sets an icon, and home touches
# neither -- so `Import::Pass#plan_both_modified` writes both into the
# note during the very drain that queues this row, and mine's object is
# stale about them from the moment it is recorded.
private def with_settled_theirs_fields(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_note = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_notes.set_extension(copy_note.id, "cr")
        copy_notes.rename(copy_note.id, "Renamed on the train")
        copy_notes.set_icon(copy_note.id, "theirs-icon")
      ensure
        copy.save
        copy.close
      end

      home_note = notes.all.find { |n| n.title == "Alpha" }.not_nil!
      notes.set_extension(home_note.id, "py")
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, home_note.id
    end
  end
end

# The cycle of #358 with one uncontested field riding along, which is the
# fixture that tells the two readings of "uncontested" apart. Base and
# mine agree about **both** `parent` and `icon` here -- home moved a
# different note and never touched the icon -- and the drain applied
# exactly one of them.
private def with_queued_cycle_conflict_and_icon(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "alpha")
      beta = notes.create(nil, "Beta", body: "beta")
      home.save
      home.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
        copy_beta = copy_notes.all.find { |n| n.title == "Beta" }.not_nil!
        copy_notes.move(copy_alpha.id, copy_beta.id, copy_alpha.sort_key)
        copy_notes.set_icon(copy_alpha.id, "theirs-icon")
      ensure
        copy.save
        copy.close
      end

      notes.move(beta.id, alpha.id, notes.find(beta.id).not_nil!.sort_key)
      home.save

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(1)
      yield home, alpha, beta
    end
  end
end

describe Burl::Conflicts do
  it "reads all three sides back out of the object store" do
    with_queued_conflict do |home, _, _|
      pending = home.pending_conflicts
      pending.size.should eq(1)
      row = pending.first
      # The point of the queue storing hashes rather than text: base is
      # the *forked* state, not either side's current one.
      row.base_text.should eq("one")
      row.mine_text.should eq("MINE at the desk")
      row.theirs_text.should eq("THEIRS on the train")
      row.scalar?.should be_false
      row.note_title.should eq("Alpha")
    end
  end

  it "keeps mine without touching the block" do
    with_queued_conflict do |home, _, note_id|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      Burl::Blocks.new(home.db).of(note_id)[0].text.should eq("MINE at the desk")
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  it "writes theirs over the block when theirs is taken" do
    with_queued_conflict do |home, _, note_id|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

      Burl::Blocks.new(home.db).of(note_id)[0].text.should eq("THEIRS on the train")
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  # The engine's module comment promises "a future resolution surface
  # retires them when the last conflict resolves", and those two pins are
  # not decoration: each one holds a whole tree against `Merkle#gc!`, so a
  # resolver that left them would turn every conflicted import into a
  # permanent leak of two roots.
  it "retires the import's base and theirs pins once its queue is empty" do
    with_queued_conflict do |home, _, _|
      names = home.merkle.roots.map(&.name)
      names.count { |n| n.starts_with?("import:") }.should eq(2)

      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      after = home.merkle.roots.map(&.name)
      after.count { |n| n.starts_with?("import:") }.should eq(0)
      # The `history` root the apply retained stays: it is what makes the
      # import revertible, and reverting a resolved import is exactly as
      # legitimate as reverting an unresolved one.
      after.count { |n| n.starts_with?("history:") }.should be > 0
    end
  end

  it "refuses an id that is not an unresolved row" do
    with_queued_conflict do |home, _, _|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
      # Resolving twice is the realistic version of this: two clicks on a
      # panel that has not repainted. It must not silently re-apply.
      expect_raises(Burl::Conflicts::Error) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      end
    end
  end

  # Ticket #415. Two resolver surfaces exist on one file -- the panel
  # (`app_conflicts.cr`, from a cached list) and `burl-backend resolve`
  # -- and both could pass `pending`'s "still unresolved" read on the
  # same row. The stamp then carried no `resolved_at IS NULL` and nothing
  # checked it had changed a row, so the queue recorded whichever stamp
  # landed second whatever the applies had done: a Mine after a Theirs
  # wrote `mine` on a row whose note holds theirs.
  # `Database#with_exclusive_file`'s flock is save-scoped, not
  # session-scoped, so it never serialised this.
  describe "claiming a row to resolve it" do
    # **The discriminating example, and the reason `.claim_resolution!`
    # is reachable at all.** The example above resolves twice through
    # `#resolve!` and is turned away by the `pending` read, so it is a
    # test of the read and passes just as well against a build whose
    # stamp has no guard. The race needs a second writer between that
    # read and the stamp, and nothing outside `#resolve!` can get in
    # there. Called directly, the stamp can be asked on its own: the
    # second claim must be refused, and it is refused by this `UPDATE`
    # rather than by anything upstream of it.
    it "lets exactly one caller claim a row" do
      with_queued_conflict do |home, _, _|
        row = home.pending_conflicts.first

        Burl::Conflicts.claim_resolution!(
          home, row.id, Burl::Conflicts::Resolution::Theirs).should be_true
        # The same row, claimed again as if by the other surface, which
        # read the queue before the line above ran.
        Burl::Conflicts.claim_resolution!(
          home, row.id, Burl::Conflicts::Resolution::Mine).should be_false

        # And the first answer is what the queue kept. Without the guard
        # this reads "mine", which is the defect: the row would record
        # the opposite of what was applied.
        home.db.scalar("SELECT resolution FROM merge_conflicts WHERE id = ?", row.id)
          .as(String).should eq("theirs")
      end
    end

    # The end-to-end shape #415 asks for: the same row from two
    # `Database` handles on one file, reading back the note as well as
    # the stamp. Sequential rather than interleaved -- so this is the
    # *outcome* claim, and the example above is the mechanism claim.
    it "keeps one answer when a second handle resolves the same row" do
      with_queued_conflict do |home, _, note_id|
        second = Burl::Database.open(home.path)
        begin
          row = home.pending_conflicts.first
          home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
          theirs_body = Burl::Notes.new(home.db).find(note_id).not_nil!.body

          expect_raises(Burl::Conflicts::Error) do
            second.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
          end

          # The stamp still names the answer that was applied, and the
          # note still holds it -- read through the *second* handle, so
          # this is what the losing resolver would show a person.
          second.db.scalar("SELECT resolution FROM merge_conflicts WHERE id = ?", row.id)
            .as(String).should eq("theirs")
          Burl::Notes.new(second.db).find(note_id).not_nil!.body.should eq(theirs_body)
          second.pending_conflicts.should be_empty
        ensure
          second.close
        end
      end
    end
  end

  it "counts without building the list" do
    with_queued_conflict do |home, _, _|
      home.pending_conflict_count.should eq(1)
      home.pending_conflicts.size.should eq(home.pending_conflict_count)
    end
  end

  # `Edited` (#215): the Resolution pane's own text, written through the
  # same real path `Theirs` uses — asserted against the block's text
  # after resolving, not just that `resolve!` did not raise, for
  # `with_queued_conflict`'s own reason: a resolver that wrote the wrong
  # side and one that raised for the wrong reason both look like "it
  # didn't raise" unless something reads the text back.
  it "writes the edited text to the block when Edited is taken" do
    with_queued_conflict do |home, _, note_id|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Edited,
        "MINE at the desk, but with the train's tag too")

      Burl::Blocks.new(home.db).of(note_id)[0].text
        .should eq("MINE at the desk, but with the train's tag too")
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  it "syncs links when the edited text brings a wiki link in" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Target", body: "the target")
        source = notes.create(nil, "Source", body: "plain line")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          cb = Burl::Blocks.new(copy.db)
          cn = Burl::Notes.new(copy.db).all.find { |n| n.title == "Source" }.not_nil!
          cb.set_text(cb.of(cn.id)[0].stable_id, "see [[Target]] over there")
        ensure
          copy.save
          copy.close
        end

        hb = Burl::Blocks.new(home.db)
        hb.set_text(hb.of(source.id)[0].stable_id, "a different line entirely")
        home.save

        home.import_from!(copy_path).conflict_count.should eq(1)
        row = home.pending_conflicts.first
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Edited,
          "see [[Target]] as edited")

        target = notes.all.find { |n| n.title == "Target" }.not_nil!
        notes.backlinks(target.id).map(&.title).should contain("Source")
      end
    end
  end

  it "refuses Edited with no edited_text" do
    with_queued_conflict do |home, _, _|
      row = home.pending_conflicts.first
      expect_raises(Burl::Conflicts::Error) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Edited)
      end
      # The refusal must not have half-resolved the row.
      home.pending_conflict_count.should eq(1)
    end
  end

  it "refuses Edited on a note-scalar conflict" do
    with_queued_scalar_conflict do |home, _, _|
      row = home.pending_conflicts.first
      row.scalar?.should be_true
      expect_raises(Burl::Conflicts::Error) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Edited, "cr")
      end
      home.pending_conflict_count.should eq(1)
    end
  end

  # Taking theirs is a text write, so an incoming `[[Wiki link]]` has to
  # become a real edge — otherwise a link that arrived through a merge
  # would render as text and appear in no backlink list, which is the
  # kind of wrong nothing reports.
  it "syncs links when theirs brings a wiki link in" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Target", body: "the target")
        source = notes.create(nil, "Source", body: "plain line")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          cb = Burl::Blocks.new(copy.db)
          cn = Burl::Notes.new(copy.db).all.find { |n| n.title == "Source" }.not_nil!
          cb.set_text(cb.of(cn.id)[0].stable_id, "see [[Target]] now")
        ensure
          copy.save
          copy.close
        end

        hb = Burl::Blocks.new(home.db)
        hb.set_text(hb.of(source.id)[0].stable_id, "a different line entirely")
        home.save

        home.import_from!(copy_path).conflict_count.should eq(1)
        row = home.pending_conflicts.first
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

        target = notes.all.find { |n| n.title == "Target" }.not_nil!
        notes.backlinks(target.id).map(&.title).should contain("Source")
      end
    end
  end

  # #361. The queue stores hashes rather than text (see the module
  # comment) on the strength of a promise that those hashes stay
  # resolvable, and for `mine_hash` that promise used to be made by the
  # `history` root the apply retained — a row pruned by *policy*, on a
  # clock no pending conflict is consulted about. Two ordinary things
  # then broke a row that was doing nothing wrong: home edits the same
  # block again, so mine leaves the live tree, and retention expires, so
  # history stops holding it. `#pending` raised `no object <hash>` from
  # that far away, and nothing before this example asked.
  #
  # Both halves are arranged rather than waited for: the block edit is
  # real, and the ninety days are a backdate of `created_at` on exactly
  # the two kinds `#compact!` expires by policy. `'pin'` and `'live'`
  # are deliberately left alone — this is about what happens when the
  # *unpinned* holder goes, not about breaking the two named pins.
  #
  # `mine_hash`'s object is asked for **directly** rather than through
  # `mine_text`, which is what this example used to do and could not go
  # on doing: since #384 that side is read out of `blocks`, so a
  # collected object would no longer show up there and the guard would
  # have quietly stopped guarding. The block edit above is precisely the
  # one that makes those two answers differ, which is what makes the
  # difference easy to miss. Reaching into the table for the hash is
  # the assertion #361 always meant.
  it "keeps a pending row readable across a compact! that expires history" do
    with_queued_conflict do |home, _, note_id|
      blocks = Burl::Blocks.new(home.db)
      blocks.set_text(blocks.of(note_id)[0].stable_id,
        "Later edit while conflict pending")
      home.save

      mine_hash = home.db.scalar(
        "SELECT mine_hash FROM merge_conflicts WHERE resolved_at IS NULL").as(Bytes).hexstring
      home.merkle.block_object(mine_hash).text.should eq("MINE at the desk")

      home.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' " \
                   "WHERE kind IN ('history', 'checkpoint')")
      home.compact!

      row = home.pending_conflicts.first
      row.base_text.should eq("one")
      row.mine_text.should eq("Later edit while conflict pending")
      row.theirs_text.should eq("THEIRS on the train")
      home.merkle.block_object(mine_hash).text.should eq("MINE at the desk")

      # Arbitrarily many cycles, not one: a fix that only widened the
      # retention window would pass the first compact and fail here.
      3.times do
        home.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' " \
                     "WHERE kind IN ('history', 'checkpoint')")
        home.compact!
      end
      home.merkle.block_object(mine_hash).text.should eq("MINE at the desk")
      home.pending_conflicts.first.base_text.should eq("one")
      home.merkle.consistent?.should be_true
    end
  end

  # The other half of #361, and the half a fix can quietly get wrong: a
  # queue that is a GC root has to *stop* being one. Resolving the last
  # row must leave mine's superseded block collectable, or the crash has
  # been traded for a store that never shrinks again — the same failure
  # `#retire_pins_if_drained` exists to prevent for the two named pins,
  # asserted here against `objects` rather than against `merkle_roots`
  # because the queue holds nothing there to look at.
  it "stops holding a resolved row's objects, so a later compact! frees them" do
    with_queued_conflict do |home, _, note_id|
      mine_hash = home.db.scalar("SELECT mine_hash FROM merge_conflicts").as(Bytes).hexstring
      blocks = Burl::Blocks.new(home.db)
      blocks.set_text(blocks.of(note_id)[0].stable_id,
        "Later edit while conflict pending")
      home.save

      # Still pending: the object is held. The previous example restated
      # as the precondition this one needs — without it, a collection
      # below would prove nothing about resolution.
      home.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' " \
                   "WHERE kind IN ('history', 'checkpoint')")
      home.compact!
      home.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :h", hash_bin(mine_hash))
        .as(Int64).should eq(1)

      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      home.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' " \
                   "WHERE kind IN ('history', 'checkpoint')")
      home.compact!

      home.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = :h", hash_bin(mine_hash))
        .as(Int64).should eq(0)
      home.merkle.roots.map(&.name).count { |n| n.starts_with?("import:") }.should eq(0)
      home.merkle.consistent?.should be_true
      dangling_object_refs(home).should be_empty
    end
  end

  # --- only the fields actually in question (#360) ---------------------

  # A scalar row is queued for the *note*, so one contested field drags
  # every other field of that note into the row. Read without the base,
  # home's rename is indistinguishable from a collision -- and the row
  # then offers to revert it.
  it "leaves a field only home changed out of the row" do
    with_uncontested_local_rename do |home, _|
      row = home.pending_conflicts.first
      row.scalar?.should be_true
      row.base_text.should eq("extension: (unset)")
      row.mine_text.should eq("extension: py")
      row.theirs_text.should eq("extension: cr")
    end
  end

  # The ticket itself. Answering the one field that genuinely collided
  # must not spend the answer on a field nobody asked about: `extension`
  # takes theirs, and the title home typed is still there afterwards.
  it "keeps home's rename when the contested field is resolved as theirs" do
    with_uncontested_local_rename do |home, note_id|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

      note = Burl::Notes.new(home.db).find(note_id).not_nil!
      note.extension.should eq("cr")
      note.title.should eq("Home-only title")
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  # The same narrowing where the fields move together. `parent` and
  # `sort_key` are one `Notes#move`, so the destination has to come from
  # whether *parent* was contested -- not from the pair having been
  # touched. Theirs' sort key applies; theirs' parent is not smuggled in
  # behind it, and home's move stands.
  it "keeps home's move when only theirs' sort key was in question" do
    with_uncontested_local_move do |home, alpha, gamma|
      row = home.pending_conflicts.first
      row.theirs_text.not_nil!.should_not contain("parent:")
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

      note = Burl::Notes.new(home.db).find(alpha.id).not_nil!
      note.icon.should eq("theirs-icon")
      note.parent_id.should eq(gamma.id)
      # And theirs' sort key did land, under home's parent. Without this
      # line a resolver that keeps home's parent by moving *nowhere*
      # passes (found by a mutation that did exactly that, 2026-09-10):
      # the two assertions above are about what must not change, and
      # the row was queued for the one thing that must.
      note.sort_key.should eq(Burl::SortKey.after(alpha.sort_key))
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  # --- the question, and the context beside it (#385) ------------------

  # What the row is *about* and what is still *undecided* are two lists,
  # and before this they were one. `extension` collided and kept mine;
  # `title` and `icon` were theirs alone and the drain wrote them into
  # the note on its way past, so a person answering this row is deciding
  # `extension` and nothing else.
  it "renders only the fields the note does not already hold from theirs" do
    with_settled_theirs_fields do |home, _|
      row = home.pending_conflicts.first
      row.scalar?.should be_true
      row.asked_fields.should eq(["extension"])
      row.settled_fields.should eq(["title", "icon"])
      row.base_text.should eq("extension: (unset)")
      row.mine_text.should eq("extension: py")
      row.theirs_text.should eq("extension: cr")
      row.nothing_to_decide?.should be_false
    end
  end

  # The reason narrowing beats labelling. A settled field's `mine` line
  # named a value the database had *already* replaced, next to a button
  # offering to keep it -- so the panel was not merely noisy, it was
  # wrong, and pressing "Keep mine" did not do what its own row said.
  it "does not name a value the drain had already replaced" do
    with_settled_theirs_fields do |home, note_id|
      row = home.pending_conflicts.first
      note = Burl::Notes.new(home.db).find(note_id).not_nil!
      note.title.should eq("Renamed on the train")
      note.icon.should eq("theirs-icon")
      row.mine_text.not_nil!.should_not contain("title:")
      row.mine_text.not_nil!.should_not contain("icon:")

      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
      kept = Burl::Notes.new(home.db).find(note_id).not_nil!
      kept.title.should eq("Renamed on the train")
      kept.icon.should eq("theirs-icon")
      kept.extension.should eq("py")
    end
  end

  # Resolution is untouched by the split. Taking theirs still applies
  # `#differing_fields` whole -- the settled half is a no-op because the
  # note already holds it, which is precisely why it was not a question.
  it "still applies both halves when theirs is taken" do
    with_settled_theirs_fields do |home, note_id|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

      note = Burl::Notes.new(home.db).find(note_id).not_nil!
      note.extension.should eq("cr")
      note.title.should eq("Renamed on the train")
      note.icon.should eq("theirs-icon")
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  # A block row has no fields, and the empty lists must not read as "no
  # question" -- which is why `#nothing_to_decide?` asks `scalar?` first.
  it "leaves a block row's field lists empty without silencing it" do
    with_queued_conflict do |home, _, _|
      row = home.pending_conflicts.first
      row.scalar?.should be_false
      row.asked_fields.should be_empty
      row.settled_fields.should be_empty
      row.nothing_to_decide?.should be_false
    end
  end

  # The row where the two readings of "uncontested" come apart, and the
  # reason the split is computed against the live note rather than
  # against the base.
  #
  # Base and mine agree about `parent` *and* about `icon` here: home
  # moved a different note and never touched the icon. Sorting on
  # base == mine calls both of them context and leaves this row with no
  # question at all -- an empty panel over the one conflict no tree can
  # hold. The note itself says which is which: it holds theirs' icon
  # because the drain applied it, and it does not hold theirs' parent
  # because `Import::Pass#update` refused that write and queued instead.
  it "keeps a cycle row's parent in the question and its icon out of it" do
    with_queued_cycle_conflict_and_icon do |home, alpha, beta|
      row = home.pending_conflicts.first
      row.asked_fields.should eq(["parent"])
      row.settled_fields.should eq(["icon"])
      row.theirs_text.should eq("parent: #{beta.stable_id}")
      row.mine_text.should eq("parent: (unset)")
      row.nothing_to_decide?.should be_false

      # Both of them satisfy base == mine, which is what the discarded
      # reading would have sorted on.
      notes = Burl::Notes.new(home.db)
      note = notes.find(alpha.id).not_nil!
      note.icon.should eq("theirs-icon")
      note.parent_id.should be_nil
    end
  end

  # An empty question is a real state rather than a defensive branch: the
  # row outlives the drain, and a person who typed theirs' value in by
  # hand afterwards has answered it without touching the resolver. The
  # row still has to be retired, so the surface has to be able to say
  # "nothing left" rather than draw three empty sides.
  it "reports nothing left to decide once the note converges on theirs" do
    with_settled_theirs_fields do |home, note_id|
      Burl::Notes.new(home.db).set_extension(note_id, "cr")

      row = home.pending_conflicts.first
      row.nothing_to_decide?.should be_true
      row.asked_fields.should be_empty
      row.settled_fields.should eq(["title", "extension", "icon"])
      row.theirs_text.should eq("")

      # And it is still answerable, which is the whole reason to say so.
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
      home.pending_conflict_count.should eq(0)
    end
  end

  # --- mine is the live side (#384) ------------------------------------

  # What #385 already does with an edit made after the drain, and it is
  # half the answer rather than none of it. `title` was theirs' alone,
  # the drain applied it, and it was settled; home typing over it puts it
  # back into the question, computed against the live note exactly as
  # `.settled_fields` promises. Held here so the half that was already
  # done cannot quietly come undone with the half that was not.
  it "returns a settled field to the question when home edits it after the drain" do
    with_settled_theirs_fields do |home, note_id|
      home.pending_conflicts.first.asked_fields.should eq(["extension"])

      Burl::Notes.new(home.db).rename(note_id, "Home edit after the drain")

      row = home.pending_conflicts.first
      row.asked_fields.should eq(["title", "extension"])
      row.settled_fields.should eq(["icon"])
    end
  end

  # The half it does not reach, and the ticket. The row asks about
  # `title` and used to show `mine` as the value `mine_hash` froze at
  # import time -- naming a value the database no longer held, beside a
  # "Keep mine" button that would keep a different one.
  it "shows mine as what the note holds now, not as what it held at import" do
    with_settled_theirs_fields do |home, note_id|
      Burl::Notes.new(home.db).rename(note_id, "Home edit after the drain")

      row = home.pending_conflicts.first
      row.mine_text.should eq("title: Home edit after the drain\nextension: py")
      row.theirs_text.should eq("title: Renamed on the train\nextension: cr")
      # And base stays frozen, because nothing edits an ancestor.
      row.base_text.should eq("title: Alpha\nextension: (unset)")
    end
  end

  # The rule that decides which side `mine_text` reads: `Resolution::Mine`
  # writes nothing, so what it keeps is whatever the database holds when
  # it is pressed. The line and the button now name the same string.
  it "keeps exactly the text its mine line named" do
    with_settled_theirs_fields do |home, note_id|
      notes = Burl::Notes.new(home.db)
      notes.rename(note_id, "Home edit after the drain")

      row = home.pending_conflicts.first
      row.mine_text.not_nil!.should contain("title: Home edit after the drain")
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      notes.find(note_id).not_nil!.title.should eq("Home edit after the drain")
      home.pending_conflict_count.should eq(0)
    end
  end

  # The same defect on the other row shape, which #385 does not reach at
  # all: a block row has no field lists to narrow, so nothing moved and
  # nothing was shown differently. `mine_text` was the block's text at
  # import time while `blocks` held a later edit -- the ticket's sentence
  # with a block in place of a field.
  it "shows a block row's mine as the block's current text" do
    with_queued_conflict do |home, _, _|
      first = home.pending_conflicts.first
      first.mine_text.should eq("MINE at the desk")

      Burl::Blocks.new(home.db).set_text(first.block_stable_id,
        "MINE, edited again after the drain")

      row = home.pending_conflicts.first
      row.mine_text.should eq("MINE, edited again after the drain")
      row.theirs_text.should eq("THEIRS on the train")
      row.base_text.should eq("one")
    end
  end

  # A block row's buttons agree with its lines for the same reason.
  # Taking theirs still discards the later edit -- both answers discard
  # something (#149), and the engine does not get to decide which -- but
  # the row is no longer describing a different edit while it happens.
  it "keeps a block row's later edit when mine is taken" do
    with_queued_conflict do |home, _, _|
      blocks = Burl::Blocks.new(home.db)
      sid = home.pending_conflicts.first.block_stable_id
      blocks.set_text(sid, "MINE, edited again after the drain")

      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      blocks.find(sid).not_nil!.text.should eq("MINE, edited again after the drain")
      home.pending_conflict_count.should eq(0)
    end
  end

  # A scalar row whose note home has since deleted, and a block row whose
  # block home has since deleted: there is no live side to read, so both
  # fall back to `mine_hash` and stay readable. The fallback is the
  # `LEFT` in `#pending`'s join and the `|| o` beside it, and a row that
  # raised or emptied here would be worse than one describing a state
  # that has gone.
  it "falls back to the queued side when the live one is gone" do
    with_settled_theirs_fields do |home, note_id|
      Burl::Notes.new(home.db).delete(note_id)

      row = home.pending_conflicts.first
      row.mine_text.should eq("title: Alpha\nextension: py\nicon: (unset)")
      # Nothing can be settled against a note that is not there, so the
      # whole differing set is asked.
      row.asked_fields.should eq(["title", "extension", "icon"])
      row.settled_fields.should be_empty
    end
  end

  # --- formatting on a block row (#506) --------------------------------

  # Spans are offsets into the text beside them, so a block row's two
  # columns are one value to the resolver. Three examples, one per arm,
  # and each was a defect on 2026-09-10: theirs' spans never arrived,
  # mine's stayed under theirs' words, and hand-typed text kept spans
  # from a line that was gone. The middle one is the bad one -- bold
  # over the wrong characters, not merely missing.
  it "takes theirs' formatting with theirs' text" do
    with_queued_formatting_conflict(mine: nil, theirs: BOLD) do |home, sid|
      row = home.pending_conflicts.first
      row.theirs_rich_spans.should eq(BOLD)
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      block = Burl::Blocks.new(home.db).find(sid).not_nil!
      block.text.should eq("THEIRS on the train")
      block.rich_spans.should eq(BOLD)
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  it "does not leave mine's formatting over theirs' words" do
    with_queued_formatting_conflict(mine: BOLD, theirs: nil) do |home, sid|
      row = home.pending_conflicts.first
      row.theirs_rich_spans.should be_nil
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      block = Burl::Blocks.new(home.db).find(sid).not_nil!
      block.text.should eq("THEIRS on the train")
      block.rich_spans.should be_nil
      home.merkle.consistent?.should be_true
    end
  end

  it "clears formatting from both sides when resolved as Edited" do
    with_queued_formatting_conflict(mine: BOLD, theirs: ITALIC) do |home, sid|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Edited, "typed by hand")
      block = Burl::Blocks.new(home.db).find(sid).not_nil!
      block.text.should eq("typed by hand")
      block.rich_spans.should be_nil
      home.merkle.consistent?.should be_true
    end
  end

  # --- formatting on a note-scalar row (#506) --------------------------

  # The shape a person actually meets: nothing in the editor writes
  # `blocks.rich_spans` yet, so a note's formatting is the note-level
  # column, and two people restyling one note queue a scalar row asking
  # about it. `#apply_scalars!` had no arm for that field -- on purpose,
  # for the case where the texts differ -- and marked the row resolved
  # having applied nothing. Paul's ruling, 2026-09-10: take theirs' spans
  # over text that is byte-identical to theirs', refuse otherwise, never
  # resolve silently.
  it "takes theirs' formatting when the note's text is theirs' already" do
    with_queued_spans_conflict(base: nil, mine: ITALIC, theirs: BOLD) do |home, note_id|
      row = home.pending_conflicts.first
      row.scalar?.should be_true
      row.asked_fields.should eq(["rich_spans"])
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      Burl::Notes.new(home.db).find(note_id).not_nil!.rich_spans.should eq(BOLD)
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  it "takes theirs' clearing of the formatting the same way" do
    with_queued_spans_conflict(base: BOLD, mine: ITALIC, theirs: nil) do |home, note_id|
      row = home.pending_conflicts.first
      row.asked_fields.should eq(["rich_spans"])
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      Burl::Notes.new(home.db).find(note_id).not_nil!.rich_spans.should be_nil
      home.pending_conflict_count.should eq(0)
    end
  end

  it "refuses theirs' formatting across text both sides changed, and leaves the row queued" do
    with_queued_spans_conflict(base: nil, mine: ITALIC, theirs: BOLD, home_edits_body: true) do |home, note_id|
      row = home.pending_conflicts.first
      row.asked_fields.should eq(["rich_spans"])
      raised = expect_raises(Burl::Conflicts::Refused) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      end
      raised.reason.should contain("not theirs' text")
      raised.reason.should contain("in the editor")
      note = Burl::Notes.new(home.db).find(note_id).not_nil!
      note.rich_spans.should eq(ITALIC)
      note.body.should start_with("one, rewritten at home")
      home.pending_conflict_count.should eq(1)
      home.merkle.consistent?.should be_true
      # Mine is still an answer, and the honest one.
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
      home.pending_conflict_count.should eq(0)
    end
  end

  it "settles the field once the note holds theirs' spans" do
    with_queued_spans_conflict(base: nil, mine: ITALIC, theirs: BOLD) do |home, note_id|
      Burl::Notes.new(home.db).set_rich_spans(note_id, BOLD)
      row = home.pending_conflicts.first
      row.settled_fields.should eq(["rich_spans"])
      row.nothing_to_decide?.should be_true
    end
  end

  # --- the tree-move cycle (#358) --------------------------------------

  # A note on what these examples can and cannot reach, measured by
  # mutation on 2026-09-10. Reverting #358's *queue-side* fix -- parking
  # the tree root in `theirs_hash` again -- makes every example in this
  # section error at **queue** time, inside `with_queued_cycle_conflict`,
  # with `Import.assert_conflict_kinds!`'s message (#377). The read below
  # never runs. So the later guard pre-empts the earlier one's test: both
  # are load-bearing and the coverage is real, but the read-time claim
  # here is currently proved only *through* #377, and whoever removes
  # that guard will find these examples testing something they believed
  # was covered one layer up. The resolve-side fix (`would_cycle?` in
  # `#apply_scalars!`) is reached directly; reverting it fails the
  # refusal examples on the exception class, because `Notes#move` raises
  # its own `CycleError` -- what #358 adds there is the class, the
  # message, and that nothing is applied before the refusal.

  # The read that used to raise. `#pending_conflicts` is what the app
  # calls on the line after a conflicted drain, so a row this could not
  # resolve was not a wrong answer somewhere later -- it was the panel
  # never opening.
  it "reads a cycle-move row back rather than raising on theirs' hash" do
    with_queued_cycle_conflict do |home, _, _alpha, beta|
      pending = home.pending_conflicts
      pending.size.should eq(1)
      row = pending.first
      row.scalar?.should be_true
      row.note_title.should eq("Alpha")
      # The one field the two sides disagree about, rendered off theirs'
      # *note* object -- a tree root has no fields to render.
      row.theirs_text.should eq("parent: #{beta.stable_id}")
      row.mine_text.should eq("parent: (unset)")
      row.base_text.should eq("parent: (unset)")
    end
  end

  it "keeps mine's arrangement when a cycle row is resolved as mine" do
    with_queued_cycle_conflict do |home, _, alpha, beta|
      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)

      notes = Burl::Notes.new(home.db)
      notes.find(beta.id).not_nil!.parent_id.should eq(alpha.id)
      notes.find(alpha.id).not_nil!.parent_id.should be_nil
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  # Both answers to a conflict discard something somebody wrote, and this
  # is the row where one of them cannot be given at all: applying theirs'
  # parent while mine's move stands would make Alpha its own ancestor,
  # and a cycle is not a lost edit -- `Notes#subtree`'s recursive CTE and
  # `Merkle#touch!`'s walk up the parents both stop terminating on one.
  #
  # Three assertions, and the last two are the ones with teeth: a
  # refusal that had already written half the fields, or that had retired
  # the row on its way out, would leave the person worse off than the
  # crash did.
  it "refuses theirs on a cycle row while the move would still cycle" do
    with_queued_cycle_conflict do |home, _, alpha, beta|
      row = home.pending_conflicts.first
      expect_raises(Burl::Conflicts::Error, /no tree can hold/) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      end

      notes = Burl::Notes.new(home.db)
      notes.find(alpha.id).not_nil!.parent_id.should be_nil
      notes.find(beta.id).not_nil!.parent_id.should eq(alpha.id)
      home.pending_conflict_count.should eq(1)
      home.merkle.consistent?.should be_true
    end
  end

  # #378: the refusal is a `Conflicts::Refused`, and the type is the
  # whole of what a screen has to go on.
  #
  # `Conflicts::Error` covers three other raises in this module -- `no
  # note <stable id>`, `unknown scalar field`, `Edited resolution ...
  # needs edited_text` -- and every one of them is a machine reason
  # nobody at a keyboard can act on. A caller that rescued the base
  # class and showed `#message` would put one of those in front of a
  # person the first time a row went wrong, which is why `App` matches
  # on this subclass and falls back to its fixed acknowledgement for the
  # rest.
  #
  # The base class is asserted too, and not as decoration: `cli.cr`
  # catches `Conflicts::Error` and every existing caller of this path
  # rescues it, so a subclass that broke that relationship would turn
  # one crash into another somewhere nobody is looking.
  it "raises the refusal as a Refused, which is still a Conflicts::Error" do
    with_queued_cycle_conflict do |home, _, _alpha, _beta|
      row = home.pending_conflicts.first
      raised = expect_raises(Burl::Conflicts::Refused) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      end
      raised.should be_a(Burl::Conflicts::Error)

      # The half addressed to a person: what is wrong and both
      # recoveries, and no `conflict <id>` preamble -- a panel titled
      # with the row it is showing would only be repeating itself.
      raised.reason.should start_with("theirs files this note under one of its own")
      raised.reason.should contain("Move that descendant out first")
      raised.reason.should contain("resolve as mine")
      raised.reason.should_not contain("conflict #{row.id}")

      # ...and the terminal's spelling, unchanged by #378 so that the
      # CLI prints exactly the sentence it printed before.
      raised.message.should eq(
        "conflict #{row.id} cannot be resolved as theirs: #{raised.reason}")
    end
  end

  # The property the app's rescue branch exists to guarantee, asserted
  # against the refusal that now takes a different arm of it (#378).
  #
  # Deliberately overlapping the example three above rather than trusting
  # it: that one is about the engine refusing, this one is about the
  # refusal being *repeatable*, which is the thing a panel that holds
  # still depends on. Press "Take theirs" again and the same row raises
  # the same sentence over an unchanged tree -- so a person who has read
  # the message and not yet acted on it has lost nothing, and a person
  # who pressed twice has not half-applied theirs.
  it "leaves the row queued and the tree untouched however often theirs is pressed" do
    with_queued_cycle_conflict do |home, _, alpha, beta|
      row = home.pending_conflicts.first
      3.times do
        expect_raises(Burl::Conflicts::Refused, /no tree can hold/) do
          home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
        end
      end

      notes = Burl::Notes.new(home.db)
      notes.find(alpha.id).not_nil!.parent_id.should be_nil
      notes.find(beta.id).not_nil!.parent_id.should eq(alpha.id)
      # Every scalar theirs would have written, still mine's. `title` is
      # the one an apply that ran the fields loop before the cycle check
      # would have moved, which is the ordering #358 put the check ahead
      # of and this is the standing guard on.
      notes.find(alpha.id).not_nil!.title.should eq("Alpha")

      # The row is still a row: same id, still unresolved, still
      # readable -- which is what makes the panel's "press again" a
      # retry rather than a click into nothing.
      still = home.pending_conflicts
      still.size.should eq(1)
      still.first.id.should eq(row.id)
      home.merkle.consistent?.should be_true
    end
  end

  # ...and it is a refusal, not a verdict. Move the descendant out and
  # the same row takes theirs, which is exactly the recovery the message
  # names — and the reason `#differing_fields` is recomputed at resolve
  # time rather than recorded at queue time.
  it "applies theirs once the tree can hold the move" do
    with_queued_cycle_conflict do |home, _, alpha, beta|
      notes = Burl::Notes.new(home.db)
      notes.move(beta.id, nil, notes.find(beta.id).not_nil!.sort_key)

      row = home.pending_conflicts.first
      home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)

      notes.find(alpha.id).not_nil!.parent_id.should eq(beta.id)
      home.pending_conflict_count.should eq(0)
      home.merkle.consistent?.should be_true
    end
  end

  # The invariant #360's narrowing must not simplify away, stated as an
  # example rather than left to the comment that argues it.
  #
  # On this row base and mine *agree* about `parent`: home never moved
  # Alpha -- what home moved was Beta, and no hash on this row names
  # Beta. So the three objects say "theirs is the only side that touched
  # parent, take it", and the tree says the opposite. A narrowing that
  # excluded a field on base == mine would drop `parent` here, which is
  # the only field this row carries: an empty, unanswerable row whose
  # resolution silently did nothing, in place of the refusal below.
  #
  # The first assertion is the premise, and it is asserted rather than
  # described so that a change making these two objects disagree fails
  # here instead of quietly making the rest of the example vacuous.
  it "keeps parent contested on a cycle row, where base and mine agree about it" do
    with_queued_cycle_conflict do |home, _, alpha, beta|
      base_hash, mine_hash = home.db.query_one(
        "SELECT base_hash, mine_hash FROM merge_conflicts", as: {Bytes?, Bytes?}).map { |b| hash_hex?(b) }
      base = home.merkle.note_object(base_hash.not_nil!)
      mine = home.merkle.note_object(mine_hash.not_nil!)
      base.parent_stable_id.should eq(mine.parent_stable_id)

      row = home.pending_conflicts.first
      row.theirs_text.should eq("parent: #{beta.stable_id}")

      expect_raises(Burl::Conflicts::Error, /no tree can hold/) do
        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
      end
      Burl::Notes.new(home.db).find(alpha.id).not_nil!.parent_id.should be_nil
      home.pending_conflict_count.should eq(1)
    end
  end

  # ------------------------------------------------------------------
  # #567: a queued row whose incoming side this build cannot parse
  # ------------------------------------------------------------------
  #
  # **The fixture plants bytes rather than bumping a tag**, and that is
  # the only way this arm is reachable at all. The defect appears when a
  # serialisation bump leaves a queued row naming objects written in a
  # retired tag -- but a build can only *write* its current tag, so a
  # spec cannot produce the state by using the engine. Planting an
  # object whose first netstring is a retired tag reproduces exactly
  # what the parser meets: `object(hash)` finds it and `.parse_note`
  # raises on the tag.
  #
  # It is deliberately a tag no build writes any more rather than a
  # corrupt body: the row is **well formed and unreadable**, which is
  # the distinction the whole repair rests on.
  describe "a row whose incoming side is at a retired tag (#567)" do
    it "lists the row instead of raising, and says why" do
      with_queued_scalar_conflict do |home, _, _|
        # The control: readable before stranding, so a green below
        # cannot come from a queue that was never populated.
        Burl::Conflicts.pending(home).size.should eq(1)
        Burl::Conflicts.pending(home).first.unreadable?.should be_false

        strand(home)
        rows = Burl::Conflicts.pending(home)
        rows.size.should eq(1)
        rows.first.unreadable?.should be_true
        rows.first.theirs_text.should be_nil
        rows.first.unreadable_reason.not_nil!.should contain("burl-note-v6")
      end
    end

    # The parity #567's amplification is about: `pending_count` resolves
    # no objects, so a listing that DROPPED a row would leave the footer
    # advertising a number the panel cannot show. C2 drops nothing, and
    # this pins that rather than leaving it true by today's shape.
    it "keeps the listing and the count in step" do
      with_queued_scalar_conflict do |home, _, _|
        strand(home)
        Burl::Conflicts.pending(home).size.should eq(Burl::Conflicts.pending_count(home))
      end
    end

    # **Mine is the arm that proves the fix, and it asserts on the ROW.**
    # Mine takes no write path, so with the guard below the resolution
    # dispatch it fell through to `claim_resolution!` and stamped the row
    # resolved -- the person losing a conflict they were never shown,
    # and the row taking its pins and GC roots with it.
    #
    # **The raise is caught rather than `expect_raises`d, deliberately.**
    # `expect_raises` fires first on the broken build -- "nothing was
    # raised" -- so the `resolved_at` assertion never runs, and the arm
    # would prove a refusal happened rather than that the row survived.
    # Measured: neutering the guard failed this example on the
    # expectation, not on the row. Swallowing the refusal puts the row
    # assertion on **both** builds, which is what makes it the tell.
    it "refuses Mine, and leaves the row queued" do
      with_queued_scalar_conflict do |home, _, _|
        strand(home)
        id = home.db.scalar("SELECT id FROM merge_conflicts WHERE resolved_at IS NULL").as(Int64)
        refused = begin
          Burl::Conflicts.resolve!(home, id, Burl::Conflicts::Resolution::Mine)
          nil
        rescue ex : Burl::Conflicts::Refused
          ex
        end
        home.db.scalar("SELECT resolved_at FROM merge_conflicts WHERE id = ?", id).should be_nil
        Burl::Conflicts.pending(home).size.should eq(1)
        refused.should_not be_nil
      end
    end

    # Theirs must refuse **before the dispatch**, and the tell is the
    # exception CLASS, not the absence of a write.
    #
    # **A no-write assertion here would be vacuous and was cut.**
    # Unguarded, `resolve!` dispatches to `apply_scalars!`, which raises
    # at `note_object` on its tenth line -- its first write is far
    # below, after the cycle check. So the note's fields are unchanged
    # on the broken build too, and "nothing was written" is green either
    # way. **A no-write assertion is only a tell when a write is
    # reachable without the guard.**
    #
    # What does differ: unguarded raises `Merkle::Error`, which is in no
    # rescue list and takes the window with it; guarded raises
    # `Refused`, which the panel renders through `ex.reason`. The reason
    # is asserted non-empty because an empty one is a blank line under
    # the row -- refusing without saying why is its own defect.
    it "refuses Theirs as a Refused carrying a reason, not as the parser's error" do
      with_queued_scalar_conflict do |home, _, _|
        strand(home)
        id = home.db.scalar("SELECT id FROM merge_conflicts WHERE resolved_at IS NULL").as(Int64)
        ex = expect_raises(Burl::Conflicts::Refused) do
          Burl::Conflicts.resolve!(home, id, Burl::Conflicts::Resolution::Theirs)
        end
        ex.reason.should_not be_empty
        ex.reason.should contain("burl-note-v6")
        home.db.scalar("SELECT resolved_at FROM merge_conflicts WHERE id = ?", id).should be_nil
      end
    end

    # **The discriminator, and it needs two rows to exist at all.**
    # The repair must not switch the path off: a row this build CAN
    # read must still list and still resolve **while a stranded row
    # sits in the same queue**.
    #
    # The earlier version of this example carried this title over a
    # one-row fixture and never called `strand` -- it asserted that an
    # ordinary scalar conflict resolves, which the rest of this file
    # covers many times over. The name would have been read as evidence
    # that the guard discriminates within one queue, and nothing tested
    # that. It is fixed by the fixture rather than by adding a call:
    # with one row, stranding it leaves nothing readable to resolve.
    it "lists and resolves a readable row beside a stranded one" do
      with_queued_mixed_conflicts do |home, _|
        strand(home)
        rows = Burl::Conflicts.pending(home)
        # Both rows come back -- the amplification is what C2 repairs.
        rows.size.should eq(2)
        rows.count(&.unreadable?).should eq(1)
        rows.count { |r| !r.unreadable? }.should eq(1)
        # And the stranded one is the SCALAR row, which is the
        # mechanism: a note-tag bump cannot reach a block row's sides.
        rows.find(&.unreadable?).not_nil!.scalar?.should be_true

        readable = rows.find { |r| !r.unreadable? }.not_nil!
        Burl::Conflicts.resolve!(home, readable.id, Burl::Conflicts::Resolution::Theirs)
        home.db.scalar("SELECT resolved_at FROM merge_conflicts WHERE id = ?", readable.id)
          .should_not be_nil
        # The stranded row is untouched by its neighbour's resolution.
        Burl::Conflicts.pending(home).size.should eq(1)
      end
    end
  end
end
