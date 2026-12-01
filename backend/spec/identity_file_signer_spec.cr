require "./spec_helper"
require "../src/burl/router"

# Reads from an accepted socket and says nothing back: the silent agent.
# A named call, so `spawn hold_open(client)` evaluates `client` at once. A
# spawned block reads the accept loop's own variable when the new fiber
# starts, by which time the loop has moved it on.
private def hold_open(client : UNIXSocket) : Nil
  client.gets
end

# REVIEW 1686 Q5 (Paul, 2026-11-23: "YES AS A FALLBACK"): sign through the
# agent when it holds the key, else from the key file when the key has no
# passphrase. A real OpenSSH agent and real ssh-keygen keys, as
# identity_spec.cr uses (`IdentitySpecAgent`).

private def locked_key(agent : IdentitySpecAgent, name : String) : String
  path = File.join(agent.ssh_dir, name)
  agent.run("ssh-keygen", ["-q", "-t", "ed25519", "-N", "hunter2", "-C", "spec", "-f", path])
  path
end

private STATEMENT = "a line of a note".to_slice

describe Burl::Identity::KeyFile do
  it "reads the seed of an unencrypted ed25519 key, whose public half matches its .pub" do
    agent = IdentitySpecAgent.new
    begin
      path = agent.keygen("ed25519", "plain")
      read = Burl::Identity::KeyFile.read(path)
      read.why.should be_nil
      read.public_key.should eq(agent.root(path).public_key)
      read.seed.not_nil!.size.should eq(32)
    ensure
      agent.close
    end
  end

  it "says why it cannot read a key with a passphrase, one that is not ed25519, or not a key" do
    agent = IdentitySpecAgent.new
    begin
      Burl::Identity::KeyFile.read(locked_key(agent, "locked")).why.not_nil!.should contain("has a passphrase")
      rsa = agent.keygen("rsa", "rsa")
      Burl::Identity::KeyFile.read(rsa).why.not_nil!.should contain("is not an Ed25519 key")
      junk = File.join(agent.dir, "junk")
      File.write(junk, "not a key")
      Burl::Identity::KeyFile.read(junk).why.should_not be_nil
      Burl::Identity::KeyFile.read(File.join(agent.dir, "missing")).why.should_not be_nil
    ensure
      agent.close
    end
  end
end

describe Burl::Identity::FileSigner do
  it "signs a statement with an unencrypted key, and the signature verifies" do
    agent = IdentitySpecAgent.new
    begin
      path = agent.keygen("ed25519", "plain")
      root = agent.root(path)
      signature = Burl::Identity::FileSigner.new(root).sign(STATEMENT)
      Burl::Identity.verify?(root.public_key, STATEMENT, signature).should be_true
    ensure
      agent.close
    end
  end

  # Security pass 2, N2: the seed lives in one slice, which the signer
  # zeroes once it has signed, instead of in a PEM string the collector
  # keeps until it chooses.
  it "zeroes the seed it read once it has signed" do
    agent = IdentitySpecAgent.new
    begin
      path = agent.keygen("ed25519", "plain")
      root = agent.root(path)
      held = [] of Burl::Identity::KeyFile::Read
      reader = ->(at : String) { Burl::Identity::KeyFile.read(at).tap { |read| held << read } }
      signature = Burl::Identity::FileSigner.new(root, reader).sign(STATEMENT)
      Burl::Identity.verify?(root.public_key, STATEMENT, signature).should be_true
      held.size.should eq(1)
      held[0].seed.not_nil!.size.should eq(32)
      held[0].seed.not_nil!.all?(&.zero?).should be_true
    ensure
      agent.close
    end
  end

  it "will not sign for a key with a passphrase, or for a file that is not the key the root names" do
    agent = IdentitySpecAgent.new
    begin
      locked = agent.root(locked_key(agent, "locked"))
      Burl::Identity::FileSigner.new(locked).unusable.not_nil!.should contain("has a passphrase")
      expect_raises(Burl::Identity::KeyFileUnusable, /has a passphrase/) { Burl::Identity::FileSigner.new(locked).sign(STATEMENT) }
      other = agent.root(agent.keygen("ed25519", "other"))
      swapped = Burl::Identity::Root.new(other.fingerprint, other.public_key, "x", File.join(agent.ssh_dir, "plain"))
      agent.keygen("ed25519", "plain")
      expect_raises(Burl::Identity::KeyFileUnusable, /is not the key/) { Burl::Identity::FileSigner.new(swapped).sign(STATEMENT) }
    ensure
      agent.close
    end
  end
