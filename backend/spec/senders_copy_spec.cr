require "./spec_helper"
require "../src/burl/cli"

# A sender named by a copy's id can only be Guarded (Paul, REVIEW 2559
# item 4 and REVIEW 2566): its policy decides nothing, it cannot be
# trusted, given a deciding policy or marked the primary machine, and a
# row that already holds any of those keeps it and is read as Guarded.
# Helpers are prefixed `scs_`, since every backend spec shares one binary.

private def scs_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } || raise "no note titled #{title.inspect}"
end

private def scs_lines(db : Burl::Database, title : String) : Array(String)
  Burl::Blocks.new(db.db).of(scs_note(db, title).id).map(&.text)
end

private def scs_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(scs_note(db, title).id)[index].stable_id, text)
end

# Opens `path`, yields it, then saves and closes it.
private def scs_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

# A row as a file written before a copy could only be Guarded holds it:
# trusted, with `policy`, and the primary mark for Primary machine.
private def scs_stored(home : Burl::Database, token : String, policy : String) : Nil
  home.db.exec "INSERT INTO senders (token, trusted, policy, is_primary) VALUES (?, 1, ?, ?)",
    token, policy, policy == "primary" ? 1 : 0
  home.save
end

private def scs_newest_import(home : Burl::Database) : String
  home.db.query_one("SELECT import_id FROM imports ORDER BY started_at DESC, rowid DESC LIMIT 1", as: String)
end

private def scs_decided(home : Burl::Database) : Int64
  home.db.query_one("SELECT COUNT(*) FROM merge_conflicts WHERE decided_by IS NOT NULL", as: Int64)
end

describe "A copy-id sender is always Guarded (REVIEW 2559 item 4, REVIEW 2566)" do
  it "decides nothing for a lineage presented from a snapshot of home, whatever its row holds" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        with_scratch_path do |snapshot_path|
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo")
          home.save
          home.publish_copy_to(copy_path)
          token = home.db.query_one("SELECT copy_id FROM published_copies WHERE is_copy = 0", as: String)
          scs_stored(home, token, "sender_wins")
          scs_set(home, "Alpha", 0, "one, home's")
          home.save

          home.publish_snapshot_to(snapshot_path)
          scs_open(snapshot_path) do |snap|
            snap.db.exec "UPDATE published_copies SET is_copy = 1 WHERE copy_id = ?", token
            scs_set(snap, "Alpha", 0, "one, from the snapshot")
          end
          home.import_from!(snapshot_path)

          Burl::Senders.token_for(home.db, scs_newest_import(home)).should eq(token)
          scs_lines(home, "Alpha")[0].should eq("one, home's")
          scs_decided(home).should eq(0)
        end
      end
    end
  end

  {"sender_wins", "home_wins", "primary"}.each do |policy|
    it "leaves a copy's contested item waiting when its row holds #{policy}" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo")
          home.save
          token = home.publish_copy_to(copy_path)
          scs_stored(home, token, policy)
          scs_open(copy_path) { |copy| scs_set(copy, "Alpha", 0, "one, the copy's") }
          scs_set(home, "Alpha", 0, "one, home's")
          home.save

          home.import_from!(copy_path).conflict_count.should eq(1)
          scs_lines(home, "Alpha")[0].should eq("one, home's")
          scs_decided(home).should eq(0)
          # The row keeps what it held; it is read as Guarded.
          home.db.query_one("SELECT trusted || ',' || policy FROM senders WHERE token = ?", token, as: String)
            .should eq("1,#{policy}")
        end
      end
    end
  end

  it "does not let a copy be trusted, given a deciding policy or marked primary, and keeps Guarded and untrust" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        token = home.publish_copy_to(copy_path)
        home.db.using_connection do |conn|
          Burl::Senders.record!(conn, token)
          expect_raises(Burl::Senders::NotAllowed, "trust is not allowed for a copy. A copy can only be guarded.") do
            Burl::Senders.trust!(conn, token)
          end
          expect_raises(Burl::Senders::NotAllowed, "sender-wins is not allowed for a copy. A copy can only be guarded.") do
            Burl::Senders.set_policy!(conn, token, "sender_wins")
          end
          expect_raises(Burl::Senders::NotAllowed, "home-wins is not allowed for a copy. A copy can only be guarded.") do
            Burl::Senders.set_policy!(conn, token, "home_wins")
          end
          expect_raises(Burl::Senders::NotAllowed, "primary is not allowed for a copy. A copy can only be guarded.") do
            Burl::Senders.set_policy!(conn, token, "primary")
          end
          expect_raises(Burl::Senders::NotAllowed, "primary is not allowed for a copy. A copy can only be guarded.") do
            Burl::Senders.mark_primary!(conn, token)
          end
          Burl::Senders.set_policy!(conn, token, "guarded")
          Burl::Senders.untrust!(conn, token)
        end
        home.db.query_one("SELECT trusted || ',' || policy || ',' || is_primary FROM senders WHERE token = ?", token, as: String)
          .should eq("0,guarded,0")
      end
    end
  end

  it "reads a copy id this notebook knows as a copy, even one spelled like a key" do
    with_test_db do |home|
      token = "SHA256:scs-a-copy-id-spelled-like-a-key"
      scs_stored(home, token, "sender_wins")
      Burl::Senders.side_for(home.db, token).should eq({"sender_wins", true})
      home.db.using_connection do |conn|
        Burl::Copies.record!(conn, token, "00" * 32, is_copy: false)
      end
      Burl::Senders.side_for(home.db, token).should be_nil
    end
  end
end

describe "burl-backend senders for a copy (REVIEW 2566)" do
  it "says trust, a deciding policy and primary are not allowed for a copy, on stderr with exit 1" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        token = home.publish_copy_to(copy_path)
        home.db.using_connection { |conn| Burl::Senders.record!(conn, token) }
        path = home.path
        home.save
        home.close
        short = token[0, 4]
        {
          ["trust", short]                 => "trust is not allowed for a copy. A copy can only be guarded.\n",
          ["policy", short, "sender-wins"] => "sender-wins is not allowed for a copy. A copy can only be guarded.\n",
          ["policy", short, "home-wins"]   => "home-wins is not allowed for a copy. A copy can only be guarded.\n",
          ["policy", short, "primary"]     => "primary is not allowed for a copy. A copy can only be guarded.\n",
          ["primary", short]               => "primary is not allowed for a copy. A copy can only be guarded.\n",
        }.each do |args, said|
          err = IO::Memory.new
          Burl::CLI.run(["senders", path] + args, IO::Memory.new, err).should eq(Burl::CLI::REFUSED)
          err.to_s.should eq(said)
        end
      end
    end
  end

  it "lists a copy whose row holds Sender wins as not trusted and guarded" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        token = home.publish_copy_to(copy_path)
        scs_stored(home, token, "sender_wins")
        path = home.path
        home.close
        listed = IO::Memory.new
        Burl::CLI.run(["senders", path], listed, IO::Memory.new).should eq(Burl::CLI::OK)
        listed.to_s.should eq("%-8s  %-20s  %-11s  %s\n" % {token[0, 8], "-", "not trusted", "guarded"})
      end
    end
  end
end
