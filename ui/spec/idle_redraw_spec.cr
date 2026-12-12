require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/draw_stub"

# Plan 1509 IDLECPU: an idle window draws nothing. These are the wake
# reasons, one example each, plus the rules that decide a quiet pass.

# A clock a spec moves by hand.
private class IdcClock
  getter now : Time::Instant = Time.instant

  def advance(seconds : Float64) : Nil
    @now += seconds.seconds
  end

  def source : -> Time::Instant
    -> { @now }
  end
end

class Burl::UI::App
  def idc_say!(text : String) : Nil
    say_status!(text)
  end

  def idc_link_status_text : String?
    link_status_text
  end

  def idc_serve_notice!(text : String) : Nil
    serve_notice!(text)
  end

  def idc_serve_notice_text : String?
    serve_notice_text
  end

  def idc_spans_unreadable! : Nil
    note_spans_unreadable!
  end

  def idc_spans_unreadable_text : String?
    spans_unreadable_text
  end

  def idc_torn_since!(at : Float64) : Nil
    @torn_read_since = at
  end

  def idc_unreadable_text : String?
    unreadable_text
  end

  def idc_tracing_line!(line : String?) : Nil
    note_tracing_line!(line)
  end

  def idc_question_notice!(why : String) : Nil
    question_notice!(why)
  end

  def idc_question_notice_text : String?
    question_notice_text
  end

  def idc_open_recipe!(id : Int64, body : String) : Nil
    @body_note_id = id
    @body_editor = RaylibWidgets::TextEditor.new(body)
  end

  def idc_pull_stage!(stage : String) : Nil
    @pull_stage = stage
  end

  def idc_frame_view!(width : Int32) : Nil
    @frame_view_shown = true
    @body_pane_width = width
  end

  def idc_pair_answer!(status : String) : Nil
    @pair_answer = Burl::Serve::Client::PairAnswer.new(status, nil)
  end

  def idc_person_answer!(status : String) : Nil
    @person_answer = status
  end

  def idc_serve_host!(host : Burl::Serve::Host) : Nil
    @serve_host = host
  end

  def idc_notice_serve_requests! : Nil
    notice_serve_requests!
  end

  def idc_history_items : Array(Burl::NoteHistory::Item)
    history_items
  end

  def idc_serve! : Nil
    host = Burl::Serve::Host.new(@db, log: nil)
    host.bind("127.0.0.1", 0)
    @serve_host = host
  end

  def idc_serving_status_text : String?
    serving_status_text
  end

  def idc_stop_serving! : Nil
    stop_serving!
  end

  def idc_updates_day! : Nil
    pick_updates_window!(Burl::Updates::Window::Day)
  end
end

private def with_idc_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        app = Burl::UI::App.new(notes, db)
        yield app, notes, db
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A pass with nothing drawn since: the deadlines a redraw stated stay, and
# the async hint is clear.
private def idc_settled(app : Burl::UI::App) : Nil
  app.begin_redraw_due!
end

