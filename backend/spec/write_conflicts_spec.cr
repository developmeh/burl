require "./spec_helper"

# Ticket #338: the queue a *concurrent write* leaves behind.
#
# `buffer_merge_spec.cr` owns the merge's own decisions and asserts one
# row lands; this file owns what the row then is -- that it is numbered,
# that it survives lines moving under it, that answering it answers the
# whole line, and that a line which goes away takes its unanswered
# questions with it rather than leaving a count nothing can reach.
private def note_with(db : Burl::Database, body : String) : {Burl::Notes, Int64}
  notes = Burl::Notes.new(db.db)
  {notes, notes.create(nil, "Note", body: body).id}
end

private def buffer_of(base : Array(Burl::Blocks::Block)) : Array({String?, String})
  base.map { |block| {block.stable_id.as(String?), block.text} }
end

# One collision on the note's first line: the buffer says `mine`, the
# table already says `theirs`, and neither is the base. Returns the
# block the collision is anchored to.
#
# **The two texts have to disagree in the same place, and that is a
# constraint on the caller rather than on this helper.** The collision
# branch is the *last* arm of `#merge_buffer`: `Diff3.merge` is tried
# first and composes two edits that touch different parts of the line,
# which is the right answer and queues nothing. So `("mine one",
# "theirs one")` against a base of `"shared"` conflicts -- both replace
# the whole line -- while `("mine two", "theirs two")` against a base of
# `"mine one"` does **not**: one side changed the first word and the
# other the second, and Diff3 hands back `"theirs two"` with no conflict
# at all.
#
# That is not hypothetical. Three specs in this file were written that
# way, and each failed as "1 row, expected 2" or "no unresolved write
# conflict on block ..." -- which reads like the queue being broken and
# is the merge working exactly as ADR-0016 says it should. The shape
# that always collides is the one `buffer_merge_spec.cr` uses: a common
# prefix, and then each side adding something different after it.
private def collide!(notes : Burl::Notes, id : Int64, mine : String, theirs : String) : String
  base = notes.blocks.of(id)
  buffer = buffer_of(base)
  buffer[0] = {buffer[0][0], mine}
  notes.blocks.set_text(base[0].stable_id, theirs)
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
  base[0].stable_id
end

