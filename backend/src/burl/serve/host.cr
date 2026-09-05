require "http/server"
require "json"
require "digest/sha256"
require "random/secure"
require "../database"
require "./gate"

module Burl
  module Serve
    # burl's first listening socket (ADR-0034, ticket #323).
    #
    # ## Two routes, both GET, and nothing that writes
    #
    #     GET /roots   the served database's `merkle_roots` set, as JSON
    #     GET /burl    a published snapshot, with its length and SHA-256
    #
    # `/roots` is not a convenience. ADR-0034 §2 makes relatedness a
    # question about root sets — two `.burl` files are reintegrable iff
    # theirs intersect on a non-trivial tree, and the newest shared tree
    # is the merge base — and that question has to be askable *before*
    # tens of megabytes move. It is also exactly what phase 2 needs to
    # choose a base, which is why it is decided here rather than bolted
    # on later.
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
      ROUTES = ["/roots", "/burl"]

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

      getter gate : Gate
      getter address : Socket::IPAddress?

      # `spool` is where a snapshot is written before it is streamed. It
      # defaults to the system temporary directory rather than beside the
      # `.burl`, because the directory holding somebody's database is not
      # a directory to drop a second copy of it into unasked.
      def initialize(@database : Database,
                     @gate : Gate = Gate.new,
                     @spool : String = Dir.tempdir,
                     @log : IO? = STDERR)
        @address = nil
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

        case request.path
        when "/roots" then serve_roots(context)
        when "/burl"  then serve_snapshot(context)
        else               refuse(context, 404, "no such route; this server answers #{ROUTES.join(" and ")}")
        end
      rescue ex
        # A handler that raises past this leaks a Crystal backtrace onto
        # the wire. Say nothing useful to the caller and everything to the
        # host's own stderr.
        log("error #{ex.class}: #{ex.message}")
        refuse(context, 500, "the host could not answer that") rescue nil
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
          file.rewind

          size = file.size
          response = context.response
          response.content_type = "application/octet-stream"
          response.content_length = size
          response.headers[DIGEST_HEADER] = digest.final.hexstring
          response.headers[ROOT_HEADER] = @database.merkle.root_hash
          response.headers["Content-Disposition"] =
            %(attachment; filename="#{File.basename(@database.path)}")
          IO.copy(file, response)
          log("200 /burl (#{size} bytes)")
        ensure
          file.close
        end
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
