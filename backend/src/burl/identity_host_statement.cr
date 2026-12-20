require "./ssh_agent"

module Burl
  module Identity
    # The bytes home's root signs to say that a machine serves with a host
    # key pair (plan 2622, HK2): the SSH strings `TAG`, the root's
    # fingerprint, the host key's v2 fingerprint and when it was made, in
    # whole seconds since the epoch. Here, and not in the serve tree, so a
    # client that signs one for a router (`Router::Statement`) does not
    # link the server (ADR-0058).
    module HostStatementText
      TAG = "burl host statement v1"

      def self.statement(root_fingerprint : String, host_fingerprint : String, made_at : Int64) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG)
          w.string(root_fingerprint)
          w.string(host_fingerprint)
          w.string(made_at.to_s)
        end
      end
    end
  end
end
