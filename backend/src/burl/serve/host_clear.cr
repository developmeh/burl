module Burl
  module Serve
    # What a host answers on a connection that is not the channel (plan 2622,
    # CH8): the pages a browser opens, and nothing one burl asks another.
    class Host
      # Said by an asker whose person reached this host at an `https://`
      # address, so through a web server that passes the request on
      # unencrypted. Anyone can send it, and it proves and protects nothing.
      # It only lets an asker that has not updated, which never sends it, be
      # told so. Whether a request is let in is decided by the address the
      # connection comes from (`#own_web_server?`).
      VIA_HTTPS_HEADER = "X-Burl-Via-Https"

      # The headers only a burl sends.
      BURL_HEADERS = {CODE_HEADER, SignedRequest::SIGNER_HEADER, PAIR_POLL_HEADER}

      # What a browser asks for: the code form or the notebook's page, the
      # sign-in, the import link, the download and the upload.
      BROWSER_ROUTES = { {"GET", "/"}, {"POST", Web::SESSION_ROUTE}, {"GET", Web::IMPORT_LINK_ROUTE},
                        {"GET", "/burl"}, {"POST", RECEIVE_ROUTE} }

      # 426's body, in Paul's words.
      ASKER_TOO_OLD = "Your burl is too old for %s. Update it, then try again."

      # Whether a request that came unencrypted was turned away here, its
      # answer written. A code or an import link's token that came with it
      # is used up, because whoever was on the way could read it. The one span
      # is the turning away: nothing of what was carried or whether it was
      # right.
      private def turned_away_in_clear?(context : HTTP::Server::Context, path : String) : Bool
        return false if HomeChannel.carries?(context) || own_web_server?(context) # rule:clearaway
        return false unless asked_by_a_burl?(context, path)
        context.request.headers[CODE_HEADER]?.try { |code| serve_code_verdict(code, use_up: true, quiet: true) } # rule:clearcode
        bearer_token(context).try { |token| @import_tokens.spend?(token) }
        signed_refused(SignedRequest::SIGNATURE_HEADER, "too_old")
        refuse(context, 426, ASKER_TOO_OLD % host_name)
        true
      end

      # Whether a request is one that only a burl makes: by what it carries,
      # or by its route. Every route in `ROUTES` that is not a browser's
      # counts, so a new one is turned away until it is listed there. A
      # request for no route at all gets the answer it would get anywhere.
      #
      # One question stays open to a burl: 1.84 looks for the computers it met
      # with a bare `GET /host`, whose 401 says that one is there. It carries
      # nothing. `GET /nonce` is turned away as the rest is, and by that an
      # updated asker whose handshake was lost knows that this computer has
      # updated (`Client.older_burl?`).
      private def asked_by_a_burl?(context : HTTP::Server::Context, path : String) : Bool
        request = context.request
        return true if bearer_token(context) || BURL_HEADERS.any? { |name| request.headers.has_key?(name) }
        return false unless known_route?(path) && (request.method == "GET" || request.method == "POST")
        return request.headers.has_key?("Cookie") if request.method == "GET" && path == "/host"
        !BROWSER_ROUTES.includes?({request.method, path})
      end

      # Whether an unencrypted request is one a web server on this computer
      # passed on: the connection comes from this computer itself, by its
      # loopback address, which no other computer can connect from. Another
      # address of this computer does not count, because in some containers
      # a neighbor's requests carry it.
      private def own_web_server?(context : HTTP::Server::Context) : Bool
        return false unless context.request.headers.has_key?(VIA_HTTPS_HEADER)          # rule:viahttps
        context.request.remote_address.as?(Socket::IPAddress).try(&.loopback?) || false # rule:loopbackonly
      end
    end
  end
end
