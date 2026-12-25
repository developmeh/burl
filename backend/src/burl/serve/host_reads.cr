module Burl
  module Serve
    class Host
      # Three of the host's read routes, kept apart from host.cr so that file
      # stays under burl-shape's size limit: the import link (#520), the
      # signed-in home page (#448) and the root list.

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
      #
      # `?key=` is this computer's public host key in hex, for the burl that
      # opens the link to check who answers (plan 2622).
      private def serve_import_link(context : HTTP::Server::Context) : Nil
        # A `burl://import/` link names a host and port and no path, so
        # under a mount it would open the router's root, not this notebook.
        return refuse(context, 404, "a notebook served under #{@mount} has no import link; fetch it with `burl-backend fetch` or Pull in burl-ui") unless @mount.empty?
        authority = import_authority(context.request.headers["Host"]?)
        return refuse(context, 400, "no usable Host header, so there is no address to put in a link") unless authority
        code_still_open!(context)
        context.response.status_code = 302
        context.response.headers["Location"] = "burl://import/#{authority}/#{@import_tokens.mint}?key=#{@host_key.pair.public_key.hexstring}"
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
        context.response.print(Web.home_page(File.basename(@database.path), @mount))
        log("200 / (home)")
      end

      # Says this host keeps what a sent copy has only by name, on every
      # admitted `GET /roots`, and on nothing else. Only "on" counts: a
      # sender whose copy lacks contents stops at a missing or other value,
      # the opposite of `RECEIVE_HEADER`, where a missing one is unknown.
      KEEPS_FILES_HEADER = "X-Burl-Keeps-Files"

      # For a spec: a host that does not say it, as an older one.
      property? says_keeps_files : Bool = true
      # Whether a tree asked by diff is refused while a file here is listed
      # by name alone. Off stands for an older home, in specs.
      property? whole_for_unfilled : Bool = true

      private def serve_roots(context : HTTP::Server::Context, signer : String?) : Nil
        roots = SyncExchange.root_rows(@database, signer)
        context.response.content_type = "application/json"
        context.response.headers[ROOT_HEADER] = @database.merkle.root_hash
        context.response.headers[RECEIVE_HEADER] = @receive_enabled ? "on" : "off"
        # A home that drains sends by diff says so, so a sender can say what
        # it will send before it sends it (the Send panel, plan 247 item 7).
        context.response.headers[SYNC_UP_HEADER] = "on" if @sync_enabled # rule:syncupheader
        context.response.headers[KEEPS_FILES_HEADER] = "on" if says_keeps_files?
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
    end
  end
end
