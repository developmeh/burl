require "./spec_helper"
require "./support/drain_canon"
require "../src/burl/phone_engine"
require "../src/burl/mcp"

# Plan 2184 RECORDS-5 (ADR-0069, records decided R1): remarks, the
# `annotations` table, are reached through `Annotations`, the class that
# owns it, never by table name from the code that uses them.
#
# `merkle.cr` keeps its SQL, as the interface's implementation does.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/remarks_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, and the answers the readers give. Helpers are prefixed `rmv_`,
# since every backend spec shares one binary.

# The files that named `annotations` on the base, as compiled.
RMV_SOURCES = {
  "checkout.cr"      => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "fork.cr"          => {{ read_file("#{__DIR__}/../src/burl/fork.cr") }},
  "fork_fresh.cr"    => {{ read_file("#{__DIR__}/../src/burl/fork_fresh.cr") }},
  "import.cr"        => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
  "mcp/tools.cr"     => {{ read_file("#{__DIR__}/../src/burl/mcp/tools.cr") }},
  "phone_engine.cr"  => {{ read_file("#{__DIR__}/../src/burl/phone_engine.cr") }},
  "sync_exchange.cr" => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
}

RMV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?annotations\b/

private RMV_BASELINE = "#{__DIR__}/fixtures/remarks_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private RMV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def rmv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = RMV_PINNED_DEVICE
  begin
    yield
  ensure
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# Each write that names a checkpoint waits for the next millisecond, as
# sync_by_verbs_spec's `sbv_tick` says why.
private def rmv_tick : Nil
  sleep 2.milliseconds
end

private def rmv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def rmv_line(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(rmv_note(db, title).id)[index].stable_id
end

private def rmv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

private def rmv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["RMV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(RMV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

# Home's note "Review" with three remarks: one live, one whose line was
# then deleted (retired), one removed. And a note with none.
private def rmv_home(&)
  rmv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      review = notes.create(nil, "Review", body: "zero\none\ntwo")
      rmv_tick
      notes.create(nil, "Other", body: "kept home")
      rmv_tick
      remarks = Burl::Annotations.new(home.db)
      remarks.annotate(review.id, rmv_line(home, "Review", 0), "live remark", at: "2026-12-06T10:00:00.000Z")
      rmv_tick
      remarks.annotate(review.id, rmv_line(home, "Review", 1), "retired remark", at: "2026-12-06T10:00:01.000Z")
      rmv_tick
      gone = remarks.annotate(review.id, rmv_line(home, "Review", 2), "removed remark", at: "2026-12-06T10:00:02.000Z")
      rmv_tick
      remarks.remove(gone.stable_id, "2026-12-06T10:00:03.000Z")
      rmv_tick
      notes.set_body(review.id, "zero\ntwo")
      rmv_tick
      home.save
      yield home
    end
  end
end

describe "remarks reached through Annotations (plan 2184, RECORDS-5)" do
  it "names annotations nowhere outside Annotations" do
    touches = {} of String => Array(String)
    RMV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ RMV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A fork carries the note's live and retired remarks, not the removed
  # one; read back, its digest covers them. The phone's count of remarks
  # waiting to go home reads the fork's file, before a baseline and after.
  it "round-trips a fork's remarks, its digest, and what waits to go home" do
    rmv_home do |home|
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, rmv_note(home, "Review").id, fork_path)
        answers = [] of {String, String}
        fork = Burl::Database.open(fork_path)
        begin
          answers << {"matches-home", (Burl::Fork::Fresh.of_copy(fork) == Burl::Fork::Fresh.of_home(home, rmv_note(home, "Review").id)).to_s}
          remarks = Burl::Annotations.new(fork.db)
          remarks.annotate(rmv_note(fork, "Review").id, rmv_line(fork, "Review", 1), "from the phone",
            at: "2026-12-06T11:00:00.000Z")
          fork.save
          rmv_baseline("fork", fork, "fork", answers)
        ensure
          fork.close
        end
        waiting = [] of {String, String}
        waiting << {"unsent", Burl::PhoneEngine.unsent_remarks(fork_path).map(&.text).inspect}
        waiting << {"last", Burl::PhoneEngine.last_remark(fork_path).to_s}
        Burl::PhoneEngine.confirm_remarks!(fork_path, Burl::PhoneEngine.last_remark(fork_path) - 1)
        waiting << {"unsent-after", Burl::PhoneEngine.unsent_remarks(fork_path).map(&.text).inspect}
        rmv_baseline("waiting", home, "home", waiting)
      end
    end
  end

  # A copy adds a remark and removes one of home's; the drain merges both
  # into home. A revert to the tree before the drain takes the drained
  # remarks back out.
  it "round-trips a drain of remarks and its revert" do
    rmv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        rmv_open(copy_path) do |copy|
          remarks = Burl::Annotations.new(copy.db)
          remarks.annotate(rmv_note(copy, "Review").id, rmv_line(copy, "Review", 1), "from the copy",
            at: "2026-12-06T12:00:00.000Z")
          live = remarks.of_note(rmv_note(copy, "Review").stable_id).find! { |a| a.text == "live remark" }
          remarks.remove(live.stable_id, "2026-12-06T12:00:01.000Z")
        end
        result = home.import_from!(copy_path)
        rmv_baseline("drain", home, "home")
        retained = home.merkle.roots("history").find! { |r| r.reason == "import #{result.import_id.not_nil!}" }
        home.revert_to!(retained.name)
        rmv_baseline("drain-revert", home, "home")
      end
    end
  end

  # A phone pulled from home: a remark home retires afterwards arrives
  # retired on the phone with the pull.
  it "round-trips a pull's retired remarks" do
    rmv_home do |home|
      review = rmv_note(home, "Review")
      with_scratch_path do |phone_path|
        Burl::Fork.write!(home, review.id, phone_path)
        phone = Burl::Database.open(phone_path)
        begin
          Burl::Notes.new(home.db).set_body(review.id, "two")
          rmv_tick
          home.save
          with_scratch_path do |fresh_path|
            result = Burl::Fork.write!(home, review.id, fresh_path)
            fresh = Burl::Database.open(fresh_path)
            begin
              payload = Burl::SyncExchange.down(home, "SHA256:phone", review.stable_id,
                held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
              Burl::SyncExchange.apply!(phone, payload)
              Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| raise "no bytes asked for, got #{hash}" }
            ensure
              fresh.close
            end
          end
          # `retired_at` is a clock column, which the digests leave out, so
          # which remarks are retired is answered here, and whether each
          # retired one carries home's time: the phone would retire it
          # itself when the pull took its line, at a time of its own.
          home_at = Burl::Annotations.new(home.db).of_note(review.stable_id).to_h { |a| {a.stable_id, a.retired_at} }
          retired = Burl::Annotations.new(phone.db).of_note(review.stable_id).map do |a|
            "#{a.text}: #{a.retired? ? "retired" : "live"}#{a.retired? && a.retired_at == home_at[a.stable_id]? ? " at home's time" : ""}"
          end.sort
          rmv_baseline("pull", phone, "phone", [{"retired", retired.inspect}])
        ensure
          phone.close
        end
      end
    end
  end
end
