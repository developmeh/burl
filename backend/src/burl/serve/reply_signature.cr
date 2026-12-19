require "http/server"
require "./host_key_pair"
require "./host_key"

module Burl
  module Serve
    # Signs a reply with home's key pair at its first write (plan 2622,
    # HK1), when the status it goes out with is known: a route sets its
    # status, a 206 or a 204 say, before it writes, and the headers leave
    # with that first write or at close. So the signature names the
    # status the asker reads, and the digest the reply declares. A
    # kept-alive reply (`Host::KeepAlive`) writes its real status and
    # headers at that same first write.
    #
    # It wraps the response's output. A reply sent through
    # `HTTP::Server::Response#respond_with_status` carries no signature:
    # that call puts the original output back. `Host#refuse` does not use
    # it.
    module ReplySignature
      # Proves and signs `context`'s reply when the request asked with a
      # nonce: the old key's proof now, the signature at the first write.
      # Called once the caller is admitted, on the GET routes and on each
      # POST route, so a reply before admission carries neither.
      def self.when_asked(context : HTTP::Server::Context, host_key : HostKey) : Nil
        nonce = context.request.headers[Host::NONCE_HEADER]? || return
        context.response.headers[Host::PROOF_HEADER] = host_key.proof(nonce)
        install(context.response, host_key.pair, context.request.method, context.request.resource, nonce)
      end

      def self.install(response : HTTP::Server::Response, pair : HostKeyPair, method : String,
                       resource : String, nonce : String) : Nil
        response.output = Output.new(response, response.output, pair, method, resource, nonce)
      end

      # The response's output, with the signature header set once, just
      # before the first bytes pass through or at close, whichever comes
      # first. A flush with nothing written writes no headers, so it only
      # passes through.
      class Output < IO
        @signed = false

        def initialize(@response : HTTP::Server::Response, @inner : IO, @pair : HostKeyPair,
                       @method : String, @resource : String, @nonce : String)
        end

        def read(slice : Bytes) : NoReturn
          raise IO::Error.new("a reply is not read")
        end

        def write(slice : Bytes) : Nil
          return if slice.empty?
          sign!
          @inner.write(slice)
        end

        def flush : Nil
          @inner.flush
        end

        def close : Nil
          return if @inner.closed?
          sign!
          @inner.close
        end

        def closed? : Bool
          @inner.closed?
        end

        private def sign! : Nil
          return if @signed
          @signed = true
          @response.headers[Host::HOST_SIGNATURE_HEADER] =
            @pair.sign_reply(@method, @resource, @response.status_code, @nonce, @response.headers[Host::DIGEST_HEADER]? || "")
        end
      end
    end
  end
end
