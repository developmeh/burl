require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/serve"
require "../src/burl/sync_tree"
require "../src/burl/sync_up"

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

        holds?(home, "a second").should be_true
        holds?(home, "home's bytes").should be_true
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

private def pull(home : Burl::Database, computer : Burl::Database) : Nil
  served = Burl::SyncExchange.root_rows(home, nil)
  Burl::Import.shared_base(computer, served.map(&.hash))
  return if home.merkle.root_hash == computer.merkle.root_hash
  plan = Burl::SyncExchange.plan_pull(computer, served, nil)
  tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
  Burl::Meetings.offered!(home, nil, tree.live, plan.held)
  wire = tree.to_json
  with_scratch_path do |dest|
    Burl::SyncExchange.rebuild!(computer, Burl::SyncExchange::Tree.from_json(wire), plan, dest) do |hash|
      Burl::SyncExchange.bytes_of(home, hash) || raise "home has no bytes for #{hash[0, 8]}"
    end
    computer.import_from!(dest)
    Burl::SyncExchange.keep_pulled!(computer, dest)
    computer.save
  end
end

private def send(computer : Burl::Database, home : Burl::Database) : Nil
  named = Burl::SyncExchange.root_rows(home, nil).map(&.hash)
  Burl::Import.shared_base(computer, named, "Nothing was sent")
  return if Burl::Proposals.waiting_from(computer, named) > 0
  return if home.merkle.root_hash == computer.merkle.root_hash
  held = named.uniq.select { |hash| computer.merkle.object_kind(hash) }
  up = Burl::SyncExchange::Up.from_json(Burl::SyncExchange.up(computer, held).to_json)
  spool = File.tempname("one-name-spool", "")
  Dir.mkdir_p(spool)
  begin
    Burl::SyncExchange.lacking(home, up, spool).each do |wanted|
      File.write(File.join(spool, wanted), Burl::SyncExchange.bytes_of(computer, wanted).not_nil!)
    end
    pin = Burl::SyncExchange.ingest_up!(home, up)
    begin
      merged = Burl::Import.apply_objects!(home, up, "computer", spool: spool, peer: nil)
      home.save unless merged.nothing_to_do
    ensure
      Burl::SyncExchange.release_up!(home, pin)
    end
  ensure
    FileUtils.rm_rf(spool)
  end
end

private def sync(home : Burl::Database, computer : Burl::Database) : Nil
  pull(home, computer)
  send(computer, home)
end

# Removes the file that says its bytes are not here, or the one holding
# `text`.
private def remove(db : Burl::Database, text : String? = nil) : Nil
  store = Burl::Attachments.new(db.db)
  gone = files(db).find! { |a| text ? !a.absent? && String.new(store.open_bytes(a)) == text : a.absent? }
  store.remove(gone)
  db.save
end

# Removes the entry a copy without attachments had, with or without the
# bytes a sync has brought it since.
private def remove_old(db : Burl::Database) : Nil
  store = Burl::Attachments.new(db.db)
  store.remove(files(db).find! { |a| a.absent? || String.new(store.open_bytes(a)) == "home's bytes" })
  db.save
end

private def take(db : Burl::Database, to : Burl::Conflicts::Resolution) : Int64
  row = Burl::Conflicts.pending(db).first
  Burl::Conflicts.resolve!(db, row.id, to)
  db.save
  row.id
end

describe "removing one of two files of a name" do
  {"a file merge", "a sync"}.each do |way|
    it "never leaves home without the name the computer still has, by #{way}" do
      with_home do |home|
        with_file_of(home, stripped: true) do |computer, path|
          add_beside(computer, "the copy's")
          bring = -> { way == "a sync" ? sync(home, computer) : (home.import_from!(path); home.save) }
          bring.call
          take(home, Burl::Conflicts::Resolution::Mine)
          remove_old(computer)
          bring.call

          texts(home).should eq(["home's bytes"])
        end
      end
    end
  end

  # A merge never takes a file whose contents are here from a name with
  # two: the side that removed it is asked, once.
  {"a file merge", "a sync"}.each do |way|
    it "stays on the side that still holds both, by #{way}" do
      with_home do |home|
        add_beside(home, "a second", large: true)
        with_file_of(home, stripped: false) do |computer, path|
          remove(computer, "home's bytes")
          if way == "a sync"
            4.times { sync(home, computer) }
          else
            home.import_from!(path)
            home.save
            with_file_of(home, stripped: false) do |_, whole|
              computer.import_from!(whole)
              computer.save
            end
          end

          texts(home).should eq(["a second", "home's bytes"])
          texts(computer).should eq(["a second"])
          offered(computer).should eq([digest("home's bytes")])
          Burl::Conflicts.pending(home).should be_empty
          if way == "a sync"
            written = {home.merkle.root_hash, computer.merkle.root_hash}
            2.times { sync(home, computer) }
            {home.merkle.root_hash, computer.merkle.root_hash}.should eq(written)
          end
        end
      end
    end
  end

  it "travels as before for a name with one file" do
    with_home do |home|
      with_file_of(home, stripped: false) do |copy, path|
        remove(copy, "home's bytes")
        home.import_from!(path)

        files(home).should be_empty
      end
    end
  end

  it "replaces as before for a name with one file" do
    with_home do |home|
      with_file_of(home, stripped: false) do |copy, path|
        remove(copy, "home's bytes")
        add(copy, "the copy's")
        home.import_from!(path)

        texts(home).should eq(["the copy's"])
        Burl::Conflicts.pending(home).should be_empty
      end
    end
  end
