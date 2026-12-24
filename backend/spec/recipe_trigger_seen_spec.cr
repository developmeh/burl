require "./spec_helper"
require "file_utils"

# Plan 430, slice TRIGGER: what a computer saw under the notes its recipes
# watch (note 2976). It grants nothing: without an accept nothing runs.

private def with_state(&)
  dir = File.tempname("trigger-seen")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    File.chmod(dir, 0o700)
    FileUtils.rm_rf(dir)
  end
end

private def one_entry : Hash(String, Burl::Recipe::Trigger::Seen::Entry)
  entry = Burl::Recipe::Trigger::Seen::Entry.new("parent")
  entry.children["child"] = Burl::Recipe::Trigger::Seen::Child.new("subtree", "body", "place")
  entry.last_run_ms = 12_i64
  {"recipe" => entry}
end

describe Burl::Recipe::Trigger::Seen do
  it "keeps what it was given, in a file of its own notebook" do
    with_state do |dir|
      seen = Burl::Recipe::Trigger::Seen.new("/a.burl", dir)
      seen.write(one_entry)
      back = Burl::Recipe::Trigger::Seen.new("/a.burl", dir).read["recipe"]
      {back.parent, back.children["child"].hash, back.children["child"].body, back.children["child"].place, back.last_run_ms}
        .should eq({"parent", "subtree", "body", "place", 12})
      Burl::Recipe::Trigger::Seen.new("/b.burl", dir).read.should be_empty
    end
  end

  it "is private to the user" do
    with_state do |dir|
      seen = Burl::Recipe::Trigger::Seen.new("/a.burl", dir)
      seen.write(one_entry)
      File.info(seen.path).permissions.value.should eq 0o600
    end
  end

  it "reads a lost or broken file as nothing seen" do
    with_state do |dir|
      seen = Burl::Recipe::Trigger::Seen.new("/a.burl", dir)
      seen.read.should be_empty
      File.write(seen.path, "{not json")
      seen.read.should be_empty
    end
  end

  it "lets one holder in at a time" do
    with_state do |dir|
      first = Burl::Recipe::Trigger::Seen.new("/a.burl", dir)
      second = Burl::Recipe::Trigger::Seen.new("/a.burl", dir)
      inside = nil
      first.locked { inside = second.locked { } }.should be_true
      inside.should be_false
      second.locked { }.should be_true
    end
  end

  it "says when it cannot be written" do
    with_state do |dir|
      seen = Burl::Recipe::Trigger::Seen.new("/a.burl", dir)
      File.chmod(dir, 0o500)
      expect_raises(File::Error) { seen.write(one_entry) }
    end
  end
end
