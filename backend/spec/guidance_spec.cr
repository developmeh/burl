require "./spec_helper"

# #525's storage, drain and revert slice.
#
# Paul's scope, 2026-09-12, was one question with two halves:
#
# > I want to poc the change hung off with history and merge. if that
# > turns out to be too hard we can flip back
#
# So: can an object of its own kind, hung off a note by a named field,
# **three-way merge on a drain** and **be reverted by `Checkout`**?
# Both answers are yes, and on 2026-09-21 Paul ruled that this shape
# lands. Everything else #525 describes — acceptance, the cascade, the
# `enable` pin, the MCP tool, the UI — is deliberately absent, and its
# absence is the scope of this slice rather than an omission.
#
# ## Why the fixtures go through the real verbs
#
# `import_spec.cr`'s rule, for its reason: the tiers are defined over
# **line identity**, so a fixture that minted identities by hand would
# prove nothing about the drain. `Guidance#set` takes a whole document
# and keeps the id of every line whose text it keeps, pairing a line
# edited in place with the line it replaced; `Guidance#set_line` edits
# one line by id. The examples under "a whole-document save" drain two
# `#set`s; the rest edit by id, so each names the line it means.
private DEVICE = "guidance-poc-device"

private def with_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      Burl::Guidance.new(home.db).set(note.id,
        ["prefer short sentences", "cite the ticket", "never guess a number"])
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db), Burl::Guidance.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def guidance_of(db : Burl::Database, title : String) : Array(String)
  Burl::Guidance.new(db.db).of(note_titled(db, title).id).map(&.text)
end

private def guidance_line_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Guidance.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

