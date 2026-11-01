require "./spec_helper"
# The narrow require, as in `ed25519_spec.cr`: the whole shard pulls in a
# gmp link that burl does not otherwise need.
require "openssl_ext/pkey/ed25519"

# A real ssh-agent, started for one example on a socket in its own
# directory, with keys made by the real ssh-keygen in that directory. HOME
# points there too, so neither tool can reach the ~/.ssh or the agent of
# whoever runs the suite. A missing tool fails the example by name rather
# than skipping it: an example that skipped would read as one that passed.
class SshAgentSpecAgent
  getter dir : String
  getter socket : String

  def self.tool(name : String) : String
    Process.find_executable(name) || raise "#{name} is not on PATH; the ssh-agent specs need OpenSSH's tools (openssh in the check's nativeBuildInputs)"
  end

  def initialize
    @dir = File.tempname("burl-ssh-agent")
    Dir.mkdir(@dir, 0o700)
    @socket = File.join(@dir, "agent.sock")
    @log = File.open(File.join(@dir, "agent.log"), "w")
    @process = Process.new(self.class.tool("ssh-agent"), ["-D", "-a", @socket], output: @log, error: @log)
    deadline = Time.instant + 5.seconds
    until File.exists?(@socket)
      raise "ssh-agent (pid #{@process.pid}) made no socket in 5 s: #{File.read(@log.path)}" if Time.instant > deadline
      sleep 10.milliseconds
    end
  end

  def env : Hash(String, String?)
    {"SSH_AUTH_SOCK" => @socket, "HOME" => @dir, "DISPLAY" => nil} of String => String?
  end

  def run(name : String, args : Array(String), extra_env = {} of String => String?) : String
    output = IO::Memory.new
    status = Process.run(self.class.tool(name), args, env: env.merge(extra_env), output: output, error: output)
    raise "#{name} #{args.join(' ')} exited #{status.exit_code}: #{output}" unless status.success?
    output.to_s
  end

  # Writes a passwordless key and returns its path.
  def keygen(type : String, name : String, comment : String) : String
    path = File.join(@dir, name)
    run("ssh-keygen", ["-q", "-t", type, "-N", "", "-C", comment, "-f", path])
    path
  end

  def add(path : String) : Nil
    run("ssh-add", [path])
  end

  # ssh-add -x and -X read the password through SSH_ASKPASS, which this
  # points at a script that prints it.
  def lock : Nil
    run("ssh-add", ["-x"], askpass)
  end

  def unlock : Nil
    run("ssh-add", ["-X"], askpass)
  end

  private def askpass : Hash(String, String?)
    script = File.join(@dir, "askpass.sh")
    File.write(script, "#!/bin/sh\necho spec-lock-password\n")
    File.chmod(script, 0o700)
    {"SSH_ASKPASS" => script, "SSH_ASKPASS_REQUIRE" => "force"} of String => String?
  end

  # The blob `ssh-keygen -y` reads out of the key file: the public half in
  # SSH wire form, as an agent lists it.
  def public_blob(path : String) : Bytes
    Base64.decode(run("ssh-keygen", ["-y", "-f", path]).split[1])
  end

  def fingerprint(path : String) : String
    run("ssh-keygen", ["-l", "-E", "sha256", "-f", path]).split[1]
  end

  # By pid: the agent is this example's own child.
  def stop : Nil
    @process.terminate unless @process.terminated?
    @process.wait
    @log.close
    FileUtils.rm_rf(@dir)
  end
end

def with_ssh_agent(&)
  agent = SshAgentSpecAgent.new
  begin
    yield agent
  ensure
    agent.stop
  end
end

