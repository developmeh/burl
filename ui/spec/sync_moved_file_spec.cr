require "./spec_helper"
require "./sync_app_spec"

# A file moved from one note to another, and what each computer of a pair
# then holds, by Sync both ways and by Pull: at every step each computer has
# the contents on some note. Helpers are prefixed `mvf_`: every ui spec
# shares one binary.

class Burl::UI::App
  def mvf_pull!(url : String, path : String) : Nil
    code = pair_signed_credential(url).not_nil!
    identity, _ = Burl::Serve::Client.authenticate(url, code, roots: pair_line_roots(url, code))
    Burl::Serve::Client.fetch(url, code, path, identity: identity)
    merge_copy!(QueuedImport.new(path, "Studio Mac", false, "Merge"))
  end

  def mvf_roots(url : String, code)
    pair_line_roots(url, code)
  end
end

# The two computers are one process here, so each writes under its own
# device id.
private def mvf_as(db : Burl::Database, &)
  was = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = (db.path.ends_with?("copy.burl") ? "b" : "a") * 32
  begin
    yield
  ensure
    was ? (ENV[Burl::DeviceId::ENV_VAR] = was) : ENV.delete(Burl::DeviceId::ENV_VAR)
  end
end

private def mvf_change(db : Burl::Database, &) : Nil
  mvf_as(db) do
    sleep 20.milliseconds
    yield Burl::Notes.new(db.db)
    db.save
  end
end

private def mvf_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def mvf_holders(db : Burl::Database, contents : Bytes) : Array(String)
  attachments = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.select do |note|
    attachments.list(note.id).any? { |a| !a.absent? && attachments.open_bytes(a) == contents }
  end.map(&.title)
end

private def mvf_held(pair : SynPair, contents : Bytes, step : String, line = __LINE__) : Nil
  {step, "home", mvf_holders(pair.home, contents).empty?}.should eq({step, "home", false}), line: line
  {step, "b", mvf_holders(pair.db, contents).empty?}.should eq({step, "b", false}), line: line
end

# Attaches `contents`, in the large format when `large`, which a file of
# any size may be in.
private def mvf_add(db : Burl::Database, title : String, name : String, contents : Bytes, large : Bool) : Nil
  id = mvf_note(db, title).id
  unless large
    Burl::Attachments.new(db.db).add(id, name, contents)
    return
  end
  Burl::WriteTransaction.open(db.db) do |conn|
    file_id = Burl::Attachments.store_file(conn, name, contents, nil)[0]
    Burl::Attachments.attach_file!(conn, id, file_id, name)
    Burl::Merkle.new(conn).touch!(id)
  end
end

private def mvf_sync(pair : SynPair) : Nil
  sleep 20.milliseconds
  mvf_as(pair.db) { pair.app.syn_sync!.should start_with("Synced with Studio Mac at ") }
end

