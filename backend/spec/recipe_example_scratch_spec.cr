require "./spec_helper"

# Plan 430 RL7: an example runs in a throwaway notebook of its own (ADR-0064,
# section 8). `VerbsHost#scratch` makes it: one `.burl` per example under
# the examples directory, holding exactly the samples, replaced when that
# example runs again.

private def scratch_dir(&)
  dir = File.tempname("burl-examples", "")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private SCRATCH_SAMPLES = [
  BurlRecipe::SampleNote.new("Inbox", "todotxt", "Call the plumber +home\nBuy stamps +home"),
  BurlRecipe::SampleNote.new("Filed", "markdown", "| task |\n|---|\n| Buy stamps +home |"),
]

describe "an example's throwaway notebook" do
  it "is one .burl under the examples directory holding exactly the samples" do
    with_test_db do |db|
      scratch_dir do |dir|
        notes = Burl::Notes.new(db.db)
        host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes), dir)
        scratch = host.scratch("abc-1", SCRATCH_SAMPLES).as(Burl::Recipe::Run::VerbsHost)
        begin
          scratch.path.should eq(File.join(dir, "abc-1.burl"))
          File.exists?(scratch.path.not_nil!).should be_true
          made = scratch.notes.all.map { |n| {n.title, n.format, n.body} }.sort
          made.should eq([
            {"Filed", "markdown", "| task |\n|---|\n| Buy stamps +home |"},
            {"Inbox", "todotxt", "Call the plumber +home\nBuy stamps +home"},
          ])
          scratch.child(nil, "Inbox").should_not be_nil
        ensure
          scratch.close
        end
        notes.all.should be_empty
      end
    end
  end

  it "is replaced when the same example runs again" do
    with_test_db do |db|
      scratch_dir do |dir|
        notes = Burl::Notes.new(db.db)
        host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes), dir)
        first = host.scratch("abc-1", SCRATCH_SAMPLES).as(Burl::Recipe::Run::VerbsHost)
        first.notes.create(nil, "Left over")
        first.close
        again = host.scratch("abc-1", SCRATCH_SAMPLES[0, 1]).as(Burl::Recipe::Run::VerbsHost)
        begin
          again.notes.all.map(&.title).should eq(["Inbox"])
        ensure
          again.close
        end
        Dir.children(dir).select(&.ends_with?(".burl")).should eq(["abc-1.burl"])
      end
    end
  end

  it "keeps another example's notebook" do
    with_test_db do |db|
      scratch_dir do |dir|
        notes = Burl::Notes.new(db.db)
        host = Burl::Recipe::Run::VerbsHost.new(notes, Burl::Recipe::Vocabulary.of(notes), dir)
        host.scratch("abc-1", SCRATCH_SAMPLES).as(Burl::Recipe::Run::VerbsHost).close
        host.scratch("abc-2", SCRATCH_SAMPLES).as(Burl::Recipe::Run::VerbsHost).close
        Dir.children(dir).select(&.ends_with?(".burl")).sort.should eq(["abc-1.burl", "abc-2.burl"])
      end
    end
  end
end
