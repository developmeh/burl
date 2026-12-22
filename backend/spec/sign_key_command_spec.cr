require "./identity_spec"
require "../src/burl/cli"

# Plan 2622, CH4: `burl-backend sign-key PATH`, one example for each row of
# the table Paul answered (REVIEW 2906), and the Serve panel's other
# outcomes. A real ssh-agent and real keys (`IdentitySpecAgent`).

private class SkcRig
  getter agent : IdentitySpecAgent
  getter key : String
  getter path : String

  def initialize(@agent)
    @key = @agent.keygen("ed25519", "owner")
    root = @agent.root(@key)
    @agent.store.update! { |config| config.global = root }
    @path = File.join(@agent.dir, "notes.burl")
    Burl::Database.create(@path).close
  end

  def root : Burl::Identity::Root
    @agent.root(@key)
  end

  # Gives the key's file a passphrase, after which only an agent signs.
  def lock! : Nil
    @agent.run("ssh-keygen", ["-q", "-p", "-P", "", "-N", "hunter2", "-f", @key])
  end

  def run(socket : String? = @agent.socket, path : String = @path, timeout : Time::Span = 60.seconds) : {Int32, String, String}
    stdout, stderr = IO::Memory.new, IO::Memory.new
    code = Burl::SignKeyCLI.run(path, Burl::Identity::Store.new(@agent.config_dir, socket, timeout), stdout, stderr)
    {code, stdout.to_s, stderr.to_s}
  end

  # What a serve of this file would carry now.
  def stored : Burl::Serve::HostStatement::Sent?
    Burl::Serve::HostStatement.stored(root, Burl::Serve::HostKey.load.pair)
  end
end

private def skc_rig(&)
  agent = IdentitySpecAgent.new
  names = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}
  saved = names.map { |name| {name, ENV[name]?} }
  names.each { |name| ENV[name] = File.join(agent.dir, name.downcase) }
  begin
    yield SkcRig.new(agent)
  ensure
    saved.each { |(name, value)| value ? (ENV[name] = value) : ENV.delete(name) }
    agent.close
  end
end

private SKC_SIGNED = {0, "This computer's key is signed.\n", ""}

private def skc_nothing(rig : SkcRig, answer : {Int32, String, String}, sentence : String) : Nil
  answer.should eq({1, "", "#{sentence}\n"})
  rig.stored.should be_nil
end

describe "burl-backend sign-key PATH" do
  it "signs through the agent that holds the key, and a second run keeps the same signature" do
    skc_rig do |rig|
      rig.agent.add(rig.key)
      rig.lock!
      rig.run.should eq(SKC_SIGNED)
      sent = rig.stored.should_not be_nil
      rig.run(socket: nil).should eq(SKC_SIGNED)
      rig.stored.should eq(sent)
    end
  end

  it "signs with the key's file when it has no passphrase, with no agent and with one that does not hold it" do
    skc_rig do |rig|
      rig.run(socket: nil).should eq(SKC_SIGNED)
      rig.stored.should_not be_nil
      File.delete(Burl::Serve::HostStatement.path(rig.root.fingerprint))
      rig.run.should eq(SKC_SIGNED)
      rig.stored.should_not be_nil
    end
  end

  it "signs nothing when no agent runs and the key's file has a passphrase" do
    skc_rig do |rig|
      rig.lock!
      skc_nothing(rig, rig.run(socket: nil), "No ssh-agent is running. Start one and add your key, then run this again.")
    end
  end

  it "signs nothing when the agent does not hold a key whose file has a passphrase" do
    skc_rig do |rig|
      rig.lock!
      skc_nothing(rig, rig.run, "Your key is not in ssh-agent. Run ssh-add, then run this again.")
    end
  end

  # `ssh-add -c` asks before each signature. Nothing can ask here, which the
  # agent answers as a declined confirm.
  it "says the key did not sign when the agent holds it and declines" do
    skc_rig do |rig|
      rig.agent.run("ssh-add", ["-c", rig.key])
      rig.lock!
      skc_nothing(rig, rig.run, "Your key did not sign. Nothing changed.")
    end
  end

  it "says so when the agent does not answer" do
    skc_rig do |rig|
      rig.lock!
      silent = File.join(rig.agent.dir, "silent.sock")
      server = UNIXServer.new(silent)
      begin
        skc_nothing(rig, rig.run(socket: silent, timeout: 300.milliseconds),
          "ssh-agent did not answer. If it is asking for a passphrase, answer it, then run this again.")
      ensure
        server.close
      end
    end
  end

  it "says so for a file its user has no key for" do
    skc_rig do |rig|
      rig.agent.store.update! { |config| config.global = nil }
      skc_nothing(rig, rig.run, "You have no key for #{rig.path}. Run this as the user that runs serve.")
    end
  end

  it "does not open the file, and takes no file that is not a notebook" do
    skc_rig do |rig|
      before = File.info(rig.path).modification_time
      text = File.read(rig.path)
      rig.run(socket: nil)
      File.read(rig.path).should eq(text)
      File.info(rig.path).modification_time.should eq(before)
      Dir.glob("#{rig.path}-*").should be_empty
    end
    skc_rig do |rig|
      other = File.join(rig.agent.dir, "letter.txt")
      File.write(other, "not a notebook")
      {other => "#{other} is not a burl notebook", File.join(rig.agent.dir, "missing.burl") => "missing.burl"}.each do |path, said|
        stderr = IO::Memory.new
        Burl::CLI.run(["sign-key", path], IO::Memory.new, stderr).should eq(1)
        stderr.to_s.should contain(said)
        rig.stored.should be_nil
      end
    end
  end

  it "takes one path" do
    [["sign-key"], ["sign-key", "a.burl", "b.burl"]].each do |argv|
      stderr = IO::Memory.new
      Burl::CLI.run(argv, IO::Memory.new, stderr).should_not eq(0)
      stderr.to_s.should contain("burl-backend sign-key PATH")
    end
  end
end
