require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, BUG FRAMETRACE: a frame over `FrameTrace::SLOW_MS` reports
# itself as `burl.ui.slow_frame`, with the phase it was in. A frame that
# is not slow reports nothing.
#
# Driven without a window, as `app_trace_spec.cr` is: the phases timed in
# `ui.cr` (yield, jobs, composite, draw) and in `#update` are fed to
# `FrameTrace` by hand here, and the one phase the app itself times on a
# path a headless spec can reach, the reload, is forced slow through it.

private def ft_collect(&) : Array(Burl::OTel::Span)
  collected = [] of Burl::OTel::Span
  tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
  Burl::Trace.with_tracer(tracer) { yield }
  collected
end

private def slow_frames(collected : Array(Burl::OTel::Span)) : Array(Burl::OTel::Span)
  collected.select { |span| span.name == "burl.ui.slow_frame" }
end

describe Burl::UI::FrameTrace do
  it "reports a frame over the threshold once, with each phase it ran and the slowest" do
    t0 = Time.instant
    collected = ft_collect do
      trace = Burl::UI::FrameTrace.new
      trace.begin_frame!(7, t0)
      trace.add(:update, 320.milliseconds)
      trace.add(:refresh_from_database, 300.milliseconds)
      trace.add(:composite, 30.milliseconds)
      trace.add(:draw, 20.milliseconds)
      trace.begin_frame!(8, t0 + 360.milliseconds)
    end

    spans = slow_frames(collected)
    spans.size.should eq(1)
    attributes = spans.first.attributes
    attributes["burl.ui.frame"].should eq(7)
    attributes["burl.ui.frame.duration_ms"].should eq(360.0)
    attributes["burl.ui.frame.threshold_ms"].should eq(250)
    attributes["burl.ui.frame.phases"].should eq(["update", "refresh_from_database", "composite", "draw"])
    attributes["burl.ui.frame.update_ms"].should eq(320.0)
    attributes["burl.ui.frame.refresh_from_database_ms"].should eq(300.0)
    attributes["burl.ui.frame.refresh_from_database_runs"].should eq(1)
    attributes["burl.ui.frame.draw_ms"].should eq(20.0)
    attributes["burl.ui.frame.present_ms"].should eq(10.0)
    # The frame less update and composite, its two outer phases.
    attributes["burl.ui.frame.unaccounted_ms"].should eq(10.0)
    # By its own time: update's own is 20 ms, the refresh's 300.
    attributes["burl.ui.frame.slowest_phase"].should eq("refresh_from_database")
    attributes.has_key?("burl.ui.frame.write_to_database_ms").should be_false
  end

  # Plan 1509: the write's three parts are its children, so a slow write
  # frame names the part, and the write's own time is what is left (the
  # `needs_compaction?` check).
  it "reports a write's flush, save and compaction as its parts" do
    t0 = Time.instant
    collected = ft_collect do
      trace = Burl::UI::FrameTrace.new
      trace.begin_frame!(3, t0)
      trace.add(:update, 1_610.milliseconds)
      trace.add(:write_to_database, 1_608.milliseconds)
      trace.add(:flush, 1.milliseconds)
      trace.add(:compact, 1_600.milliseconds)
      trace.begin_frame!(4, t0 + 1_612.milliseconds)
    end
    attributes = slow_frames(collected).first.attributes
    attributes["burl.ui.frame.compact_ms"].should eq(1_600.0)
    attributes["burl.ui.frame.flush_ms"].should eq(1.0)
    attributes.has_key?("burl.ui.frame.save_ms").should be_false
    # The compaction's own 1600 ms beats the write's own 7 and update's 2.
    attributes["burl.ui.frame.slowest_phase"].should eq("compact")
  end

  it "reports nothing for a frame under the threshold, and starts each frame empty" do
    t0 = Time.instant
    collected = ft_collect do
      trace = Burl::UI::FrameTrace.new
      trace.begin_frame!(1, t0)
      trace.add(:update, 200.milliseconds)
      trace.begin_frame!(2, t0 + 249.milliseconds)
      # The 200 ms above is not carried into this frame.
      trace.add(:draw, 300.milliseconds)
      trace.begin_frame!(3, t0 + 249.milliseconds + 310.milliseconds)
    end

    spans = slow_frames(collected)
    spans.size.should eq(1)
    spans.first.attributes["burl.ui.frame"].should eq(2)
    spans.first.attributes["burl.ui.frame.phases"].should eq(["draw"])
  end

  it "names the time between phases when it is the longest" do
    t0 = Time.instant
    collected = ft_collect do
      trace = Burl::UI::FrameTrace.new
      trace.begin_frame!(1, t0)
      trace.add(:yield, 5.milliseconds)
      trace.begin_frame!(2, t0 + 400.milliseconds)
    end

    attributes = slow_frames(collected).first.attributes
    attributes["burl.ui.frame.unaccounted_ms"].should eq(395.0)
    attributes["burl.ui.frame.slowest_phase"].should eq("unaccounted")
  end

  it "names the present when the composite's own time is the longest" do
    t0 = Time.instant
    collected = ft_collect do
      trace = Burl::UI::FrameTrace.new
      trace.begin_frame!(1, t0)
      trace.add(:composite, 300.milliseconds)
      trace.add(:draw, 10.milliseconds)
      trace.begin_frame!(2, t0 + 300.milliseconds)
    end

    slow_frames(collected).first.attributes["burl.ui.frame.slowest_phase"].should eq("present")
  end

  it "spans the frame it reports, from its start" do
    t0 = Time.instant - 400.milliseconds
    collected = ft_collect do
      trace = Burl::UI::FrameTrace.new
      trace.begin_frame!(1, t0)
      trace.begin_frame!(2, t0 + 400.milliseconds)
    end

    span = slow_frames(collected).first
    span.duration_nanos.not_nil!.should be >= 400_000_000
  end

  it "times a phase that raises" do
    trace = Burl::UI::FrameTrace.new
    t0 = Time.instant
    collected = ft_collect do
      trace.begin_frame!(1, t0)
      expect_raises(Exception, "boom") do
        trace.time(:write_to_database) do
          sleep 260.milliseconds
          raise "boom"
        end
      end
      trace.begin_frame!(2)
    end

    attributes = slow_frames(collected).first.attributes
    attributes["burl.ui.frame.slowest_phase"].should eq("write_to_database")
  end
