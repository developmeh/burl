require "./spec_helper"
require "../src/burl/serve"

# A copy written by a NEWER burl, drained by this one (ADR-0056, measured
# 2026-11-18). The copy's one note is moved a note tag ahead, as an older
# build will see a copy whose large-file note a newer build rehashed.
#
# Predicted before the first run: `Import.report`, `Database#import_from!`
# and serve's /receive (409) all refuse with "written by a NEWER burl" and
# without the word "damaged", and home is unchanged; the same copy left in
# the current tag drains (the control). Before the fix all three said
# "the source's object store is damaged" first.

private def dns_forward(db : DB::Database, sid : String) : Nil
  future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
  db.query_all("SELECT hex(o.hash), o.body FROM objects o JOIN note_hashes h ON h.hash = o.hash " \
               "JOIN notes n ON n.id = h.note_id WHERE n.stable_id = ?", sid, as: {String, String}).each do |(hex, body)|
    ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index(',').not_nil! + 1)
    hash = Burl::Merkle.digest(ahead)
    db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
      Burl::Merkle.bin(hash), ahead.bytesize, ahead
    db.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
  end
end

# Home with a published copy whose note "Big" was edited, and moved a tag
# ahead when `ahead` is true.
private def dns_pair(ahead : Bool, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    big = notes.create(nil, "Big", body: "one")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).append_body(big.id, "two")
        copy.save
        dns_forward(copy.db, big.stable_id) if ahead
      ensure
        copy.close
      end
      yield home, copy_path
    end
  end
end

private def dns_state(home : Burl::Database) : {String, Int64}
  {home.merkle.root_hash, home.db.scalar("SELECT count(*) FROM imports").as(Int64)}
end

private def dns_words_ok(message : String) : Nil
  message.should contain("the source was written by a NEWER burl than this one, so nothing was drained")
  message.should contain("Upgrade burl")
  message.should_not contain("damaged")
end

describe "draining a copy written by a newer burl" do
  it "is refused as newer, not damaged, by the preview and the drain, writing nothing" do
    dns_pair(true) do |home, copy_path|
      before = dns_state(home)
      dns_words_ok(expect_raises(Burl::Import::Refused) { Burl::Import.report(home, copy_path) }.message.not_nil!)
      dns_words_ok(expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }.message.not_nil!)
      dns_state(home).should eq(before)
    end
  end

  it "is refused as newer by serve's /receive, with 409" do
    dns_pair(true) do |home, copy_path|
      before = dns_state(home)
      bytes = File.open(copy_path, "rb", &.gets_to_end).to_slice
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes)
        response.status_code.should eq(409)
        dns_words_ok(response.body)
      ensure
        host.close
      end
      dns_state(home).should eq(before)
    end
  end

  it "drains the same copy left in the current tag (the control)" do
    dns_pair(false) do |home, copy_path|
      home.import_from!(copy_path).nothing_to_do.should be_false
      Burl::Notes.new(home.db).all.find! { |n| n.title == "Big" }.body.should eq("one\n\ntwo")
    end
  end
end