describe "Composite.reason (plan 1509 IDLECPU, NOTARGET)" do
  it "redraws nothing when nothing asks" do
    Burl::UI::Composite.reason(false, false, false, false, false, false, false, false).should be_nil
  end

  it "puts a redraw down to the most trusted reason that holds" do
    Burl::UI::Composite.reason(true, true, true, true, true, true, true, true).should eq(Burl::UI::Composite::Reason::Input)
    Burl::UI::Composite.reason(false, true, true, true, true, true, true, true).should eq(Burl::UI::Composite::Reason::Hint)
    Burl::UI::Composite.reason(false, false, true, true, true, true, true, true).should eq(Burl::UI::Composite::Reason::Grace)
    Burl::UI::Composite.reason(false, false, false, true, true, true, true, true).should eq(Burl::UI::Composite::Reason::Due)
    Burl::UI::Composite.reason(false, false, false, false, true, true, true, true).should eq(Burl::UI::Composite::Reason::Expose)
    Burl::UI::Composite.reason(false, false, false, false, false, true, true, true).should eq(Burl::UI::Composite::Reason::Floor)
    Burl::UI::Composite.reason(false, false, false, false, false, false, true, true).should eq(Burl::UI::Composite::Reason::Animation)
  end

  # Plan 1509 NOTARGET: with no off-screen frame to re-present, a window
  # the window system uncovered is drawn again.
  it "redraws after an expose, with nothing else asking" do
    Burl::UI::Composite.reason(false, false, false, false, true, false, false, false)
      .should eq(Burl::UI::Composite::Reason::Expose)
  end

  # Plan 1509 NOTARGET: a scripted run's photographed frame is always a
  # fresh draw, so a golden shows its own frame's state. Fails if Shot is
  # removed, or put ahead of the animation gate's own redraw.
  it "draws a scripted run's photographed frame, after the animation's claim" do
    Burl::UI::Composite.reason(false, false, false, false, false, false, false, true)
      .should eq(Burl::UI::Composite::Reason::Shot)
    Burl::UI::Composite.reason(false, false, false, false, false, false, true, true)
      .should eq(Burl::UI::Composite::Reason::Animation)
  end

  it "keeps a floor of a minute, a safety net rather than a schedule" do
    Burl::UI::Composite::FLOOR_SECONDS.should eq(60.0) unless ENV["BURL_UI_COMPOSITE_FLOOR"]?
  end

  it "counts a change of focus, but not the first frame's" do
    Burl::UI::Composite.focus_changed?(nil, true).should be_false
    Burl::UI::Composite.focus_changed?(true, true).should be_false
    Burl::UI::Composite.focus_changed?(true, false).should be_true
    Burl::UI::Composite.focus_changed?(false, true).should be_true
  end
end

describe "Composite.quiet? (plan 1509 IDLECPU, NOTARGET)" do
  it "skips the frame when there is nothing to draw" do
    Burl::UI::Composite.quiet?(true, true).should be_true
    Burl::UI::Composite.new(true).quiet?(true).should be_true
  end

  it "is never quiet with the gate off, or when there is something to draw" do
    Burl::UI::Composite.quiet?(true, false).should be_false
    Burl::UI::Composite.quiet?(false, true).should be_false
  end

  it "keeps an expose owed until a frame is drawn" do
    Burl::UI::Exposure.presented!
    Burl::UI::Exposure.exposed!
    Burl::UI::Exposure.pending?.should be_true
    Burl::UI::Exposure.presented!
    Burl::UI::Exposure.pending?.should be_false
  end

  it "registers no refresh callback without a window, and says so" do
    Burl::UI::Exposure.register!.should be_false
    Burl::UI::Exposure.registered?.should be_false
  end
end

describe "Pacer#frame_time (plan 1509 IDLECPU)" do
  it "naps what is left of one frame at the current rate, never less than nothing" do
    with_test_dir do |dir|
      previous = ENV["BURL_UI_SETTINGS"]?
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        pacer = Burl::UI::Pacer.new(Burl::UI::Settings.load)
        pacer.frame_time.should eq((1.0 / Burl::UI::Pacer::ACTIVE_FPS).seconds)
        start = Time.instant
        pacer.quiet_nap(start, start).should eq(pacer.frame_time)
        pacer.quiet_nap(start, start + 6.milliseconds).should eq(pacer.frame_time - 6.milliseconds)
        pacer.quiet_nap(start, start + 40.milliseconds).should eq(Time::Span.zero)
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