end

# The reload, forced slow: `#adopt_database_rows!` sleeps once, when the
# spec asks, inside the app's own `#reload_from_disk!`.
class Burl::UI::App
  class_property ft_slow_reload = false

  private def adopt_database_rows! : Bool
    if Burl::UI::App.ft_slow_reload
      Burl::UI::App.ft_slow_reload = false
      sleep 300.milliseconds
    end
    previous_def
  end

  def ft_detect! : Nil
    detect_external_change!
  end
end

private def ft_with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        yield Burl::UI::App.new(notes, db), db
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def ft_write_from_elsewhere(path : String) : Nil
  other = Burl::Database.open(path)
  begin
    Burl::Notes.new(other.db).create(nil, "from elsewhere", "body")
  ensure
    other.close
  end
end

describe "a frame whose reload is slow" do
  it "reports itself, with the reload as its slowest phase" do
    ft_with_app do |app, db|
      ft_write_from_elsewhere(db.path)
      collected = ft_collect do
        app.frame_trace.begin_frame!(1)
        Burl::UI::App.ft_slow_reload = true
        app.ft_detect!
        Burl::UI::App.ft_slow_reload.should be_false # the hook ran
        app.frame_trace.begin_frame!(2)
      end

      spans = slow_frames(collected)
      spans.size.should eq(1)
      attributes = spans.first.attributes
      attributes["burl.ui.frame.slowest_phase"].should eq("reload")
      attributes["burl.ui.frame.reload_runs"].should eq(1)
      attributes["burl.ui.frame.reload_ms"].as(Float64).should be >= 300.0
    end
  end

  it "reports nothing when the same reload is fast" do
    ft_with_app do |app, db|
      ft_write_from_elsewhere(db.path)
      collected = ft_collect do
        app.frame_trace.begin_frame!(1)
        app.ft_detect!
        app.frame_trace.begin_frame!(2)
      end

      # The reload ran: its own span is there, and no slow frame.
      collected.map(&.name).should contain("burl.ui.reload_from_disk")
      slow_frames(collected).should be_empty
    end
  end
end
