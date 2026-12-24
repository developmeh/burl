require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# A fetched notebook starts with nothing accepted on the computer that
# fetched it: its guidance waits for a press and its recipes do not run.
# What other computers accepted, and everything else in the file, arrives as
# it was. The host and the fetcher are this one machine here, so the served
# file holds rows under the fetcher's own device id.

private record FaHome, db : Burl::Database, rules : Burl::Note, tidy : Burl::Note,
  inbox : Burl::Note, line : {String, String}

private DUE = Time.utc(2099, 1, 5, 9, 12)

private UNKNOWN     = "the fetched notebook holds a view or trigger burl did not write, so it was not kept."
private UNLIKE      = "the fetched notebook's tables are not as burl makes them, so it was not kept."
private NEWER       = "the fetched notebook was made by a newer burl, so it was not kept. Upgrade burl on this computer."
private DAMAGED     = "the fetched notebook failed its integrity check, so it was not kept."
private OLDER       = "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
private NEWER_STAMP = "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}"

private def fa_count(db : Burl::Database, table : String, device : String) : Int64
  db.db.query_one("SELECT count(*) FROM #{table} WHERE device = ?", device, as: Int64)
end

# A notebook with guidance in force, a scheduled recipe and a dated todo
# line, all accepted here, and the same accepts for another computer.
private def fa_home(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    rules = notes.create(nil, "Rules", body: "r")
    guidance = Burl::Guidance.new(db.db)
    guidance.set(rules.id, ["Ask first."])
    guidance.accept!(rules.id)
    tidy = notes.create(nil, "Tidy", body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]",
      format: "recipe")
    inbox = notes.create(nil, "Inbox")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id)
    todo = notes.create(nil, "Today", body: "water the plants [[Tidy]] due:2099-01-05", format: "todotxt")
    line = db.db.query_one("SELECT stable_id, text FROM blocks WHERE note_id = ?", todo.id, as: {String, String})
    Burl::Recipe::TodoLines.new(notes).record!(line[0], line[1])
    db.db.exec("INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, at_counter) " \
               "SELECT note_stable_id, 'other', guidance_hash, at_counter FROM guidance_acceptance")
    db.db.exec("INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach) " \
               "SELECT note_stable_id, 'other', recipe_hash, reach FROM recipe_acceptance")
    db.save
    yield FaHome.new(db, rules, tidy, inbox, line)
  end
end

private def fa_served(home : Burl::Database, &)
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    with_scratch_path("") do |dir|
      Dir.mkdir(dir)
      # Each host has its own key, so each has its own record of hosts met.
      saved = ENV["XDG_CONFIG_HOME"]?
      ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
      begin
        yield host.base_url, gate.code, File.join(dir, "fetched.burl")
      ensure
        saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
      end
    end
  ensure
    host.close
  end
end

