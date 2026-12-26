require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/serve"

# A note names each of its files once, and a merge that meets two under
# one name never takes either for a new version of the other.

private TAKEN = "This note already has a file named f.bin. Attach it under another name."

# Home with note "Alpha" and, when `keep` is given, its file `f.bin`.
private def with_home(keep : String? = "home's bytes", &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    alpha = notes.create(nil, "Alpha", body: "one\ntwo")
    Burl::Attachments.new(home.db).add(alpha.id, "f.bin", keep.to_slice) if keep
    home.save
    yield home
  end
end

private def with_file_of(db : Burl::Database, stripped : Bool, &)
  with_scratch_path do |path|
    stripped ? db.publish_stripped_snapshot_to(path) : db.publish_snapshot_to(path)
    copy = Burl::Database.open(path)
    begin
      yield copy, path
    ensure
      copy.close
    end
  end
end

private def alpha(db : Burl::Database) : Int64
  Burl::Notes.new(db.db).all.find! { |n| n.title == "Alpha" }.id
end

private def files(db : Burl::Database) : Array(Burl::Attachment)
  Burl::Attachments.new(db.db).list(alpha(db))
end

private def texts(db : Burl::Database) : Array(String)
  store = Burl::Attachments.new(db.db)
  files(db).reject(&.absent?).map { |a| String.new(store.open_bytes(a)) }.sort!
end

private def digest(text : String) : String
  Burl::Attachments.content_digest(text.to_slice)
end

private def add(db : Burl::Database, text : String, large : Bool = false, name : String = "f.bin") : Nil
  store = Burl::Attachments.new(db.db)
  large ? store.add_chunked(alpha(db), name, text.to_slice) : store.add(alpha(db), name, text.to_slice)
  db.save
end

# A second file under a name the note already has, as an older burl left
# it.
private def add_beside(db : Burl::Database, text : String, large : Bool = false) : Nil
  id = alpha(db)
  store = Burl::Attachments.new(db.db)
  db.db.transaction do |tx|
    store.insert_unhashed(tx.connection, id, "f.bin", text.to_slice, nil, large)
  end
  db.merkle.touch!(id)
  db.save
end

private def replace(db : Burl::Database, text : String) : Nil
  store = Burl::Attachments.new(db.db)
  store.replace(files(db).first, text.to_slice)
  db.save
end

private def holds?(db : Burl::Database, text : String) : Bool
  Burl::Attachments.held_bytes?(db.db, digest(text), Burl::SyncExchange::EMPTY_DIGEST)
end

private def offered(db : Burl::Database) : Array(String)
  Burl::Conflicts.pending(db).compact_map { |row| row.attachment_theirs.try(&.digest) }
end

describe "a note names a file once" do
  {false, true}.each do |large|
    {false, true}.each do |held_large|
      it "refuses a #{large ? "large" : "small"} file under the name of a #{held_large ? "large" : "small"} one" do
        with_home(nil) do |home|
          add(home, "first", held_large)
          expect_raises(Burl::Attachments::Refused, TAKEN) { add(home, "second", large) }
          texts(home).should eq(["first"])
        end
      end
    end

    it "refuses a #{large ? "large" : "small"} file in a copy that holds the name without its bytes" do
      with_home do |home|
        with_file_of(home, stripped: true) do |copy, _|
          expect_raises(Burl::Attachments::Refused, TAKEN) { add(copy, "new", large) }
          files(copy).size.should eq(1)
        end
      end
    end
  end

  it "still takes a file under the name of a link" do
    with_home(nil) do |home|
      with_scratch_path do |target|
        File.write(target, "linked")
        Burl::Attachments.new(home.db).add_shortcut(alpha(home), target, "f.bin")
        add(home, "bytes")
        files(home).size.should eq(2)
      end
    end
  end
end

describe "a merge that meets two files of one name" do
  # The rows of a pair come out in the order of their storage, so both
  # storages of the second file are run.
  {false, true}.each do |large|
    it "keeps home's file and offers the other, the second stored #{large ? "large" : "small"}" do
      with_home do |home|
        with_file_of(home, stripped: true) do |copy, path|
          add_beside(copy, "the copy's", large)
          home.import_from!(path)

          texts(home).should eq(["home's bytes"])
          offered(home).should eq([digest("the copy's")])
          Burl::Conflicts.pending(home).first.attachment_mine.try(&.digest).should eq(digest("home's bytes"))
        end
      end
    end
  end

  it "keeps home's file when only the shared tree still has two" do
    with_home do |home|
      add_beside(home, "a second", large: true)
      with_file_of(home, stripped: false) do |copy, path|
        store = Burl::Attachments.new(copy.db)
        store.remove(files(copy).find! { |a| store.content_hash(a).nil? })
        copy.save
        # Home drops the second, and the copy the first.
        second = Burl::Attachments.new(home.db)
        second.remove(files(home).find! { |a| second.content_hash(a) })
        home.save
        home.import_from!(path)

        holds?(home, "home's bytes").should be_true
        texts(home).should eq(["home's bytes"])
      end
    end
  end

  it "leaves a pair alone when both sides hold the same two" do
    with_home do |home|
      add_beside(home, "a second", large: true)
      with_file_of(home, stripped: false) do |copy, path|
        Burl::Notes.new(copy.db).set_body(alpha(copy), "one\ntwo\nthree")
        copy.save
        home.import_from!(path)

        texts(home).should eq(["a second", "home's bytes"])
        Burl::Conflicts.pending(home).should be_empty
      end
    end
  end
end

# The computer has a question about a file whose bytes never came, then
# meets home, which still has them.
private def with_question_without_bytes(&)
  with_home do |home|
    with_file_of(home, stripped: false) do |computer, _|
      replace(home, "home's second")
      replace(computer, "the computer's")
      with_file_of(home, stripped: true) do |_, bare|
        computer.import_from!(bare)
        computer.save
        offered(computer).should eq([digest("home's second")])
        holds?(computer, "home's second").should be_false
        yield home, computer
      end
    end
  end
end

describe "a question already asked, about bytes that are not here" do
  it "gets the bytes from a file that has them, and asks nothing more" do
    with_question_without_bytes do |home, computer|
      with_file_of(home, stripped: false) do |_, whole|
        computer.import_from!(whole)

        holds?(computer, "home's second").should be_true
        Burl::Conflicts.pending(computer).size.should eq(1)
        texts(computer).should eq(["the computer's"])
      end
    end
  end

  it "gets them after the question was answered too" do
    with_question_without_bytes do |home, computer|
      row = Burl::Conflicts.pending(computer).first
      Burl::Conflicts.resolve!(computer, row.id, Burl::Conflicts::Resolution::Mine)
      with_file_of(home, stripped: false) do |_, whole|
        computer.import_from!(whole)

        holds?(computer, "home's second").should be_true
        Burl::Conflicts.pending(computer).should be_empty
      end
    end
  end
end
