require "./code_uses"
require "./host_keepalive"

module Burl
  module Serve
    class Host
      # What was done here with a code. Whoever makes the host may give it
      # one that outlives it: the router serves a notebook again with a new
      # host when its settings change, and Serve can be stopped and started.
      property code_uses : CodeUses = CodeUses.new

      # What each route is called in `CodeUses`, once a code has let a request
      # in and the route has done its work: nil where being let in is all
      # there is to say. `serve_code_uses_spec.cr` reads it, and fails for a
      # route in `ROUTES` that is not here.
      CODE_USE_OF = {
        "/burl"            => CodeUses::Kind::Fetched,
        SYNC_TREE_ROUTE    => CodeUses::Kind::Fetched,
        RECEIVE_ROUTE      => CodeUses::Kind::Sent,
        SYNC_UP_ROUTE      => CodeUses::Kind::Sent,
        FORK_ROUTE         => CodeUses::Kind::FetchedPart,
        SYNC_ROUTE         => CodeUses::Kind::FetchedPart,
        "/file/:hash"      => CodeUses::Kind::FetchedPart,
        "/titles"          => CodeUses::Kind::FetchedPart,
        PAIR_ROUTE         => CodeUses::Kind::AskedToLink,
        "/host"            => nil,
        "/roots"           => nil,
        "/fresh"           => nil,
        "/import-link"     => nil,
        SYNC_ACK_ROUTE     => nil,
        SYNC_UP_FILE_ROUTE => nil,
        Web::SESSION_ROUTE => CodeUses::Kind::SignedIn,
      } of String => CodeUses::Kind?

      # The routes a code opens nothing on: the page anybody gets, the number
      # a signature needs, a waiting request's own secret, and the one that
      # takes a signature only.
      NO_CODE_ROUTES = {"/", SIGNED_NONCE_ROUTE, "/pair/:id", "/code"}

      # On a router, a sign-in that was rejected or signed out is over, though
      # the gate still knows its cookie.
      def code_access_open : CodeUses::Access
        browsers = @gate.sessions_open
        if list = sign_ins
          browsers = browsers.select { |nonce| list.state(nonce).try { |state| state.waiting? || state.allowed? } }
        end
        CodeUses::Access.new(@gate.showing?, browsers.size, @import_tokens.outstanding, @code_uses.sending, @pair_requests.waiting.size)
      end

      # Ends what codes opened in this notebook: the code that shows, every
      # browser's sign-in, every link not fetched yet, every pairing
      # request that waits for Allow, and every request of theirs still being
      # answered. A computer or phone that signs its
      # requests goes on.
      #
      # The gate first, so that nothing new is let in while the rest ends. A
      # merge that has begun is finished, because half of one is worse.
      def end_code_access! : Nil
        @gate.end_access!        # rule:endfirst
        sign_ins.try(&.end_all!) # rule:endsignins
        @import_tokens.end_all!  # rule:endlinks
        @pair_requests.end_waiting!
        @code_uses.end_answering!
        log("access by code ended")
      end

      # A code, or a browser's sign-in or link made from one, let this
      # request in. Says so, and hangs on it what the route says next.
      # `let_in` is the gate's `#access_number` read before the gate was asked,
      # so an End access in between counts.
      private def by_code!(context : HTTP::Server::Context, let_in : Int32) : CodeUse
        context.burl_code_use || begin
          address = context.request.remote_address
          from = address.is_a?(Socket::IPAddress) ? address.address : "an unknown address"
          use = CodeUse.new(@code_uses, from, -> { @gate.access_number != let_in }, -> { @gate.decided("access_ended") })
          context.response.output = CodeUse::Output.new(context.response, context.response.output, use)
          context.burl_code_use = use
        end
      end

      # The route `context` asked for does its work now, for a code.
      private def code_did!(context : HTTP::Server::Context, route : String) : Nil
        use = context.burl_code_use || return
        CODE_USE_OF[route].try { |kind| use.did!(kind) }
      end

      # Before a merge begins: not for a code whose access has ended.
      private def code_still_open!(context : HTTP::Server::Context) : Nil
        context.burl_code_use.try(&.still_open!)
      end
    end
  end
end
