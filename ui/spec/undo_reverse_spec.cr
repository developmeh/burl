require "./spec_helper"
require "./sync_app_spec"

# Undo them takes a whole arrival back, here and on the computers that send
# to or fetch from this one, keeps what was written since, and says so before
# (Paul, 2026-12-25; note 3071). U is the computer that undoes, O the one
# the changes came from. The case names A1 to P2 are those of note 3063.
# Helpers are prefixed `urv_`: every ui spec shares one binary.

class Burl::UI::App
  def urv_merge!(path : String) : Nil
    merge_copy!(QueuedImport.new(path, "Studio Mac", false, "Merge"))
  end

  def urv_fetch!(url : String, path : String) : Nil
    code = pair_signed_credential(url).not_nil!
    identity, _ = Burl::Serve::Client.authenticate(url, code, roots: pair_line_roots(url, code))
    Burl::Serve::Client.fetch(url, code, path, identity: identity)
  end
end

# The one call these examples make to take an arrival back. Until the reverse
# merge is built it does what Undo them did before it was turned off: this
# computer goes back to the tree from before the newest arrival.
private def urv_undo(db : Burl::Database) : Nil
  sleep 20.milliseconds
  urv_as(db) do
    newest = Burl::Proposals.list(db).reject { |e| e.state == "superseded" }.max_by(&.arrived_at)
    pre = Burl::Drains.pre_import_of(db.db, newest.import_id).not_nil!
    name = "undo-arrival:#{newest.import_id}"
    db.merkle.pin!(name, pre)
    begin
      Burl::Checkout.revert!(db, name)
    ensure
      db.merkle.unpin!(name)
    end
  end
end

# The two computers of a pair are one process here, which would give them one
# device id: each writes and syncs under its own.
private def urv_as(db : Burl::Database, &)
  was = ENV[Burl::DeviceId::ENV_VAR]?
  side = db.path.ends_with?("copy.burl") ? "b" : db.path.ends_with?("third.burl") ? "c" : "a"
  ENV[Burl::DeviceId::ENV_VAR] = side * 32
  begin
    yield
  ensure
    was ? (ENV[Burl::DeviceId::ENV_VAR] = was) : ENV.delete(Burl::DeviceId::ENV_VAR)
  end
end

private def urv_notes(db : Burl::Database) : Array(Burl::Note)
  Burl::Notes.new(db.db).all.reject(&.deleted?)
end

# The lines of Plan, and the titles of the other notes, in order of the alphabet.
private def urv_held(db : Burl::Database) : Array(String)
  notes = urv_notes(db)
  plan = notes.find! { |n| n.title == "Plan" }
  titles = notes.map(&.title).select(&.ends_with?("-note"))
  (plan.body.split('\n').reject(&.empty?) + titles).sort
end

private def urv_both(pair : SynPair, added = [] of String, line = __LINE__) : Nil
  expected = (["first", "shared", "last"] + added).sort
  {"home", urv_held(pair.home)}.should eq({"home", expected}), line: line
  {"b", urv_held(pair.db)}.should eq({"b", expected}), line: line
end

private def urv_change(db : Burl::Database, &) : Nil
  urv_as(db) do
    sleep 20.milliseconds
    yield Burl::Notes.new(db.db)
    db.save
  end
end

private def urv_add(db : Burl::Database, line : String) : Nil
  urv_change(db, &.append_body(syn_id(db), line))
end

private def urv_delete_line(db : Burl::Database, line : String) : Nil
  urv_change(db) do |notes|
    kept = notes.blocks.of(syn_id(db)).reject { |b| b.text == line }
    notes.set_body_lines(syn_id(db), kept.map { |b| {b.stable_id.as(String?), b.text} })
  end
end

private def urv_type(db : Burl::Database, text : String) : Nil
  sleep 20.milliseconds
  urv_as(db) { syn_type(db, 1, text) }
end

private def urv_note(db : Burl::Database, title : String) : Burl::Note
  urv_notes(db).find! { |n| n.title == title }
end

