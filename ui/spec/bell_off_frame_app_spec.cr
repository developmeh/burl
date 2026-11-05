require "./spec_helper"
require "../src/burl_ui/*"

# Plan 369 slice 2: a file just opened has every note to scan for open
# questions -- about 560 ms on burl.burl -- so the bell scans at most
# `App::BELL_INLINE` notes on the frame and the rest in a job (plan 196,
# ADR-0051). The open question here is in a note past that budget, so the
# bell counts it only once the job has landed. Helpers are prefixed, since
# every ui spec shares one binary.
class Burl::UI::App
  def bof_bell : Burl::Bell::Summary?
    @bell
  end

  def bof_busy? : Bool
    @jobs.busy?(BELL_JOB)
  end

  def bof_drain! : Nil
    @jobs.drain
  end

  # What the first frame's body sync runs; `App.new` alone loads no body.
  def bof_refresh! : Nil
    refresh_seen!
  end
end

describe "the bell's open-question scan off the frame (plan 369 slice 2)" do
  it "counts a question past the on-frame budget once the job lands, and not before" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          (Burl::UI::App::BELL_INLINE + 8).times { |i| notes.create(nil, "Filler #{i}", body: "x") }
          notes.create(nil, "Asks last", body: "## Counted off the frame? {single}\n\n- [ ] Yes\n- [ ] No")
          db.save

          app = Burl::UI::App.new(notes, db)
          app.bof_refresh!
          app.bof_bell.should_not be_nil # the fixture fired: the refresh ran
          app.bof_busy?.should be_true   # the budget ran out: the rest went to a job
          app.bof_bell.not_nil!.open.should eq 0

          app.bof_drain!
          app.bof_busy?.should be_false
          app.bof_bell.not_nil!.open.should eq 1
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
