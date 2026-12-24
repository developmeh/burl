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
      # `answered_by` is the key the channel was answered under when it did
      # (nil behind a web server), which every later request must meet.
      record PersonTicket, id : String, poll : String, home : Burl::Identity::Root, answered_by : Bytes? = nil

      # The other burl's root, for today's code (`GET /pair?kind=person`),
      # with its notebook and the number it gave for one request. A burl
      # that is not showing a code to add a person refuses with
      # `Host::REFUSED_NOT_SHOWING`. This is a first meeting by code: it goes
      # to the key kept for the address, or to `expect`, the new key a listed
      # row shows, and with neither to whoever answers there. `OtherHost` when
      # what answers has another key than `expect`, and it was sent nothing.
      def self.person_home(base_url : String, code : String, *, expect : String? = nil) : PairHome
        read_pair_home(base_url, code, "#{Host::PAIR_ROUTE}?kind=person",
          first_expected(base_url, code, KnownHosts.path, KnownHostKeys.path, expect))
      rescue ex : OlderHome
        raise OlderHome.new(ex.computer, PAIR_NEEDS_UPDATE)
      end

      # Asks the other burl to add `signer`'s root as a person, for today's
      # code: signs `Host.person_statement` to prove this machine holds its
      # key, and sends it with the key and the number the statement names.
      # A locked key raises `SignRefused` before anything is sent.
      #
      # A home that gave a number is never sent the older statement. One
      # that gave none is a burl from before the number, which checks only
      # the older statement, so that is what it is sent.
      def self.person_request(base_url : String, code : String, signer : Burl::Identity::Signs,
                              home : PairHome) : PersonTicket
        me = signer.root
        nonce, notebook = home.nonce, home.notebook
        statement = if nonce && notebook
                      Host.person_statement(notebook, me.fingerprint, home.fingerprint, nonce, me.name)
                    else
                      Host.person_legacy_statement(me.fingerprint, home.fingerprint)
                    end
        proof = signer.sign(statement)
        body = JSON.build do |json|
          json.object do
            json.field "kind", "person"
            json.field "root", {fingerprint: me.fingerprint, public_key: Base64.strict_encode(me.public_key), name: me.name}
            json.field "proof", Base64.strict_encode(proof)
            nonce.try { |given| json.field "nonce", given } if notebook
          end
        end
        response = person_post(base_url, Host::PAIR_ROUTE, HTTP::Headers{Host::CODE_HEADER => code}, body, home.answered_by, home.name)
        parsed = JSON.parse(response.body)
        PersonTicket.new(parsed["id"].as_s, parsed["poll"].as_s, home.root, home.answered_by)
      end

      # One poll: "waiting", "accepted" (the other side allowed) or
      # "refused" (it rejected). A request that expired raises `Refused`
      # with status 404.
      def self.person_poll(base_url : String, ticket : PersonTicket) : String
        response = person_get(base_url, "#{Host::PAIR_PREFIX}#{ticket.id}", HTTP::Headers{Host::PAIR_POLL_HEADER => ticket.poll}, ticket)
        JSON.parse(response.body)["status"].as_s
      end

      # Tells the other burl this side allowed (`allowed` true) or
      # withdrew its request (false, P4's Cancel).
      def self.person_answer(base_url : String, ticket : PersonTicket, allowed : Bool) : Nil
        person_post(base_url, "#{Host::PAIR_PREFIX}#{ticket.id}", HTTP::Headers{Host::PAIR_POLL_HEADER => ticket.poll},
          {answer: allowed ? "allowed" : "withdrawn"}.to_json, ticket.answered_by, ticket.home.name)
      end

      private def self.person_post(base_url : String, route : String, headers : HTTP::Headers, body : String,
                                   answered_by : Bytes?, name : String) : HTTP::Client::Response
        headers["Content-Type"] = "application/json"
        response = begin
          connected(base_url, met_under(base_url, answered_by, name)) do |http|
            post_capped(http, at(base_url, route), headers, body)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        response
      end

      private def self.person_get(base_url : String, route : String, headers : HTTP::Headers, ticket : PersonTicket) : HTTP::Client::Response
        response = begin
          connected(base_url, met_under(base_url, ticket.answered_by, ticket.home.name)) do |http|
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
