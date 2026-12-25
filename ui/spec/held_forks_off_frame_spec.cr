require "./spec_helper"
require "../src/burl_ui/*"

# File > Held forks reads its list off the frame: the panel opens at once and
# says "Looking...", the rows come next, and what each fork holds comes last.
# The jobs are held here, so each step is looked at before the next runs.

class Burl::UI::App
  def hfo_jobs=(jobs : Jobs)
    @jobs = jobs
  end

  def hfo_fire(verb : String) : Nil
    @actions[verb].call
  end

  def hfo_land : Nil
    @jobs.apply_finished
  end

  def hfo_rows : Array(String)?
    @held_forks.try &.map_with_index { |fork, index| held_fork_holds_line(fork, index.zero?) }
  end

  def hfo_question : String?
    held_fork_asked.try { |fork| held_fork_question(fork) }
  end

  def hfo_mode : Mode
    @mode
  end
end

private def hfo_app(& : Burl::UI::App, SpecHeldJobs, Burl::Database ->)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    welcome = notes.create(nil, "Welcome", body: "Start here.")
    other = notes.create(nil, "Second", body: "Another note.")
    db.save
    app = Burl::UI::App.new(notes, db)
    app.script_serve_fork!("Second", false)
    app.script_serve_fork!("Welcome", false)
    notes.append_body(welcome.id, "edited after")
    notes.append_body(other.id, "edited after")
    db.save
    jobs = SpecHeldJobs.new
    app.hfo_jobs = Burl::UI::Jobs.new(jobs.launcher)
    yield app, jobs, db
  end
end

private def hfo_step(app : Burl::UI::App, jobs : SpecHeldJobs) : Nil
  jobs.run_next
  app.hfo_land
end

private HFO_COUNTING = ["holds: counting... · the newest: a phone likely holds it", "holds: counting..."]

describe "the Held forks list, read off the frame" do
  it "opens before anything is read, then has its rows, then what they hold" do
    hfo_app do |app, jobs, _db|
      app.hfo_fire("held-forks")
      app.hfo_mode.held_forks?.should be_true
      app.hfo_rows.should be_nil

      hfo_step(app, jobs)
      app.hfo_rows.should eq(HFO_COUNTING)

      hfo_step(app, jobs)
      rows = app.hfo_rows.not_nil!
      rows.size.should eq(2)
      rows.each(&.should match(/\Aholds \d+ (B|KB)/))
      jobs.bodies.should be_empty
    end
  end

  it "drops the look when it is closed, and reads afresh when opened again" do
    hfo_app do |app, jobs, _db|
      app.hfo_fire("held-forks")
      app.hfo_fire("held-forks-escape")
      app.hfo_mode.held_forks?.should be_false
      hfo_step(app, jobs)
      app.hfo_rows.should be_nil
      jobs.bodies.should be_empty

      app.hfo_fire("held-forks")
      hfo_step(app, jobs)
      app.hfo_rows.should eq(HFO_COUNTING)
    end
  end

  it "asks about a fork before its size is known, and forgets it while the sizes are still coming" do
    hfo_app do |app, jobs, db|
      app.hfo_fire("held-forks")
      hfo_step(app, jobs)
      app.hfo_fire("held-forks-ask")
      app.hfo_question.not_nil!.should start_with("It frees the space only this fork uses here. If a phone")

      app.hfo_fire("held-forks-forget")
      app.hfo_rows.should eq(["holds: counting... · the newest: a phone likely holds it"])
      db.published_copies.size.should eq(1)

      # The sizes asked for before the Forget land nowhere.
      hfo_step(app, jobs)
      app.hfo_rows.not_nil!.first.should start_with("holds: counting...")
      hfo_step(app, jobs)
      app.hfo_rows.not_nil!.first.should match(/\Aholds \d+ (B|KB)/)
    end
  end

  it "takes a fork off the list, and its question, when it was forgotten elsewhere meanwhile" do
    hfo_app do |app, jobs, db|
      app.hfo_fire("held-forks")
      hfo_step(app, jobs)
      app.hfo_fire("held-forks-ask")
      db.forget_copy!(Burl::Fork.listed_forks(db).first.copy_id)
      hfo_step(app, jobs)
      app.hfo_rows.not_nil!.size.should eq(1)
      app.hfo_question.should be_nil
    end
  end

  it "does no reading for a look the window has left by quitting" do
    hfo_app do |app, jobs, _db|
      app.hfo_fire("held-forks")
      hfo_step(app, jobs)
      app.shutdown!
      hfo_step(app, jobs)
      app.hfo_rows.not_nil!.should eq(HFO_COUNTING)
    end
  end
end