# A line and a note under Plan, as one side's writing.
private def urv_write(db : Burl::Database, side : String) : Nil
  urv_add(db, "#{side}-line")
  urv_change(db, &.create(syn_id(db), "#{side}-note", body: "text"))
end

private def urv_sync(pair : SynPair) : Nil
  sleep 20.milliseconds
  urv_as(pair.db) { pair.app.syn_sync!.should start_with("Synced with Studio Mac at ") }
end

# `from`'s whole notebook as a file, merged into `into`.
private def urv_by_file(pair : SynPair, from : Burl::Database, into : Burl::Database) : Nil
  path = File.join(pair.dir, "by-file-#{Time.utc.to_unix_ms}.burl")
  sleep 20.milliseconds
  from.publish_snapshot_to(path)
  sleep 20.milliseconds
  urv_as(into) do
    if into.path == pair.db.path
      pair.app.urv_merge!(path)
    else
      into.import_from!(path)
      into.save
    end
  end
end

# The second computer pulls from home and merges.
private def urv_pull(pair : SynPair) : Nil
  path = File.join(pair.dir, "pulled-#{Time.utc.to_unix_ms}.burl")
  sleep 20.milliseconds
  urv_as(pair.db) do
    pair.app.urv_fetch!(pair.host.base_url, path)
    pair.app.urv_merge!(path)
  end
end

# Linked, in step, and home has since written.
private def urv_arrival_due(&)
  syn_pair do |pair|
    pair.paired!
    urv_sync(pair)
    urv_write(pair.home, "H")
    yield pair
  end
end

# Cases F1, F2, F5, P1, P2: what a file or a Pull brought, taken back, leaves
# the other computer at the next Sync.
private def urv_travels(road : Symbol, b_wrote : Bool = false, synced_before : Bool = true) : Nil
  syn_pair do |pair|
    pair.paired!
    urv_sync(pair) if synced_before
    urv_write(pair.home, "H")
    urv_write(pair.db, "B") if b_wrote
    road == :file ? urv_by_file(pair, pair.home, pair.db) : urv_pull(pair)
    urv_undo(pair.db)
    2.times { urv_sync(pair) }
    b_wrote ? urv_both(pair, ["B-line", "B-note"]) : urv_both(pair)
  end
end

# A note made under an undone note, on either side, keeps both.
private def urv_under(on_o : Bool) : Nil
  urv_arrival_due do |pair|
    urv_sync(pair)
    at = on_o ? pair.home : pair.db
    urv_change(at) { |notes| notes.create(urv_note(at, "H-note").id, "Under-note", body: "text") }
    urv_undo(pair.db)
    2.times { urv_sync(pair) }
    urv_both(pair, ["H-note", "Under-note"])
  end
end

# Whether `db` judged its newest arrival by its record of the copy it came
# from, or had to find the base in the two files.
private def urv_road(db : Burl::Database) : Symbol
  copy = db.db.query_one("SELECT copy_id FROM imports ORDER BY rowid DESC LIMIT 1", as: String?)
  copy ? :record : :discovery
end

# What the base is chosen for: nothing U wrote before the arrival may read as
# deleted by U on O, which never took the merged tree.
describe "Undo them takes the changes back: nothing goes that nobody undid" do
  it "O holds only its own tree: what U wrote before the arrival stays on O and on U, by a Sync" do
    urv_arrival_due do |pair|
      urv_write(pair.db, "B")
      urv_pull(pair)
      urv_undo(pair.db)
      2.times { urv_sync(pair) }
      [pair.home, pair.db].each do |db|
        urv_held(db).should contain("B-line")
        urv_held(db).should contain("B-note")
      end
    end
  end

  it "the same, O merging U's file" do
    urv_arrival_due do |pair|
      urv_write(pair.db, "B")
      urv_by_file(pair, pair.home, pair.db)
      urv_undo(pair.db)
      urv_by_file(pair, pair.db, pair.home)
      urv_road(pair.home).should eq(:discovery)
      urv_held(pair.home).should contain("B-line")
      urv_held(pair.home).should contain("B-note")
    end
  end

  it "where O judges U's file by its record of the copy, what O wrote stays on O" do
    syn_pair do |pair|
      path = File.join(pair.dir, "third.burl")
      pair.home.publish_copy_to(path)
      third = Burl::Database.open(path)
      begin
        urv_write(pair.home, "H")
        urv_by_file(pair, pair.home, third)
        urv_undo(third)
        urv_add(third, "since-line")
        urv_by_file(pair, third, pair.home)
        urv_road(pair.home).should eq(:record)
        urv_held(pair.home).should contain("H-line")
        urv_held(pair.home).should contain("since-line")
      ensure
        third.close
      end
    end
  end
