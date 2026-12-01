require "./spec_helper"

# Plan 411, SLICE ID1-ROOT (note 1105): identity on, and a person's writes
# signed through ssh-agent. Every example runs a real OpenSSH ssh-agent on
# a socket of its own, with keys made by the real ssh-keygen in a directory
# of its own, and points HOME and the config directory there, so nothing
# can reach the ~/.ssh, the agent or the identity.json of whoever runs it.

# `SshAgentSpecAgent`'s pattern (ssh_agent_spec.cr), under its own name:
# the suite is one binary, and two helpers of one name would be one class.
class IdentitySpecAgent
  getter dir : String
  getter socket : String
  getter ssh_dir : String
  getter config_dir : String

  def self.tool(name : String) : String
    Process.find_executable(name) || raise "#{name} is not on PATH; the identity specs need OpenSSH's tools"
  end

  def initialize
    @dir = File.tempname("burl-identity")
    Dir.mkdir(@dir, 0o700)
    @ssh_dir = File.join(@dir, ".ssh")
    Dir.mkdir(@ssh_dir, 0o700)
    @config_dir = File.join(@dir, "config")
    @socket = File.join(@dir, "agent.sock")
    @log = File.open(File.join(@dir, "agent.log"), "w")
    env = {"DISPLAY" => nil, "WAYLAND_DISPLAY" => nil, "SSH_ASKPASS" => nil, "SSH_ASKPASS_REQUIRE" => nil} of String => String?
    @process = Process.new(self.class.tool("ssh-agent"), ["-D", "-a", @socket], env: env, output: @log, error: @log)
    deadline = Time.instant + 5.seconds
    until File.exists?(@socket)
      raise "ssh-agent (pid #{@process.pid}) made no socket in 5 s" if Time.instant > deadline
      sleep 10.milliseconds
    end
  end

  def run(name : String, args : Array(String)) : String
    output = IO::Memory.new
    env = {"SSH_AUTH_SOCK" => @socket, "HOME" => @dir, "DISPLAY" => nil} of String => String?
    status = Process.run(self.class.tool(name), args, env: env, output: output, error: output)
    raise "#{name} #{args.join(' ')} exited #{status.exit_code}: #{output}" unless status.success?
    output.to_s
  end

  def keygen(type : String, name : String, pass : String = "") : String
    path = File.join(@ssh_dir, name)
    run("ssh-keygen", ["-q", "-t", type, "-N", pass, "-C", "spec", "-f", path])
    path
  end

  def add(path : String) : Nil
    run("ssh-add", [path])
  end

  def root(path : String, name = "lenovo") : Burl::Identity::Root
    Burl::Identity::Root.from_pub("#{path}.pub", name).not_nil!
  end

  def store(socket : String? = @socket) : Burl::Identity::Store
    Burl::Identity::Store.new(@config_dir, socket)
  end

  def close : Nil
    @process.terminate rescue nil
    @process.wait rescue nil
    @log.close
    FileUtils.rm_rf(@dir)
  end
end

private def with_agent(&)
  agent = IdentitySpecAgent.new
  saved_home = ENV["HOME"]?
  saved_identity = Burl::Attribution.identity
  ENV["HOME"] = agent.dir
  begin
    yield agent
  ensure
    Burl::Attribution.identity = saved_identity
    saved_home ? (ENV["HOME"] = saved_home) : ENV.delete("HOME")
    agent.close
  end
end

private def turn_on!(agent : IdentitySpecAgent, root : Burl::Identity::Root) : Burl::Identity::Store
  store = agent.store
  store.update! { |config| config.global = root }
  Burl::Attribution.identity = store
  store
end

private ID_HUMAN = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
private ID_AGENT = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")

private def id_writes(db : Burl::Database) : Array({String, String, String?, Bytes?})
  db.db.query_all("SELECT write_id, author, key_fingerprint, signature FROM attribution_writes ORDER BY at",
    as: {String, String, String?, Bytes?})
end

private def id_counts(db : Burl::Database) : {Int64, Int64, Int64}
  {db.db.scalar("SELECT count(*) FROM attribution_writes").as(Int64),
   db.db.scalar("SELECT count(*) FROM line_attributions").as(Int64),
   db.db.scalar("SELECT count(*) FROM identity_keys").as(Int64)}
end

