require "./spec_helper"
require "./support/app_helpers"
require "../src/burl_ui/*"

# Plan 186 (REVIEW 1532), the first build step: one frame ring that the
# frame views, `FrameLog`'s file and telemetry all read.
private alias Ring = Burl::UI::FrameRing

private def facts(**args) : Ring::Facts
  Ring::Facts.new(**args)
end

describe Burl::UI::FrameRing do
  it "times nothing on the first tick, because an interval needs two" do
    ring = Ring.new
    ring.tick(Time.instant, Time.unix_ms(1_000)).should be_nil
    ring.size.should eq(0)
  end

  it "keeps each frame's interval with what that frame did" do
    ring = Ring.new
    start = Time.instant
    ring.tick(start, Time.unix_ms(1_000))
    ring.close!(facts(drawn: true, forced: true, draw_ms: 4.1, composite_ms: 4.5,
      decoration_ms: 0.66, adopted_version: 42_i64, handoff_note: 7_i64))
    entry = ring.tick(start + 16.milliseconds, Time.unix_ms(1_016)).not_nil!
    entry.frame.should eq(1)
    entry.wall_ms.should eq(1_016)
    entry.interval_ms.should eq(16.0)
    {entry.drawn, entry.forced, entry.draw_ms, entry.composite_ms, entry.decoration_ms}
      .should eq({true, true, 4.1, 4.5, 0.66})
    {entry.adopted_version, entry.handoff_note}.should eq({42_i64, 7_i64})
  end

  it "starts every frame with no facts, so one frame's events never reach the next" do
    ring = Ring.new
    start = Time.instant
    ring.tick(start, Time.unix_ms(0))
    ring.close!(facts(drawn: true, adopted_version: 42_i64))
    ring.tick(start + 16.milliseconds, Time.unix_ms(16))
    entry = ring.tick(start + 32.milliseconds, Time.unix_ms(32)).not_nil!
    {entry.drawn, entry.adopted_version, entry.handoff_note}.should eq({false, nil, nil})
  end

  it "is bounded: past its capacity it drops the oldest frame" do
    ring = Ring.new(4)
    start = Time.instant
    8.times { |i| ring.tick(start + (i * 16).milliseconds, Time.unix_ms(i * 16)) }
    ring.size.should eq(4)
    frames = [] of Int64
    ring.each { |entry| frames << entry.frame }
    frames.should eq([4_i64, 5_i64, 6_i64, 7_i64])
    ring.last?.not_nil!.frame.should eq(7)
  end

  it "holds CAPACITY frames by default, and refuses a ring with no room" do
    Ring.new.capacity.should eq(Ring::CAPACITY)
    expect_raises(ArgumentError) { Ring.new(0) }
  end

  it "writes its columns as 0/1 flags, ms to 3 places, and - for no event" do
    entry = Ring::Entry.new(1_i64, 0_i64, 16.0, true, false, 4.12345, 4.5, 0.0, nil, 7_i64)
    Ring.columns(entry).should eq("1\t0\t4.123\t4.5\t0.0\t-\t7\t0.0\t0.0\t0.0\t0.0\t0.0\t0.0\t0.0\t0.0")
  end

  # Plan 1509: the write phase's 1607 ms on the table's frame could be the
  # body flush, the save or a compaction. Its three parts follow the jobs.
  it "writes the write phase's flush, save and compaction after the five phase times" do
    ring = Ring.new
    start = Time.instant
    ring.tick(start, Time.unix_ms(1_000))
    ring.close!(facts(write_ms: 1_607.5, flush_ms: 2.25, save_ms: 0.0, compact_ms: 1_604.75))
    entry = ring.tick(start + 1612.milliseconds, Time.unix_ms(2_612)).not_nil!
    {entry.flush_ms, entry.save_ms, entry.compact_ms}.should eq({2.25, 0.0, 1_604.75})
    columns = Ring.columns(entry).split('\t')
    columns.size.should eq(15)
    columns[9].should eq("1607.5") # the write, the parent
    columns[12, 3].should eq(["2.25", "0.0", "1604.75"])
  end

  # Plan 1509: a 1.65 s frame with 2 ms of draw said only "not drawing".
  # The five phase times say which phase it was, after the first seven
  # columns, which stay where every reader expects them.
  it "keeps a frame's phase times with it and writes them after the note id" do
    ring = Ring.new
    start = Time.instant
    ring.tick(start, Time.unix_ms(1_000))
    ring.close!(facts(drawn: true, draw_ms: 2.0, composite_ms: 4.4, handoff_note: 9_i64,
      update_ms: 1_610.25, refresh_ms: 3.5, write_ms: 0.125, yield_ms: 0.0626, jobs_ms: 1.0))
    entry = ring.tick(start + 1652.milliseconds, Time.unix_ms(2_652)).not_nil!
    {entry.update_ms, entry.refresh_ms, entry.write_ms, entry.yield_ms, entry.jobs_ms}
      .should eq({1_610.25, 3.5, 0.125, 0.0626, 1.0})
    columns = Ring.columns(entry).split('\t')
    columns[0, 7].should eq(["1", "0", "2.0", "4.4", "0.0", "-", "9"])
    columns[7, 5].should eq(["1610.25", "3.5", "0.125", "0.063", "1.0"])
  end

  it "starts every frame's phase times at zero, like its other facts" do
    ring = Ring.new
    start = Time.instant
    ring.tick(start, Time.unix_ms(0))
    ring.close!(facts(update_ms: 900.0, yield_ms: 5.0))
    ring.tick(start + 16.milliseconds, Time.unix_ms(16))
    entry = ring.tick(start + 32.milliseconds, Time.unix_ms(32)).not_nil!
    {entry.update_ms, entry.yield_ms}.should eq({0.0, 0.0})
  end

  # The loop's close and tick, as `App#frame_ring_tick!` runs them with no
  # `BURL_UI_FRAME_LOG`: the phase times are read from `FrameTrace`'s
  # fixed array and copied into structs, so once the ring is full a frame
  # allocates nothing (burl-coordinator: the phase columns must cost
  # nothing measurable with logging off). The positive control is the
  # same loop building the log's columns, which allocates every frame.
  it "allocates nothing per frame once full, phase times and all, when nothing logs" do
    ring = Ring.new(8)
    trace = Burl::UI::FrameTrace.new
    start = Time.instant
    frame = ->(i : Int32, columns : Bool) do
      trace.add(Burl::UI::FrameTrace::Phase::Update, 1.millisecond)
      trace.add(Burl::UI::FrameTrace::Phase::Yield, 1.microsecond)
      ring.close!(facts(drawn: true, draw_ms: trace.ms_of(Burl::UI::FrameTrace::Phase::Draw),
        update_ms: trace.ms_of(Burl::UI::FrameTrace::Phase::Update),
        refresh_ms: trace.ms_of(Burl::UI::FrameTrace::Phase::RefreshFromDatabase),
        write_ms: trace.ms_of(Burl::UI::FrameTrace::Phase::WriteToDatabase),
        yield_ms: trace.ms_of(Burl::UI::FrameTrace::Phase::Yield),
        jobs_ms: trace.ms_of(Burl::UI::FrameTrace::Phase::Jobs)))
      entry = ring.tick(start + (i * 16).milliseconds, Time.unix_ms(i * 16))
      entry.try { |e| Ring.columns(e) } if columns
      nil
    end
    20.times { |i| frame.call(i, false) } # fill the ring, and warm up
    before = GC.stats.total_bytes
    10_000.times { |i| frame.call(20 + i, false) }
    (GC.stats.total_bytes - before).should eq(0)

    before = GC.stats.total_bytes
    1_000.times { |i| frame.call(10_020 + i, true) }
    (GC.stats.total_bytes - before).should be > 0
  end
