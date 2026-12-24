require "http/client"
require "openssl"
require "socket"
require "uri"
require "./home_channel"
require "./known_host_keys"

module Burl
  module Serve
    module Client
      # Every connection this client makes to a host is opened here (plan
      # 2622, CH2 and CH7): `connected` for a request and its answer, `dialed`
      # for a caller that writes and reads the connection itself. No other
      # file opens one, which `serve_client_connection_spec.cr` holds.
      #
      # A connection is the channel (`HomeChannel`): TLS 1.3, answered under
      # the host's new key. `dialed` compares that key with the one expected
      # before the caller is handed the connection, so before anything is
      # sent on it. The key is the one the handshake proved. A header or a
      # body never says it.
      #
      # An `https://` address is a web server someone put in front of a host.
      # That server ends the connection, so its key is not the host's, none
      # is handed to the caller, and nothing is learned or kept from there.

      # The key a connection must be answered under, by its fingerprint, and
      # what is said when another one answers. `kept_in` is the file whose
      # line for the host a person removes to meet it again. Without one it
      # is the key that answered first in this pull, send, sync or pairing,
      # or the one a link names, and `home` is that host's name.
      struct Expected
        getter fingerprint : String

        # `refusal` is what to raise for another key, where the caller has
        # its own words for it.
        def initialize(@fingerprint, @home : String, @kept_in : String? = nil,
                       @refusal : Proc(String, Exception)? = nil)
        end

        def self.of(public_key : Bytes, home : String) : Expected
          new(HostKeyPair.fingerprint_of(public_key), home)
        end

        # Raises when `offered` is another key.
        def check!(offered : String) : Nil
          return if offered == fingerprint
          if refusal = @refusal
            raise refusal.call(offered)
          end
          if kept_in = @kept_in
            raise KnownHostKeys.changed(@home, fingerprint, offered, kept_in)
          end
          raise ReplyNotProved.new(Client.reply_not_proved(@home))
        end
      end

      # An HTTP client for the one connection it is handed. Crystal's takes a
      # connection it did not open for one left over from before, and when a
      # request on it fails, or the caller's block raises, sends the request
      # again on a new connection. It cannot open one here, and says that
      # instead of what went wrong. A request here is sent once.
      #
      # The method below is private in Crystal, so under another name this
      # would do nothing and say nothing. "send a request once" in
      # `serve_client_connection_spec.cr` is what holds it.
      private class OneConnection < HTTP::Client
        private def should_retry_request?(request, exc, reusing_connection) : Bool
          false # rule:sentonce
        end
      end

      # A TLS connection that is lost as any other is: `OpenSSL::SSL::Error`
      # is no `IO::Error`, and a lost connection is told by that class
      # everywhere here, a transfer that can be resumed among them.
      private class Wire < OpenSSL::SSL::Socket::Client
        def unbuffered_read(slice : Bytes) : Int32
          as_io_error { super }
        end

        def unbuffered_write(slice : Bytes) : Nil
          as_io_error { super }
        end

        def unbuffered_close : Nil
          as_io_error { super }
        end

        private def as_io_error(&)
          yield
        rescue ex : OpenSSL::SSL::Error
          raise IO::Error.new(ex.message, cause: ex) # rule:tlslost
        end
      end

      # Whether `base_url` names a web server in front of a host.
      def self.https?(base_url : String) : Bool
        URI.parse(base_url).scheme.try(&.downcase) == "https"
      rescue URI::Error
        false
      end

      # What a person is told before anything is sent to an `https://`
      # address, in Paul's words (REVIEW 2916), or nil at any other. `code`
      # is whether a code goes with it, not a pairing's signature.
      def self.web_server_warning(base_url : String, code : Bool, known : String = KnownHosts.path,
                                  keys : String = KnownHostKeys.path) : String?
        return nil unless https?(base_url)
        host = KnownHosts.host_of(base_url) || return nil
        passes = "The web server at #{host} can read and change what passes"
        return "#{passes}." unless code
        return "#{passes}, the code included." if kept_key(base_url, known, keys) # rule:warnkept
        "#{passes}, the code included. burl cannot check the computer behind it."
      end

      # The new key kept for the host at `base_url`, by its key line or by a
      # pin that is itself a new key, or nil.
      private def self.kept_key(base_url : String, known : String, keys : String) : Expected?
        host = KnownHosts.host_of(base_url) || return nil
        kept = KnownHostKeys.entry_for(host, known, keys).try(&.fingerprint)
        pinned = kept ? nil : KnownHosts.fingerprint_for(host, known)
        return Expected.new(kept, host, known) if kept
        Expected.new(pinned, host, known) if pinned && pinned.starts_with?(HostKeyPair::FINGERPRINT_PREFIX)
      end

      # The key a request with `code` must meet at `base_url`: that of the
      # host `proved`, and with none the key kept for the address. Only the
      # first request, `.identify`'s, is signed for whoever answers. A
      # `Signed` credential goes no further with neither, unless the name it
      # carries is itself a new key, and one with a `pairing` never does:
      # what its record keeps is compared in `.meet_new_key!`. Nil, for a
      # code where nothing is kept, takes whoever answers.
      private def self.expected_at(base_url : String, code : Credential, proved : Identity?) : Expected?
        if proved && (public_key = proved.public_key)
          return Expected.of(public_key, home_name(base_url, proved))
        end
        kept = kept_key(base_url, KnownHosts.path, KnownHostKeys.path)
        return kept unless code.is_a?(Signed)
        named = code.host_fingerprint
        if code.pairing.nil?
          return kept if kept
          return Expected.new(named, code.home_name || base_url) if named.starts_with?(HostKeyPair::FINGERPRINT_PREFIX)
        end
        raise ArgumentError.new("a signed request to #{base_url} before its host was identified") # rule:provedfirst
      end

      # The key a request of a pairing under way must meet: `answered_by`,
      # the one the computer called `name` was met under. Without one it is
      # not sent, except to an `https://` address, where no handshake shows
      # the host's key.
      private def self.met_under(base_url : String, answered_by : Bytes?, name : String) : Expected?
        return Expected.of(answered_by, name) if answered_by
        return nil if https?(base_url)
        raise ArgumentError.new("a pairing request to #{base_url} before its host was met") # rule:pairmet
      end

      # The key the first request to a host must meet, `GET /host`. A code
      # or a link is sent to no other key than the one kept for the address
      # (`rule:codekept`), and with none kept a link's own key counts. A
      # `Signed` credential may meet a new key its home's root has signed
      # for, and that signature comes in the answer: it is sent to whoever
      # answers, names that key, and `.authenticate` goes on only when the
      # root signed. A link that names no key is a host's from before the
      # channel.
      private def self.first_expected(base_url : String, code : Credential, known : String, keys : String,
                                      expect : String? = nil) : Expected?
        return named_key(base_url, code, expect) if code.is_a?(Signed)
        kept = kept_key(base_url, known, keys)
        stop_at_two_keys!(base_url, kept, expect)
        return kept || named_key(base_url, code, expect) unless code.is_a?(Bearer)
        host = KnownHosts.host_of(base_url) || base_url
        named = code.key || raise OlderHome.new(host)
        linked = Expected.new(HostKeyPair.fingerprint_of(named.hexbytes), host)
        # The key kept decides, and a link that names another stops.
        kept.try &.check!(linked.fingerprint)
        linked
      end

      # Stops before any connection where the caller names another new key
      # than the one kept for the address: no host can prove both, and a code
      # would go to the kept one first. A signed request does not come here:
      # it goes to the named key only, and a home moves to a later key its
      # root signed for.
      private def self.stop_at_two_keys!(base_url : String, kept : Expected?, expect : String?) : Nil
        return unless kept && expect && expect.starts_with?(HostKeyPair::FINGERPRINT_PREFIX)
        return if kept.fingerprint == expect # rule:twokeys
        host = KnownHosts.host_of(base_url) || base_url
        raise OtherHost.new("the host key kept for #{host} is #{kept.fingerprint} and you named #{expect}. Nothing was sent")
      end

      # The new key a caller named, as a Serve row shows it, to require of
      # the connection, so that a host without it is sent nothing. Nil with
      # none named, or with an old key's name, which no handshake shows.
      private def self.named_key(base_url : String, code : Credential, expect : String?) : Expected?
        return nil unless expect && expect.starts_with?(HostKeyPair::FINGERPRINT_PREFIX) # rule:namedfirst
        refusal = ->(offered : String) do
          OtherHost.new(other_host_sentence(base_url, code, expect, offered, expect)).as(Exception)
        end
        Expected.new(expect, KnownHosts.host_of(base_url) || base_url, refusal: refusal)
      end

      # Runs the first request, and says a host that has not updated in the
      # words for what `code` asks: a paired asker syncs.
      private def self.in_words_for(code : Credential, &)
        yield
      rescue ex : OlderHome
        raise ex unless code.is_a?(Signed)
        raise HomeNeedsUpdate.new(sync_needs_update(code.home_name || ex.computer))
      end

      # Adds what `connected` adds by itself to the headers of a request
      # written by hand: `Host`, with an IPv6 literal's brackets, the form
      # that header takes, and the mark of an `https://` address.
      private def self.addressed!(request_headers : HTTP::Headers, base_url : String) : Nil
        uri = URI.parse(base_url)
        request_headers["Host"] = "#{uri.host || raise Error.new("#{base_url} names no host")}:#{port_of(uri)}"
        request_headers[Host::VIA_HTTPS_HEADER] = "1" if https?(base_url)
      end

      # The new key a `Signed` request at an `https://` address names home
      # by, where no handshake shows one: the one kept for that address.
      private def self.kept_name(base_url : String, code : Signed) : String?
        if pairing = code.pairing
          return pairing.kept_fingerprint(base_url)
        end
        kept_key(base_url, KnownHosts.path, KnownHostKeys.path).try(&.fingerprint)
      end

      # Yields an HTTP client on a new connection to `base_url`, with the
      # public key that answered (nil at an `https://` address), and closes
      # it.
      private def self.connected(base_url : String, expected : Expected?, & : HTTP::Client, Bytes? -> T) : T forall T
        uri = URI.parse(base_url)
        dialed(base_url, expected) do |socket, answered_by|
          # A request's lines go out together: the client flushes at its end.
          socket.sync = false
          http = OneConnection.new(socket, uri.host || "", port_of(uri))
          http.before_request { |request| request.headers[Host::VIA_HTTPS_HEADER] = "1" } if https?(base_url)
          yield http, answered_by
        end
      end

      # Yields a new connection to the host at `base_url`, with the public
      # key that answered, and closes it. Another key than `expected` raises
      # first, and nothing has been sent then. The limits are the
      # connection's own: `HTTP::Client` ignores the ones it is given when it
      # is handed a connection. They bind the wait for the connection, and
      # each read and write after it, the handshake's among them.
      private def self.dialed(base_url : String, expected : Expected?, & : Wire, Bytes? -> T) : T forall T
        uri = URI.parse(base_url)
        web_server = https?(base_url)
        tcp = tcp_to(uri, idle_timeout)
        socket = web_server ? web_server_wire(uri, tcp) : channel_wire(uri, tcp)
        begin
          answered_by = web_server ? nil : HomeChannel.key_of(socket)
          raise Unreachable.new(unreachable_sentence(base_url)) unless answered_by || web_server
          expected.try &.check!(HostKeyPair.fingerprint_of(answered_by)) if answered_by # rule:keyfirst
          yield socket, answered_by
        ensure
          # A request cut off partway is flushed again here, onto a connection
          # that is gone: what the caller is told is the first failure.
          begin
            socket.close
          rescue IO::Error
          end
        end
      end

      private def self.get(base_url : String, path : String, code : Credential, expected : Expected?,
                           nonce : String? = nil) : HTTP::Client::Response
        asked(base_url, path, code, expected, nonce)[0]
      end

      # `.get`, with the public key that answered it.
      private def self.asked(base_url : String, path : String, code : Credential, expected : Expected?,
                             nonce : String? = nil) : {HTTP::Client::Response, Bytes?}
        target = at(base_url, path)
        # Before the connection: a signed request asks for its nonce on one of its own.
        headers, expected = headers(base_url, code, "GET", target, expected, nonce)
        response, answered_by = silent_is_unreachable(base_url) do
          connected(base_url, expected) do |http, key|
            {get_capped(http, target, headers), key}
          end
        end
        raise refusal(response) unless response.success?
        {response, answered_by}
      end

      private def self.tcp_to(uri : URI, silence : Time::Span) : TCPSocket
        host = uri.hostname || raise Error.new("#{uri} names no host")
        tcp = TCPSocket.new(host, port_of(uri), connect_timeout: CONNECT_TIMEOUT)
        tcp.read_timeout = silence
        tcp.write_timeout = silence
        # The handshake's end and the request are two small writes: without
        # this the second waits some 40 ms for the first to be acknowledged.
        tcp.tcp_nodelay = true
        tcp
      end

      # The channel on `tcp`. A host that does not answer on it has not
      # updated, when it says it is one (`.older_burl?`), and otherwise is
      # no host that answers. Nothing was sent to either.
      private def self.channel_wire(uri : URI, tcp : TCPSocket) : Wire
        Wire.new(tcp, HomeChannel.client_context, sync_close: true)
      rescue ex : IO::TimeoutError
        tcp.close
        raise ex
      rescue OpenSSL::Error | IO::Error
        tcp.close
        raise OlderHome.new(uri.hostname || uri.to_s) if older_burl?(uri)
        raise Unreachable.new(unreachable_sentence(uri.to_s))
      end

      private def self.web_server_wire(uri : URI, tcp : TCPSocket) : Wire
        Wire.new(tcp, OpenSSL::SSL::Context::Client.new, sync_close: true, hostname: uri.hostname.try(&.rchop('.')))
      rescue ex
        tcp.close
        raise ex
      end

      # Whether an older burl answers at `uri`: the one question asked with
      # no channel. It carries no code, signature or name, and its answer
      # only picks a sentence, so any failure is a no. An updated burl turns
      # it away (`Host#turned_away_in_clear?`), so a handshake that a bad
      # network cut is never told as a computer to update.
      private def self.older_burl?(uri : URI) : Bool
        tcp = tcp_to(uri, CONNECT_TIMEOUT)
        begin
          answer = get_capped(OneConnection.new(tcp, uri.host || "", port_of(uri)),
            "#{uri.path.rstrip('/')}#{Host::SIGNED_NONCE_ROUTE}", HTTP::Headers.new)
          answer.success? && answer.body.strip.matches?(/\A[0-9a-f]{32}\z/)
        ensure
          tcp.close
        end
      rescue Exception
        # Crystal's client raises a plain Exception for an answer that is no HTTP.
        false
      end

      private def self.port_of(uri : URI) : Int32
        uri.port || (uri.scheme.try(&.downcase) == "https" ? DEFAULT_HTTPS_PORT : DEFAULT_HTTP_PORT)
      end

      DEFAULT_HTTP_PORT  =  80
      DEFAULT_HTTPS_PORT = 443
    end
  end
end
