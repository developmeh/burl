require "json"
require "base64"
require "http/client"

module Burl
  module Serve
    # Adding a person by pairing, on the side that types the code (plan
    # 411, PAIR-PERSON; frames trust-p3-type-code and trust-p4-typer-allow
    # on REVIEW 2187). `Host`'s half is `host_person_pair.cr`. Nothing here
    # writes to a file: the typing side's trust record is written by
    # `Identity::Trust.record!` when its person presses Allow, and a
    # person's pairing never writes a link half.
    module Client
      # A person request's handle on the asker: what to poll and answer
      # with, and the root of the burl that showed the code.
      record PersonTicket, id : String, poll : String, home : Burl::Identity::Root

      # The other burl's root, for today's code (`GET /pair?kind=person`).
      # A burl that is not showing a code to add a person refuses with
      # `Host::REFUSED_NOT_SHOWING`.
      def self.person_home(base_url : String, code : String) : Burl::Identity::Root
        pair_home(base_url, code, "#{Host::PAIR_ROUTE}?kind=person").root
      end

      # Asks the other burl to add `signer`'s root as a person, for today's
      # code: signs `Host.person_statement` to prove this machine holds its
      # key, and sends it with the key. A locked key raises `SignRefused`
      # before anything is sent.
      def self.person_request(base_url : String, code : String, signer : Burl::Identity::Signs,
                              home : Burl::Identity::Root) : PersonTicket
        me = signer.root
        proof = signer.sign(Host.person_statement(me.fingerprint, home.fingerprint))
        body = {kind:  "person",
                root:  {fingerprint: me.fingerprint, public_key: Base64.strict_encode(me.public_key), name: me.name},
                proof: Base64.strict_encode(proof)}.to_json
        response = person_post(base_url, Host::PAIR_ROUTE, HTTP::Headers{Host::CODE_HEADER => code}, body)
        parsed = JSON.parse(response.body)
        PersonTicket.new(parsed["id"].as_s, parsed["poll"].as_s, home)
      end

      # One poll: "waiting", "accepted" (the other side allowed) or
      # "refused" (it rejected). A request that expired raises `Refused`
      # with status 404.
      def self.person_poll(base_url : String, ticket : PersonTicket) : String
        response = person_get(base_url, "#{Host::PAIR_PREFIX}#{ticket.id}", HTTP::Headers{Host::PAIR_POLL_HEADER => ticket.poll})
        JSON.parse(response.body)["status"].as_s
      end

      # Tells the other burl this side allowed (`allowed` true) or
      # withdrew its request (false, P4's Cancel).
      def self.person_answer(base_url : String, ticket : PersonTicket, allowed : Bool) : Nil
        person_post(base_url, "#{Host::PAIR_PREFIX}#{ticket.id}", HTTP::Headers{Host::PAIR_POLL_HEADER => ticket.poll},
          {answer: allowed ? "allowed" : "withdrawn"}.to_json)
      end

      private def self.person_post(base_url : String, route : String, headers : HTTP::Headers, body : String) : HTTP::Client::Response
        headers["Content-Type"] = "application/json"
        response = begin
          HTTP::Client.new(URI.parse(base_url)) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            Client.bound(http)
            post_capped(http, at(base_url, route), headers, body)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        response
      end

      private def self.person_get(base_url : String, route : String, headers : HTTP::Headers) : HTTP::Client::Response
        response = begin
          HTTP::Client.new(URI.parse(base_url)) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            Client.bound(http)
            get_capped(http, at(base_url, route), headers)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        response
      end
    end
  end
end