end

describe Burl::Identity::AgentOrFileSigner do
  it "signs from the file when there is no agent, and when the agent does not hold the key" do
    agent = IdentitySpecAgent.new
    begin
      root = agent.root(agent.keygen("ed25519", "plain"))
      [nil, agent.socket].each do |socket|
        signer = agent.store(socket).signer(root)
        Burl::Identity.verify?(root.public_key, STATEMENT, signer.sign(STATEMENT)).should be_true
      end
    ensure
      agent.close
    end
  end

  it "uses the agent when it holds the key: a key file that has gone does not matter" do
    agent = IdentitySpecAgent.new
    begin
      path = agent.keygen("ed25519", "plain")
      root = agent.root(path)
      agent.add(path)
      File.delete(path)
      Burl::Identity.verify?(root.public_key, STATEMENT, agent.store.signer(root).sign(STATEMENT)).should be_true
    ensure
      agent.close
    end
  end

  it "still refuses, with the agent's own reason, a key with a passphrase that no agent holds" do
    agent = IdentitySpecAgent.new
    begin
      root = agent.root(locked_key(agent, "locked"))
      expect_raises(Burl::Identity::KeyNotInAgent) { agent.store.signer(root).sign(STATEMENT) }
      expect_raises(Burl::Identity::NoAgent) { agent.store(nil).signer(root).sign(STATEMENT) }
    ensure
      agent.close
    end
  end

  it "does not fall back when the agent accepts the connection and never answers" do
    agent = IdentitySpecAgent.new
    server = nil
    begin
      root = agent.root(agent.keygen("ed25519", "plain"))
      silent = File.join(agent.dir, "silent.sock")
      server = UNIXServer.new(silent)
      spawn do
        while client = server.try(&.accept?)
          spawn hold_open(client)
        end
      end
      store = Burl::Identity::Store.new(agent.config_dir, silent, 300.milliseconds)
      expect_raises(Burl::Identity::AgentSilent) { store.signer(root).sign(STATEMENT) }
    ensure
      server.try(&.close)
      agent.close
    end
  end
end

describe "the router service's identity (ROUTER-3: the service holds no key)" do
  it "does not sign from an unencrypted key file that is right there, with no agent" do
    agent = IdentitySpecAgent.new
    begin
      root = agent.root(agent.keygen("ed25519", "plain"))
      # Control: an ordinary Store signs from that same file.
      ordinary = Burl::Identity::Store.new(agent.config_dir, nil)
      Burl::Identity.verify?(root.public_key, STATEMENT, ordinary.signer(root).sign(STATEMENT)).should be_true
      # The service's does not, and does not sign for a key an agent lacks.
      service = Burl::Router::Run.service_identity(agent.config_dir, nil)
      expect_raises(Burl::Identity::NoAgent) { service.signer(root).sign(STATEMENT) }
      expect_raises(Burl::Identity::KeyNotInAgent) do
        Burl::Router::Run.service_identity(agent.config_dir, agent.socket).signer(root).sign(STATEMENT)
      end
      # Positive control: it signs once the agent holds the key.
      agent.add(File.join(agent.ssh_dir, "plain"))
      Burl::Identity.verify?(root.public_key, STATEMENT,
        Burl::Router::Run.service_identity(agent.config_dir, agent.socket).signer(root).sign(STATEMENT)).should be_true
    ensure
      agent.close
    end
  end
end