end

describe "a pair this computer holds and home has only one of" do
  it "is not cut down by a pull, and home is asked about the other" do
    with_home do |home|
      add_beside(home, "a second", large: true)
      with_file_of(home, stripped: false) do |computer, _|
        remove(home, "home's bytes")
        sync(home, computer)

        texts(computer).should eq(["a second", "home's bytes"])
        offered(home).should eq([digest("home's bytes")])
        take(home, Burl::Conflicts::Resolution::Theirs)
        2.times { sync(home, computer) }

        texts(home).should contain("home's bytes")
        texts(computer).should contain("home's bytes")
        Burl::Conflicts.pending(home).should be_empty
        Burl::Conflicts.pending(computer).should be_empty
      end
    end
  end
end

describe "each side having let files go, one of this computer's without its bytes" do
  it "asks before anything is removed" do
    with_home(nil) do |home|
      add(home, "old", large: true)
      add_beside(home, "new", large: true)
      add_beside(home, "third", large: true)
      with_file_of(home, stripped: false) do |computer, _|
        computer.db.exec("DELETE FROM file_chunks WHERE file_id IN " \
                         "(SELECT id FROM files WHERE content_hash = ?)", digest("old"))
        remove(computer, "third")
        {"old", "new"}.each { |text| remove(home, text) }
        with_file_of(home, stripped: false) do |_, path|
          computer.import_from!(path)

          offered(computer).should eq([digest("third")])
          files(computer).size.should eq(2)
        end
      end
    end
  end
end

describe "the answer to a question about two files of one name" do
  { {Burl::Conflicts::Resolution::Mine, "home's bytes"}, {Burl::Conflicts::Resolution::Theirs, "the copy's"} }.each do |(to, kept)|
    it "stays after every side synced twice, answered #{to}" do
      with_home do |home|
        with_file_of(home, stripped: true) do |computer, _|
          add_beside(computer, "the copy's")
          sync(home, computer)
          take(home, to)
          2.times { sync(home, computer) }

          texts(home).should eq([kept])
          Burl::Conflicts.pending(home).should be_empty
          Burl::Conflicts.pending(computer).should be_empty
          # "Take theirs" leaves the computer what home chose. "Keep mine"
          # makes the computer's own go, as for a single file; home keeps the
          # bytes it was offered.
          to.mine? ? holds?(home, "the copy's").should(be_true) : texts(computer).should(contain("the copy's"))
        end
      end
    end
  end

  {false, true}.each do |first_large|
    it "takes one file of the two and Undo gives it back, the first stored #{first_large ? "large" : "small"}" do
      with_home(nil) do |home|
        add(home, "one", first_large)
        add_beside(home, "two", !first_large)
        with_file_of(home, stripped: false) do |copy, path|
          add_beside(copy, "three", large: true)
          home.import_from!(path)
          offered(home).should eq([digest("three")])

          id = take(home, Burl::Conflicts::Resolution::Theirs)
          texts(home).size.should eq(2)
          texts(home).should contain("three")

          Burl::Conflicts.undo!(home, id)
          texts(home).should eq(["one", "two"])
        end
      end
    end
  end
end

describe "renaming a file of a name the note has twice" do
  it "says how to get there without removing bytes first" do
    with_home do |home|
      add_beside(home, "a second", large: true)
      args = Burl::Verbs::Args.new(JSON.parse({"note" => alpha(home), "file" => "f.bin", "name" => "g.bin"}.to_json))
      expect_raises(Burl::Verbs::Refused,
        "This note has two files named f.bin. Attach the one you want to rename again under its new name, " \
        "then remove that one.") do
        Burl::Verbs.find("attachment.rename").not_nil!.run(Burl::Notes.new(home.db), args)
      end
      texts(home).should eq(["a second", "home's bytes"])
    end
  end
end

describe "a sync of a copy without attachments that added a file of a taken name" do
  it "keeps home's file and asks about the other, and the computer has both" do
    with_home do |home|
      with_file_of(home, stripped: true) do |computer, _|
        add_beside(computer, "the copy's")
        sync(home, computer)

        texts(home).should eq(["home's bytes"])
        offered(home).should eq([digest("the copy's")])
        files(computer).map(&.filename).should eq(["f.bin", "f.bin"])
        holds?(computer, "home's bytes").should be_true
        holds?(computer, "the copy's").should be_true
      end
    end
  end
end

