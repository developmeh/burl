require "http/server"
require "openssl"
require "compress/gzip"
require "base64"
require "../../src/burl/serve"

lib LibCrypto
  fun rig_x509_set_issuer_name = X509_set_issuer_name(x : X509, name : X509_NAME) : Int
  fun rig_i2d_x509 = i2d_X509(x : X509, to : UInt8**) : Int
end

# A web server in front of a computer (plan 2622, CH8): it answers
# `https://localhost:PORT` under a certificate this process trusts for as
# long as the rig is open, and passes each request on to `upstream` in
# clear, from 127.0.0.1, with the headers it came with.
class WebServerRig
  # Each request passed on: its method and path, and its headers.
  getter passed = [] of {String, HTTP::Headers}
  # Headers taken off a request before it is passed on.
  property drop = [] of String
  # Whether it packs what it passes back for an asker that takes gzip, as a
  # web server may. Nothing gets shorter, so a length is never the text's.
  property? packs = false

  @server : HTTP::Server

  def self.open(upstream : String, & : String, WebServerRig ->)
    key = OpenSSL::PKey::Ed25519.generate
    certificate = certificate_for(key)
    trusted = File.tempname("rig-trusted", ".pem")
    File.write(trusted, pem(certificate))
    was = {"SSL_CERT_FILE", "NIX_SSL_CERT_FILE"}.map { |name| {name, ENV[name]?} }
    was.each { |name, _| ENV[name] = trusted }
    rig = new(upstream)
    begin
      rig.serve(key, certificate) { |url| yield url, rig }
    ensure
      was.each { |name, value| value ? (ENV[name] = value) : ENV.delete(name) }
      File.delete?(trusted)
    end
  end

  def initialize(@upstream : String)
    @server = HTTP::Server.new { |context| pass_on(context) }
  end

  def serve(key : OpenSSL::PKey::Ed25519, certificate : OpenSSL::X509::Certificate, &)
    context = OpenSSL::SSL::Context::Server.insecure
    LibSSL.channel_use_certificate(context.to_unsafe, certificate.to_unsafe).should eq(1)
    LibSSL.channel_use_key(context.to_unsafe, key).should eq(1)
    port = @server.bind_tls("127.0.0.1", 0, context).port
    spawn { @server.listen }
    Fiber.yield
    begin
      yield "https://localhost:#{port}"
    ensure
      @server.close
    end
  end

  private def pass_on(context : HTTP::Server::Context) : Nil
    request = context.request
    @passed << {"#{request.method} #{request.path}", request.headers.dup}
    headers = request.headers.dup
    ({"Content-Length", "Transfer-Encoding", "Accept-Encoding"}.to_a + @drop).each { |name| headers.delete(name) }
    answer = HTTP::Client.exec(request.method, "#{@upstream}#{request.resource}", headers: headers, body: request.body.try(&.gets_to_end))
    context.response.status_code = answer.status_code
    answer.headers.each do |name, values|
      next if {"content-length", "content-encoding", "transfer-encoding", "connection"}.includes?(name.downcase)
      values.each { |value| context.response.headers.add(name, value) }
    end
    return context.response.print(answer.body) unless packs? && request.headers["Accept-Encoding"]?.to_s.includes?("gzip")
    packed = IO::Memory.new
    Compress::Gzip::Writer.open(packed, level: Compress::Deflate::NO_COMPRESSION, &.print(answer.body))
    context.response.headers["Content-Encoding"] = "gzip"
    context.response.content_length = packed.size
    context.response.write(packed.to_slice)
  end

  private def self.certificate_for(key : OpenSSL::PKey::Ed25519) : OpenSSL::X509::Certificate
    certificate = OpenSSL::X509::Certificate.new
    x = certificate.to_unsafe
    LibCrypto.x509_set_version(x, 2).should eq(1)
    LibCrypto.x509_set_public_key(x, key).should eq(1)
    LibCrypto.x509_gmtime_adj(LibCrypto.channel_x509_not_before(x), -86_400_i64)
    LibCrypto.x509_gmtime_adj(LibCrypto.channel_x509_not_after(x), 86_400_i64)
    certificate.subject = "CN=localhost"
    LibCrypto.rig_x509_set_issuer_name(x, LibCrypto.x509_get_subject_name(x)).should eq(1)
    certificate.add_extension(OpenSSL::X509::Extension.new("subjectAltName", "DNS:localhost"))
    LibCrypto.x509_sign(x, key, Burl::Serve::HomeChannel::NO_DIGEST).should be > 0
    certificate
  end

  private def self.pem(certificate : OpenSSL::X509::Certificate) : String
    size = LibCrypto.rig_i2d_x509(certificate.to_unsafe, nil)
    der = Bytes.new(size)
    at = der.to_unsafe
    LibCrypto.rig_i2d_x509(certificate.to_unsafe, pointerof(at))
    "-----BEGIN CERTIFICATE-----\n#{Base64.encode(der)}-----END CERTIFICATE-----\n"
  end
end