# A fake agent on `path` that fails one way (F1, F2): `:dies` reads a
# request and hangs up, `:silent` reads and never answers, and
# `:silent_on_sign` lists `root` and never answers a sign. `:slow` is the
# control: it answers every request, from the real agent at `upstream`,
# after `delay`.
private def identity_fake_agent(path : String, root : Burl::Identity::Root, mode : Symbol,
                                upstream : String? = nil, delay : Time::Span = Time::Span.zero) : UNIXServer
  server = UNIXServer.new(path)
  spawn do
    while client = server.accept?
      real = upstream.try { |u| UNIXSocket.new(u) }
      header = Bytes.new(4)
      while client.read_fully?(header)
        body = Bytes.new(IO::ByteFormat::BigEndian.decode(UInt32, header))
        client.read_fully(body)
        break if mode == :dies
        if mode == :slow && real
          sleep delay
          real.write(header)
          real.write(body)
          real.flush
          answer_header = Bytes.new(4)
          real.read_fully(answer_header)
          answer = Bytes.new(IO::ByteFormat::BigEndian.decode(UInt32, answer_header))
          real.read_fully(answer)
          client.write(answer_header)
          client.write(answer)
          client.flush
          next
        end
        if mode == :silent_on_sign && body[0] == Burl::SshAgent::REQUEST_IDS
          client.write(Burl::SshAgent::Writer.frame do |w|
            w.byte(Burl::SshAgent::IDENTITIES)
            w.uint32(1)
            w.string(Burl::SshAgent::Identity.ed25519(root.public_key).blob)
            w.string("silent")
          end)
          next
        end
        sleep 5.seconds
      end
      real.try(&.close) rescue nil
      client.close rescue nil
    end
  end
  server
end

# A store whose signer counts how often it is asked, so "one signature
# per write" is a count rather than a reading of the rows.
class IdentitySpecCountingStore < Burl::Identity::Store
  getter signs = 0

  def signer(root : Burl::Identity::Root) : Burl::Identity::Signs
    @signs += 1
    super
  end
end

# inotify on one directory: every open of it or of a file in it, by any
# process, from `#start` on. Linux only, as inotify is.
{% if flag?(:linux) %}
  lib IdentitySpecInotify
    fun inotify_init1(flags : Int32) : Int32
    fun inotify_add_watch(fd : Int32, path : UInt8*, mask : UInt32) : Int32
  end

  class IdentitySpecOpens
    IN_OPEN     = 0x00000020_u32
    IN_NONBLOCK =         0o4000

    def initialize(dir : String)
      @fd = IdentitySpecInotify.inotify_init1(IN_NONBLOCK)
      raise "inotify_init1 failed" if @fd < 0
      raise "inotify_add_watch #{dir} failed" if IdentitySpecInotify.inotify_add_watch(@fd, dir, IN_OPEN) < 0
    end

    # How many bytes of events are waiting: 0 means nothing opened it.
    def drain : Int32
      total = 0
      buffer = Bytes.new(4096)
      loop do
        n = LibC.read(@fd, buffer, buffer.size)
        break if n <= 0
        total += n
      end
      total
    end

    def close : Nil
      LibC.close(@fd)
    end
  end
{% end %}

