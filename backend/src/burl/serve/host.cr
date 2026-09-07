require "http/server"
require "json"
require "digest/sha256"
require "random/secure"
require "../database"
require "./blobs"
require "./gate"
require "./host_key"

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
      # Every path this server answers. Anything else is a 404, including
      # `/`.
      #
      # The fourth entry is a shape rather than a literal, because the
      # resource it names *is* its hash and there is one per attachment.
      # It is written the way the sentence a 404 prints wants to read,
      # and the spec that asserts this table asserts the shape -- what
      # that assertion is for is that a verb which resolved, drained or
      # uploaded would have to be typed into this array by somebody
      # (#149, ADR-0034 SS5), and a `:hash` placeholder hides nothing
      # from that.
      ROUTES = ["/host", "/roots", "/burl", "/file/:hash"]

      # What a by-hash request's path starts with. Split out because
      # `/file/<hash>` is matched by prefix where the other three are
      # matched whole.
      FILE_PREFIX = "/file/"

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
      getter host_key : HostKey
      getter address : Socket::IPAddress?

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
      def initialize(@database : Database,
                     @gate : Gate = Gate.new,
                     @spool : String = Dir.tempdir,
                     @log : IO? = STDERR,
                     @host_key : HostKey = HostKey.generate)
        @address = nil
        # One per server, because its tier-1 index is what stops a
        # re-hydration of N handles costing N full passes over the
        # archive; see `Blobs`.
        @blobs = Blobs.new(@database)
        @server = HTTP::Server.new { |context| handle(context) }
      end

      # Bind, and say what was bound. Port `0` asks the kernel for an
      # ephemeral one, which is what the specs use: a test that needs a
      # fixed port is a test that fails when somebody else is running one.
      def bind(address : String = DEFAULT_BIND, port : Int32 = 0) : Socket::IPAddress
        @address = @server.bind_tcp(address, port)
      end

      def listen : Nil
        @server.listen
      end

      def close : Nil
        @server.close
      end

      def base_url : String
        addr = @address
        raise "not bound yet" unless addr
        "http://#{addr.address}:#{addr.port}"
      end

      private def handle(context : HTTP::Server::Context) : Nil
        request = context.request

        unless request.method == "GET"
          return refuse(context, 405, "only GET is served")
        end

        case @gate.admit(request.headers[CODE_HEADER]?)
        in Gate::Verdict::Throttled
          # 429 rather than 401 so an honest client that mistyped three
          # times is told to wait rather than told its code is wrong. The
          # distinction costs nothing and is the difference between a
          # person retrying usefully and a person retyping the same code.
          return refuse(context, 429, "too many attempts for this code; wait for it to change")
        in Gate::Verdict::Denied
          return refuse(context, 401, "a current code is required in #{CODE_HEADER}")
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

        path = request.path
        case
        when path == "/host"                then serve_host_key(context)
        when path == "/roots"               then serve_roots(context)
        when path == "/burl"                then serve_snapshot(context)
        when path.starts_with?(FILE_PREFIX) then serve_blob(context, path[FILE_PREFIX.size..])
        else                                     refuse(context, 404, "no such route; this server answers #{ROUTES.join(", ")}")
        end
      rescue ex
        # A handler that raises past this leaks a Crystal backtrace onto
        # the wire. Say nothing useful to the caller and everything to the
        # host's own stderr.
        log("error #{ex.class}: #{ex.message}")
        refuse(context, 500, "the host could not answer that") rescue nil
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
