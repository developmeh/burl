require "./database"
require "./identity"
require "./identity_agent_state"
require "./serve/host_key"
require "./serve/host_statement"

module Burl
  # `burl-backend sign-key PATH` (plan 2622, CH4): signs this computer's key
  # with the owner key PATH's file uses, for a `burl-backend serve` of it.
  #
  # It is the Serve panel's button in a terminal. `HostStatement.load` signs
  # and stores the statement the button would, or keeps the one already
  # stored, and a running serve reads it at its next `/host`. Serving never
  # signs (ADR-0075). The file is not opened, only looked up by its path, so
  # signing for a notebook that another program has open changes nothing in
  # it. burl never asks for a passphrase.
  module SignKeyCLI
    # Paul's words (REVIEW 2906). The last three are the Serve panel's and
    # the router's, ended for a terminal.
    SIGNED       = "This computer's key is signed."
    NO_AGENT     = "No ssh-agent is running. Start one and add your key, then run this again."
    NOT_HELD     = "Your key is not in ssh-agent. Run ssh-add, then run this again."
    DID_NOT_SIGN = "Your key did not sign. Nothing changed."
    SILENT       = "ssh-agent did not answer. If it is asking for a passphrase, answer it, then run this again."
    NO_KEY       = ->(path : String) { "You have no key for #{path}. Run this as the user that runs serve." }
    NOT_SAVED    = ->(reason : String) { "Signed, but the signature could not be saved: #{reason}. Nothing changed." }

    # What `serve` prints as it starts, while no statement is stored for the
    # key it serves with.
    SERVE_NOT_SIGNED = ->(path : String) { "This computer's key is not signed yet. Paired phones and computers cannot sync until it is. " \
                                           "Run burl-backend sign-key #{path} to sign it." }

    # `SERVE_NOT_SIGNED` for a serve of `path`, whose file reads `root`; nil
    # once that root has signed, and with identity off, where nothing pairs.
    def self.not_signed_line(path : String, root : Identity::Root?, host_key : Serve::HostKey) : String?
      return nil unless root && Serve::HostStatement.stored(root, host_key.pair).nil?
      SERVE_NOT_SIGNED.call(path)
    end

    def self.run(path : String, identity : Identity::Store, stdout : IO, stderr : IO) : Int32
      raise Database::NotFoundError.new(path) unless File.exists?(path)
      raise CLI::NotANotebook.new(path, "sign") unless Database.database_file?(path)
      mine = identity.for_file(path)
      line = mine ? sign(mine, identity) : NO_KEY.call(path)
      (line == SIGNED ? stdout : stderr).puts line
      line == SIGNED ? 0 : 1
    end

    # Signs, and answers the sentence that says what came of it. ssh-agent
    # answers a declined confirm and a key it does not hold the same way, so
    # after a refusal it is asked which this was, as the panel asks.
    private def self.sign(mine : Identity::Root, identity : Identity::Store) : String
      Serve::HostStatement.load(identity.signer(mine), Serve::HostKey.load.pair)
      SIGNED
    rescue Identity::KeyNotInAgent
      Identity.agent_state(mine, identity.agent_socket).holds? ? DID_NOT_SIGN : NOT_HELD
    rescue Identity::NoAgent
      NO_AGENT
    rescue Identity::AgentSilent
      SILENT
    rescue Identity::SignRefused
      DID_NOT_SIGN
    rescue ex : File::Error | IO::Error
      NOT_SAVED.call(ex.message || ex.class.name)
    end
  end
end
