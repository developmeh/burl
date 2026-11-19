require "./spec_helper"
require "../src/burl_ui/shader_trust"

# Plan 186, TR2: the trust store is merged on save and replaced
# atomically, so another burl cannot bring back a revoked record and an
# interrupted save cannot empty the file.
private alias Store = Burl::UI::ShaderTrust::Store

class Burl::UI::ShaderTrust::Store
  class_property tm_fail_before_rename = false
  class_property tm_wait : Time::Span? = nil

  protected def self.before_rename(temp : String) : Nil
    raise IO::Error.new("stopped before the rename (spec)") if tm_fail_before_rename
  end

  protected def self.lock_wait : Time::Span
    tm_wait || LOCK_WAIT
  end
end

private def with_trust_dir(&)
  dir = File.tempname("burl-trust-merge")
  Dir.mkdir_p(dir)
  begin
    yield File.join(dir, "shader_trust.json"), dir
  ensure
    Store.tm_fail_before_rename = false
    Store.tm_wait = nil
    FileUtils.rm_rf(dir)
  end
end

private def on_disk(path : String) : Hash(String, String)
  Store.load(path).trusted
end

describe "ShaderTrust::Store#save merges (plan 186, TR2)" do
  # The AC, as two Store instances over one path.
  it "keeps a revoke made by another store after this one loaded" do
    with_trust_dir do |path|
      first = Store.new
      first.trust!("X", "dx")
      first.trust!("Y", "dy")
      first.save(path)
      second = Store.load(path)
      first.revoke!("X")
      first.save(path)
      second.trust!("Z", "dz")
      second.save(path)
      on_disk(path).should eq({"Y" => "dy", "Z" => "dz"})
    end
  end

  # The control: the same sequence with the second store saving its whole
  # snapshot, which is what master's save did, brings X back.
  it "would bring X back if the second store wrote its snapshot (the bug, as a control)" do
    with_trust_dir do |path|
      first = Store.new
      first.trust!("X", "dx")
      first.trust!("Y", "dy")
      first.save(path)
      second = Store.load(path)
      first.revoke!("X")
      first.save(path)
      second.trust!("Z", "dz")
      File.write(path, second.to_json)
      on_disk(path).has_key?("X").should be_true
    end
  end

  it "applies one process's own decisions in the order it made them" do
    with_trust_dir do |path|
      store = Store.new
      store.trust!("X", "dx")
      store.revoke!("X")
      store.trust!("W", "dw")
      store.save(path)
      on_disk(path).should eq({"W" => "dw"})
    end
  end

  it "takes the merged records as its own view, so it sees other burls' decisions" do
    with_trust_dir do |path|
      first = Store.new
      first.trust!("X", "dx")
      first.save(path)
      second = Store.load(path)
      first.revoke!("X")
      first.save(path)
      second.trusted?("X", "dx").should be_true # the fixture: loaded before the revoke
      second.trust!("Z", "dz")
      second.save(path)
      second.trusted?("X", "dx").should be_false
      second.trusted?("Z", "dz").should be_true
    end
  end

  it "does not apply a decision twice: a second save writes only what came after the first" do
    with_trust_dir do |path|
      mine = Store.new
      mine.trust!("X", "dx")
      mine.save(path)
      other = Store.load(path)
      other.revoke!("X")
      other.save(path)
      mine.save(path) # nothing new from mine
      on_disk(path).has_key?("X").should be_false
    end
  end

  # The AC with two real processes: this spec binary, run again as the
  # other burl (support/child_modes.cr, "trust_revoke").
  it "keeps a revoke made by another process after this one loaded" do
    with_trust_dir do |path|
      first = Store.new
      first.trust!("X", "dx")
      first.trust!("Y", "dy")
      first.save(path)
      mine = Store.load(path)
      said = IO::Memory.new
      status = Process.run(Process.executable_path.not_nil!,
        env: {"BURL_UI_SPEC_MODE" => "trust_revoke", "BURL_UI_SPEC_TRUST_PATH" => path,
              "BURL_UI_SPEC_TRUST_KEY" => "X"},
        output: said, error: Process::Redirect::Inherit)
      status.success?.should be_true
      said.to_s.should eq("revoked\n") # the fixture: the other process ran and saved
      on_disk(path).has_key?("X").should be_false
      mine.trust!("Z", "dz")
      mine.save(path)
      on_disk(path).should eq({"Y" => "dy", "Z" => "dz"})
    end
  end
end

describe "ShaderTrust::Store#save replaces the file (plan 186, TR2)" do
  it "leaves the previous file intact when stopped between the temporary and the rename" do
    with_trust_dir do |path, dir|
      store = Store.new
      store.trust!("X", "dx")
      store.save(path)
      before = File.read(path)
      store.trust!("Y", "dy")
      Store.tm_fail_before_rename = true
      expect_raises(IO::Error, "stopped before the rename") { store.save(path) }
      File.read(path).should eq(before)
      Dir.children(dir).select(&.ends_with?(".tmp")).should be_empty
      Store.tm_fail_before_rename = false
      store.save(path) # the decision was kept, so a later save records it
      on_disk(path).should eq({"X" => "dx", "Y" => "dy"})
    end
  end

  it "waits for another burl's save, and raises rather than writing past a held lock" do
    with_trust_dir do |path, dir|
      store = Store.new
      store.trust!("X", "dx")
      store.save(path)
      Store.tm_wait = 50.milliseconds
      File.open(File.join(dir, ".shader_trust.json.lock"), "a") do |held|
        held.flock_exclusive(blocking: false) # stands in for another burl mid-save
        store.trust!("Y", "dy")
        expect_raises(IO::TimeoutError) { store.save(path) }
        on_disk(path).should eq({"X" => "dx"})
      end
      store.save(path)
      on_disk(path).should eq({"X" => "dx", "Y" => "dy"})
    end
  end
