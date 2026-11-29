require "./spec_helper"

# A version's list-delta base on the wire is chosen by content, never by
# the clock (plan 247 slice B; burl-coordinator, 2026-11-28: nothing may
# depend on wall clocks agreeing). `SyncExchange.down` offers each new
# version the held version of that note sharing the most entries with
# it. It used to take the version walked last, in `created_at` order, so
# a root dated out of order, or by a skewed clock, made every new version
# a delta of an old one, as long as the list. Helpers are prefixed
# `sxb_`, since every backend spec shares one binary.

private SXB_PEER = "SHA256:phone"

private def sxb_set_time(db : Burl::Database, name : String, at : String) : Nil
  db.db.exec "UPDATE merkle_roots SET created_at = ? WHERE name = ?", at, name
end

# `held` is what the phone's `have=` names: its live tree. The sync record
# is not taken as what the phone holds (its compaction thins synced roots).
private def sxb_sync!(home : Burl::Database, phone : Burl::Database, stable_id : String,
                      held : Array(String), sync_id : String) : Burl::SyncExchange::Payload
  payload = Burl::SyncExchange.down(home, SXB_PEER, stable_id, held_roots: held)
  Burl::SyncExchange.apply!(phone, payload)
  Burl::SyncExchange.record!(home, SXB_PEER, stable_id, sync_id, payload.versions.map(&.name))
  payload
end

private def sxb_log_object(payload : Burl::SyncExchange::Payload) : Burl::SyncExchange::WireObject
  payload.objects.find! { |o| o.kind == "note" && o.body.includes?("Log") }
end

# Work, with Log under it at 41 lines, saved at 40 and at 41.
private def sxb_grown(home : Burl::Database, notes : Burl::Notes) : {Burl::Note, Burl::Note}
  work = notes.create(nil, "Work", body: "w1")
  log = notes.create(work.id, "Log", body: (1..40).map { |i| "line #{i}" }.join('\n'))
  home.save
  notes.append_body(log.id, "line 41")
  home.save
  {work, log}
end

# Syncs the phone, then sends it Log at 42 and at 43 lines while its live
# tree stays the fork. Answers the names of the versions those two syncs
# sent, oldest first.
private def sxb_send_two!(home : Burl::Database, phone : Burl::Database, notes : Burl::Notes,
                          work : Burl::Note, log : Burl::Note, fork_root : String) : Array(String)
  sxb_sync!(home, phone, work.stable_id, [fork_root], "s1")
  sent = [] of String
  {"line 42", "line 43"}.each_with_index do |line, i|
    notes.append_body(log.id, line)
    home.save
    sent.concat(sxb_sync!(home, phone, work.stable_id, [fork_root], "s#{i + 2}").versions.map(&.name))
  end
  sent
end

# What the phone's compaction does to synced roots it thins: drops them
# and collects what only they reached. Home's record is not told.
private def sxb_thin!(phone : Burl::Database, names : Array(String)) : Nil
  names.each { |name| phone.db.exec "DELETE FROM merkle_roots WHERE name = ?", name }
  phone.merkle.gc!
end

