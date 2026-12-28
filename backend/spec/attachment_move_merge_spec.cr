require "./spec_helper"
require "digest/sha256"
require "../src/burl/mcp"
require "../src/burl/serve"

# A file that moved from one note to another, or changed its name, on the
# other side of a merge: the receiver has its contents on a note afterwards,
# whichever note the merge reaches first, whether or not the old note is
# gone, and whether the other side carries the contents or only the name.

private KEPT  = "moved words".to_slice
private OTHER = "other words".to_slice
private ASKED = "asked words".to_slice
private EMPTY = Bytes.empty

private def move_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def move_files(db : Burl::Database, title : String) : Array(Burl::Attachment)
  Burl::Attachments.new(db.db).list(move_note(db, title).id)
end

private def move_holders(db : Burl::Database, contents : Bytes) : Array(String)
  attachments = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.select do |note|
    attachments.list(note.id).any? { |a| !a.absent? && attachments.open_bytes(a) == contents }
  end.map(&.title)
end

# Attaches `contents`, in the large format when `large`, which a file of any
# size may be in.
private def move_add(db : Burl::Database, title : String, name : String, contents : Bytes, large : Bool) : Nil
  id = move_note(db, title).id
  unless large
    Burl::Attachments.new(db.db).add(id, name, contents)
    return
  end
  Burl::WriteTransaction.open(db.db) do |conn|
    file_id = Burl::Attachments.store_file(conn, name, contents, nil)[0]
    Burl::Attachments.attach_file!(conn, id, file_id, name)
    Burl::Merkle.new(conn).touch!(id)
  end
end

private def move_file(db : Burl::Database, from : String, to : String) : Nil
  Burl::Attachments.new(db.db).move(move_files(db, from)[0], move_note(db, to).id)
end

private def move_named(db : Burl::Database, name : String, from : String, to : String) : Nil
  file = move_files(db, from).find! { |a| a.filename == name }
  Burl::Attachments.new(db.db).move(file, move_note(db, to).id)
end

private def move_drop(db : Burl::Database, title : String) : Nil
  Burl::Attachments.new(db.db).remove(move_files(db, title)[0])
end