end

describe "Burl::UI::FrameLog with the ring's columns" do
  # The four columns that frame-stall.sh and plan 1509's perf/ui.sh and
  # pickup-match.pl parse must not move by a byte. This is frame_log_spec's
  # own literal, with the ring's columns appended to each line.
  it "writes today's four columns unchanged, then a tab and the ring's columns" do
    io = IO::Memory.new
    log = Burl::UI::FrameLog.new(io)
    start = Time.instant
    log.tick(Time.unix_ms(1_000), start, 7_i64, extra: "never written: first tick")
    log.tick(Time.unix_ms(1_016), start + 16.milliseconds, 7_i64, extra: "A")
    log.tick(Time.unix_ms(4_016), start + 3016.5.milliseconds, 9_i64, extra: "B")
    today = "1\t1016\t16.0\t7\n2\t4016\t3000.5\t9\n"
    io.to_s.should eq(today.lines.zip(["A", "B"]).map { |(line, x)| "#{line}\t#{x}\n" }.join)
    io.to_s.lines.map { |l| l.split('\t')[0, 4].join('\t') }.join('\n').should eq(today.chomp)
  end

  it "takes the ring's clock readings, so the file and the ring hold one interval" do
    io = IO::Memory.new
    log = Burl::UI::FrameLog.new(io)
    ring = Ring.new
    start = Time.instant
    {0.0, 16.6667, 3016.5}.each do |offset|
      now = start + offset.milliseconds
      wall = Time.unix_ms(1_000 + offset.to_i)
      entry = ring.tick(now, wall)
      log.tick(wall, now, 7_i64, extra: entry.try { |e| Ring.columns(e) })
    end
    written = io.to_s.lines.map { |l| l.split('\t')[2] }
    kept = [] of String
    ring.each { |e| kept << e.interval_ms.round(3).to_s }
    written.should eq(kept)
  end
