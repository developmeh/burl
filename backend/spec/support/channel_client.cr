require "openssl"
require "http/client"
require "../../src/burl/serve"

# An asker on the channel, for the specs of the computer's side: TLS 1.3 to
# a port on this machine, with the key in the certificate handed back.
module ChannelClient
  def self.open(port : Int32, read_timeout : Time::Span = 10.seconds, & : OpenSSL::SSL::Socket::Client -> T) : T forall T
    tcp = TCPSocket.new("127.0.0.1", port)
    tcp.read_timeout = read_timeout
    tcp.tcp_nodelay = true
    context = OpenSSL::SSL::Context::Client.insecure
    context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    socket = begin
      OpenSSL::SSL::Socket::Client.new(tcp, context, sync_close: true)
    rescue ex
      tcp.close
      raise ex
    end
    begin
      yield socket
    ensure
      socket.close rescue nil
    end
  end

  def self.http(port : Int32, & : HTTP::Client -> T) : T forall T
    open(port) { |socket| yield HTTP::Client.new(socket, "127.0.0.1", port) }
  end

  def self.get(port : Int32, path : String, headers : HTTP::Headers = HTTP::Headers.new) : HTTP::Client::Response
    http(port, &.get(path, headers: headers))
  end

  # The public key the certificate shows.
  def self.key_of(socket : OpenSSL::SSL::Socket::Client) : Bytes
    key = LibCrypto.x509_get_public_key(socket.peer_certificate.to_unsafe)
    OpenSSL::PKey::Ed25519.new(key, true).raw_public_key
  end
end