describe Burl::WriteConflicts do
  describe "the numbered list" do
    it "gives one line two incoming versions rather than two questions" do
      # The ticket's N-way case, and the reason the table has no UNIQUE
      # on the block: two assistants and the owner is three versions of
      # one line. "Keep mine / keep theirs" cannot express that, so the
      # rows sharing a block are numbered and the resolver takes a
      # number.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine one", "theirs one")
        # A second writer collides with the line as it now stands, which
        # after the first collision is `"mine one"`. Both sides add to
        # that rather than rewriting it, for the reason `#collide!`
        # spells out: two edits in different parts of one line are a
        # composable merge, not a conflict.
        base = notes.blocks.of(id)
        buffer = buffer_of(base)
        buffer[0] = {buffer[0][0], "mine one and mine again"}
        notes.blocks.set_text(block, "mine one and theirs again")
        notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)

        rows = Burl::WriteConflicts.pending(db)
        rows.size.should eq(2)
        rows.map(&.number).should eq([1, 2])
        rows.map(&.of_line).should eq([2, 2])
        rows.map(&.theirs_text).should eq(["theirs one", "mine one and theirs again"])
        # Mine is read live, so both rows describe the line as it *is*,
        # not as it was when each was queued.
        rows.map(&.mine_text).should eq(["mine one and mine again",
                                         "mine one and mine again"])
        rows.map(&.block_stable_id).uniq.should eq([block])
      end
    end

    it "records how each version arrived rather than leaving it to be inferred" do
      # The owner's requirement on #338 in one example: "as long as I
      # know who is mine and what is theirs I don't care who keeps the
      # id". Attribution is a column, so a person is told whether the
      # line they are looking at was *sent* by a writer holding the note
      # right now or was already *saved* in the file when their own
      # flush went over it -- and nothing has to read that off a
      # `stable_id`, which means something else.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        # The owner's editor flushing over somebody's saved work.
        collide!(notes, id, "mine", "theirs")
        Burl::WriteConflicts.pending(db).map(&.origin)
          .should eq([Burl::WriteConflicts::Origin::Stored])

        # ...and a whole-body write arriving over the owner's line.
        other = notes.create(nil, "Other", body: "shared").id
        base = notes.blocks.of(other)
        notes.blocks.set_text(base[0].stable_id, "owner's version")
        notes.merge_body(other, "the assistant's version", base)

        db.write_conflicts_for_note(other).map(&.origin)
          .should eq([Burl::WriteConflicts::Origin::Submitted])
        db.write_conflicts_for_note(other).map(&.mine_text)
          .should eq(["owner's version"])
      end
    end

    it "counts and lists per note as well as file-wide" do
      with_test_db do |db|
        notes, first = note_with(db, "shared\ntail")
        second = notes.create(nil, "Other", body: "shared").id
        collide!(notes, first, "mine", "theirs")
        collide!(notes, second, "mine", "theirs")

        Burl::WriteConflicts.pending_count(db).should eq(2)
        db.write_conflicts_for_note(first).map(&.note_title).should eq(["Note"])
        db.write_conflicts_for_note(second).size.should eq(1)
      end
    end
  end

  describe "the anchor" do
    it "survives a line being inserted above it" do
      # The whole reason the row names a `stable_id` and not a line
      # number. burl already learned this on the task path, where a
      # `{note_id, line}` address goes stale the moment something is
      # inserted above it, in silence -- and a conflict that persists
      # until somebody answers it will outlive far more than one
      # insertion.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine", "theirs")

        # A line typed in above, through the editor's own flush.
        base = notes.blocks.of(id)
        buffer = buffer_of(base)
        buffer.unshift({nil.as(String?), "a new first line"})
        notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)

        rows = Burl::WriteConflicts.pending(db)
        rows.size.should eq(1)
        rows[0].block_stable_id.should eq(block)
        rows[0].mine_text.should eq("mine")
        notes.blocks.text_of(id).should eq("a new first line\nmine\ntail")
      end
    end

    it "follows a whole-body write's re-mint of the line's identity" do
      # `Blocks#replace_all` edits a line by giving it a *new*
      # `stable_id` in the same slot, which is `burl_note_set_body`
      # without a `base` -- every caller that predates #297. An anchor
      # that did not follow that would strand the mark on an ordinary
      # write from anywhere, which is not a rare path at all.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine", "theirs")

        notes.set_body(id, "mine, edited by somebody else\ntail")
        minted = notes.blocks.of(id)[0].stable_id
        minted.should_not eq(block)

        rows = Burl::WriteConflicts.pending(db)
        rows.size.should eq(1)
        rows[0].block_stable_id.should eq(minted)
        rows[0].mine_text.should eq("mine, edited by somebody else")
        rows[0].theirs_text.should eq("theirs")
      end
    end

    it "stops being pending when the line is deleted, and records that it did" do
      # The one place #338's accepted risk actually bites, and it bites
      # only after somebody has looked at a marked line and removed it.
      # The read side JOINs `blocks`, so the row was never offered to a
      # gutter or counted in a footer once the line went; `#sweep!` is
      # what stops the table growing rows nothing can ever answer.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        collide!(notes, id, "mine", "theirs")
        Burl::WriteConflicts.pending_count(db).should eq(1)

        base = notes.blocks.of(id)
        notes.merge_body_lines(id, [buffer_of(base)[1]], base, Burl::Blocks::Side::Mine)

        Burl::WriteConflicts.pending(db).should be_empty
        Burl::WriteConflicts.pending_count(db).should eq(0)
        db.db.scalar("SELECT resolution FROM write_conflicts").should eq("stranded")
      end
    end
  end

  describe "#resolve_line!" do
    it "keeps mine by stamping and writing nothing" do
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine", "theirs")

        db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Mine)

        notes.blocks.text_of(id).should eq("mine\ntail")
        Burl::WriteConflicts.pending(db).should be_empty
        db.db.scalar("SELECT resolution FROM write_conflicts").should eq("mine")
      end
    end

    it "takes one numbered version and supersedes the rest" do
      # Per line, not per row. Three versions of a line is one question
      # with four answers, so answering it retires all of them -- and
      # the ones nobody chose are stamped `superseded` rather than
      # `mine`, because mine did not win either.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine one", "theirs one")
        base = notes.blocks.of(id)
        buffer = buffer_of(base)
        buffer[0] = {buffer[0][0], "mine one and mine again"}
        notes.blocks.set_text(block, "mine one and theirs again")
        notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)

        db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Theirs, version: 2)

        notes.blocks.text_of(id).should eq("mine one and theirs again\ntail")
        Burl::WriteConflicts.pending(db).should be_empty
        resolutions = [] of String
        db.db.query("SELECT resolution FROM write_conflicts ORDER BY id") do |rs|
          rs.each { resolutions << rs.read(String) }
        end
        resolutions.should eq(["superseded", "theirs"])
      end
    end

    it "writes a person's own text for Edited" do
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine", "theirs")

        db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Edited,
          edited_text: "mine and theirs, by hand")

        notes.blocks.text_of(id).should eq("mine and theirs, by hand\ntail")
        db.db.scalar("SELECT resolution FROM write_conflicts").should eq("edited")
      end
    end

    it "re-syncs the links a taken version brings with it" do
      # `Conflicts.resolve!`'s rule, and it has to hold here for the
      # same reason: an incoming `[[Wiki link]]` becomes a real edge
      # exactly as it would had somebody typed it.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Target")
        id = notes.create(nil, "Note", body: "plain\ntail").id
        # Both sides add after `"plain"` rather than replacing it, so
        # the two edits are at the same place -- see `#collide!`.
        block = collide!(notes, id, "plain and unchanged", "plain, see [[Target]]")

        db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Theirs, version: 1)

        notes.backlinks(target.id).map(&.id).should eq([id])
      end
    end

    it "refuses a version number that is not on the list" do
      # Not clamped to the nearest one. The numbers are on screen next
      # to the text they name, so an out-of-range number means the
      # caller is answering a list it is no longer looking at, and
      # resolving to a neighbour would discard somebody's text on a
      # stale click.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine", "theirs")

        expect_raises(Burl::WriteConflicts::Error, /version 2 is not one of them/) do
          db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Theirs, version: 2)
        end
        Burl::WriteConflicts.pending(db).size.should eq(1)
      end
    end

    it "refuses Superseded from a caller" do
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine", "theirs")

        expect_raises(Burl::WriteConflicts::Error, /never passed in/) do
          db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Superseded)
        end
      end
    end

    it "refuses a block nobody has queued anything against" do
      with_test_db do |db|
        notes, id = note_with(db, "quiet")
        block = notes.blocks.of(id)[0].stable_id
        expect_raises(Burl::WriteConflicts::Error, /no unresolved write conflict/) do
          db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Mine)
        end
      end
    end
  end

  describe "the two queues" do
    it "does not put a live-write conflict into the reintegration queue" do
      # Same word, two mechanisms, and #338 exists because they behaved
      # nothing alike. They stay separate: `merge_conflicts` rows name
      # an import and three pinned hashes, and a live-save collision has
      # none of those. A count that mixed them would send a person to a
      # resolver that cannot answer the question.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        collide!(notes, id, "mine", "theirs")

        db.pending_conflict_count.should eq(0)
        db.write_conflict_count.should eq(1)
      end
    end
  end

  # #473. Found while scoping #457's listing: `#sweep!`'s three callers
  # are `Blocks#reconcile`, `Blocks#replace_all` and `#resolve_line!`,
  # and **a note deletion is none of them** -- while
  # `blocks.note_id` is `ON DELETE CASCADE` and `write_conflicts` has no
  # foreign key at all.
  describe "a note deletion" do
    it "retires the marks whose lines it took, rather than leaving them invisible" do
      # Before this, the rows stayed `resolved_at IS NULL` with no block
      # for `SELECT_PENDING`'s JOIN to find: unreachable from every
      # count, gutter and resolver, and never stamped -- so `sqlite3`
      # forensics could not tell them from work still to do. That is
      # strictly worse than the state `#sweep!` exists for, which at
      # least ends up labelled.
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        collide!(notes, id, "mine", "theirs")
        db.write_conflict_count.should eq(1)

        notes.delete(id)

        db.write_conflict_count.should eq(0)
        # ...and gone *because it was retired*, not because a JOIN
        # stopped matching. That distinction is the whole ticket, so it
        # is asserted against the raw row rather than through the
        # counting API, which cannot tell the two apart.
        resolution = db.db.query_one(
          "SELECT resolution FROM write_conflicts", as: String?)
        resolution.should eq("stranded")
      end
    end

    # **The half that makes the sweep safe rather than destructive.** A
    # delete in burl is undoable, and `Blocks#restore_all` puts every
    # block back under its original `stable_id` (#40). Without
    # `WriteConflicts.revive!` the rows would sit stamped `'stranded'`
    # while the lines they belong to were on screen again -- a worse lie
    # than the one this ticket fixes, because now there is something to
    # point at.
    #
    # This is also the behaviour that existed *by accident* before
    # #473: the rows were never swept, so an undo brought the marks back
    # by doing nothing. The fix had to keep that, not just stop the leak.
    it "gives the marks back when the delete is undone" do
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        collide!(notes, id, "mine", "theirs")

        note = notes.find(id).not_nil!
        blocks = notes.subtree_blocks(id)
        notes.delete(id)
        db.write_conflict_count.should eq(0)

        notes.restore(note, blocks: blocks)

        db.write_conflict_count.should eq(1)
        db.db.query_one("SELECT resolution FROM write_conflicts", as: String?)
          .should be_nil
      end
    end

    # An answer somebody actually gave is not a stranding and must not
    # be revived: reviving it would re-ask a closed question. The same
    # asymmetry `#sweep!` keeps when it declines to record `'mine'` for
    # a line that was merely deleted.
    it "does not revive a conflict a person had already answered" do
      with_test_db do |db|
        notes, id = note_with(db, "shared\ntail")
        block = collide!(notes, id, "mine", "theirs")
        Burl::WriteConflicts.resolve_line!(
          db, block, Burl::WriteConflicts::Resolution::Mine)
        db.write_conflict_count.should eq(0)

        note = notes.find(id).not_nil!
        blocks = notes.subtree_blocks(id)
        notes.delete(id)
        notes.restore(note, blocks: blocks)

        db.write_conflict_count.should eq(0)
        db.db.query_one("SELECT resolution FROM write_conflicts", as: String?)
          .should eq("mine")
      end
    end
  end