describe "a file moved from one note to another, between two computers" do
  small = "moved words".to_slice

  {
    {:send, "the second computer moves it and syncs"},
    {:receive, "home moves it and the second computer syncs"},
    {:pull, "home moves it and the second computer pulls"},
  }.each do |(road, says)|
    { {"Older", "Newer"}, {"Newer", "Older"} }.each do |(from, to)|
      {false, true}.each do |large|
        {false, true}.each do |old_goes|
          it "keeps the contents where #{says}, #{from} to #{to}, #{large ? "in the large format" : "embedded"}" \
             "#{old_goes ? ", the old note deleted" : ""}" do
            syn_pair do |pair|
              pair.paired!
              mvf_change(pair.home) do |notes|
                notes.create(nil, "Older", body: "older")
                notes.create(nil, "Newer", body: "newer")
                mvf_add(pair.home, from, "kept.bin", small, large)
              end
              mvf_sync(pair)
              mvf_held(pair, small, "in step")
              mover = road == :send ? pair.db : pair.home
              mvf_change(mover) do |notes|
                attachments = Burl::Attachments.new(mover.db)
                attachments.move(attachments.list(mvf_note(mover, from).id)[0], mvf_note(mover, to).id)
                notes.delete(mvf_note(mover, from).id) if old_goes
              end
              if road == :pull
                path = File.join(pair.dir, "pulled.burl")
                sleep 20.milliseconds
                mvf_as(pair.db) { pair.app.mvf_pull!(pair.host.base_url, path) }
              else
                mvf_sync(pair)
              end
              mvf_holders(pair.home, small).should eq([to])
              mvf_holders(pair.db, small).should eq([to])
              mvf_sync(pair)
              mvf_held(pair, small, "synced after")
            end
          end
        end
      end
    end
  end

  # What a Send takes off a note besides a move: a name another file took,
  # a file renamed on one note while taken off another, a file a question
  # waits for.
  {false, true}.each do |large|
    format = large ? "in the large format" : "embedded"
    other = "other words".to_slice

    it "keeps both where one note's file took the other's name, by Send, #{format}" do
      syn_pair do |pair|
        pair.paired!
        mvf_change(pair.home) do |notes|
          notes.create(nil, "Older", body: "older")
          notes.create(nil, "Newer", body: "newer")
          mvf_add(pair.home, "Older", "kept.bin", small, large)
          mvf_add(pair.home, "Newer", "other.bin", other, large)
        end
        mvf_sync(pair)
        mvf_change(pair.db) do
          attachments = Burl::Attachments.new(pair.db.db)
          older, newer = mvf_note(pair.db, "Older"), mvf_note(pair.db, "Newer")
          attachments.remove(attachments.list(older.id)[0])
          attachments.remove(attachments.list(newer.id)[0])
          mvf_add(pair.db, "Older", "other.bin", other, large)
          mvf_add(pair.db, "Newer", "moved.bin", small, large)
        end
        mvf_sync(pair)
        mvf_holders(pair.home, small).should eq(["Newer"])
        mvf_holders(pair.home, other).should eq(["Older"])
      end
    end

    it "keeps a file a question waits for where a Send moved it, #{format}" do
      syn_pair do |pair|
        pair.paired!
        mvf_change(pair.home) do |notes|
          notes.create(nil, "Older", body: "older")
          notes.create(nil, "Newer", body: "newer")
          mvf_add(pair.home, "Older", "kept.bin", small, large)
          mvf_add(pair.home, "Newer", "asked.bin", other, large)
        end
        mvf_sync(pair)
        mvf_change(pair.home) do
          attachments = Burl::Attachments.new(pair.home.db)
          attachments.replace(attachments.list(mvf_note(pair.home, "Newer").id)[0], "asked words".to_slice)
        end
        mvf_change(pair.db) do
          attachments = Burl::Attachments.new(pair.db.db)
          attachments.remove(attachments.list(mvf_note(pair.db, "Older").id)[0])
          attachments.replace(attachments.list(mvf_note(pair.db, "Newer").id)[0], small)
        end
        sleep 20.milliseconds
        mvf_as(pair.db) { pair.app.syn_sync! }
        # The sender merges home's change first, so it is the sender that
        # asks, and nothing is sent until it is answered.
        pair.home.pending_conflicts.should be_empty
        mvf_holders(pair.home, small).should eq(["Older"])
        mvf_holders(pair.db, small).should eq(["Newer"])
        asked = pair.db.pending_conflicts.find!(&.attachment?)
        mvf_as(pair.db) { pair.db.resolve_conflict!(asked.id, Burl::Conflicts::Resolution::Mine) }
        pair.db.save
        mvf_sync(pair)
        mvf_holders(pair.home, small).should eq(["Newer"])
      end
    end
  end

  {false, true}.each do |large|
    format = large ? "in the large format" : "embedded"

    # Home moves it, so the sender's merge of home's change takes it off a
    # note there and asks.
    it "holds a file a question waits for that home moved, by Sync, #{format}" do
      syn_pair do |pair|
        pair.paired!
        mvf_change(pair.home) do |notes|
          notes.create(nil, "Older", body: "older")
          notes.create(nil, "Newer", body: "newer")
          mvf_add(pair.home, "Older", "kept.bin", small, large)
          mvf_add(pair.home, "Newer", "asked.bin", "other words".to_slice, large)
        end
        mvf_sync(pair)
        mvf_change(pair.db) do
          attachments = Burl::Attachments.new(pair.db.db)
          attachments.replace(attachments.list(mvf_note(pair.db, "Newer").id)[0], "asked words".to_slice)
        end
        mvf_change(pair.home) do
          attachments = Burl::Attachments.new(pair.home.db)
          attachments.remove(attachments.list(mvf_note(pair.home, "Older").id)[0])
          attachments.replace(attachments.list(mvf_note(pair.home, "Newer").id)[0], small)
        end
        sleep 20.milliseconds
        mvf_as(pair.db) { pair.app.syn_sync! }
        asked = pair.db.pending_conflicts.find!(&.attachment?)
        mvf_as(pair.db) { pair.db.resolve_conflict!(asked.id, Burl::Conflicts::Resolution::Theirs) }
        pair.db.save
        mvf_holders(pair.db, small).should eq(["Newer"])
        mvf_sync(pair)
        mvf_holders(pair.home, small).should eq(["Newer"])
      end
    end
  end

  it "keeps a large file two notes hold, taken off one and renamed on the other, by Send" do
    syn_pair do |pair|
      pair.paired!
      mvf_change(pair.home) do |notes|
        notes.create(nil, "Older", body: "older")
        notes.create(nil, "Newer", body: "newer")
        mvf_add(pair.home, "Older", "kept.bin", small, true)
        attachments = Burl::Attachments.new(pair.home.db)
        attachments.attach_copy(attachments.list(mvf_note(pair.home, "Older").id)[0], mvf_note(pair.home, "Newer").id)
      end
      mvf_sync(pair)
      mvf_change(pair.db) do
        attachments = Burl::Attachments.new(pair.db.db)
        attachments.remove(attachments.list(mvf_note(pair.db, "Older").id)[0])
        attachments.rename(attachments.list(mvf_note(pair.db, "Newer").id)[0], "renamed.bin")
      end
      mvf_sync(pair)
      mvf_holders(pair.home, small).should eq(["Newer"])
    end
  end