describe "Burl::SyncExchange's delta base" do
  # Predicted: the phone holds Log at 41 and 42 lines. The 40-line
  # version's checkpoints are dated 2099 and the 41-line ones 2098 (a
  # skewed clock, and out of order), so walk order ends on the 40-line
  # version. Log at 43 lines still travels as a delta of the 42-line
  # version, the one sharing the most entries, and the phone stores it
  # as a delta and reads it back whole.
  it "deltas a new version against the held version sharing the most, whatever the roots' times" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work = notes.create(nil, "Work", body: "w1")
      log = notes.create(work.id, "Log", body: (1..40).map { |i| "line #{i}" }.join('\n'))
      home.save
      forty = home.merkle.roots("checkpoint").map(&.name)
      notes.append_body(log.id, "line 41")
      home.save
      forty_one = home.merkle.roots("checkpoint").map(&.name) - forty
      with_scratch_path do |phone_path|
        fork_root = Burl::Fork.write!(home, work.id, phone_path).root
        phone = Burl::Database.open(phone_path)
        begin
          sxb_sync!(home, phone, work.stable_id, [fork_root], "s1")
          notes.append_body(log.id, "line 42")
          home.save
          forty_two = sxb_log_object(sxb_sync!(home, phone, work.stable_id, [fork_root], "s2")).hash
          # Out of order and in the future.
          forty.each { |name| sxb_set_time(home, name, "2099-01-01T00:00:00.000Z") }
          forty_one.each { |name| sxb_set_time(home, name, "2098-01-01T00:00:00.000Z") }
          # The fixture fired: walk order now ends on a 40-line version.
          last = Burl::SyncExchange.versions(home, work.stable_id).last
          forty.should contain(last.name)

          notes.append_body(log.id, "line 43")
          home.save
          # The phone's live tree holds the 42-line version, listed before
          # the 41-line fork, so the version walked last is the older one.
          payload = sxb_sync!(home, phone, work.stable_id, [forty_two, fork_root], "s3")
          object = sxb_log_object(payload)
          object.base.should eq(forty_two)
          object.list.size.should be < 5
          phone.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1",
            hash_bin(object.hash)).as(Int64).should eq(1)
          phone.merkle.edges_of(object.hash).should eq(home.merkle.edges_of(object.hash))
        ensure
          phone.close
        end
      end
    end
  end

  # Predicted: every object's base is one the phone holds before the
  # payload, or one sent earlier in it, so `apply!` can expand each in
  # order. Several versions in one payload, on a first sync.
  it "never names a base the phone lacks or that the payload sends later" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work = notes.create(nil, "Work", body: "w1")
      log = notes.create(work.id, "Log", body: (1..30).map { |i| "line #{i}" }.join('\n'))
      home.save
      4.times do |i|
        notes.append_body(log.id, "more #{i}")
        home.save
      end
      with_scratch_path do |phone_path|
        fork_root = Burl::Fork.write!(home, work.id, phone_path).root
        phone = Burl::Database.open(phone_path)
        begin
          payload = Burl::SyncExchange.down(home, SXB_PEER, work.stable_id, held_roots: [fork_root])
          sent = Set(String).new
          based = 0
          payload.objects.each do |o|
            if base = o.base
              (sent.includes?(base) || !phone.merkle.object_kind(base).nil?).should be_true
              based += 1
            end
            sent << o.hash
          end
          # The fixture fired: several versions went as deltas.
          based.should be >= 3
          Burl::SyncExchange.apply!(phone, payload)
        ensure
          phone.close
        end
      end
    end
  end

  # Predicted: the phone was sent Log at 42 and 43 lines, and its
  # compaction thinned both synced roots and collected their versions.
  # Home's record still names them as delivered, so neither is sent again,
  # and neither is a delta base: the 44-line version travels as a delta of
  # the phone's live 41-line one, and the phone applies it.
  it "never bases a version on one the phone was sent and has since collected" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work, log = sxb_grown(home, notes)
      with_scratch_path do |phone_path|
        fork_root = Burl::Fork.write!(home, work.id, phone_path).root
        phone = Burl::Database.open(phone_path)
        begin
          sent = sxb_send_two!(home, phone, notes, work, log, fork_root)
          sxb_thin!(phone, sent)
          notes.append_body(log.id, "line 44")
          home.save
          payload = Burl::SyncExchange.down(home, SXB_PEER, work.stable_id, held_roots: [fork_root])
          # The fixture fired: the thinned versions are not sent again.
          (payload.versions.map(&.name) & sent).should be_empty
          object = sxb_log_object(payload)
          object.base.should_not be_nil
          phone.merkle.object_kind(object.base.not_nil!).should_not be_nil
          Burl::SyncExchange.apply!(phone, payload)
          phone.merkle.edges_of(object.hash).should eq(home.merkle.edges_of(object.hash))
        ensure
          phone.close
        end
      end
    end
  end

  # Predicted: home reverts to the 43-line checkpoint, whose version the
  # phone collected. The new checkpoint names that version, and it travels
  # again, since the record is not taken as what the phone holds.
  it "sends again a version the phone collected when home returns to it" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      work, log = sxb_grown(home, notes)
      with_scratch_path do |phone_path|
        fork_root = Burl::Fork.write!(home, work.id, phone_path).root
        phone = Burl::Database.open(phone_path)
        begin
          sent = sxb_send_two!(home, phone, notes, work, log, fork_root)
          forty_three = Burl::SyncExchange.versions(home, work.stable_id).find! { |v| v.name == sent.last }.note
          sxb_thin!(phone, sent)
          # The fixture fired: the phone no longer holds the 43-line version.
          phone.merkle.object_kind(forty_three).should be_nil
          Burl::Checkout.revert!(home, sent.last)
          home.save
          payload = Burl::SyncExchange.down(home, SXB_PEER, work.stable_id, held_roots: [fork_root])
          payload.versions.map(&.note).should contain(forty_three)
          Burl::SyncExchange.apply!(phone, payload)
          phone.merkle.edges_of(forty_three).should eq(home.merkle.edges_of(forty_three))
        ensure
          phone.close
        end
      end
    end
  end
end