end

# Plan 285 (lane-busywrites; the audit, note 404): how long `block` takes
# inside a caller's refuse-at-once scope while another connection holds
# the write lock -- whatever it then raises. A path opted out of that
# scope still waits the ordinary busy_timeout first.
private def busy_scoped_ms(db : Burl::Database, &) : Float64
  other = Burl::Database.open(db.path)
  other.db.exec "BEGIN IMMEDIATE"
  t = Time.instant
  begin
    Burl::WriteTransaction.with_busy_timeout(0) { yield }
  rescue SQLite3::Exception
  ensure
    other.db.exec "ROLLBACK"
    other.close
  end
  (Time.instant - t).total_milliseconds
end

describe "a line conflict's resolution under a frame's refuse-at-once scope (plan 285)" do
  it "waits for the lock rather than refusing part way", tags: "busy_wait" do
    with_test_db do |db|
      notes, id = note_with(db, "shared\ntail")
      block = collide!(notes, id, "mine", "theirs")
      busy_scoped_ms(db) do
        # Theirs, so the first write is `set_text`, an `.open` window the
        # scope reaches; Mine starts with a bare stamp that waits anyway.
        Burl::WriteConflicts.resolve_line!(db, block, Burl::WriteConflicts::Resolution::Theirs, version: 1)
      end.should be >= Burl::Database::BUSY_TIMEOUT_MS - 200
    end
  end