describe "the frame clock (plan 1509 IDLECPU)" do
  it "steps by the wall clock, zero on the first pass" do
    clock = IdcClock.new
    frame_clock = Burl::UI::FrameClock.new(clock.source)
    frame_clock.tick.should eq(0.0)
    clock.advance(0.25)
    frame_clock.tick.should be_close(0.25, 1e-9)
  end

  # Fails on the clock it replaces: `Raylib.get_frame_time` stands still
  # while a pass skips the frame, so the quiet seconds below were counted
  # as nothing (no window: raylib's frame time is 0) and then, in a real
  # window, again in full by the first drawn frame.
  it "counts a long quiet gap once, and a drawn frame after it by its own length" do
    next if Burl::UI::App::FRAME_TIME_OVERRIDE
    with_idc_app do |app, _notes, _db|
      clock = IdcClock.new
      app.frame_clock = Burl::UI::FrameClock.new(clock.source)
      app.advance_clock!
      start = app.elapsed
      # Thirty seconds of quiet passes at 15 a second.
      450.times do
        clock.advance(1.0 / 15)
        app.advance_clock!
      end
      (app.elapsed - start).should be_close(30.0, 1e-6)
      # Then one drawn frame of 1/60 s.
      clock.advance(1.0 / 60)
      app.advance_clock!
      (app.elapsed - start).should be_close(30.0 + 1.0 / 60, 1e-6)
    end
  end
end

describe "App#redraw_by (plan 1509 IDLECPU)" do
  it "keeps the earliest deadline, is due once reached, and is cleared by a redraw" do
    with_idc_app do |app, _notes, _db|
      app.redraw_due?.should be_false
      app.redraw_by(app.elapsed + 5.0)
      app.redraw_by(app.elapsed + 2.0)
      app.redraw_by(app.elapsed + 9.0)
      app.redraw_due_at.should eq(app.elapsed + 2.0)
      app.redraw_due?.should be_false
      app.redraw_by(app.elapsed)
      app.redraw_due?.should be_true
      idc_settled(app)
      app.redraw_due?.should be_false
      app.redraw_due_at.should be_nil
    end
  end

  it "counts a frame deadline in loop passes" do
    with_idc_app do |app, _notes, _db|
      app.redraw_at_frame(app.frame + 1)
      app.redraw_due?.should be_false
      app.advance_clock!
      app.redraw_due?.should be_true
    end
  end

  it "aims a countdown at the wall clock's next second and a schedule at its next minute" do
    at = Time.unix_ms(1_765_000_000_250)
    Burl::UI::App.seconds_to_next(at, 1).should be_close(0.75, 1e-6)
    Burl::UI::App.seconds_to_next(at, 60).should be_close(60.0 - (1_765_000_000.25 % 60), 1e-6)
    Burl::UI::App.seconds_to_next(Time.unix(1_765_000_020), 60).should eq(60.0)
  end

  it "aims a today at the next local midnight" do
    noon = Time.local(2026, 12, 11, 12, 0, 0)
    Burl::UI::App.seconds_to_midnight(noon).should eq(12.0 * 3600)
  end
end