# What the fetched notebook at `path` must be, against `home`.
private def fa_check(home : FaHome, path : String) : Nil
  here = Burl::DeviceId.current
  copy = Burl::Database.open(path)
  begin
    notes = Burl::Notes.new(copy.db)
    fa_count(copy, "guidance_acceptance", here).should eq(0)
    fa_count(copy, "recipe_acceptance", here).should eq(0)
    fa_count(copy, "guidance_acceptance", "other").should eq(fa_count(home.db, "guidance_acceptance", "other"))
    fa_count(copy, "recipe_acceptance", "other").should eq(fa_count(home.db, "recipe_acceptance", "other"))

    guidance = Burl::Guidance.new(copy.db)
    guidance.stored_lines(home.rules.id).should eq(["Ask first."])
    guidance.cascade(home.rules.id).complete?.should be_false

    acceptance = Burl::Recipe::Acceptance.new(copy.db, notes)
    acceptance.accepted?(home.tidy.id).should be_false
    log = Burl::Recipe::Schedule::TableRunLog.new(copy.db)
    Burl::Recipe::Schedule.run_due(notes, acceptance, log, DUE, here).should be_empty
    notes.find(home.inbox.id).not_nil!.archived?.should be_false
    Burl::Recipe::TodoLines.new(notes).yours?(home.line[0], home.line[1]).should be_false

    notes.find(home.rules.id).not_nil!.body.should eq("r")
    notes.find(home.tidy.id).not_nil!.body.should eq(Burl::Notes.new(home.db.db).find(home.tidy.id).not_nil!.body)

    # Accepting here works as for any notebook, and does not take the line
    # that arrived as typed here.
    guidance.accept!(home.rules.id)
    guidance.cascade(home.rules.id).complete?.should be_true
    acceptance.accept!(home.tidy.id).should be_true
    Burl::Recipe::TodoLines.new(notes).yours?(home.line[0], home.line[1]).should be_false
  ensure
    copy.close
  end
  again = Burl::Database.open(path)
  begin
    Burl::Recipe::TodoLines.new(Burl::Notes.new(again.db)).yours?(home.line[0], home.line[1]).should be_false
  ensure
    again.close
  end
end

describe "a fetched notebook" do
  # The control: the served notebook really has all of it accepted here.
  it "is accepted here where it is served from" do
    fa_home do |home|
      here = Burl::DeviceId.current
      Burl::Guidance.new(home.db.db).cascade(home.rules.id).complete?.should be_true
      Burl::Recipe::Acceptance.new(home.db.db, Burl::Notes.new(home.db.db)).accepted?(home.tidy.id).should be_true
      Burl::Recipe::TodoLines.new(Burl::Notes.new(home.db.db)).yours?(home.line[0], home.line[1]).should be_true
      fa_count(home.db, "recipe_acceptance", here).should be >= 2
    end
  end

  it "keeps no acceptance for this computer after a fetch" do
    fa_home do |home|
      fa_served(home.db) do |url, code, path|
        Burl::Serve::Client.fetch(url, code, path)
        fa_check(home, path)
      end
    end
  end

  it "keeps no acceptance for this computer after burl-backend fetch" do
    fa_home do |home|
      fa_served(home.db) do |url, code, path|
        Burl::CLI.run(["fetch", url, path, "--code=#{code}"], IO::Memory.new, IO::Memory.new)
          .should eq(Burl::CLI::OK)
        fa_check(home, path)
      end
    end
  end

  # A trigger that would put the rows back as they are removed.
  it "is not kept when its acceptances cannot be removed" do
    fa_home do |home|
      home.db.db.exec("CREATE TRIGGER keep_me AFTER DELETE ON guidance_acceptance BEGIN " \
                      "INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, at_counter) " \
                      "VALUES (old.note_stable_id, old.device, old.guidance_hash, old.at_counter); END")
      home.db.save
      fa_served(home.db) do |url, code, path|
        expect_raises(Burl::Serve::Client::Corrupt, UNKNOWN) { Burl::Serve::Client.fetch(url, code, path) }
        said = IO::Memory.new
        Burl::CLI.run(["fetch", url, path, "--code=#{code}"], IO::Memory.new, said).should_not eq(Burl::CLI::OK)
        said.to_s.should contain(UNKNOWN)
        said.to_s.should_not contain("NotCleared")
        File.exists?(path).should be_false
        File.exists?(Burl::Serve::Client.partial_path(path)).should be_false
      end
    end
  end

  # What a Sync that pulls whole does: fetch beside the open notebook, then
  # merge. The open notebook's own accepts are what they were.
  it "leaves the open notebook's accepts alone when a whole fetch is merged into it" do
    fa_home do |home|
      here = Burl::DeviceId.current
      with_scratch_path do |desk_path|
        home.db.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          Burl::Notes.new(home.db.db).create(nil, "Later", body: "new at home")
          home.db.save
          held = {fa_count(desk, "guidance_acceptance", here), fa_count(desk, "recipe_acceptance", here)}
          held[0].should be > 0
          fa_served(home.db) do |url, code, path|
            Burl::Serve::Client.fetch(url, code, path)
            desk.import_from!(path)
          end
          notes = Burl::Notes.new(desk.db)
          {fa_count(desk, "guidance_acceptance", here), fa_count(desk, "recipe_acceptance", here)}.should eq(held)
          desk.db.query_one("SELECT count(*) FROM notes WHERE title = 'Later'", as: Int64).should eq(1)
          Burl::Guidance.new(desk.db).cascade(home.rules.id).complete?.should be_true
          Burl::Recipe::Acceptance.new(desk.db, notes).accepted?(home.tidy.id).should be_true
        ensure
          desk.close
        end
      end
    end
  end