describe Burl::Identity do
  it "spells a fingerprint as ssh-keygen -l does" do
    with_agent do |agent|
      key = agent.keygen("ed25519", "burl_ed25519")
      printed = agent.run("ssh-keygen", ["-l", "-f", "#{key}.pub"]).split[1]
      Burl::Identity.fingerprint(agent.root(key).public_key).should eq(printed)
      agent.root(key).fingerprint.should eq(printed)
    end
  end

  describe Burl::Identity::Config do
    it "is off with no identity.json, and a pin wins over the global choice for its file only" do
      with_agent do |agent|
        global = agent.root(agent.keygen("ed25519", "a"))
        pinned = agent.root(agent.keygen("ed25519", "b"))
        store = agent.store
        store.for_file("/x.burl").should be_nil
        file = File.join(agent.dir, "scenario.burl")
        File.write(file, "")
        store.update! { |c| c.pin!(file, pinned) }
        store.for_file(file).should eq(pinned)
        store.for_file(File.join(agent.dir, "other.burl")).should be_nil
        store.update! { |c| c.global = global }
        store.for_file(file).should eq(pinned)
        store.for_file(File.join(agent.dir, "other.burl")).should eq(global)
        store.update! { |c| c.unpin!(file) }
        store.for_file(file).should eq(global)
      end
    end

    it "keys a pin by the file's real path, so another spelling of it shares the pin" do
      with_agent do |agent|
        root = agent.root(agent.keygen("ed25519", "a"))
        file = File.join(agent.dir, "scenario.burl")
        File.write(file, "")
        link = File.join(agent.dir, "link.burl")
        File.symlink(file, link)
        store = agent.store
        store.update! { |c| c.pin!(link, root) }
        store.for_file(file).should eq(root)
      end
    end

    it "reads an unreadable identity.json as identity off" do
      with_agent do |agent|
        Dir.mkdir_p(agent.config_dir)
        File.write(File.join(agent.config_dir, Burl::Identity::FILE), "{not json")
        agent.store.for_file(nil).should be_nil
      end
    end
  end

  describe "signing a person's write" do
    it "signs each write once, verifies, and records the root's public key" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        root = agent.root(key)
        turn_on!(agent, root)
        with_test_db do |db|
          Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one\ntwo")
          writes = id_writes(db)
          writes.size.should eq(1)
          write_id, author, fingerprint, signature = writes[0]
          author.should eq("lenovo")
          fingerprint.should eq(root.fingerprint)
          signature.not_nil!.size.should eq(64)
          Burl::Attribution.verified_author(db.db, write_id).should eq("lenovo")
          Burl::Identity.keys_for(db.db, root.fingerprint).should eq([root.public_key])
        end
      end
    end

    it "signs a 500-line save once" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        store = IdentitySpecCountingStore.new(agent.config_dir, agent.socket)
        store.update! { |c| c.global = agent.root(key) }
        Burl::Attribution.identity = store
        with_test_db do |db|
          Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: (1..500).map { |i| "line #{i}" }.join("\n"))
          store.signs.should eq(1)
          id_counts(db).should eq({1_i64, 500_i64, 1_i64})
          Burl::Attribution.verified_author(db.db, id_writes(db)[0][0]).should eq("lenovo")
        end
      end
    end

    it "the signature is SSHSIG, so ssh-keygen -Y check-novalidate accepts it" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        root = agent.root(key)
        statement = "a statement".to_slice
        signature = Burl::Identity::Signer.new(root, agent.socket).sign(statement)
        blob = Burl::SshAgent::Writer.build do |w|
          w.raw("SSHSIG".to_slice)
          w.uint32(1)
          w.string(Burl::SshAgent::Identity.ed25519(root.public_key).blob)
          w.string(Burl::Identity::NAMESPACE)
          w.string("")
          w.string("sha512")
          w.string(Burl::SshAgent::Writer.build { |s| s.string(Burl::SshAgent::ED25519); s.string(signature) })
        end
        armoured = "-----BEGIN SSH SIGNATURE-----\n#{Base64.encode(blob)}-----END SSH SIGNATURE-----\n"
        sig_path = File.join(agent.dir, "m.sig")
        File.write(sig_path, armoured)
        message = File.join(agent.dir, "m")
        File.write(message, statement)
        output = IO::Memory.new
        status = Process.run(IdentitySpecAgent.tool("ssh-keygen"),
          ["-Y", "check-novalidate", "-n", Burl::Identity::NAMESPACE, "-s", sig_path],
          input: File.open(message), output: output, error: output)
        status.success?.should be_true
        # Control: another namespace refuses the same signature.
        wrong = Process.run(IdentitySpecAgent.tool("ssh-keygen"),
          ["-Y", "check-novalidate", "-n", "git", "-s", sig_path],
          input: File.open(message), output: Process::Redirect::Close, error: Process::Redirect::Close)
        wrong.success?.should be_false
      end
    end

    it "an agent's write stays unsigned with identity on" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        turn_on!(agent, agent.root(key))
        with_test_db do |db|
          Burl::Notes.new(db.db, writer: ID_AGENT).create(nil, "A", body: "one")
          id_writes(db).map { |w| {w[1], w[2], w[3]} }.should eq([{"burl-mcp on lenovo", nil, nil}])
          id_counts(db)[2].should eq(0)
        end
      end
    end

    it "writes unsigned with identity off, and never asks the agent" do
      with_agent do |agent|
        Burl::Attribution.identity = agent.store(File.join(agent.dir, "no-agent-here.sock"))
        with_test_db do |db|
          Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one")
          id_writes(db).map { |w| {w[1], w[2], w[3]} }.should eq([{"lenovo", nil, nil}])
        end
      end
    end

    it "a pinned file signs and an unpinned one does not, with the global choice off" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        store = agent.store
        Burl::Attribution.identity = store
        with_test_db do |pinned|
          with_test_db do |other|
            store.update! { |c| c.pin!(pinned.path, agent.root(key)) }
            Burl::Notes.new(pinned.db, writer: ID_HUMAN).create(nil, "A", body: "one")
            Burl::Notes.new(other.db, writer: ID_HUMAN).create(nil, "A", body: "one")
            id_writes(pinned)[0][2].should eq(agent.root(key).fingerprint)
            id_writes(other)[0][2].should be_nil
          end
        end
      end
    end
  end

  describe "refusing a write" do
    it "refuses when the key is not in the agent, says to run ssh-add, and writes nothing" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        turn_on!(agent, agent.root(key))
        with_test_db do |db|
          notes = Burl::Notes.new(db.db, writer: nil)
          note = notes.create(nil, "A", body: "one")
          before = notes.find(note.id).not_nil!.body
          counts = id_counts(db)
          # The key file is out of reach, so the file signer (REVIEW 1686 Q5) cannot cover for the agent.
          File.rename(key, "#{key}.away")
          ex = expect_raises(Burl::Identity::KeyNotInAgent) do
            Burl::Notes.new(db.db, writer: ID_HUMAN).set_body(note.id, "one\ntwo")
          end
          ex.message.not_nil!.should contain("ssh-add #{key}")
          ex.key_path.should eq(key)
          ex.is_a?(Burl::WriteRefused).should be_true
          notes.find(note.id).not_nil!.body.should eq(before)
          id_counts(db).should eq(counts)
          # Positive control: the same write goes through once the key is added.
          File.rename("#{key}.away", key)
          agent.add(key)
          Burl::Notes.new(db.db, writer: ID_HUMAN).set_body(note.id, "one\ntwo")
          notes.find(note.id).not_nil!.body.should eq("one\ntwo")
        end
      end
    end

    it "refuses a signature that does not verify, and writes nothing" do
      with_agent do |agent|
        root = agent.root(agent.keygen("ed25519", "burl_ed25519"))
        # An agent that lists the key and answers every sign with 64 zero
        # bytes: the right shape, so only verifying can catch it.
        path = File.join(agent.dir, "liar.sock")
        server = UNIXServer.new(path)
        spawn do
          while client = server.accept?
            loop do
              header = Bytes.new(4)
              break unless client.read_fully?(header)
              body = Bytes.new(IO::ByteFormat::BigEndian.decode(UInt32, header))
              client.read_fully(body)
              reply = case body[0]
                      when Burl::SshAgent::REQUEST_IDS
                        Burl::SshAgent::Writer.frame do |w|
                          w.byte(Burl::SshAgent::IDENTITIES)
                          w.uint32(1)
                          w.string(Burl::SshAgent::Identity.ed25519(root.public_key).blob)
                          w.string("liar")
                        end
                      else
                        Burl::SshAgent::Writer.frame do |w|
                          w.byte(Burl::SshAgent::SIGN_RESPONSE)
                          w.string(Burl::SshAgent::Writer.build { |s| s.string(Burl::SshAgent::ED25519); s.string(Bytes.new(64)) })
                        end
                      end
              client.write(reply)
            end
            client.close
          end
        end
        store = agent.store(path)
        store.update! { |c| c.global = root }
        Burl::Attribution.identity = store
        with_test_db do |db|
          counts = id_counts(db)
          expect_raises(Burl::Identity::BadSignature) do
            Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one")
          end
          id_counts(db).should eq(counts)
          db.db.scalar("SELECT count(*) FROM notes").as(Int64).should eq(0)
        end
        server.close
      end
    end

    it "refuses when no agent answers, and writes nothing" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        store = agent.store(File.join(agent.dir, "no-agent-here.sock"))
        store.update! { |c| c.global = agent.root(key) }
        Burl::Attribution.identity = store
        File.delete(key) # no file signer to fall back on either
        with_test_db do |db|
          counts = id_counts(db)
          expect_raises(Burl::Identity::NoAgent) do
            Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one")
          end
          id_counts(db).should eq(counts)
          db.db.scalar("SELECT count(*) FROM notes").as(Int64).should eq(0)
        end
      end
    end
  end

  describe "reading a signed write" do
    it "ignores a junk identity_keys row under this machine's fingerprint" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        root = agent.root(key)
        turn_on!(agent, root)
        junk = agent.root(agent.keygen("ed25519", "junk")).public_key
        with_test_db do |db|
          Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one")
          write_id = id_writes(db)[0][0]
          db.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, 'lenovo', 'root')",
            root.fingerprint, junk)
          db.db.scalar("SELECT count(*) FROM identity_keys WHERE fingerprint = ?", root.fingerprint).should eq(2)
          Burl::Identity.keys_for(db.db, root.fingerprint).should eq([root.public_key])
          Burl::Attribution.verified_author(db.db, write_id).should eq("lenovo")
          # With only the junk row left, nothing verifies.
          db.db.exec("DELETE FROM identity_keys WHERE public_key = ?", root.public_key)
          Burl::Attribution.verified_author(db.db, write_id).should be_nil
        end
      end
    end

    it "a changed line row, or a changed signature, no longer verifies" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        turn_on!(agent, agent.root(key))
        with_test_db do |db|
          Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one\ntwo")
          write_id = id_writes(db)[0][0]
          Burl::Attribution.verified_author(db.db, write_id).should eq("lenovo")
          db.db.exec("UPDATE line_attributions SET seq = seq + 7 WHERE rowid = (SELECT min(rowid) FROM line_attributions)")
          Burl::Attribution.verified_author(db.db, write_id).should be_nil
          db.db.exec("UPDATE line_attributions SET seq = seq - 7 WHERE seq >= 7")
          Burl::Attribution.verified_author(db.db, write_id).should eq("lenovo")
          db.db.exec("UPDATE attribution_writes SET signature = zeroblob(64) WHERE write_id = ?", write_id)
          Burl::Attribution.verified_author(db.db, write_id).should be_nil
        end
      end
    end

    # The card's green (1105's AC): `line_author` says signed only for a
    # signature that verifies, so a forged one reads as unsigned.
    it "line_author reads your verified write as signed, and a forged one as not" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        turn_on!(agent, agent.root(key))
        saved_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        ENV[Burl::Attribution::HOST_ENV_VAR] = "lenovo"
        begin
          with_test_db do |db|
            note = Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one")
            block = Burl::Blocks.new(db.db).of(note.id).first
            read = -> { Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).not_nil! }
            read.call.kind.should eq(Burl::Attribution::Kind::You)
            read.call.signed.should be_true
            db.db.exec("UPDATE attribution_writes SET signature = zeroblob(64)")
            read.call.signed.should be_false
          end
        ensure
          saved_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = saved_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
        end
      end
    end

    # burl-coordinator's ruling, 2026-11-06: a fork carries the line rows of
    # the lines it holds, never a whole write, so a write it holds only part
    # of cannot verify there. It reads as unverified, and never as anyone
    # else.
    it "a fork holding part of a write reads it as unverified, and a whole write still verifies" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        turn_on!(agent, agent.root(key))
        with_test_db do |home|
          notes = Burl::Notes.new(home.db, writer: ID_HUMAN)
          whole = notes.create(nil, "Whole", body: "kept")
          part = notes.create(nil, "Part", body: "one\ntwo")
          whole_write, part_write = id_writes(home).map(&.[0])
          # Line two goes, under a later write; its row in the first write
          # stays at home and has no line left for a fork to carry.
          notes.set_body(part.id, "one")
          home.save
          Burl::Attribution.verified_author(home.db, part_write).should eq("lenovo")
          fork_path = File.tempname("burl-identity-fork", ".burl")
          begin
            Burl::Fork.write!(home, whole.id, fork_path)
            fork = Burl::Database.open(fork_path)
            begin
              Burl::Attribution.verified_author(fork.db, whole_write).should eq("lenovo")
            ensure
              fork.close
            end
            File.delete(fork_path)
            Burl::Fork.write!(home, part.id, fork_path)
            fork = Burl::Database.open(fork_path)
            begin
              fork.db.scalar("SELECT count(*) FROM line_attributions WHERE write_id = ?", part_write).should eq(1)
              Burl::Attribution.verified_author(fork.db, part_write).should be_nil
            ensure
              fork.close
            end
          ensure
            File.delete(fork_path) if File.exists?(fork_path)
          end
        end
      end
    end
  end

  {% if flag?(:linux) %}
    describe "~/.ssh" do
      it "is never opened by a write, with identity off or on" do
        with_agent do |agent|
          key = agent.keygen("ed25519", "burl_ed25519")
          agent.add(key)
          # Read before the watch starts: building the root reads the .pub,
          # and that is this spec reading ~/.ssh, not burl.
          root = agent.root(key)
          opens = IdentitySpecOpens.new(agent.ssh_dir)
          begin
            # Presence control: the walkthrough's listing opens it.
            Burl::Identity.local_keys(Burl::Identity.ssh_dir, [] of Bytes, "lenovo").ed25519.size.should eq(1)
            opens.drain.should be > 0
            with_test_db do |db|
              Burl::Attribution.identity = agent.store
              Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "Off", body: "one")
              opens.drain.should eq(0)
              turn_on!(agent, root)
              opens.drain.should eq(0)
              Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "On", body: "two")
              id_writes(db).last[2].should_not be_nil
              opens.drain.should eq(0)
            end
          ensure
            opens.close
          end
        end
      end
    end
  {% end %}

  describe ".local_keys" do
    it "offers Ed25519 key pairs only, counts the rest, and marks the ones in the agent" do
      with_agent do |agent|
        held = agent.keygen("ed25519", "a_ed25519")
        loose = agent.keygen("ed25519", "b_ed25519")
        agent.keygen("rsa", "id_rsa")
        File.write(File.join(agent.ssh_dir, "lonely.pub"), File.read("#{loose}.pub"))
        agent.add(held)
        keys = Burl::Identity.local_keys(agent.ssh_dir, Burl::Identity.held_keys(agent.socket), "lenovo")
        keys.ed25519.map { |k| {File.basename(k.root.key_path), k.in_agent} }.should eq([{"a_ed25519", true}, {"b_ed25519", false}])
        keys.others.should eq(1)
      end
    end
  end

  # burl-support's break pass on c3a52281, ruled by burl-coordinator
  # (2026-11-06): an agent that fails or goes quiet refuses the write, as
  # a `SignRefused`, and never escapes as anything else.
  describe "an agent that fails mid-sign" do
    it "refuses, and writes nothing, when the agent dies after reading the request (F1)" do
      with_agent do |agent|
        root = agent.root(agent.keygen("ed25519", "burl_ed25519"))
        path = File.join(agent.dir, "dies.sock")
        server = identity_fake_agent(path, root, :dies)
        Burl::Attribution.identity = agent.store(path).tap(&.update! { |c| c.global = root })
        with_test_db do |db|
          counts = id_counts(db)
          expect_raises(Burl::Identity::AgentFailed, /closed the connection/) do
            Burl::Notes.new(db.db, writer: ID_HUMAN).create(nil, "A", body: "one")
          end
          id_counts(db).should eq(counts)
          db.db.scalar("SELECT count(*) FROM notes").as(Int64).should eq(0)
        end
        server.close
      end
    end

    # One deadline for the whole sign, the key listing included (F2). Not
    # timed: a wall-clock ceiling here failed under burl-coverage at 1.09 s
    # past the deadline, and widening it (LOADBOUNDS-2) did not cover that
    # (plan 281 LOADBOUNDS-3). The refusal says which deadline ran out and
    # what the request that ran out was given. When the listing goes
    # unanswered that is the deadline itself; when the sign does, only
    # what the listing left of it. A second full deadline would give the
    # sign all of it again.
    it "refuses within the sign deadline when the agent never answers (F2)" do
      with_agent do |agent|
        root = agent.root(agent.keygen("ed25519", "burl_ed25519"))
        # :silent_on_sign's deadline is generous because its listing must
        # be answered inside it for the arm to test anything; the wait
        # costs the deadline either way.
        {:silent => 500.milliseconds, :silent_on_sign => 2.seconds}.each do |mode, deadline|
          path = File.join(agent.dir, "#{mode}.sock")
          server = identity_fake_agent(path, root, mode)
          signer = Burl::Identity::Store.new(agent.config_dir, path, deadline).signer(root)
          refusal = expect_raises(Burl::Identity::AgentSilent) { signer.sign("statement".to_slice) }
          refusal.deadline.should eq(deadline)
          refusal.message.should eq("ssh-agent did not answer within #{deadline.total_seconds} s; is it waiting for a confirmation?")
          if mode == :silent
            refusal.request_budget.should eq(deadline)
          else
            # Less than the deadline: also the witness that the listing
            # was answered, so the sign was the request that ran out.
            refusal.request_budget.should be < deadline
            refusal.request_budget.should be >= Time::Span.zero
          end
          server.close
        end
      end
    end

    # The control: an agent that is slow but answers inside the deadline
    # signs, and is not refused for being slow.
    it "signs through an agent that is slow but answers within the deadline (F2)" do
      with_agent do |agent|
        key = agent.keygen("ed25519", "burl_ed25519")
        agent.add(key)
        root = agent.root(key)
        path = File.join(agent.dir, "slow.sock")
        server = identity_fake_agent(path, root, :slow, upstream: agent.socket, delay: 200.milliseconds)
        signer = Burl::Identity::Store.new(agent.config_dir, path, 10.seconds).signer(root)
        signature = signer.sign("statement".to_slice)
        Burl::Identity.verify?(root.public_key, "statement".to_slice, signature).should be_true
        server.close
      end
    end

    it "gives burl-ui's signs 10 s and leaves the CLI the agent's 60 s (F2)" do
      saved = {Burl::Attribution.identity, Burl::Attribution.process}
      begin
        Burl::Attribution.person!("ui")
        Burl::Attribution.identity.not_nil!.sign_timeout.should eq(10.seconds)
        Burl::Attribution.person!("cli")
        Burl::Attribution.identity.not_nil!.sign_timeout.should eq(Burl::SshAgent::TIMEOUT)
      ensure
        Burl::Attribution.identity, Burl::Attribution.process = saved
      end
    end
  end

  describe "an identity.json this build cannot read (F3)" do
    it "reads as off, is never written over, and a walkthrough save moves it aside byte for byte" do
      with_agent do |agent|
        Dir.mkdir_p(agent.config_dir)
        file = File.join(agent.config_dir, Burl::Identity::FILE)
        newer = %({"version": 2, "global": [{"roots": ["a newer shape"]}]}\n)
        File.write(file, newer)
        store = agent.store
        store.config.global.should be_nil
        store.config.unreadable.should eq(file)
        File.read(file).should eq(newer)
        root = agent.root(agent.keygen("ed25519", "burl_ed25519"))
        moved = store.update! { |c| c.global = root }.not_nil!
        moved.should start_with("#{file}.unreadable-")
        File.read(moved).should eq(newer)
        store.config.global.should eq(root)
        store.config.unreadable.should be_nil
        # A readable file is updated in place, and nothing is moved.
        store.update! { |c| c.global = nil }.should be_nil
        Dir.children(agent.config_dir).count(&.includes?("unreadable")).should eq(1)
      end
    end

    # I3 (security pass 2): a public key that is not base64 raised
    # `Base64::Error` out of `Config.load`, which burl-ui reaches at its
    # first signed write. It reads as identity off like every other
    # unreadable shape.
    it "reads an identity.json whose public key is not base64 as unreadable, raising nothing (I3)" do
      with_agent do |agent|
        Dir.mkdir_p(agent.config_dir)
        file = File.join(agent.config_dir, Burl::Identity::FILE)
        bad = %({"global": {"fingerprint": "SHA256:x", "public_key": "not base64", "name": "n", "key_path": "/k"}, "pins": {}}\n)
        File.write(file, bad)
        config = agent.store.config
        config.global.should be_nil
        config.unreadable.should eq(file)
        File.read(file).should eq(bad)
      end
    end

    # F3 residual A (burl-support's re-run): a directory where the file
    # should be raised IO::Error ("Is a directory") out of `Config.load`.
    it "reads a directory named identity.json as unreadable, and moves it aside on save (residual A)" do
      with_agent do |agent|
        file = File.join(agent.config_dir, Burl::Identity::FILE)
        # Control: no file at all is plain off, not unreadable.
        agent.store.config.unreadable.should be_nil
        Dir.mkdir_p(file)
        File.write(File.join(file, "inside"), "kept")
        store = agent.store
        store.config.unreadable.should eq(file)
        store.config.global.should be_nil
        root = agent.root(agent.keygen("ed25519", "burl_ed25519"))
        moved = store.update! { |c| c.global = root }.not_nil!
        File.read(File.join(moved, "inside")).should eq("kept")
        store.config.global.should eq(root)
      end
    end

    # F3 residual B: two keeps in one millisecond collided, and the first
    # aside file was replaced. Every unreadable file is kept, byte for byte.
    it "keeps every unreadable file when stores move them aside back to back (residual B)" do
      with_agent do |agent|
        Dir.mkdir_p(agent.config_dir)
        file = File.join(agent.config_dir, Burl::Identity::FILE)
        stores = {agent.store, agent.store}
        50.times do |i|
          File.write(file, %({"global": [#{i}]}\n))
          stores[i % 2].update! { |c| c.global = nil }.should_not be_nil
        end
        kept = Dir.children(agent.config_dir).select(&.includes?(".unreadable-"))
        kept.size.should eq(50)
        kept.map { |f| File.read(File.join(agent.config_dir, f)) }.sort.should eq((0...50).map { |i| %({"global": [#{i}]}\n) }.sort)
      end
    end
  end
  describe ".make_key!" do
    it "writes burl_ed25519 with a passphrase, and refuses to write over one" do
      with_agent do |agent|
        root = Burl::Identity.make_key!(agent.ssh_dir, "pw-spec", "lenovo", "burl@lenovo")
        File.basename(root.key_path).should eq(Burl::Identity::BURL_KEY)
        # The passphrase is real: ssh-keygen cannot read the key without it.
        Process.run(IdentitySpecAgent.tool("ssh-keygen"), ["-y", "-P", "", "-f", root.key_path],
          output: Process::Redirect::Close, error: Process::Redirect::Close).success?.should be_false
        agent.run("ssh-keygen", ["-y", "-P", "pw-spec", "-f", root.key_path]).should contain("ssh-ed25519")
        expect_raises(Burl::Identity::KeygenFailed, /already exists/) do
          Burl::Identity.make_key!(agent.ssh_dir, "", "lenovo", "burl@lenovo")
        end
      end
    end

    # F4 (burl-support, read off source): the passphrase reaches ssh-keygen
    # through the one-shot askpass, never its argv, where any process can
    # read it. The control is that the passphrase still took.
    it "never puts the passphrase on ssh-keygen's argv (F4)" do
      with_agent do |agent|
        real = IdentitySpecAgent.tool("ssh-keygen")
        bin = File.join(agent.dir, "bin")
        Dir.mkdir(bin)
        log = File.join(agent.dir, "argv.log")
        File.write(File.join(bin, "ssh-keygen"), "#!/bin/sh\nprintf '%s\\n' \"$*\" >> #{log}\nexec #{real} \"$@\"\n", perm: 0o700)
        saved_path = ENV["PATH"]
        ENV["PATH"] = "#{bin}:#{saved_path}"
        begin
          root = Burl::Identity.make_key!(agent.ssh_dir, "pw-argv-spec", "lenovo", "burl@lenovo")
          File.read(log).should_not contain("pw-argv-spec")
          File.read(log).should contain(root.key_path)
        ensure
          ENV["PATH"] = saved_path
        end
        agent.run("ssh-keygen", ["-y", "-P", "pw-argv-spec", "-f", root.key_path]).should contain("ssh-ed25519")
      end
    end
  end

  describe ".add_to_agent!" do
    it "adds a passphrase key through ssh-add, and a wrong passphrase is rejected in words even when ssh-add says none" do
      with_agent do |agent|
        root = Burl::Identity.make_key!(agent.ssh_dir, "pw-spec", "lenovo", "burl@lenovo")
        # ssh-add exits 1 with no output on a wrong passphrase; the answer
        # still says what happened (PAIRCHECK real-display pass, 2026-11-23).
        Burl::Identity.add_to_agent!(root.key_path, "wrong", agent.socket)
          .should eq("Passphrase rejected: it does not unlock #{File.basename(root.key_path)}.")
        Burl::Identity.held_keys(agent.socket).should be_empty
        Burl::Identity.add_to_agent!(root.key_path, "pw-spec", agent.socket).should be_nil
        Burl::Identity.held_keys(agent.socket).should eq([root.public_key])
      end
    end
  end
end