describe "async changes (plan 1509 IDLECPU)" do
  it "hints a redraw until one starts, and not before anything changed" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.async_repaint_hint?.should be_false
      app.async_changed!
      app.repaint_hint?.should be_true
      idc_settled(app)
      app.async_repaint_hint?.should be_false
    end
  end

  it "hints after a job lands, and not on a pass where none did" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.apply_finished_jobs!(drain: true)
      app.async_repaint_hint?.should be_false
      app.jobs.submit("idc") { -> { nil } }
      app.apply_finished_jobs!(drain: true)
      app.async_repaint_hint?.should be_true
    end
  end

  it "hints when the pair poll answers, and not without an answer" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.update_pair!
      app.async_repaint_hint?.should be_false
      app.idc_pair_answer!("expired")
      app.update_pair!
      app.async_repaint_hint?.should be_true
    end
  end

  it "hints when the person poll answers, and not without an answer" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.update_person_pair!
      app.async_repaint_hint?.should be_false
      app.idc_person_answer!("accepted")
      app.update_person_pair!
      app.async_repaint_hint?.should be_true
    end
  end

  it "hints when the Serve host answered a request, and not on a pass where it did not" do
    with_idc_app do |app, _notes, db|
      host = Burl::Serve::Host.new(db, log: nil)
      app.idc_serve_host!(host)
      app.idc_notice_serve_requests!
      idc_settled(app)
      app.idc_notice_serve_requests!
      app.async_repaint_hint?.should be_false
      response = HTTP::Server::Response.new(IO::Memory.new)
      host.call(HTTP::Server::Context.new(HTTP::Request.new("GET", "/no-such-route"), response))
      host.handled.should eq(1)
      app.idc_notice_serve_requests!
      app.async_repaint_hint?.should be_true
    end
  end

  it "hints when the tracing line comes and when it goes, and not when it stays" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.idc_tracing_line!(nil)
      app.async_repaint_hint?.should be_false
      app.idc_tracing_line!("tracing: could not reach the collector")
      app.async_repaint_hint?.should be_true
      idc_settled(app)
      app.idc_tracing_line!("tracing: could not reach the collector")
      app.async_repaint_hint?.should be_false
      app.idc_tracing_line!(nil)
      app.async_repaint_hint?.should be_true
    end
  end
end

describe "clock-driven pictures name their moment (plan 1509 IDLECPU)" do
  it "a status line: hinted when said, due on the frame it goes" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.idc_say!("linked 3 notes")
      app.async_repaint_hint?.should be_true
      idc_settled(app)
      app.idc_link_status_text.should eq("linked 3 notes")
      app.redraw_due_frame.should eq(app.frame + Burl::UI::App::LINK_STATUS_FRAMES)
    end
  end

  it "a serve notice: hinted when said, due on the frame it goes" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.idc_serve_notice!("stopped serving")
      app.async_repaint_hint?.should be_true
      idc_settled(app)
      app.idc_serve_notice_text.should eq("stopped serving")
      app.redraw_due_frame.should eq(app.frame + Burl::UI::App::SERVE_NOTICE_FRAMES)
    end
  end

  it "the spans-unreadable line: hinted when raised, due on the frame it goes, nothing when absent" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.idc_spans_unreadable_text.should be_nil
      app.redraw_due_frame.should be_nil
      app.idc_spans_unreadable!
      app.async_repaint_hint?.should be_true
      app.idc_spans_unreadable_text.should_not be_nil
      app.redraw_due_frame.should eq(app.frame + Burl::UI::App::LINK_STATUS_FRAMES)
    end
  end

  it "the torn-read notice: due on the second it appears, nothing once it shows" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.idc_torn_since!(app.elapsed)
      app.idc_unreadable_text.should be_nil
      app.redraw_due_at.should eq(app.elapsed + Burl::UI::App::TORN_READ_SECONDS_BEFORE_NOTICE)
      idc_settled(app)
      app.idc_torn_since!(app.elapsed - 10.0)
      app.idc_unreadable_text.should_not be_nil
      app.redraw_due_at.should be_nil
    end
  end

  it "the question notice: due on the frame it goes" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.idc_question_notice!("not sent")
      app.idc_question_notice_text.should_not be_nil
      app.redraw_due_frame.should eq(app.frame + Burl::UI::App::EXTERNAL_CHANGE_FRAMES)
    end
  end

  it "the read-only flash: due when it ends, nothing once it has" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.note_read_only_refusal!
      app.read_only_flashing?.should be_true
      app.redraw_due_at.should eq(app.elapsed + Burl::UI::App::READ_ONLY_FLASH_SECONDS)
    end
  end

  it "a recipe's schedule line: due at the next minute, nothing for a note without one" do
    with_idc_app do |app, notes, _db|
      plain = notes.create(nil, "Plain", "Recipe: R\n  Archive [[A]]", format: "recipe")
      app.idc_open_recipe!(plain.id, plain.body)
      idc_settled(app)
      app.recipe_schedule_status.should be_nil
      app.redraw_due_at.should be_nil
      body = "Recipe: R\n  Schedule: every day at 07:00\n  Archive [[A]]"
      note = notes.create(nil, "Daily", body, format: "recipe")
      app.idc_open_recipe!(note.id, body)
      app.recipe_schedule_status.should_not be_nil
      due = app.redraw_due_at.not_nil!
      (due - app.elapsed).should be > 0.0
      (due - app.elapsed).should be <= 60.0
    end
  end

  it "the history pane: due at the next local midnight" do
    with_idc_app do |app, notes, _db|
      note = notes.create(nil, "Kept", "a line", format: "markdown")
      app.idc_open_recipe!(note.id, "a line")
      idc_settled(app)
      app.idc_history_items
      due = app.redraw_due_at.not_nil!
      (due - app.elapsed).should be_close(Burl::UI::App.seconds_to_midnight(app.history_now), 1.0)
    end
  end

  it "a fetch in progress: twice a second, and nothing once it is not" do
    with_idc_app do |app, _notes, _db|
      app.idc_pull_stage!("fetching")
      idc_settled(app)
      app.redraw_due_at.should eq(app.elapsed + Burl::UI::App::STANDING_REDRAW_SECONDS)
      app.idc_pull_stage!("ask")
      idc_settled(app)
      app.redraw_due_at.should be_nil
    end
  end

  it "the frame view: once a second while it shows, a known cost" do
    with_idc_app do |app, _notes, _db|
      app.idc_frame_view!(2000)
      idc_settled(app)
      app.redraw_due_at.should eq(app.elapsed + 1.0)
    end
  end
