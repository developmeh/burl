require "./spec_helper"
require "file_utils"
require "../src/burl/serve"

# Plan 2622, HK1: home serves with an Ed25519 key pair beside the host key
# and signs each proved reply with it. This file covers the pair on disk,
# its fingerprint, the statement it signs, and the hook that signs a reply
# at its first write. The route and the asker are in
# host_reply_signature_spec.cr.

# A config directory that is not the person's own, as serve_spec's.
private def hk1_with_config(&)
  base = File.tempname("burl-spec-hk1-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield base
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# A response over memory, with what the hook needs to sign it.
private def hk1_response : {HTTP::Server::Response, IO::Memory}
  io = IO::Memory.new
  {HTTP::Server::Response.new(io), io}
end

# The headers as they went out on the wire.
private def hk1_wire_headers(io : IO::Memory) : HTTP::Headers
  head = io.to_s.split("\r\n\r\n", 2)[0]
  headers = HTTP::Headers.new
  head.lines[1..].each do |line|
    name, _, value = line.partition(": ")
    headers[name] = value
  end
  headers
end

private def hk1_status_line(io : IO::Memory) : String
  io.to_s.lines.first.strip
end

private def hk1_signed?(pair : Burl::Serve::HostKeyPair, io : IO::Memory, status : Int32,
                        nonce : String = "n1", resource : String = "/burl", method : String = "GET") : Bool
  signature = hk1_wire_headers(io)[Burl::Serve::Host::HOST_SIGNATURE_HEADER]?
  Burl::Serve::HostKeyPair.reply_signed?(pair.public_key, method, resource, status, nonce, signature)
end

describe "Burl::Serve::HostKeyPair on disk (plan 2622, HK1)" do
  it "is minted by HostKey.load beside serve_host_key, at 0600, and read back the same" do
    hk1_with_config do |config|
      first = Burl::Serve::HostKey.load
      path = Burl::Serve::HostKeyPair.path
      path.should eq(File.join(config, "burl", "serve_host_key_ed25519"))
      File.exists?(path).should be_true
      (File.info(path).permissions.value & 0o777).should eq(0o600)
      Burl::Serve::HostKey.load.pair.public_key.should eq(first.pair.public_key)
    end
  end

  it "leaves serve_host_key exactly as it was" do
    hk1_with_config do |config|
      old_path = Burl::Serve::HostKey.path
      Dir.mkdir_p(File.dirname(old_path))
      File.write(old_path, "2c40a73fd689e157ec90a04b0548fe32637de5e02a5188824ad1f80bc7274340\n", perm: 0o600)
      before = File.read(old_path)
      key = Burl::Serve::HostKey.load
      File.read(old_path).should eq(before)
      key.hex.should eq("2c40a73fd689e157ec90a04b0548fe32637de5e02a5188824ad1f80bc7274340")
      File.exists?(Burl::Serve::HostKeyPair.path).should be_true
    end
  end

  it "holds a base64 32-byte seed, as an alias key does" do
    hk1_with_config do
      pair = Burl::Serve::HostKey.load.pair
      seed = Base64.decode(File.read(Burl::Serve::HostKeyPair.path).strip)
      seed.size.should eq(32)
      OpenSSL::PKey::Ed25519.from_raw_private_key(seed).raw_public_key.should eq(pair.public_key)
    end
  end

  it "refuses to serve with a pair file others can read, in KeyMode's sentence" do
    hk1_with_config do
      Burl::Serve::HostKey.load
      path = Burl::Serve::HostKeyPair.path
      File.chmod(path, 0o644)
      error = expect_raises(Burl::Serve::HostKey::Error) { Burl::Serve::HostKey.load }
      error.message.should eq(Burl::KeyMode.sentence("the host key", path, 0o644))
    end
  end

  it "refuses to serve with a pair file that holds no seed, and does not replace it" do
    hk1_with_config do
      Burl::Serve::HostKey.load
      path = Burl::Serve::HostKeyPair.path
      File.write(path, "not a seed\n", perm: 0o600)
      expect_raises(Burl::Serve::HostKey::Error) { Burl::Serve::HostKey.load }
      File.read(path).should eq("not a seed\n")
    end
  end
end

describe "the v2 fingerprint (plan 2622, HK1)" do
  it "is a hash of the public key, spelled so no old fingerprint can match it" do
    pair = Burl::Serve::HostKeyPair.generate
    fingerprint = pair.fingerprint
    fingerprint.should eq(Burl::Serve::HostKeyPair.fingerprint_of(pair.public_key))
    fingerprint.should start_with("v2:")
    fingerprint.should_not start_with("SHA256:")
    digest = Digest::SHA256.digest("burl-host-key-v2\n".to_slice + pair.public_key)
    fingerprint.should eq("v2:#{Base64.strict_encode(digest).rstrip('=')}")
  end

  it "differs from the old key's fingerprint of the same bytes" do
    pair = Burl::Serve::HostKeyPair.generate
    pair.fingerprint.should_not eq(Burl::Serve::HostKey.fingerprint_of(pair.public_key))
  end
end

describe "what a host reply signs (plan 2622, HK1)" do
  it "is the tag, the method, the resource, the status, the nonce and the declared digest, as SSH strings" do
    expected = Burl::SshAgent::Writer.build do |w|
      w.string("burl host reply v2")
      w.string("GET")
      w.string("/n/recipes/burl?gzip=1")
      w.string("206")
      w.string("abc")
      w.string("d" * 64)
    end
    Burl::Serve::HostKeyPair.reply_statement("get", "/n/recipes/burl?gzip=1", 206, "abc", "d" * 64).should eq(expected)
  end

  it "verifies for exactly what was signed and nothing else" do
    pair = Burl::Serve::HostKeyPair.generate
    signature = pair.sign_reply("GET", "/roots", 200, "n1")
    key = pair.public_key
    Burl::Serve::HostKeyPair.reply_signed?(key, "GET", "/roots", 200, "n1", signature).should be_true
    Burl::Serve::HostKeyPair.reply_signed?(key, "GET", "/roots", 200, "n2", signature).should be_false
    Burl::Serve::HostKeyPair.reply_signed?(key, "GET", "/titles", 200, "n1", signature).should be_false
    Burl::Serve::HostKeyPair.reply_signed?(key, "GET", "/roots", 206, "n1", signature).should be_false
    Burl::Serve::HostKeyPair.reply_signed?(key, "POST", "/roots", 200, "n1", signature).should be_false
    other = Burl::Serve::HostKeyPair.generate.public_key
    Burl::Serve::HostKeyPair.reply_signed?(other, "GET", "/roots", 200, "n1", signature).should be_false
    Burl::Serve::HostKeyPair.reply_signed?(key, "GET", "/roots", 200, "n1", nil).should be_false
    Burl::Serve::HostKeyPair.reply_signed?(key, "GET", "/roots", 200, "n1", "not base64!").should be_false
  end

  it "is never read as a signed request over the same strings" do
    pair = Burl::Serve::HostKeyPair.generate
    signature = Base64.decode(pair.sign_reply("GET", "/roots", 200, "n1"))
    request = Burl::Serve::SignedRequest.statement("GET", "/roots", "200", "n1", "n1")
    Burl::Identity.verify?(pair.public_key, request, signature).should be_false
    plain = Burl::SshAgent::Writer.build do |w|
      w.string("GET")
      w.string("/roots")
      w.string("200")
      w.string("n1")
    end
    Burl::Identity.verify?(pair.public_key, plain, signature).should be_false
  end
end

describe "a reply signed at its first write (plan 2622, HK1)" do
  it "signs a small buffered body with the status it went out with" do
    pair = Burl::Serve::HostKeyPair.generate
    response, io = hk1_response
    Burl::Serve::ReplySignature.install(response, pair, "GET", "/burl", "n1")
    response.content_type = "application/json"
    response.print(%({"live":"x"}))
    response.close
    hk1_status_line(io).should eq("HTTP/1.1 200 OK")
    hk1_signed?(pair, io, 200).should be_true
  end

  it "signs a streamed body that flushes early, before the rest is written" do
    pair = Burl::Serve::HostKeyPair.generate
    response, io = hk1_response
    Burl::Serve::ReplySignature.install(response, pair, "GET", "/burl", "n1")
    response.write(Bytes.new(10, 1_u8))
    response.flush
    hk1_signed?(pair, io, 200).should be_true
    response.write(Bytes.new(70_000, 2_u8))
    response.close
    hk1_signed?(pair, io, 200).should be_true
  end

  it "signs a 206 as a 206" do
    pair = Burl::Serve::HostKeyPair.generate
    response, io = hk1_response
    Burl::Serve::ReplySignature.install(response, pair, "GET", "/burl", "n1")
    response.status_code = 206
    response.headers["Content-Range"] = "bytes 10-19/20"
    response.write(Bytes.new(10, 3_u8))
    response.close
    hk1_status_line(io).should start_with("HTTP/1.1 206")
    hk1_signed?(pair, io, 206).should be_true
    hk1_signed?(pair, io, 200).should be_false
  end

  it "signs an empty 204, which is closed without a write" do
    pair = Burl::Serve::HostKeyPair.generate
    response, io = hk1_response
    Burl::Serve::ReplySignature.install(response, pair, "GET", "/fresh?note=a&have=b", "n1")
    response.status_code = 204
    response.close
    hk1_status_line(io).should start_with("HTTP/1.1 204")
    hk1_signed?(pair, io, 204, resource: "/fresh?note=a&have=b").should be_true
  end

  it "names the status actually sent when the route raises before writing" do
    pair = Burl::Serve::HostKeyPair.generate
    response, io = hk1_response
    Burl::Serve::ReplySignature.install(response, pair, "GET", "/burl", "n1")
    begin
      raise IO::Error.new("the route failed")
    rescue
      # What `Host#refuse` does after a route raises.
      response.status_code = 500
      response.content_type = "text/plain"
      response.print("error\n")
    end
    response.close
    hk1_status_line(io).should start_with("HTTP/1.1 500")
    hk1_signed?(pair, io, 500).should be_true
    hk1_signed?(pair, io, 200).should be_false
  end

  it "covers what passes through a gzip writer, as /burl's encoded body does" do
    pair = Burl::Serve::HostKeyPair.generate
    response, io = hk1_response
    Burl::Serve::ReplySignature.install(response, pair, "GET", "/burl", "n1")
    Compress::Gzip::Writer.open(response) { |gz| gz.write(Bytes.new(100, 4_u8)) }
    response.close
    hk1_signed?(pair, io, 200).should be_true
  end
end
