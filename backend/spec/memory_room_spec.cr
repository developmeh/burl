require "./spec_helper"

# Whether a recipe has the memory to go on (plan 430; `MemoryRoom`). Every
# example but the first two is given a computer that is made up.

private MB = 1024_i64 * 1024
private GB = MB * 1024

# A computer of 16 GB, whose floor is 1 GB: at each look it has the next of
# `looks`, what is free and what burl holds, in MB, and then the last again.
private def mr_computer(*looks : {Int64 | Int32, Int64 | Int32}, &)
  sampler, every = Burl::MemoryRoom.sampler, Burl::MemoryRoom.every
  left = looks.to_a
  Burl::MemoryRoom.every = Time::Span.zero
  Burl::MemoryRoom.sampler = -> do
    free, used = left.size > 1 ? left.shift : left[0]
    Burl::MemoryRoom::Sample.new(free.to_i64 * MB, GB * 16, used.to_i64 * MB).as(Burl::MemoryRoom::Sample?)
  end
  yield
ensure
  Burl::MemoryRoom.sampler = sampler if sampler
  Burl::MemoryRoom.every = every if every
end

private MR_TWICE = "Verb: Tell each of {t: task}\n  Doc: Tells one.\n  t: the task\n  Move t to [[Told]]\n\n" \
                   "Verb: Tell each of {ts: tasks}\n  Doc: Tells the rest twice.\n  ts: the tasks\n" \
                   "  Decompose ts as t and others\n  Tell each of others\n  Tell each of t\n  Tell each of others\n\n" \
                   "Verb: Tell each of {ts: no tasks}\n  Doc: Nothing is left.\n  ts: the tasks"

describe Burl::MemoryRoom do
  it "reads what this computer has free" do
    sample = Burl::MemoryRoom.now.not_nil!
    sample.total.should be > MB * 256
    sample.free.should be > 0
    sample.free.should be <= sample.total + sample.used
    sample.used.should be > 0
  end

  it "lets a run on this computer go on" do
    Burl::MemoryRoom.new.left?.should be_true
  end

  it "reads /proc/meminfo, whose free swap it leaves out" do
    text = "MemTotal:       16000000 kB\nMemFree:          200000 kB\nMemAvailable:    3000000 kB\nSwapFree:        9000000 kB\n"
    Burl::MemoryRoom.meminfo(text).should eq({3_000_000_i64 * 1024, 16_000_000_i64 * 1024})
    Burl::MemoryRoom.meminfo("MemTotal: 5 kB\n").should be_nil
  end

  # Predicted: the group above has the limit, the group itself has `max`,
  # and the cached files of the one with the limit count as free.
  it "reads the limit of a container or a unit, above its own group too" do
    dir = File.tempname("burl-cgroup")
    begin
      Dir.mkdir_p(File.join(dir, "outer", "burl.service"))
      {"outer" => "1000", "outer/burl.service" => "max"}.each do |group, most|
        File.write(File.join(dir, group, "memory.max"), "#{most}\n")
        File.write(File.join(dir, group, "memory.current"), "900\n")
        File.write(File.join(dir, group, "memory.stat"), "anon 600\ninactive_file 250\n")
      end
      Burl::MemoryRoom.limits(dir, "0::/outer/burl.service\n").should eq [{350_i64, 1000_i64}]
      Burl::MemoryRoom.limits(dir, "3:memory:/outer\n").should be_empty
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "keeps a sixteenth for the rest of the computer, between 512 MB and 2 GB" do
    {GB * 4, GB * 16, GB * 64}.map { |total| Burl::MemoryRoom.floor(total) }.should eq({MB * 512, GB * 1, GB * 2})
  end

  # Predicted: a computer that is full already stops nothing small, one with
  # room stops nothing big, and only both stop it.
  it "stops a run that has grown on a computer that has little left" do
    mr_computer({900, 100}, {900, 300}) { room = Burl::MemoryRoom.new; 2.times { room.left?.should be_true } }
    mr_computer({9000, 100}, {1100, 7000}) { room = Burl::MemoryRoom.new; 2.times { room.left?.should be_true } }
    mr_computer({9000, 100}, {900, 7000}) { room = Burl::MemoryRoom.new; {room.left?, room.left?}.should eq({true, false}) }
  end

  # Predicted: what nothing held was given back at the second look, so the
  # run goes on; the next time there is no more to give back.
  it "gives back once what nothing holds before it says no" do
    mr_computer({9000, 100}, {900, 7000}, {5000, 3000}, {900, 7000}) do
      room = Burl::MemoryRoom.new
      {room.left?, room.left?, room.left?}.should eq({true, true, false})
    end
  end

  # Predicted: the preview says it, a run by hand fails with it, and a
  # scheduled run is recorded as failed with it. No task has moved.
  it "stops a verb that doubles its work, however it is run" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", (1..24).map { |n| "Task #{n}" }.join('\n'), format: "todotxt").id
      notes.create(nil, "Told", "", format: "todotxt")
      notes.create(nil, "Tell", MR_TWICE, format: "recipe")
      body = "Recipe: All\n  Schedule: every day at 07:00\n  Tasks of [[Inbox]] as new\n  Tell each of new"
      recipe = notes.create(nil, "All", body, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      plan = -> { Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step)) }
      before = notes.find(inbox).not_nil!.body
      said = BurlRecipe::Run::NO_ROOM
      mr_computer({9000, 100}, {900, 7000}) do
        Burl::Recipe::Run.new(notes, plan.call, vocabulary, Time.utc(2099, 1, 5)).preview[1].reason.should eq "would fail: #{said}"
      end
      mr_computer({9000, 100}, {900, 7000}) do
        run = Burl::Recipe::Run.new(notes, plan.call, vocabulary, Time.utc(2099, 1, 5))
        run.run!
        {run.status.failed?, run.records[1].reason}.should eq({true, said})
      end
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      mr_computer({9000, 100}, {900, 7000}) do
        done = Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a")
        done.map { |d| {d.outcome, d.written, d.reason} }.should eq [{"failed", 0, "line 4: #{said}"}]
      end
      notes.find(inbox).not_nil!.body.should eq before
    end
  end
end