end

# What another program can do to a file this one has open. Each makes the
# write window refuse every later write.
private def change_under(db : Burl::Database, sql : String) : Nil
  other = DB.open("sqlite3://#{URI.encode_path(File.expand_path(db.path))}")
  other.exec sql
  other.close
end

describe "answering a line conflict in a file another program changed the shape of" do
  {
    "another program added a table" => {"CREATE TABLE mystery_table (x)", Burl::UnknownSchemaRefused},
    "a newer burl migrated it"      => {"PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}", Burl::NewerFormatRefused},
  }.each do |cause, (sql, refusal)|
    {
      {"take theirs", Burl::WriteConflicts::Resolution::Theirs},
      {"keep mine", Burl::WriteConflicts::Resolution::Mine},
      {"edited", Burl::WriteConflicts::Resolution::Edited},
    }.each do |(name, resolution)|
      it "#{name}: writes nothing and is refused, after #{cause}" do
        with_test_db do |db|
          notes, id = note_with(db, "shared\ntail")
          block = collide!(notes, id, "mine", "theirs")
          change_under(db, sql)

          expect_raises(refusal) do
            Burl::WriteConflicts.resolve_line!(db, block, resolution, version: 1, edited_text: "typed")
          end

          notes.blocks.text_of(id).should eq("mine\ntail")
          db.db.query_one("SELECT resolution FROM write_conflicts", as: String?).should be_nil
          db.db.query_one("SELECT COUNT(*) FROM write_conflicts WHERE resolved_at IS NULL", as: Int64).should eq(1)
        end
      end
    end
  end
end
