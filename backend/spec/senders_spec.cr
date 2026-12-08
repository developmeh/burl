require "./spec_helper"
require "../src/burl/cli"

# Plan 280, SLICE MR-TRUST part 1 (note 1067): a drain records its copy
# as a sender on the first arrival, untrusted and guarded, and never
# changes `senders` otherwise, whatever the copy's own table says (Paul,
# REVIEW 1071: "In the file only"). Helpers are prefixed `snd_`, since
# every backend spec shares one binary.

private def snd_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } || raise "no note titled #{title.inspect}"
end

private def snd_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(snd_note(db, title).id)[index].stable_id, text)
end

# Home with Alpha ("one", "two"), and one published copy.
private def snd_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo")
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def snd_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

# The copy's token, as home recorded it when it published the copy.
private def snd_token(copy_path : String) : String
  token = nil
  snd_copy(copy_path) { |copy| token = copy.db.query_one("SELECT copy_id FROM published_copies", as: String) }
  token.not_nil!
end

# Every byte of `senders`, row by row: `quote()` keeps a NULL apart from
# the text "NULL" and an integer apart from its digits.
private def snd_dump(db : Burl::Database) : Array(String)
  rows = [] of String
  db.db.query_each(<<-SQL) { |rs| rows << rs.read(String) }
    SELECT quote(token) || '|' || quote(alias) || '|' || quote(trusted) || '|' || quote(policy)
           || '|' || quote(is_primary) || '|' || quote(created_at)
    FROM senders ORDER BY token
    SQL
  rows
end

# Both sides edit Alpha's first line, so one item waits; the copy's
# senders table also says things home's does not.
private def snd_drain_contested(home : Burl::Database, copy_path : String) : Nil
  snd_copy(copy_path) do |copy|
    snd_set(copy, "Alpha", 0, "one, the copy's")
    copy.db.exec "INSERT INTO senders (token, alias, trusted, policy, is_primary) VALUES ('stranger', 'Their pal', 1, 'sender_wins', 0)"
  end
  snd_set(home, "Alpha", 0, "one, mine")
  home.save
  home.import_from!(copy_path)
end

describe "MR-TRUST: a drain records its sender (plan 280, note 1067)" do
  it "records a first drain's copy as one untrusted, guarded sender, and every contested item waits" do
    snd_fork do |home, copy_path|
      token = snd_token(copy_path)
      Burl::Senders.all(home.db).should be_empty
      snd_drain_contested(home, copy_path)
      senders = Burl::Senders.all(home.db)
      senders.map { |s| {s.token, s.alias_name, s.trusted, s.policy, s.primary} }
        .should eq([{token, nil, false, "guarded", false}])
      Burl::Conflicts.pending(home).size.should eq(1)
      Burl::Proposals.open(home).size.should eq(1)
    end
  end

  it "leaves home's senders rows byte-identical when a known copy drains, whatever the copy's own rows say" do
    snd_fork do |home, copy_path|
      token = snd_token(copy_path)
      home.db.exec "INSERT INTO senders (token, alias, trusted, policy) VALUES (?, 'my laptop', 1, 'home_wins')", token
      home.db.exec "INSERT INTO senders (token, alias) VALUES ('phone', 'my phone')"
      home.save
      snd_copy(copy_path) do |copy|
        copy.db.exec "INSERT INTO senders (token, alias, trusted, policy, is_primary) VALUES (?, 'renamed there', 1, 'sender_wins', 1)", token
        copy.db.exec "INSERT INTO senders (token, alias) VALUES ('phone', 'their name for it')"
      end
      before = snd_dump(home)
      snd_drain_contested(home, copy_path)
      snd_dump(home).should eq(before)
    end
  end

  it "brings none of the copy's senders home on a first drain: only the copy itself, with the defaults" do
    snd_fork do |home, copy_path|
      token = snd_token(copy_path)
      snd_drain_contested(home, copy_path)
      Burl::Senders.all(home.db).map(&.token).should eq([token])
    end
  end

  it "keeps the name and trust home gave a sender when the same copy drains again" do
    snd_fork do |home, copy_path|
      token = snd_token(copy_path)
      snd_drain_contested(home, copy_path)
      home.db.exec "UPDATE senders SET alias = 'my laptop', trusted = 1 WHERE token = ?", token
      home.save
      before = snd_dump(home)
      snd_copy(copy_path) { |copy| snd_set(copy, "Alpha", 1, "two, again") }
      home.import_from!(copy_path)
      snd_dump(home).should eq(before)
    end
  end
end

describe "MR-TRUST: burl-backend senders (plan 280, note 1067)" do
  it "lists senders, names one by the start of its id, and the name reaches the author card" do
    snd_fork do |home, copy_path|
      token = snd_token(copy_path)
      snd_drain_contested(home, copy_path)
      import_id = Burl::Proposals.open(home).first.import_id
      path = home.path
      home.close

      said = IO::Memory.new
      Burl::CLI.run(["senders", path], said, IO::Memory.new).should eq(Burl::CLI::OK)
      said.to_s.should eq("%-8s  %-20s  %-11s  %s\n" % {token[0, 8], "-", "not trusted", "guarded"})

      said = IO::Memory.new
      Burl::CLI.run(["senders", path, "name", token[0, 6], "my laptop"], said, IO::Memory.new).should eq(Burl::CLI::OK)
      said.to_s.should eq("named sender #{token[0, 8]} my laptop\n")

      db = Burl::Database.open(path)
      begin
        Burl::Senders.alias_of(db.db, token).should eq("my laptop")
        db.db.using_connection { |conn| Burl::Attribution.import_author(conn, import_id) }.should eq("my laptop")
      ensure
        db.close
      end

      said = IO::Memory.new
      Burl::CLI.run(["senders", path, "name", token[0, 6], " "], said, IO::Memory.new).should eq(Burl::CLI::OK)
      said.to_s.should eq("cleared the name of sender #{token[0, 8]}\n")
    end
  end

  it "refuses a sender id that starts no sender's, and a bad shape" do
    snd_fork do |home, copy_path|
      snd_drain_contested(home, copy_path)
      path = home.path
      home.close
      err = IO::Memory.new
      Burl::CLI.run(["senders", path, "name", "zzzz", "x"], IO::Memory.new, err).should eq(Burl::CLI::REFUSED)
      err.to_s.should eq("no sender's id starts with zzzz\n")
      err = IO::Memory.new
      Burl::CLI.run(["senders", path, "rename"], IO::Memory.new, err).should eq(Burl::CLI::REFUSED)
      err.to_s.should eq("senders takes PATH, or PATH name SENDER NAME\n")
    end
  end
end
