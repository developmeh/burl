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
      # No agent holds it, and the key file has no passphrase, so a save signs
      # from the file (REVIEW 1686 Q5). Only `Identity.signing_state` says it.
      FromFile

      # Whether a save signs: the agent holds the key, or the file does.
      def signs? : Bool
        holds? || from_file?
      end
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

    # Whether an agent answers at all, or is only slow: a key with a
    # passphrase says "not running" or "does not hold it" from this.
    def self.agent_running?(agent_socket : String?, timeout : Time::Span = UI_LIST_TIMEOUT) : Bool
      SshAgent::Client.open(agent_socket, timeout) { true }
    rescue SshAgent::Timeout
      true
    rescue SshAgent::Error
      false
    end

    # `agent_state`, then the key file: where the agent is not running or
    # does not hold the key, a key with no passphrase still signs, from its
    # file. A silent agent never falls back to the file (the same rule as
    # `AgentOrFileSigner`), so it stays silent here.
    def self.signing_state(root : Root, agent_socket : String?, timeout : Time::Span = UI_LIST_TIMEOUT) : AgentState
      state = agent_state(root, agent_socket, timeout)
      return state unless state.no_agent? || state.not_holding?
      key_file_signs?(root) ? AgentState::FromFile : state
    end

    # Whether the file at `root.key_path` is an unencrypted Ed25519 key and
    # is the key `root` names.
    def self.key_file_signs?(root : Root) : Bool
      read = KeyFile.read(root.key_path)
      read.seed != nil && read.public_key == root.public_key
    end
  end
end
