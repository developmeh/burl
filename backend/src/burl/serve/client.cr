require "http/client"
require "json"
require "digest/sha256"
require "random/secure"
require "./host"
require "crypto/subtle"
require "uri"
require "./host_key"
require "./known_hosts"
require "./known_host_keys"
require "./client_send"
require "./client_idle"

module Burl
  module Serve
    # The other end of ADR-0034 §5 and §9: ask a host what roots it names,
    # or fetch its snapshot and keep it only if the bytes check out.
    #
    # Pull came first, and a pull never drains: the fetching machine
    # runs the local engine on the file it fetched, at its own screen
    # (#149). This header used to say burl would never need a route
    # that writes on another machine. #448 added that route anyway
    # (`POST /receive`, which the host must opt into), and `#send` is
    # its client (plan 412 F3 / plan 411 SERVEPUSH, ruled "Send" by
    # Paul on 2026-11-16, REVIEW note 1317). The drain still runs on
    # the host, against the host's own notebook, with the host's
    # receive tick as its consent. Nothing here resolves a conflict.
    module Client
      class Error < Exception; end

      # An import link's single-use token (#520), sent as
      # `Authorization: Bearer`. What the host lets it buy is the host's
      # decision (`Host#admit`); this only says how to present it.
      #
      # `key` is the new key the link names, in hex: the one that must
      # answer for this pull, where no other is kept for the host.
      record Bearer, token : String, key : String? = nil do
        # The part of an import link after its address: `<token>?key=<hex>`.
        # A link from a computer that has not updated names no key.
        def self.from_link(text : String) : Bearer
          token, _, query = text.partition('?')
          key = URI::Params.parse(query)["key"]?
          new(token, key.try { |hex| hex if hex.matches?(/\A[0-9a-f]{64}\z/) })
        end
      end

      # What authenticates a request: a six-digit code, as every caller
      # before #520 passes it, or an import link's `Bearer`. A plain
      # `String` stays a code so no existing caller changes. Or a linked
      # machine's `Signed`.
      alias Credential = String | Bearer | Signed

      # A linked machine's credential (plan 411, SLICE ID1-PAIR, design
      # section 3 on note 1556): no code. Each request fetches a nonce
      # from the host's `GET /nonce` and is signed by `signer`'s root over
      # `SignedRequest.statement`. `host_fingerprint` is the one this
      # machine pinned for the host, so a signature made for it is refused
      # by any other host that answers at the address. `home_name` is what
      # a pairing record calls that home, for `NOT_HOME`; the desk keeps none.
      # `address` is the address the credential was made for, when it was
      # made for one: a request signed with it is sent to that address only
      # (`Client.signed_headers`). `pairing` is the record that keeps the
      # new key of the home it pairs with, when there is one; without it the
      # new key is kept in `KnownHostKeys`.
      record Signed, signer : Burl::Identity::Signs, host_fingerprint : String, home_name : String? = nil,
        address : String? = nil, pairing : Pairing? = nil

      # The host answered, and the answer was no.
      #
      # `status` is the HTTP status when the refusal was one, so a caller
      # can tell "your link was already used" (401 on a bearer) from the
      # host's other sentences without parsing them (#520).
      #
      # `detail` is the host's sentence alone, without "the host answered
      # N:", so a surface can put it after a name of its own: the Serve
      # panel's "<host> refused it: <sentence>" (plan 412 F3-P2). Nil on a
      # refusal this side wrote.
      class Refused < Error
        getter status : Int32?
        getter detail : String?
        # The kind home named in `Host::REFUSAL_HEADER` ("stopped",
        # "unlinked", "receive-off", "no-common-root"), or nil when it named
        # none (FIX B3, REVIEW 1628). The phone draws a banner per kind.
        getter refusal : String?
        # The host sent no sentence: its answer had no body, so `detail` is
        # the HTTP reason phrase, which no person wrote (plan 2542, WORDS).
        getter? said_nothing : Bool
        # A router notebook's gate answered that it is not showing a code,
        # with `Host::CODE_STATE_HEADER` (plan 2542, WORDS).
        getter? not_showing : Bool

        def initialize(message : String, @status : Int32? = nil, @detail : String? = nil, @refusal : String? = nil,
                       *, @said_nothing : Bool = false, @not_showing : Bool = false)
          super(message)
        end
      end

      # The bytes arrived and are not what the host said they were.
      class Corrupt < Error; end

      # The transfer stopped early. **Deliberately not a `Corrupt`**, and
      # the split is the whole of resumption's safety rule: an incomplete
      # transfer is bytes that are *right as far as they go*, so they are
      # kept and the next attempt continues from them; a corrupt one is
      # bytes that are wrong, so they are deleted, because a partial that
      # can never hash correctly would poison every retry that resumed
      # from it. One symptom, two disposals, and choosing the wrong one
      # is either a wasted download or an unfetchable host.
      class Incomplete < Error; end

      # Something answered, and it did not prove it was the machine whose
      # screen the code was read off.
      class Unverified < Error; end

      class OtherHost < Unverified; end # the key offered is not the one expected

      # Nothing answered at all: no server at that address, the machine
      # is off the network, or the connection timed out. Its own class
      # so a caller can tell "the host said no" (`Refused`) from "there
      # was no host to ask". For the second, the person's next step is
      # to carry the file, not to fix a code (REVIEW note 1317, item 4).
      class Unreachable < Error
        # How long the host was given, when it was a wait that ran out.
        getter waited : Time::Span?

        def initialize(message : String, @waited : Time::Span? = nil)
          super(message)
        end
      end

      # No connection within `CONNECT_TIMEOUT`, told apart from a host that
      # connected and went silent.
      class ConnectTimeout < IO::TimeoutError; end

      # The connection closed before the whole file reached the host,
      # and no answer came. The host cannot have merged what it never
      # received whole (`#send`).
      class Interrupted < Error; end

      # The whole file went, and the connection closed before an answer.
      # The host may have merged it (`#send`).
      class Dropped < Error; end

      # A host as this client knows it: the key it handed over and the
      # fingerprint derived from that key. **Derived here, never taken
      # from the host** -- a fingerprint the host stated would be a claim
      # compared against itself.
      #
      # `name` is the opposite: the name the host says it has, read off
      # `/host`'s body for display (the phone's chip, plan 1507
      # DROID-SCREENS) and nothing else. The host proof does not cover it,
      # so nothing may trust it. Nil when the host sent none, as a host
      # older than 2026-11-19 does.
      #
      # `notebook` is the id of the notebook the host serves (LINK-2c),
      # sent only to a caller `/host` admits: the code, or a key linked for
      # that notebook. Nil from an older home, which the phone treats as
      # "ask for a code" (o4). Like `name`, the proof does not cover it.
      #
      # `public_key` is the public half of home's key pair (plan 2622,
      # HK1), when its `/host` offered one: every proved reply from it is
      # then checked against it as well as against `key`. Nil from a home
      # that offers none, which is checked by `key` alone.
      #
      # `statement` is the statement `/host` carried for the root it serves
      # (`HostStatement`), unchecked until a caller checks it for a root it
      # trusts. `meeting` is what `authenticate` did with the new key.
      # `#shown_fingerprint` is the one to show (client_new_key.cr).
      #
      # `key` is the old host key, nil from a computer that sends none.
      # `fingerprint` is then its new key's, and in either case the one it
      # was pinned by once it is recognized (`KnownHostKeys.recognized`).
      record Identity, key : Bytes?, fingerprint : String, name : String? = nil, notebook : String? = nil,
        public_key : Bytes? = nil, statement : HostStatement::Sent? = nil,
        meeting : KnownHostKeys::Meeting? = nil do
      end

      # What a completed fetch did. `resumed_from` is zero for a transfer
      # that started at the beginning, which is what a caller prints a
      # different sentence for.
      record Fetched,
        path : String,
        bytes : Int64,
        resumed_from : Int64,
        digest : String do
        def resumed? : Bool
          !resumed_from.zero?
        end
      end

      # One root as `/roots` reports it.
      record Root, name : String, hash : String, kind : String, created_at : String

      # `receive`: home's `Host::RECEIVE_HEADER`, true for "on", false for
      # "off", nil when home sent none (an older home: unknown, not off).
      # `sync_up`: the host drains a send by diff (`POST /sync/up`). An
      # older host says nothing, and is sent the whole file.
      record Roots, live : String, roots : Array(Root), receive : Bool? = nil, sync_up : Bool = false do
        # ADR-0034 §2, evaluated locally: the trees this side also names.
        # The **caller** intersects rather than the host, which is the
        # whole point of the rule being derived -- neither end has to be
        # trusted to answer a question about the other.
        def shared_with(mine : Enumerable(String)) : Array(Root)
          named = mine.to_set
          roots.select { |root| named.includes?(root.hash) }
        end
      end

      # Ask a host who it is, and derive its fingerprint from the answer.
      #
      # Behind the gate, so the code goes first -- `HostKey`'s comment
      # argues why that ordering is the right one and what it costs.
      #
      # The new key is the one the channel was answered under; a body that
      # names another is not that host's. A kept key that differs stops a
      # code or a link before it is sent (`.first_expected`).
      def self.identify(base_url : String, code : Credential, known : String = KnownHosts.path,
                        keys : String = KnownHostKeys.path, *, expect : String? = nil) : Identity
        nonce = Random::Secure.hex(16)
        response, answered_by = in_words_for(code) do
          asked(base_url, "/host", code, first_expected(base_url, code, known, keys, expect), nonce)
        end
        parsed = JSON.parse(response.body)
        key = offered_key(base_url, parsed)
        stated = offered_public_key(base_url, parsed)
        if answered_by && stated && stated != answered_by # rule:handshakekey
          raise ReplyNotProved.new(reply_not_proved(KnownHosts.host_of(base_url) || base_url))
        end
        public_key = answered_by || stated
        fingerprint = key ? HostKey.fingerprint_of(key) : public_key.try { |half| HostKeyPair.fingerprint_of(half) }
        raise Unverified.new("#{base_url} answered /host with no key") unless fingerprint
        HostKeyTrace.chose(public_key)
        verify_proof!(base_url, response, key, nonce, public_key, at(base_url, "/host"))
        name = parsed["name"]?.try(&.as_s?).try(&.strip).presence
        notebook = notebook_id(parsed["notebook"]?.try(&.as_s?))
        statement = HostStatement.from_json(parsed["statement"]?)
        Identity.new(key, fingerprint, name, notebook, public_key, statement)
      end

      # The whole SSH model in one call: learn who answered, refuse if it
      # is not who the caller named, refuse if it is not who this machine
      # pinned last time, and pin it if this is the first time.
      #
      # `expect` is a fingerprint somebody read off the host's screen, in
      # either spelling: one that starts "v2:" is compared with the new
      # key the host offers, and any other with its old key (`.offered_as`).
      # It is checked **before** the pin store, so a first use with a
      # fingerprint in hand is protected even though `known_hosts` is
      # empty -- which is precisely the case SSH's own trust-on-first-use
      # cannot cover and burl's can, because burl's out-of-band channel
      # (the screen showing the code) is already part of the ritual.
      #
      # A `Signed` credential carries the fingerprint of the host it was
      # paired with, and that is the one expected when the caller names
      # none (`.paired_host`): a paired machine takes only that host for
      # home, at an address it has pinned and at one it has never seen.
      #
      # `pin` false meets a host this machine has not pinned without
      # pinning it yet, for a pair that pins once a word of home's matches
      # (`KnownHosts.check!`); a host already pinned is compared all the same.
      #
      # A code or a link meeting for the first time a host that offers no
      # new key stops before the pin (`.check_pin!`). With `pin` false
      # nothing is pinned here, and the caller decides.
      #
      # A host behind a web server (an `https://` address) is compared with
      # what is kept for it and never pinned, and nothing about it is kept.
      # A `Signed` caller meets its new key there all the same: a phone keeps
      # that key in its pairing's record, not in a pin.
      #
      # Once the host matches its pin, its new key is met
      # (`KnownHostKeys.meet!`, or the credential's `pairing`) under `roots`,
      # the roots a caller trusts this host under, and a `Signed` caller at a
      # home that offers no new key stops (`.require_new_key!`). The
      # identity returned carries the meeting.
      def self.authenticate(base_url : String, code : Credential,
                            expect : String? = nil,
                            known_hosts : String = KnownHosts.path, *, pin : Bool = true,
                            roots : Array(Burl::Identity::Root) = [] of Burl::Identity::Root,
                            keys : String = KnownHostKeys.path) : {Identity, KnownHosts::Verdict}
        answered = identify(base_url, code, known_hosts, keys, expect: expect)
        identity = recognized(base_url, answered, code, roots, known_hosts, keys)
        # A fingerprint a person read is compared with what the host sent.
        check_named!(base_url, code, expect, expect ? answered : identity)
        verdict = check_pin!(base_url, identity, code, known_hosts, keys, pin)
        return {identity, verdict} if verdict.unpinned? && !code.is_a?(Signed) # rule:pairedmeets
        {meet_new_key!(base_url, identity, code, roots, known_hosts, keys), verdict}
      end

      # How long a network verb waits for a connection before treating
      # the host as absent: `#send`'s and every `#get` (`/host`,
      # `/roots`). On a LAN a live host answers well under a second, so
      # five seconds is generous. Without it, a host that is off the
      # network and drops packets, rather than refusing them, held the
      # first request for the OS default of about two minutes
      # (burl-support's F3 on 21b43c18).
      CONNECT_TIMEOUT = 5.seconds

      # Nothing answered at `base_url`. Ruled by Paul, 2026-11-16 (REVIEW
      # note 1317, item 4: "Refuse at once and name the file route"):
      # nothing is queued for later. With `file`, the sentence also names
      # the route that needs no network, which F2 built: carry the file
      # and import it there. The word is "the host", not "home", because
      # Send is one gesture for any notebook (Revision 1).
      def self.unreachable_sentence(base_url : String, file : String? = nil) : String
        said = "No answer from #{base_url}: nothing was sent. The host may not be serving."
        return said unless file
        "#{said} To bring #{File.basename(file)} there without the network, copy it to " \
        "that machine and use File > Import from a copy... there."
      end

      # Send the `.burl` at `file` to a host's `POST /receive`, which
      # drains it into the host's notebook (#448). Returns the host's
      # answer.
      #
      # The body is the file's bytes with a `Content-Length`, the same
      # raw shape `curl --data-binary` posts, so the host answers in
      # JSON rather than the browser form's HTML page.
      #
      # The caller is expected to have asked `#roots` first, on this
      # same code, as `burl-backend send` does. That is where the host
      # proves its key and where an unrelated host is refused before a
      # byte moves. `/receive` itself answers no proof challenge, so
      # this call sends none.
      #
      # ## Written by hand, because a failure has to say which side of the upload it fell on
      #
      # `HTTP::Client#post` writes the whole body before it reads any
      # answer. The host refuses a wrong code, receiving switched off and
      # a file too large *before* reading the body (`Host#serve_receive`),
      # and then closes. So past the socket buffers the client's write
      # met a reset, and the host's sentence was lost in a raw
      # `IO::Error` (burl-support's F1, measured: a 4 KB body got the
      # 413, a 64 MB one a reset after 1 ms). Here the request is written
      # and the answer read as two steps, so:
      #
      # - an answer that arrived, early or not, is the host's own
      #   sentence (`Refused`), as for every network verb;
      # - nothing answering at the address is `Unreachable`: nothing
      #   was sent;
      # - the connection closing before the whole file went, with no
      #   answer, is `Interrupted`: the host cannot have merged a file
      #   it never received whole;
      # - the connection closing after the whole file went, with no
      #   answer, is `Dropped`, and it says the host **may** have
      #   merged it. "Went" means the kernel took every byte, not that
      #   the host read them (burl-support's G2), so the sentence says
      #   the file was sent, never that it was received. A drain that
      #   committed and then lost its answer looks exactly like this, so
      #   it must never say "nothing was sent".
      #
      # `progress`, when given, is called with `{bytes read off the file
      # so far, its size}` once per buffer the request copies to the
      # socket. A read is counted before the kernel takes it, so the last
      # call can come a buffer ahead of the wire; the panel's
      # "sending n of total" accepts that, and nothing reads it as
      # "received" (plan 412 F3-P2).
      def self.send(base_url : String, code : Credential, file : String,
                    progress : Proc(Int64, Int64, Nil)? = nil, proved : Identity? = nil) : Sent
        size = File.size(file)
        body_sha256 = code.is_a?(Signed) ? file_sha256(file) : SignedRequest::EMPTY_BODY
        target = at(base_url, Host::RECEIVE_ROUTE)
        headers, expected = headers(base_url, code, "POST", target, expected_at(base_url, code, proved),
          body_sha256: body_sha256, content_length: size)
        addressed!(headers, base_url)
        headers["Content-Type"] = "application/octet-stream"
        headers["Content-Length"] = size.to_s
        ask_keepalive(headers)
        nonce = ask_proof(headers, proved)

        # Writes are bound here: a stalled upload is `Interrupted`. The wait
        # for the host's answer is the merge, which has no sane fixed limit,
        # so reads are bound only once the host has shown it keeps alive
        # (`limit_after_first_byte`).
        response = begin
          dialed(base_url, expected) do |socket|
            whole = begin
              File.open(file, "rb") do |file_io|
                body = progress ? CountingReader.new(file_io, size, progress) : file_io
                HTTP::Request.new("POST", target, headers, body).to_io(socket)
              end
              socket.flush
              true
            rescue IO::Error
              false
            end
            # Read even after a failed write: a host that refused early
            # has usually written its answer before it closed.
            answer = read_answer(socket, whole, base_url)
            answer || raise(whole ? Dropped.new(dropped_sentence(base_url)) : Interrupted.new(interrupted_sentence(base_url)))
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless settled_success?(response)

        status, _ = settled(response.status_code, response.status.description, response.headers)
        check_reply!(base_url, proved, nonce, "POST", target, status, response.headers, response.body)
        parsed = JSON.parse(response.body)
        Sent.new(
          bytes: size,
          nothing_to_do: parsed["nothing_to_do"].as_bool,
          detail: parsed["detail"]?.try(&.as_s?),
          import_id: parsed["import_id"]?.try(&.as_s?),
          conflict_count: parsed["conflict_count"]?.try(&.as_i) || 0,
          reorders_declined: parsed["reorders_declined"]?.try(&.as_i) || 0,
          changes: parsed["changes"]?.try(&.as_i?),
          merged_root: parsed["merged_root"]?.try(&.as_s?))
      end

      # What a host names. Cheap: no snapshot is taken to answer it.
      def self.roots(base_url : String, code : Credential,
                     identity : Identity? = nil) : Roots
        nonce = identity ? Random::Secure.hex(16) : nil
        response = get(base_url, "/roots", code, expected_at(base_url, code, identity), nonce)
        if identity && nonce
          verify_proof!(base_url, response, identity.key, nonce, identity.public_key, at(base_url, "/roots"))
        end
        parsed = JSON.parse(response.body)
        Roots.new(
          live: parsed["live"].as_s,
          roots: parsed["roots"].as_a.map { |row|
            Root.new(
              name: row["name"].as_s,
              hash: row["hash"].as_s,
              kind: row["kind"].as_s,
              created_at: row["created_at"].as_s)
          },
          receive: case response.headers[Host::RECEIVE_HEADER]?
          when "on"  then true
          when "off" then false
          end,
          sync_up: response.headers[Host::SYNC_UP_HEADER]? == "on")
      end

      # One attachment's bytes by content hash, or nil if the host holds
      # nothing under that hash (ticket #337, ADR-0038).
      #
      # **Nothing here checks the digest, and that is deliberate.** The
      # hash these bytes are named by is the handle in the caller's own
      # `files` row, so the check belongs where the write is --
      # `Attachments#fill!` raises `DigestMismatch` before it opens a
      # write window, which is the one door bytes can enter a database
      # through. A second check here would be a check somebody could
      # later be tempted to call sufficient.
      #
      # A 404 is an answer rather than a failure: a light copy carried
      # between machines will meet hosts that hold some of its bytes and
      # not others, and "not this one" is a fact to report per handle. It
      # is separated from a refusal *after* the status test below so that
      # a 401 or a 429 -- neither of which carries a host proof, since
      # both are decided before the gate lets a request that far -- still
      # arrives as the host's own sentence.
      #
      # ## Resumable, and the partial needs less than `#fetch`'s does
      #
      # (#345.) `spool` is a directory to park `<hash>.part` in while a
      # transfer is unfinished; with no `spool` the bytes are assembled
      # in memory and an interruption loses them, which is where this
      # started.
      #
      # **The partial's name is its own validator, and that removes both
      # halves of `#fetch`'s `.meta` file.** A snapshot fetch has to
      # write down the `ETag` it was resuming against, because `/burl`
      # names a *mutable* thing and a partial spliced onto a different
      # database is a `.burl` that opens and is wrong. Here the resource
      # is its own hash: `<hash>.part` cannot be a partial of anything
      # but `<hash>`, so there is no validator to remember. And the other
      # half `.meta` carried -- the total length -- is already in the
      # caller's own `files` row, which is the one thing a stripped
      # `.burl` is guaranteed to still have (ADR-0037). Hence
      # `expected_size` as an argument rather than a file on disk.
      #
      # `If-Range` is still sent, and it is a tautology: the only ETag a
      # correct host can answer this URL with is the one already in the
      # URL. It costs a header, it is the spelling `curl -C -` and a
      # phone's URLSession already speak (phase 3), and against an
      # *incorrect* host it turns the one dangerous outcome -- a splice
      # -- into a restart.
      #
      # **A wrongly-seeded partial is not a trap this has to detect.**
      # Bytes that arrived from a host answering with somebody else's
      # file assemble into something that does not hash to `hash`, and
      # `Attachments#fill!` refuses it there, which is where ADR-0038 §4
      # says the gate lives and where it stays. `Rehydrate` throws the
      # partial away on that refusal so the next attempt is not the same
      # attempt; nothing here decides anything from a digest.
      def self.blob?(base_url : String, code : Credential, hash : String,
                     identity : Identity? = nil,
                     spool : String? = nil,
                     expected_size : Int64? = nil) : Bytes?
        partial = spool ? blob_partial_path(spool, hash) : nil
        start = 0_i64

        if partial
          owned_spool!(File.dirname(partial), partial)
          if File.exists?(partial)
            have = File.size(partial)
            # A partial at or past the length it claims to be part of is
            # not a resume point -- `#fetch`'s rule, and the same
            # answer: start again rather than ask for bytes past the end.
            start = have if have > 0 && (expected_size.nil? || have < expected_size)
          end
        end

        nonce = identity ? Random::Secure.hex(16) : nil
        route = at(base_url, "#{Host::FILE_PREFIX}#{hash}")
        request_headers, expected = headers(base_url, code, "GET", route, expected_at(base_url, code, identity), nonce)
        if start > 0
          request_headers["Range"] = "#{Host::RANGE_UNIT}=#{start}-"
          request_headers["If-Range"] = %("#{hash}")
        end

        bytes = nil.as(Bytes?)
        missing = false
        total = nil.as(Int64?)
        written = 0_i64
        interrupted = nil.as(IO::Error?)

        connected(base_url, expected) do |http|
          http.get(route, headers: request_headers) do |response|
            unless response.success? || response.status_code == 404
              detail = begin
                read_capped(response.body_io).strip
              rescue
                ""
              end
              raise refused(response.status_code, response.status.description, detail, response.headers)
            end

            # Before the body is read, for `#fetch`'s reason one step
            # earlier: a machine that cannot prove which one it is does
            # not get to hand this process any bytes at all.
            if identity && nonce
              verify_proof!(base_url, response, identity.key, nonce, identity.public_key, route)
            end

            if response.status_code == 404
              # Nothing on disk is touched. "The host has not got it
              # today" is no evidence at all about bytes it handed over
              # yesterday -- `#fetch`'s rule for a refusal, one status
              # along.
              missing = true
              next
            end

            if response.status_code == 206
              range = parse_content_range(response.headers["Content-Range"]?)
              unless range
                raise Corrupt.new(
                  "the host answered 206 with no usable Content-Range, so the bytes cannot be placed")
              end
              unless range[:first] == start
                raise Corrupt.new(
                  "asked to resume at #{start} and the host sent from #{range[:first]}")
              end
              total = range[:total]
            else
              # 200: either nothing was asked for, or the host is quite
              # correctly handing over the whole representation instead.
              # Both mean start over.
              start = 0_i64
              total = raw_length(response.headers)
            end

            if partial
              file = open_partial(partial)
              begin
                file.truncate(0) if start.zero?
                streamed, interrupted = stream_body(bounded(base_url, response.body_io, total, start, spoil: -> { partial.try { |path| File.delete?(path) }; nil }), file)
                written = start + streamed
              ensure
                file.close
              end
              bytes = File.open(partial, "rb", &.getb_to_end) unless interrupted
            else
              buffer = IO::Memory.new
              streamed, interrupted = stream_body(bounded(base_url, response.body_io, total, start, in_memory: true), buffer)
              written = streamed
              bytes = buffer.to_slice unless interrupted
            end
          end
        end

        return nil if missing

        if (length = total) && written < length
          raise Incomplete.new(
            "#{written} of #{length} bytes of #{hash[0, 12]}...; the transfer stopped early -- " \
            "#{partial ? "run the same command again to resume from #{partial}" : "nothing was parked, so it will start over"}")
        end
        if total.nil? && interrupted
          raise Incomplete.new(
            "#{written} bytes of #{hash[0, 12]}... and then #{interrupted.message}; " \
            "the host sent no length")
        end
        bytes
      end

      # Where a partly-fetched blob waits between attempts.
      #
      # Named for the bytes rather than for the attachment, because that
      # is what it is a partial *of*: two notes carrying one file, or two
      # databases re-hydrated into the same spool, are one transfer and
      # not two.
      #
      # `hash` must be 64 lowercase hex digits, the shape every content
      # hash burl mints has, and anything else raises `ArgumentError`
      # before a path is built. That keeps the partial a single file
      # directly inside `spool`. A `files` row can come from another
      # file through a drain, and nothing on that path checks the
      # digest's shape, so this method does. It is a test of the name
      # only: whether the bytes match the hash is still `#fill!`'s
      # question (ADR-0038 section 4).
      #
      # One body line, because this file is at burl-shape's 500
      # non-comment lines.
      def self.blob_partial_path(spool : String, hash : String) : String
        hash.matches?(/\A[0-9a-f]{64}\z/) ? File.join(spool, "#{hash}.part") : raise ArgumentError.new("#{hash.inspect} is not a content hash: it must be 64 lowercase hex digits")
      end

      # Throw away what is parked for `hash`, if anything. True when
      # there was something.
      def self.discard_blob_partial(spool : String, hash : String) : Bool
        path = blob_partial_path(spool, hash)
        return false unless File.exists?(path)
        File.delete(path)
        true
      end

      # How much of `hash` is already parked in `spool`, or nil.
      #
      # No length beside it, unlike `#parked`: the caller that wants "N
      # of M" holds M in its own `files` row already.
      def self.blob_parked(spool : String, hash : String) : Int64?
        path = blob_partial_path(spool, hash)
        return nil unless File.exists?(path)
        File.size(path)
      end

      # Fetch the host's snapshot to `destination`, verifying before
      # keeping.
      #
      # Written to a dot-prefixed sibling and `rename(2)`d into place, so
      # a caller watching the destination directory sees a whole `.burl`
      # or nothing -- the same discipline `Database#publish_snapshot_to`
      # holds at the other end, and for the same reason.
      #
      # **Refuses to overwrite**, like `Database#save_copy_to`: a fetched
      # database landing on top of one somebody has been editing is the
      # single worst thing this could do, and there is no undo for it.
      #
      # ## Resumption, and why the partial has a name you can predict
      #
      # ADR-0016 §7 listed "discovery, pairing, authentication, framing,
      # resumption" as the transport's cost and ADR-0034 closed every one
      # of them but the last, saying only that Range requests were "the
      # obvious place resumption goes later". This is later.
      #
      # The partial is `.<name>.part` beside the destination, which is a
      # deliberate change from the pid-and-random temporary phase 1 used:
      # a name only the process that made it can find is a name no second
      # attempt can resume from. The cost of a predictable name is that
      # two fetches to one destination would interleave, so it is held
      # under a non-blocking `flock` -- the same tool `Database` uses one
      # directory over, for the same reason and with the same failure
      # (whoever is second is refused, rather than both of them being
      # half right).
      #
      # Beside it, `.<name>.part.meta` holds the `ETag` the bytes came
      # from and the length they are part of. **Both are needed and
      # neither is redundant.** Without the ETag a resume cannot say
      # "only if this is still the same file", and a host whose database
      # moved between attempts would splice two `.burl`s into one that
      # opens, has a plausible header, and is silently wrong. Without the
      # length there is no "N of M" to print and no way to notice a
      # partial that has already overrun.
      #
      # A partial with no meta is not resumed -- it is started over. That
      # is the conservative direction of the same rule.
      # `progress`, when given, is called with `{bytes on disk, total}`
      # as the body streams -- the bytes already parked by a resumed
      # fetch included, so it counts toward the same total the header
      # names rather than restarting at zero. `total` is nil when the
      # host sent no length. Optional, and the CLI passes nothing: see
      # `#stream_body` for why a raising hook cannot take the transfer
      # down with it.
      def self.fetch(base_url : String, code : Credential, destination : String,
                     resume : Bool = true, identity : Identity? = nil,
                     progress : Proc(Int64, Int64?, Nil)? = nil, gzip : Bool = WireSetting.enabled?) : Fetched
        refuse_existing!(destination)

        partial = partial_path(destination)
        meta_path = meta_path_for(destination)
        owned_pull_dir!(pull_dir_for(destination))
        start = 0_i64
        validator = nil.as(String?)

        if resume && File.exists?(partial) && (meta = read_meta(meta_path))
          have = File.size(partial)
          # A partial at or past the length it claims to be part of is
          # not a resume point: either the meta is stale or the last
          # attempt overran, and both are answered by starting again
          # rather than by asking for bytes past the end.
          if have > 0 && have < meta[:length]
            start = have
            validator = meta[:etag]
          end
        end

        digest = Digest::SHA256.new
        streamed = 0_i64
        total = nil.as(Int64?)
        claimed_digest = nil.as(String?)
        resumed_from = 0_i64
        interrupted = nil.as(IO::Error?)

        nonce = identity ? Random::Secure.hex(16) : nil
        route = at(base_url, "/burl")
        request_headers, expected = headers(base_url, code, "GET", route, expected_at(base_url, code, identity), nonce)
        ask_gzip(request_headers, gzip)
        if start > 0 && (tag = validator)
          request_headers["Range"] = "#{Host::RANGE_UNIT}=#{start}-"
          request_headers["If-Range"] = tag
        end

        connected(base_url, expected) do |http|
          http.get(route, headers: request_headers) do |response|
            unless response.success?
              # A streamed response has no `body`, so the host's own
              # sentence has to be read off the socket here rather than
              # by `.refusal`. Nothing on disk is touched: a refusal
              # leaves a partial from an earlier attempt exactly where it
              # was, because "the host said no" is no evidence at all
              # about bytes it handed over yesterday.
              detail = begin
                read_capped(response.body_io).strip
              rescue
                ""
              end
              raise refused(response.status_code, response.status.description, detail, response.headers)
            end

            # Before a byte is written, so a host that cannot prove
            # itself never gets to put anything on this disk at all.
            if identity && nonce
              verify_proof!(base_url, response, identity.key, nonce, identity.public_key, route)
            end

            claimed_digest = response.headers[Host::DIGEST_HEADER]?
            if response.status_code == 206
              range = parse_content_range(response.headers["Content-Range"]?)
              unless range
                raise Corrupt.new(
                  "the host answered 206 with no usable Content-Range, so the bytes cannot be placed")
              end
              unless range[:first] == start
                raise Corrupt.new(
                  "asked to resume at #{start} and the host sent from #{range[:first]}")
              end
              total = range[:total]
              resumed_from = start
            else
              # 200: either nothing was asked for, or `If-Range` did not
              # match and the host is quite correctly handing over the
              # whole representation instead. Both mean start over.
              start = 0_i64
              total = raw_length(response.headers)
            end

            file = open_partial(partial)
            begin
              if start.zero?
                file.truncate(0)
              else
                # Re-hash what is already on disk, so the digest at the
                # end covers the *assembled* file rather than the part
                # that happened to arrive this time. Without this a
                # resumed fetch would verify a suffix and keep a whole
                # file nobody checked.
                rehash_prefix(file, digest)
              end

              # Written before the stream rather than after it, because
              # the case it exists for is the one where the stream does
              # not finish.
              if (length = total) && (tag = response.headers["ETag"]?)
                write_meta(meta_path, tag, length)
              end

              streamed, interrupted = stream_body(bounded(base_url, response.body_io, total, start, spoil: -> { discard(partial, meta_path) }), file, digest,
                progress.try { |hook| ->(so_far : Int64) { hook.call(start + so_far, total); nil } })
            ensure
              file.close
            end
          end
        end

        written = start + streamed
        expected_length = total

        if (length = expected_length) && written < length
          # Kept, and named as resumable in the sentence itself. This is
          # the branch phase 1 called `Corrupt` and cut short.
          raise Incomplete.new(
            "#{written} of #{length} bytes; the transfer stopped early -- " \
            "run the same fetch again to resume from #{partial}")
        end
        if expected_length.nil? && interrupted
          # No `Content-Length` to measure against, so the interruption
          # itself is the only evidence there is. Kept for the same
          # reason, and the sentence has to carry the underlying error
          # because nothing else here knows what went wrong.
          raise Incomplete.new(
            "#{written} bytes and then #{interrupted.message}; the host sent no length, " \
            "so run the same fetch again to resume from #{partial}")
        end
        if (length = expected_length) && written > length
          discard(partial, meta_path)
          raise Corrupt.new(
            "received #{written} bytes for a #{length} byte file; the partial was discarded")
        end

        expected = claimed_digest
        unless expected
          discard(partial, meta_path)
          raise Corrupt.new("the host sent no #{Host::DIGEST_HEADER}, so the bytes cannot be checked")
        end
        actual = digest.final.hexstring
        unless actual == expected
          # **Discarded, not kept.** A partial whose assembled bytes hash
          # wrong can never be resumed into a right answer, so keeping it
          # would make every subsequent attempt fail in exactly the same
          # way while looking like a network problem.
          discard(partial, meta_path)
          raise Corrupt.new(
            "sha256 #{actual[0, 12]}... does not match the #{expected[0, 12]}... " \
            "the host claimed; the partial was discarded")
        end

        begin
          unaccept!(partial)
        rescue ex : Corrupt
          discard(partial, meta_path)
          raise ex
        end
        # Asked again, because the whole transfer happened in between and
        # the first check is only as fresh as the moment it was made.
        refuse_existing!(destination)
        File.rename(partial, destination)
        File.delete(meta_path) if File.exists?(meta_path)
        Dir.delete(pull_dir_for(destination)) rescue nil
        Fetched.new(destination, written, resumed_from, actual)
      end

      # Throw away a partial and its meta. Only ever called for bytes
      # that are *wrong*; an interrupted transfer keeps both.
      def self.discard(partial : String, meta : String) : Nil
        File.delete(partial) if File.exists?(partial)
        File.delete(meta) if File.exists?(meta)
      end

      # Throw away whatever is parked for `destination`, so a caller can
      # start over on purpose. The verb behind `fetch --restart`.
      def self.discard_partial(destination : String) : Bool
        partial = partial_path(destination)
        existed = File.exists?(partial)
        discard(partial, meta_path_for(destination))
        Dir.delete(pull_dir_for(destination)) rescue nil
        existed
      end

      # How much of `destination` is already on disk, and out of how
      # much. `nil` when there is nothing parked.
      def self.parked(destination : String) : NamedTuple(have: Int64, length: Int64)?
        partial = partial_path(destination)
        return nil unless File.exists?(partial)
        meta = read_meta(meta_path_for(destination))
        return nil unless meta
        {have: File.size(partial), length: meta[:length]}
      end

      def self.partial_path(destination : String) : String
        File.join(pull_dir_for(destination), "snapshot.part")
      end

      def self.meta_path_for(destination : String) : String
        "#{partial_path(destination)}.meta"
      end

      # Any name at the destination is refused, a link included: a link that
      # names nothing yet would otherwise pass, and the final move would then
      # replace it, or fail on it in a sticky directory after the whole download.
      private def self.refuse_existing!(destination : String) : Nil
        return unless File.info?(destination, follow_symlinks: false)
        raise Refused.new("#{destination} already exists; fetch somewhere else")
      end

      private def self.write_meta(path : String, etag : String, length : Int64) : Nil
        File.write(path, {"etag" => etag, "length" => length}.to_json, perm: PARTIAL_MODE)
      rescue File::Error | IO::Error
        # An unwritable directory is not a reason to refuse a transfer
        # that is otherwise about to succeed -- the same call `DeviceId`
        # makes about its config file. The cost is that this fetch is not
        # resumable, which is exactly the state everything was in before
        # this method existed.
      end

      private def self.read_meta(path : String) : NamedTuple(etag: String, length: Int64)?
        return nil unless File.exists?(path)
        parsed = JSON.parse(File.read(path))
        etag = parsed["etag"]?.try(&.as_s?)
        length = parsed["length"]?.try(&.as_i64?)
        return nil unless etag && length
        {etag: etag, length: length}
      rescue JSON::ParseException | File::Error | IO::Error
        nil
      end

      # How much of a body is held in memory at once while it is written
      # somewhere else. Nothing depends on the value.
      STREAM_BYTES = 64 * 1024

      # Feed everything already in `file` to `digest`, so a digest taken
      # at the end covers the assembled file rather than the piece that
      # arrived last.
      private def self.rehash_prefix(file : File, digest : Digest::SHA256) : Nil
        file.rewind
        buffer = Bytes.new(STREAM_BYTES)
        while (read = file.read(buffer)) > 0
          digest.update(buffer[0, read])
        end
      end

      # Copy a response body into `sink`, reporting how much arrived and
      # what stopped it.
      #
      # **The interruption is returned rather than raised**, which is the
      # whole of resumption's safety rule and the reason this is one
      # method rather than two. A dropped connection, or a body that
      # stopped before its `Content-Length` said it would, leaves bytes
      # that are *right as far as they go*: the caller keeps them and
      # decides, from the length it was promised, whether to call that a
      # resumable stop or a finished transfer.
      #
      # **Measured rather than assumed**: Crystal's fixed-length body
      # reader raises `IO::EOFError` on a short body rather than
      # returning a short read, so a truncated transfer arrives here as
      # an exception and never as a loop that simply ends.
      # `progress` is called with the bytes written **so far by this
      # call**, once per buffer, and is optional (#434).
      #
      # It exists because `burl-ui` has to draw a footer while a 63 MB
      # snapshot arrives, and nothing here could say how far along it
      # was: this method streamed to completion and returned. The CLI
      # passes nothing and is unchanged.
      #
      # **A raising callback must not take the transfer down**, which is
      # why it is wrapped rather than called plainly. The caller is a
      # footer counter; a fetch that has moved 40 MB is worth more than
      # a progress indicator, and the alternative -- a `rescue` around
      # this method at every call site -- would make every future caller
      # responsible for a hazard only this parameter introduces. The
      # exception is swallowed rather than reported for the same reason:
      # there is nowhere for it to go that is not louder than the thing
      # it interrupted.
      private def self.stream_body(source : IO, sink : IO,
                                   digest : Digest::SHA256? = nil,
                                   progress : Proc(Int64, Nil)? = nil) : {Int64, IO::Error?}
        streamed = 0_i64
        buffer = Bytes.new(STREAM_BYTES)
        begin
          while (read = source.read(buffer)) > 0
            slice = buffer[0, read]
            sink.write(slice)
            digest.try(&.update(slice))
            streamed += read
            if hook = progress
              begin
                hook.call(streamed)
              rescue
                # See above: a footer is not worth a transfer.
              end
            end
          end
        rescue ex : IO::Error
          return {streamed, ex}
        rescue ex : Compress::Gzip::Error | Compress::Deflate::Error
          # A gzip body that stopped short or fails its CRC reads as an
          # interrupted transfer, which the bytes already decoded resume.
          return {streamed, IO::Error.new(ex.message, cause: ex)}
        end
        {streamed, nil}
      end

      # `bytes FIRST-LAST/TOTAL`, and nothing else -- a `*` total is
      # legal on a 416 and meaningless on a 206.
      private def self.parse_content_range(header : String?)
        return nil unless header
        return nil unless header.starts_with?("#{Host::RANGE_UNIT} ")
        span, _, total_text = header[(Host::RANGE_UNIT.size + 1)..].strip.partition('/')
        first_text, _, last_text = span.partition('-')
        first = first_text.to_i64?
        last = last_text.to_i64?
        total = total_text.to_i64?
        return nil unless first && last && total
        {first: first, last: last, total: total}
      end
    end
  end
end

# After Client is defined: client_phone.cr declares an error class that
# inherits from Client::Error.
require "./client_phone"
require "./client_pair"
require "./client_new_key"
require "./client_signed"
require "./client_refused"
require "./client_wire"
require "./client_connection"
require "./client_keepalive"
require "./client_tree"
require "./client_partials"
require "./client_up"
require "./host_key_trace"
require "./client_proof"
require "./client_code"
require "./client_unaccept"