end

# With nothing written since, this computer is back at exactly the tree it
# held before, which the other one may remember. The undo has to reach it all
# the same.
describe "Undo them takes the changes back: with nothing written since the arrival" do
  pending "A1: U presses Sync (until slice 3)" do
    urv_arrival_due do |pair|
      urv_sync(pair)
      urv_undo(pair.db)
      urv_sync(pair)
      urv_both(pair)
    end
  end

  pending "O presses Sync (until slice 3)" do
    syn_pair do |pair|
      pair.paired!
      urv_sync(pair)
      urv_write(pair.db, "H")
      urv_by_file(pair, pair.db, pair.home)
      urv_undo(pair.home)
      urv_sync(pair)
      urv_both(pair)
    end
  end

  it "O presses Pull" do
    syn_pair do |pair|
      pair.paired!
      urv_sync(pair)
      urv_write(pair.db, "H")
      urv_by_file(pair, pair.db, pair.home)
      urv_undo(pair.home)
      urv_pull(pair)
      urv_both(pair)
    end
  end

  it "F4: O merges U's file" do
    urv_arrival_due do |pair|
      urv_by_file(pair, pair.home, pair.db)
      urv_undo(pair.db)
      urv_by_file(pair, pair.db, pair.home)
      urv_both(pair)
    end
  end
end

describe "Undo them takes the changes back: each road carries it (note 3063)" do
  pending("F1: a file merge, having synced before (until slice 3)") { urv_travels(:file) }
  pending("F2: the same, U having written before the arrival (until slice 3)") { urv_travels(:file, b_wrote: true) }
  pending("F5: a file merge where the two had never synced (until slice 3)") { urv_travels(:file, synced_before: false) }
  pending("P1: a Pull (until slice 3)") { urv_travels(:pull) }
  pending("P2: the same, U having written before the arrival (until slice 3)") { urv_travels(:pull, b_wrote: true) }
end

describe "Undo them takes the changes back: what was done since stays" do
  pending "keeps a line U wrote after the arrival, on U and on O (until slice 3)" do
    urv_arrival_due do |pair|
      urv_sync(pair)
      urv_add(pair.db, "since-line")
      urv_undo(pair.db)
      2.times { urv_sync(pair) }
      urv_both(pair, ["since-line"])
    end
  end

  pending "keeps deleted a line the arrival changed and U then deleted (until slice 3)" do
    syn_pair do |pair|
      pair.paired!
      urv_sync(pair)
      urv_type(pair.home, "shared, as O wrote it")
      urv_sync(pair)
      urv_delete_line(pair.db, "shared, as O wrote it")
      urv_undo(pair.db)
      2.times { urv_sync(pair) }
      expected = ["first", "last"]
      {urv_held(pair.home), urv_held(pair.db)}.should eq({expected, expected})
    end
  end

  pending "keeps deleted a note the arrival changed and U then deleted (until slice 3)" do
    syn_pair do |pair|
      pair.paired!
      urv_change(pair.home, &.create(nil, "Old-note", body: "as it was"))
      urv_sync(pair)
      urv_change(pair.home) { |notes| notes.set_body(urv_note(pair.home, "Old-note").id, "as O wrote it") }
      urv_sync(pair)
      urv_change(pair.db) { |notes| notes.delete(urv_note(pair.db, "Old-note").id) }
      urv_undo(pair.db)
      2.times { urv_sync(pair) }
      urv_both(pair)
    end
  end

  pending "brings back at the top a note the arrival deleted, whose folder U has since deleted (until slice 3)" do
    syn_pair do |pair|
      pair.paired!
      urv_change(pair.home) do |notes|
        folder = notes.create(nil, "Dir-note", body: "folder")
        notes.create(folder.id, "Gone-note", body: "text")
      end
      urv_sync(pair)
      urv_change(pair.home) { |notes| notes.delete(urv_note(pair.home, "Gone-note").id) }
      urv_sync(pair)
      urv_change(pair.db) { |notes| notes.delete(urv_note(pair.db, "Dir-note").id) }
      urv_undo(pair.db)
      2.times { urv_sync(pair) }
      urv_both(pair, ["Gone-note"])
      urv_note(pair.db, "Gone-note").parent_id.should be_nil
      urv_note(pair.home, "Gone-note").parent_id.should be_nil
    end
  end

  it("keeps a note made under an undone note on O, and the note it is under") { urv_under(on_o: true) }
  pending("keeps a note made under an undone note on U, and the note it is under (until slice 3)") { urv_under(on_o: false) }
