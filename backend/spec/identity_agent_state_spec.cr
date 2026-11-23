require "./spec_helper"

# REVIEW 1686: what the Settings identity section says about ssh-agent is
# `Identity.agent_state`, one of four answers about a key. A real OpenSSH
# agent on a socket of its own (`IdentitySpecAgent`, identity_spec.cr) is
# the presence case for "holds" and "not holding"; a path nothing listens
# on and a server that never answers are the other two.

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
          spawn { client.gets }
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
