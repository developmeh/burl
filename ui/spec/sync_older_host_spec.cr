require "./spec_helper"
require "./sync_app_spec"

# Sync of a notebook that has a file by name alone, to a computer that does
# not say it keeps files. Helpers are prefixed `sol_`: every ui spec shares
# one binary.

class Burl::UI::App
  def sol_sync_cause! : String?
    forget_sync_target!
    show_sync_cause!
    @send_error
  end
end

# The two computers are one process here, so each writes under its own
# device id.
private def sol_as(db : Burl::Database, &)
  was = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = (db.path.ends_with?("copy.burl") ? "b" : "a") * 32
  begin
    yield
  ensure
    was ? (ENV[Burl::DeviceId::ENV_VAR] = was) : ENV.delete(Burl::DeviceId::ENV_VAR)
  end
end

private def sol_change(db : Burl::Database, &) : Nil
  sol_as(db) do
    sleep 20.milliseconds
    yield Burl::Notes.new(db.db)
    db.save
  end
end

private def sol_id(db : Burl::Database, title : String) : Int64
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }.id
end

# The titles of the notes that hold `kept.bin` with its contents.
private def sol_holders(db : Burl::Database) : Array(String)
  attachments = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.select { |note| attachments.list(note.id).any? { |a| !a.absent? } }.map(&.title)
end

private def sol_sync(pair : SynPair) : String
  sleep 20.milliseconds
  sol_as(pair.db) { pair.app.syn_sync! }
end

# A pair in step, the second computer holding only the file's name, which
# it has moved from one note to the other.
private def sol_pair(keeps : Bool, &)
  syn_pair do |pair|
    pair.paired!
    pair.host.says_keeps_files = keeps
    sol_change(pair.home) do |notes|
      notes.create(nil, "Older", body: "older")
      notes.create(nil, "Newer", body: "newer")
      id = sol_id(pair.home, "Older")
      Burl::WriteTransaction.open(pair.home.db) do |conn|
        file_id = Burl::Attachments.store_file(conn, "kept.bin", "moved words".to_slice, nil)[0]
        Burl::Attachments.attach_file!(conn, id, file_id, "kept.bin")
        Burl::Merkle.new(conn).touch!(id)
      end
    end
    sol_sync(pair)
    sol_change(pair.db) do
      Burl::WriteTransaction.open(pair.db.db) { |conn| conn.exec("DELETE FROM file_chunks") }
      attachments = Burl::Attachments.new(pair.db.db)
      attachments.move(attachments.list(sol_id(pair.db, "Older"))[0], sol_id(pair.db, "Newer"))
    end
    sol_holders(pair.db).should be_empty
    yield pair
  end
end

private SOL_LINE = "Not sent: the other computer needs an update. Open Serve."

private SOL_STOPPED = "#{Burl::Serve::Client::SEND_OLDER_RECEIVER} Nothing was sent. " \
                      "Send, in this panel, can send it anyway."

describe "Sync of a file held by name alone, to an older computer" do
  it "sends nothing where the other computer has nothing new, and says why in the Serve panel" do
    sol_pair(keeps: false) do |pair|
      2.times do
        sol_sync(pair).should eq(SOL_LINE)
        sol_holders(pair.home).should eq(["Older"])
        pair.app.syn_target!.ended.half?.should be_true
        pair.app.syn_label.should eq("Sync !")
        pair.app.sol_sync_cause!.should eq(SOL_STOPPED)
      end
    end
  end

  it "sends where the other computer says it keeps files" do
    sol_pair(keeps: true) do |pair|
      sol_sync(pair).should start_with("Synced with Studio Mac at ")
      sol_holders(pair.home).should eq(["Newer"])
    end
  end

  it "sends where the other computer's changes brought the contents first" do
    sol_pair(keeps: false) do |pair|
      sol_change(pair.home) { |notes| notes.create(nil, "Home only", body: "since the sync") }
      sol_sync(pair).should start_with("Synced with Studio Mac at ")
      sol_holders(pair.db).should eq(["Newer"])
      sol_holders(pair.home).should eq(["Newer"])
    end
  end
end

describe "the footer line of a stopped Sync that also changed someone's trust" do
  it "begins with Not sent and ends with the trust change" do
    footer = Burl::UI::Footer
    seen = Burl::Identity::TrustChanges::Change.new("Dana", "1YRW...8LM", true, false, nil, "trusted", "studio-mac")
    full, short, refusal = footer.sync_older_ended([seen])
    full.should eq(%(#{SOL_LINE} Trust: "Dana" 1YRW...8LM trusted by studio-mac.))
    short.should eq("#{SOL_LINE} Trust: 1YRW...8LM trusted by studio-mac.")
    refusal.should be_true
    footer.sync_older_fitted([seen], 90, &.size).should start_with(SOL_LINE)
    footer.sync_older_ended([] of Burl::Identity::TrustChanges::Change).should eq({SOL_LINE, nil, true})
  end
end
