require "base64"
require "../identity"
require "../identity_link"
require "./settings"
require "./control"
require "./wire"

module Burl
  module Router
    # Accepting a waiting pair request: the one place home's half is signed
    # for a router (plan 1629, ROUTER-3 and ROUTER-5). `burl-backend router
    # accept` and the router window's Accept button both call `.run`, so the
    # checks and the sentences are the same in each.
    #
    # **The service holds no key.** The half is signed here, with the
    # caller's own agent, and sent over the control socket; the service
    # checks it against the root it reads for that notebook's file before it
    # writes anything. So the caller must be the user the service reads
    # identity as (`identity.json` in the same config directory, plan 1629
    # D11): anyone else is told so before the agent is asked.
    module Accept
      # Signs home's half of `request` through `identity` and sends it with
      # `control`; the notebook it was accepted into. Raises `Refused` with
      # a sentence for each way it cannot, and the request stays waiting.
      def self.run(request : Pending, identity : Identity::Store, control : Control::Client = Control::Client.new) : String
        home = request.home || raise Refused.new(
          "the router service reads no identity for #{request.path}, so it has no root to accept as; " \
          "set identity up for that file as the user the service runs as, then try again")
        notebook = request.notebook_id || raise Refused.new(
          "#{request.notebook} has no notebook id yet, so nothing can pair with it: open it once with this version of burl")
        mine = identity.for_file(request.path) || raise Refused.new(
          "you have no identity for #{request.path}, so your agent has nothing to sign with; " \
          "the service reads #{home} for it")
        unless mine.fingerprint == home
          raise Refused.new("the service reads #{home} as home's root for #{request.notebook}, " \
                            "and your key for it is #{mine.fingerprint}; run this as the user the service runs as")
        end
        half = identity.signer(mine).sign(Identity::Link.statement(notebook, home, request.asker))
        control.call("accept", {"id" => request.id, "half" => Base64.strict_encode(half)})["notebook"].as_s
      rescue ex : Identity::SignRefused
        raise Refused.new(ex.message.to_s)
      end
    end
  end
end
