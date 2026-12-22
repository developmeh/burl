# The same helpers as `backend/spec/support/on_channel.cr`, which this suite's
# build does not hold. Change both.
require "http/client"
require "http/server"
require "openssl"
require "uri"

# `HTTP::Client`'s class methods for a computer that takes burl's requests on
# the channel only (plan 2622, CH8): the specs of the serving side ask with
# these. Any key is taken, and `ChannelClient` hands it back.
module OnChannel
  def self.new(uri : URI) : HTTP::Client
    host = uri.hostname.not_nil!
    HTTP::Client.new(socket(host, uri.port.not_nil!), host, uri.port.not_nil!)
  end

  def self.new(uri : URI, & : HTTP::Client -> T) : T forall T
    client = new(uri)
    begin
      yield client
    ensure
      client.close rescue nil
    end
  end

  # A connection a spec writes and reads by hand.
  def self.socket(host : String, port : Int32) : OpenSSL::SSL::Socket::Client
    tcp = TCPSocket.new(host, port)
    tcp.read_timeout = 30.seconds
    tcp.tcp_nodelay = true
    OpenSSL::SSL::Socket::Client.new(tcp, Burl::Serve::HomeChannel.client_context, sync_close: true)
  end

  # The computer at `url` as an asker that met it knows it: by the key that
  # answers there, whichever it is.
  def self.met(url : String) : Burl::Serve::Client::Identity
    uri = URI.parse(url)
    connection = socket(uri.hostname.not_nil!, uri.port.not_nil!)
    key = Burl::Serve::HomeChannel.key_of(connection).not_nil!
    connection.close rescue nil
    Burl::Serve::Client::Identity.new(nil, Burl::Serve::HostKeyPair.fingerprint_of(key), public_key: key)
  end

  def self.exec(method : String, url : String, headers : HTTP::Headers? = nil,
                body : HTTP::Client::BodyType = nil) : HTTP::Client::Response
    uri = URI.parse(url)
    new(uri) { |client| client.exec(method, uri.request_target, headers, body) }
  end

  def self.get(url : String, headers : HTTP::Headers? = nil, body : HTTP::Client::BodyType = nil) : HTTP::Client::Response
    exec("GET", url, headers, body)
  end

  def self.get(url : String, headers : HTTP::Headers? = nil, & : HTTP::Client::Response -> T) : T forall T
    uri = URI.parse(url)
    new(uri) { |client| client.get(uri.request_target, headers) { |response| yield response } }
  end

  def self.post(url : String, headers : HTTP::Headers? = nil, body : HTTP::Client::BodyType = nil) : HTTP::Client::Response
    exec("POST", url, headers, body)
  end

  def self.post(url : String, headers : HTTP::Headers? = nil, *, form : String | Hash(String, String)) : HTTP::Client::Response
    uri = URI.parse(url)
    new(uri) { |client| client.post(uri.request_target, headers, form: form) }
  end
end

# Computers a spec makes up. `on_channel` answers as an updated one does, on
# the channel, under `pair`. `older` is one from before the channel: it
# answers in clear only, `GET /nonce` as such a one does and the rest by the
# block.
module StandIn
  def self.on_channel(pair : Burl::Serve::HostKeyPair = Burl::Serve::HostKeyPair.generate,
                      &handler : HTTP::Server::Context ->) : HTTP::Server
    Burl::Serve::TimedServer.new(30.seconds, pair, handler)
  end

  def self.older(&handler : HTTP::Server::Context ->) : HTTP::Server
    HTTP::Server.new do |context|
      if context.request.path.ends_with?(Burl::Serve::Host::SIGNED_NONCE_ROUTE)
        context.response.print(Random::Secure.hex(16))
      else
        handler.call(context)
      end
    end
  end

  # The channel on a connection a spec accepted itself, answered under `pair`.
  def self.accept(tcp : TCPSocket, pair : Burl::Serve::HostKeyPair) : OpenSSL::SSL::Socket::Server
    OpenSSL::SSL::Socket::Server.new(tcp, pair.channel_context.as(OpenSSL::SSL::Context::Server), sync_close: true)
  end
end
