require "http/client"
require "json"
require "digest/sha256"
require "random/secure"
require "./host"
require "crypto/subtle"
require "uri"
require "./host_key"
require "./known_hosts"
require "./client_send"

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
      record Bearer, token : String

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
      # by any other host that answers at the address.
      record Signed, signer : Burl::Identity::Signer, host_fingerprint : String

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

        def initialize(message : String, @status : Int32? = nil, @detail : String? = nil)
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

      # Nothing answered at all: no server at that address, the machine
      # is off the network, or the connection timed out. Its own class
      # so a caller can tell "the host said no" (`Refused`) from "there
      # was no host to ask". For the second, the person's next step is
      # to carry the file, not to fix a code (REVIEW note 1317, item 4).
      class Unreachable < Error; end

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
      record Identity, key : Bytes, fingerprint : String, name : String? = nil do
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

      record Roots, live : String, roots : Array(Root) do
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
      def self.identify(base_url : String, code : Credential) : Identity
        nonce = Random::Secure.hex(16)
        response = get(base_url, "/host", code, nonce)
        parsed = JSON.parse(response.body)
        hex = parsed["key"]?.try(&.as_s?)
        raise Unverified.new("#{base_url} answered /host with no key") unless hex
        key = begin
          HostKey.from_hex(hex).key
        rescue ArgumentError
          raise Unverified.new("#{base_url} answered /host with something that is not a host key")
        end
        verify_proof!(base_url, response.headers, key, nonce)
        name = parsed["name"]?.try(&.as_s?).try(&.strip).presence
        Identity.new(key, HostKey.fingerprint_of(key), name)
      end

      # The whole SSH model in one call: learn who answered, refuse if it
      # is not who the caller named, refuse if it is not who this machine
      # pinned last time, and pin it if this is the first time.
      #
      # `expect` is a fingerprint somebody read off the host's screen. It
      # is checked **before** the pin store, so a first use with a
      # fingerprint in hand is protected even though `known_hosts` is
      # empty -- which is precisely the case SSH's own trust-on-first-use
      # cannot cover and burl's can, because burl's out-of-band channel
      # (the screen showing the code) is already part of the ritual.
      def self.authenticate(base_url : String, code : Credential,
                            expect : String? = nil,
                            known_hosts : String = KnownHosts.path) : {Identity, KnownHosts::Verdict}
        identity = identify(base_url, code)
        if expect && expect != identity.fingerprint
          raise Unverified.new(
            "#{base_url} offered #{identity.fingerprint} and you named #{expect}. " \
            "Nothing was fetched")
        end
        {identity, KnownHosts.check!(base_url, identity.fingerprint, known_hosts)}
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
                    progress : Proc(Int64, Int64, Nil)? = nil) : Sent
        size = File.size(file)
        uri = URI.parse(base_url)
        # Two spellings of one host. `hostname` is what a socket connects
        # to: an IPv6 literal without its brackets. `host` keeps them, which
        # is the form a Host header takes. Connecting with `host` failed a
        # lookup for "[::1]" and read as Unreachable from a host that had
        # just answered /roots (burl-support's G1, measured).
        host = uri.host || raise Error.new("#{base_url} names no host")
        hostname = uri.hostname || host
        port = uri.port || 80
        body_sha256 = code.is_a?(Signed) ? file_sha256(file) : SignedRequest::EMPTY_BODY
        headers = headers(base_url, code, "POST", Host::RECEIVE_ROUTE, body_sha256: body_sha256, content_length: size)
        headers["Host"] = "#{host}:#{port}"
        headers["Content-Type"] = "application/octet-stream"
        headers["Content-Length"] = size.to_s

        socket = begin
          TCPSocket.new(hostname, port, connect_timeout: CONNECT_TIMEOUT)
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        response = begin
          whole = begin
            File.open(file, "rb") do |file_io|
              body = progress ? CountingReader.new(file_io, size, progress) : file_io
              HTTP::Request.new("POST", Host::RECEIVE_ROUTE, headers, body).to_io(socket)
            end
            socket.flush
            true
          rescue IO::Error
            false
          end
          # Read even after a failed write: a host that refused early
          # has usually written its answer before it closed.
          answer = begin
            HTTP::Client::Response.from_io?(socket)
          rescue IO::Error
            nil
          end
          answer || raise(whole ? Dropped.new(dropped_sentence(base_url)) : Interrupted.new(interrupted_sentence(base_url)))
        ensure
          socket.close
        end
        raise refusal(response) unless response.success?

        parsed = JSON.parse(response.body)
        Sent.new(
          bytes: size,
          nothing_to_do: parsed["nothing_to_do"].as_bool,
          detail: parsed["detail"]?.try(&.as_s?),
          import_id: parsed["import_id"]?.try(&.as_s?),
          conflict_count: parsed["conflict_count"]?.try(&.as_i) || 0,
          reorders_declined: parsed["reorders_declined"]?.try(&.as_i) || 0)
      end

      def self.interrupted_sentence(base_url : String) : String
        "#{base_url} closed the connection before the whole file arrived, so nothing " \
        "was merged there. A host turns away a file too large, a wrong code or " \
        "receiving switched off this way, before reading it."
      end

      def self.dropped_sentence(base_url : String) : String
        "Sent the whole file to #{base_url}, and the connection dropped before it " \
        "answered. It may have merged it: check that notebook before sending again."
      end

      # What a host names. Cheap: no snapshot is taken to answer it.
      def self.roots(base_url : String, code : Credential,
                     identity : Identity? = nil) : Roots
        nonce = identity ? Random::Secure.hex(16) : nil
        response = get(base_url, "/roots", code, nonce)
        if identity && nonce
          verify_proof!(base_url, response.headers, identity.key, nonce)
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
          })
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
          Dir.mkdir_p(File.dirname(partial))
          if File.exists?(partial)
            have = File.size(partial)
            # A partial at or past the length it claims to be part of is
            # not a resume point -- `#fetch`'s rule, and the same
            # answer: start again rather than ask for bytes past the end.
            start = have if have > 0 && (expected_size.nil? || have < expected_size)
          end
        end

        nonce = identity ? Random::Secure.hex(16) : nil
        request_headers = headers(base_url, code, "GET", "#{Host::FILE_PREFIX}#{hash}", nonce)
        if start > 0
          request_headers["Range"] = "#{Host::RANGE_UNIT}=#{start}-"
          request_headers["If-Range"] = %("#{hash}")
        end

        uri = URI.parse(base_url)
        bytes = nil.as(Bytes?)
        missing = false
        total = nil.as(Int64?)
        written = 0_i64
        interrupted = nil.as(IO::Error?)

        HTTP::Client.new(uri) do |http|
          http.get("#{Host::FILE_PREFIX}#{hash}", headers: request_headers) do |response|
            unless response.success? || response.status_code == 404
              detail = begin
                response.body_io.gets_to_end.strip
              rescue
                ""
              end
              raise refused(response.status_code, response.status.description, detail)
            end

            # Before the body is read, for `#fetch`'s reason one step
            # earlier: a machine that cannot prove which one it is does
            # not get to hand this process any bytes at all.
            if identity && nonce
              verify_proof!(base_url, response.headers, identity.key, nonce)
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
              total = response.headers["Content-Length"]?.try(&.to_i64?)
            end

            if partial
              file = open_partial(partial)
              begin
                file.truncate(0) if start.zero?
                streamed, interrupted = stream_body(response.body_io, file)
                written = start + streamed
              ensure
                file.close
              end
              bytes = File.open(partial, "rb", &.getb_to_end) unless interrupted
            else
              buffer = IO::Memory.new
              streamed, interrupted = stream_body(response.body_io, buffer)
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
      # not two. Nothing else can collide -- a content hash is 64 hex
      # characters and every one of them came out of the request.
      def self.blob_partial_path(spool : String, hash : String) : String
        File.join(spool, "#{hash}.part")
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
                     progress : Proc(Int64, Int64?, Nil)? = nil) : Fetched
        refuse_existing!(destination)

        partial = partial_path(destination)
        meta_path = meta_path_for(destination)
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
        request_headers = headers(base_url, code, "GET", "/burl", nonce)
        if start > 0 && (tag = validator)
          request_headers["Range"] = "#{Host::RANGE_UNIT}=#{start}-"
          request_headers["If-Range"] = tag
        end

        uri = URI.parse(base_url)
        HTTP::Client.new(uri) do |http|
          http.get("/burl", headers: request_headers) do |response|
            unless response.success?
              # A streamed response has no `body`, so the host's own
              # sentence has to be read off the socket here rather than
              # by `.refusal`. Nothing on disk is touched: a refusal
              # leaves a partial from an earlier attempt exactly where it
              # was, because "the host said no" is no evidence at all
              # about bytes it handed over yesterday.
              detail = begin
                response.body_io.gets_to_end.strip
              rescue
                ""
              end
              raise refused(response.status_code, response.status.description, detail)
            end

            # Before a byte is written, so a host that cannot prove
            # itself never gets to put anything on this disk at all.
            if identity && nonce
              verify_proof!(base_url, response.headers, identity.key, nonce)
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
              total = response.headers["Content-Length"]?.try(&.to_i64?)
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

              streamed, interrupted = stream_body(response.body_io, file, digest,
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

        # Asked again, because the whole transfer happened in between and
        # the first check is only as fresh as the moment it was made.
        refuse_existing!(destination)
        File.rename(partial, destination)
        File.delete(meta_path) if File.exists?(meta_path)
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
        File.join(File.dirname(destination), ".#{File.basename(destination)}.part")
      end

      def self.meta_path_for(destination : String) : String
        "#{partial_path(destination)}.meta"
      end

      private def self.refuse_existing!(destination : String) : Nil
        return unless File.exists?(destination)
        raise Refused.new("#{destination} already exists; fetch somewhere else")
      end

      private def self.write_meta(path : String, etag : String, length : Int64) : Nil
        File.write(path, {"etag" => etag, "length" => length}.to_json)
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

      # A partial opened for appending and held against every other
      # process, or a refusal.
      #
      # `a+` rather than `r+`: the file may not exist yet, and in append
      # mode a write goes to the end whatever the read position is, which
      # is what lets the same handle re-read a prefix and then continue
      # it. The `flock` is non-blocking and `Database`'s, one directory
      # over, for the same reason and with the same failure -- whoever is
      # second is refused rather than both being half right.
      #
      # Shared by the snapshot fetch and the by-hash fetch (#345). Two
      # spellings of "hold this file" is how one of them ends up without
      # the lock.
      private def self.open_partial(path : String) : File
        file = File.open(path, "a+")
        begin
          file.flock_exclusive(blocking: false)
        rescue IO::Error
          file.close
          raise Refused.new("another fetch is already writing #{path}")
        end
        file
      end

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

      # A pair request's handle on the asker (plan 411, SLICE ID1-PAIR,
      # design sections 1 and 2 on note 1556): what to poll with, and the
      # half this machine signed for home.
      record PairTicket, id : String, poll : String, home : Burl::Identity::Root, half : Bytes

      # What a poll read: `status` is waiting, refused or accepted; home's
      # half comes with accepted.
      record PairAnswer, status : String, home_half : Bytes?

      # Home's root, for today's code (`GET /pair`). Its key must have the
      # fingerprint it claims.
      def self.pair_home(base_url : String, code : String) : Burl::Identity::Root
        response = get(base_url, Host::PAIR_ROUTE, code)
        root = parse_pair_root(JSON.parse(response.body))
        raise Error.new("#{base_url} answered /pair with a key that does not have its fingerprint") unless root
        root
      end

      # Asks home to link with `signer`'s root, for today's code: signs
      # this machine's half for `home` and sends it. Nothing is written
      # here until home accepts.
      def self.pair_request(base_url : String, code : String, signer : Burl::Identity::Signer,
                            home : Burl::Identity::Root) : PairTicket
        me = signer.root
        half = begin
          signer.sign(Burl::Identity::Link.statement(me.fingerprint, home.fingerprint))
        rescue ex : Burl::Identity::SignRefused
          raise Error.new("could not sign the pair request: #{ex.message}")
        end
        body = {root: {fingerprint: me.fingerprint, public_key: Base64.strict_encode(me.public_key), name: me.name},
                half: Base64.strict_encode(half)}.to_json
        uri = URI.parse(base_url)
        response = begin
          HTTP::Client.new(uri) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            http.post(Host::PAIR_ROUTE, headers: HTTP::Headers{Host::CODE_HEADER => code, "Content-Type" => "application/json"}, body: body)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        parsed = JSON.parse(response.body)
        PairTicket.new(parsed["id"].as_s, parsed["poll"].as_s, home, half)
      end

      # One poll. An accepted answer's half must verify as home's signature
      # for this machine, or the answer is refused here.
      def self.pair_poll(base_url : String, ticket : PairTicket, me : String) : PairAnswer
        uri = URI.parse(base_url)
        response = begin
          HTTP::Client.new(uri) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            http.get("#{Host::PAIR_PREFIX}#{ticket.id}", headers: HTTP::Headers{Host::PAIR_POLL_HEADER => ticket.poll})
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        parsed = JSON.parse(response.body)
        status = parsed["status"].as_s
        return PairAnswer.new(status, nil) unless status == "accepted"
        half = Base64.decode(parsed["half"].as_s)
        statement = Burl::Identity::Link.statement(ticket.home.fingerprint, me)
        unless Burl::Identity.verify?(ticket.home.public_key, statement, half)
          raise Error.new("#{base_url} accepted, but its half is not #{ticket.home.fingerprint}'s signature for this machine")
        end
        PairAnswer.new(status, half)
      end

      # Writes a sent pair request into this machine's file: home's root,
      # this machine's root, and this machine's half, in one transaction.
      # Home then reads as pending in the Identity dialog, so a Cancel, or
      # an answer that never comes, leaves the link to complete whenever
      # home's half arrives by any route (approved frame
      # pair-client-waiting, mark 2).
      def self.record_asked!(db : DB::Database, me : Burl::Identity::Root, ticket : PairTicket) : Nil
        WriteTransaction.open(db) do |conn|
          Burl::Identity.record_root!(conn, ticket.home)
          Burl::Identity.record_root!(conn, me)
          insert_half(conn, me.fingerprint, ticket.home.fingerprint, ticket.half)
        end
      end

      # Writes home's half, from an accepted answer `#pair_poll` verified.
      # The link then reads as linked here as it already does on home.
      def self.record_accepted!(db : DB::Database, me : Burl::Identity::Root, ticket : PairTicket, home_half : Bytes) : Nil
        WriteTransaction.open(db) do |conn|
          Burl::Identity.record_root!(conn, ticket.home)
          insert_half(conn, ticket.home.fingerprint, me.fingerprint, home_half)
        end
      end

      private def self.insert_half(conn : DB::Connection, signer : String, signed : String, signature : Bytes) : Nil
        conn.exec(<<-SQL, signer, signed, signature)
          INSERT OR IGNORE INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature)
          VALUES (?, ?, ?)
          SQL
      end

      private def self.parse_pair_root(json : JSON::Any) : Burl::Identity::Root?
        fingerprint = json["fingerprint"].as_s
        key = Base64.decode(json["public_key"].as_s)
        return nil unless key.size == 32 && Burl::Identity.fingerprint(key) == fingerprint
        Burl::Identity::Root.new(fingerprint, key, json["name"].as_s, "")
      rescue KeyError | TypeCastError | Base64::Error
        nil
      end

      private def self.get(base_url : String, path : String, code : Credential,
                           nonce : String? = nil) : HTTP::Client::Response
        uri = URI.parse(base_url)
        response = HTTP::Client.new(uri) do |http|
          http.connect_timeout = CONNECT_TIMEOUT
          http.get(path, headers: headers(base_url, code, "GET", path, nonce))
        end
        raise refusal(response) unless response.success?
        response
      end

      # The headers that authenticate `method path` at `base_url`. A
      # `Signed` credential costs a round trip for the nonce and a
      # signature from the agent, per request; `body_sha256` is what a
      # signed `POST` covers, and `content_length`, when given, is signed
      # in the head signature home checks before it reads the body.
      private def self.headers(base_url : String, code : Credential, method : String, path : String,
                               nonce : String? = nil,
                               body_sha256 : String = SignedRequest::EMPTY_BODY,
                               content_length : Int64? = nil) : HTTP::Headers
        built = case code
                in Bearer then HTTP::Headers{"Authorization" => "Bearer #{code.token}"}
                in String then HTTP::Headers{Host::CODE_HEADER => code}
                in Signed then signed_headers(base_url, code, method, path, body_sha256, content_length)
                end
        built[Host::NONCE_HEADER] = nonce if nonce
        built
      end

      private def self.signed_headers(base_url : String, code : Signed, method : String, path : String,
                                      body_sha256 : String, content_length : Int64?) : HTTP::Headers
        uri = URI.parse(base_url)
        response = begin
          HTTP::Client.new(uri) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            http.get(Host::SIGNED_NONCE_ROUTE)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        signed_nonce = response.body.strip
        statement = SignedRequest.statement(method, path, body_sha256, code.host_fingerprint, signed_nonce)
        built = SignedRequest.headers(code.signer.root.fingerprint, signed(base_url, code, statement), signed_nonce)
        if length = content_length
          head = SignedRequest.head_statement(method, path, length, code.host_fingerprint, signed_nonce)
          built[SignedRequest::HEAD_SIGNATURE_HEADER] = Base64.strict_encode(signed(base_url, code, head))
        end
        built
      end

      private def self.signed(base_url : String, code : Signed, statement : Bytes) : Bytes
        code.signer.sign(statement)
      rescue ex : Burl::Identity::SignRefused
        raise Error.new("could not sign the request to #{base_url}: #{ex.message}")
      end

      # The lowercase-hex SHA-256 of the file at `path`, read in pieces.
      # A file that changes between this and the upload is refused by the
      # host, whose hash of what arrived will differ.
      private def self.file_sha256(path : String) : String
        digest = OpenSSL::Digest.new("SHA256")
        File.open(path, "rb") do |io|
          buffer = Bytes.new(64 * 1024)
          while (read = io.read(buffer)) > 0
            digest.update(buffer[0, read])
          end
        end
        digest.final.hexstring
      end

      # A missing proof and a wrong proof get **different sentences**, and
      # the difference is worth the extra line: a host that sent nothing
      # is probably an older burl or something that is not burl at all,
      # and a host that sent the wrong thing is a machine holding a
      # different key. The first is a version problem and the second is
      # the attack this exists for.
      private def self.verify_proof!(base_url : String, headers : HTTP::Headers,
                                     key : Bytes, nonce : String) : Nil
        offered = headers[Host::PROOF_HEADER]?
        unless offered
          raise Unverified.new(
            "#{base_url} sent no #{Host::PROOF_HEADER}, so it did not prove which machine it is")
        end
        expected = HostKey.proof_with(key, nonce)
        # Constant time for the same reason `Totp.valid?` is: the value
        # being compared is derived from a secret, and there is no reason
        # to leak how much of it was right.
        return if Crypto::Subtle.constant_time_compare(expected, offered)
        raise Unverified.new(
          "#{base_url} answered with a host proof that does not match its key; " \
          "something between you and it is answering")
      end

      private def self.refusal(response : HTTP::Client::Response) : Refused
        refused(response.status_code, response.status.description, response.body?.try(&.strip) || "")
      end

      # The host's own sentence, not a status code translated back into
      # one. `Host#refuse` writes plain text for exactly this reason: the
      # message a person needs ("wait for it to change") is a thing only
      # the host knows.
      private def self.refused(status_code : Int32, description : String?, detail : String) : Refused
        said = detail.empty? ? (description || "") : detail
        Refused.new("the host answered #{status_code}: #{said}", status_code, said)
      end
    end
  end
end

# After Client is defined: client_phone.cr declares an error class that
# inherits from Client::Error.
require "./client_phone"
