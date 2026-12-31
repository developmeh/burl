require "./sign_ins"

module Burl
  module Serve
    class Host
      @sign_ins : SignIns? = nil

      # A router notebook's sign-ins (plan 2583, PF4): only a host whose gate
      # is on demand has them. Nil on burl-ui's own Serve and on `burl-backend
      # serve`, where a code signs in at once and the sign-in ends when the
      # code stops showing (`Gate#mint_session`).
      def sign_ins : SignIns?
        return nil unless @router && @gate.on_demand?
        @sign_ins ||= SignIns.new(@gate.clock, @gate.session_idle)
      end

      SIGN_IN_ENDED    = "Sign-in ended on the router."
      SIGN_IN_REJECTED = "Sign-in rejected"
      SIGN_IN_EXPIRED  = "Sign-in expired"
      SIGN_IN_FULL     = "too many sign-ins are waiting; try again in a few minutes"

      # Whether the session cookie `token` may read: always, where there are
      # no sign-ins; on a router, only once it was allowed.
      private def sign_in_allowed?(token : String) : Bool
        sign_ins.try(&.allowed?(token.partition('.')[0])) != false
      end

      # The sign-in state behind this request's cookie, on a router, when
      # the gate still honors the cookie but its sign-in is not allowed:
      # waiting, rejected, expired or signed out. Nil otherwise.
      private def sign_in_state(context : HTTP::Server::Context) : SignIns::State?
        list = sign_ins || return nil
        name = self.class.session_cookie_name(@mount)
        (context.request.headers.get?("Cookie") || [] of String).each do |header|
          HTTP::Cookie::Parser.parse_cookies(header) do |cookie|
            next unless cookie.name == name
            state = list.state(cookie.value.partition('.')[0])
            return state if state && !state.allowed? && @gate.valid_session?(cookie.value, peer_of(context), quiet: true)
          end
        end
        nil
      end

      # `GET /` for a cookie whose sign-in is not allowed: the waiting page,
      # or the code form with why the sign-in ended.
      private def serve_sign_in_state(context : HTTP::Server::Context, state : SignIns::State) : Nil
        context.response.content_type = "text/html; charset=utf-8"
        context.response.headers["Cache-Control"] = "no-store"
        if state.waiting?
          entry = sign_in_entry(context)
          context.response.print(Web.sign_in_waiting_page(mount_name, System.hostname, entry.try(&.words) || "", @mount))
          log("200 / (sign-in waiting)")
          return
        end
        message = case state
                  when .rejected? then SIGN_IN_REJECTED
                  when .expired?  then SIGN_IN_EXPIRED
                  else                 SIGN_IN_ENDED
                  end
        context.response.print(Web.login_page(message, @mount))
        log("200 / (sign-in #{state.to_s.downcase})")
      end

      # `POST /session` with a right code on a router: the cookie is minted
      # as anywhere, and its sign-in waits for Allow.
      private def serve_sign_in_wait(context : HTTP::Server::Context, list : SignIns, let_in : Int32) : Nil
        code_still_open!(context)
        token = @gate.mint_session(passing: @person_pairing, from: peer_of(context), outlasts: true, let_in: let_in)
        address = context.request.remote_address.try(&.to_s) || ""
        entry = list.wait!(token.partition('.')[0], address) || return refuse_sign_in_full(context)
        context.burl_code_use.try(&.did!(CodeUses::Kind::AskedToSignIn))
        context.response.cookies << session_cookie(token)
        context.response.content_type = "text/html; charset=utf-8"
        context.response.headers["Cache-Control"] = "no-store"
        context.response.print(Web.sign_in_waiting_page(mount_name, System.hostname, entry.words, @mount))
        log("200 /session -> sign-in #{entry.id} waits for Allow")
      end

      private def refuse_sign_in_full(context : HTTP::Server::Context) : Nil
        @gate.decided("sign_in_full")
        serve_session_refusal(context, 429, SIGN_IN_FULL)
      end

      private def sign_in_entry(context : HTTP::Server::Context) : SignIns::Entry?
        list = sign_ins || return nil
        name = self.class.session_cookie_name(@mount)
        (context.request.headers.get?("Cookie") || [] of String).each do |header|
          HTTP::Cookie::Parser.parse_cookies(header) do |cookie|
            next unless cookie.name == name
            entry = list.entry_for(cookie.value.partition('.')[0])
            return entry if entry
          end
        end
        nil
      end

      # The notebook as its address names it: `recipes` for `/n/recipes`.
      private def mount_name : String
        @mount.empty? ? File.basename(@database.path, ".burl") : @mount.split('/').last
      end

      # `POST /session`: the one route on this server that is not `GET`,
      # and the one thing it is careful never to be despite that --
      # `ROUTES`'s own comment says why this is an exception to §5
      # rather than a relaxation of it. A code signs in one browser and is
      # not taken again (`Gate#admit`'s `use_up`), and the sign-in works
      # from the address it was made from.
      private def serve_session_exchange(context : HTTP::Server::Context) : Nil
        form = read_session_form(context) || return serve_session_refusal(context, 413, "that form is too large")
        code = HTTP::Params.parse(form)["code"]?
        let_in = @gate.access_number

        case serve_code_verdict(code, use_up: true)
        in Gate::Verdict::Throttled
          serve_session_refusal(context, 429, "too many attempts for this code; wait for it to change")
        in Gate::Verdict::Denied
          serve_session_refusal(context, 401, "wrong code")
        in Gate::Verdict::NotShowing
          code_asked!(context)
          context.response.headers[CODE_STATE_HEADER] = CODE_NOT_SHOWING
          serve_session_refusal(context, 401, not_showing_sentence)
        in Gate::Verdict::Admitted
          by_code!(context, let_in)
          if list = sign_ins
            return serve_sign_in_wait(context, list, let_in)
          end
          code_did!(context, Web::SESSION_ROUTE)
          context.response.cookies << session_cookie(@gate.mint_session(passing: @person_pairing, from: peer_of(context), let_in: let_in))
          context.response.status_code = 303
          context.response.headers["Location"] = "#{@mount}/"
          log("303 /session -> cookie minted")
        end
      end
    end
  end
end