# Two notes, `Older` made before `Newer`, what `seed` puts on them, and a
# copy of that.
private def move_fork(seed : Burl::Database ->, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Older", body: "older")
      notes.create(nil, "Newer", body: "newer")
      seed.call(home)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

# `change` made on the copy, and the copy merged into home, whole or with
# the contents of its files left out.
private def move_merged(home : Burl::Database, copy_path : String, names_only : Bool,
                        change : Burl::Database ->) : Nil
  with_scratch_path do |light_path|
    copy = Burl::Database.open(copy_path)
    begin
      change.call(copy)
      copy.save
      copy.publish_stripped_snapshot_to(light_path) if names_only
    ensure
      copy.close
    end
    home.import_from!(names_only ? light_path : copy_path)
    home.save
  end
end

private def move_schema(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT type || ' ' || name || ' ' || COALESCE(sql, '') FROM sqlite_schema ORDER BY type, name",
    as: String)
end

private def move_said(names_only : Bool) : String
  names_only ? ", from names alone" : ""
end

# Two notes whose files of one name the other side exchanged, merged.
private def move_exchanged(large : Bool, names_only : Bool, &)
  seed = ->(db : Burl::Database) do
    move_add(db, "Older", "kept.bin", KEPT, large)
    move_add(db, "Newer", "kept.bin", OTHER, large)
  end
  move_fork(seed) do |home, copy_path|
    move_merged(home, copy_path, names_only, ->(copy : Burl::Database) do
      move_drop(copy, "Older")
      move_drop(copy, "Newer")
      move_add(copy, "Older", "kept.bin", OTHER, large)
      move_add(copy, "Newer", "kept.bin", KEPT, large)
    end)
    yield home
  end
end

# A side holding only the names changes what each note's file is to bytes it
# does not carry, so each note keeps its own and asks.
describe "two notes that exchanged their files where the other side holds only names" do
  {false, true}.each do |large|
    format = large ? "in the large format" : "embedded"

    {
      {Burl::Conflicts::Resolution::Mine, "keeping mine leaves both as they were", "Older", "Newer"},
      {Burl::Conflicts::Resolution::Theirs, "taking theirs exchanges them", "Newer", "Older"},
    }.each do |(answer, says, kept_on, other_on)|
      it "asks twice and loses nothing, and #{says}, #{format}" do
        move_exchanged(large, true) do |home|
          move_holders(home, KEPT).should eq(["Older"])
          move_holders(home, OTHER).should eq(["Newer"])
          asked = home.pending_conflicts.select(&.attachment?)
          asked.size.should eq(2)
          asked.each do |a|
            home.resolve_conflict!(a.id, answer)
            # Between the two answers, contents off a note wait for the other.
            held = Burl::Attachments.held_digests(home.db)
            {KEPT, OTHER}.each { |c| held.should contain(Digest::SHA256.hexdigest(c)) }
          end
          move_holders(home, KEPT).should eq([kept_on])
          move_holders(home, OTHER).should eq([other_on])
          {"Older", "Newer"}.each { |t| move_files(home, t).map(&.absent?).should eq([false]) }
        end
      end
    end
  end
end

describe "a merge of a side that swapped two files of different names between their notes" do
  {false, true}.each do |large|
    format = large ? "in the large format" : "embedded"

    {false, true}.each do |names_only|
      it "keeps both contents on the notes they went to, #{format}#{move_said(names_only)}" do
        seed = ->(db : Burl::Database) do
          move_add(db, "Older", "a.bin", KEPT, large)
          move_add(db, "Newer", "b.bin", OTHER, large)
        end
        move_fork(seed) do |home, copy_path|
          move_merged(home, copy_path, names_only, ->(copy : Burl::Database) do
            move_named(copy, "a.bin", "Older", "Newer")
            move_named(copy, "b.bin", "Newer", "Older")
          end)
          move_holders(home, KEPT).should eq(["Newer"])
          move_holders(home, OTHER).should eq(["Older"])
          {"Older", "Newer"}.each { |t| move_files(home, t).map(&.absent?).should eq([false]) }
        end
      end
    end
  end
end

describe "a merge of a side that moved or renamed a file" do
  {false, true}.each do |large|
    format = large ? "in the large format" : "embedded"

    { {"Older", "Newer"}, {"Newer", "Older"} }.each do |(from, to)|
      {false, true}.each do |old_goes|
        {false, true}.each do |names_only|
          it "keeps the contents, #{from} to #{to}, #{format}" \
             "#{old_goes ? ", the old note deleted" : ""}#{move_said(names_only)}" do
            move_fork(->(db : Burl::Database) { move_add(db, from, "kept.bin", KEPT, large) }) do |home, copy_path|
              move_merged(home, copy_path, names_only, ->(copy : Burl::Database) do
                move_file(copy, from, to)
                Burl::Notes.new(copy.db).delete(move_note(copy, from).id) if old_goes
              end)
              move_holders(home, KEPT).should eq([to])
            end
          end
        end
      end

      {false, true}.each do |names_only|
        it "keeps both where one note's file took the other's name and the other was renamed, " \
           "#{from} to #{to}, #{format}#{move_said(names_only)}" do
          seed = ->(db : Burl::Database) do
            move_add(db, from, "kept.bin", KEPT, large)
            move_add(db, to, "other.bin", OTHER, large)
          end
          move_fork(seed) do |home, copy_path|
            move_merged(home, copy_path, names_only, ->(copy : Burl::Database) do
              move_drop(copy, from)
              move_drop(copy, to)
              move_add(copy, from, "other.bin", OTHER, large)
              move_add(copy, to, "moved.bin", KEPT, large)
            end)
            move_holders(home, KEPT).should eq([to])
            move_holders(home, OTHER).should eq([from])
          end
        end
      end
    end

    {false, true}.each do |names_only|
      unless names_only
        it "exchanges the files of two notes that exchanged theirs, #{format}" do
          move_exchanged(large, false) do |home|
            move_holders(home, KEPT).should eq(["Newer"])
            move_holders(home, OTHER).should eq(["Older"])
          end
        end
      end

      it "keeps a file renamed on its own note, #{format}#{move_said(names_only)}" do
        move_fork(->(db : Burl::Database) { move_add(db, "Older", "kept.bin", KEPT, large) }) do |home, copy_path|
          move_merged(home, copy_path, names_only, ->(copy : Burl::Database) do
            Burl::Attachments.new(copy.db).rename(move_files(copy, "Older")[0], "renamed.bin")
          end)
          move_holders(home, KEPT).should eq(["Older"])
        end
      end
    end

    # A file moved off Older while both sides changed the file on Newer, the
    # copy to the moved one: the moved contents wait for a question.
    it "keeps a moved file a question waits for, and takes it when told to, #{format}" do
      seed = ->(db : Burl::Database) do
        move_add(db, "Older", "kept.bin", KEPT, large)
        move_add(db, "Newer", "asked.bin", OTHER, large)
      end
      move_fork(seed) do |home, copy_path|
        Burl::Attachments.new(home.db).replace(move_files(home, "Newer")[0], ASKED)
        home.save
        move_merged(home, copy_path, false, ->(copy : Burl::Database) do
          move_drop(copy, "Older")
          Burl::Attachments.new(copy.db).replace(move_files(copy, "Newer")[0], KEPT)
        end)
        asked = home.pending_conflicts.find!(&.attachment?)
        home.resolve_conflict!(asked.id, Burl::Conflicts::Resolution::Theirs)
        move_holders(home, KEPT).should eq(["Newer"])
      end
    end

    # The question is asked by one merge, and a later one takes the same
    # contents off the note that still had them.
    it "keeps what a question left open by an earlier merge waits for, #{format}" do
      seed = ->(db : Burl::Database) do
        move_add(db, "Older", "kept.bin", KEPT, large)
        move_add(db, "Newer", "asked.bin", OTHER, large)
      end
      move_fork(seed) do |home, copy_path|
        Burl::Attachments.new(home.db).replace(move_files(home, "Newer")[0], ASKED)
        home.save
        move_merged(home, copy_path, false, ->(copy : Burl::Database) do
          Burl::Attachments.new(copy.db).replace(move_files(copy, "Newer")[0], KEPT)
        end)
        move_merged(home, copy_path, false, ->(copy : Burl::Database) { move_drop(copy, "Older") })
        move_holders(home, KEPT).should be_empty
        asked = home.pending_conflicts.find!(&.attachment?)
        home.resolve_conflict!(asked.id, Burl::Conflicts::Resolution::Theirs)
        move_holders(home, KEPT).should eq(["Newer"])
      end
    end
  end

  {false, true}.each do |names_only|
    it "keeps a large file two notes hold, taken off one and renamed on the other#{move_said(names_only)}" do
      seed = ->(db : Burl::Database) do
        move_add(db, "Older", "kept.bin", KEPT, true)
        Burl::Attachments.new(db.db).attach_copy(move_files(db, "Older")[0], move_note(db, "Newer").id)
      end
      move_fork(seed) do |home, copy_path|
        move_merged(home, copy_path, names_only, ->(copy : Burl::Database) do
          move_drop(copy, "Older")
          Burl::Attachments.new(copy.db).rename(move_files(copy, "Newer")[0], "renamed.bin")
        end)
        move_holders(home, KEPT).should eq(["Newer"])
      end
    end

    it "moves a file of no bytes#{move_said(names_only)}" do
      {false, true}.each do |large|
        move_fork(->(db : Burl::Database) { move_add(db, "Older", "empty.bin", EMPTY, large) }) do |home, copy_path|
          move_merged(home, copy_path, names_only, ->(copy : Burl::Database) { move_file(copy, "Older", "Newer") })
          move_files(home, "Older").should be_empty
          move_files(home, "Newer").map(&.filename).should eq(["empty.bin"])
        end
      end
    end

    it "keeps a moved file of the real large size#{move_said(names_only)}" do
      contents = Bytes.new(Burl::Attachments::SQLAR_MAX_BYTES + 16, 9_u8)
      seed = ->(db : Burl::Database) { move_add(db, "Older", "big.bin", contents, false) }
      move_fork(seed) do |home, copy_path|
        move_merged(home, copy_path, names_only, ->(copy : Burl::Database) { move_file(copy, "Older", "Newer") })
        move_holders(home, contents).should eq(["Newer"])
      end
    end
  end
end

describe "the notebook's definitions after a merge that moves a file" do
  seed = ->(db : Burl::Database) { move_add(db, "Older", "kept.bin", KEPT, true) }
  moved = ->(copy : Burl::Database) { move_file(copy, "Older", "Newer") }

  it "are as before after the merge, and another open handle still reads and writes" do
    move_fork(seed) do |home, copy_path|
      other = Burl::Database.open(home.path)
      begin
        move_holders(other, KEPT).should eq(["Older"])
        before = move_schema(home)
        move_merged(home, copy_path, false, moved)
        move_schema(home).should eq(before)
        move_holders(other, KEPT).should eq(["Newer"])
        move_add(other, "Older", "after.bin", OTHER, true)
        move_drop(other, "Older")
        other.db.scalar("SELECT COUNT(*) FROM files").as(Int64).should eq(1)
      ensure
        other.close
      end
    end
  end

  it "are as before after a preview" do
    move_fork(seed) do |home, copy_path|
      copy = Burl::Database.open(copy_path)
      moved.call(copy)
      copy.save
      copy.close
      before = move_schema(home)
      Burl::Import.report(home, copy_path)
      move_schema(home).should eq(before)
      move_holders(home, KEPT).should eq(["Older"])
    end
  end

  it "are as before after a merge that fails part way" do
    move_fork(seed) do |home, copy_path|
      home.db.exec "CREATE TRIGGER planted BEFORE INSERT ON note_files BEGIN SELECT RAISE(ABORT, 'planted'); END"
      before = move_schema(home)
      expect_raises(Exception, "planted") { move_merged(home, copy_path, false, moved) }
      move_schema(home).should eq(before)
      move_holders(home, KEPT).should eq(["Older"])
    end
  end
end