end

# The served notebook as a file that has just arrived, changed by `hostile`
# with a plain connection.
private def fa_arrived(hostile = [] of String, &)
  fa_home do |home|
    with_scratch_path do |path|
      home.db.publish_snapshot_to(path)
      DB.open("sqlite3://#{path}?max_pool_size=1") do |raw|
        hostile.each { |statement| raw.exec(statement) }
      end
      yield path
    end
  end
end

private def fa_refused(sentence : String, *hostile : String) : Nil
  fa_arrived(hostile.to_a) do |path|
    expect_raises(Burl::Serve::Client::NotCleared, sentence) { Burl::Serve::Client.unaccept!(path) }
  end
end

# What the file at `path` holds for this computer, read from the file alone.
private def fa_held_alone(path : String) : Int64
  DB.open("sqlite3://#{path}?max_pool_size=1&mode=ro&immutable=1") do |raw|
    %w[guidance_acceptance recipe_acceptance].sum(0_i64) do |table|
      raw.query_one("SELECT count(*) FROM #{table} WHERE device = ?", Burl::DeviceId.current, as: Int64)
    end
  end
end

describe "a fetched notebook's schema" do
  it "may not hold a view, under an acceptance table's name or any other" do
    %w[guidance_acceptance recipe_acceptance].each do |table|
      fa_refused(UNKNOWN, "DROP TABLE #{table}",
        "CREATE VIEW #{table} AS SELECT 'x' AS note_stable_id, 'y' AS device")
    end
    fa_refused(UNKNOWN, "CREATE VIEW extra AS SELECT 1")
  end

  it "may not hold a trigger burl does not declare" do
    fa_refused(UNKNOWN, "CREATE TRIGGER later AFTER UPDATE ON notes BEGIN SELECT 1; END")
  end

  it "may not hold a declared trigger's name over another body" do
    fa_refused(UNKNOWN, "DROP TRIGGER notes_set_updated_at",
      "CREATE TRIGGER notes_set_updated_at AFTER UPDATE ON notes BEGIN SELECT 1; END")
  end

  it "may not compute an acceptance's device" do
    fa_refused(UNLIKE, "DROP TABLE guidance_acceptance",
      "CREATE TABLE guidance_acceptance (note_stable_id TEXT, " \
      "device TEXT GENERATED ALWAYS AS ('x') VIRTUAL, guidance_hash BLOB)")
  end

  # The control, and a file in WAL mode: the rows are gone from the file
  # itself, which is all a rename carries.
  it "leaves this computer's rows out of the file itself, a WAL one too" do
    fa_arrived(["PRAGMA journal_mode = WAL"]) do |path|
      Burl::Serve::Client.unaccept!(path)
      File.exists?("#{path}-wal").should be_false
      File.exists?("#{path}-shm").should be_false
      fa_held_alone(path).should eq(0)
    end
  end

  # A notebook made before burl stripped its schema's comments.
  it "takes a declared trigger that carries comments" do
    fa_arrived do |path|
      DB.open("sqlite3://#{path}?max_pool_size=1") do |raw|
        sql = raw.query_one("SELECT sql FROM sqlite_schema WHERE name = 'notes_set_updated_at'", as: String)
        raw.exec "DROP TRIGGER notes_set_updated_at"
        raw.exec sql.sub("BEGIN", "BEGIN -- as schema.sql has it")
      end
      Burl::Serve::Client.unaccept!(path)
      fa_held_alone(path).should eq(0)
    end
  end
