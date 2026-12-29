require "file_utils"
require "./spec_helper"
require "../src/burl_mount/not_saved"

private alias NotSaved = Burl::Mount::NotSaved

private ID    = "0" * 32
private OTHER = "1" * 32
private NOW   = Time.utc(2026, 1, 1, 12, 0, 0)

private def with_keeper(max = NotSaved::MAX_BYTES, &)
  root = File.tempname("unsaved")
  Dir.mkdir(root, 0o700)
  said = [] of String
  begin
    keeper = NotSaved.new(root, "/some/notes.burl", ->(s : String) { said << s; nil }, max_bytes: max)
    yield keeper, said, keeper.folder
  ensure
    FileUtils.rm_rf(root)
  end
end

private def kept(folder : String) : Array(String)
  Dir.exists?(folder) ? Dir.children(folder).sort.map { |n| File.read(File.join(folder, n)) } : [] of String
end

describe Burl::Mount::NotSaved do
  it "keeps the bytes in a file of the owner's alone, and says where by note id" do
    with_keeper do |keeper, said, folder|
      path = keeper.keep(ID, "tea\n".to_slice, "the notebook is busy", NOW).not_nil!
      File.read(path).should eq "tea\n"
      File.basename(path).should eq "#{ID}-20260101T120000000Z.txt"
      File.info(path).permissions.value.should eq 0o600
      File.info(folder).permissions.value.should eq 0o700
      said.should eq ["note #{ID} was not saved: the notebook is busy. The text is in #{path}"]
    end
  end

  it "lists what it holds, with the note, the time and the bytes" do
    with_keeper do |keeper, _, _|
      keeper.texts.should be_empty
      keeper.keep(ID, "tea\n".to_slice, "busy", NOW)
      keeper.texts.map { |t| {t.note, t.at, t.size, String.new(t.content)} }.should eq [{ID, NOW, 4, "tea\n"}]
    end
  end

  it "holds a text it cannot write in memory, and says so" do
    with_keeper do |keeper, said, folder|
      Dir.mkdir_p(File.dirname(folder))
      File.write(folder, "in the way")
      keeper.keep(ID, "tea\n".to_slice, "busy", NOW).should be_nil
      said.should eq ["note #{ID} was not saved: busy. The text could not be written, and is held until unmount"]
      keeper.texts.map { |t| {t.note, String.new(t.content)} }.should eq [{ID, "tea\n"}]
    end
  end

  it "says which text held in memory made room for another" do
    with_keeper(max: 8) do |keeper, said, folder|
      Dir.mkdir_p(File.dirname(folder))
      File.write(folder, "in the way")
      keeper.keep(ID, "aaaaa".to_slice, "busy", NOW)
      keeper.keep(ID, "bbbbb".to_slice, "busy", NOW + 1.second)
      said.should contain "a text of note #{ID} held in memory was dropped to make room"
      keeper.texts.map { |t| String.new(t.content) }.should eq ["bbbbb"]
    end
  end

  it "lists no file larger than all it may keep" do
    with_keeper do |keeper, _, folder|
      keeper.keep(ID, "tea\n".to_slice, "busy", NOW)
      File.open(File.join(folder, "#{ID}-big.txt"), "w") { |f| f.truncate(NotSaved::MAX_BYTES + 1) }
      keeper.texts.map(&.size).should eq [4]
    end
  end

  it "removes what is past its age when asked, with nothing new to keep" do
    with_keeper do |keeper, _, folder|
      keeper.keep(ID, "old\n".to_slice, "busy", NOW)
      keeper.keep(OTHER, "new\n".to_slice, "busy", NOW + 2.days)
      keeper.sweep(NOW + 31.days)
      kept(folder).should eq ["new\n"]
      keeper.sweep(NOW + 40.days)
      kept(folder).should be_empty
    end
  end

  it "keeps the same bytes of a note once, and nothing for a blank save" do
    with_keeper do |keeper, _, folder|
      keeper.keep(ID, "tea\n".to_slice, "busy", NOW)
      keeper.keep(ID, "tea\n".to_slice, "busy", NOW + 1.second).should_not be_nil
      keeper.keep(OTHER, "tea\n".to_slice, "busy", NOW + 2.seconds)
      keeper.keep(ID, " \n\n".to_slice, "busy", NOW + 3.seconds).should be_nil
      kept(folder).should eq ["tea\n", "tea\n"]
    end
  end

  it "drops what is past 30 days" do
    with_keeper do |keeper, said, folder|
      keeper.keep(ID, "old".to_slice, "busy", NOW)
      keeper.keep(ID, "new".to_slice, "busy", NOW + 31.days)
      kept(folder).should eq ["new"]
      said.count(&.includes?("removed")).should eq 1
    end
  end

  it "drops the oldest past the ceiling, and never the newest" do
    with_keeper(max: 8) do |keeper, _, folder|
      keeper.keep(ID, "aaaaa".to_slice, "busy", NOW)
      keeper.keep(ID, "bbbbb".to_slice, "busy", NOW + 1.second)
      kept(folder).should eq ["bbbbb"]
      keeper.keep(ID, ("c" * 20).to_slice, "busy", NOW + 2.seconds)
      kept(folder).should eq ["c" * 20]
    end
  end
end
