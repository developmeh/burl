require "./spec_helper"
require "../src/burl/cli"
# `IdentitySpecAgent`, a real OpenSSH agent per machine.
require "./identity_spec"

# Plan 280, SLICE MR-TRUST part 2a (note 1067; ADR-0054's policy table;
# REVIEW 2367): a trusted sender's policy settles contested items on
# arrival. Sender wins takes the copy's side, home wins keeps home's, and
# primary machine takes the copy's side when the sender is the primary.
# Deletion against an edit is never contested (edit beats deletion), and a
# rename rebinds home's links, whatever the policy. Only a sender named by
# a machine's key holds a policy (REVIEW 2559 item 4), so each copy here
# is signed by the Mac's key as it changes. Helpers are prefixed `spo_`,
# since every backend spec shares one binary.

# The Mac, with its own agent and root key, which signs the copy.
private class SpoMachine
  class_property current : SpoMachine? = nil

  getter agent : IdentitySpecAgent
  getter root : Burl::Identity::Root
  getter store : Burl::Identity::Store

  def initialize(@host : String)
    @agent = IdentitySpecAgent.new
    key = @agent.keygen("ed25519", "burl_ed25519")
    @agent.add(key)
    @root = @agent.root(key, @host)
    @store = @agent.store
    root = @root
    @store.update! { |config| config.global = root }
  end

  # Signs `copy`'s live root as this machine.
  def sign(copy : Burl::Database) : Nil
    saved_identity = Burl::Attribution.identity
    saved_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
    Burl::Attribution.identity = @store
    ENV[Burl::Attribution::HOST_ENV_VAR] = @host
    begin
      Burl::Identity::RootSign.sign_live!(copy)
    ensure
      Burl::Attribution.identity = saved_identity
      saved_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = saved_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
    end
  end

  def close : Nil
    @agent.close
  end
end

private def spo_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } || raise "no note titled #{title.inspect}"
end

private def spo_lines(db : Burl::Database, title : String) : Array(String)
  Burl::Blocks.new(db.db).of(spo_note(db, title).id).map(&.text)
end

private def spo_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(spo_note(db, title).id)[index].stable_id, text)
end

private def spo_move_line(db : Burl::Database, title : String, from : Int32, to : Int32) : Nil
  blocks = Burl::Blocks.new(db.db)
  rows = blocks.of(spo_note(db, title).id)
  moving = rows[from]
  rest = rows.reject { |row| row.stable_id == moving.stable_id }
  blocks.reorder(moving.stable_id, after: to.zero? ? nil : rest[to - 1].ordinal, before: rest[to]?.try(&.ordinal))
end

# Home with Alpha ("one", "two", "three"), Beta, and two folders, Left and
# Right; one published copy, which the Mac signs whenever it changes.
private def spo_fork(&)
  mac = SpoMachine.new("pauls-mbp")
  SpoMachine.current = mac
  begin
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        notes.create(nil, "Beta", body: "see [[Alpha]]")
        notes.create(nil, "Left")
        notes.create(nil, "Right")
        home.save
        home.publish_copy_to(copy_path)
        yield home, copy_path
      end
    end
  ensure
    SpoMachine.current = nil
    mac.close
  end
end

# Opens the copy, yields it, and has the Mac sign what it now holds.
private def spo_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
    copy.save
    SpoMachine.current.not_nil!.sign(copy)
  ensure
    copy.save
    copy.close
  end
end

# The sender the copy arrives as: the Mac's key.
private def spo_token(copy_path : String) : String
  SpoMachine.current.not_nil!.root.fingerprint
end

# Home trusts the copy's sender and gives it `policy`, before it arrives.
private def spo_policy(home : Burl::Database, copy_path : String, policy : String, primary : Bool = false) : String
  token = spo_token(copy_path)
  home.db.using_connection do |conn|
    Burl::Senders.record!(conn, token)
    Burl::Senders.trust!(conn, token)
    Burl::Senders.set_policy!(conn, token, policy)
    Burl::Senders.mark_primary!(conn, token) if primary
  end
  home.save
  token
end

# What the policy decided on the arrival's rows: each row's resolution
# and decided_by.
private def spo_decided(home : Burl::Database) : Array({String, String?})
  home.db.query_all("SELECT resolution, decided_by FROM merge_conflicts WHERE resolved_at IS NOT NULL AND resolution <> 'superseded' ORDER BY id",
    as: {String, String?})
end

