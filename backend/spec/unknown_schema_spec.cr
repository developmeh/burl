require "./spec_helper"

# Ticket #108, rebuilt per ADR-0025's amendment. The first version of
# this guard read `PRAGMA user_version` and broke three of
# `migrate_spec.cr`'s own examples -- files ADR-0025's own context table
# says are real (`~/Documents/untitled.burl`, `~/repos/burl/burl.burl`),
# stamped above their binary's `CURRENT_VERSION` by an unmerged lineage
# collision, whose *schema*, once `Burl::Migrate.run`'s probes finish, is
# byte-for-byte what a fresh database has. A guard reading the number
# cannot tell that file apart from ticket #108's actually-dangerous one
# (hand-stamped forward with nothing done to its schema) -- the number is
# identical either way. `Burl::SchemaKnowledge` asks what is actually
# there instead, and this file is the guard rebuilt on top of it.
#
# Two questions, same split as the guard's previous version:
#
# **The first block** proves the guard fires on the case it exists for
# (a schema genuinely holding something unrecognised) and does *not*
# fire on the case ADR-0025 already settled (a schema that is merely
# behind, or merely mis-numbered) -- the three `migrate_spec.cr` examples
# this guard must not break again are the strongest version of that
# second claim and are deliberately left untouched elsewhere; this file
# adds direct coverage of the same rule with its own, simpler fixtures.
#
# **The second block** is ticket #341's gap, unaffected by the rebuild:
# `Burl::Notes#create`'s row insert is a bare `@db.query_one`, never a
# `Burl::WriteTransaction.open` window, so this guard -- wherever its
# signal comes from -- cannot see it. Proven with `Burl::WriteAudit`
# rather than described, the same way `write_audit_spec.cr` already does
# for #322/#347.

# Adds a table this build's `schema.sql` does not declare, directly on
# `db`'s own file -- the shape a genuinely newer binary's schema change
# would leave behind, built without needing a second binary to write it.
# `db` must be closed first: SQLite serialises writers, and this opens a
# second, independent connection against the same path.
def add_unknown_table(db : Burl::Database) : Nil
  db.close
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(db.path))}")
  raw.exec "CREATE TABLE mystery_table (id INTEGER PRIMARY KEY, payload TEXT)"
  raw.close
end

# Adds a column this build's `schema.sql` does not declare, to a table it
# does -- the narrower shape (schema evolved in place rather than by a
# whole new table), and the reason `Burl::SchemaKnowledge` compares
# column *names* per table and not merely which tables exist.
def add_unknown_column(db : Burl::Database) : Nil
  db.close
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(db.path))}")
  raw.exec "ALTER TABLE notes ADD COLUMN mystery_column TEXT"
  raw.close
end