describe "#525: guidance as an object hung off a note" do
  describe "the object" do
    # The premise everything else rests on. If guidance did not enter
    # the note's hash, the drain could not see it and `Checkout` would
    # have nothing to restore — both halves below would be testing a
    # feature that does not exist.
    it "enters the note's hash, so a guidance edit moves the tree" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        guidance = Burl::Guidance.new(db.db)
        merkle = Burl::Merkle.new(db.db)

        bare = merkle.hash_of(note.id)
        guidance.set(note.id, ["prefer short sentences"])
        with_guidance = merkle.hash_of(note.id)
        with_guidance.should_not eq(bare)

        # And the body did not move: this is a field of its own, not
        # text smuggled into the note.
        note_titled(db, "Alpha").body.should eq("one")
      end
    end

    it "is an object of kind 'guidance' that the note names in a field" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        Burl::Guidance.new(db.db).set(note.id, ["a", "b"])
        merkle = Burl::Merkle.new(db.db)

        object = merkle.note_guidance(merkle.hash_of(note.id).not_nil!)
        object.should_not be_nil
        object.not_nil!.blocks.size.should eq(2)
        merkle.object_kind(object.not_nil!.hash).should eq("guidance")

        # Its members are ordinary block objects, which is what buys the
        # line-level merge a scalar field could not have.
        object.not_nil!.blocks.each do |block_hash|
          merkle.object_kind(block_hash).should eq("block")
        end
      end
    end

    # A note with no guidance must serialise the way it did before the
    # field existed — a `-` marker and no object. Otherwise every note
    # in every file would acquire a guidance object on rehash, and the
    # store would grow by one object per note for a feature nobody used.
    it "costs a note without guidance nothing but a marker" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        merkle = Burl::Merkle.new(db.db)
        merkle.note_object(merkle.hash_of(note.id).not_nil!).guidance.should be_nil
        merkle.note_guidance(merkle.hash_of(note.id).not_nil!).should be_nil
      end
    end

    # The rebuild and the incremental path reach a note's guidance by
    # different queries — `#guidance_blob` per note against
    # `#all_guidance_blocks` in one — and they have to spell the same
    # bytes. This is the question `#consistent?` exists to ask.
    it "hashes identically through the incremental path and the rebuild" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        guidance = Burl::Guidance.new(db.db)
        a = notes.create(nil, "Alpha", body: "one")
        b = notes.create(nil, "Beta", body: "two")
        guidance.set(a.id, ["only on alpha"])
        guidance.set(b.id, ["only on beta", "second line"])
        Burl::Merkle.new(db.db).consistent?.should be_true
      end
    end
  end

  # ------------------------------------------------------------------
  # HALF 1: does it merge on a drain?
  # ------------------------------------------------------------------
  describe "the drain" do
    # The source read asks whether `guidance_blocks` EXISTS (plan 280,
    # lane-guidancedrain), as the annotations read already did (c86cf5b4).
    # It used to take any SQLite error from its SELECT as "the source has
    # no guidance_blocks", so a table that is there but cannot be read
    # drained as "no guidance" -- and with a base that had guidance, "no
    # guidance" in theirs reads as theirs having deleted every line. A
    # table missing a column the read names is that case.
    it "refuses a drain whose copy's guidance_blocks is present but unreadable" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, guidance|
          # An edit to the guidance itself, so the drain has to read theirs.
          guidance.set_line(guidance_line_sid(copy, "Alpha", 1), "cite the ticket URL")
        end
        raw = DB.open("sqlite3://#{copy_path}")
        begin
          # Rebuilt without rich_spans and nothing else: its declared
          # reference to notes stays, so the drain's declared-reference
          # check (plan 280, rule:importdeclaredfk) passes and this reaches
          # the guidance read it is about.
          raw.exec "PRAGMA foreign_keys = OFF"
          raw.exec <<-SQL
            CREATE TABLE broken (
                id         INTEGER PRIMARY KEY,
                note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                ordinal    TEXT NOT NULL,
                text       TEXT NOT NULL DEFAULT '',
                stable_id  TEXT NOT NULL UNIQUE,
                UNIQUE (note_id, ordinal)
            ) STRICT
            SQL
          raw.exec "INSERT INTO broken SELECT id, note_id, ordinal, text, stable_id FROM guidance_blocks"
          raw.exec "DROP TABLE guidance_blocks"
          raw.exec "ALTER TABLE broken RENAME TO guidance_blocks"
          raw.query_all("SELECT \"table\" FROM pragma_foreign_key_list('guidance_blocks')", as: String).should eq(["notes"])
        ensure
          raw.close
        end
        before = guidance_of(home, "Alpha")
        root_before = home.merkle.root_hash

        expect_raises(Exception, /rich_spans/) do
          home.import_from!(copy_path)
        end

        before.size.should eq(3)
        guidance_of(home, "Alpha").should eq(before)
        home.merkle.root_hash.should eq(root_before)
      end
    end

    # The other side: a copy with NO guidance_blocks table, as a build from
    # before #525 wrote it, is ordinary and drains -- so a fix that refused
    # every drain would fail here. The copy is taken before the note has
    # guidance, so neither its tree nor its rows ever held any, and then
    # the table is dropped: the shape of the file it stands for. NOT a
    # test of the sqlite_master guard's "absent" branch: the drain opens
    # its scratch copy through `Database.open`, whose `Migrate.run` creates
    # the missing table first, so the read always finds one. Measured: the
    # same example passes with the guard replaced by an unconditional read
    # (lane-guidancedrain).
    it "still drains a copy whose guidance_blocks was dropped (the scratch's migration recreates it)" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          note = Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
          home.save
          home.publish_copy_to(copy_path)
          Burl::Guidance.new(home.db).set(note.id,
            ["prefer short sentences", "cite the ticket", "never guess a number"])
          home.save
          with_copy(copy_path) do |copy, notes, _|
            notes.rename(note_titled(copy, "Alpha").id, "Alpha from the copy")
          end
          raw = DB.open("sqlite3://#{copy_path}")
          begin
            raw.exec "DROP TABLE guidance_blocks"
          ensure
            raw.close
          end
          before = guidance_of(home, "Alpha")

          home.import_from!(copy_path)

          before.size.should eq(3)
          guidance_of(home, "Alpha from the copy").should eq(before)
        end
      end
    end

    it "carries theirs' guidance edit when mine did not touch it" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 1), "cite the ticket URL")
        end
        # Home moves elsewhere, so the merged tree is genuinely a merge
        # rather than theirs' tree adopted whole.
        Burl::Notes.new(home.db).rename(note_titled(home, "Alpha").id, "Alpha renamed")
        home.save

        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        result.conflict_count.should eq(0)
        guidance_of(home, "Alpha renamed").should eq(
          ["prefer short sentences", "cite the ticket URL", "never guess a number"])
      end
    end

    # The tier that makes this shape worth having at all. Both sides
    # edit guidance, on **different lines**, and both edits survive —
    # which is exactly what a scalar field could not do: last-writer
    # wins would silently discard one of them.
    it "merges both sides' guidance edits line by line" do
      with_fork do |home, copy_path, _|
        theirs_sid = ""
        with_copy(copy_path) do |copy, _, guidance|
          theirs_sid = guidance_line_sid(copy, "Alpha", 2)
          guidance.set_line(theirs_sid, "never guess a number, measure it")
        end
        Burl::Guidance.new(home.db).set_line(
          guidance_line_sid(home, "Alpha", 0), "prefer short sentences, always")
        home.save

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(0)
        # Mine's line 0 edit AND theirs' line 2 edit, both present.
        guidance_of(home, "Alpha").should eq([
          "prefer short sentences, always",
          "cite the ticket",
          "never guess a number, measure it",
        ])
      end
    end

    # A guidance edit with **no body edit at all** is the case the
    # planner's early `return` would have swallowed: that branch fires
    # when theirs' body did not move. Kept as its own example because a
    # fixture that also edited the body would pass whether or not the
    # guidance branch ran.
    it "sees a guidance-only divergence, with no body change on either side" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 0), "prefer SHORT sentences")
        end
        Burl::Guidance.new(home.db).set_line(
          guidance_line_sid(home, "Alpha", 2), "never guess a number, ever")
        home.save

        before = note_titled(home, "Alpha").body
        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        guidance_of(home, "Alpha").should eq([
          "prefer SHORT sentences",
          "cite the ticket",
          "never guess a number, ever",
        ])
        # Nothing touched the body on either side, and nothing did here.
        note_titled(home, "Alpha").body.should eq(before)
      end
    end

    it "carries guidance on a note that arrives whole" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, notes, guidance|
          fresh = notes.create(nil, "Gamma", body: "new over there")
          guidance.set(fresh.id, ["gamma's own rule"])
        end
        Burl::Notes.new(home.db).rename(note_titled(home, "Alpha").id, "Alpha renamed")
        home.save

        home.import_from!(copy_path)
        # A note arriving whole arrives with everything it has. Dropping
        # guidance here would be silent: the note would land looking
        # complete, with no conflict and nothing in the report.
        guidance_of(home, "Gamma").should eq(["gamma's own rule"])
      end
    end

    # **This example was `"REFUSES a guidance conflict rather than
    # queueing one it cannot resolve"`, and its going red is what said
    # the column had taken this path over.**
    #
    # What it used to assert, so the retraction names the old answer
    # rather than erasing it: the drain raised `Import::Error` at queue
    # time -- `/nowhere to queue it/` -- because a guidance line's three
    # sides are ordinary block objects, so `Import.assert_conflict_kinds!`
    # found the row *well-formed*, while `merge_conflicts` had no column
    # saying which block set it named and `Conflicts.resolve!` wrote
    # through `Blocks#set_text`, which is `blocks` only. Queued without
    # the column, that row raised on Theirs, raised on Edited and
    # silently succeeded on Mine.
    #
    # **The setup below is byte-identical to the refusal's.** Only the
    # expectation moved, which is the whole evidential value: a flipped
    # example whose fixture also changed would prove nothing about the
    # routing, because it would no longer be the same drain.
    it "queues a guidance conflict as an ordinary row naming its block set" do
      with_fork do |home, copy_path, _|
        sid = guidance_line_sid(home, "Alpha", 0)
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 0), "theirs rewrote this line")
        end
        Burl::Guidance.new(home.db).set_line(sid, "mine rewrote it differently")
        home.save

        home.import_from!(copy_path)

        rows = home.pending_conflicts
        rows.size.should eq(1)
        row = rows.first
        row.block_stable_id.should eq(sid)
        row.guidance?.should be_true
        row.block_set.should eq("guidance")
        row.scalar?.should be_false
        # Not a smart-view clause. **This line does NOT pin the
        # `&& !guidance` in `Conflicts.pending`'s `view`** and saying it
        # did would be a false justification on an assertion that
        # cannot fail: "Alpha" is markdown, so `view` is false here on
        # the format test alone and stays false with that guard
        # deleted. The example below, on a note that really is
        # `VIEW_FORMAT`, is what pins it.
        row.view?.should be_false
        row.theirs_text.should eq("theirs rewrote this line")
        # Mine read live off `guidance_blocks`, not off `mine_hash`'s
        # frozen object: #384's rule, which the row inherits only
        # because `#pending` joins the guidance table too.
        row.mine_text.should eq("mine rewrote it differently")
      end
    end

    # A Theirs resolution on a guidance row goes through `Guidance#set_line`,
    # whose rows and rehash now commit as one transaction. `Conflicts.resolve!`
    # writes FIRST and stamps the row resolved AFTER, so a write that rolls
    # back leaves the conflict pending and the line untouched -- never a
    # resolution recorded and not applied. The failure is injected through a
    # trigger that aborts the rehash's object insert, because `resolve!`
    # builds its own `Guidance` and has no merkle to swap; the message is
    # asserted by name so a fixture that failed for any other reason (a
    # refused write, say) cannot pass for this one.
    it "a guidance resolution whose rehash fails records nothing" do
      with_fork do |home, copy_path, _|
        sid = guidance_line_sid(home, "Alpha", 0)
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 0), "theirs rewrote this line")
        end
        Burl::Guidance.new(home.db).set_line(sid, "mine rewrote it differently")
        home.save
        home.import_from!(copy_path)
        row = home.pending_conflicts.first
        row.guidance?.should be_true

        # TEMP: a trigger in the file is a schema change the write guard refuses.
        home.db.exec "CREATE TEMP TRIGGER inject_rehash_failure BEFORE INSERT ON objects " \
                     "BEGIN SELECT RAISE(ABORT, 'injected: the rehash failed'); END"
        expect_raises(Exception, /injected: the rehash failed/) do
          Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
        end
        home.db.exec "DROP TRIGGER temp.inject_rehash_failure"

        home.pending_conflicts.map(&.id).should eq([row.id])
        Burl::Guidance.new(home.db).of(note_titled(home, "Alpha").id).find! { |l| l.stable_id == sid }
          .text.should eq("mine rewrote it differently")
      end
    end

    # **What pins the `&& !guidance` in `Conflicts.pending`'s `view`,
    # which the example above cannot.**
    #
    # A note in `VIEW_FORMAT` can carry guidance like any other, and
    # guidance is prose for a model -- it is the case the smart-view
    # carve-out exists to *exclude*, not an instance of it. Without the
    # guard this row comes back `view?` true, because `view` was
    # `!scalar && format == VIEW_FORMAT` and a guidance row is not
    # scalar: the panel would render it as a structured value and
    # `Conflicts.resolve!` would refuse `Edited` with the smart-view
    # sentence, on a line that is a span of text like any other.
    #
    # The positive control is not here and does not need to be:
    # `smart_view_import_spec.cr` already asserts `view?` **true** on a
    # real clause conflict, twice. Those two going green while this one
    # goes green is the pair that says the guard discriminates rather
    # than simply switching the feature off.
    it "a guidance conflict on a smart view is not a clause conflict" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          view = Burl::Notes.new(home.db).create(nil, "A view",
            body: "find:burl", format: Burl::Note::VIEW_FORMAT)
          Burl::Guidance.new(home.db).set(view.id, ["prefer short sentences"])
          home.save
          home.publish_copy_to(copy_path)

          # `Notes#all` excludes views unless asked (`all(including_views:
          # true)`), so the shared `note_titled`/`guidance_line_sid`
          # helpers cannot see this note at all. Looked up directly
          # rather than by widening a helper five other examples share.
          sid = Burl::Guidance.new(home.db).of(view.id).first.stable_id
          with_copy(copy_path) do |copy, notes, guidance|
            their_view = notes.all(including_views: true).find { |n| n.title == "A view" }.not_nil!
            guidance.set_line(guidance.of(their_view.id).first.stable_id, "theirs rewrote the rule")
          end
          Burl::Guidance.new(home.db).set_line(sid, "mine rewrote the rule")
          home.save

          home.import_from!(copy_path)
          row = home.pending_conflicts.first
          # The control that the fixture is the one this example needs:
          # without a `VIEW_FORMAT` note the assertion below is the
          # vacuous one it replaced.
          Burl::Notes.new(home.db).all(including_views: true)
            .find { |n| n.title == "A view" }.not_nil!
            .format.should eq(Burl::Note::VIEW_FORMAT)
          row.guidance?.should be_true
          row.view?.should be_false
        end
      end
    end
    # ARM 1 of the deletion: the routing writes `guidance_blocks` and
    # **does not touch `blocks`**.
    #
    # The negative half is the half that matters. An example asserting
    # only that the guidance line ends up as theirs would pass against a
    # build whose resolver fell back to `Blocks#set_text` for some rows
    # and happened to write this one correctly; asserting the note's
    # body is untouched is what goes red when the routing is *neutered*
    # rather than only when it is removed.
    it "resolving a guidance conflict as theirs writes guidance, not the body" do
      with_fork do |home, copy_path, _|
        sid = guidance_line_sid(home, "Alpha", 0)
        with_copy(copy_path) do |copy, _, guidance|
          # Theirs styles its line, so the span assertion below can
          # fail: without it, a resolver writing the text alone would
          # look identical to one writing text and spans together.
          guidance.set_line(guidance_line_sid(copy, "Alpha", 0), "theirs rewrote this line",
            %q([{"start":0,"end":6,"kind":"bold"}]))
        end
        Burl::Guidance.new(home.db).set_line(sid, "mine rewrote it differently")
        home.save
        body_before = note_titled(home, "Alpha").body

        home.import_from!(copy_path)
        home.resolve_conflict!(home.pending_conflicts.first.id,
          Burl::Conflicts::Resolution::Theirs)

        guidance_of(home, "Alpha").first.should eq("theirs rewrote this line")
        # Theirs' FORMATTING too, in the same write (#506): a span is a
        # byte offset into the text beside it, so writing the text
        # alone would leave mine's bold over theirs' words. That is the
        # corruption the three-argument `Guidance#set_line` exists for,
        # and this is the assertion that makes the two-argument call a
        # red rather than a comment nobody checks.
        home.db.scalar("SELECT rich_spans FROM guidance_blocks WHERE stable_id = :sid", sid)
          .as(String).should eq(%q([{"start":0,"end":6,"kind":"bold"}]))
        note_titled(home, "Alpha").body.should eq(body_before)
        home.pending_conflict_count.should eq(0)
      end
    end

    # The same routing through `Edited`, which is the other arm that
    # raised `Blocks::Error` before the column and the one that carries
    # a person's typed string.
    it "resolving a guidance conflict as edited writes the typed line to guidance" do
      with_fork do |home, copy_path, _|
        sid = guidance_line_sid(home, "Alpha", 0)
        with_copy(copy_path) do |copy, _, guidance|
          guidance.set_line(guidance_line_sid(copy, "Alpha", 0), "theirs rewrote this line")
        end
        # Mine carries a span, and that is load-bearing rather than
        # decoration: the assertion below is that `Edited` **clears**
        # them, and on a line that never had any it could not fail.
        Burl::Guidance.new(home.db).set_line(sid, "mine rewrote it differently",
          %q([{"start":0,"end":4,"kind":"bold"}]))
        home.save
        home.db.scalar("SELECT rich_spans FROM guidance_blocks WHERE stable_id = :sid", sid)
          .should_not be_nil

        home.import_from!(copy_path)
        home.resolve_conflict!(home.pending_conflicts.first.id,
          Burl::Conflicts::Resolution::Edited, "a line somebody typed")

        guidance_of(home, "Alpha").first.should eq("a line somebody typed")
        # `Edited` clears the spans on a guidance line for the reason it
        # clears them on a block (#506, Paul 2026-09-10): hand-typed
        # text has no offsets to re-map, so the honest value is none.
        # Writing the text alone would leave mine's bold sitting over
        # whatever now occupies bytes 0..4 of a line nobody styled --
        # the corruption, not the annoyance.
        home.db.scalar("SELECT rich_spans FROM guidance_blocks WHERE stable_id = :sid", sid)
          .should be_nil
      end
    end

    # ARM 2, the no-standing case: the population this routing does
    # **not** apply to, where the correct behaviour is that nothing
    # changed. A guard has two failure modes and every test is built
    # around the first; this is the second.
    #
    # It must stay green through the neuter that turns the two above
    # red. A body conflict resolving to the body is what the resolver
    # did before #525 and what it must go on doing.
    it "an ordinary body conflict still resolves into the body" do
      with_fork do |home, copy_path, _|
        # `Blocks#set_text` on a SHARED stable id, with texts that have
        # NOTHING in common -- `conflicts_spec.cr`'s
        # `with_queued_formatting_conflict` idiom, down to the strings.
        # Two separate traps sit between the obvious fixture and a
        # queued row, and both were hit writing this:
        #
        #   * `Notes#set_body` on each side **re-mints stable ids**, so
        #     the two have no line in common and the three-way tiers
        #     never fire.
        #   * Texts that differ from base but agree with each other
        #     structurally MERGE. "mine changed two" against "theirs
        #     changed two" from base "two" is a clean `Diff3` merge, not
        #     a conflict -- correct behaviour, and it queues nothing.
        #
        # Both failures look identical from outside: `conflict_count`
        # is 0 and `pending_conflicts` is empty. The `conflict_count`
        # assertion below is what separates "the fixture built no
        # conflict" from "the queue cannot see the row", which are the
        # two things a bare `rows.size` cannot tell apart.
        alpha = note_titled(home, "Alpha")
        sid = Burl::Blocks.new(home.db).of(alpha.id)[1].stable_id
        with_copy(copy_path) do |copy, _, _|
          Burl::Blocks.new(copy.db).set_text(sid, "THEIRS on the train")
        end
        Burl::Blocks.new(home.db).set_text(sid, "MINE at the desk")
        home.save
        guidance_before = guidance_of(home, "Alpha")
        # The population this example claims is untouched, asserted to
        # be non-empty first: `[] == []` passes for a resolver that
        # deleted every line, and "guidance unchanged" over nothing is
        # not a statement about guidance.
        guidance_before.size.should eq(3)

        result = home.import_from!(copy_path)
        result.conflict_count.should eq(1)
        rows = home.pending_conflicts
        rows.size.should eq(1)
        row = rows.first
        row.guidance?.should be_false
        row.block_set.should eq("body")

        home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs)
        note_titled(home, "Alpha").body.should eq("one\nTHEIRS on the train\nthree")
        guidance_of(home, "Alpha").should eq(guidance_before)
      end
    end

    # **A scalar row's `block_set` is wrong, not merely unused, and this
    # is what pins the guard ORDER rather than a comment saying so.**
    #
    # The column is `NOT NULL`, so a note-scalar row -- which belongs to
    # no block set at all -- carries `'body'` because something had to
    # be written. Any reader consulting `block_set` without `scalar?` in
    # front of it would route that row down a block path, and nothing in
    # the schema can express "only consulted when not scalar".
    #
    # So the column is forced to `'guidance'` on a scalar row by hand,
    # which no drain can produce, and the resolution must be unchanged:
    # `#guidance?` tests `!scalar` first, so the lie is unreachable.
    # Deleting that `!scalar &&` turns this red and nothing else.
    it "ignores block_set on a note-scalar row, whatever it says" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, notes, _|
          notes.rename(notes.all.find { |n| n.title == "Alpha" }.not_nil!.id, "Theirs renamed it")
        end
        Burl::Notes.new(home.db).rename(note_titled(home, "Alpha").id, "Mine renamed it")
        home.save

        home.import_from!(copy_path)
        row = home.pending_conflicts.first
        row.scalar?.should be_true
        home.db.exec "UPDATE merge_conflicts SET block_set = 'guidance' WHERE id = :id", row.id

        reread = home.pending_conflicts.first
        reread.block_set.should eq("guidance")
        # The lie is in the column and it changes nothing, because every
        # reader asks `#scalar?` first.
        reread.guidance?.should be_false
        home.resolve_conflict!(reread.id, Burl::Conflicts::Resolution::Theirs)
        Burl::Notes.new(home.db).all.map(&.title).should contain("Theirs renamed it")
      end
    end
  end

  # ------------------------------------------------------------------
  # HALF 2: can `Checkout` revert it?
  # ------------------------------------------------------------------
  describe "revert" do
    # `Checkout.revert!` refuses unless the tree it rebuilds *is* the
    # target, so a revert that restored the note rows and left guidance
    # alone would not quietly do the wrong thing — it would refuse. That
    # makes this example's green a stronger statement than the
    # assertions below alone: the equality gate had to pass first.
    it "restores guidance a later edit changed" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(note.id, ["the original rule"])
        db.save
        target = db.merkle.retain!("before the guidance moved")

        guidance.set(note.id, ["a rule somebody changed", "and a second line"])
        db.save
        guidance.text(note.id).should eq("a rule somebody changed\nand a second line")

        Burl::Checkout.revert!(db, target)
        guidance.text(note.id).should eq("the original rule")
      end
    end

    it "removes guidance a note did not have at the target" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
        db.save
        target = db.merkle.retain!("before the guidance moved")

        Burl::Guidance.new(db.db).set(note.id, ["added after the target"])
        db.save

        Burl::Checkout.revert!(db, target)
        Burl::Guidance.new(db.db).of(note.id).should be_empty
      end
    end

    it "restores guidance to a note whose body also moved" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(note.id, ["keep it short"])
        db.save
        target = db.merkle.retain!("before the guidance moved")

        Burl::Blocks.new(db.db).set_text(
          Burl::Blocks.new(db.db).of(note.id)[0].stable_id, "one, edited")
        guidance.set(note.id, ["keep it long"])
        db.save

        Burl::Checkout.revert!(db, target)
        note_titled(db, "Alpha").body.should eq("one\ntwo")
        guidance.text(note.id).should eq("keep it short")
      end
    end
  end
