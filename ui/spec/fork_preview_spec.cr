require "./spec_helper"
# Everything, for `app_trace_spec.cr`'s reason: `App` is reopened by sixty
# `app_*.cr` files and compiles only whole.
require "../src/burl_ui/*"

# Plan 412, slice F2: *File > Import from a copy* on a fork opens the
# preview as "Import from a fork", naming the note it was forked from.
# Driven with no window, like `in_process_drain_spec.cr`: fit for what the
# panel is handed and the words it draws from it, not for the pixels,
# which the `import-fork-preview` golden holds.
class Burl::UI::App
  def spec_merge_preview : Burl::Import::Report?
    @merge_preview
  end
end

private def with_app_and_fork(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        plans = notes.create(nil, "Plans")
        plan = notes.create(plans.id, "Fork a note", body: "plan line")
        notes.create(plan.id, "Slice 1", body: "slice line")
        notes.create(nil, "Left out", body: "left line")
        db.save
        fork_path = File.join(dir, "fork.burl")
        Burl::Fork.write!(db, plan.id, fork_path)
        yield Burl::UI::App.new(notes, db), fork_path
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the import preview for a fork (plan 412 F2)" do
  it "is handed the forked note, the notes carried and the notes left alone" do
    with_app_and_fork do |app, fork_path|
      fork = Burl::Database.open(fork_path)
      begin
        slice = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Slice 1" }
        Burl::Blocks.new(fork.db).set_text(Burl::Blocks.new(fork.db).of(slice.id)[0].stable_id, "edited in the fork")
        fork.save
      ensure
        fork.close
      end

      app.preview_copy!(fork_path)
      summary = app.spec_merge_preview.not_nil!.fork.not_nil!
      summary.note_title.should eq("Fork a note")
      summary.carried.should eq(2)
      summary.outside.should eq(2)
    end
  end

  it "says how many notes the fork left alone, in the frame's words" do
    with_app_and_fork do |app, _|
      left = ->(outside : Int32) { Burl::Import::ForkSummary.new("Plan", 1, outside) }
      app.fork_outside_line(left.call(4)).should eq("the 4 notes outside the fork are not touched")
      app.fork_outside_line(left.call(1)).should eq("the 1 note outside the fork is not touched")
      reached = left.call(4).copy_with(reach: Burl::Import::ForkReach.new(created: 1, lines: 2))
      app.fork_outside_line(reached).should eq("outside the fork: 1 note created, 2 lines added")
      app.fork_note_count(4).should eq("4 notes")
      app.fork_note_count(1).should eq("1 note")
    end
  end

  # Plan 279 S3 (#449): the base line carries when the fork point was
  # named. The render harness pins only its drawn text, through
  # BURL_UI_CLOCK; here, as in every real run, that is unset, and the line
  # carries the stored time itself.
  it "draws when the fork point was named, from the stored time, when nothing pins the clock" do
    Burl::UI::App::CLOCK_OVERRIDE.should be_nil
    with_app_and_fork do |app, fork_path|
      # A fork with nothing to bring back opens no preview, so one edit,
      # as the first example makes.
      fork = Burl::Database.open(fork_path)
      begin
        slice = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Slice 1" }
        Burl::Blocks.new(fork.db).set_text(Burl::Blocks.new(fork.db).of(slice.id)[0].stable_id, "edited in the fork")
        fork.save
      ensure
        fork.close
      end

      app.preview_copy!(fork_path)
      report = app.spec_merge_preview.not_nil!
      at = report.base_created_at.not_nil!
      want = Burl::UI::BellFace.stamp(Time.parse_rfc3339(at))
      app.base_line(report).should eq("diffed from a fork point, #{want}")
      # The stamp is the pin's own: a minute earlier would print another.
      Burl::UI::BellFace.stamp(Time.parse_rfc3339(at) - 1.minute).should_not eq(want)
    end
  end
end