describe Burl::SshAgent do
  it "lists the Ed25519 key ssh-add loaded, as ssh-keygen reads it" do
    with_ssh_agent do |agent|
      key = agent.keygen("ed25519", "id_ed25519", "spec key")
      agent.add(key)

      Burl::SshAgent::Client.open(agent.socket) do |client|
        ids = client.ed25519_identities
        ids.size.should eq 1
        ids[0].comment.should eq "spec key"
        ids[0].blob.should eq agent.public_blob(key)
        ids[0].fingerprint.should eq agent.fingerprint(key)
        ids[0].public_key.size.should eq 32
      end
    end
  end

  it "signs with the agent's key, and openssl_ext verifies the signature" do
    with_ssh_agent do |agent|
      agent.add(agent.keygen("ed25519", "id_ed25519", "spec key"))

      Burl::SshAgent::Client.open(agent.socket) do |client|
        id = client.ed25519_identities.first
        signature = client.sign(id, "a line of a note")
        public_key = OpenSSL::PKey::Ed25519.from_raw_public_key(id.public_key)

        signature.size.should eq 64
        public_key.verify(signature, "a line of a note").should be_true
        public_key.verify(signature, "a line of a note!").should be_false
      end
    end
  end

  it "adds a key burl generated, and signs with it" do
    with_ssh_agent do |agent|
      key = OpenSSL::PKey::Ed25519.generate
      Burl::SshAgent::Client.open(agent.socket) do |client|
        client.add_ed25519(key.raw_private_key, key.raw_public_key, "burl spec")

        id = client.ed25519_identities.find! { |i| i.public_key == key.raw_public_key }
        id.comment.should eq "burl spec"
        key.public_key.verify(client.sign(id, "x"), "x").should be_true
      end
      # The real ssh-add sees the key the client added.
      agent.run("ssh-add", ["-L"]).should contain Base64.strict_encode(Burl::SshAgent::Identity.ed25519(key.raw_public_key).blob)
    end
  end

  describe "with no agent" do
    it "refuses when SSH_AUTH_SOCK is unset" do
      expect_raises(Burl::SshAgent::NoAgent, /SSH_AUTH_SOCK is not set/) { Burl::SshAgent::Client.connect(nil) }
      expect_raises(Burl::SshAgent::NoAgent, /SSH_AUTH_SOCK is not set/) { Burl::SshAgent::Client.connect("") }
    end

    it "refuses when nothing answers on the socket" do
      with_ssh_agent do |agent|
        missing = File.join(agent.dir, "nobody.sock")
        expect_raises(Burl::SshAgent::NoAgent, /No ssh-agent answers on #{Regex.escape(missing)}/) do
          Burl::SshAgent::Client.connect(missing)
        end
      end
    end

    it "refuses a socket path too long to be a socket address" do
      long = "/tmp/" + "a" * 120 + "/agent.sock"
      expect_raises(Burl::SshAgent::NoAgent, /No ssh-agent answers on .*maximum size/) { Burl::SshAgent::Client.connect(long) }
    end
  end

  describe "with a locked agent" do
    it "lists no keys and refuses to sign or add, then signs once unlocked" do
      with_ssh_agent do |agent|
        agent.add(agent.keygen("ed25519", "id_ed25519", "spec key"))
        Burl::SshAgent::Client.open(agent.socket) do |client|
          id = client.ed25519_identities.first
          agent.lock

          client.identities.should be_empty
          expect_raises(Burl::SshAgent::Refused, /agent is locked.*ssh-add -X/) { client.sign(id, "x") }
          key = OpenSSL::PKey::Ed25519.generate
          expect_raises(Burl::SshAgent::Refused, /locked\? Run ssh-add -X/) do
            client.add_ed25519(key.raw_private_key, key.raw_public_key, "burl spec")
          end

          agent.unlock
          OpenSSL::PKey::Ed25519.from_raw_public_key(id.public_key).verify(client.sign(id, "x"), "x").should be_true
        end
      end
    end
  end

  it "refuses to sign with a key the agent does not hold, saying to run ssh-add" do
    with_ssh_agent do |agent|
      agent.add(agent.keygen("ed25519", "id_ed25519", "loaded"))
      other = Burl::SshAgent::Identity.ed25519(OpenSSL::PKey::Ed25519.generate.raw_public_key)

      Burl::SshAgent::Client.open(agent.socket) do |client|
        expect_raises(Burl::SshAgent::Refused, /not loaded.*Run ssh-add to load it/) { client.sign(other, "x") }
      end
    end
  end

  describe "with a key that is not Ed25519" do
    it "lists it with its type, and leaves it out of the Ed25519 keys" do
      with_ssh_agent do |agent|
        agent.add(agent.keygen("ecdsa", "id_ecdsa", "ecdsa key"))
        agent.add(agent.keygen("ed25519", "id_ed25519", "ed key"))

        Burl::SshAgent::Client.open(agent.socket) do |client|
          client.identities.map(&.key_type).sort!.should eq ["ecdsa-sha2-nistp256", "ssh-ed25519"]
          client.ed25519_identities.map(&.comment).should eq ["ed key"]
        end
      end
    end

    it "refuses to sign with it before asking the agent" do
      with_ssh_agent do |agent|
        agent.add(agent.keygen("ecdsa", "id_ecdsa", "ecdsa key"))
        ecdsa = Burl::SshAgent::Client.open(agent.socket, &.identities.first)

        sent = IO::Memory.new
        client = Burl::SshAgent::Client.new(IO::Stapled.new(IO::Memory.new, sent))
        expect_raises(Burl::SshAgent::NotEd25519, /ecdsa-sha2-nistp256 key; burl signs with Ed25519 keys only/) do
          client.sign(ecdsa, "x")
        end
        sent.size.should eq 0
      end
    end
  end

  # Answers OpenSSH's agent never gives, written by hand: other agents
  # (gpg-agent, a password manager's) speak the same protocol.
  describe "with an answer it cannot use" do
    it "refuses an answer longer than an agent may send" do
      reply = IO::Memory.new
      reply.write_bytes((Burl::SshAgent::MAX_MESSAGE + 1).to_u32, IO::ByteFormat::BigEndian)
      reply.rewind
      client = Burl::SshAgent::Client.new(IO::Stapled.new(reply, IO::Memory.new))
      expect_raises(Burl::SshAgent::ProtocolError, /over the 262144-byte limit/) { client.identities }
    end

    it "refuses a list of keys that ends early" do
      client = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::IDENTITIES) { |w| w.uint32(1) })
      expect_raises(Burl::SshAgent::ProtocolError, /ends 4 bytes early/) { client.identities }
    end

    it "says the agent is locked when it will not list its keys" do
      client = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::FAILURE) { })
      expect_raises(Burl::SshAgent::Refused, /would not list its keys: is the agent locked\?/) { client.identities }
    end

    it "refuses a signature that is not Ed25519, or not 64 bytes" do
      id = Burl::SshAgent::Identity.ed25519(Bytes.new(32))
      [{"rsa-sha2-512", 64, /signed with rsa-sha2-512, not ssh-ed25519/},
       {"ssh-ed25519", 63, /64 bytes, ssh-agent sent 63/}].each do |algorithm, size, message|
        client = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::SIGN_RESPONSE) do |w|
          w.string(Burl::SshAgent::Writer.build { |s| s.string(algorithm); s.string(Bytes.new(size)) })
        end)
        expect_raises(Burl::SshAgent::ProtocolError, message) { client.sign(id, "x") }
      end
    end

    it "refuses an answer of the wrong type, an empty one, and one cut off" do
      success = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::SUCCESS) { })
      expect_raises(Burl::SshAgent::ProtocolError, /type 6 where a list of keys \(type 12\)/) { success.identities }
      id = Burl::SshAgent::Identity.ed25519(Bytes.new(32))
      to_sign = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::SUCCESS) { })
      expect_raises(Burl::SshAgent::ProtocolError, /type 6 where a signature \(type 14\)/) { to_sign.sign(id, "x") }
      to_add = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::SIGN_RESPONSE) { })
      expect_raises(Burl::SshAgent::ProtocolError, /type 14 where success \(type 6\)/) { to_add.add_ed25519(Bytes.new(32), Bytes.new(32), "") }
      empty = ssh_agent_canned(Bytes[0, 0, 0, 0])
      expect_raises(Burl::SshAgent::ProtocolError, /an empty message/) { empty.identities }
      expect_raises(Burl::SshAgent::ProtocolError, /closed the connection/) { ssh_agent_canned(Bytes.empty).identities }
    end

    it "refuses an Ed25519 key that is not 32 bytes" do
      short = Burl::SshAgent::Identity.ed25519(Bytes.new(31))
      expect_raises(Burl::SshAgent::ProtocolError, /32 bytes, this one is 31/) { short.public_key }
    end

    it "gives up on an agent that does not answer" do
      ours, theirs = UNIXSocket.pair
      ours.read_timeout = 50.milliseconds
      client = Burl::SshAgent::Client.new(ours)
      expect_raises(Burl::SshAgent::Refused, /did not answer within/) { client.identities }
    ensure
      ours.try &.close
      theirs.try &.close
    end
  end

  it "refuses to add a key whose halves are not 32 bytes each" do
    client = ssh_agent_canned(Bytes.empty)
    expect_raises(ArgumentError, /private key is 32 bytes, not 64/) { client.add_ed25519(Bytes.new(64), Bytes.new(32), "") }
    expect_raises(ArgumentError, /public key is 32 bytes, not 31/) { client.add_ed25519(Bytes.new(32), Bytes.new(31), "") }
  end
end

# One framed agent message: its length, then its type and contents.
def ssh_agent_message(type : UInt8, &) : Bytes
  body = Burl::SshAgent::Writer.build do |w|
    w.byte(type)
    yield w
  end
  Burl::SshAgent::Writer.build { |w| w.string(body) }
end

# A client whose agent gives these answers, in order, to whatever it asks.
def ssh_agent_canned(*replies : Bytes) : Burl::SshAgent::Client
  answers = IO::Memory.new
  replies.each { |r| answers.write(r) }
  answers.rewind
  Burl::SshAgent::Client.new(IO::Stapled.new(answers, IO::Memory.new))
end