# The three contested shapes, each set up on both sides. Each yields
# what home reads afterwards, so an example can say which side won.
private def spo_line(home, copy_path) : -> String
  spo_copy(copy_path) { |copy| spo_set(copy, "Alpha", 0, "one, the copy's") }
  spo_set(home, "Alpha", 0, "one, mine")
  home.save
  -> { spo_lines(home, "Alpha")[0] }
end

private def spo_order(home, copy_path) : -> String
  spo_copy(copy_path) { |copy| spo_move_line(copy, "Alpha", 2, 0) } # three one two
  spo_move_line(home, "Alpha", 1, 0)                                # two one three
  home.save
  -> { spo_lines(home, "Alpha").join(" ") }
end

private def spo_place(home, copy_path) : -> String
  spo_copy(copy_path) do |copy|
    notes = Burl::Notes.new(copy.db)
    notes.move(spo_note(copy, "Alpha").id, spo_note(copy, "Left").id, "m")
  end
  notes = Burl::Notes.new(home.db)
  notes.move(spo_note(home, "Alpha").id, spo_note(home, "Right").id, "m")
  home.save
  -> do
    parent = spo_note(home, "Alpha").parent_id
    Burl::Notes.new(home.db).all.find! { |n| n.id == parent }.title
  end
end

SPO_SHAPES = {
  "a field or overlapping line"   => {->spo_line(Burl::Database, String), "one, the copy's", "one, mine"},
  "lines reordered on both sides" => {->spo_order(Burl::Database, String), "three one two", "two one three"},
  "a note moved on both sides"    => {->spo_place(Burl::Database, String), "Left", "Right"},
}