end

# burl-shaderedit's catch: `#reauthor!` (your own edit carries its trust to
# the new digest) must be a move that holds only if the file still says the
# old digest. As a plain trust it would undo another burl's revoke with a
# new digest, which is TR2 itself.
describe "ShaderTrust::Store#reauthor! merges as a conditional move (plan 186, TR2)" do
  it "is dropped when another burl revoked the file between this one's load and its save" do
    with_trust_dir do |path|
      first = Store.new
      first.trust!("X", "d0")
      first.save(path)
      mine = Store.load(path)
      other = Store.load(path)
      other.revoke!("X")
      other.save(path)
      mine.reauthor!("X", "d0", "d1").should be_true # the fixture: in memory it still held d0
      mine.save(path)
      on_disk(path).has_key?("X").should be_false
      mine.trusted?("X", "d1").should be_false
    end
  end

  it "moves the record when nothing changed it meanwhile (the control)" do
    with_trust_dir do |path|
      first = Store.new
      first.trust!("X", "d0")
      first.save(path)
      mine = Store.load(path)
      mine.reauthor!("X", "d0", "d1").should be_true
      mine.save(path)
      on_disk(path).should eq({"X" => "d1"})
    end
  end

  it "is dropped when another burl moved the record to a different digest meanwhile" do
    with_trust_dir do |path|
      first = Store.new
      first.trust!("X", "d0")
      first.save(path)
      mine = Store.load(path)
      other = Store.load(path)
      other.trust!("X", "d2")
      other.save(path)
      mine.reauthor!("X", "d0", "d1").should be_true
      mine.save(path)
      on_disk(path).should eq({"X" => "d2"})
    end
  end
end

# burl-support's break pass: the first copy of Settings' replace cut a
# symlinked trust file and lost its mode.
describe "ShaderTrust::Store#save keeps the file's link and mode (plan 186, TR2)" do
  it "writes through a symlink, so the link stays a link and its target holds the records" do
    with_trust_dir do |path, dir|
      real = File.join(dir, "managed.json")
      File.write(real, %({"trusted":{}}))
      File.symlink(real, path)
      store = Store.load(path)
      store.trust!("X", "dx")
      store.save(path)
      File.symlink?(path).should be_true
      Store.load(real).trusted.should eq({"X" => "dx"})
    end
  end

  it "keeps an existing file's permissions" do
    with_trust_dir do |path|
      File.write(path, %({"trusted":{}}))
      File.chmod(path, 0o600)
      store = Store.load(path)
      store.trust!("X", "dx")
      store.save(path)
      File.info(path).permissions.value.should eq(0o600)
    end
  end

  # The third property TR2's first copy lost (plan 186 backlog, the shared
  # `AtomicReplace`): a writable trust file in a directory that refuses a
  # temporary is written in place.
  it "writes a writable file in place when its directory is read-only" do
    with_trust_dir do |_path, dir|
      config = File.join(dir, "config")
      Dir.mkdir_p(config)
      path = File.join(config, "trust.json")
      File.write(path, %({"trusted":{}}))
      File.chmod(path, 0o644)
      File.chmod(config, 0o555)
      begin
        store = Store.load(path)
        store.trust!("X", "dx")
        store.save(path)
        Store.load(path).trusted.should eq({"X" => "dx"})
        File.info(path).permissions.value.should eq(0o644)
        Dir.children(config).should eq(["trust.json"]) # no temporary, no lock file
      ensure
        File.chmod(config, 0o755)
      end
    end
  end
end

# See backend's identity_atomic_spec sweep example: the same, for the
# shader-trust store (plan 186 backlog, `AtomicReplace.sweep_temporaries`).
describe "ShaderTrust::Store#save sweeps a dead writer's temporaries (plan 186)" do
  it "deletes a dead writer's temporary and keeps a live one's" do
    with_trust_dir do |path, dir|
      dead = Process.new("true").tap(&.wait).pid
      writer = Process.new("sleep", ["60"])
      begin
        stale = File.join(dir, ".shader_trust.json.#{dead}.#{Random::Secure.hex(4)}.tmp")
        live = File.join(dir, ".shader_trust.json.#{writer.pid}.#{Random::Secure.hex(4)}.tmp")
        other = File.join(dir, ".settings.json.#{dead}.#{Random::Secure.hex(4)}.tmp")
        [stale, live, other].each { |temp| File.write(temp, "x") }
        store = Store.new
        store.trust!("X", "dx")
        store.save(path)
        File.exists?(stale).should be_false
        File.exists?(live).should be_true
        File.exists?(other).should be_true
      ensure
        writer.terminate
        writer.wait
      end
    end
  end
end