end

# The second computer holds only the file's name, moves it, and sends its
# notebook under the pairing.
describe "a file moved where only its name is held, sent under a pairing" do
  { {"small", "moved words".to_slice},
   {"large", Bytes.new(Burl::Attachments::SQLAR_MAX_BYTES + 16, 9_u8)} }.each do |(size, contents)|
    it "keeps the contents, #{size}" do
      syn_pair do |pair|
        pair.paired!
        mvf_change(pair.home) do |notes|
          notes.create(nil, "Older", body: "older")
          notes.create(nil, "Newer", body: "newer")
          Burl::Attachments.new(pair.home.db).add(mvf_note(pair.home, "Older").id, "kept.bin", contents)
        end
        path = File.join(pair.dir, "names.burl")
        pair.home.publish_stripped_snapshot_to(path)
        desk = Burl::Database.open(path)
        begin
          mvf_holders(desk, contents).should be_empty
          sleep 20.milliseconds
          attachments = Burl::Attachments.new(desk.db)
          attachments.move(attachments.list(mvf_note(desk, "Older").id)[0], mvf_note(desk, "Newer").id)
          desk.save
        ensure
          desk.close
        end
        code = pair.app.pair_signed_credential(pair.host.base_url).not_nil!
        identity, _ = Burl::Serve::Client.authenticate(pair.host.base_url, code,
          roots: pair.app.mvf_roots(pair.host.base_url, code))
        Burl::Serve::Client.send(pair.host.base_url, code, path, proved: identity)
        mvf_holders(pair.home, contents).should eq(["Newer"])
      end
    end
  end
end
