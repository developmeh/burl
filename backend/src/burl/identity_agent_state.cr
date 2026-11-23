require "./identity"

module Burl
  module Identity
    # Whether a save that has to sign would find its key in ssh-agent, said
    # as the Settings panel needs it (plan 411, REVIEW 1686): one of four
    # answers, asked once when the panel opens and not every frame, since a
    # silent agent costs `UI_LIST_TIMEOUT`.
    enum AgentState
      # The agent answered and holds the key.
      Holds
      # Nothing answers at the agent's socket, or `SSH_AUTH_SOCK` names none.
      NoAgent
      # An agent answered and does not hold the key.
      NotHolding
      # An agent accepted the connection and did not answer in time.
      Silent
    end

    # `root`'s key against the agent at `agent_socket`, within `timeout`.
    def self.agent_state(root : Root, agent_socket : String?, timeout : Time::Span = UI_LIST_TIMEOUT) : AgentState
      held = SshAgent::Client.open(agent_socket, timeout) { |client| client.ed25519_identities.map(&.public_key) }
      held.includes?(root.public_key) ? AgentState::Holds : AgentState::NotHolding
    rescue SshAgent::Timeout
      AgentState::Silent
    rescue SshAgent::NoAgent
      AgentState::NoAgent
    rescue SshAgent::Error
      AgentState::NoAgent
    end
  end
end
