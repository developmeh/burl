require "./spec_helper"

# `/sync/tree`'s pull (`SyncExchange.tree_down`) and `/sync/up`
# (`SyncExchange.up`) choose a version's list-delta base by content, as
# `down` does (sync_exchange_base_spec.cr). Both walk the held roots in
# the order the peer lists them, which is its roots' `created_at` order,
# and took the version walked last: a held list ending on an old version,
# by a skewed clock or a root dated out of order, made the next version
# a delta of that old one. Helpers are prefixed `swb_`, since every
# backend spec shares one binary.

# A note grown from 40 lines to 43, saved at each length. Answers the
# database's root at 40 and at 42 lines, and the Log note's version at 42.
private def swb_grow(db : Burl::Database) : {String, String, String}
  notes = Burl::Notes.new(db.db)
  log = notes.create(nil, "Log", body: (1..40).map { |i| "line #{i}" }.join('\n'))
  db.save
  forty = db.merkle.root_hash
  notes.append_body(log.id, "line 41")
  db.save
  notes.append_body(log.id, "line 42")
  db.save
  forty_two = db.merkle.root_hash
  version = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", log.id, as: Bytes)
  notes.append_body(log.id, "line 43")
  db.save
  {forty, forty_two, Burl::Merkle.hex(version)}
end

private def swb_log(objects : Array(Burl::SyncExchange::WireObject)) : Burl::SyncExchange::WireObject
  objects.find! { |o| o.kind == "note" && o.body.includes?("Log") }
end

describe "Burl::SyncExchange's delta base on /sync/tree and /sync/up" do
  # Predicted: held lists the 42-line root first and the 40-line root
  # last, so walk order ends on the 40-line version; the 43-line version
  # still travels as a delta of the 42-line one.
  it "tree_down deltas against the held version sharing the most, whatever the held order" do
    with_test_db do |home|
      forty, forty_two, version = swb_grow(home)
      tree = Burl::SyncExchange.tree_down(home, [] of String, [forty_two, forty])
      swb_log(tree.objects).base.should eq(version)
    end
  end

  it "up deltas against the held version sharing the most, whatever the held order" do
    with_test_db do |phone|
      forty, forty_two, version = swb_grow(phone)
      up = Burl::SyncExchange.up(phone, [forty_two, forty])
      swb_log(up.objects).base.should eq(version)
    end
  end
end
