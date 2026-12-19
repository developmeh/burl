require "./spec_helper"
require "../src/burl/cli"
require "digest/sha256"

# Plan 2542, REBUILDWAY (REVIEW 2619, DESIGN 2689). An import stops a copy
# whose lines do not match the copy's own record of them
# (`import_reads_its_record_spec.cr`). On a person's say it can go on: the
# import rebuilds the record of its own working copy from that copy's
# lines and takes the result as a file burl never stamped. No sender is
# recorded, the copy file is not written to, and home's record of the
# copy's lineage stays as it was. A fork has no way through. Helpers are
# prefixed `irw_`, since every backend spec shares one binary.

IRW_SENTENCE = "This copy does not match its own record of its notes. Nothing was merged."
IRW_BY_HAND  = "UPDATE blocks SET text = 'two, by hand' WHERE text = 'two'"

private def irw_raw(path : String, sql : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}?initial_pool_size=1&max_pool_size=1") do |raw|
    raw.using_connection do |conn|
      handle = conn.as(SQLite3::Connection).to_unsafe
      code = LibSQLite3.exec(handle, sql, nil, nil, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?
    end
  end
end

# A home with Alpha ("one", "two", "three") and Beta ("four"), published
# as a copy. `edit` runs on the copy through burl's own writers; `raw_sql`
# then runs on it at rest, on a plain connection, as another program
# would write it.
private def irw_pair(raw_sql : String? = IRW_BY_HAND, edit : Proc(Burl::Database, Nil)? = nil, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    notes.create(nil, "Alpha", body: "one\ntwo\nthree")
    notes.create(nil, "Beta", body: "four")
    home.save
    copy_path = File.join(File.dirname(home.path), "irw-copy-#{Random::Secure.hex(4)}.burl")
    begin
      home.publish_copy_to(copy_path)
      if edit
        copy = Burl::Database.open(copy_path)
        begin
          edit.call(copy)
        ensure
          copy.save
          copy.close
        end
      end
      irw_raw(copy_path, raw_sql) if raw_sql
      yield home, copy_path
    ensure
      {copy_path, "#{copy_path}-wal", "#{copy_path}-shm"}.each { |path| File.delete(path) if File.exists?(path) }
    end
  end
end

private def irw_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |note| note.title == title }
end

private def irw_lines(db : Burl::Database, title : String) : Array(String)
  db.db.query_all("SELECT text FROM blocks WHERE note_id = ? ORDER BY ordinal", irw_note(db, title).id, as: String)
end

private def irw_titles(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT title FROM notes ORDER BY title", as: String)
end

# What an import that wrote anything to home would move.
private def irw_state(home : Burl::Database) : Array(String)
  counts = %w[imports objects object_edges merge_conflicts senders].map do |table|
    "#{table}=#{home.db.scalar("SELECT COUNT(*) FROM #{table}")}"
  end
  counts + home.db.query_all("SELECT text FROM blocks ORDER BY note_id, ordinal", as: String) + irw_titles(home)
end

# Home's record of the lineages it published, and where each one's pin is.
private def irw_lineage(home : Burl::Database) : Array(String)
  rows = home.db.query_all("SELECT copy_id, hex(fork_root), consumed_at, hex(consumed_root) FROM published_copies " \
                           "WHERE is_copy = 0 ORDER BY copy_id", as: {String, String, String?, String?})
  rows.map { |(id, root, at, consumed)| "#{id} #{root} #{at} #{consumed} #{home.merkle.root_hash_named("fork:#{id}")}" }
end

private def irw_senders(home : Burl::Database) : Int64
  home.db.scalar("SELECT COUNT(*) FROM senders").as(Int64)
end

# The copy file as it lies on disk: its bytes, and which sidecars exist.
private def irw_file(path : String) : {String, Bool, Bool}
  {Digest::SHA256.hexdigest(File.read(path)), File.exists?("#{path}-wal"), File.exists?("#{path}-shm")}
end

private def irw_stopped(home : Burl::Database, path : String, rebuild : Bool) : Burl::Import::RecordMismatch
  before = irw_state(home)
  previewed = expect_raises(Burl::Import::RecordMismatch) { home.import_report(path, rebuild_record: rebuild) }
  imported = expect_raises(Burl::Import::RecordMismatch) { home.import_from!(path, rebuild_record: rebuild) }
  {previewed.message, imported.message}.should eq({IRW_SENTENCE, IRW_SENTENCE})
  previewed.way_through?.should eq(imported.way_through?)
  irw_state(home).should eq(before)
  imported
end

# A home whose Alpha links to Beta when `linked`, and sits under a parent
# with guidance when `guided`; Alpha forked to a file. `drop` names pins
# the fork then removes and records the removal of, as burl would, so its
# record names them no more; `raw_sql` then runs on the fork at rest.
private def irw_fork(raw_sql : String, linked : Bool = false, guided : Bool = false,
                     drop : Array(String) = [] of String, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    notes.create(nil, "Beta", body: "four")
    parent = guided ? notes.create(nil, "Parent", body: "p") : nil
    alpha = notes.create(parent.try(&.id), "Alpha", body: linked ? "one\ntwo\nsee [[Beta]]" : "one\ntwo\nthree")
    parent.try do |p|
      Burl::Guidance.new(home.db).set(p.id, ["rule one"])
      Burl::Guidance.new(home.db).accept!(p.id)
    end
    home.save
    with_scratch_path do |fork_path|
      Burl::Fork.write!(home, alpha.id, fork_path)
      irw_unpin(fork_path, drop) unless drop.empty?
      irw_raw(fork_path, raw_sql)
      yield home, fork_path
    end
  end
end

# Removes `keys` from the file's settings and publishes its record again,
# so neither its rows nor its record name them.
private def irw_unpin(path : String, keys : Array(String)) : Nil
  file = Burl::Database.open(path)
  begin
    keys.each { |key| file.db.exec "DELETE FROM file_settings WHERE key = ?", key }
    file.merkle.update_root!
  ensure
    file.save
    file.close
  end
end

private def irw_settings(path : String) : Array(String)
  found = [] of String
  DB.open("sqlite3://#{URI.encode_path(path)}?initial_pool_size=1&max_pool_size=1") do |raw|
    found = raw.query_all("SELECT key FROM file_settings ORDER BY key", as: String)
  end
  found
end

describe "an import that rebuilds a copy's record on a person's say (plan 2542, REBUILDWAY)" do
  it "stops with no say, as before, and answers that a whole copy has a way through" do
    irw_pair do |home, copy|
      irw_stopped(home, copy, rebuild: false).way_through?.should be_true
    end
  end

  it "takes the copy's lines with the say, and the preview and the import both say the record was rebuilt" do
    irw_pair do |home, copy|
      report = home.import_report(copy, rebuild_record: true)
      {report.rebuilt, report.copy_id, report.nothing_to_do}.should eq({true, nil, false})
      irw_lines(home, "Alpha").should eq(["one", "two", "three"])
      result = home.import_from!(copy, rebuild_record: true)
      {result.rebuilt, result.conflict_count}.should eq({true, 0})
      irw_lines(home, "Alpha").should eq(["one", "two, by hand", "three"])
    end
  end

  it "writes nothing to home at the preview" do
    irw_pair do |home, copy|
      before = irw_state(home)
      home.import_report(copy, rebuild_record: true)
      irw_state(home).should eq(before)
    end
  end

  it "records no sender, and leaves home's record of the copy's lineage and its pin as they were" do
    # The control: the same copy as published records its sender and moves the lineage.
    irw_pair(raw_sql: nil, edit: ->(copy : Burl::Database) { Burl::Notes.new(copy.db).append_body(irw_note(copy, "Alpha").id, "five"); nil }) do |home, copy|
      lineage = irw_lineage(home)
      home.import_from!(copy)
      irw_senders(home).should eq(1)
      irw_lineage(home).should_not eq(lineage)
    end
    irw_pair do |home, copy|
      lineage = irw_lineage(home)
      lineage.size.should eq(1)
      result = home.import_from!(copy, rebuild_record: true)
      irw_senders(home).should eq(0)
      Burl::Senders.token_for(home.db, result.import_id.not_nil!).should be_nil
      irw_lineage(home).should eq(lineage)
    end
  end

  it "does not write to the copy file" do
    irw_pair do |home, copy|
      before = irw_file(copy)
      home.import_report(copy, rebuild_record: true)
      home.import_from!(copy, rebuild_record: true)
      irw_file(copy).should eq(before)
    end
  end

  it "takes a copy that matches its record as it does today, with the say: stamped, its sender recorded, not rebuilt" do
    irw_pair(raw_sql: nil, edit: ->(copy : Burl::Database) { Burl::Notes.new(copy.db).append_body(irw_note(copy, "Alpha").id, "five"); nil }) do |home, copy|
      report = home.import_report(copy, rebuild_record: true)
      {report.rebuilt, report.copy_id.nil?}.should eq({false, false})
      result = home.import_from!(copy, rebuild_record: true)
      result.rebuilt.should be_false
      irw_senders(home).should eq(1)
      irw_lines(home, "Alpha").last.should eq("five")
    end
  end

  it "asks again each time: the same copy is stopped again with no say after it was taken with one" do
    irw_pair do |home, copy|
      home.import_from!(copy, rebuild_record: true)
      expect_raises(Burl::Import::RecordMismatch) { home.import_from!(copy) }
    end
  end

  it "leaves a line both sides changed waiting for a person" do
    theirs = ->(copy : Burl::Database) do
      line = Burl::Blocks.new(copy.db).of(irw_note(copy, "Alpha").id)[0].stable_id
      Burl::Blocks.new(copy.db).set_text(line, "one, theirs")
      nil
    end
    irw_pair(edit: theirs) do |home, copy|
      line = Burl::Blocks.new(home.db).of(irw_note(home, "Alpha").id)[0].stable_id
      Burl::Blocks.new(home.db).set_text(line, "one, mine")
      home.save
      result = home.import_from!(copy, rebuild_record: true)
      result.conflict_count.should eq(1)
      irw_lines(home, "Alpha").should eq(["one, mine", "two, by hand", "three"])
    end
  end

  it "deletes at home a note the copy deleted, as any copy's deletion lands, and the preview lists it as deleted" do
    drop_beta = ->(copy : Burl::Database) { Burl::Notes.new(copy.db).delete(irw_note(copy, "Beta").id); nil }
    # The control: with its record matching, the copy's deletion lands.
    irw_pair(raw_sql: nil, edit: drop_beta) do |home, copy|
      home.import_report(copy).notes.map { |note| {note.title, note.kind} }.should contain({"Beta", "deleted"})
      home.import_from!(copy)
      irw_titles(home).should eq(["Alpha"])
    end
    irw_pair(edit: drop_beta) do |home, copy|
      report = home.import_report(copy, rebuild_record: true)
      report.notes.map { |note| {note.title, note.kind} }.should contain({"Beta", "deleted"})
      irw_titles(home).should eq(["Alpha", "Beta"])
      home.import_from!(copy, rebuild_record: true)
      irw_titles(home).should eq(["Alpha"])
      irw_lines(home, "Alpha")[1].should eq("two, by hand")
    end
  end
end

describe "a fork whose lines do not match its record has no way through (plan 2542, REBUILDWAY)" do
  it "stays stopped, with the say or without, for a fork that carries its fork_of pin" do
    irw_fork(IRW_BY_HAND) do |home, fork|
      irw_settings(fork).should contain("fork_of")
      irw_stopped(home, fork, rebuild: false).way_through?.should be_false
      irw_stopped(home, fork, rebuild: true).way_through?.should be_false
    end
  end

  it "stays stopped for a fork whose fork_of pin was removed from its rows by hand, since its record still names it" do
    irw_fork("DELETE FROM file_settings WHERE key = 'fork_of'") do |home, fork|
      irw_settings(fork).should_not contain("fork_of")
      irw_stopped(home, fork, rebuild: false).way_through?.should be_false
      irw_stopped(home, fork, rebuild: true).way_through?.should be_false
    end
  end

  it "stays stopped for a copy whose rows name a fork_of pin its record does not" do
    irw_pair(raw_sql: "INSERT INTO file_settings (key, value, device) VALUES ('fork_of', 'by hand', 'd')") do |home, copy|
      irw_stopped(home, copy, rebuild: false).way_through?.should be_false
      irw_stopped(home, copy, rebuild: true).way_through?.should be_false
    end
  end

  it "stays stopped for a fork given away only by its guidance_from_home pin" do
    irw_fork(IRW_BY_HAND, guided: true, drop: ["fork_of"]) do |home, fork|
      irw_settings(fork).should contain("guidance_from_home")
      irw_settings(fork).should_not contain("fork_of")
      irw_stopped(home, fork, rebuild: false).way_through?.should be_false
      irw_stopped(home, fork, rebuild: true).way_through?.should be_false
    end
  end

  it "stays stopped for a fork with no pin that its stamp and its Linked from home folder give away" do
    irw_fork(IRW_BY_HAND, linked: true, drop: ["fork_of", "guidance_from_home"]) do |home, fork|
      (irw_settings(fork) & ["fork_of", "guidance_from_home"]).should be_empty
      irw_stopped(home, fork, rebuild: false).way_through?.should be_false
      irw_stopped(home, fork, rebuild: true).way_through?.should be_false
    end
  end

  it "takes a fork nothing gives away as a whole copy, and still deletes no note at home" do
    # A fork with no pin in its rows or its record, no folder and no
    # guidance is not recognized as one on master either
    # (`Import.fork_shape`), so the way through is open to it. What it
    # carries is merged, and home keeps the note the fork never carried.
    irw_fork(IRW_BY_HAND, drop: ["fork_of"]) do |home, fork|
      (irw_settings(fork) & ["fork_of", "guidance_from_home"]).should be_empty
      irw_stopped(home, fork, rebuild: false).way_through?.should be_true
      home.import_from!(fork, rebuild_record: true)
      irw_titles(home).should eq(["Alpha", "Beta"])
    end
  end

  it "takes a fork that pulled from home, with nothing left to give it away, and home still holds every note" do
    # `pull` then `merge` run in the fork, as the CLI verbs run them, bring
    # home's trees into the fork file. Home's notes: Beta from before the
    # fork, Gamma made before the pull, Delta made after it.
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Beta", body: "four")
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, alpha.id, fork_path)
        notes.create(nil, "Gamma", body: "five")
        home.save
        fork = Burl::Database.open(fork_path)
        begin
          with_scratch_path do |dest|
            rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
            plan = Burl::SyncExchange.plan_pull(fork, rows)
            tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
            Burl::SyncExchange.rebuild!(fork, tree, plan, dest) { |hash| raise "fetched #{hash}" }
            fork.import_from!(dest)
            Burl::SyncExchange.keep_pulled!(fork, dest)
          end
          irw_titles(fork).should contain("Gamma")
          {"fork_of", "guidance_from_home"}.each { |key| fork.db.exec "DELETE FROM file_settings WHERE key = ?", key }
          fork.merkle.update_root!
        ensure
          fork.save
          fork.close
        end
        notes.create(nil, "Delta", body: "six")
        home.save
        irw_raw(fork_path, IRW_BY_HAND)
        (irw_settings(fork_path) & ["fork_of", "guidance_from_home"]).should be_empty
        irw_stopped(home, fork_path, rebuild: false).way_through?.should be_true
        home.import_from!(fork_path, rebuild_record: true)
        irw_titles(home).should eq(["Alpha", "Beta", "Delta", "Gamma"])
      end
    end
  end
end

# Home as it stands on disk, read through a handle of its own: the CLI
# examples close theirs first, as a terminal finds the file.
private def irw_state_of(path : String) : Array(String)
  db = Burl::Database.open(path)
  begin
    irw_state(db)
  ensure
    db.close
  end
end

# The CLI, with the terminal's answer given: nil is no terminal. Answers
# the exit code, stdout, stderr and each prompt the terminal was shown.
private def irw_cli(args : Array(String), answer : String?) : {Int32, String, String, Array(String)}
  saved = Burl::CLI.trust_tty
  asked = [] of String
  Burl::CLI.trust_tty = ->(prompt : String) : String? { asked << prompt; answer }
  stdout, stderr = IO::Memory.new, IO::Memory.new
  begin
    {Burl::CLI.run(args, stdout, stderr), stdout.to_s, stderr.to_s, asked}
  ensure
    Burl::CLI.trust_tty = saved
  end
end

IRW_HINT  = "Its lines can still be merged, as an unsigned copy: add --rebuild-record."
IRW_WILL  = "Its record will be rebuilt from its lines, and it will be merged as an unsigned copy."
IRW_ASK   = "Type rebuild to merge it: "
IRW_FORK  = "A fork's lines cannot be imported this way."
IRW_NOTTY = "merging a rebuilt copy needs a terminal to type into. Import it in the app instead."

describe "burl-backend merge and report --rebuild-record (plan 2542, REBUILDWAY)" do
  it "says under the stop that the flag exists, and asks nothing, with no flag" do
    irw_pair do |home, copy|
      home_path = home.path
      home.close
      before = irw_state_of(home_path)
      code, said, err, asked = irw_cli(["merge", home_path, copy], "rebuild")
      {code, said, err}.should eq({1, "", "burl-backend: #{IRW_SENTENCE}\n#{IRW_HINT}\n"})
      asked.should be_empty
      irw_state_of(home_path).should eq(before)
    end
  end

  it "says what it will do, asks for the word at the terminal, and merges on rebuild" do
    irw_pair do |home, copy|
      home_path = home.path
      home.close
      code, said, err, asked = irw_cli(["merge", home_path, copy, "--rebuild-record"], "rebuild")
      {code, err}.should eq({0, ""})
      said.lines.first(3).should eq([
        "#{copy} does not match its own record of its notes.",
        IRW_WILL,
        "merged #{copy} into #{home_path}",
      ])
      asked.should eq([IRW_ASK])
      reopened = Burl::Database.open(home_path)
      begin
        irw_lines(reopened, "Alpha")[1].should eq("two, by hand")
      ensure
        reopened.close
      end
    end
  end

  it "merges nothing with no terminal, and nothing on any other answer" do
    irw_pair do |home, copy|
      home_path = home.path
      home.close
      before = irw_state_of(home_path)
      code, _, err, asked = irw_cli(["merge", home_path, copy, "--rebuild-record"], nil)
      {code, err, asked.size}.should eq({1, "burl-backend: #{IRW_NOTTY}\n", 1})
      code, _, err, asked = irw_cli(["merge", home_path, copy, "--rebuild-record"], "yes")
      {code, err, asked.size}.should eq({1, "burl-backend: nothing was merged.\n", 1})
      irw_state_of(home_path).should eq(before)
    end
  end

  it "asks nothing and prints no rebuilt line for a copy that matches its record" do
    irw_pair(raw_sql: nil, edit: ->(copy : Burl::Database) { Burl::Notes.new(copy.db).append_body(irw_note(copy, "Alpha").id, "five"); nil }) do |home, copy|
      home_path = home.path
      home.close
      code, said, err, asked = irw_cli(["merge", home_path, copy, "--rebuild-record"], nil)
      {code, err}.should eq({0, ""})
      asked.should be_empty
      said.should_not contain("rebuilt")
      said.lines.first.should eq("merged #{copy} into #{home_path}")
    end
  end

  it "previews with the flag: report says the record will be rebuilt, asks nothing and writes nothing" do
    irw_pair do |home, copy|
      home_path = home.path
      home.close
      before = irw_state_of(home_path)
      code, said, err, asked = irw_cli(["report", home_path, copy, "--rebuild-record"], nil)
      {code, err}.should eq({0, ""})
      asked.should be_empty
      said.lines.first(4).should eq([
        "#{copy} does not match its own record of its notes.",
        IRW_WILL,
        "#{copy} -> #{home_path}",
        "copy (unstamped; base discovered from a shared root)",
      ])
      irw_state_of(home_path).should eq(before)
    end
  end

  it "says a fork has no way through, and asks nothing, with the flag or without" do
    irw_fork(IRW_BY_HAND) do |home, fork|
      home_path = home.path
      home.close
      before = irw_state_of(home_path)
      [["merge", home_path, fork], ["merge", home_path, fork, "--rebuild-record"],
       ["report", home_path, fork, "--rebuild-record"]].each do |args|
        code, said, err, asked = irw_cli(args, "rebuild")
        {code, said, err}.should eq({1, "", "burl-backend: #{IRW_SENTENCE}\n#{IRW_FORK}\n"})
        asked.should be_empty
      end
      irw_state_of(home_path).should eq(before)
    end
  end
end
