require "./spec_helper"
require "../src/burl/mcp"

# Plan 409's PAGESTITCH (burl-support, 2026-10-31): each page of a paged
# burl_note_read was one version, but not the same one. A person's line
# inserted in page 1's range between two page reads was in page 2's
# newer hash and in no page's text, so a whole-body write from the
# stitched pages, with that hash as base, deleted it. Now the cursor
# carries the version the read began from, and every later page is cut
# from it (burl-coordinator, 2026-10-31: pinned, refused only when that
# version is gone).
#
# Every fixture is a six-line note read three lines a page.

private PS_BODY = "one\ntwo\nthree\nfour\nfive\nsix"

private def ps_note(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Note", body: PS_BODY)
    yield Burl::MCP::Tools.new(notes, db), notes, note.id, db
  end
end

private def ps_read(tools : Burl::MCP::Tools, id : Int64, after : String? = nil) : JSON::Any
  args = {"id" => JSON::Any.new(id), "limit" => JSON::Any.new(3_i64)}
  args["after"] = JSON::Any.new(after) if after
  JSON.parse(tools.call("burl_note_read", JSON::Any.new(args)))
end

private def ps_refusal(tools : Burl::MCP::Tools, id : Int64, after : String) : String
  ex = expect_raises(Burl::MCP::Tools::ToolFailure) { ps_read(tools, id, after) }
  ex.message.to_s
end

# A person's line between "one" and "two", inside page 1's range.
private def ps_person_inserts!(notes : Burl::Notes, id : Int64) : Nil
  rows = notes.blocks.of(id)
  notes.blocks.insert(id, "the person's line", after: rows[0].ordinal, before: rows[1].ordinal)
  notes.find(id).not_nil!.body.should eq("one\nthe person's line\ntwo\nthree\nfour\nfive\nsix")
end

# The pages' lines joined in order, with "six" changed to "SIX".
private def ps_stitched(*pages : JSON::Any) : Array(NamedTuple(stable_id: String, text: String))
  pages.flat_map do |page|
    page["body"].as_s.split('\n').zip(page["blocks"].as_a.map(&.as_s))
  end.map { |(text, sid)| {stable_id: sid, text: text == "six" ? "SIX" : text} }
end

# The note's live object swapped for its edge-less twin, which does not
# parse, as `note_read_race_spec.cr`'s `rr_damage!` does; the rows are
# untouched.
private def ps_damage!(db : Burl::Database, note_id : Int64) : Nil
  body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                         "WHERE nh.note_id = ?", note_id, as: String)
  hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
  db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(hash), body.bytesize, body
  db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), note_id
  db.merkle.update_root!
  db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
end

describe "burl_note_read in pages while a person writes (PAGESTITCH)" do
  # burl-support's break pass: the first page of a damaged note reads
  # from its intact rows, so pinning the next page to that page's
  # (unreadable) version refused it, and restarting gave the same
  # refusal for ever.
  it "pages through a note whose stored object is damaged, from its intact rows" do
    ps_note do |tools, _, id, db|
      ps_damage!(db, id)
      first = ps_read(tools, id)
      first["unreadable"].as_s.should contain("cannot read")
      second = ps_read(tools, id, first["next"].as_s)
      (first["body"].as_s + "\n" + second["body"].as_s).should eq(PS_BODY)
      second["next"].raw.should be_nil
    end
  end

  it "cuts the next page from the version the first came from, and a write from the pages keeps the person's line" do
    ps_note do |tools, notes, id, _|
      first = ps_read(tools, id)
      first["body"].as_s.should eq("one\ntwo\nthree")
      ps_person_inserts!(notes, id)

      second = ps_read(tools, id, first["next"].as_s)
      second["body"].as_s.should eq("four\nfive\nsix")
      second["next"].raw.should be_nil
      second["hash"].as_s.should eq(first["hash"].as_s)
      # The answer says the note moved since the first page.
      second["current_hash"].as_s.should_not eq(second["hash"].as_s)
      second["current_hash"].as_s.should eq(notes.find_with_hash(id).not_nil![1])

      tools.call("burl_note_set_body", JSON.parse({"id" => id, "lines" => ps_stitched(first, second),
                                                   "base" => second["hash"].as_s}.to_json))
      notes.find(id).not_nil!.body.should eq("one\nthe person's line\ntwo\nthree\nfour\nfive\nSIX")
    end
  end

  # The no-move control, green before the fix and after: what a read of
  # an untouched note answered with is unchanged.
  it "pages an untouched note exactly as before" do
    ps_note do |tools, notes, id, _|
      first = ps_read(tools, id)
      second = ps_read(tools, id, first["next"].as_s)
      live = notes.find_with_hash(id).not_nil![1]
      [first, second].each { |page| page["hash"].as_s.should eq(live) }
      first["from"].as_i.should eq(0)
      second["from"].as_i.should eq(3)
      second["line_count"].as_i.should eq(6)
      second["next"].raw.should be_nil
      (first["body"].as_s + "\n" + second["body"].as_s).should eq(PS_BODY)
      (first["blocks"].as_a + second["blocks"].as_a).map(&.as_s).should eq(notes.blocks.of(id).map(&.stable_id))
    end
  end

  it "names the version it read in the cursor, and says that is the live one when nobody wrote" do
    ps_note do |tools, notes, id, _|
      first = ps_read(tools, id)
      live = notes.find_with_hash(id).not_nil![1]
      first["next"].as_s.should eq("#{first["blocks"].as_a.last.as_s}@#{live}")
      first["current_hash"].as_s.should eq(live)
      ps_read(tools, id, first["next"].as_s)["current_hash"].as_s.should eq(live)
    end
  end

  it "continues from a line the person deleted since the first page" do
    ps_note do |tools, notes, id, _|
      first = ps_read(tools, id)
      notes.blocks.delete(first["blocks"].as_a.last.as_s)
      notes.find(id).not_nil!.body.should eq("one\ntwo\nfour\nfive\nsix")
      ps_read(tools, id, first["next"].as_s)["body"].as_s.should eq("four\nfive\nsix")
    end
  end

  it "refuses a bare line id as after, which cannot say which version it continues" do
    ps_note do |tools, _, id, _|
      first = ps_read(tools, id)
      refusal = ps_refusal(tools, id, first["blocks"].as_a.last.as_s)
      refusal.should contain("is not a cursor next gave")
      refusal.should contain("read the note again from the start")
    end
  end

  it "refuses the next page when a compaction freed the version the read began from" do
    ps_note do |tools, notes, id, db|
      first = ps_read(tools, id)
      began = first["hash"].as_s
      ps_person_inserts!(notes, id)
      db.save
      # The person's version is stored as a delta of the one page 1 came
      # from, which keeps that one alive as its base (ADR-0063). Stored in
      # full, it leaves nothing holding it, as a later full list would.
      db.db.using_connection { |conn| Burl::EdgeLists.flatten!(conn) }
      release_note_log!(db)
      db.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
        checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
      # The fixture fired: the version page 1 came from is gone.
      notes.blocks_at(id, began).should be_nil
      ps_refusal(tools, id, first["next"].as_s).should contain("Read the note again from the start")
    end
  end
end