end

describe "Burl::UI::App's frame events" do
  it "carries no event on a frame where nothing happened (no-change control)" do
    with_frame_app do |app, _db|
      app.take_frame_events.should eq({nil, nil})
      3.times { app.spec_detect_external_change! }
      app.take_frame_events.should eq({nil, nil})
    end
  end

  it "marks the frame that adopts another writer's change, with its data_version" do
    with_frame_app do |app, db|
      app.spec_detect_external_change!
      app.take_frame_events.should eq({nil, nil})
      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).create(nil, "from elsewhere", "written by another connection")
      ensure
        other.close
      end
      app.spec_detect_external_change!
      adopted, handed = app.take_frame_events
      adopted.should_not be_nil
      adopted.should eq(app.spec_db_data_version)
      handed.should be_nil
      # Taken once: the next frame carries nothing.
      app.take_frame_events.should eq({nil, nil})
    end
  end

  it "marks a hand-off open with the note the body then shows, and clears it once read" do
    with_frame_app(seed: ["First", "Handed"]) do |app, db|
      note = Burl::Notes.new(db.db).all.find! { |n| n.title == "Handed" }
      app.spec_body_note_id.should_not eq(note.id) # the fixture: not shown yet
      app.follow_handoff_link!("burl://note/#{note.stable_id}").should be_true
      adopted, handed = app.take_frame_events
      adopted.should be_nil
      handed.should eq(note.id)
      app.take_frame_events.should eq({nil, nil})
    end
  end

  # burl-support's break pass: follow_burl_link! answers true for a link to
  # the note already shown, which opens nothing, so it must not count as one.
  it "marks nothing for a hand-off to the note already shown (no-change control)" do
    with_frame_app(seed: ["First", "Handed"]) do |app, db|
      note = Burl::Notes.new(db.db).all.find! { |n| n.title == "Handed" }
      app.follow_handoff_link!("burl://note/#{note.stable_id}").should be_true
      app.take_frame_events.should eq({nil, note.id}) # the fixture: it is shown now
      app.follow_handoff_link!("burl://note/#{note.stable_id}").should be_true
      app.take_frame_events.should eq({nil, nil})
    end
  end

  # Plan 1509, the dirty switch: ui.cr calls the hand-off's follow before
  # `#update`, outside every phase, so a switch with the editor dirty
  # logged its commit as unaccounted time. It is timed as `Update` now.
  it "times a hand-off's follow, the commit of a dirty editor included, as one run of update" do
    with_frame_app(seed: ["First", "Handed"]) do |app, db|
      notes = Burl::Notes.new(db.db)
      first = notes.all.find! { |n| n.title == "First" }
      handed = notes.all.find! { |n| n.title == "Handed" }
      app.follow_burl_link!("burl://note/#{first.stable_id}").should be_true
      app.spec_body_note_id.should eq(first.id) # the fixture: First is shown
      app.spec_step("edit-body")
      app.spec_step("type:typed before the switch")
      notes.find(first.id).not_nil!.body.should_not contain("typed before the switch") # not yet committed

      app.frame_trace.begin_frame!(1_i64)
      app.follow_handoff_link!("burl://note/#{handed.stable_id}").should be_true
      attributes = Burl::OTel::Attributes.new
      app.frame_trace.describe(attributes, 1.second)
      # The commit happened inside the timed call, and the call was timed.
      notes.find(first.id).not_nil!.body.should contain("typed before the switch")
      attributes["burl.ui.frame.update_runs"].should eq(1)
      app.frame_trace.ms_of(Burl::UI::FrameTrace::Phase::Update).should be > 0.0
    end
  end

  it "times no update on a frame with no hand-off (no-change control)" do
    with_frame_app(seed: ["First"]) do |app, _db|
      app.frame_trace.begin_frame!(1_i64)
      attributes = Burl::OTel::Attributes.new
      app.frame_trace.describe(attributes, 1.second)
      attributes["burl.ui.frame.update_runs"]?.should be_nil
    end
  end
