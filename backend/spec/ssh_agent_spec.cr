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

  # `confirm` is the body of the script the agent runs to ask whether a key
  # added with `ssh-add -c` may sign: exit 0 approves, anything else
  # declines. Without one the agent has no way to ask, and declines. The
  # agent gets no DISPLAY either way, so it never reaches the desktop.
  def initialize(confirm : String? = nil)
    @dir = File.tempname("burl-ssh-agent")
    Dir.mkdir(@dir, 0o700)
    @socket = File.join(@dir, "agent.sock")
    @log = File.open(File.join(@dir, "agent.log"), "w")
    agent_env = {"DISPLAY" => nil, "WAYLAND_DISPLAY" => nil, "SSH_ASKPASS" => nil, "SSH_ASKPASS_REQUIRE" => nil} of String => String?
    if confirm
      script = File.join(@dir, "confirm.sh")
      File.write(script, "#!/bin/sh\n#{confirm}\n")
      File.chmod(script, 0o700)
      agent_env.merge!({"SSH_ASKPASS" => script, "SSH_ASKPASS_REQUIRE" => "force"})
    end
    @process = Process.new(self.class.tool("ssh-agent"), ["-D", "-a", @socket], env: agent_env, output: @log, error: @log)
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

  # Adds a key the agent asks about before every signature.
  def add_confirmed(path : String) : Nil
    run("ssh-add", ["-c", path])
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

# An IO that keeps the slices written to it rather than copies, so a spec
# can look at the client's own buffer after the client is done with it.
# Slices of 8 bytes or fewer are not kept: they can point into a stack
# frame that has since returned.
class SshAgentSpecCapture < IO
  getter writes = [] of Bytes
  getter? sent_seed = false

  def self.holds?(slice : Bytes, needle : Bytes) : Bool
    (0..slice.size - needle.size).any? { |i| slice[i, needle.size] == needle }
  end

  def initialize(reply : Bytes, @seed : Bytes)
    @reply = IO::Memory.new(reply)
  end

  def read(slice : Bytes) : Int32
    @reply.read(slice)
  end

  def write(slice : Bytes) : Nil
    @sent_seed ||= self.class.holds?(slice, @seed)
    @writes << slice if slice.size > 8
  end
end

