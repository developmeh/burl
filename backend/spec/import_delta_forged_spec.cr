require "./spec_helper"

# A drain from a source whose deltas break a writer's rule (ADR-0063): a
# forged or damaged upload, as serve can receive from a phone. Each is
# refused as damage before any merge, quickly, and home is left as it was.
# Helpers are prefixed `idg_`, since every backend spec shares one binary.

# Home with Alpha; a copy that edited Alpha `edits` times, each version a
# delta of the one before. Yields home, the copy's path and the copy's
# Alpha versions, oldest first.
private def idg_with_copy(edits = 1, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      body = (1..10).map { |i| "line #{i}" }.join("\n")
      Burl::Notes.new(home.db).create(nil, "Alpha", body: body)
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        notes = Burl::Notes.new(copy.db)
        alpha = notes.all.find! { |n| n.title == "Alpha" }
        edits.times do |i|
          body += "\nin the copy #{i}"
          notes.set_body(alpha.id, body)
        end
      ensure
        copy.save
        copy.close
      end
      versions = DB.open("sqlite3:#{copy_path}") do |raw|
        stable = raw.scalar("SELECT stable_id FROM notes WHERE title = 'Alpha'").as(String)
        raw.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
          stable, as: Bytes)
      end
      yield home, copy_path, versions
    end
  end
end

private def idg_tamper(path : String, &)
  DB.open("sqlite3:#{path}") { |raw| yield raw }
end

private def idg_refused(home : Burl::Database, copy_path : String) : Nil
  rows = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
  imports = home.db.scalar("SELECT count(*) FROM imports").as(Int64)
  elapsed = Time.measure do
    refusal = expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }
    refusal.message.not_nil!.should contain("damaged")
  end
  elapsed.should be < 5.seconds
  home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(rows)
  home.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(imports)
end

describe "A drain from a source with forged deltas (ADR-0063)" do
  # The control: untouched, the same copy drains, so each refusal below
  # is the forgery's.
  it "drains the copy when nothing is forged" do
    idg_with_copy do |home, copy_path, versions|
      idg_tamper(copy_path) do |raw|
        raw.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", versions.last).as(Int64).should eq(1)
      end
      home.import_from!(copy_path)
      home.db.scalar("SELECT body FROM notes WHERE title = 'Alpha'").as(String).should contain("in the copy 0")
    end
  end

  it "refuses a base cycle" do
    idg_with_copy do |home, copy_path, versions|
      idg_tamper(copy_path) { |raw| raw.exec "UPDATE object_edges SET child_hash = parent_hash WHERE parent_hash = ? AND seq = -1", versions.last }
      idg_refused(home, copy_path)
    end
  end

  it "refuses a chain 129 lists deep" do
    idg_with_copy(128) do |home, copy_path, versions|
      newest, before = versions[-1], versions[-2]
      idg_tamper(copy_path) do |raw|
        # The fixture fired: the writer kept the 128th version full.
        raw.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", newest).as(Int64).should eq(0)
        Burl::EdgeLists.depth(raw, before).should eq(127)
        raw.using_connection do |conn|
          list = Burl::EdgeLists.resolve(conn, newest)
          conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", newest
          Burl::EdgeLists.store_delta!(conn, newest, list, before, Burl::EdgeLists.resolve(conn, before)).should be_true
        end
      end
      idg_refused(home, copy_path)
    end
  end

  it "refuses a delta whose base is a block" do
    idg_with_copy do |home, copy_path, versions|
      idg_tamper(copy_path) do |raw|
        block = raw.query_one("SELECT hash FROM objects WHERE kind = 'block' LIMIT 1", as: Bytes)
        raw.exec "UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = -1", block, versions.last
      end
      idg_refused(home, copy_path)
    end
  end

  it "refuses a copy past its base's end" do
    idg_with_copy do |home, copy_path, versions|
      idg_tamper(copy_path) { |raw| raw.exec "UPDATE edge_copies SET len = len + 5 WHERE parent_hash = ?", versions.last }
      idg_refused(home, copy_path)
    end
  end

  it "refuses copies with no base row" do
    idg_with_copy do |home, copy_path, versions|
      idg_tamper(copy_path) { |raw| raw.exec "DELETE FROM object_edges WHERE parent_hash = ? AND seq = -1", versions.last }
      idg_refused(home, copy_path)
    end
  end
end