end

# Both sides changed the line, so O is asked before U's older words replace
# O's: whether the two edits waited at U or were composed with no question.
describe "Undo them takes the changes back: a line both changed" do
  it "is asked on O where the two edits conflicted" do
    syn_pair do |pair|
      pair.paired!
      urv_sync(pair)
      urv_type(pair.home, "shared, as O wrote it")
      theirs = pair.home.merkle.root_hash
      urv_type(pair.db, "shared, as U wrote it")
      # A line waits at U, so this sync brings O's words and sends nothing.
      sleep 20.milliseconds
      urv_as(pair.db) { pair.app.syn_sync!.should contain("1 waits for you") }
      urv_undo(pair.db)
      2.times { urv_sync(pair) }
      # Green on the stand-in only because O judges by the tree from before
      # both edits, an ordinary conflict. With O's own tree as the base this
      # turns red until the asked rule (slice 6); if it does not, find out why.
      base = pair.home.db.query_one("SELECT fork_root FROM imports ORDER BY rowid DESC LIMIT 1", as: Bytes)
      Burl::Merkle.hex(base).should_not eq(theirs)
      urv_held(pair.home).should contain("shared, as O wrote it")
      Burl::Conflicts.pending(pair.home).size.should eq(1)
    end
  end

  pending "is asked on O where the two edits were composed with no question (until slice 6)" do
    syn_pair do |pair|
      pair.paired!
      urv_type(pair.home, "alpha bravo charlie delta echo")
      urv_sync(pair)
      urv_type(pair.home, "ALPHA bravo charlie delta echo")
      urv_type(pair.db, "alpha bravo charlie delta ECHO")
      urv_sync(pair)
      Burl::Conflicts.pending(pair.db).should be_empty
      urv_held(pair.home).should contain("ALPHA bravo charlie delta ECHO")
      urv_undo(pair.db)
      2.times { urv_sync(pair) }
      urv_held(pair.home).should contain("ALPHA bravo charlie delta ECHO")
      Burl::Conflicts.pending(pair.home).size.should eq(1)
    end
  end
end

# Each of these needs something no slice has built yet.
describe "Undo them takes the changes back: still to be written" do
  pending "a phone that holds them loses them at its next sync and keeps what it wrote (slice 5)"
  pending "both computers undo what the other sent, and each can bring its own back (slice 5)"
  pending "a title, a line still waiting, and a phone's line are asked like any line both changed (slice 6)"
  pending "a line composed, O having since typed at its end, is asked (slice 6)"
  pending "a line O took and U edits again asks nothing (slice 6)"
  pending "a line O kept its own, U editing another line, asks nothing (slice 6)"
  pending "brought back after O took the undo, U's next sync keeps it (slice 7)"
  pending "U brings the whole arrival back where it was undone, a later arrival or not (slice 7)"
  pending "merging the same file again offers to bring it back (slice 7)"
  pending "an upload and a phone's send are refused, a sync's and a file's are not (slice 3)"
  pending "an older file whose bytes are gone is refused by name (slice 4)"
  pending "no undo writes an acceptance, a key row or a trust row (slice 3)"
end
