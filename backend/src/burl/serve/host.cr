require "http/server"
require "http/params"
require "http/formdata"
require "json"
require "digest/sha256"
require "random/secure"
require "../database"
require "../import"
require "./blobs"
require "./gate"
require "./host_key"
require "./import_token"
require "./web"
require "../discovery"

module Burl
  module Serve
    # burl's first listening socket (ADR-0034, ticket #323).
    #
    # ## Four routes, all GET, all authenticated, and nothing that writes
    #
    #     GET /host          this machine's host key, so a client can pin it
    #     GET /roots         the served database's `merkle_roots` set, as JSON
    #     GET /burl          a published snapshot, with its length and SHA-256
    #     GET /file/<sha256> one attachment's bytes, named by their own hash
    #
    # ## Two more, added 2026-09-07 for #437, both `GET`
    #
    #     GET  /               the code-entry page, or a download link
    #                          and an upload form once admitted
    #     POST /session        trades a code for a cookie -- see `ROUTES`
    #
    # A code in `X-Burl-Code` authenticates a client that can set its own
    # headers; a browser navigating to an address cannot, so `/` is the
    # entry point that authenticates one the way it actually arrives --
    # by a code typed into a form. `POST /session` is the one route that
    # is not `GET`, and it is checked for by name before the method gate
    # below refuses everything else that isn't -- see `ROUTES`'s own
    # comment for why minting a cookie in memory does not cost this file
    # its "nothing that writes" claim.
    #
    # **`/` first answered with a browsable index of every note,
    # `Burl::HtmlExport` unchanged, and does not any more.** That was
    # this session's own reading of #437's ask, corrected the same day
    # by Paul once he opened it: he wanted a way to *move* the notebook,
    # not read it in a second place. ADR-0034 §12 states the correction;
    # `Web.home_page` is what `/` renders now.
    #
    # ## One more, added for #448: the first route that writes
    #
    #     POST /receive        drain a `.burl` back into this database
    #
    # ADR-0034 §5/§11 said phase 2 needed no upload route because the
    # machine that wants to drain could always fetch and run the engine
    # itself. Paul asked for the other direction anyway (#448) -- a
    # device sends its `.burl` back over the session it already holds,
    # rather than the owner's machine having to go find it -- and the
    # ADR is amended rather than quietly contradicted: see its own
    # 2026-09-07 §3/§5/§11 amendment for the argument and #149 for what
    # does **not** move. A drain still only *queues* a conflict; nothing
    # here resolves one, and nothing here lets the sender see anyone
    # else's unresolved queue. `/`'s upload form posts here -- see
    # `#serve_receive`'s own comment for the two shapes it accepts and
    # why the response follows which one arrived.
    #
    # It is gated behind its own explicit opt-in (`@receive_enabled`,
    # default `false`), separate from bind-reachability (§6) and from
    # the code/cookie gate every other route already answers to --
    # serving read-only with receiving refused stays possible, which is
    # the point of a second flag rather than one route implied by the
    # first. `#serve_receive` is where the size cap, the spool file and
    # the drain itself live; see its own comment.
    #
    # `/host` is the other direction of the code (`HostKey`'s comment
    # argues it at length): the code says a client may be here, and this
    # says which machine it reached. It is **behind the same gate as the
    # other two**, which is not a formality -- the answer is a secret, and
    # an ungated one would let every stranger on the network hold the key
    # they would need to impersonate this host, making the fingerprint
    # prove nothing.
    #
    # `/roots` is not a convenience. ADR-0034 §2 makes relatedness a
    # question about root sets — two `.burl` files are reintegrable iff
    # theirs intersect on a non-trivial tree, and the newest shared tree
    # is the merge base — and that question has to be askable *before*
    # tens of megabytes move. It is also exactly what phase 2 needs to
    # choose a base, which is why it is decided here rather than bolted
    # on later.
    #
    # `/file` is re-hydration's half of ADR-0037 (ticket #337, ADR-0038),
    # and it is a **read** in the strongest sense the route table has:
    # the client already holds the handle, names the bytes by their own
    # SHA-256, and checks the answer against that hash before keeping it
    # -- so the host is trusted for availability and for nothing else. It
    # discloses strictly less than `/burl` behind the same gate, which
    # already hands over every attachment in the database. There is still
    # no route that writes: the bytes move in the same direction the
    # other three do.
    #
    # **`ROUTES` is the whole surface, and a spec asserts it.** #149 made
    # reintegration read-only over MCP because both answers to a conflict
    # discard something somebody wrote, and `mcp_spec.cr` asserts no tool
    # name matches `resolve|import|drain` so that adding one has to be a
    # decision rather than a drift. The same assertion is made over this
    # table for the same reason. A new transport is not a reason to relax
    # the rule; it is a second place the rule now has to hold. Phase 2 is
    # this endpoint pointed the other way — the machine that wants to
    # drain fetches and runs the local engine — so burl never needs an
    # upload route, and this comment is the argument against adding one.
    #
    # ## What is served is never the live file
    #
    # `Database#publish_snapshot_to`, per request. ADR-0017 measured a
    # real `cp` of a live `.burl` under a save loop and found roughly one
    # copy in three torn; a LAN client is the same kind of observer and a
    # worse-behaved one. A snapshot is a fresh inode nobody will write to
    # again, and — because `VACUUM INTO` reads through a read transaction
    # on the live connection — it carries committed WAL content with no
    # checkpoint, so it is complete by construction rather than by a check
    # that could report busy.
    #
    # The snapshot is **unlinked as soon as it is open**, so a crash mid
    # transfer leaves nothing behind and no cleanup pass is owed.
    class Host
      # Every path this server dispatches, `GET` or not. A miss is a 404
      # naming this array, so it has to be the true superset of
      # `#handle`'s dispatch or the 404 sentence lies to whoever reads
      # it -- which was true of an earlier version of this table before
      # #448's own scoping found it (see `NON_GET_ROUTES` below for how
      # that is now provable rather than eyeballed).
      #
      # **`/` joined this table 2026-09-07 (#437, ADR-0034's amendment),
      # and it is not a JSON/binary route like the other four** -- it is
      # the code-entry page for a client that cannot be asked to send
      # `X-Burl-Code`, which is what a browser navigating to an address
      # is. Once admitted (a code or a cookie) it answers a download
      # link for `/burl` and an upload form posting to `/receive` --
      # `Web.home_page`, ADR-0034 §12's 2026-09-07 correction of what
      # this page is for. It is still `GET`, still gated the same way,
      # and still writes nothing itself -- the form's own `POST` is a
      # separate, named route below.
      #
      # `POST /session` and `POST /receive` are the two that are not
      # `GET`, and `NON_GET_ROUTES` names them rather than a comment
      # describing them. `#handle` checks a request's method against
      # that array before falling through to the `GET`-only gate below,
      # so a third non-`GET` route has to be added to both places or a
      # spec that enumerates `NON_GET_ROUTES` and dispatches to each one
      # fails.
      #
      # `:hash` is a shape rather than a literal, because the resource
      # it names *is* its hash and there is one per attachment. Written
      # the way the sentence a 404 prints wants to read, and the spec
      # that asserts this table asserts the shape -- what that assertion
      # is for is that a verb which resolved or drained without being
      # named here would have to be typed into this array by somebody
      # (#149, ADR-0034 SS5), and a placeholder hides nothing from that.
      # `/receive` drains, and it is named here in full rather than as a
      # shape, which is the decision #448 is.
      ROUTES = ["/", "/host", "/roots", "/burl", "/file/:hash",
                Web::SESSION_ROUTE, RECEIVE_ROUTE, Web::IMPORT_LINK_ROUTE, FORK_ROUTE, TITLES_ROUTE,
                SIGNED_NONCE_ROUTE, PAIR_ROUTE, "/pair/:id"]

      # The 409's body when the notebook being served was replaced on disk
      # and a request was refused for it (`ReplacedRefused`), in the
      # footer's words: the person pulling is not at the serving machine,
      # so it says where to reopen.
      REPLACED_ON_DISK = "the notebook was replaced on disk - reopen it on the serving machine"

      # The 409's body when a push was drained and committed and only then
      # met the replacement, at the save. What arrived is in the notebook
      # the host opened; pushing again would be refused, or would arrive
      # twice once the original is reopened.
      RECEIVED_THEN_REPLACED = "the push landed in the original notebook, but the file at its path " \
                               "has since been replaced - reopen it on the serving machine, and do " \
                               "not push again until it is reopened"

      # The 409's body when nothing was at the served notebook's path: it
      # was moved or deleted while open (`PathEmptyRefused`, burl-ff's pass
      # on lane-awaysave, W3). Unlike a replacement it is over once the
      # file is back, so it says to try again rather than to reopen.
      NOT_AT_PATH = "the notebook is not at its path just now - try again later"

      # The 409's body when a push was drained and committed and the
      # notebook then moved away before the save. What arrived is in it
      # once it is back at its path; pushing again would bring it twice.
      RECEIVED_THEN_AWAY = "the push landed, but the notebook has since been moved from its path " \
                           "on the serving machine - put it back, and do not push again"

      # The subset of `ROUTES` that is not `GET`, checked by `#handle`
      # before the `GET`-only gate runs. Two, today: `POST /session`
      # (#437) mints a cookie and writes nothing to `@database`; `POST
      # /receive` (#448) is the first route that does write, gated
      # behind its own opt-in on top of the code/cookie gate every route
      # already answers to. Enumerated as a value rather than asserted
      # as a comment's arithmetic ("exactly one non-GET route") -- the
      # sentence #448's own scoping found could be true of the comment
      # and false of the dispatch at the same time, which a `.size` a
      # spec reads cannot be.
      NON_GET_ROUTES = [Web::SESSION_ROUTE, RECEIVE_ROUTE, FORK_ROUTE, PAIR_ROUTE]

      # What a by-hash request's path starts with. Split out because
      # `/file/<hash>` is matched by prefix where the whole-path routes
      # are matched whole.
      FILE_PREFIX = "/file/"

      # Where a device sends a `.burl` back (#448). A whole path rather
      # than a shape, unlike `FILE_PREFIX`: there is one of these per
      # server, not one per resource.
      RECEIVE_ROUTE = "/receive"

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

      # The upload size this route will accept before refusing with 413,
      # checked twice: against `Content-Length` before a byte is read,
      # and again against a running count while the body streams to the
      # spool file, so a chunked or lying request cannot buy its way
      # past the header check. 1 GiB -- generous next to a real
      # `burl.burl` (tens of MB even with attachments, per #447's own
      # measurements) and small next to what an unbounded write endpoint
      # on a LAN could otherwise be asked to hold: a write route with no
      # cap is a trivial way to fill somebody's disk.
      MAX_RECEIVE_BYTES = 1_073_741_824_i64

      # The cookie a browser holds after trading a code for one at
      # `POST /session` -- accepted anywhere `CODE_HEADER`
      # is accepted, by `#admit` below, so every route above answers a
      # cookie exactly as it already answers a header.
      SESSION_COOKIE = "burl_session"

      # The 410's body for an import link past its lifetime (#520). Worded
      # from the constant, so that the sentence and the rule cannot drift.
      # "From the moment you click it", not "once opened": the token is
      # minted at the click on `/import-link`, BEFORE the browser's own
      # "open burl?" prompt, so time spent on that prompt counts.
      # The only routes an import link's bearer token is admitted to: see
      # `#admit`.
      BEARER_ROUTES = {"/host", "/burl"}

      IMPORT_LINK_EXPIRED = "this import link has expired: a link lasts " \
                            "#{ImportToken.lifetime_words} from the moment you click it; " \
                            "ask the serve page for a new one"

      # Loopback, so that the typed `serve` verb still does not reach the
      # network. Exposing a `.burl` to the LAN is a second decision
      # somebody has to make out loud (ADR-0034 §6).
      DEFAULT_BIND = "127.0.0.1"

      # A default port so the address a person reads off one screen and
      # types into another is a host name and nothing else. 7373 is
      # chosen for being memorable and outside the privileged range, not
      # on the strength of an IANA lookup nobody here did -- `--port`
      # exists for the day it collides with something. It is what
      # `_burl._tcp` will advertise when discovery arrives (ADR-0034 §8).
      DEFAULT_PORT = 7373

      # The header a client puts the code in. A header rather than a query
      # parameter because a query string lands in proxy logs, shell
      # history and a browser's address bar, and the code is the only
      # thing between the LAN and the whole database.
      CODE_HEADER = "X-Burl-Code"

      # What `GET /burl` says about the bytes, so a client can check them
      # rather than trusting that the transfer "did not report an error".
      # A truncated `.burl` is a plausible-looking SQLite file with its
      # ZIP tail cut off.
      DIGEST_HEADER = "X-Burl-Sha256"

      # The snapshot's live root, which is the cheapest possible answer to
      # "is this the tree I already have". Behind the same authentication
      # as everything else; ADR-0034 §8 is why it is deliberately not in a
      # multicast announcement.
      ROOT_HEADER = "X-Burl-Root"

      # A client's challenge, and the host's answer to it. The nonce is
      # optional -- a client that does not send one gets no proof and is
      # trusting the address it typed, which is where phase 1 left
      # everybody.
      NONCE_HEADER = "X-Burl-Nonce"
      PROOF_HEADER = "X-Burl-Host-Proof"

      # The only range unit this server understands, and what
      # `Accept-Ranges` says.
      RANGE_UNIT = "bytes"

      # One byte range, already checked against the snapshot in hand:
      # `first` and `last` are inclusive and both are inside the file.
      record Span, first : Int64, last : Int64 do
        def length : Int64
          last - first + 1
        end
      end

      getter gate : Gate

      # The import link's single-use tokens (#520). One per server, keyed
      # off the gate's secret, so it dies with this process -- which is
      # the purge-when-the-serve-stops Paul specified.
      getter import_tokens : ImportToken
      getter host_key : HostKey
      getter address : Socket::IPAddress?
      getter? receive_enabled : Bool

      # `spool` is where a snapshot is written before it is streamed. It
      # defaults to the system temporary directory rather than beside the
      # `.burl`, because the directory holding somebody's database is not
      # a directory to drop a second copy of it into unasked.
      #
      # `host_key` defaults to a **freshly minted, unsaved** one rather
      # than to `HostKey.load`. A default that touched the caller's config
      # directory would make constructing a server a side effect on the
      # machine, which is the shape a spec suite discovers by rewriting
      # somebody's real `~/.config/burl`. The `serve` verb passes the
      # persistent one, which is where persistence belongs: in the thing
      # somebody typed.
      #
      # `receive_enabled` defaults to **`false`**, on ADR-0034 §6's rule
      # applied a second time: reaching further is always a second,
      # explicit decision, and "serves read-only" must stay a real,
      # reachable configuration rather than something every host quietly
      # stops being once #448 exists. The `serve` verb's own `--receive`
      # flag is the only thing that flips it (#448); nothing in `ui/`
      # touches this constructor at all yet, which is deliberate scoping
      # rather than an oversight -- the panel that would flip it there is
      # its own, later ticket.
      #
      # `max_receive_bytes` defaults to `MAX_RECEIVE_BYTES` and is a
      # constructor argument rather than a bare constant reference inside
      # `#serve_receive` for the same reason `@spool` is: a spec proving
      # the cap actually refuses has no reason to hold a gigabyte of
      # bytes in memory to do it.
      #
      # `source_address` is what a serve on all interfaces advertises, read
      # again every `address_poll` (`#follow_address!`). A spec passes its
      # own, so it can move the address without a network.
      #
      # `responder_for` builds each responder, and defaults to a real one.
      # A spec passes one that opens no socket, so it announces nothing on
      # the network of the machine running it and can see how each
      # responder was closed.
      def initialize(@database : Database,
                     @gate : Gate = Gate.new,
                     @spool : String = Dir.tempdir,
                     @log : IO? = STDERR,
                     @host_key : HostKey = HostKey.generate,
                     @receive_enabled : Bool = false,
                     @forks_enabled : Bool = false,
                     @max_receive_bytes : Int64 = MAX_RECEIVE_BYTES,
                     @source_address : Proc(String?) = -> { Discovery.source_address },
                     @address_poll : Time::Span = ADDRESS_POLL,
                     @responder_for : Proc(Discovery::Advert, Discovery::Responder)? = nil,
                     @home_root : Proc(Identity::Root?) = -> { nil.as(Identity::Root?) },
                     @stopped : Proc(String, Bool) = ->(_fingerprint : String) { false },
                     @pairing : Bool = true,
                     # A spec passes its own, with a clock it can move.
                     @nonces : Nonces = Nonces.new)
        @address = nil
        # One per server, because its tier-1 index is what stops a
        # re-hydration of N handles costing N full passes over the
        # archive; see `Blobs`.
        @blobs = Blobs.new(@database)
        @import_tokens = ImportToken.new(@gate.secret)
        @pair_requests = PairRequests.new(@gate.secret)
        # Root fingerprint => when that machine was last admitted by its
        # signature, for home's "Admitted without a code" rows. In memory:
        # "never" after a restart means never since this serve began.
        @signed_seen = {} of String => Time
        @server = HTTP::Server.new { |context| handle(context) }
      end

      # Bind, and say what was bound. Port `0` asks the kernel for an
      # ephemeral one, which is what the specs use: a test that needs a
      # fixed port is a test that fails when somebody else is running one.
      def bind(address : String = DEFAULT_BIND, port : Int32 = 0) : Socket::IPAddress
        bound = @server.bind_tcp(address, port)
        @address = bound
        @advert = advert_for(bound)
        bound
      end

      # The `_burl._tcp` advert this host publishes while it listens, or
      # nil: a loopback bind advertises nothing, since nobody on the LAN
      # could reach it, and neither does a stack with no multicast route.
      getter advert : Discovery::Advert?
      @responder : Discovery::Responder? = nil
      @closed = false

      # Starts the responder, then serves. The responder is opened here
      # and nowhere else, so advertising starts with serving and not with
      # binding (ADR-0034 §6). A responder that cannot open is logged and
      # serving goes on: the address can still be typed.
      #
      # A serve on all interfaces also follows its address while it
      # serves (`address_follow.cr`).
      def listen : Nil
        advertise
        follow_addresses
        @server.listen
      end

      # Sends the goodbye before the HTTP socket closes, so a browser drops
      # this host a second later rather than when its records expire.
      def close : Nil
        @closed = true
        if responder = @responder
          @responder = nil
          responder.close
        end
        @server.close
      end

      private def advertise : Nil
        return if @closed
        return unless advert = @advert
        make = @responder_for
        responder = make ? make.call(advert) : Discovery::Responder.new(advert, log: @log)
        begin
          responder.open
          responder.start
          # `#close` can run while this responder opens, because the log
          # line before it in `#follow_address!` can yield, and then it
          # found no responder to close. Kept, this one would answer for a
          # host whose server is gone (burl-support R1).
          if @closed
            responder.close
            return
          end
          @responder = responder
          log("advertising #{advert.service_instance} at #{advert.base_url}")
        rescue ex : Socket::Error | Discovery::Refused
          # Refused: a name the encoder will not put on the wire, such as
          # an empty hostname giving an empty label.
          responder.close
          log("not advertising: #{ex.message}")
        end
      end

      def base_url : String
        addr = @address
        raise "not bound yet" unless addr
        "http://#{addr.address}:#{addr.port}"
      end

      private def handle(context : HTTP::Server::Context) : Nil
        # Read back by the rescue below (`#replaced?`).
        refused_before = @database.commits_refused
        away_before = @database.commits_refused_away
        request = context.request
        path = request.path

        # `NON_GET_ROUTES`, dispatched before the method gate below
        # refuses everything else that is not `GET` -- see that array's
        # own comment on why this is the provable half of "all GET but
        # these" rather than a comment eyeballing the router. A `POST`
        # elsewhere falls through to the same method gate a `PUT` or a
        # `DELETE` would, so the 404-vs-405 distinction is decided once,
        # not once per verb.
        if request.method == "POST"
          case path
          when Web::SESSION_ROUTE then return serve_session_exchange(context)
          when RECEIVE_ROUTE      then return serve_receive(context)
          when FORK_ROUTE         then return serve_fork(context)
          when PAIR_ROUTE         then return serve_pair_request(context)
          end
        end

        unless request.method == "GET"
          # A method mismatch on a path this server names is 405; a path
          # it does not is 404, and `ROUTES.join(", ")` in the second
          # message is only an honest sentence because a request that
          # *is* somewhere on that list never reaches it -- the
          # distinction #448's own scoping found `ROUTES` had stopped
          # making. `#known_route?` is the same test the 404 sentence's
          # truth depends on, named once rather than inlined twice.
          return refuse(context, 405, "only GET is served") if known_route?(path)
          return refuse(context, 404, "no such route; this server answers #{ROUTES.join(", ")}")
        end

        # `/` is answered before authentication is checked at all --
        # unlike every other route, it has something to say to a client
        # holding neither a code nor a cookie: the code-entry form. Past
        # that one exception the gate is unchanged.
        return serve_root(context) if path == "/"
        return serve_signed_nonce(context) if path == SIGNED_NONCE_ROUTE
        return serve_pair_poll(context, path[PAIR_PREFIX.size..]) if path.starts_with?(PAIR_PREFIX)
        return serve_pair_root(context) if path == PAIR_ROUTE

        case admit(context)
        in Gate::Verdict::Throttled
          # 429 rather than 401 so an honest client that mistyped three
          # times is told to wait rather than told its code is wrong. The
          # distinction costs nothing and is the difference between a
          # person retrying usefully and a person retyping the same code.
          return refuse(context, 429, "too many attempts for this code; wait for it to change")
        in Gate::Verdict::Denied
          # An import link past `ImportToken::UNSPENT_LIFETIME` (#520, Paul
          # 2026-09-25) is told so: a 410 with the reason, which the
          # receiving burl reads by its status. Only on the two routes a
          # bearer can be admitted to at all -- anywhere else an expired
          # bearer is refused exactly as an unexpired one is -- and only
          # once `#admit` has already refused it. The route test is not
          # redundant with this arm: `#admit` denies a bearer on every
          # other route too. On `/burl`, `#expired?` runs after `#spend?`
          # has REFUSED the token, so nothing was consumed and asking is
          # harmless: it only reads the signed claims.
          if BEARER_ROUTES.includes?(path) && (bearer = bearer_token(context)) &&
             @import_tokens.expired?(bearer)
            return refuse(context, 410, IMPORT_LINK_EXPIRED)
          end
          return refuse(context, 401, "a current code is required in #{CODE_HEADER}, or sign in at /")
        in Gate::Verdict::Admitted
          # fall through
        end

        # Written before the route runs, because `/burl` streams and a
        # header set after the first byte of a body is a header nobody
        # sees. Only when the client asked: a proof nobody challenged for
        # is a value on the wire with no reader.
        if nonce = request.headers[NONCE_HEADER]?
          context.response.headers[PROOF_HEADER] = @host_key.proof(nonce)
        end

        case
        when path == "/host"                then serve_host_key(context)
        when path == "/roots"               then serve_roots(context)
        when path == TITLES_ROUTE           then serve_titles(context)
        when path == "/burl"                then serve_snapshot(context)
        when path == Web::IMPORT_LINK_ROUTE then serve_import_link(context)
        when path.starts_with?(FILE_PREFIX) then serve_blob(context, path[FILE_PREFIX.size..])
        else                                     refuse(context, 404, "no such route; this server answers #{ROUTES.join(", ")}")
        end
      rescue ex
        # A handler that raises past this leaks a Crystal backtrace onto
        # the wire. Say nothing useful to the caller and everything to the
        # host's own stderr.
        log("error #{ex.class}: #{ex.message}")
        if replaced?(ex, refused_before)
          # This request would have been answered from the replacement or
          # written into it. The reason is the one thing the person at the
          # other end can act on.
          refuse(context, 409, REPLACED_ON_DISK) rescue nil
        elsif away?(ex, away_before)
          refuse(context, 409, NOT_AT_PATH) rescue nil
        else
          refuse(context, 500, "the host could not answer that") rescue nil
        end
      end

      # Whether `ex` is the served notebook's replacement on disk: a
      # `ReplacedRefused`, or a SQLite failure while the replacement's
      # commit hook refused a COMMIT since `refused_before` was read. A raw
      # write the hook refuses (the drain's adoption in `Import`) arrives
      # as SQLite's bare "constraint failed", not as a `ReplacedRefused`.
      # Any other failure keeps its own answer, replaced or not.
      private def replaced?(ex : Exception, refused_before : Int64?) : Bool
        return true if ex.is_a?(ReplacedRefused)
        return false unless ex.is_a?(SQLite3::Exception) && refused_before
        @database.commits_refused != refused_before
      end

      # Whether `ex` is the served notebook being away from its path: a
      # `PathEmptyRefused`, or a SQLite failure while the commit hook
      # refused a COMMIT for it since `away_before` was read, which a raw
      # write sees as a bare "constraint failed", as `#replaced?` argues.
      private def away?(ex : Exception, away_before : Int64?) : Bool
        return true if ex.is_a?(PathEmptyRefused)
        return false unless ex.is_a?(SQLite3::Exception) && away_before
        @database.commits_refused_away != away_before
      end

      # Whether `context` carries a cookie `@gate` minted -- the one
      # question both `#admit` and `#serve_root` need answered, kept in
      # one place so they cannot drift into checking it two different
      # ways.
      private def session_valid?(context : HTTP::Server::Context) : Bool
        @gate.valid_session?(context.request.cookies[SESSION_COOKIE]?.try(&.value))
      end

      # `@gate.admit` widened to accept the session cookie in place of a
      # header code (#437): checked first, and a hit costs no attempt --
      # the client already spent one code on this cookie, at
      # `POST /session`, and re-billing it on every page would make
      # browsing three pages cost three of the six-digit budget nothing
      # else here ever charges a returning client for.
      #
      # An import link's bearer token (#520) is checked before either, and
      # is the narrowest credential this server takes: it admits
      # `GET /host` while it is outstanding, WITHOUT spending it, and
      # exactly one `GET /burl`, which spends it -- and nothing else.
      # Presenting it is final: a bearer is never *also* tried as a code
      # or a cookie, so a spent or foreign token is a 401 rather than a
      # fall-through. `/host` is Paul's fork B (2026-09-23): a link pull
      # checks and pins the host's identity exactly as a typed pull does,
      # for one read the gate already sells to anybody with a code.
      # Spent at admission, before a byte streams, which is his ruling
      # that the FETCH spends it: a pull that breaks halfway cannot
      # resume on the same link, and getting another one is a click on
      # the serve page.
      private def admit(context : HTTP::Server::Context) : Gate::Verdict
        if bearer = bearer_token(context)
          # The two arms are `BEARER_ROUTES`, spelled out per route.
          admitted = case context.request.path
                     when "/host" then @import_tokens.outstanding?(bearer)
                     when "/burl" then @import_tokens.spend?(bearer)
                     else              false
                     end
          return admitted ? Gate::Verdict::Admitted : Gate::Verdict::Denied
        end
        return Gate::Verdict::Admitted if session_valid?(context)
        if context.request.headers.has_key?(SignedRequest::SIGNER_HEADER)
          # Outside a push this arm covers the empty body only, so a signed
          # request that carries one is refused rather than its body taken
          # unsigned (a POST /fork reads only its query, which is signed).
          return Gate::Verdict::Denied if signed_carries_body?(context)
          return signed_admit(context, SignedRequest::EMPTY_BODY) ? Gate::Verdict::Admitted : Gate::Verdict::Denied
        end
        @gate.admit(context.request.headers[CODE_HEADER]?)
      end

      # The signed arm (design section 3 on note 1556). The nonce is spent
      # first, so it is gone even when what follows refuses; then
      # `#signed_by` asks the rest. `body_sha256` is the empty body's for a
      # GET. A push goes through `#signed_head_admit` and
      # `#signed_body_admit?` instead.
      private def signed_admit(context : HTTP::Server::Context, body_sha256 : String) : Bool
        nonce = context.request.headers[SignedRequest::NONCE_HEADER]?
        return false unless nonce && @nonces.spend?(nonce)
        statement = SignedRequest.statement(context.request.method, context.request.resource,
          body_sha256, @host_key.fingerprint, nonce)
        signer = signed_by(context, statement, SignedRequest::SIGNATURE_HEADER) || return false
        @signed_seen[signer] = Time.utc
        true
      end

      # A signed push, before a byte of its body is read (burl-support2's
      # Mediums 1 and 2 on 46cc5394): the nonce is spent now, and the head
      # signature, over the declared `content_length`, must pass
      # `#signed_by`. The signer and the nonce, for `#signed_body_admit?`;
      # nil when refused. Spent here rather than after the spool, so an
      # upload slower than `Nonces::LIFETIME` is not refused at its end.
      private def signed_head_admit(context : HTTP::Server::Context, content_length : Int64) : {String, String}?
        nonce = context.request.headers[SignedRequest::NONCE_HEADER]?
        return nil unless nonce && @nonces.spend?(nonce)
        statement = SignedRequest.head_statement(context.request.method, context.request.resource,
          content_length, @host_key.fingerprint, nonce)
        signer = signed_by(context, statement, SignedRequest::HEAD_SIGNATURE_HEADER) || return nil
        {signer, nonce}
      end

      # The same push once its body is spooled: the request signature over
      # the spooled bytes' hash and the nonce the head spent, by the same
      # signer.
      private def signed_body_admit?(context : HTTP::Server::Context, signer : String, nonce : String,
                                     body_sha256 : String) : Bool
        statement = SignedRequest.statement(context.request.method, context.request.resource,
          body_sha256, @host_key.fingerprint, nonce)
        return false unless signed_by(context, statement, SignedRequest::SIGNATURE_HEADER) == signer
        @signed_seen[signer] = Time.utc
        true
      end

      # The signer named in the request when the signature in `header`
      # verifies over `statement` against a key the file holds for it,
      # the signer is not on home's Stop list, and it is linked with
      # home's root both ways (`Link.linked?`); else nil. With identity
      # off here there is no home root, and nobody is admitted this way.
      private def signed_by(context : HTTP::Server::Context, statement : Bytes, header : String) : String?
        home = @home_root.call || return nil
        headers = context.request.headers
        signer = SignedRequest.verified_signer(@database.db, headers[SignedRequest::SIGNER_HEADER]?,
          headers[header]?, statement) || return nil
        return nil if @stopped.call(signer)
        return nil unless Identity::Link.linked?(@database.db, home.fingerprint, signer)
        signer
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
      def accept_pair!(id : String, signer : Identity::Signer) : Nil
        request = @pair_requests.waiting_request(id) || raise ArgumentError.new("that request is gone: it expired, or was answered")
        home = signer.root
        asker = request.root
        raise ArgumentError.new("a machine cannot pair with itself") if asker.fingerprint == home.fingerprint
        # Checked again against the root accepting now: identity may have
        # changed here since the request came in (burl-support2's Low on
        # 46cc5394), and a half for another root would be a row that never
        # verifies.
        unless Identity.verify?(asker.public_key, Identity::Link.statement(asker.fingerprint, home.fingerprint), request.half)
          raise ArgumentError.new("that request asked to pair with another root than this one; ask it to pair again")
        end
        half = signer.sign(Identity::Link.statement(home.fingerprint, asker.fingerprint))
        WriteTransaction.open(@database.db) do |conn|
          Identity.record_root!(conn, asker)
          Identity.record_root!(conn, home)
          {
            {asker.fingerprint, home.fingerprint, request.half},
            {home.fingerprint, asker.fingerprint, half},
          }.each do |(signer_fp, signed_fp, signature)|
            conn.exec(<<-SQL, signer_fp, signed_fp, signature)
              INSERT OR IGNORE INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature)
              VALUES (?, ?, ?)
              SQL
          end
        end
        @database.save
        @pair_requests.accepted!(id, home, half)
        log("pair #{id[0, 8]} accepted: #{asker.fingerprint}")
      end

      # Today's code, and nothing else: a cookie, a bearer or a signature
      # never stands in for one on the pair routes, so a pair is always a
      # fresh code typed at the asker (design section 1). Nil when admitted;
      # otherwise the refusal has been written.
      private def pair_refused?(context : HTTP::Server::Context) : Bool
        unless @pairing
          refuse(context, 409, PAIR_HEADLESS)
          return true
        end
        case @gate.admit(context.request.headers[CODE_HEADER]?)
        in Gate::Verdict::Throttled
          refuse(context, 429, "too many attempts for this code; wait for it to change")
          true
        in Gate::Verdict::Denied
          refuse(context, 401, "pairing needs today's code in #{CODE_HEADER}")
          true
        in Gate::Verdict::Admitted
          false
        end
      end

      private def write_root(json : JSON::Builder, root : Identity::Root) : Nil
        json.object do
          json.field "fingerprint", root.fingerprint
          json.field "public_key", Base64.strict_encode(root.public_key)
          json.field "name", root.name
        end
      end

      # `GET /pair`: home's root, so the asker can sign its half for it.
      private def serve_pair_root(context : HTTP::Server::Context) : Nil
        return if pair_refused?(context)
        home = @home_root.call || return refuse(context, 409, PAIR_IDENTITY_OFF)
        context.response.content_type = "application/json"
        context.response.headers["Cache-Control"] = "no-store"
        JSON.build(context.response) { |json| write_root(json, home) }
      end

      PAIR_IDENTITY_OFF = "identity is off on this machine, so nothing can pair with it"
      PAIR_HEADLESS     = "this serve has no window to accept a pair on: pair with burl open on that machine"

      # Said to a signed request refused, rather than asking for a code it
      # never meant to send (burl-support2's Medium 2 on 46cc5394).
      SIGNED_REFUSED      = "this machine's signature was refused here: it is not linked with this host, it was stopped, or the request was not signed for this host"
      SIGNED_BODY_REFUSED = "the file that arrived is not the file this machine signed, so nothing was merged"

      # `POST /pair`: `{"root": {fingerprint, public_key, name}, "half"}`,
      # the key and the half in base64. The key must have its fingerprint,
      # and the half must verify as the asker's signature over the link
      # statement for home's root; then the request waits for Accept. 202
      # with its id and poll secret.
      private def serve_pair_request(context : HTTP::Server::Context) : Nil
        return if pair_refused?(context)
        home = @home_root.call || return refuse(context, 409, PAIR_IDENTITY_OFF)
        body = context.request.body.try { |io| io.gets(MAX_PAIR_BYTES + 1) } || ""
        return refuse(context, 413, "a pair request over #{MAX_PAIR_BYTES} bytes is refused") if body.bytesize > MAX_PAIR_BYTES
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
        unless Identity.verify?(root.public_key, Identity::Link.statement(root.fingerprint, home.fingerprint), half)
          return refuse(context, 400, "that half is not this key's signature for #{home.fingerprint}")
        end
        address = context.request.remote_address.try(&.to_s) || ""
        held = @pair_requests.add(root, half, address) || return refuse(context, 429, "too many pair requests are waiting; try again in a few minutes")
        id, secret = held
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
              json.field "home" { write_root(json, home) }
              json.field "half", Base64.strict_encode(half)
            end
          end
        end
      end

      # `GET /` (#437): the one route with something to say to a client
      # holding neither a code nor a cookie, so it is answered before
      # `#admit` runs rather than behind it. A valid cookie gets the
      # download link and the upload form (`#serve_home`); anyone else
      # gets the form that trades a code for one.
      private def serve_root(context : HTTP::Server::Context) : Nil
        return serve_home(context) if session_valid?(context)
        context.response.content_type = "text/html; charset=utf-8"
        context.response.print(Web.login_page)
        log("200 / (sign-in)")
      end

      # `POST /session`: the one route on this server that is not `GET`,
      # and the one thing it is careful never to be despite that --
      # `ROUTES`'s own comment says why this is an exception to §5
      # rather than a relaxation of it. A code spent here is spent
      # exactly as it would be against any other route (`@gate.admit`,
      # unchanged); what is new is what a success does with it.
      private def serve_session_exchange(context : HTTP::Server::Context) : Nil
        body = context.request.body.try(&.gets_to_end) || ""
        code = HTTP::Params.parse(body)["code"]?

        case @gate.admit(code)
        in Gate::Verdict::Throttled
          serve_session_refusal(context, 429, "too many attempts for this code; wait for it to change")
        in Gate::Verdict::Denied
          serve_session_refusal(context, 401, "wrong code")
        in Gate::Verdict::Admitted
          # `Secure` is deliberately absent: the channel is cleartext
          # (ADR-0034's own Security section says so and always has), and
          # a browser refuses to *send* a `Secure` cookie back over plain
          # HTTP -- setting it here would mint a cookie that silently
          # never returns rather than one that is any safer. No
          # `Max-Age`/`Expires` either: a browser-session cookie is the
          # UX complement to `Gate#mint_session`'s own security property,
          # not a second control -- closing the tab loses it exactly when
          # the underlying secret dying with the process would have made
          # it useless anyway.
          context.response.cookies << HTTP::Cookie.new(
            name: SESSION_COOKIE, value: @gate.mint_session,
            http_only: true, samesite: HTTP::Cookie::SameSite::Strict, path: "/")
          context.response.status_code = 303
          context.response.headers["Location"] = "/"
          log("303 /session -> cookie minted")
        end
      end

      private def serve_session_refusal(context : HTTP::Server::Context, status : Int32, message : String) : Nil
        context.response.status_code = status
        context.response.content_type = "text/html; charset=utf-8"
        context.response.print(Web.login_page(message))
        log("#{status} /session -- #{message}")
      end

      # `POST /receive` (#448): drain a `.burl` a client posts, back into
      # `@database`, through the same `Database#import_from!` the local
      # Import row calls. Nothing new in the merge engine -- this method
      # is a spool file, a size cap and a response, in front of a verb
      # that already existed.
      #
      # Authenticated exactly like every `GET` route (`#admit`, checked
      # first, so an unauthenticated prober learns nothing about whether
      # receiving is even enabled -- that check comes after, never
      # before). Gated a second time behind `@receive_enabled`, which
      # `#admit` cannot see and does not need to: the code proves "may
      # read this database", not "may write to it", and #448's whole
      # premise is that those are different claims now.
      #
      # ## The base is not in this response, and that is deliberate
      #
      # `Import::Result` (what `#import_from!` returns) carries no
      # `base_name`/`base_kind`/`base_created_at` -- only `Import::Report`,
      # the read-only preview, does (#430). Calling `#import_report` first
      # to borrow those fields and `#import_from!` second to apply was
      # considered and rejected: home can move between the two calls --
      # another writer, the owner typing, an MCP call -- and `#apply!`
      # does its own base discovery, so the two calls could name
      # *different* bases. That is #430's own defect shape reintroduced
      # at the network edge, worse there because the sender has no way to
      # notice a report describing a merge that is not the one that ran.
      # #450 is the ticket to widen `Result` itself with these fields;
      # until it lands, this response says nothing about the base rather
      # than something that might be a lie.
      #
      # ## The size cap, checked twice
      #
      # `Content-Length` first, so an honest oversized request is refused
      # before a byte is read. The streaming count second, so a chunked
      # request or a lying header cannot buy its way past the first
      # check -- `MAX_RECEIVE_BYTES`'s own comment says why a cap exists
      # at all. Both compare against `@max_receive_bytes`, the injected
      # value, rather than the bare constant -- see its own comment on
      # `#initialize`. A `multipart/form-data` body (the browser upload
      # form, below) carries a little boundary overhead on top of the
      # file itself, so the `Content-Length` half of the check is a
      # slight overestimate of the file's own size for that caller --
      # conservative in the direction a cap should be, so it is not
      # worth a second, form-aware number.
      #
      # ## Two shapes in, and the response shape follows the request's
      #
      # A `curl --data-binary` (or any client posting the file as the
      # whole body) and the browser's own upload form (`multipart/
      # form-data`, one file field named `burl`) both reach this method
      # and both drain the identical bytes through the identical call --
      # `#spool_upload` does not know which one it is reading from,
      # only an `IO`. What differs is what comes back: a raw body is
      # from a script that wants JSON, so it gets JSON; a form is from a
      # browser tab, so it gets the HTML page `Web.receive_result_page`
      # renders -- "a page that shows what the drain did" is the ask,
      # and JSON is not a page. An error before the drain runs (a wrong
      # code, a disabled opt-in, a size refusal, an `Import::Refused`)
      # still answers in `#refuse`'s plain text either way -- readable
      # in a browser tab without being a second page to maintain, and
      # the one simplification this method deliberately keeps.
      #
      # ## The spool file's own failure path
      #
      # A write that fails mid-stream -- a full disk, a quota, the same
      # `EFBIG` `with_file_size_limit` injects in specs -- has to leave
      # nothing behind and answer cleanly, not merely not crash. The
      # `rescue` below is what makes that true regardless of *why* the
      # write failed: `#handle`'s own top-level rescue would have caught
      # an escaping exception anyway and answered 500, but it never gets
      # the chance to delete a half-written spool file, because it does
      # not know this method has one.
      private def serve_receive(context : HTTP::Server::Context) : Nil
        # A signed push (design section 3 on note 1556) carries two
        # signatures. The head one, over the declared length, is checked
        # here with the nonce, the link and the Stop list, before a byte of
        # body is read; the request one, over the body's SHA-256, once the
        # body is spooled and before the drain (burl-support2's Mediums 1
        # and 2 on 46cc5394). A bearer or a cookie beside the signer header
        # is never asked.
        signed = context.request.headers.has_key?(SignedRequest::SIGNER_HEADER) &&
                 !bearer_token(context) && !session_valid?(context)
        signed_as = nil.as({String, String}?)
        if signed
          # A signed push is a raw body, whose hash is the one it signed; a
          # form is a browser's, and a browser holds no root. Said before
          # the head is checked, since a form's length is never the file's.
          if context.request.headers["Content-Type"]?.try(&.starts_with?("multipart/form-data"))
            return refuse(context, 400, "a signed POST #{RECEIVE_ROUTE} takes the .burl as the request body, not a form")
          end
          declared = context.request.headers["Content-Length"]?.try(&.to_i64?)
          return refuse(context, 411, "a signed POST #{RECEIVE_ROUTE} states its Content-Length") unless declared
          return refuse(context, 413, "a .burl over #{@max_receive_bytes} bytes is refused") if declared > @max_receive_bytes
          signed_as = signed_head_admit(context, declared)
          return refuse(context, 401, SIGNED_REFUSED) unless signed_as
        else
          case admit(context)
          in Gate::Verdict::Throttled
            return refuse(context, 429, "too many attempts for this code; wait for it to change")
          in Gate::Verdict::Denied
            return refuse(context, 401, "a current code is required in #{CODE_HEADER}, or sign in at /")
          in Gate::Verdict::Admitted
            # fall through
          end
        end

        unless @receive_enabled
          return refuse(context, 403, "receiving is disabled on this host")
        end

        if declared = context.request.headers["Content-Length"]?.try(&.to_i64?)
          if declared > @max_receive_bytes
            return refuse(context, 413, "a .burl over #{@max_receive_bytes} bytes is refused")
          end
        end

        from_browser = context.request.headers["Content-Type"]?.try(&.starts_with?("multipart/form-data")) || false
        # A signed push is a raw body, whose hash is the one it signed; a
        # form is a browser's, and a browser holds no root.
        if signed && from_browser
          return refuse(context, 400, "a signed POST #{RECEIVE_ROUTE} takes the .burl as the request body, not a form")
        end
        digest = signed ? OpenSSL::Digest.new("SHA256") : nil

        # Named before the write is attempted, and by the caller rather
        # than by `#spool_upload` -- an exception raised *inside* that
        # write (the failure path below) unwinds past any value
        # `#spool_upload` would otherwise have returned, so a path known
        # only there is a path this rescue could not have cleaned up.
        spool_path = File.join(@spool, "burl-receive-#{Process.pid}-#{Random::Secure.hex(6)}.burl")
        aborted = false
        begin
          if from_browser
            found = false
            HTTP::FormData.parse(context.request) do |part|
              next unless part.name == "burl"
              found = true
              aborted = spool_upload(part.body, spool_path)
            end
            return refuse(context, 400, "the form has no \"burl\" file field") unless found
          else
            body = context.request.body
            unless body
              return refuse(context, 400, "POST #{RECEIVE_ROUTE} takes a .burl as the request body")
            end
            aborted = spool_upload(body, spool_path, digest)
          end
        rescue ex
          File.delete(spool_path) if File.exists?(spool_path)
          log("error writing #{RECEIVE_ROUTE} spool: #{ex.class}: #{ex.message}")
          return refuse(context, 500, "the host could not write that upload")
        end

        if aborted
          File.delete(spool_path) if File.exists?(spool_path)
          return refuse(context, 413, "a .burl over #{@max_receive_bytes} bytes is refused")
        end

        if digest && (head = signed_as) && !signed_body_admit?(context, head[0], head[1], digest.final.hexstring)
          File.delete(spool_path) if File.exists?(spool_path)
          return refuse(context, 401, SIGNED_BODY_REFUSED)
        end

        begin
          result = @database.import_from!(spool_path)
        rescue ex : Import::Refused | Merkle::Error | UnknownSchemaRefused | NewerFileRefused | HeldElsewhereRefused
          # A notebook here that this build may not write -- its schema has
          # objects this build does not know, a newer burl wrote it, or
          # another process holds it -- refuses the drain before anything is
          # read, with the refusal's own sentence (plan 285, UNKNOWNSCHEMA).
          #
          # A store here that the drain cannot read refuses it, nothing
          # written, with the engine's own sentence. A note this build cannot
          # read is named (`Merkle::UnreadableNote`; Paul, 2026-10-31,
          # "Refuse, naming the note"; lane-unreadactions), and any other
          # `Merkle::Error` -- a missing object, a block in a note's slot,
          # `Merkle::Diff::NoProgress` -- says what it is (burl-coordinator,
          # 2026-10-31; lane-pullrescue). Theirs is validated before this and
          # refuses as `Import::Refused`. Both used to reach `#handle`'s
          # 500, "the host could not answer that".
          return refuse(context, 409, "the drain was refused: #{ex.message}")
        ensure
          File.delete(spool_path) if File.exists?(spool_path)
        end

        # An ordinary write, exactly as `#import_from!` documents --
        # and, like `cli.cr`'s own `merge` verb, this route cannot
        # assume a next frame will save it. The process embedding this
        # `Host` might be the headless `serve` verb, which has no
        # autosave loop at all, or it might be `burl-ui`, which does --
        # `#save` is cheap and idempotent when there is nothing new to
        # checkpoint, so calling it unconditionally is correct under
        # both rather than a guess about which one is listening.
        #
        # The drain has committed by now. A replacement seen at the save
        # means it landed in the notebook the host opened, so the answer
        # says that, rather than the plain refusal `#handle` would give.
        refused_before = @database.commits_refused
        away_before = @database.commits_refused_away
        begin
          @database.save unless result.nothing_to_do
        rescue ex
          answer = if replaced?(ex, refused_before)
                     RECEIVED_THEN_REPLACED
                   elsif away?(ex, away_before)
                     RECEIVED_THEN_AWAY
                   end
          raise ex unless answer
          log("error #{ex.class}: #{ex.message}")
          return refuse(context, 409, answer)
        end
        log("200 #{RECEIVE_ROUTE} (#{result.nothing_to_do ? "nothing to do" : "#{result.conflict_count} conflict(s)"})")

        if from_browser
          context.response.content_type = "text/html; charset=utf-8"
          context.response.print(Web.receive_result_page(result))
        else
          context.response.content_type = "application/json"
          JSON.build(context.response) do |json|
            json.object do
              json.field "nothing_to_do", result.nothing_to_do
              if result.nothing_to_do
                json.field "detail", result.detail
              else
                json.field "import_id", result.import_id
                json.field "merged_root", result.merged_root
                json.field "conflict_count", result.conflict_count
                json.field "reorders_declined", result.reorders_declined
              end
            end
          end
        end
      end

      # Copies `source` into `path`, aborting once `@max_receive_bytes`
      # is passed rather than after the fact -- the streaming half of
      # the size cap, shared by both of `#serve_receive`'s two callers
      # (a raw body, or one `multipart/form-data` part's own body) so
      # the cap is one piece of logic rather than one per shape.
      # Returns whether it aborted; `path` is the caller's to clean up
      # either way, in every case including one this method raises out
      # of, which is why it is a parameter rather than a return value.
      # `digest`, for a signed push, is fed every byte written, so the
      # hash checked is of exactly what the drain then reads.
      private def spool_upload(source : IO, path : String, digest : OpenSSL::Digest? = nil) : Bool
        written = 0_i64
        aborted = false
        File.open(path, "wb") do |file|
          buffer = Bytes.new(64 * 1024)
          while (read = source.read(buffer)) > 0
            written += read
            if written > @max_receive_bytes
              aborted = true
              break
            end
            file.write(buffer[0, read])
            digest.try(&.update(buffer[0, read]))
          end
        end
        aborted
      end

      # `/` once a code or cookie has admitted the request: a download
      # link for the snapshot `GET /burl` already streams (its
      # `Content-Disposition` filename is what makes a plain `<a href>`
      # land as something sensible rather than as a file named `burl`),
      # and a form that posts a `.burl` to `POST /receive`. Replaced the
      # browsable index #437 built -- Paul asked for a way to *move* the
      # notebook, and a read-only copy of every note's markup was this
      # session's own guess at what that meant, not what he asked for
      # (see ADR-0034 §12's 2026-09-07 correction). `HtmlExport` is
      # untouched by the correction: `Database#export_html` still uses
      # it exactly as before, and this page never touched that path --
      # only `.render_index`/`.render_page`, the two entry points this
      # correction adds nothing to replace, are gone.
      # `Authorization: Bearer <token>`, or nil. Only the `Bearer` scheme;
      # anything else in that header is not this server's to read.
      private def bearer_token(context : HTTP::Server::Context) : String?
        scheme, _, value = (context.request.headers["Authorization"]? || "").partition(' ')
        return nil unless scheme == "Bearer"
        value.strip.presence
      end

      # `GET /import-link` (#520): mint one token and send the browser to
      # `burl://import/<host>:<port>/<token>`, which opens burl on the
      # clicking device and asks before anything is merged.
      #
      # Minted HERE, at the click, rather than when `/` renders -- Paul's
      # ruling 2, so a token exists only for a link somebody used. The
      # plain anchor on the home page plus this 302 is what keeps the
      # page free of JavaScript; both Chromium 149 and Firefox 152 were
      # measured following a 302 into the handler, after the same
      # confirmation prompt a direct `burl://` anchor gets (S0).
      #
      # The address is the request's own `Host` header: the one address
      # this browser demonstrably reached this server by. Absent or
      # malformed, the mint is refused rather than guessed.
      private def serve_import_link(context : HTTP::Server::Context) : Nil
        authority = import_authority(context.request.headers["Host"]?)
        return refuse(context, 400, "no usable Host header, so there is no address to put in a link") unless authority
        context.response.status_code = 302
        context.response.headers["Location"] = "burl://import/#{authority}/#{@import_tokens.mint}"
        context.response.headers["Cache-Control"] = "no-store"
        log("302 #{Web::IMPORT_LINK_ROUTE} -> token minted (#{@import_tokens.outstanding} outstanding)")
      end

      # A `Host` header as `host:port`, the port always written out.
      #
      # A browser omits the port from `Host` exactly when it is 80, and
      # `BurlUrl` reads a missing port as "the caller's default", which
      # for burl is `DEFAULT_PORT` -- so passing the header through
      # untouched would send a port-80 serve's link to 7373. Anything
      # outside a host name, an IPv4 address or a bracketed IPv6 address
      # is refused: this string becomes part of a URL another program
      # parses.
      private def import_authority(header : String?) : String?
        return nil unless header
        return nil unless header.matches?(/\A(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.\-]+)(:[0-9]{1,5})?\z/)
        header.matches?(/:[0-9]+\z/) && !header.ends_with?(']') ? header : "#{header}:80"
      end

      private def serve_home(context : HTTP::Server::Context) : Nil
        context.response.content_type = "text/html; charset=utf-8"
        context.response.print(Web.home_page(File.basename(@database.path)))
        log("200 / (home)")
      end

      # The key itself, and **deliberately not the fingerprint**.
      #
      # A host that stated its own fingerprint would be asking to be
      # believed about the one thing the client must check for itself: the
      # whole mechanism is that the client derives the fingerprint from
      # bytes it was handed and compares it with what a person read off
      # this machine's screen. Sending the answer alongside the working
      # would let a client compare a claim against itself and pass.
      private def serve_host_key(context : HTTP::Server::Context) : Nil
        context.response.content_type = "application/json"
        JSON.build(context.response) do |json|
          json.object do
            json.field "v", 1
            json.field "key", @host_key.hex
            json.field "name", host_name
          end
        end
        log("200 /host")
      end

      private def serve_roots(context : HTTP::Server::Context) : Nil
        roots = @database.merkle.roots
        context.response.content_type = "application/json"
        context.response.headers[ROOT_HEADER] = @database.merkle.root_hash
        JSON.build(context.response) do |json|
          json.object do
            json.field "live", @database.merkle.root_hash
            json.field "roots" do
              json.array do
                roots.each do |root|
                  json.object do
                    json.field "name", root.name
                    json.field "hash", root.hash
                    json.field "kind", root.kind
                    json.field "created_at", root.created_at
                  end
                end
              end
            end
          end
        end
        log("200 /roots (#{roots.size} roots)")
      end

      # One attachment's original bytes, named by their own SHA-256
      # (ticket #337, ADR-0038).
      #
      # ## This one reads the live database, and that is not a breach of
      # ADR-0034 SS1
      #
      # SS1's rule is that the *file* is never served: a whole-file read
      # of a live `.burl` assembles a torn copy out of untorn writes,
      # which ADR-0017 measured at roughly one copy in three. That is a
      # property of reading bytes off a path with `read(2)` while
      # somebody writes pages into it. An attachment is a **row**, read
      # through SQLite's own read transaction on the pooled connection --
      # the same way `/roots` already reads `merkle_roots` -- so it is
      # consistent by the engine rather than by a fresh inode. Publishing
      # a whole snapshot to hand over one 1 KB blob would cost a full
      # database copy per attachment and buy nothing SQLite was not
      # already giving.
      #
      # ## No `X-Burl-Sha256`, deliberately
      #
      # `/burl` sends one because its bytes have no name until the host
      # gives them one. These bytes arrive with their name already in the
      # request, and the client checks them against the handle in its own
      # `files` row -- so a digest header here would be the host stating
      # the answer to the question it is being asked, which is exactly
      # what `/host` refuses to do with the fingerprint. `ETag` carries
      # the hash instead: quoted and strong, because for a
      # content-addressed resource it is strong by construction, and an
      # off-the-shelf cache reading it learns something true.
      #
      # A hash this database holds nothing under is a 404 and not an
      # error. It is the ordinary answer to "have you got this" -- a
      # light copy carried between three machines will meet hosts that
      # have some of its bytes and not others, and that is a fact to
      # report per handle rather than a failed transfer.
      #
      # ## Resumable, on the same rule `/burl` is resumable on (#345)
      #
      # `#requested_range` is called here unchanged and unparameterised
      # by which route is asking -- it takes a `size` and an `etag` and
      # was written knowing nothing about snapshots, which is what makes
      # this a call rather than a second implementation. `#serve_ranged`
      # is the response shape both routes share.
      #
      # **`If-Range` is easier here than it is for a snapshot, and it is
      # worth being precise about why.** `/burl`'s validator is sound
      # only because two publications of one database state are
      # byte-identical, which is a property ADR-0017 had to arrange and
      # `serve_spec.cr` has to keep asserting. A blob's validator is its
      # content hash: the resource *is* its name, so the ETag cannot
      # change without the URL changing, and the "validator stayed the
      # same while the bytes moved" failure -- the one that splices two
      # files together -- is not merely unlikely here, it is
      # unconstructible. An honest host answering `/file/<h>` with a
      # different `<h>`'s bytes would be caught by the digest gate at the
      # other end; a host answering with a *different ETag* falls into
      # RFC 9110 §13.1.5 and gets the whole representation, which is a
      # restart rather than a splice.
      private def serve_blob(context : HTTP::Server::Context, hash : String) : Nil
        # Lowercase hex of a SHA-256 and nothing else, checked before the
        # database is asked. Not defensive: `Blobs#open?` answers a miss
        # by inflating and hashing every tier-1 row it has not seen, so
        # an unfiltered path segment is a way to make a stranger with the
        # code spend the host's CPU on request after request that could
        # never have matched anything.
        unless hash.size == 64 && hash.each_char.all? { |c| c.ascii_number? || ('a'..'f').includes?(c) }
          return refuse(context, 400, "#{FILE_PREFIX}<hash> takes a lowercase hex sha256")
        end

        blob = @blobs.open?(hash)
        unless blob
          return refuse(context, 404, "this database holds nothing under #{hash[0, 12]}...")
        end

        etag = %("#{hash}")
        response = context.response
        response.headers["ETag"] = etag
        response.headers["Content-Disposition"] = %(attachment; filename="#{hash}")
        response.content_type = "application/octet-stream"

        serve_ranged(context, etag, blob.size,
          subject: "attachment", label: "#{FILE_PREFIX}#{hash[0, 12]}...") do |first, last|
          blob.copy_to(response, first, last)
        end
      end

      # The 206 / 416 / 200 triad, written once, for a body that can be
      # written by offset.
      #
      # `/burl` and `/file/<hash>` answer a `Range` by the same rule out
      # of storage that could hardly be less alike -- a spooled file and
      # a `seek(2)` on one side, rows in SQLite on the other. What they
      # share is this shape and `#requested_range`; what differs is the
      # block. Two implementations of one rule that drift apart is the
      # defect this repo pays for most often, and here the currency it
      # would be paid in is a `.burl` spliced out of two representations.
      #
      # `subject` names the thing in the 416 sentence, `label` names it
      # in the log, and neither is a behaviour switch: every status code,
      # header and boundary below is decided identically for both.
      private def serve_ranged(context : HTTP::Server::Context,
                               etag : String, size : Int64,
                               subject : String, label : String,
                               & : Int64, Int64 -> Nil) : Nil
        response = context.response
        response.headers["Accept-Ranges"] = RANGE_UNIT

        case span = requested_range(context.request, etag, size)
        when :unsatisfiable
          # RFC 9110 §15.5.17. `Content-Range: bytes */size` is the half
          # that makes it actionable: it tells a client whose offset ran
          # past the end how long the resource actually is, so its next
          # attempt can be a whole fetch rather than another guess.
          response.status_code = 416
          response.headers["Content-Range"] = "#{RANGE_UNIT} */#{size}"
          response.headers.delete("Content-Disposition")
          response.content_type = "text/plain"
          response.print("that range is outside this #{subject}'s #{size} bytes\n")
          log("416 #{label} (#{size} bytes)")
        when Span
          response.status_code = 206
          response.headers["Content-Range"] =
            "#{RANGE_UNIT} #{span.first}-#{span.last}/#{size}"
          response.content_length = span.length
          yield span.first, span.last
          log("206 #{label} (#{span.first}-#{span.last}/#{size})")
        else
          response.content_length = size
          yield 0_i64, size - 1
          log("200 #{label} (#{size} bytes)")
        end
      end

      private def serve_snapshot(context : HTTP::Server::Context) : Nil
        path = File.join(@spool, "burl-serve-#{Process.pid}-#{Random::Secure.hex(6)}.burl")
        @database.publish_snapshot_to(path)

        file = File.open(path, "rb")
        begin
          # Unlink while the handle is open: from here the snapshot has a
          # reader and no name, so nothing has to remember to clean it up
          # and a crash cannot leave it behind.
          File.delete(path)

          # Two passes over the file, deliberately. The digest has to be
          # in a *header*, and a header is written before the body, so it
          # cannot be computed while streaming. The alternative -- HTTP
          # trailers -- is not something a phone's HTTP client can be
          # relied on to surface, and this is the half of the design phase
          # 3 exists for.
          digest = Digest::SHA256.new
          buffer = Bytes.new(64 * 1024)
          while (read = file.read(buffer)) > 0
            digest.update(buffer[0, read])
          end
          hex = digest.final.hexstring
          # A strong ETag, and the same value `DIGEST_HEADER` already
          # carried. Two spellings of one fact, because they answer two
          # audiences: `X-Burl-Sha256` is burl's own contract ("check the
          # bytes you kept"), and a quoted strong `ETag` is what an
          # off-the-shelf HTTP client -- `curl -C -`, a phone's URLSession
          # -- already knows how to hand back in `If-Range`. Phase 3 is a
          # phone, so the standard spelling is not decoration.
          etag = %("#{hex}")

          size = file.size
          response = context.response
          response.headers["ETag"] = etag
          response.headers[DIGEST_HEADER] = hex
          response.headers[ROOT_HEADER] = @database.merkle.root_hash
          response.headers["Content-Disposition"] =
            %(attachment; filename="#{File.basename(@database.path)}")
          response.content_type = "application/octet-stream"

          serve_ranged(context, etag, size, subject: "snapshot", label: "/burl") do |first, last|
            file.seek(first)
            IO.copy(file, response, last - first + 1)
          end
        ensure
          file.close
        end
      end

      # What a `Range` header asked for, or `nil` for "the whole thing"
      # and `:unsatisfiable` for an offset past the end.
      #
      # **A `size` and an `etag`, and nothing else.** That was true when
      # only `/burl` called it and it is why #345 was a call rather than
      # a second parser: `/file/<sha256>` passes a row's length and a
      # content hash where the snapshot passes a file's length and a
      # digest of it, and every branch below is the same branch.
      #
      # ## Resumption saves the client's network, and not always the
      # host's work
      #
      # Worth saying out loud, because the shape of this method hides it,
      # and the two routes differ.
      #
      # For `/burl` a range request still publishes a whole snapshot and
      # still hashes every byte of it -- it has to, because the `ETag` is
      # that hash and the hash is what makes the resume sound. So a
      # resumed snapshot fetch costs the host exactly what a fresh one
      # costs and saves the client everything it already has.
      #
      # For `/file` it is cheaper on both sides once the tier-1 index is
      # warm: the length comes off the row, and a `bytes=N-` on a *stored*
      # blob reads and writes only the tail. A deflated blob still
      # inflates from the start, because nothing records where a chunk
      # begins in the original (see `Attachments#read_chunks`) -- but
      # that is CPU rather than network, which is the trade a resume
      # wants.
      #
      # Neither is the right trade for a host being asked for one byte at
      # a time. Nothing here rate-limits that beyond the code gate, which
      # is a bound rather than a defence.
      #
      # ## Why `If-Range` can be trusted here
      #
      # `If-Range` is only sound with a **strong** validator -- one that
      # changes whenever the bytes do. Ours is the snapshot's SHA-256,
      # and a snapshot is republished per request, so the question is
      # whether two publications of one database state produce the same
      # bytes. ADR-0017 made the polyglot tail a pure function of the
      # notes for exactly this kind of reason, and ADR-0034's
      # consequences state the result: "two clients fetching between
      # edits get byte-identical files". `serve_spec.cr` asserts it
      # rather than trusting this paragraph.
      #
      # And if that ever stopped being true, the failure is benign in one
      # direction only, which is the direction it falls: a validator that
      # changed when it should not have makes the host answer 200 with
      # the whole file, so a resume becomes a restart. A validator that
      # stayed the same when the bytes changed would splice two files
      # together, which is why it is asserted and not assumed.
      #
      # None of that argument is owed by `/file/<sha256>`, and
      # `#serve_blob` says why: there the validator is the resource's own
      # name, so the dangerous direction is not merely unlikely, it
      # cannot be built.
      private def requested_range(request : HTTP::Request,
                                  etag : String, size : Int64) : Span | Symbol | Nil
        header = request.headers["Range"]?
        return nil unless header

        # A mismatch is not an error: RFC 9110 §13.1.5 says to ignore the
        # `Range` and send the whole representation, which is precisely
        # the behaviour a resuming client wants -- it finds out the file
        # moved by being handed the new one.
        if_range = request.headers["If-Range"]?
        return nil if if_range && if_range != etag

        return nil unless header.starts_with?("#{RANGE_UNIT}=")
        spec = header[(RANGE_UNIT.size + 1)..].strip

        # One range only. A `multipart/byteranges` answer is real work
        # for a request resumption never makes, and ignoring a `Range`
        # is always allowed -- so the expensive case degrades into the
        # correct one rather than into a bug.
        return nil if spec.includes?(',')

        first_text, _, last_text = spec.partition('-')
        return nil if first_text.empty? && last_text.empty?

        if first_text.empty?
          # `bytes=-N`: the last N bytes. Not what this client sends, and
          # supported because `curl -r -N` does and a half-implemented
          # `Accept-Ranges: bytes` is worse than none.
          suffix = last_text.to_i64?
          return nil unless suffix
          return :unsatisfiable if suffix.zero? || size.zero?
          first = suffix >= size ? 0_i64 : size - suffix
          return Span.new(first, size - 1)
        end

        first = first_text.to_i64?
        return nil unless first
        return :unsatisfiable if first >= size || first < 0
        last = last_text.empty? ? size - 1 : (last_text.to_i64? || size - 1)
        last = size - 1 if last >= size
        return :unsatisfiable if last < first
        Span.new(first, last)
      end

      # Whether `path` names something this server dispatches at all,
      # `GET` or not -- the line between a 405 (wrong method, right
      # path) and a 404 (`ROUTES.join(", ")` is only true of a path this
      # returns `false` for).
      private def known_route?(path : String) : Bool
        ROUTES.includes?(path) || path.starts_with?(FILE_PREFIX) || path.starts_with?(PAIR_PREFIX)
      end

      private def refuse(context : HTTP::Server::Context, status : Int32, message : String) : Nil
        context.response.status_code = status
        context.response.content_type = "text/plain"
        context.response.print(message)
        context.response.print('\n')
        log("#{status} #{context.request.path} -- #{message}")
      end

      private def log(line : String) : Nil
        io = @log
        return unless io
        io.puts("burl-serve: #{line}")
        io.flush
      end
    end
  end
end

require "./host_phone"
