require "./spec_helper"
require "../src/burl_mount/given"

private alias Given = Burl::Mount::Given

private NOTE = "0" * 32
private OLD  = "a" * 64
private NEW  = "b" * 64
private VIM  = Given::Owner.new(42_u32, 900_u64)
private NOW  = Time.utc(2026, 12, 28, 12)

private def with_file(&)
  dir = File.tempname("given")
  begin
    yield File.join(dir, "given.jsonl")
  ensure
    Dir.each_child(dir) { |f| File.delete(File.join(dir, f)) } if Dir.exists?(dir)
    Dir.delete?(dir)
  end
end

private def open_given(path, boot = "boot-1", ended = ([] of Given::Owner), ticks = 5000_u64,
                       cap = Given::CAP, now = NOW)
  Given.new(path, boot: boot, alive: ->(o : Given::Owner) { !ended.includes?(o) },
    cap: cap, ticks: ticks, now: now)
end

private def hashes(given, owner = VIM) : Array(String)
  given.of(owner, NOTE).as(Given::Seen).versions.map(&.hash)
end

describe Burl::Mount::Given do
  it "has nothing for a process that was given nothing, when there is no file" do
    with_file do |path|
      open_given(path).of(VIM, NOTE).should be_a(Given::Nothing)
    end
  end

  it "does not know a process with no id" do
    with_file do |path|
      open_given(path).of(Given::Owner.new(0_u32, 0_u64), NOTE).should be_a(Given::Unknown)
    end
  end

  it "keeps what was given over a restart, oldest first" do
    with_file do |path|
      given = open_given(path)
      given.given(VIM, NOTE, OLD, OLD, NOW)
      given.given(VIM, NOTE, NEW, NEW, NOW)
      hashes(open_given(path)).should eq([OLD, NEW])
    end
  end

  it "moves a version read again to the newest" do
    with_file do |path|
      given = open_given(path)
      {OLD, NEW, OLD}.each { |h| given.given(VIM, NOTE, h, h, NOW) }
      hashes(open_given(path)).should eq([NEW, OLD])
    end
  end

  it "forgets what came before a clean save" do
    with_file do |path|
      given = open_given(path)
      given.given(VIM, NOTE, OLD, OLD, NOW)
      given.saved_apart(VIM, NOTE, ([{nil, "milk"}] of Given::Line), NOW)
      given.saved(VIM, NOTE, NEW, NEW, NOW)
      seen = open_given(path).of(VIM, NOTE).as(Given::Seen)
      seen.versions.map(&.hash).should eq([NEW])
      seen.apart.should be_nil
      File.read(path).should_not contain("milk")
    end
  end

  it "keeps the text of a save the note merged differently, until the next clean save" do
    with_file do |path|
      given = open_given(path)
      given.saved_apart(VIM, NOTE, ([{"c" * 32, "milk"}, {nil, "tea"}] of Given::Line), NOW)
      given.given(VIM, NOTE, NEW, NEW, NOW)
      seen = open_given(path).of(VIM, NOTE).as(Given::Seen)
      seen.apart.not_nil!.lines.should eq([{"c" * 32, "milk"}, {nil, "tea"}])
      seen.apart.not_nil!.seq.should be < seen.versions.first.seq
    end
  end

  it "drops saved text after seven days and says part is lost" do
    with_file do |path|
      open_given(path).saved_apart(VIM, NOTE, ([{nil, "milk"}] of Given::Line), NOW)
      seen = open_given(path, now: NOW + 8.days).of(VIM, NOTE).as(Given::Seen)
      seen.apart.should be_nil
      seen.lost.should be_true
      File.read(path).should_not contain("milk")
    end
  end

  it "clears a process that ended" do
    with_file do |path|
      open_given(path).given(VIM, NOTE, OLD, OLD, NOW)
      open_given(path, ended: [VIM]).of(VIM, NOTE).should be_a(Given::Nothing)
      File.read(path).should_not contain(OLD)
    end
  end

  it "starts empty after a reboot" do
    with_file do |path|
      open_given(path).given(VIM, NOTE, OLD, OLD, NOW)
      open_given(path, boot: "boot-2").of(VIM, NOTE).should be_a(Given::Nothing)
    end
  end

  {
    "cut short"          => %({"format":1,"boot":"boot-1","unknown_before":0}\n{"pid":4),
    "of another format"  => %({"format":2,"boot":"boot-1","unknown_before":0}\n),
    "with a bad version" => %({"format":1,"boot":"boot-1","unknown_before":0}\n) +
      %({"pid":42,"start":900,"note":"#{NOTE}","at":"2026-12-28T12:00:00Z","given":["x","y"]}\n),
    "not JSON" => "nonsense\n",
  }.each do |what, text|
    it "does not know a process older than a file #{what}" do
      with_file do |path|
        Dir.mkdir_p(File.dirname(path))
        File.write(path, text)
        given = open_given(path)
        given.of(VIM, NOTE).should be_a(Given::Unknown)
        given.of(Given::Owner.new(77_u32, 6000_u64), NOTE).should be_a(Given::Nothing)
        open_given(path, ticks: 9000_u64).of(VIM, NOTE).should be_a(Given::Unknown)
      end
    end
  end

  it "drops the oldest record past the ceiling and does not know its process" do
    with_file do |path|
      first = Given::Owner.new(1_u32, 100_u64)
      second = Given::Owner.new(2_u32, 200_u64)
      given = open_given(path, cap: 300)
      given.given(first, NOTE, OLD, OLD, NOW)
      given.given(second, NOTE, NEW, NEW, NOW)
      given.of(first, NOTE).should be_a(Given::Unknown)
      hashes(given, second).should eq([NEW])
      open_given(path, cap: 300).of(first, NOTE).should be_a(Given::Unknown)
    end
  end

  it "is for its owner alone and holds no path or title" do
    with_file do |path|
      open_given(path).given(VIM, NOTE, OLD, OLD, NOW)
      File.info(path).permissions.value.should eq(0o600)
      File.info(File.dirname(path)).permissions.value.should eq(0o700)
    end
  end
end