end

# #563: a stale writer repoints `note_hashes` at an object in an older
# `NOTE_TAG`, and `#object_for` used to hand that straight to
# `.parse_note`, which refuses it -- killing burl-ui, because the
# guidance box is drawn for the selected note on every frame.
describe "a note recorded against a superseded object" do
  it "draws no guidance instead of raising" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
      Burl::Guidance.new(db.db).set(note.id, ["keep it short"])

      # The stale writer, in one row. A real 1.53.0 `burl-mcp` does this
      # by serialising the note with its own tag and repointing
      # `note_hashes`; the effect on this reader is exactly the row
      # below, and building it here means the example needs no second
      # binary.
      body = db.db.query_one("SELECT body FROM objects WHERE kind = 'note' LIMIT 1", as: String)
      # **The prefix is derived, never spelled.** This read
      # `"16:burl-note-v6,x"` until #563's footer slice, and
      # `burl-note-v6` is **12** bytes -- so the netstring declared a
      # length four too long and a reader walks off the tag into the
      # body. It passed anyway, because this example reads the tag
      # through SQL (`substr(body, 1, instr(body, ','))`) and never
      # parses the netstring: green for a reason the example is not
      # about. A render seed copied the same `16:`, the frame died with
      # `netstring is not terminated`, and that is how it was found.
      stale = "burl-note-v6"
      stale_body = "#{stale.bytesize}:#{stale}," + body.byte_slice(body.index(',').not_nil! + 1)
      stale_hash = Burl::Merkle.digest(stale_body)
      db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
        Burl::Merkle.bin(stale_hash), stale_body.bytesize, stale_body
      db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?",
        Burl::Merkle.bin(stale_hash), note.id

      # The red arm: without the guard this raises
      # `Burl::Merkle::Error: ... is not a burl-note-v7 object`.
      Burl::Guidance.new(db.db).object_for(note.id).should be_nil
    end
  end

  it "still raises when the recorded hash names the wrong KIND of object" do
    # **The half that keeps ADR-0016 rule 4 loud, and the reason the
    # guard is a question rather than a rescue.** `rescue Merkle::Error`
    # around the parse would have swallowed this too, and a hash naming
    # a *block* is not a version that expired -- it is a caller or a
    # writer that is wrong, which `Merkle#note_object?`'s own header
    # says must keep raising.
    #
    # Reachable, unlike "names nothing": `note_hashes.hash REFERENCES
    # objects(hash)`, so a dangling row is refused by the foreign key
    # and this reader can never meet one. A block object is the nearest
    # fault it can actually be handed, and its tag is *current*, so
    # `.other_note_tag?` correctly declines to excuse it.
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
      block_hash = db.db.query_one("SELECT hex(hash) FROM objects WHERE kind = 'block' LIMIT 1",
        as: String).downcase
      db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?",
        Burl::Merkle.bin(block_hash), note.id

      expect_raises(Burl::Merkle::Error, /is not a #{Burl::Merkle::NOTE_TAG} object/) do
        Burl::Guidance.new(db.db).object_for(note.id)
      end
    end
  end
end
