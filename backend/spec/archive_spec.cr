require "./spec_helper"

# Whether `notes` has the column at all, asked the way `Migrate`'s own
# guard asks it. The migration example below drops the column, and a
# probe that cannot see the drop would let it pass on a file that never
# lost one.
private def has_archived_column?(db : DB::Database) : Bool
  db.query_all("SELECT name FROM pragma_table_info('notes')", as: String)
    .includes?("archived")
end

# A `Burl::Note` with no database behind it, for the two questions that
# are about the struct rather than about a row: whether a note *is* the
# Archive section, and whether it is archived. Both are pure, and
# planting rows to ask them would test `Notes` instead.
private def build_note(stable_id : String, title : String,
                       archived : Bool = false) : Burl::Note
  Burl::Note.new(
    id: 1_i64, parent_id: nil, sort_key: "V", title: title, body: "",
    icon: nil, created_at: "2026-09-15T00:00:00.000Z",
    updated_at: "2026-09-15T00:00:00.000Z", stable_id: stable_id,
    archived: archived)
end

describe "note archive: the storage contract (#538)" do
  describe Burl::Note do
    # **This example cannot carry the claim, and says so rather than
    # letting a reader assume it does.** It passes on a build where the
    # column exists nowhere at all -- no `RETURNING_NOTE` entry, no read
    # in `.from_result_set`, no schema column -- because `archived?`
    # would then be its own default and the default is `false`. Verified
    # by mutation rather than reasoned: neutering the read turned only
    # the example below red and left this one green. What it is here for
    # is the ordinary direction, so that a build which made every note
    # archived would not pass quietly.
    it "reports a new note as live, through RETURNING and through a re-read" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Live")
        note.archived?.should be_false
        notes.find(note.id).not_nil!.archived?.should be_false
        notes.children(nil).first.archived?.should be_false
      end
    end

    # The arm that can fail. The example above passes on a build where
    # neither `RETURNING_NOTE` nor `.from_result_set` mentions the
    # column, because "no column anywhere" and "column reading 0" give
    # the same answer -- so the population has to vary, and this is the
    # value nothing else in the suite produces yet.
    #
    # Written with raw SQL on purpose: nothing archives a note in this
    # commit. This asserts the read path and claims nothing about the
    # transition, which is the next commit's.
    it "reports an archived row as archived, through every read path" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        live = notes.create(nil, "Live")
        archived = notes.create(nil, "Archived")
        db.db.exec("UPDATE notes SET archived = 1 WHERE id = ?", archived.id)

        notes.find(archived.id).not_nil!.archived?.should be_true
        notes.find(live.id).not_nil!.archived?.should be_false
        # `SELECT n.*` rather than `RETURNING`: a second reader of the
        # same positional column order, and the one the tree draws from.
        by_title = notes.children(nil).to_h { |n| {n.title, n.archived?} }
        by_title.should eq({"Live" => false, "Archived" => true})
      end
    end

    it "refuses a value that is neither archived nor live" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Live")
        expect_raises(SQLite3::Exception) do
          db.db.exec("UPDATE notes SET archived = 2 WHERE id = ?", note.id)
        end
      end
    end
  end

  describe Burl::Archive do
    it "names the section by identity, not by title" do
      Burl::Archive::SECTION_STABLE_ID.should match(/\A[0-9a-f]{32}\z/)

      section = build_note(stable_id: Burl::Archive::SECTION_STABLE_ID,
        title: "Somebody renamed it")
      Burl::Archive.section?(section).should be_true

      # A note that merely carries the title is not the section, which
      # is the whole reason the identity is a constant.
      impostor = build_note(stable_id: "f" * 32, title: Burl::Archive::SECTION_TITLE)
      Burl::Archive.section?(impostor).should be_false
    end

    # The section is a container a person keeps, not a thing that has
    # been archived. Both questions have to be askable separately or the
    # tree cannot draw a section that is itself editable.
    it "is a question distinct from whether a note is archived" do
      section = build_note(stable_id: Burl::Archive::SECTION_STABLE_ID,
        title: Burl::Archive::SECTION_TITLE)
      section.archived?.should be_false
      Burl::Archive.section?(section).should be_true
    end
  end

  describe Burl::Migrate do
    it "adds the column to a file that predates it, and every row reads live" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Made before the column existed")

        # The positive control: the file genuinely loses the column, and
        # this asserts it did rather than assuming `ALTER` worked.
        has_archived_column?(db.db).should be_true
        # v36's index on the column has to go first: SQLite refuses to
        # drop a column an index names (plan 1509). A file from before
        # the column has no such index either.
        db.db.exec "DROP INDEX notes_archived_idx"
        db.db.exec "ALTER TABLE notes DROP COLUMN archived"
        has_archived_column?(db.db).should be_false

        Burl::Migrate.run(db.db).should be_true
        has_archived_column?(db.db).should be_true
        Burl::Notes.new(db.db).children(nil).each { |n| n.archived?.should be_false }
      end
    end
  end
end
