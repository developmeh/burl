require "json"
require "base64"
require "http/server"

module Burl
  module Serve
    # Adding a person by pairing, on the side that shows a code (plan 411,
    # PAIR-PERSON; frames trust-p2-show-code to trust-p4-typer-allow on
    # REVIEW 2187). It rides ID1-PAIR's routes: `GET /pair?kind=person`
    # gives this side's root, and `POST /pair` with `"kind": "person"`
    # carries the asker's. Kept beside `host_pair.cr` so that file stays
    # under the shape limit.
    #
    # Show a code has a code of its own, apart from Serve's (Paul, REVIEW
    # 2558 item 6): `@person_gate`, made when Show a code opens and dropped
    # when it closes. It admits the two person routes and nothing else, and
    # Serve's code no longer admits them. While it shows, Serve's code is
    # refused whenever it equals that code, so the code P2 shows never
    # reaches anything but pairing. A host that is `pairing_only?` (Show a
    # code opened with Serve off) answers the pair routes only.
    #
    # A person's pairing never sends or writes a link half. The asker
    # proves it holds its key by signing `#person_statement`, which no link
    # half, trust record or attribution can be mistaken for. Each side
    # writes only its own trust record when that side presses Allow
    # (question 13), so one side allowing alone leaves exactly what pasting
    # a key would have.
    class Host
      PERSON_STATEMENT_TAG = "burl person pair v2"
      # The tag of the statement a burl before v2 signs. This side never
      # accepts it: a proof over it is not this key's signature for the
      # statement asked. An asker signs it only for a home that sent no number.
      PERSON_LEGACY_TAG = "burl person pair v1"

      # Said when the proof's number is not one this side is holding: it
      # was used already, or it is older than `PERSON_NONCE_LIFETIME`.
      PERSON_NONCE_GONE = "That did not go through. Type the code again."

      # How long a number given at `GET /pair?kind=person` can be used,
      # and how many are held at once; the oldest goes first.
      PERSON_NONCE_LIFETIME = 2.minutes
      PERSON_NONCE_CAP      = 64

      # The asker picked a burl that is not showing a code to add a person:
      # its Serve may be on for a pull, but its owner has not pressed Show
      # a code. The asker names the burl in its own sentence (P3 mark 4).
      REFUSED_NOT_SHOWING = "not-showing"
      PERSON_NOT_SHOWING  = "this burl is not showing a code to add a person"

      # `POST /pair/<id>`: a person request's asker answering it. Matched in
      # `#handle`'s POST case beside `PAIR_ROUTE` (`#serve_pair_post`).
      PAIR_ANSWER_PATH = %r{\A/pair/}

      # Said by a host that is `pairing_only?` to every route but pairing's.
      PAIRING_ONLY = "this burl is showing a code to add a person, and serves nothing else"

      # Whether Show a code (P2) is open on this burl. While it is, the
      # advert carries `pair=person` and the person routes answer.
      @person_pairing = false

      # Show a code's gate while it is open, else nil. `person_gate_for`
      # makes each one; a spec passes one with a secret or a clock it knows.
      # Its code works for `Gate::SHOW_FOR` once shown, as every other does.
      @person_gate : Gate? = nil
      property person_gate_for : Proc(Gate) = -> { Gate.new(on_demand: true) }

      # Set before `#listen` on a host started only to show a code: Serve's
      # code admits nothing, and only the pair routes answer.
      property? pairing_only : Bool = false

      # The code P2 shows, and the seconds until it changes; nil while
      # Show a code is closed, and once its 5 minutes have gone.
      def person_code : String?
        showing_person_gate.try(&.code)
      end

      def person_seconds_remaining : Int32?
        showing_person_gate.try(&.seconds_remaining)
      end

      # The seconds the code goes on showing, or nil when none shows.
      def person_shows_seconds_left : Int32?
        @person_gate.try(&.showing_seconds_left)
      end

      private def showing_person_gate : Gate?
        @person_gate.try { |gate| gate if gate.showing? }
      end

      # "Show a code" again, on a card whose code has ended.
      def show_person_code! : Nil
        return unless gate = @person_gate
        gate.show!
        announce_pairing(true)
      end

      # Serve's gate, as every route but the person ones asks it: refused
      # on a host that is `pairing_only?`. Serve's gate answers first, and
      # only a code it admitted is compared with the one Show a code shows
      # now, which is never Serve's to take, so every other answer is
      # Serve's gate's own. The code is compared, not admitted, so Serve's
      # traffic spends none of the person gate's attempts.
      private def serve_code_verdict(code : String?, use_up : Bool = false, quiet : Bool = false) : Gate::Verdict
        if @pairing_only
          @gate.decided("serve_code_off") unless quiet
          return Gate::Verdict::Denied
        end
        persons = false
        verdict = @gate.admit(code, use_up: use_up, quiet: quiet,
          shows_a_code: -> { persons = shown_by_show_a_code?(code) })
        persons ? Gate::Verdict::Denied : verdict
      end

      private def shown_by_show_a_code?(code : String?) : Bool
        return false unless code && (person = showing_person_gate)
        Totp.valid?(person.secret, code, at: person.clock.call)
      end

      # A `pairing_only?` host's refusal of any route but `/pair` and
      # `/pair/<id>`. True when that refusal was written.
      private def pairing_only_refused?(context : HTTP::Server::Context, path : String) : Bool
        return false unless @pairing_only
        return false if path == PAIR_ROUTE || path.starts_with?(PAIR_PREFIX)
        @gate.decided("serve_code_off")
        refuse(context, 409, PAIRING_ONLY)
        true
      end

      # The route a request names inside this host's mount, when this host
      # serves it. Nil once the refusal is written: 404 outside the mount,
      # then what a `pairing_only?` host says to a route it does not serve.
      private def served_route(context : HTTP::Server::Context) : String?
        path = route_of(context.request.path)
        unless path
          refuse(context, 404, "no such route")
          return nil
        end
        pairing_only_refused?(context, path) ? nil : path
      end

      # The numbers given out and not yet used, each with when it was
      # given. In memory only: closing Show a code forgets them all.
      @person_nonces = {} of String => Time
      @person_nonce_lock = Mutex.new

      # What the asker signs to prove it holds `asker`'s key: for `home`,
      # in `notebook`, for the one request `nonce` was given for, under
      # `name`. So a proof is worth nothing in another notebook this
      # machine serves, a second time, or under another name. The name is
      # last because it is the only part that may hold a line break.
      def self.person_statement(notebook : String, asker : String, home : String, nonce : String, name : String) : Bytes
        "#{PERSON_STATEMENT_TAG}\n#{notebook}\n#{asker}\n#{home}\n#{nonce}\n#{name}\n".to_slice
      end

      # The statement a burl before v2 signs, which names only the two keys.
      def self.person_legacy_statement(asker : String, home : String) : Bytes
        "#{PERSON_LEGACY_TAG}\n#{asker}\n#{home}\n".to_slice
      end

      # A fresh number for one person request, for `GET /pair?kind=person`.
      private def person_nonce(at : Time = Time.utc) : String
        nonce = Random::Secure.hex(16)
        @person_nonce_lock.synchronize do
          @person_nonces.reject! { |_, given| at - given >= PERSON_NONCE_LIFETIME }
          @person_nonces.shift if @person_nonces.size >= PERSON_NONCE_CAP
          @person_nonces[nonce] = at
        end
        nonce
      end

      # Uses `nonce` up. True when this side gave it, within
      # `PERSON_NONCE_LIFETIME`, and nothing has used it before.
      private def spend_person_nonce!(nonce : String, at : Time = Time.utc) : Bool
        given = @person_nonce_lock.synchronize { @person_nonces.delete(nonce) }
        !given.nil? && at - given < PERSON_NONCE_LIFETIME
      end

      def person_pairing? : Bool
        @person_pairing
      end

      # Show a code opens (true) or closes (false). The advert is announced
      # again with or without `pair=person`, so a picker on the network
      # marks this burl "code on" only while the code shows.
      def person_pairing=(on : Bool) : Nil
        return if on == @person_pairing
        @person_pairing = on
        # A fresh code for each opening; closing drops it.
        @person_gate = on ? shown_person_gate : nil
        # A sign-in bought with the code while it showed ends with it.
        @gate.end_passing_sessions! unless on
        @person_nonce_lock.synchronize { @person_nonces.clear } unless on
        announce_pairing(on)
      end

      private def shown_person_gate : Gate
        gate = @person_gate_for.call
        gate.on_show_ended = ->(ended : Gate::ShowEnded) do
          announce_pairing(false) if ended.ended_by == "expired"
        end
        gate.show!
        gate
      end

      # The advert says "code on" only while a code shows.
      private def announce_pairing(on : Bool) : Nil
        return unless advert = @advert
        @advert = advert.with_pairing(on)
        return unless responder = @responder
        @responder = nil
        responder.close(goodbye: false)
        advertise
      end

      # The person requests for the Show a code card, oldest first.
      def person_requests : Array(PairRequests::Request)
        @pair_requests.people
      end

      # P2's Allow: this side's trust record for the asker, at `level`,
      # signed with `signer`'s key. `Identity::Trust.record!` refuses this
      # machine's own key, an ended key and a linked one with the frames'
      # sentences, and a locked key raises `SignRefused`; nothing is
      # written then. Raises `ArgumentError` when the request is gone.
      def allow_person!(id : String, signer : Identity::Signs, level : String) : Nil
        request = @pair_requests.people.find { |r| r.id == id } ||
                  raise ArgumentError.new("that request is gone: it expired, or was withdrawn")
        return if request.status.accepted?
        asker = request.root
        Identity::Trust.record!(@database.db, signer, asker.fingerprint, level,
          key: asker.public_key, name: asker.name)
        save_committed
        @pair_requests.person_allowed!(id)
        log("person #{id[0, 8]} allowed at #{level}: #{asker.fingerprint}")
      end

      # P2's Reject: the asker's next poll reads `refused`. Nothing is written.
      def reject_person!(id : String) : Nil
        @pair_requests.refuse!(id)
        log("person #{id[0, 8]} rejected")
      end

      # Whether a `GET /pair` asks for a person's pairing.
      private def person_query?(context : HTTP::Server::Context) : Bool
        context.request.query_params["kind"]? == "person"
      end

      # A person route's admission: Show a code's own code and nothing
      # else. While Show a code is closed, 409 and `REFUSED_NOT_SHOWING`;
      # a wrong code is 401, and a spent step 429, as Serve's own gate
      # says them. True when a refusal was written.
      private def person_refused?(context : HTTP::Server::Context) : Bool
        unless @person_pairing && (gate = @person_gate)
          @gate.decided("code_not_showing")
          context.response.headers[REFUSAL_HEADER] = REFUSED_NOT_SHOWING
          refuse(context, 409, PERSON_NOT_SHOWING)
          return true
        end
        case gate.admit(context.request.headers[CODE_HEADER]?)
        in Gate::Verdict::Throttled
          refuse(context, 429, "too many attempts for this code; wait for it to change")
          true
        in Gate::Verdict::Denied
          refuse(context, 401, "adding a person needs the code Show a code shows, in #{CODE_HEADER}")
          true
        in Gate::Verdict::NotShowing
          context.response.headers[REFUSAL_HEADER] = REFUSED_NOT_SHOWING
          refuse(context, 409, PERSON_NOT_SHOWING)
          true
        in Gate::Verdict::Admitted
          false
        end
      end

      # Whether a `POST /pair` body asks to add a person.
      private def person_body?(body : String) : Bool
        JSON.parse(body)["kind"]?.try(&.as_s?) == "person"
      rescue JSON::ParseException
        false
      end

      # Why a person's proof is not taken, as a status and a sentence, or
      # nil when it is: the asker's signature over `.person_statement` for
      # this notebook, a number this side gave and nobody has used, and the
      # name the request carries. The older statement is not that, so it
      # is never taken, with a number in the body or without one. The number is used up
      # only by a proof that verifies, so nobody else can spend it.
      private def person_proof_refusal(root : Identity::Root, home : Identity::Root, proof : Bytes, nonce : String?) : {Int32, String}?
        notebook = Identity::Link.notebook_of(@database.db) || return {409, PAIR_NO_NOTEBOOK}
        statement = nonce.try { |given| Host.person_statement(notebook, root.fingerprint, home.fingerprint, given, root.name) }
        unless nonce && statement && Identity.verify?(root.public_key, statement, proof)
          return {400, "that proof is not this key's signature for #{home.fingerprint}"}
        end
        spend_person_nonce!(nonce) ? nil : {400, PERSON_NONCE_GONE}
      end

      # `POST /pair` with `{"kind": "person", "root": {...}, "proof",
      # "nonce"}`: the asker's root, its signature over `.person_statement`
      # and the number that statement names, admitted by Show a code's
      # own code. The request then waits on the card (P2). 202 with its id
      # and poll secret, as a machine's request.
      private def serve_person_request(context : HTTP::Server::Context, body : String) : Nil
        return if person_refused?(context)
        home = @home_root.call || return refuse(context, 409, PAIR_IDENTITY_OFF)
        root, proof, nonce = begin
          parsed = JSON.parse(body)
          key = Base64.decode(parsed["root"]["public_key"].as_s)
          {Identity::Root.new(parsed["root"]["fingerprint"].as_s, key, parsed["root"]["name"].as_s, ""),
           Base64.decode(parsed["proof"].as_s), parsed["nonce"]?.try(&.as_s?)}
        rescue JSON::ParseException | KeyError | TypeCastError | Base64::Error
          return refuse(context, 400, "a person's pair request is JSON: a root's fingerprint, public_key and name, and its proof")
        end
        unless root.public_key.size == 32 && Identity.fingerprint(root.public_key) == root.fingerprint
          return refuse(context, 400, "that public key does not have that fingerprint")
        end
        return refuse(context, 400, "a machine cannot add itself as a person") if root.fingerprint == home.fingerprint
        if refusal = person_proof_refusal(root, home, proof, nonce)
          return refuse(context, refusal[0], refusal[1])
        end
        address = context.request.remote_address.try(&.to_s) || ""
        held = @pair_requests.add(root, proof, address, kind: PairRequests::Kind::Person) ||
               return refuse(context, 429, "too many pair requests are waiting; try again in a few minutes")
        id, secret = held
        log("202 #{PAIR_ROUTE} person from #{address}: #{root.fingerprint}")
        context.response.status_code = 202
        context.response.content_type = "application/json"
        JSON.build(context.response) do |json|
          json.object do
            json.field "id", id
            json.field "poll", secret
          end
        end
      end

      # A `POST` to `/pair` (a request: a machine's or a person's) or to
      # `/pair/<id>` (a person request's asker answering it).
      private def serve_pair_post(context : HTTP::Server::Context, path : String) : Nil
        return serve_pair_request(context) if path == PAIR_ROUTE
        serve_pair_answer(context, path[PAIR_PREFIX.size..])
      end

      # `POST /pair/<id>`, with the poll secret: the asker's own answer to
      # its person request, `{"answer": "allowed"}` once it pressed Allow
      # (P4), or `"withdrawn"` for Cancel, which takes the card away. 404
      # for an unknown or expired id, a wrong secret or a machine request,
      # which are not told apart; 401 for no secret at all, which says
      # nothing about which requests exist.
      private def serve_pair_answer(context : HTTP::Server::Context, id : String) : Nil
        secret = context.request.headers[PAIR_POLL_HEADER]?
        return refuse(context, 401, "an answer to a pair request needs its poll secret in #{PAIR_POLL_HEADER}") unless secret
        request = @pair_requests.poll(id, secret)
        return refuse(context, 404, "no such pair request; it may have expired") unless request && request.kind.person?
        body = context.request.body.try { |io| io.gets(MAX_PAIR_BYTES + 1) } || ""
        answer = begin
          JSON.parse(body)["answer"].as_s
        rescue JSON::ParseException | KeyError | TypeCastError
          ""
        end
        unless answer == "allowed" || answer == "withdrawn"
          return refuse(context, 400, "an answer is JSON: {\"answer\": \"allowed\"} or {\"answer\": \"withdrawn\"}")
        end
        return refuse(context, 404, "no such pair request; it may have expired") unless @pair_requests.asker_answer!(id, answer == "allowed")
        log("person #{id[0, 8]} #{answer} by the asker")
        context.response.status_code = 204
      end
    end
  end
end
