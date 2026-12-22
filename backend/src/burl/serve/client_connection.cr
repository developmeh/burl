require "http/client"
require "socket"
require "uri"

module Burl
  module Serve
    module Client
      # Every connection this client makes to a host is opened here (plan
      # 2622, CH2): `connected` for a request and its answer, `dialed` for a
      # caller that writes and reads the connection itself. No other file
      # opens one, which `serve_client_connection_spec.cr` holds.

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

      # Yields an HTTP client on a new connection to `base_url`, and closes it.
      private def self.connected(base_url : String, & : HTTP::Client -> T) : T forall T
        uri = URI.parse(base_url)
        # An address someone typed for a host behind a web server of theirs.
        return over_https(uri) { |http| yield http } if uri.scheme == "https"
        dialed(uri) do |socket|
          # A request's lines go out together: the client flushes at its end.
          socket.sync = false
          yield OneConnection.new(socket, uri.host || "", uri.port || DEFAULT_HTTP_PORT)
        end
      end

      private def self.over_https(uri : URI, & : HTTP::Client -> T) : T forall T
        HTTP::Client.new(uri) do |http|
          http.connect_timeout = CONNECT_TIMEOUT
          bound(http)
          yield http
        end
      end

      # Yields a new connection to `uri`'s host, and closes it. The limits
      # are the connection's own: `HTTP::Client` ignores the ones it is given
      # when it is handed a connection. They bind the wait for the
      # connection, and each read and write after it.
      private def self.dialed(uri : URI, & : TCPSocket -> T) : T forall T
        host = uri.host || raise Error.new("#{uri} names no host")
        socket = TCPSocket.new(uri.hostname || host, uri.port || DEFAULT_HTTP_PORT, connect_timeout: CONNECT_TIMEOUT)
        begin
          socket.read_timeout = idle_timeout
          socket.write_timeout = idle_timeout
          yield socket
        ensure
          # A request cut off partway is flushed again here, onto a connection
          # that is gone: what the caller is told is the first failure.
          begin
            socket.close
          rescue IO::Error
          end
        end
      end

      DEFAULT_HTTP_PORT = 80
    end
  end
end
