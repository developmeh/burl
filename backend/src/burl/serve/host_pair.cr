require "json"
require "base64"
require "http/server"
require "./pair_asks"
require "../trace"

module Burl
  module Serve
    # Signed requests and pairing on home (plan 411, SLICE ID1-PAIR,
    # design sections 1 to 3 on note 1556): the signed arm of `#admit`,
    # the nonce route, and the pair routes with Accept and Refuse. Kept
    # beside `host.cr` so that file stays under the 500-line shape limit,
    # as `host_phone.cr` is. `ROUTES`, `NON_GET_ROUTES` and the dispatch
    # in `host.cr` name these routes; `Host.new` sets their state.
    class Host
      # `GET /nonce` (plan 411, SLICE ID1-PAIR, design section 3 on note
      # 1556): a single-use nonce for a signed request (`Nonces`). Answered
      # before `#admit`, like `/`, because a nonce grants nothing alone.
      SIGNED_NONCE_ROUTE = "/nonce"

      # `GET /pair` and `POST /pair` (design sections 1 and 2 on note 1556):
      # home's root, then a request to be linked with it, each admitted by
      # today's code alone. `GET /pair/<id>` is the asker's poll, admitted
      # by the poll secret in `PAIR_POLL_HEADER`.
      PAIR_ROUTE       = "/pair"
      PAIR_PREFIX      = "/pair/"
      PAIR_POLL_HEADER = "X-Burl-Pair-Poll"
      # A pair request is a root and a signature; anything longer is not one.
      MAX_PAIR_BYTES = 16 * 1024
      # `POST /pair` with the token `GET /pair` handed over, in place of a
      # code (`PairAsks`).
      PAIR_ASK_HEADER = "X-Burl-Pair-Ask"
      PAIR_CODE_USED  = "That code is used up. Type the one this machine shows now."

      # Made on first use, so `Host.new` does not name it.
      @pair_asks : PairAsks? = nil

      private def pair_asks : PairAsks
        @pair_asks ||= PairAsks.new
      end

      # How a signed request fared (plan 1507, SLICE DROID-KEY, REVIEW 1625
      # Q3). `Stopped` is said only once the signature has verified, so
      # only the holder of a stopped key ever learns it was stopped; a key
      # not linked here, a bad signature, and a stranger's signature
      # naming a stopped machine are all `Refused`, the one 401.
      enum Signed
        Admitted
        Refused
        Stopped
      end

      # What `#admit` decided: the gate's three verdicts, a linked machine
      # stopped on home's Stop list, which `#refuse_stopped` answers, and a
      # signed request this host refused, which `#refuse_unlinked` answers.
      # Its own enum, not `Gate::Verdict`, because the gate only judges
      # codes; every `case admit(...)` must say what Stopped and Unlinked do.
      enum Admission
        Admitted
        Denied
        Throttled
        Stopped
        Unlinked
        NotShowing
      end

      # The header that names a refusal's kind, so a client can tell one
      # refusal from another without reading the sentence. A phone draws a
      # banner per kind (FIX B3, REVIEW 1628, b3-refused-after). A refusal
      # with no kind carries no header.
      REFUSAL_HEADER = "X-Burl-Refusal"
      # This machine's key is on home's Stop list.
      REFUSED_STOPPED = "stopped"
      # A signed request home did not admit: the key is not linked here, or
      # the request was not signed for this host. Pairing again is the remedy.
      REFUSED_UNLINKED = "unlinked"
      # Receiving is off in home's Serve panel.
      REFUSED_RECEIVE_OFF = "receive-off"
      # The file shares no history with home's, so nothing can merge.
      REFUSED_NO_COMMON_ROOT = "no-common-root"
      # A router has no notebook at this address: never attached, detached,
      # paused or its file missing (plan 1629 LINK-3). The same answer for
      # every one of them, so it names no notebook and tells nothing about
      # which exist.
      REFUSED_NOT_SERVED = "not-served"

      # Whether this host takes a `.burl` back, "on" or "off", on every
      # admitted `GET /roots` (plan 1507, F5-A; burl-router's review on
      # 1643). A phone with answers waiting asks before it sends, so a
      # receive-off home costs it no upload. Only after admission, as the
      # refusal kinds are: an unlinked caller learns nothing. A client
      # treats a missing header as unknown, never off: home may be older.
      RECEIVE_HEADER = "X-Burl-Receive"

      # The signed arm (design section 3 on note 1556). The nonce is spent
      # first, so it is gone even when what follows refuses. The request
      # must name this computer by its new key, and say the road it came by
      # (`SignedRequest::WEB_SERVER_TAG`). Then
      # `#signed_by` asks the rest. `body_sha256` is the empty body's for a
      # GET. A push goes through `#signed_head_admit` and
      # `#signed_body_admit?` instead. The verdict, and the signer when the
      # signature verified.
      private def signed_admit(context : HTTP::Server::Context, body_sha256 : String) : {Signed, String?}
        nonce = context.request.headers[SignedRequest::NONCE_HEADER]?
        return {signed_refused(SignedRequest::SIGNATURE_HEADER, "nonce"), nil} unless nonce && @nonces.spend?(nonce)
        statement = SignedRequest.statement(context.request.method, context.request.resource,
          body_sha256, @host_key.pair.fingerprint, nonce, web_server: !HomeChannel.carries?(context))
        verdict, signer = signed_by(context, statement, SignedRequest::SIGNATURE_HEADER)
        @signed_seen[signer] = Time.utc if verdict.admitted? && signer
        {verdict, signer}
      end

      # `#admit`, answered for a route with nothing more to say: true when
      # admitted, else false once the refusal is written -- a stopped
      # machine's own, 429 for a spent code step, or the one 401.
      private def admitted?(context : HTTP::Server::Context) : Bool
        !admitted_holder(context).nil?
      end

      # `#admitted?` for a route that records who asked: the signer whose
      # signature `#admit` verified, or `Fork::CODE_HOLDER` for a caller a
      # code, a cookie or a bearer admitted; nil once the refusal is
      # written. Never the X-Burl-Signer header itself, which a session
      # holder can set to any phone's name (the break pass on 34d819f14, F2).
      private def admitted_holder(context : HTTP::Server::Context) : String?
        admission, signer = admit(context)
        case admission
        in Admission::Admitted
          return signer || Fork::CODE_HOLDER # rule:verifiedholder
        in Admission::Stopped
          refuse_stopped(context)
        in Admission::Unlinked
          refuse_unlinked(context)
        in Admission::Throttled
          refuse(context, 429, "too many attempts for this code; wait for it to change")
        in Admission::Denied
          refuse(context, 401, "a current code is required in #{CODE_HEADER}, or sign in at /")
        in Admission::NotShowing
          refuse_not_showing(context)
        end
        nil
      end

      # A signed push's head, answered: the signer and the nonce for
      # `#signed_body_admit?`, or nil once the refusal is written -- a
      # stopped machine's own, or the one 401 for everything else.
      private def admit_signed_push(context : HTTP::Server::Context, declared : Int64) : {String, String}?
        case head = signed_head_admit(context, declared)
        in Signed
          head.stopped? ? refuse_stopped(context) : refuse_unlinked(context)
          nil
        in Tuple(String, String)
          head
        end
      end

      # A stopped machine's refusal: 403, `REFUSAL_HEADER`, and what to do
      # about it, which only home's Serve panel can.
      private def refuse_stopped(context : HTTP::Server::Context) : Nil
        context.response.headers[REFUSAL_HEADER] = REFUSED_STOPPED
        refuse(context, 403, SIGNED_STOPPED)
      end

      # A signed request refused: 401, `REFUSED_UNLINKED`, and home's sentence
      # in place of the code-entry one, which a machine that signs never sends.
      private def refuse_unlinked(context : HTTP::Server::Context) : Nil
        context.response.headers[REFUSAL_HEADER] = REFUSED_UNLINKED
        refuse(context, 401, SIGNED_REFUSED)
      end

      # A drain `#serve_receive` refused: 409 and the engine's sentence,
      # with `REFUSED_NO_COMMON_ROOT` when the file shares no history with
      # this one, so a phone offers a fresh copy rather than retrying.
      private def refuse_drain(context : HTTP::Server::Context, ex : Exception) : Nil
        context.response.headers[REFUSAL_HEADER] = REFUSED_NO_COMMON_ROOT if ex.is_a?(Import::NoCommonRoot)
        refuse(context, 409, ex.is_a?(Import::OutsideId) ? ex.message.to_s : "the drain was refused: #{ex.message}")
      end

      # A signed push, before a byte of its body is read (burl-support2's
      # Mediums 1 and 2 on 46cc5394): the nonce is spent now, and the head
      # signature, over the declared `content_length`, must pass
      # `#signed_by`. The signer and the nonce, for `#signed_body_admit?`;
      # nil when refused. Spent here rather than after the spool, so an
      # upload slower than `Nonces::LIFETIME` is not refused at its end.
      private def signed_head_admit(context : HTTP::Server::Context, content_length : Int64) : {String, String} | Signed
        nonce = context.request.headers[SignedRequest::NONCE_HEADER]?
        return signed_refused(SignedRequest::HEAD_SIGNATURE_HEADER, "nonce") unless nonce && @nonces.spend?(nonce)
        statement = SignedRequest.head_statement(context.request.method, context.request.resource,
          content_length, @host_key.pair.fingerprint, nonce, web_server: !HomeChannel.carries?(context))
        verdict, signer = signed_by(context, statement, SignedRequest::HEAD_SIGNATURE_HEADER)
        return verdict unless verdict.admitted? && signer
        {signer, nonce}
      end

      # The same push once its body is spooled: the request signature over
      # the spooled bytes' hash and the nonce the head spent, by the same
      # signer.
      private def signed_body_admit?(context : HTTP::Server::Context, signer : String, nonce : String,
                                     body_sha256 : String) : Bool
        statement = SignedRequest.statement(context.request.method, context.request.resource,
          body_sha256, @host_key.pair.fingerprint, nonce, web_server: !HomeChannel.carries?(context))
        verdict, by = signed_by(context, statement, SignedRequest::SIGNATURE_HEADER)
        return false unless verdict.admitted? && by == signer
        @signed_seen[signer] = Time.utc
        true
      end

      # `Admitted` and the signer named in the request when the signature
      # in `header` verifies over `statement` against a key the file holds
      # for it, the signer is linked with home's root both ways
      # (`Link.linked?`), and it is not on home's Stop list. `Stopped` and
      # the signer when all of that holds but the Stop list names it.
      # `Refused` and nil otherwise. With identity off here there is no
      # home root, and nobody is admitted this way.
      private def signed_by(context : HTTP::Server::Context, statement : Bytes, header : String) : {Signed, String?}
        home = @home_root.call || return {signed_refused(header, "identity_off"), nil}
        headers = context.request.headers
        signer = SignedRequest.verified_signer(@database.db, headers[SignedRequest::SIGNER_HEADER]?,
          headers[header]?, statement) || return {signed_refused(header, "signature"), nil}
        return {signed_refused(header, "not_linked"), nil} unless Identity::Link.linked?(@database.db, home.fingerprint, signer)
        if @stopped.call(signer)
          signin_span(header, "signed_stopped", nil)
          return {Signed::Stopped, signer}
        end
        signin_span(header, "signed_admitted", nil)
        {Signed::Admitted, signer}
      end

      # A signed request refused for `reason`, reported as one sign-in span.
      private def signed_refused(header : String, reason : String) : Signed
        signin_span(header, "signed_refused", reason)
        Signed::Refused
      end

      # One signed-arm decision as a `burl.serve.signin` span, as `Gate`
      # reports a code or a session (SIGNINSPANS, plan 411): the verdict,
      # why a refusal was one, and which signature it was, the request's
      # or a push's head. Never the signer's fingerprint, the nonce or
      # the notebook (ADR-0044 §3).
      private def signin_span(header : String, verdict : String, reason : String?) : Nil
        attributes = Burl::OTel::Attributes{
          "burl.signin.verdict"   => verdict,
          "burl.signin.who"       => @gate.who,
          "burl.signin.signature" => header == SignedRequest::HEAD_SIGNATURE_HEADER ? "head" : "request",
        }
        attributes["burl.signin.reason"] = reason if reason
        Trace.tracer.span("burl.serve.signin", attributes) { }
      end

      private def signed_carries_body?(context : HTTP::Server::Context) : Bool
        headers = context.request.headers
        headers.has_key?("Transfer-Encoding") || (headers["Content-Length"]?.try(&.to_i64?) || 0) > 0
      end

      # When the machine with root `fingerprint` was last admitted by its
      # signature in this serve, or nil.
      def signed_seen(fingerprint : String) : Time?
        @signed_seen[fingerprint]?
      end

      # `GET /nonce`: one fresh nonce as text, or 429 while this peer, or
      # everyone together, holds as many as `Nonces` allows.
      private def serve_signed_nonce(context : HTTP::Server::Context) : Nil
        nonce = @nonces.issue(peer_of(context))
        return refuse(context, 429, "too many nonces outstanding; try again in a minute") unless nonce
        context.response.content_type = "text/plain; charset=utf-8"
        context.response.headers["Cache-Control"] = "no-store"
        context.response.print(nonce)
      end

      # The asking machine's address without its port, which changes per
      # connection.
      private def peer_of(context : HTTP::Server::Context) : String
        case address = context.request.remote_address
        when Socket::IPAddress then Nonces.bucket(address.address)
        else                        address.to_s
        end
      end

      # The pair requests waiting on home's screen, oldest first.
      def pair_requests : Array(PairRequests::Request)
        @pair_requests.waiting
      end

      # Refuse: the asker's next poll reads `refused`. Nothing is written.
      def refuse_pair!(id : String) : Nil
        @pair_requests.refuse!(id)
        log("pair #{id[0, 8]} refused")
      end

      # Accept, on home only (Paul on REVIEW 1557). Home's half is signed
      # first, through `signer`'s agent, and only then is anything written:
      # the asker's root, home's root and both halves, in one write
      # transaction, so a refused signature writes nothing. The asker's
      # next poll reads home's root and half, and the link is complete on
      # both sides once it writes them. Raises `ArgumentError` when the
      # request has expired or was answered, and `Identity::SignRefused`
      # as `Link.sign_half!` does.
      #
      # `statement: false` signs the half and no host statement: the Serve
      # panel passes it while its own button is signing one (SIGNBTN), so
      # the person is asked for one statement, not two.
      def accept_pair!(id : String, signer : Identity::Signs, *, statement : Bool = true) : Nil
        accept!(id, signer.root) { |half| signer.sign(half) }
        keep_statement(signer) if statement
      end

      # After an Accept, where the person at home is already asked to sign:
      # home's root's statement for this host key (plan 2622, HK2), the one
      # stored when it verifies, or one signed now and stored. A refused
      # signature leaves the Accept as it is, with the reason logged.
      private def keep_statement(signer : Identity::Signs) : Nil
        return if statement_for(signer.root)
        @host_statement = HostStatement::Held.new(signer.root.fingerprint, HostStatement.load(signer, @host_key.pair))
      rescue ex : Identity::SignRefused | File::Error | IO::Error
        log("pair: no host statement for #{signer.root.fingerprint}: #{ex.message}")
      end

      # Accept with a half signed elsewhere (plan 1629, ROUTER-3): the router
      # service holds no key, so `burl-backend router accept` signs home's
      # half with the caller's own agent and sends it here. The half is
      # checked against home's root as this file reads it before anything is
      # written, so a half from another key, or for another request, writes
      # nothing. Raises `ArgumentError` as `#accept_pair!` does.
      def accept_pair_half!(id : String, half : Bytes) : Nil
        home = @home_root.call || raise ArgumentError.new(PAIR_NO_HOME)
        accept!(id, home) do |statement|
          unless Identity.verify?(home.public_key, statement, half)
            raise ArgumentError.new("that half is not #{home.fingerprint}'s signature for this request in this notebook, so nothing was written")
          end
          half
        end
      end

      # Revoke key (plan 411, SLICE F4b, which replaces plan 1629's Remove link): records
      # that `key`'s key is ended in this notebook, signed by home's root, and
      # deletes nothing. The halves stay, because a revocation counts only while
      # the pair that vouches for its signer is in the file. The service holds no
      # key: `signature` was made with the caller's agent over
      # `Link.revocation_statement`, and is checked here against the root this
      # file reads as home's before anything is written. Refuses a key that is
      # not a complete link with home (a typo reads as one), and a signature that
      # is not home's. The rows written: 1, or 0 when this revocation is already
      # in the file. A copy sent back cannot bring the key back, because the row
      # stays and travels.
      def revoke_key!(key : String, signature : Bytes) : Int32
        home = @home_root.call || raise ArgumentError.new(PAIR_NO_HOME)
        notebook = Identity::Link.notebook_of(@database.db) || raise ArgumentError.new(PAIR_NO_NOTEBOOK)
        unless Identity::Link.half?(@database.db, home.fingerprint, key) && Identity::Link.half?(@database.db, key, home.fingerprint)
          raise ArgumentError.new("#{key} is not a complete link with this notebook, so its key cannot be ended here")
        end
        unless Identity.verify?(home.public_key, Identity::Link.revocation_statement(notebook, home.fingerprint, key), signature)
          raise ArgumentError.new("that is not #{home.fingerprint}'s signature for ending #{key} in this notebook, so nothing was written")
        end
        written = 0
        WriteTransaction.open(@database.db) do |conn|
          Identity.record_root!(conn, home)
          written = Identity::Link.store_revocation!(conn, home.fingerprint, key, signature).to_i
        end
        if written > 0
          save_committed
          log("key revoked: #{key}")
        end
        written
      end

      # The save after a write that is already committed. It raises where a
      # reopen may not find the record: the file was replaced or moved away,
      # judged damaged, or no longer held. Any other SQLite or IO refusal
      # leaves the commit in the file's log, so it does not change the
      # answer: the file's tail is left to the next save.
      private def save_committed : Nil
        @database.save
      rescue ex : ReplacedRefused | PathEmptyRefused | DamagedRefused | NoFileHeldError
        raise ex
      rescue ex : SQLite3::Exception | IO::Error
        log("written, and the file's save is left to the next one: #{ex.message}")
      end

      # The block is given the statement home signs and answers with home's
      # half, which is what gets written. Each way of accepting decides
      # only how that half is made, so none can skip the checks here.
      private def accept!(id : String, home : Identity::Root, & : Bytes -> Bytes) : Nil
        request = @pair_requests.waiting_request(id) || raise ArgumentError.new("that request is gone: it expired, or was answered")
        # A person request never writes a link half (PAIR-PERSON): it is
        # answered by `#allow_person!` and nothing else.
        raise ArgumentError.new("that request asks to add a person, not to pair a machine") if request.kind.person?
        asker = request.root
        raise ArgumentError.new("a machine cannot pair with itself") if asker.fingerprint == home.fingerprint
        # Checked again against the root accepting now: identity may have
        # changed here since the request came in (burl-support2's Low on
        # 46cc5394), and a half for another root would be a row that never
        # verifies.
        notebook = Identity::Link.notebook_of(@database.db) || raise ArgumentError.new(PAIR_NO_NOTEBOOK)
        unless Identity.verify?(asker.public_key, Identity::Link.statement(notebook, asker.fingerprint, home.fingerprint), request.half)
          raise ArgumentError.new("that request asked to pair with another root than this one; ask it to pair again")
        end
        if Identity::Link.revoked?(@database.db, asker.fingerprint)
          name = Identity.root_name(@database.db, asker.fingerprint) || asker.name
          raise ArgumentError.new("#{name}'s key was ended here, so it cannot pair again. Set up a new key on it.")
        end
        half = yield Identity::Link.statement(notebook, home.fingerprint, asker.fingerprint)
        WriteTransaction.open(@database.db) do |conn|
          Identity.record_root!(conn, asker)
          Identity.record_root!(conn, home)
          {
            {asker.fingerprint, home.fingerprint, request.half},
            {home.fingerprint, asker.fingerprint, half},
          }.each do |(signer_fp, signed_fp, signature)|
            Identity::Link.store_half!(conn, signer_fp, signed_fp, signature)
          end
        end
        save_committed
        @pair_requests.accepted!(id, home, half)
        log("pair #{id[0, 8]} accepted: #{asker.fingerprint}")
      end

      # Today's code, and nothing else: a cookie, a bearer or a signature
      # never stands in for one on the pair routes, so a pair is always a
      # fresh code typed at the asker (design section 1). Nil when admitted;
      # otherwise the refusal has been written.
      private def pair_refused?(context : HTTP::Server::Context) : Bool
        unless @pairing
          @gate.decided("pairing_no_window")
          refuse(context, 409, PAIR_HEADLESS)
          return true
        end
        # An ask to pair lights the line at home, with or without a code.
        code_asked!(context)
        let_in = @gate.access_number
        case serve_code_verdict(context.request.headers[CODE_HEADER]?)
        in Gate::Verdict::Throttled
          refuse(context, 429, "too many attempts for this code; wait for it to change")
          true
        in Gate::Verdict::Denied
          refuse(context, 401, "pairing needs today's code in #{CODE_HEADER}")
          true
        in Gate::Verdict::NotShowing
          refuse_not_showing(context)
          true
        in Gate::Verdict::Admitted
          by_code!(context, let_in)
          false
        end
      end

      # The statement this host holds for `root` (HK2): read at start when one
      # is stored, or signed at the first Accept; nil before then, or for
      # another root.
      property host_statement : HostStatement::Held? = nil

      # Where a host whose statement is signed in another process reads it: asked
      # for the root it serves, each time, whenever `host_statement` holds none
      # for that root. `burl-backend serve` reads the stored file (HK7), since
      # the Serve panel or `router sign-key` may sign while it runs.
      property statement_reader : Proc(Identity::Root, HostStatement::Sent?)? = nil

      private def statement_for(root : Identity::Root) : HostStatement::Sent?
        held = @host_statement
        return held.sent if held && held.root == root.fingerprint
        @statement_reader.try(&.call(root))
      end

      private def write_root(json : JSON::Builder, root : Identity::Root, notebook : String? = nil,
                             *, ask : String? = nil, nonce : String? = nil,
                             statement : HostStatement::Sent? = nil) : Nil
        json.object do
          json.field "fingerprint", root.fingerprint
          json.field "public_key", Base64.strict_encode(root.public_key)
          json.field "name", root.name
          # Which notebook this is (ADR-0059): the asker signs its half for it, so a half is
          # worth nothing in any other notebook. Absent from an older build, whose askers sign v1.
          json.field "notebook", notebook if notebook
          # For a person's request only: the number its proof names, good once (`#person_nonce`).
          json.field "nonce", nonce if nonce
          # This build shows this machine's words beside its code, so the asker can ask a person
          # for one of them (`check`), and the token its request then rides on (`PairAsks`).
          # Absent from an older build, which shows its words nowhere before a request exists.
          if ask
            json.field "check", true
            json.field "ask", ask
          end
          # Home's root saying it serves with this host key (plan 2622, HK2).
          # Absent from an older build, or before the root has signed it.
          json.field "host_statement" { HostStatement.write(json, statement) } if statement
        end
      end

      # `GET /pair`: home's root, so the asker can sign its half for it.
      private def serve_pair_root(context : HTTP::Server::Context) : Nil
        return if person_query?(context) ? person_refused?(context) : pair_refused?(context)
        home = @home_root.call || return refuse(context, 409, PAIR_IDENTITY_OFF)
        # A machine's asker gets a token to send its request with, once a
        # person has typed one of this machine's words there. A person's
        # asker (`kind=person`) sends with the code, as before.
        ask = unless context.request.query_params["kind"]? == "person"
          context.request.headers[CODE_HEADER]?.try { |code| pair_asks.mint(code, showing: @gate.showing_now) }
        end
        context.response.content_type = "application/json"
        context.response.headers["Cache-Control"] = "no-store"
        notebook = Identity::Link.notebook_of(@database.db)
        # A person's asker gets the number its proof names, and no token.
        nonce = person_nonce if notebook && context.request.query_params["kind"]? == "person"
        JSON.build(context.response) do |json|
          write_root(json, home, notebook, ask: ask, nonce: nonce, statement: (statement_for(home) unless person_query?(context)))
        end
      end

      REFUSED_CODE_USED = "code-used"

      # What admitted a `POST /pair`: the code its token was made for, or
      # the code it carries. Nil once the refusal is written. A token is
      # good only in the showing of the code it was made in: after Hide,
      # once the code's time runs out, or in a later showing, it is answered
      # as a code sent while none shows. A gate that is not on demand has one
      # showing, so its tokens last as long as `PairAsks` keeps them.
      private def pair_post_code(context : HTTP::Server::Context) : String?
        let_in = @gate.access_number
        if held = pair_asks.ask_of(context.request.headers[PAIR_ASK_HEADER]?)
          code, showing = held
          # A token does not pass `#serve_code_verdict`, so a host that
          # serves nothing but Show a code says so here as well.
          if @pairing_only
            @gate.decided("serve_code_off")
            refuse(context, 409, PAIRING_ONLY)
            return nil
          end
          unless @pairing
            @gate.decided("pairing_no_window")
            refuse(context, 409, PAIR_HEADLESS)
            return nil
          end
          unless (now = @gate.showing_now) && showing == now
            @gate.decided("token_showing_ended")
            refuse_not_showing(context)
            return nil
          end
          by_code!(context, let_in)
          @gate.decided("token_admitted")
          return code
        end
        return nil if pair_refused?(context)
        context.request.headers[CODE_HEADER]?
      end

      private def refuse_code_used(context : HTTP::Server::Context) : Nil
        @gate.decided("code_taken")
        context.response.headers[REFUSAL_HEADER] = REFUSED_CODE_USED
        refuse(context, 401, PAIR_CODE_USED)
      end

      private def refuse_token_for_person(context : HTTP::Server::Context) : Nil
        @gate.decided("token_not_for_person")
        refuse(context, 401, "pairing needs today's code in #{CODE_HEADER}")
      end

      PAIR_IDENTITY_OFF = "identity is off on this machine, so nothing can pair with it"
      PAIR_NO_NOTEBOOK  = "this notebook has no id yet, so nothing can pair with it: open it once with this version of burl"
      PAIR_NO_HOME      = "the service reads no identity for this notebook's file, so it has no root to accept as: set one up for it as the user the service runs as"
      PAIR_OLD_HALF     = "this device signed for an older burl: update burl on it and pair again, because a pairing now belongs to one notebook"
      PAIR_HEADLESS     = "this serve has no window to accept a pair on: pair with burl open on that machine"

      # Said to a signed request refused, rather than asking for a code it
      # never meant to send (burl-support2's Medium 2 on 46cc5394).
      SIGNED_REFUSED      = "this machine's signature was refused here: it is not linked with this host, or the request was not signed for this host"
      SIGNED_STOPPED      = "this machine was stopped on this host, so nothing was sent or read; press Start beside it in this host's Serve panel to admit it again"
      SIGNED_BODY_REFUSED = "the file that arrived is not the file this machine signed, so nothing was merged"

      # `POST /pair`: `{"root": {fingerprint, public_key, name}, "half"}`,
      # the key and the half in base64. The key must have its fingerprint,
      # and the half must verify as the asker's signature over the link
      # statement for home's root; then the request waits for Accept. 202
      # with its id and poll secret.
      private def serve_pair_request(context : HTTP::Server::Context) : Nil
        body = context.request.body.try { |io| io.gets(MAX_PAIR_BYTES + 1) } || ""
        return refuse(context, 413, "a pair request over #{MAX_PAIR_BYTES} bytes is refused") if body.bytesize > MAX_PAIR_BYTES
        if person_body?(body)
          # A person's request is admitted by the code Show a code shows, through its gate, never by a machine's token.
          return refuse_token_for_person(context) if context.request.headers.has_key?(PAIR_ASK_HEADER)
          return serve_person_request(context, body)
        end
        code = pair_post_code(context) || return
        home = @home_root.call || return refuse(context, 409, PAIR_IDENTITY_OFF)
        root, half = begin
          parsed = JSON.parse(body)
          fingerprint = parsed["root"]["fingerprint"].as_s
          key = Base64.decode(parsed["root"]["public_key"].as_s)
          name = parsed["root"]["name"].as_s
          {Identity::Root.new(fingerprint, key, name, ""), Base64.decode(parsed["half"].as_s)}
        rescue JSON::ParseException | KeyError | TypeCastError | Base64::Error
          return refuse(context, 400, "a pair request is JSON: a root's fingerprint, public_key and name, and its half")
        end
        unless root.public_key.size == 32 && Identity.fingerprint(root.public_key) == root.fingerprint
          return refuse(context, 400, "that public key does not have that fingerprint")
        end
        return refuse(context, 400, "a machine cannot pair with itself") if root.fingerprint == home.fingerprint
        # One machine for each code: a second one with the same code types the one showing now.
        return refuse_code_used(context) if pair_asks.used?(code, root.fingerprint)
        notebook = Identity::Link.notebook_of(@database.db) || return refuse(context, 409, PAIR_NO_NOTEBOOK)
        unless Identity.verify?(root.public_key, Identity::Link.statement(notebook, root.fingerprint, home.fingerprint), half)
          # A half signed before a link named a notebook (v1): say so, in words, instead of "not this key's signature".
          return refuse(context, 400, PAIR_OLD_HALF) if Identity.verify?(root.public_key, Identity::Link.legacy_statement(root.fingerprint, home.fingerprint), half)
          return refuse(context, 400, "that half is not this key's signature for #{home.fingerprint} in this notebook")
        end
        address = context.request.remote_address.try(&.to_s) || ""
        held = @pair_requests.add(root, half, address, asking: -> { code_still_open!(context) }) || # rule:endpair
               return refuse(context, 429, "too many pair requests are waiting; try again in a few minutes")
        id, secret = held
        pair_asks.used!(code, root.fingerprint)
        code_did!(context, PAIR_ROUTE)
        log("202 #{PAIR_ROUTE} from #{address}: #{root.fingerprint}")
        context.response.status_code = 202
        context.response.content_type = "application/json"
        JSON.build(context.response) do |json|
          json.object do
            json.field "id", id
            json.field "poll", secret
          end
        end
      end

      # `GET /pair/<id>`, with the poll secret: `waiting`, `refused`, or
      # `accepted` with home's root and half. 404 for an unknown or expired
      # id or a wrong secret, which are not told apart.
      private def serve_pair_poll(context : HTTP::Server::Context, id : String) : Nil
        request = @pair_requests.poll(id, context.request.headers[PAIR_POLL_HEADER]?)
        return refuse(context, 404, "no such pair request; it may have expired") unless request
        context.response.content_type = "application/json"
        context.response.headers["Cache-Control"] = "no-store"
        JSON.build(context.response) do |json|
          json.object do
            json.field "status", request.status.to_s.downcase
            if request.status.accepted? && (home = request.home_root) && (half = request.home_half)
              json.field "home" { write_root(json, home, statement: statement_for(home)) }
              json.field "half", Base64.strict_encode(half)
            end
          end
        end
      end
    end
  end
end

require "./host_person_pair"