def with_ssh_agent(confirm : String? = nil, &)
  agent = SshAgentSpecAgent.new(confirm)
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

    # A non-blocking AF_UNIX connect to a full backlog fails with EAGAIN
    # rather than waiting (measured on Linux 6.12 with Crystal 1.21), so an
    # agent that has stopped accepting cannot hang the connect. If that
    # changes, the watchdog fails this example instead of hanging it.
    it "refuses at once when the agent's backlog is full" do
      dir = File.tempname("burl-backlog")
      Dir.mkdir(dir, 0o700)
      path = File.join(dir, "s.sock")
      server = UNIXServer.new(path, backlog: 1)
      held = [] of Burl::SshAgent::Client
      outcomes = Array.new(3) do
        done = Channel(String).new
        spawn do
          held << Burl::SshAgent::Client.connect(path, 300.milliseconds)
          done.send "connected"
        rescue ex : Burl::SshAgent::NoAgent
          done.send "NoAgent: #{ex.message}"
        end
        select
        when outcome = done.receive then outcome
        when timeout(3.seconds) then "still blocked after 3 s"
        end
      end
      # The backlog holds two connects: the presence control.
      outcomes[0, 2].should eq ["connected", "connected"]
      outcomes[2].should match /^NoAgent: No ssh-agent answers on /
    ensure
      held.try &.each(&.close)
      server.try &.close
      FileUtils.rm_rf(dir) if dir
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
          expect_raises(Burl::SshAgent::Refused, /the agent is locked \(run ssh-add -X\)/) { client.sign(id, "x") }
          key = OpenSSL::PKey::Ed25519.generate
          expect_raises(Burl::SshAgent::Refused, /would not add .*may be locked \(run ssh-add -X\)/) do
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
        expect_raises(Burl::SshAgent::Refused, /The key is not loaded \(run ssh-add\)/) { client.sign(other, "x") }
      end
    end
  end

  describe "with a key added with ssh-add -c" do
    it "signs when the agent's confirmation approves" do
      with_ssh_agent(confirm: "exit 0") do |agent|
        agent.add_confirmed(agent.keygen("ed25519", "id_ed25519", "confirmed"))
        Burl::SshAgent::Client.open(agent.socket) do |client|
          id = client.ed25519_identities.first
          OpenSSL::PKey::Ed25519.from_raw_public_key(id.public_key).verify(client.sign(id, "x"), "x").should be_true
        end
      end
    end

    it "says a confirmation was declined or could not be shown" do
      [{"exit 1", "declined"}, {nil, "no askpass"}].each do |confirm, label|
        with_ssh_agent(confirm: confirm) do |agent|
          agent.add_confirmed(agent.keygen("ed25519", "id_ed25519", label))
          Burl::SshAgent::Client.open(agent.socket) do |client|
            id = client.ed25519_identities.first
            expect_raises(Burl::SshAgent::Refused, /asks for a confirmation that was declined or could not be shown \(a key added with ssh-add -c needs an askpass program\)/) do
              client.sign(id, "x")
            end
          end
        end
      end
    end

    # The agent answers a request that timed out once its confirmation
    # comes back. Read on the same connection, that answer would pass as
    # the next request's: a signature over the earlier data.
    it "signs the data it was asked to sign after an earlier request timed out" do
      slow_first = %(d=$(dirname "$0"); [ -e "$d/asked" ] && exit 0; touch "$d/asked"; sleep 2; exit 0)
      with_ssh_agent(confirm: slow_first) do |agent|
        key = agent.keygen("ed25519", "id_ed25519", "slow")
        agent.add_confirmed(key)
        client = Burl::SshAgent::Client.connect(agent.socket, timeout: 1.second)
        id = client.ed25519_identities.first
        expect_raises(Burl::SshAgent::Refused, /did not answer within/) { client.sign(id, "first") }
        sleep 2.5.seconds # the agent's late answer to "first" has been sent
        second = client.sign(id, "second")
        client.close

        # Ed25519 is deterministic, so an agent holding the same key without
        # -c gives the bytes each signature must have.
        with_ssh_agent do |plain|
          plain.add(key)
          Burl::SshAgent::Client.open(plain.socket) do |reference|
            second.should eq reference.sign(id, "second")
            second.should_not eq reference.sign(id, "first")
          end
        end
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
      client = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::IDENTITIES) { |w| w.uint32(1); w.uint32(100); w.uint32(0) })
      expect_raises(Burl::SshAgent::ProtocolError, /ends 96 bytes early/) { client.identities }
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
      cut = ssh_agent_canned(Bytes.empty)
      expect_raises(Burl::SshAgent::ProtocolError, /closed the connection/) { cut.identities }
      expect_raises(Burl::SshAgent::NoAgent, /closed after a request failed partway/) { cut.identities }
    end

    it "refuses an Ed25519 key that is not 32 bytes" do
      short = Burl::SshAgent::Identity.ed25519(Bytes.new(31))
      expect_raises(Burl::SshAgent::ProtocolError, /32 bytes, this one is 31/) { short.public_key }
    end

    # Each key is at least two empty strings, 8 bytes, so a count the
    # answer cannot hold is refused before anything is allocated for it.
    it "refuses a count of keys the answer cannot hold" do
      [1_000_000u32, UInt32::MAX].each do |count|
        client = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::IDENTITIES) { |w| w.uint32(count) })
        expect_raises(Burl::SshAgent::ProtocolError, /lists #{count} keys with 0 bytes left to hold them/) { client.identities }
      end
    end

    it "gives up on an agent that does not answer" do
      ours, theirs = UNIXSocket.pair
      client = Burl::SshAgent::Client.new(ours, 50.milliseconds)
      expect_raises(Burl::SshAgent::Refused, /did not answer within/) { client.identities }
    ensure
      ours.try &.close
      theirs.try &.close
    end

    # One deadline covers the whole request: a timeout per read would be
    # reset by every byte an agent trickles.
    it "gives up on an agent that answers one byte at a time" do
      ours, theirs = UNIXSocket.pair
      client = Burl::SshAgent::Client.new(ours, 300.milliseconds)
      spawn do
        theirs.read(Bytes.new(64))
        Bytes[0, 0, 0, 5, Burl::SshAgent::IDENTITIES, 0, 0, 0, 0].each do |byte|
          theirs.write_byte(byte)
          sleep 80.milliseconds
        end
      rescue IO::Error
      end
      # Not timed (plan 281 LOADBOUNDS-2): the refusal is the witness. The
      # bytes take 720 ms to trickle, so a timeout per read, reset by each,
      # never fires and the listing succeeds; only one deadline refuses it.
      expect_raises(Burl::SshAgent::Refused, /did not answer within 0\.3 s/) { client.identities }
    ensure
      ours.try &.close
      theirs.try &.close
    end

    # A send buffer this small lets each slow read wake the writer, so the
    # request takes about 10 s to send and no single write ever waits
    # 300 ms. With the kernel's default buffer a socket becomes writable
    # only once most of it drains, and a per-write timeout fires anyway.
    #
    # Not timed (plan 281 LOADBOUNDS-3; LOADBOUNDS-2 had it under 8 s): the
    # agent counts what it read. One deadline over the whole request stops
    # the send after 300 ms of trickle, a few reads of 8 KB; a timeout per
    # write, reset by each slow read, never fires, and the whole 800 KB
    # goes. Load slows the reader, so it can only read less.
    it "gives up on an agent that reads a request slowly" do
      ours, theirs = UNIXSocket.pair
      ours.send_buffer_size = 4096
      client = Burl::SshAgent::Client.new(ours, 300.milliseconds)
      read = 0
      spawn do
        chunk = Bytes.new(8192)
        loop do
          n = theirs.read(chunk)
          break if n == 0
          read += n
          sleep 100.milliseconds
        end
      rescue IO::Error
      end
      payload = 800 * 1024
      expect_raises(Burl::SshAgent::Refused, /did not answer within 0\.3 s/) do
        client.sign(Burl::SshAgent::Identity.ed25519(Bytes.new(32)), Bytes.new(payload))
      end
      read.should be > 0 # the fixture fired: the agent was reading
      read.should be < payload // 2
    ensure
      ours.try &.close
      theirs.try &.close
    end

    it "does not reuse a connection a request failed partway through" do
      # An answer over the limit is left unread, so the bytes after its
      # length are not the start of the next answer.
      client = ssh_agent_canned(Bytes[0, 0x10, 0, 0], ssh_agent_message(Burl::SshAgent::IDENTITIES) { |w| w.uint32(0) })
      expect_raises(Burl::SshAgent::ProtocolError, /over the 262144-byte limit/) { client.identities }
      expect_raises(Burl::SshAgent::NoAgent, /closed after a request failed partway; connect again/) { client.identities }
    end

    # A whole answer of the wrong kind leaves the connection in step, but
    # it is still not reused, and the refusal says which happened.
    it "does not reuse a connection that sent an answer it could not use" do
      client = ssh_agent_canned(ssh_agent_message(Burl::SshAgent::SUCCESS) { }, ssh_agent_message(Burl::SshAgent::IDENTITIES) { |w| w.uint32(0) })
      expect_raises(Burl::SshAgent::ProtocolError, /type 6 where a list of keys/) { client.identities }
      expect_raises(Burl::SshAgent::NoAgent, /closed after it sent an answer this client could not use; connect again/) { client.identities }
    end
  end

  # The framed request is the one buffer the client makes that holds the
  # private key, and it is zeroed once sent.
  it "leaves no copy of the private key in the request it sent" do
    key = OpenSSL::PKey::Ed25519.generate
    seed = key.raw_private_key
    io = SshAgentSpecCapture.new(ssh_agent_message(Burl::SshAgent::SUCCESS) { }, seed)
    Burl::SshAgent::Client.new(io).add_ed25519(seed, key.raw_public_key, "a comment long enough to grow a buffer")

    io.sent_seed?.should be_true
    io.writes.none? { |slice| SshAgentSpecCapture.holds?(slice, seed) }.should be_true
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
