require "./spec_helper"
require "../src/burl/serve"

# Plan 1629, SLICE ROUTER-3: Stop is per notebook. `stopped.json` is keyed
# by the notebook's id (ADR-0059) and the key, so stopping a phone in one
# notebook refuses it there and in no other; a list written before this
# change reads as stopped in every notebook, so nothing stopped starts
# again.

private def with_stopped_dir(&)
  dir = File.join(Dir.tempdir, "burl-stopped-nb-#{Random::Secure.hex(6)}")
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe Burl::Serve::Stopped do
  it "refuses a key in the notebook it was stopped in and in no other" do
    with_stopped_dir do |dir|
      list = Burl::Serve::Stopped.new(dir)
      list.stop!("SHA256:phone", "nb-a")

      list.stopped?("SHA256:phone", "nb-a").should be_true
      list.stopped?("SHA256:phone", "nb-b").should be_false
      # Another key in the same notebook is not stopped.
      list.stopped?("SHA256:other", "nb-a").should be_false

      list.start!("SHA256:phone", "nb-a")
      list.stopped?("SHA256:phone", "nb-a").should be_false
    end
  end

  it "reads a list written before notebooks as stopped in every notebook" do
    with_stopped_dir do |dir|
      Dir.mkdir_p(dir)
      File.write(File.join(dir, "stopped.json"), %({"version":1,"stopped":["SHA256:old"]}))
      list = Burl::Serve::Stopped.new(dir)

      list.stopped?("SHA256:old", "nb-a").should be_true
      list.stopped?("SHA256:old", "nb-b").should be_true
      # A notebook nobody has named yet, and one with no id, read it too.
      list.stopped?("SHA256:old", "nb-never-seen").should be_true
      list.stopped?("SHA256:old", nil).should be_true
      # Control: a key the old list did not hold is not stopped anywhere.
      list.stopped?("SHA256:new", "nb-a").should be_false
    end
  end

  it "starts an old everywhere-stop in one notebook only, and the key stays stopped in the others" do
    with_stopped_dir do |dir|
      Dir.mkdir_p(dir)
      File.write(File.join(dir, "stopped.json"), %({"version":1,"stopped":["SHA256:old"]}))
      list = Burl::Serve::Stopped.new(dir)

      list.start!("SHA256:old", "nb-a")
      list.stopped?("SHA256:old", "nb-a").should be_false
      list.stopped?("SHA256:old", "nb-b").should be_true
      list.stopped?("SHA256:old", "nb-never-seen").should be_true

      # Stopping it again in that notebook undoes the exception.
      list.stop!("SHA256:old", "nb-a")
      list.stopped?("SHA256:old", "nb-a").should be_true
    end
  end

  it "keeps what an older list stopped when it writes the new shape" do
    with_stopped_dir do |dir|
      Dir.mkdir_p(dir)
      File.write(File.join(dir, "stopped.json"), %({"version":1,"stopped":["SHA256:old"]}))
      Burl::Serve::Stopped.new(dir).stop!("SHA256:phone", "nb-a")

      list = Burl::Serve::Stopped.new(dir)
      list.stopped?("SHA256:old", "nb-b").should be_true
      list.stopped?("SHA256:phone", "nb-a").should be_true
      list.stopped?("SHA256:phone", "nb-b").should be_false
    end
  end

  it "lists a notebook's stopped keys, sorted, with the everywhere-stops it has not been excepted from" do
    with_stopped_dir do |dir|
      Dir.mkdir_p(dir)
      File.write(File.join(dir, "stopped.json"), %({"version":1,"stopped":["SHA256:old","SHA256:older"]}))
      list = Burl::Serve::Stopped.new(dir)
      list.stop!("SHA256:zed", "nb-a")
      list.start!("SHA256:older", "nb-a")

      list.list("nb-a").should eq(["SHA256:old", "SHA256:zed"])
      list.list("nb-b").should eq(["SHA256:old", "SHA256:older"])
    end
  end

  it "still stops every machine while the file cannot be read, whatever the notebook" do
    with_stopped_dir do |dir|
      Dir.mkdir_p(dir)
      list = Burl::Serve::Stopped.new(dir)
      File.write(list.path, "{not json")
      list.stopped?("SHA256:anyone", "nb-a").should be_true
      list.list("nb-a").should be_nil
      expect_raises(Burl::Serve::Stopped::Unreadable) { list.stop!("SHA256:anyone", "nb-a") }
      File.read(list.path).should eq("{not json")
    end
  end
end
