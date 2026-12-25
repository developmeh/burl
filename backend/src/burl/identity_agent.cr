require "./identity"
require "./identity_alias"
require "./identity_link"

module Burl
  module Identity
    # Which key is an agent's, as one machine reads a file (REVIEW 2555,
    # brief 3076). An agent's key is certified by the machine it runs on:
    # that machine signs the agent's key and name (`Alias.statement`). A
    # row of kind `alias` in `identity_keys` is only a label, and anybody
    # can sign a certificate about anybody's key, so the answer here comes
    # from a certificate that verifies, by a machine that is yours now.
    module Agent
      # Remembered as `Link::VERDICTS` is: the question is asked wherever
      # a level or a shader's writer is read.
      VERDICTS = Link::Verdicts.new

      # Whether `key` is an agent's key as `home` reads this file: some
      # certificate for it verifies, signed by `home` or by a machine
      # linked with `home` and not ended.
      #
      # `home`'s own key and a linked machine's key are never an agent's,
      # whatever rows or certificates the file holds; that is asked first.
      def self.agent?(db : DB::Database | DB::Connection, key : String, home : String) : Bool
        return false if key == home || Link.linked?(db, home, key) # rule:agentyoursfirst
        agent_keys = Identity.keys_for(db, key)
        return false if agent_keys.empty?
        rows = db.query_all(<<-SQL, key, as: {String, String, Bytes})
          SELECT root_fingerprint, alias_name, signature FROM alias_certificates WHERE alias_fingerprint = ?
          SQL
        rows.any? do |(root, name, signature)|
          next false unless root == home || Link.linked?(db, home, root) # rule:agentcertifier
          certifies?(db, root, key, agent_keys, name, signature)         # rule:agentcertified
        end
      end

      # Whether `signature` is `root`'s certificate of the agent `name`
      # under `key`, against a key this file holds for `root`.
      private def self.certifies?(db : DB::Database | DB::Connection, root : String, key : String,
                                  agent_keys : Array(Bytes), name : String, signature : Bytes) : Bool
        root_keys = Identity.keys_for(db, root)
        return false if root_keys.empty?
        VERDICTS.verdict("agent certificate", root, "#{key} #{name}", signature) do
          agent_keys.any? do |agent_key|
            bytes = Alias.statement(root, agent_key, name)
            root_keys.any? { |root_key| Identity.verify?(root_key, bytes, signature) }
          end
        end
      end
    end
  end
end
