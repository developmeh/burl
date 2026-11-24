require "./spec_helper"

# REVIEW 1686: what the Settings identity section says about ssh-agent is
# `Identity.agent_state`, one of four answers about a key. A real OpenSSH
# agent on a socket of its own (`IdentitySpecAgent`, identity_spec.cr) is
# the presence case for "holds" and "not holding"; a path nothing listens
# on and a server that never answers are the other two.

# Reads from an accepted socket and says nothing back: the silent agent.
# A named call, so `spawn hold_open(client)` evaluates `client` at once. A
# spawned block reads the accept loop's own variable when the new fiber
# starts, by which time the loop has moved it on.
private def hold_open(client : UNIXSocket) : Nil
  client.gets
end

private def agent_state_root(agent : IdentitySpecAgent) : {String, Burl::Identity::Root}
  path = agent.keygen("ed25519", "burl_ed25519")
  {path, agent.root(path)}
end

describe "Burl::Identity.agent_state" do
  it "says an agent that holds the key holds it, and one that does not, does not" do
    agent = IdentitySpecAgent.new
    begin
      path, root = agent_state_root(agent)
      Burl::Identity.agent_state(root, agent.socket).should eq(Burl::Identity::AgentState::NotHolding)
      agent.add(path)
      Burl::Identity.agent_state(root, agent.socket).should eq(Burl::Identity::AgentState::Holds)
    ensure
      agent.close
    end
  end

  it "says there is no agent when nothing answers at the socket, or no socket is named" do
    agent = IdentitySpecAgent.new
    begin
      _, root = agent_state_root(agent)
      Burl::Identity.agent_state(root, File.join(agent.dir, "nothing.sock")).should eq(Burl::Identity::AgentState::NoAgent)
      Burl::Identity.agent_state(root, nil).should eq(Burl::Identity::AgentState::NoAgent)
    ensure
      agent.close
    end
  end

  it "says an agent that accepts and never answers is silent, within the timeout" do
    agent = IdentitySpecAgent.new
    server = nil
    begin
      _, root = agent_state_root(agent)
      silent = File.join(agent.dir, "silent.sock")
      server = UNIXServer.new(silent)
      spawn do
        while client = server.try(&.accept?)
          spawn hold_open(client)
        end
      end
      started = Time.instant
      Burl::Identity.agent_state(root, silent, 300.milliseconds).should eq(Burl::Identity::AgentState::Silent)
      (Time.instant - started).should be < 3.seconds
    ensure
      server.try(&.close)
      agent.close
    end
  end
end

# REVIEW 1692: the Settings ! shows only where neither the agent nor the key
# file can sign, so `signing_state` adds the file to `agent_state`.
describe "Burl::Identity.signing_state" do
  it "says an unencrypted key signs from its file where the agent is missing or does not hold it" do
    agent = IdentitySpecAgent.new
    begin
      path, root = agent_state_root(agent)
      Burl::Identity.signing_state(root, agent.socket).should eq(Burl::Identity::AgentState::FromFile)
      Burl::Identity.signing_state(root, nil).should eq(Burl::Identity::AgentState::FromFile)
      Burl::Identity.signing_state(root, agent.socket).signs?.should be_true
      agent.add(path)
      Burl::Identity.signing_state(root, agent.socket).should eq(Burl::Identity::AgentState::Holds)
    ensure
      agent.close
    end
  end

  it "keeps the agent's answer for a key with a passphrase, which the file cannot sign for" do
    agent = IdentitySpecAgent.new
    begin
      path = agent.keygen("ed25519", "locked_ed25519", "secret")
      root = agent.root(path)
      Burl::Identity.signing_state(root, agent.socket).should eq(Burl::Identity::AgentState::NotHolding)
      Burl::Identity.signing_state(root, nil).should eq(Burl::Identity::AgentState::NoAgent)
      Burl::Identity.signing_state(root, nil).signs?.should be_false
    ensure
      agent.close
    end
  end

  it "does not fall back to the file for an agent that did not answer" do
    agent = IdentitySpecAgent.new
    server = nil
    begin
      _, root = agent_state_root(agent)
      silent = File.join(agent.dir, "silent.sock")
      server = UNIXServer.new(silent)
      spawn do
        while client = server.try(&.accept?)
          spawn hold_open(client)
        end
      end
      Burl::Identity.signing_state(root, silent, 300.milliseconds).should eq(Burl::Identity::AgentState::Silent)
    ensure
      server.try(&.close)
      agent.close
    end
  end

  it "says whether an agent answers at all" do
    agent = IdentitySpecAgent.new
    begin
      Burl::Identity.agent_running?(agent.socket).should be_true
      Burl::Identity.agent_running?(File.join(agent.dir, "nothing.sock")).should be_false
      Burl::Identity.agent_running?(nil).should be_false
    ensure
      agent.close
    end
  end
end