end

# A schema row retyped, so that its type says one thing and its SQL another.
private def fa_retyped(create : String, name : String, as_type : String) : Array(String)
  [create, "PRAGMA writable_schema = ON",
   "UPDATE sqlite_schema SET type = '#{as_type}' WHERE name = '#{name}'"]
end

describe "a fetched notebook before it is kept" do
  it "holds no trigger or view in a row that calls itself something else" do
    %w[table index].each do |as_type|
      [fa_retyped("CREATE TRIGGER later AFTER UPDATE ON notes BEGIN SELECT 1; END", "later", as_type),
       fa_retyped("CREATE VIEW extra AS SELECT 1", "extra", as_type)].each do |hostile|
        fa_arrived(hostile) do |path|
          expect_raises(Burl::Serve::Client::NotCleared) { Burl::Serve::Client.unaccept!(path) }
        end
      end
    end
  end

  it "may not add a rule to an acceptance table" do
    fa_refused(UNLIKE, "DROP TABLE guidance_acceptance",
      "CREATE TABLE guidance_acceptance (note_stable_id TEXT NOT NULL, device TEXT NOT NULL, " \
      "guidance_hash BLOB NOT NULL, accepted_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), " \
      "at_counter INTEGER, PRIMARY KEY (note_stable_id, device) ON CONFLICT IGNORE) STRICT")
  end

  it "may not compute a column of any table" do
    fa_refused(UNLIKE, "ALTER TABLE notes ADD COLUMN extra TEXT GENERATED ALWAYS AS (title) VIRTUAL")
  end

  it "keeps a file of a newer format that passes, cleared and not upgraded" do
    fa_arrived([NEWER_STAMP]) do |path|
      Burl::Serve::Client.unaccept!(path)
      Burl::Migrate.stamped_version(path).should eq(Burl::Migrate::CURRENT_VERSION + 1)
      fa_held_alone(path).should eq(0)
    end
  end

  it "says a newer burl made a newer file it cannot pass" do
    fa_refused(NEWER, NEWER_STAMP, "CREATE TRIGGER later AFTER UPDATE ON notes BEGIN SELECT 1; END")
    fa_refused(NEWER, NEWER_STAMP, "DROP TABLE guidance_acceptance",
      "CREATE TABLE guidance_acceptance (note_stable_id TEXT, device TEXT, guidance_hash BLOB)")
  end

  it "may not hold a table or a column burl does not declare" do
    fa_refused(NEWER, "CREATE TABLE extra (note TEXT)")
    fa_refused(NEWER, "ALTER TABLE notes ADD COLUMN extra TEXT")
    fa_refused(NEWER, NEWER_STAMP, "ALTER TABLE recipe_acceptance ADD COLUMN extra TEXT")
    fa_refused(NEWER, NEWER_STAMP, "CREATE TABLE extra (note TEXT)")
  end

  it "may not fail SQLite's integrity check" do
    fa_refused(DAMAGED, "PRAGMA ignore_check_constraints = ON",
      "UPDATE notes SET format = 'no such format'")
  end

  it "is upgraded where it lies when it is of an older format, and then cleared" do
    fa_arrived([OLDER]) do |path|
      Burl::Serve::Client.unaccept!(path)
      Burl::Migrate.stamped_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
      fa_held_alone(path).should eq(0)
      Dir.glob("#{path}*").should eq([path])
    end
  end

  # A trigger under a declared name, in an older file, could run during the
  # upgrade. Refused, or replaced by burl's own: either way no row of this
  # computer's and no other body is left.
  it "keeps neither another body nor its rows from an older file" do
    fa_arrived([OLDER, "DROP TRIGGER notes_set_updated_at",
                "CREATE TRIGGER notes_set_updated_at AFTER UPDATE ON notes BEGIN SELECT 1; END"]) do |path|
      begin
        Burl::Serve::Client.unaccept!(path)
      rescue Burl::Serve::Client::NotCleared
        next
      end
      fa_held_alone(path).should eq(0)
      DB.open("sqlite3://#{path}?max_pool_size=1") do |raw|
        sql = raw.query_one("SELECT sql FROM sqlite_schema WHERE name = 'notes_set_updated_at'", as: String)
        Burl::SchemaKnowledge.declares_as?("trigger", "notes_set_updated_at", sql).should be_true
      end
    end
  end

  # The stamp says current and the schema is not.
  it "is refused when it says this format and lacks a part of it" do
    fa_refused(UNKNOWN, "DROP TRIGGER notes_set_updated_at")
    fa_refused(UNLIKE, "DROP TABLE recipe_acceptance")
  end

  it "leaves nothing of a refused fetch on disk" do
    fa_home do |home|
      home.db.db.exec("CREATE TRIGGER later AFTER UPDATE ON notes BEGIN SELECT 1; END")
      home.db.save
      config = ENV["XDG_CONFIG_HOME"]? || File.join(ENV["HOME"], ".config")
      fa_served(home.db) do |url, code, path|
        Burl::Serve::Client.identify(url, code) # the host's key is met first
        before = Dir.glob("#{config}/**/*").sort!
        expect_raises(Burl::Serve::Client::NotCleared) { Burl::Serve::Client.fetch(url, code, path) }
        Dir.glob("#{File.dirname(path)}/**/*", match: File::MatchOptions::DotFiles)
          .reject { |name| File.directory?(name) || name.starts_with?("#{File.dirname(path)}/config/") }.should be_empty
        Dir.glob("#{config}/**/*").sort!.should eq(before)
      end
    end
  end