describe "MR-TRUST: a trusted sender's policy decides contested items on arrival (plan 280, note 1067)" do
  SPO_SHAPES.each do |shape, (setup, theirs, mine)|
    it "sender wins takes the copy's side on #{shape}, decided by sender_wins" do
      spo_fork do |home, copy_path|
        spo_policy(home, copy_path, "sender_wins")
        read = setup.call(home, copy_path)
        home.import_from!(copy_path).conflict_count.should eq(0)
        read.call.should eq(theirs)
        spo_decided(home).should eq([{"theirs", "sender_wins"}])
        Burl::Proposals.open(home).should be_empty
      end
    end

    it "home wins keeps home's side on #{shape}, recorded as declined by home_wins" do
      spo_fork do |home, copy_path|
        spo_policy(home, copy_path, "home_wins")
        read = setup.call(home, copy_path)
        home.import_from!(copy_path).conflict_count.should eq(0)
        read.call.should eq(mine)
        spo_decided(home).should eq([{"mine", "home_wins"}])
      end
    end

    it "primary machine takes the copy's side on #{shape} when the sender is the primary" do
      spo_fork do |home, copy_path|
        spo_policy(home, copy_path, "primary", primary: true)
        read = setup.call(home, copy_path)
        home.import_from!(copy_path).conflict_count.should eq(0)
        read.call.should eq(theirs)
        spo_decided(home).should eq([{"theirs", "primary"}])
      end
    end
  end

  it "primary machine leaves every item waiting when the sender is not the primary" do
    spo_fork do |home, copy_path|
      spo_policy(home, copy_path, "primary")
      home.db.exec "INSERT INTO senders (token, trusted, is_primary) VALUES ('desk', 1, 1)"
      read = spo_line(home, copy_path)
      home.import_from!(copy_path).conflict_count.should eq(1)
      read.call.should eq("one, mine")
      spo_decided(home).should be_empty
    end
  end

  it "decides nothing for a sender home has not trusted, and nothing for a guarded one" do
    spo_fork do |home, copy_path|
      read = spo_line(home, copy_path)
      home.import_from!(copy_path).conflict_count.should eq(1)
      read.call.should eq("one, mine")
      spo_decided(home).should be_empty
    end
    spo_fork do |home, copy_path|
      token = spo_token(copy_path)
      home.db.using_connection { |conn| Burl::Senders.record!(conn, token); Burl::Senders.trust!(conn, token) }
      spo_line(home, copy_path)
      home.import_from!(copy_path).conflict_count.should eq(1)
    end
  end

  it "decides an edit to an archived note (archived_edit): Theirs writes it, and the note stays archived" do
    spo_fork do |home, copy_path|
      spo_policy(home, copy_path, "sender_wins")
      spo_copy(copy_path) { |copy| spo_set(copy, "Alpha", 1, "two, on the road") }
      Burl::Archive.archive!(Burl::Notes.new(home.db), spo_note(home, "Alpha").id)
      home.save
      home.import_from!(copy_path).conflict_count.should eq(0)
      spo_lines(home, "Alpha")[1].should eq("two, on the road")
      spo_note(home, "Alpha").archived?.should be_true
      home.db.query_all("SELECT kind || ',' || decided_by FROM merge_conflicts", as: String).should eq(["archived_edit,sender_wins"])
    end
  end

  it "decides a file both sides changed (attachment) by the policy" do
    {"sender_wins" => false, "home_wins" => true}.each do |policy, keeps_home|
      spo_fork do |home, copy_path|
        files = Burl::Attachments.new(home.db)
        files.add(spo_note(home, "Alpha").id, "x.bin", "base".to_slice)
        home.save
        FileUtils.rm_rf(copy_path)
        home.publish_copy_to(copy_path)
        spo_policy(home, copy_path, policy)
        spo_copy(copy_path) do |copy|
          theirs = Burl::Attachments.new(copy.db)
          theirs.replace(theirs.list(spo_note(copy, "Alpha").id).find! { |a| a.filename == "x.bin" }, "the copy's".to_slice)
        end
        files.replace(files.list(spo_note(home, "Alpha").id).find! { |a| a.filename == "x.bin" }, "home's".to_slice)
        home.save
        home.import_from!(copy_path).conflict_count.should eq(0)
        now = files.open_bytes(files.list(spo_note(home, "Alpha").id).find! { |a| a.filename == "x.bin" })
        String.new(now).should eq(keeps_home ? "home's" : "the copy's")
        home.db.query_all("SELECT kind || ',' || decided_by FROM merge_conflicts", as: String).should eq(["attachment,#{policy}"])
      end
    end
  end

  # Paul, REVIEW 2367 (the settings frame's legend): "Save applies from the
  # next arrival on. Items already waiting stay waiting: a policy never
  # answers them after the fact."
  it "leaves an item that waited before the policy was saved waiting, when the copy arrives again unchanged there" do
    spo_fork do |home, copy_path|
      spo_line(home, copy_path)
      home.import_from!(copy_path).conflict_count.should eq(1)
      spo_policy(home, copy_path, "sender_wins")
      spo_copy(copy_path) { |copy| spo_set(copy, "Alpha", 2, "three, a clean change") }
      home.import_from!(copy_path).conflict_count.should eq(1)
      spo_lines(home, "Alpha").should eq(["one, mine", "two", "three, a clean change"])
      spo_decided(home).should be_empty
      Burl::Proposals.open(home).size.should eq(1)
    end
  end

  it "decides an item that waited before the policy was saved once the copy changes it again" do
    spo_fork do |home, copy_path|
      spo_line(home, copy_path)
      home.import_from!(copy_path).conflict_count.should eq(1)
      spo_policy(home, copy_path, "sender_wins")
      spo_copy(copy_path) { |copy| spo_set(copy, "Alpha", 0, "one, the copy's again") }
      home.import_from!(copy_path).conflict_count.should eq(0)
      spo_lines(home, "Alpha")[0].should eq("one, the copy's again")
      spo_decided(home).should eq([{"theirs", "sender_wins"}])
    end
  end

  it "lets a policy's answer be undone like any other, and the item waits again" do
    spo_fork do |home, copy_path|
      spo_policy(home, copy_path, "sender_wins")
      spo_line(home, copy_path)
      home.import_from!(copy_path)
      spo_lines(home, "Alpha")[0].should eq("one, the copy's")
      id = home.db.query_one("SELECT id FROM merge_conflicts", as: Int64)
      Burl::Proposals.undo!(home, id)
      spo_lines(home, "Alpha")[0].should eq("one, mine")
      Burl::Conflicts.pending(home).map(&.id).should eq([id])
    end
  end

  {"sender_wins", "home_wins", "primary"}.each do |policy|
    it "leaves deletion against an edit to the drain under #{policy}: the edit wins, and nothing waits" do
      spo_fork do |home, copy_path|
        spo_policy(home, copy_path, policy, primary: policy == "primary")
        spo_copy(copy_path) { |copy| spo_set(copy, "Alpha", 1, "two, edited there") }
        notes = Burl::Notes.new(home.db)
        notes.delete(spo_note(home, "Alpha").id)
        home.save
        home.import_from!(copy_path).conflict_count.should eq(0)
        spo_lines(home, "Alpha")[1].should eq("two, edited there")
        home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
      end
    end
  end

  it "rebinds home's links to a note the copy renamed, under every policy, and nothing waits" do
    {"sender_wins", "home_wins", "primary"}.each do |policy|
      spo_fork do |home, copy_path|
        spo_policy(home, copy_path, policy, primary: policy == "primary")
        spo_copy(copy_path) { |copy| Burl::Notes.new(copy.db).rename(spo_note(copy, "Alpha").id, "Alpha renamed") }
        home.import_from!(copy_path).conflict_count.should eq(0)
        # Rebound to the renamed note by its id, which reads as its new title.
        spo_lines(home, "Beta").should eq(["see [[Alpha::#{spo_note(home, "Alpha renamed").stable_id}]]"])
      end
    end
  end
