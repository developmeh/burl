require "./spec_helper"

# Plan 2052 PHONEQUEUE P2: a diff pull refreshes the phone's write-conflict
# queue from home's, so a conflict queued at home after the copy was made
# reaches the phone, and one answered at home leaves it. Helpers are
# prefixed `swc_`, since every backend spec shares one binary.

private SWC_PEER = "SHA256:phone"

# One collision on line `row` of note `id`, the shape that always collides
# (`write_conflicts_spec.cr`'s `collide!` says why).
private def swc_collide!(notes : Burl::Notes, id : Int64, row : Int32, mine : String, theirs : String) : Nil
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[row] = {buffer[row][0], mine}
  notes.blocks.set_text(base[row].stable_id, theirs)
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

# Home builds a fresh fork of `work` and the phone switches onto it, as
# `PhoneEngine#sync`'s diff pull does.
private def swc_pull!(home : Burl::Database, phone : Burl::Database, work : Burl::Note, held : String) : Nil
  home.save
  with_scratch_path do |fresh_path|
    result = Burl::Fork.write!(home, work.id, fresh_path)
    fresh = Burl::Database.open(fresh_path)
    begin
      payload = Burl::SyncExchange.down(home, SWC_PEER, work.stable_id,
        held_roots: [held], fork: fresh, copy_id: result.copy_id)
      Burl::SyncExchange.apply!(phone, payload)
      Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| raise "no bytes asked for, got #{hash}" }
    ensure
      fresh.close
    end
  end
end

private def swc_pending(db : Burl::Database) : Array({String, String})
  Burl::WriteConflicts.pending(db).map { |r| {r.block_stable_id, r.theirs_text} }
end

describe "Burl::SyncExchange and write conflicts" do
  it "brings a conflict queued at home after the copy, and drops one answered at home" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work = notes.create(nil, "Work", body: "one\ntwo")
      home.save
      with_scratch_path do |phone_path|
        result = Burl::Fork.write!(home, work.id, phone_path)
        phone = Burl::Database.open(phone_path)
        begin
          swc_pending(phone).should be_empty
          # Queued at home after the copy was made.
          swc_collide!(notes, work.id, 0, "one, mine", "one, theirs")
          swc_pull!(home, phone, work, result.root)
          swc_pending(phone).should eq(swc_pending(home))
          swc_pending(phone).size.should eq(1)
          # Answered at home: the next pull takes it off the phone.
          Burl::WriteConflicts.resolve_line!(home, notes.blocks.of(work.id)[0].stable_id,
            Burl::WriteConflicts::Resolution::Mine)
          swc_pull!(home, phone, work, phone.merkle.root_hash)
          swc_pending(phone).should be_empty
          phone.merkle.consistent?.should be_true
        ensure
          phone.close
        end
      end
    end
  end

  it "reads a payload from a home without the field as nothing owed" do
    live = Burl::SyncExchange::Live.from_json(
      %({"copy_id":"c","root":"r","objects":[],"notes":[],"retired":[],"identity":[]}))
    live.write_conflicts.should be_empty
  end
end