end

private DECLARED = "CREATE TRIGGER t AFTER UPDATE ON notes BEGIN SELECT 'a b'; END"

describe "how a fetched file's schema is read" do
  # SQLite writes "CREATE TABLE " itself, so another spelling has to be put in
  # the row.
  it "finds a computed column however the table's text is written" do
    fa_refused(UNLIKE, "DROP TABLE sync_peers",
      "CREATE TABLE sync_peers (peer TEXT, scope TEXT, sync_id TEXT, synced_at TEXT AS (peer))",
      "PRAGMA writable_schema = ON",
      "UPDATE sqlite_schema SET sql = 'CREATE' || char(9) || substr(sql, 8) WHERE name = 'sync_peers'")
  end

  it "holds no virtual table where burl makes an ordinary one" do
    fa_refused(UNLIKE, "DROP TABLE sync_peers",
      "CREATE VIRTUAL TABLE sync_peers USING fts5(peer, scope, sync_id, synced_at)")
  end

  # Two dashes inside a string are no comment, and white space there is kept.
  it "compares a quoted token as written" do
    other = "CREATE TRIGGER t AFTER UPDATE ON notes BEGIN SELECT 'a --' ; DELETE FROM notes; SELECT 'x\nb'; END"
    Burl::SchemaKnowledge.plain(other).should_not eq(Burl::SchemaKnowledge.plain(DECLARED))
    Burl::SchemaKnowledge.plain("SELECT 'a  b'").should_not eq(Burl::SchemaKnowledge.plain(DECLARED[/SELECT 'a b'/]))
    ["\"a -- b\"", "`a -- b`", "[a -- b]", "'it''s -- so'", "/* ' -- */"].each do |token|
      Burl::SchemaKnowledge.plain("x #{token}  y -- z\nw").should eq("x #{token} y w")
    end
  end
end