end

describe "MR-TRUST: burl-backend senders trust, policy and primary (plan 280, note 1067)" do
  it "refuses a deciding policy or the primary mark before trust, with \"Trust this sender first.\"" do
    spo_fork do |home, copy_path|
      token = spo_token(copy_path)
      home.db.using_connection { |conn| Burl::Senders.record!(conn, token) }
      path = home.path
      home.save
      home.close
      short = token[0, 8]
      {["policy", short, "sender-wins"], ["primary", short]}.each do |args|
        err = IO::Memory.new
        Burl::CLI.run(["senders", path] + args, IO::Memory.new, err).should eq(Burl::CLI::REFUSED)
        err.to_s.should eq("Trust this sender first.\n")
      end
      said = IO::Memory.new
      Burl::CLI.run(["senders", path, "policy", short, "guarded"], said, IO::Memory.new).should eq(Burl::CLI::OK)
      said.to_s.should eq("sender #{token[0, 15]}'s policy is guarded\n")
    end
  end

  it "trusts, sets a policy, marks one primary, and untrusting puts the sender back to guarded" do
    spo_fork do |home, copy_path|
      token = spo_token(copy_path)
      home.db.using_connection { |conn| Burl::Senders.record!(conn, token) }
      home.db.exec "INSERT INTO senders (token, trusted, is_primary) VALUES ('desk', 1, 1)"
      path = home.path
      home.save
      home.close
      short = token[0, 8]
      [{["trust", short], "sender #{token[0, 15]} is trusted"},
       {["policy", short, "sender-wins"], "sender #{token[0, 15]}'s policy is sender-wins"},
       {["primary", short], "sender #{token[0, 15]} is the primary machine"}].each do |(args, line)|
        said = IO::Memory.new
        Burl::CLI.run(["senders", path] + args, said, IO::Memory.new).should eq(Burl::CLI::OK)
        said.to_s.should eq(line + "\n")
      end
      db = Burl::Database.open(path)
      begin
        Burl::Senders.all(db.db).sort_by(&.token).map { |s| {s.token, s.trusted, s.policy, s.primary} }
          .should eq([{"desk", true, "guarded", false}, {token, true, "sender_wins", true}].sort_by(&.[0]))
      ensure
        db.close
      end
      said = IO::Memory.new
      Burl::CLI.run(["senders", path, "untrust", short], said, IO::Memory.new).should eq(Burl::CLI::OK)
      said.to_s.should eq("sender #{token[0, 15]} is not trusted; its policy is guarded\n")
      db = Burl::Database.open(path)
      begin
        s = Burl::Senders.find(db.db, short)
        {s.trusted, s.policy, s.primary}.should eq({false, "guarded", false})
      ensure
        db.close
      end
    end
  end
end

describe "MR-TRUST: a copy taken by rebuilding its record arrives with no sender (plan 2542, REBUILDWAY)" do
  it "leaves a sender-wins sender's contested line waiting, decides nothing by policy, and names no writer for a line changed by hand" do
    spo_fork do |home, copy_path|
      token = spo_policy(home, copy_path, "sender_wins")
      read = spo_line(home, copy_path)
      # The copy's second line is changed behind burl, after the Mac signed it.
      DB.open("sqlite3://#{URI.encode_path(copy_path)}?initial_pool_size=1&max_pool_size=1") do |raw|
        raw.exec "UPDATE blocks SET text = 'two, by hand' WHERE text = 'two'"
      end
      expect_raises(Burl::Import::RecordMismatch) { home.import_from!(copy_path) }
      result = home.import_from!(copy_path, rebuild_record: true)
      result.conflict_count.should eq(1)
      read.call.should eq("one, mine")
      spo_decided(home).should be_empty
      spo_lines(home, "Alpha")[1].should eq("two, by hand")
      Burl::Senders.token_for(home.db, result.import_id.not_nil!).should be_nil
      # The Mac's row is the one `spo_policy` made; the arrival added none.
      home.db.query_all("SELECT token FROM senders", as: String).should eq([token])
      line = Burl::Blocks.new(home.db).of(spo_note(home, "Alpha").id)[1].stable_id
      Burl::Attribution.line_author(home.db, line, "two, by hand", nil).should be_nil
    end
  end
end
