require "json"

module Burl
  module Serve
    # `/code` (PHONECODE): a paired phone asks home for the six digits with
    # `POST` and reads them again with `GET`. Only a signed request from a
    # linked key over burl's own connection is answered: a code, a browser's
    # sign-in and an import link are not asked.
    class Host
      CODE_ROUTE = "/code"

      CODE_VIA_WEB_SERVER = "a code is not given through a web server"

      # The key whose phone asked last, and when.
      record PhoneAsked, key : String, at : Time

      getter phone_asked : PhoneAsked? = nil
      @asked_code_at = {} of String => Time

      # When `key`'s phone last asked for a code, or nil.
      def asked_code_at(key : String) : Time?
        @asked_code_at[key]?
      end

      # "NAME asked for WHAT at HH:MM" about the phone that started the
      # showing, or, when home started it, the phone that asked last; nil when
      # no code shows, and when that phone is stopped or no longer linked.
      # NAME is the one this notebook holds for the key.
      def phone_asked_sentence(what : String) : String?
        asked = @phone_asked || return nil
        return nil unless @gate.showing?
        key = @gate.phone_starter || asked.key
        at = @asked_code_at[key]? || return nil
        home = @home_root.call || return nil
        return nil unless may_ask?(home, key)
        name = Identity.root_name(@database.db, key) || key
        "#{name} asked for #{what} at #{at.to_local.to_s("%H:%M")}"
      end

      # Ends what a stopped or ended key's phone was given (`Gate#end_phone`).
      # Asked before each request, and by whoever stops a key here.
      def end_stopped_phones : Nil
        keys = @gate.phone_keys
        return if keys.empty?
        home = @home_root.call || return
        keys.each do |key|
          @gate.end_phone(key) unless may_ask?(home, key)
        end
      end

      private def may_ask?(home : Identity::Root, key : String) : Bool
        !@stopped.call(key) && Identity::Link.linked?(@database.db, home.fingerprint, key)
      end

      private def serve_phone_code(context : HTTP::Server::Context) : Nil
        unless HomeChannel.carries?(context)
          via_web = context.request.headers.has_key?(VIA_HTTPS_HEADER)
          signed_refused(SignedRequest::SIGNATURE_HEADER, via_web ? "web_server" : "too_old")
          return refuse(context, 403, CODE_VIA_WEB_SERVER) if via_web
          return refuse(context, 426, ASKER_TOO_OLD % host_name)
        end
        signer = code_signer(context) || return
        home = @home_root.call
        return refuse(context, 409, PAIR_IDENTITY_OFF) unless home
        return refuse(context, 409, CODE_HOME_NOT_SIGNED) unless statement_for(home)
        answer_phone_code(context, signer, ask: context.request.method == "POST")
      end

      CODE_HOME_NOT_SIGNED = "this computer's key is not signed yet, so it gives no code"

      # The linked, not stopped key that signed this request, or nil once the
      # refusal is written.
      private def code_signer(context : HTTP::Server::Context) : String?
        unsigned = !context.request.headers.has_key?(SignedRequest::SIGNER_HEADER)
        if unsigned || signed_carries_body?(context)
          signed_refused(SignedRequest::SIGNATURE_HEADER, unsigned ? "unsigned" : "body")
          refuse_unlinked(context)
          return nil
        end
        verdict, signer = signed_admit(context, SignedRequest::EMPTY_BODY)
        case verdict
        in Signed::Admitted then return signer
        in Signed::Refused  then refuse_unlinked(context)
        in Signed::Stopped  then refuse_stopped(context)
        end
        nil
      end

      private def answer_phone_code(context : HTTP::Server::Context, signer : String, ask : Bool) : Nil
        given = true
        if ask
          started = !@gate.showing?
          given = @gate.phone_ask(signer)
          now = @gate.clock.call
          @phone_asked = PhoneAsked.new(signer, now)
          @asked_code_at[signer] = now
          log("asked by #{Identity.root_name(@database.db, signer) || signer}") if started && given
        end
        body = phone_code_body(signer, given)
        ReplySignature.when_asked(context, @host_key)
        context.response.content_type = "application/json"
        context.response.headers["Cache-Control"] = "no-store"
        context.response.headers[DIGEST_HEADER] = Digest::SHA256.hexdigest(body)
        context.response.print(body)
        log("200 #{CODE_ROUTE}")
      end

      private def phone_code_body(signer : String, given : Bool) : String
        showing = @gate.showing?
        {
          code:          showing ? @gate.hand!(signer) : nil,
          changes_in:    showing ? @gate.seconds_remaining : nil,
          shows_for:     @gate.showing_seconds_left,
          browser_waits: !sign_ins.nil?,
          pairing:       @pairing && !@pairing_only,
          ended:         showing ? nil : (given ? @gate.ended_why : "limit"),
        }.to_json
      end
    end
  end
end
