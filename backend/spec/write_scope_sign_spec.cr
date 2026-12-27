require "./spec_helper"
# `IdentitySpecAgent`, a real OpenSSH agent.
require "./identity_spec"

# A write window hashes what it changed once, at its end (`write_scope_spec`).
# These are the windows a key that will not sign takes back: every row of
# every table is what it was. Helpers are prefixed `wsg_`, since every backend
# spec shares one binary.

private WSG_WRITER = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")

private class WsgMachine
  getter agent : IdentitySpecAgent
  getter root : Burl::Identity::Root
  getter store : Burl::Identity::Store

  def initialize
    @agent = IdentitySpecAgent.new
    key = @agent.keygen("ed25519", "burl_ed25519")
    @agent.add(key)
    @root = @agent.root(key, "lenovo")
    @store = @agent.store
    root = @root
    @store.update! { |config| config.global = root }
  end

  # For the block, no agent holds the key and its file is not there.
  def unsigning(&)
    File.rename(root.key_path, "#{root.key_path}.away")
    Burl::Attribution.identity = agent.store("/nonexistent/agent.sock")
    begin
      yield
    ensure
      File.rename("#{root.key_path}.away", root.key_path)
      Burl::Attribution.identity = store
    end
  end

  def close : Nil
    agent.close
  end
end

private def wsg_rows(db : Burl::Database) : Hash(String, Array(String))
  tables = db.db.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY name", as: String)
  tables.to_h do |table|
    rows = [] of String
    db.db.query("SELECT * FROM \"#{table}\"") do |result|
      result.each { rows << Array.new(result.column_count) { result.read.inspect }.join('|') }
    end
    {table, rows.sort!}
  end
end

# Yields a signing machine and a notebook holding the notes One and Two.
private def wsg_notebook(&)
  machine = WsgMachine.new
  saved = Burl::Attribution.identity
  Burl::Attribution.identity = machine.store
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db, writer: WSG_WRITER)
      one = notes.create(nil, "One", body: "one")
      two = notes.create(nil, "Two", body: "two")
      yield machine, db, notes, one, two
    end
  ensure
    Burl::Attribution.identity = saved
    machine.close
  end
end

# `write` is refused; nothing of it is left, and a signed write still works.
private def wsg_refused(db : Burl::Database, notes : Burl::Notes, note : Burl::Note, &write : ->) : Nil
  before = wsg_rows(db)
  expect_raises(Burl::Identity::SignRefused) { write.call }
  wsg_rows(db).each { |table, rows| {table, rows}.should eq({table, before[table]}) }
  notes.merkle.consistent?.should be_true

  signed = db.db.scalar("SELECT count(*) FROM attribution_writes WHERE signature IS NOT NULL").as(Int64)
  notes.set_body(note.id, "signed again")
  db.db.scalar("SELECT count(*) FROM attribution_writes WHERE signature IS NOT NULL").as(Int64).should eq(signed + 1)
  notes.merkle.consistent?.should be_true
end

describe "a write window a key will not sign" do
  it "leaves nothing of one write" do
    wsg_notebook do |machine, db, notes, one, _|
      wsg_refused(db, notes, one) do
        machine.unsigning { notes.set_body(one.id, "refused") }
      end
    end
  end

  it "takes back the signed write before the refused one" do
    wsg_notebook do |machine, db, notes, one, two|
      wsg_refused(db, notes, one) do
        notes.atomically do
          notes.set_body(one.id, "signed, then taken back")
          machine.unsigning { notes.set_body(two.id, "refused") }
        end
      end
    end
  end

  it "takes back a note made before the refused write" do
    wsg_notebook do |machine, db, notes, one, _|
      wsg_refused(db, notes, one) do
        notes.atomically do
          notes.create(one.id, "Added", body: "added")
          machine.unsigning { notes.set_body(one.id, "refused") }
        end
      end
    end
  end
end