describe "two processes attaching one name at once" do
  it "lets one in" do
    with_home(nil) do |home|
      id = alpha(home)
      other = Process.new("sqlite3", [home.path], input: :pipe, output: :pipe, error: :pipe)
      begin
        other.input.puts "BEGIN IMMEDIATE;"
        other.input.puts "INSERT INTO sqlar (name, note_id, filename, sz, data, content_hash) " \
                         "VALUES ('notes/#{id}/f.bin', #{id}, 'f.bin', 1, x'61', '#{digest("a")}');"
        other.input.puts "SELECT 'held';"
        other.input.flush
        other.output.gets.should eq("held")
        # Commits while the attach below waits for the write.
        other.input.puts ".system sleep 1"
        other.input.puts "COMMIT;"
        other.input.close

        expect_raises(Burl::Attachments::Refused, TAKEN) { add(home, "second", large: true) }
      ensure
        other.input.close unless other.input.closed?
        other.wait
      end
      files(home).size.should eq(1)
    end
  end
end

describe "a sync while a question waits about a file whose bytes are not here" do
  it "does not drop home's file" do
    with_question_without_bytes do |home, computer|
      2.times { sync(home, computer) }

      (holds?(home, "home's second") || holds?(computer, "home's second")).should be_true
    end
  end
end

describe "two new files of a name, from a note an older burl left with both" do
  it "are both kept at home, one of them asked about, after the computer synced" do
    with_home do |home|
      with_file_of(home, stripped: false) do |computer, _|
        remove(computer, "home's bytes")
        add(computer, "new one")
        add_beside(computer, "new two", large: true)
        2.times { sync(home, computer) }

        holds?(home, "home's bytes").should be_true
        {"new one", "new two"}.each do |text|
          (holds?(home, text) && holds?(computer, text)).should be_true
        end
        Burl::Conflicts.pending(home).size.should eq(1)
      end
    end
  end

  it "both arrive where the note has no file of the name" do
    with_home(nil) do |home|
      with_file_of(home, stripped: false) do |copy, path|
        add(copy, "new one")
        add_beside(copy, "new two", large: true)
        home.import_from!(path)

        texts(home).should eq(["new one", "new two"])
      end
    end
  end
end

# Home and the computer each dropped one file of a pair, and the computer
# meets a copy of home without attachments.
private def with_each_side_down_to_one(&)
  with_home do |home|
    add_beside(home, "a second", large: true)
    with_file_of(home, stripped: false) do |computer, _|
      remove(home, "a second")
      remove(computer, "home's bytes")
      yield home, computer
    end
  end
end

describe "each side having let a different file of a name go" do
  it "asks even where the other side's bytes are not here" do
    with_each_side_down_to_one do |home, computer|
      with_file_of(home, stripped: true) do |_, bare|
        computer.import_from!(bare)

        offered(computer).should eq([digest("home's bytes")])
        texts(computer).should eq(["a second"])
      end
    end
  end

  {Burl::Conflicts::Resolution::Mine, Burl::Conflicts::Resolution::Theirs}.each do |to|
    it "is settled by one answer, #{to}, on the computer" do
      with_each_side_down_to_one do |home, computer|
        sync(home, computer)
        texts(home).should eq(["home's bytes"])
        take(computer, to)
        2.times { sync(home, computer) }

        kept = to.mine? ? "a second" : "home's bytes"
        texts(home).should eq([kept])
        texts(computer).should eq([kept])
        Burl::Conflicts.pending(home).should be_empty
        Burl::Conflicts.pending(computer).should be_empty
      end
    end
  end
end

describe "a pair an older merge left out" do
  it "arrives whole, as a single file does" do
    with_home do |home|
      add_beside(home, "a second", large: true)
      with_file_of(home, stripped: false) do |copy, path|
        Burl::Notes.new(copy.db).create(nil, "Beta", body: "later")
        copy.save
        home.import_from!(path)
        # A record that a merge before files were carried left both out.
        home.db.exec "DELETE FROM sqlar"
        home.db.exec "DELETE FROM note_files"
        home.merkle.touch!(alpha(home))
        home.db.exec "UPDATE imports SET skipped_attachments = ?", [{sid(home), "f.bin"}].to_json
        # Another file on the note, so that the merge looks at its files.
        Burl::Attachments.new(copy.db).add(alpha(copy), "g.bin", "more".to_slice)
        copy.save
        home.save
        home.import_from!(path)

        holds?(home, "a second").should be_true
        holds?(home, "home's bytes").should be_true
      end
    end
  end
end

private def sid(db : Burl::Database) : String
  db.db.scalar("SELECT stable_id FROM notes WHERE id = ?", alpha(db)).as(String)
end

describe "a sync of a computer whose question offers a file it never had" do
  it "leaves home's replaced file with readable bytes in a waiting question" do
    with_question_without_bytes do |home, computer|
      sync(home, computer)

      want = digest("home's second")
      kept = {home, computer}.any? do |db|
        next false unless offered(db).includes?(want)
        bytes = Burl::Attachments.local_bytes(db.db, want)
        !bytes.nil? && Burl::Attachments.content_digest(bytes) == want
      end
      kept.should be_true
    end
  end

  it "gives that file to who takes it" do
    with_question_without_bytes do |home, computer|
      sync(home, computer)
      take(computer, Burl::Conflicts::Resolution::Theirs)

      texts(computer).should eq(["home's second"])
    end
  end
end