end

describe "clock-driven pictures that need a host or a panel (plan 1509 IDLECPU)" do
  it "the serve countdown: due at the wall clock's next second while serving" do
    with_idc_app do |app, _notes, _db|
      next if Burl::UI::App::CLOCK_OVERRIDE
      app.idc_serve!
      begin
        idc_settled(app)
        app.idc_serving_status_text.should_not be_nil
        due = app.redraw_due_at.not_nil!
        (due - app.elapsed).should be > 0.0
        (due - app.elapsed).should be <= 1.0
      ensure
        app.idc_stop_serving!
      end
      idc_settled(app)
      app.idc_serving_status_text.should be_nil
      app.redraw_due_at.should be_nil
    end
  end

  it "a machine's last synced line: due at the next local midnight" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.pair_synced_detail(Time.local).should start_with("linked . last synced")
      due = app.redraw_due_at.not_nil!
      (due - app.elapsed).should be_close(Burl::UI::App.seconds_to_midnight(Time.local), 1.0)
    end
  end

  it "the updates refresh: hinted when the minute's refresh runs, not before" do
    with_idc_app do |app, _notes, _db|
      app.open_updates!
      # A rolling window: the last 24 hours moves, so it refreshes.
      app.idc_updates_day!
      idc_settled(app)
      app.script_updates_wait!(30.0)
      app.async_repaint_hint?.should be_false
      app.script_updates_wait!(31.0)
      app.async_repaint_hint?.should be_true
    end
  end
end

describe "links handed in from outside (plan 1509 IDLECPU)" do
  it "a burl:// link from another process: hinted when it arrives, not before" do
    with_idc_app do |app, notes, _db|
      note = notes.create(nil, "Target", "a line", format: "markdown")
      idc_settled(app)
      app.async_repaint_hint?.should be_false
      app.follow_handoff_link!("burl://note/#{note.stable_id}")
      app.async_repaint_hint?.should be_true
    end
  end

  it "a file the OS asked burl to open: hinted when it arrives, not before" do
    with_idc_app do |app, _notes, _db|
      idc_settled(app)
      app.async_repaint_hint?.should be_false
      app.receive_os_open!("/nonexistent/idc-missing.burl")
      app.async_repaint_hint?.should be_true
    end
  end
end