describe "the schema-aware write guard (ticket #108)" do
  # The probe write is a remark: a save, a create or a rename on such a
  # file is kept in the write log instead (ADR-0070, WLOG-2 and WLOG-6),
  # and a remark never is.
  describe "refusing on a schema this build does not recognise" do
    it "refuses a write when the file has an extra table, and writes nothing" do
      with_scratch_path do |path|
        seed = Burl::Database.create(path)
        note = Burl::Notes.new(seed.db).create(nil, "Before the mutation")
        add_unknown_table(seed)

        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          violations = Burl::WriteAudit.watching do
            expect_raises(Burl::UnknownSchemaRefused, /mystery_table/) do
              notes.annotate(note.id, notes.blocks.of(note.id).first.stable_id, "remark after the mutation")
            end
          end
          violations.should be_empty
          notes.find(note.id).not_nil!.title.should eq("Before the mutation")
        ensure
          db.close
        end
      end
    end

    it "refuses a write when the file has an extra column on a known table" do
      with_scratch_path do |path|
        seed = Burl::Database.create(path)
        note = Burl::Notes.new(seed.db).create(nil, "Before the mutation")
        add_unknown_column(seed)

        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          expect_raises(Burl::UnknownSchemaRefused, /mystery_column/) do
            notes.annotate(note.id, notes.blocks.of(note.id).first.stable_id, "remark after the mutation")
          end
        ensure
          db.close
        end
      end
    end

    it "leaves reads untouched -- the ticket's own argument for guarding the write rather than refusing to open" do
      with_scratch_path do |path|
        seed = Burl::Database.create(path)
        Burl::Notes.new(seed.db).create(nil, "Root", body: "hello")
        add_unknown_table(seed)

        db = Burl::Database.open(path)
        begin
          reread = Burl::Notes.new(db.db)
          reread.all.map(&.title).should eq(["Root"])
          reread.find(reread.all.first.id).not_nil!.body.should eq("hello")
        ensure
          db.close
        end
      end
    end

    it "names the unknown object in the message, and neither of WriteRefused's" do
      with_scratch_path do |path|
        seed = Burl::Database.create(path)
        note = Burl::Notes.new(seed.db).create(nil, "Note")
        add_unknown_table(seed)

        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          ex = expect_raises(Burl::UnknownSchemaRefused) { notes.annotate(note.id, notes.blocks.of(note.id).first.stable_id, "x") }
          ex.unknown.should contain("table mystery_table")
          ex.message.not_nil!.should_not contain("another program is writing")
          ex.message.not_nil!.should_not contain("database is locked")
          # `mcp/tools.cr`'s `rescue WriteRefused` must not catch this and
          # hand back retry advice that will never stop being wrong for
          # this file.
          ex.should_not be_a(Burl::WriteRefused)
        ensure
          db.close
        end
      end
    end
  end

  describe "not refusing on a schema that is merely behind or mis-numbered (ADR-0025)" do
    it "does not refuse a write once a wounded file has been migrated back to current, however its user_version reads" do
      # Wind a table this build actually creates back to a shape
      # genuinely missing it (`dictionary`, added at v12 -- a standalone
      # table with no foreign keys either direction, so dropping it wounds
      # nothing else), stamp `user_version` to a number no lineage here
      # has ever used, then let `Burl::Database.open` repair it via
      # `Migrate#to_v12`. The point is not the number -- it is that
      # "missing" never triggers this guard, at any number.
      with_scratch_path do |path|
        Burl::Database.create(path).close
        raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
        raw.exec "DROP TABLE dictionary"
        raw.exec "PRAGMA user_version = 999"
        raw.close

        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "written after repair")
          notes.find(note.id).not_nil!.title.should eq("written after repair")
          Burl::Dictionary.new(db.db).learn("repaired").should be_true
        ensure
          db.close
        end
      end
    end

    it "does not refuse a write on a file whose user_version alone is forward of CURRENT_VERSION" do
      # The exact regression this rebuild exists to fix: a file that is
      # numerically ahead (a lineage collision, ADR-0025's own worked
      # examples) but structurally identical to fresh must write exactly
      # as any other current file does.
      with_scratch_path do |path|
        Burl::Database.create(path).close
        raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
        raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}"
        raw.close

        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "written on a mis-numbered but current file")
          notes.find(note.id).not_nil!.title.should eq("written on a mis-numbered but current file")
        ensure
          db.close
        end
      end
    end
  end

  # The completeness question ticket #108 asked for rather than assumed
  # away: does refusing at the window actually stop the row, on every
  # path that calls itself a write? `Burl::WriteAudit` is the only
  # instrument in this codebase that can answer honestly -- see this
  # file's header and `write_audit.cr`'s own for why a grep over
  # `src/burl/*.cr` cannot. Unaffected by this guard's rebuild: the
  # question is about which writes go through
  # `Burl::WriteTransaction.open` at all, not about what that window
  # checks once a write reaches it.
  #
  # **#341's gap is closed, and this example is the version its own
  # predecessor asked for.** It used to assert the row was there despite
  # the refusal, and left an instruction: *"If this ever starts failing
  # because `Notes#create`'s insert moved inside a window (ticket #341),
  # that is progress: update this spec to assert the row is not there,
  # and see whether any sibling bypass still leaves one."* The insert
  # moved inside a window. Both halves of that instruction are carried
  # out below -- `#create` and `#restore` were the two bare inserts, and
  # both are asserted, because the sibling is the half an update aimed
  # at the failing example alone would skip.
  describe "how far the guard actually reaches (ticket #341)" do
    it "stops Notes#create's row insert, now that it is inside a WriteTransaction window" do
      with_scratch_path do |path|
        seed = Burl::Database.create(path)
        add_unknown_table(seed)
        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          before = db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64)

          # Since WLOG-6 the create is kept in the write log, so the old
          # binary's note waits there; the row insert still never runs.
          violations = Burl::WriteAudit.watching do
            kept = expect_raises(Burl::KeptInLog) do
              notes.create(nil, "written by an old binary into an unknown-schema file")
            end
            kept.refused.should be_a(Burl::UnknownSchemaRefused)
          end

          after = db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64)

          # **No row.** `#create`'s INSERT runs on the window's
          # connection now, so the refusal that opens the window happens
          # before the insert rather than after it, and there is nothing
          # committed above the window to leave behind.
          after.should eq(before)
          db.db.scalar(
            "SELECT COUNT(*) FROM notes WHERE title LIKE 'written by an old binary%'")
            .as(Int64).should eq(0)

          # And the instrument the file's header argues for says the
          # same thing from the other side: the refusal lands before any
          # `notes` write is issued, so there is nothing to audit rather
          # than a write that was audited and then survived.
          violations.map(&.table).should_not contain("notes")
        ensure
          db.close
        end
      end
    end

    # The sibling the instruction above named. `#create` and `#restore`
    # were the two methods that inserted a `notes` row outside any
    # window -- the only two places `notes.body` is written directly --
    # so a repair that fixed the failing example and stopped there would
    # have left exactly one bypass standing and no test to say so.
    it "stops Notes#restore's row insert for the same reason" do
      with_scratch_path do |path|
        seed = Burl::Database.create(path)
        seeded = Burl::Notes.new(seed.db)
        # Deleted first, so this is `#restore`'s real use -- undoing a
        # delete -- rather than an insert racing a live primary key.
        captured = seeded.create(nil, "a note to resurrect")
        seeded.delete(captured.id)
        add_unknown_table(seed)
        db = Burl::Database.open(path)
        begin
          notes = Burl::Notes.new(db.db)
          before = db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64)

          expect_raises(Burl::UnknownSchemaRefused) do
            notes.restore(captured)
          end

          db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64).should eq(before)
        ensure
          db.close
        end
      end
    end
  end
end