end

class Burl::UI::App
  def spec_body_note_id : Int64?
    @body_note_id
  end

  def spec_db_data_version : Int64
    @db_data_version
  end
end

private def with_frame_app(seed : Array(String) = [] of String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        seed.each { |title| notes.create(nil, title, "seeded") }
        db.save
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db), db
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the frame ring's per-frame facts" do
  it "reports a forced redraw once, then clears it (AnimationGate#take_forced_frame?)" do
    gate = Burl::UI::AnimationGate.new
    gate.take_forced_frame?.should be_false
    gate.forced!
    gate.take_forced_frame?.should be_true
    gate.take_forced_frame?.should be_false
  end

  it "reads a frame whose verdict was asked and that drew nothing as not drawn" do
    with_frame_app do |app, _db|
      composite = Burl::UI::Composite.new(false)
      composite.spec_count_redraw! # an earlier frame redrew
      composite.drew_last_frame?.should be_true
      composite.idle?(app) # this frame's verdict; then nothing draws
      composite.drew_last_frame?.should be_false
    end
  end

  it "writes, through App#frame_ring_tick!, a nineteen-field line carrying the frame's event and phase times" do
    with_frame_app do |app, _db|
      io = IO::Memory.new
      log = Burl::UI::FrameLog.new(io)
      composite = Burl::UI::Composite.new(false)
      app.frame_ring_tick!(log, composite)
      io.to_s.should eq("") # the first pass has no frame behind it
      app.mark_external_adoption!(9_i64)
      app.animation_gate.forced!
      # A distinct time in every phase, so each column is shown to carry its
      # own phase: five near-identical lines map phase to field, and two
      # swapped would otherwise pass (burl-support2).
      trace = app.frame_trace
      trace.add(:update, 7.milliseconds)
      trace.add(:refresh_from_database, 2.milliseconds)
      trace.add(:write_to_database, 50.milliseconds)
      trace.add(:yield, 5.milliseconds)
      trace.add(:jobs, 11.milliseconds)
      trace.add(:flush, 13.milliseconds)
      trace.add(:save, 17.milliseconds)
      trace.add(:compact, 19.milliseconds)
      app.frame_ring_tick!(log, composite)
      fields = io.to_s.chomp.split('\t')
      # Eleven as before, then the five phase times and the write's three
      # parts (plan 1509), which leave the first eleven where every reader
      # expects them.
      fields.size.should eq(19)
      fields[5].should eq("1")  # forced
      fields[9].should eq("9")  # adopted data_version
      fields[10].should eq("-") # no hand-off
      # update, refresh, write, yield, jobs, flush, save, compact
      fields[11, 8].should eq(["7.0", "2.0", "50.0", "5.0", "11.0", "13.0", "17.0", "19.0"])
      app.frame_ring.last?.not_nil!.adopted_version.should eq(9)
      app.frame_ring_tick!(log, composite)
      io.to_s.lines.last.split('\t')[9].should eq("-") # taken once
    end
  end
end

class Burl::UI::Composite
  # Stands in for `#frame`'s redraw, which needs a GL context.
  def spec_count_redraw! : Nil
    @redraws += 1
  end
end
