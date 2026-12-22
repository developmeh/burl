require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/serve"

# Plan 430 backlog (f), the drain path (burl-support's break pass of
# d226cb8b; refuse whole, ruled by burl-coordinator 2026-11-18): a copy
# holding an attachment whose name is not a filename is refused whole by
# every drain, saying which note, which name and the remedy, and nothing
# is written. The copy's bad name is made the only way it can exist now:
# a row edited outside burl, as an older MCP add or a sqlite3 edit left it.
#
# Predicted before the first run: Import (apply and its preview), `merge`
# and `report`, and POST /receive all refuse with the sentence, and home's
# root, imports and attachments are unchanged; the same copy with a good
# name drains (the absence control).

private def dan_pair(name : String, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    trip = notes.create(nil, "Trip", body: "one")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Attachments.new(copy.db).add_sqlar(trip.id, "shot.png", "png bytes".to_slice)
        copy.db.exec "UPDATE sqlar SET name = ?, filename = ? WHERE note_id = ?",
          "notes/#{trip.id}/#{name}", name, trip.id
        # The copy as a burl that wrote that name would leave it: the
        # note hashed again from its rows.
        copy.merkle.touch!(trip.id)
      ensure
        copy.save
        copy.close
      end
      yield home, copy_path, trip.id
    end
  end
end

private def dan_receive(home : Burl::Database, copy_path : String) : HTTP::Client::Response
  bytes = File.open(copy_path, "rb", &.gets_to_end).to_slice
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
      headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes)
  ensure
    host.close
  end
end

private def dan_cli(argv : Array(String)) : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  code = Burl::CLI.run(argv, stdout, stderr)
  {code, stdout.to_s, stderr.to_s}
end

# Home as a drain could change it: its root, its imports and its
# attachments.
private def dan_state(home : Burl::Database) : {String, Int64, Int64}
  {home.merkle.root_hash,
   home.db.scalar("SELECT COUNT(*) FROM imports").as(Int64),
   home.db.scalar("SELECT COUNT(*) FROM sqlar").as(Int64)}
end

private def dan_refusal_ok(message : String, id : Int64) : Nil
  message.should contain("the sync stopped and nothing was written")
  message.should contain(%(note "Trip" (id #{id} in the copy) has an attachment named "../../x"))
  message.should contain("attachment.rename")
end

describe "a drain from a copy holding an attachment named ../../x (plan 430 backlog (f))" do
  it "is refused whole by Import's apply and its preview, writing nothing" do
    dan_pair("../../x") do |home, copy_path, id|
      before = dan_state(home)
      dan_refusal_ok(expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }.message.not_nil!, id)
      dan_refusal_ok(expect_raises(Burl::Import::Refused) { Burl::Import.report(home, copy_path) }.message.not_nil!, id)
      dan_state(home).should eq(before)
    end
  end

  it "is a refusal from `merge` and `report`, exit REFUSED, writing nothing" do
    dan_pair("../../x") do |home, copy_path, id|
      before = dan_state(home)
      {"merge", "report"}.each do |verb|
        code, stdout, stderr = dan_cli([verb, home.path, copy_path])
        code.should eq(Burl::CLI::REFUSED)
        stdout.should be_empty
        dan_refusal_ok(stderr, id)
      end
      dan_state(home).should eq(before)
    end
  end

  it "is refused by POST /receive at 409, writing nothing" do
    dan_pair("../../x") do |home, copy_path, id|
      before = dan_state(home)
      response = dan_receive(home, copy_path)
      response.status_code.should eq(409)
      dan_refusal_ok(response.body, id)
      dan_state(home).should eq(before)
    end
  end

  it "drains the same copy when the name is a filename (the absence control)" do
    dan_pair("beach.png") do |home, copy_path, id|
      home.import_from!(copy_path)
      Burl::Attachments.new(home.db).list(id).map(&.filename).should eq(["beach.png"])
    end
  end

  # An add or a rename refuses such a name now, but one stored before is
  # part of what a sync compares, so it arrives as it is.
  it "drains a copy holding a name with a control character, the name unchanged on both sides" do
    dan_pair("a\eb\t.png") do |home, copy_path, id|
      Burl::Import.report(home, copy_path)
      home.import_from!(copy_path)
      Burl::Attachments.new(home.db).list(id).map(&.filename).should eq(["a\eb\t.png"])
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Attachments.new(copy.db).list(id).map(&.filename).should eq(["a\eb\t.png"])
      ensure
        copy.close
      end
    end
  end
end
