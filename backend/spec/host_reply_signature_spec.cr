require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/fork_fresh"

# Plan 2622, HK1: GET /host offers home's public key, every reply to a
# request that carries a nonce is signed over the nonce, the method, the
# path and the status, and an asker that was offered the key requires that
# signature from then on. An asker at a home that offers no key goes on as
# before. The old key and its proof are unchanged. Everything here runs on
# 127.0.0.1 with a scratch config directory.

private def hk1r_with_config(&)
  base = File.tempname("burl-spec-hk1r-config")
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

private def hk1r_serving(mount : String = "",
                         key : Burl::Serve::HostKey = Burl::Serve::HostKey.generate, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    note = notes.create(nil, "Active", body: "One line.")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: key,
        forks_enabled: true, mount: mount)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield host, gate, key, home, note
      ensure
        host.close
      end
    end
  end
end

private def hk1r_get(base : String, resource : String, code : String, nonce : String?,
                     extra : HTTP::Headers = HTTP::Headers.new, method : String = "GET") : HTTP::Client::Response
  headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}
  headers[Burl::Serve::Host::NONCE_HEADER] = nonce if nonce
  extra.each { |name, values| headers[name] = values }
  HTTP::Client.exec(method, "#{base}#{resource}", headers: headers)
end

private def hk1r_signed?(key : Burl::Serve::HostKey, response : HTTP::Client::Response, resource : String,
                         nonce : String, status : Int32 = response.status_code) : Bool
  Burl::Serve::HostKeyPair.reply_signed?(key.pair.public_key, "GET", resource, status, nonce,
    response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER]?, response.headers[Burl::Serve::Host::DIGEST_HEADER]? || "")
end

# A host that answers /host with `key`'s old key and proof, offers `offered`
# as its public key when given, and signs each reply with `signer` over
# `signed_path` (the request's own path when nil) and `signed_nonce` (the
# request's own when nil). `proof` false sends a wrong old proof.
private def hk1r_stand_in(key : Burl::Serve::HostKey, offered : Bytes?, signer : Burl::Serve::HostKeyPair?,
                          signed_path : String? = nil, signed_nonce : String? = nil,
                          sign_roots : Bool = true, proof : Bool = true, &)
  server = HTTP::Server.new do |context|
    nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]? || ""
    context.response.headers[Burl::Serve::Host::PROOF_HEADER] = proof ? key.proof(nonce) : key.proof("other")
    path = context.request.path
    if signer && (path == "/host" || sign_roots)
      context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] =
        signer.sign_reply("GET", signed_path || context.request.resource, 200, signed_nonce || nonce)
    end
    context.response.content_type = "application/json"
    case path
    when "/host"
      context.response.print(JSON.build do |json|
        json.object do
          json.field "v", 1
          json.field "key", key.hex
          if offered
            json.field "host_public_key", Base64.strict_encode(offered)
            json.field "host_key_version", 2
          end
        end
      end)
    when "/roots"
      context.response.print(%({"live":"#{"0" * 64}","roots":[]}))
    else
      context.response.status_code = 404
    end
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

# Passes every request on to `upstream`, adding `prefix` to its path: a
# front that mounts a notebook where the asker did not ask for one.
private def hk1r_forwarding(upstream : String, prefix : String, &)
  server = HTTP::Server.new do |context|
    answer = HTTP::Client.exec(context.request.method, "#{upstream}#{prefix}#{context.request.resource}",
      headers: context.request.headers)
    context.response.status_code = answer.status_code
    framing = {"content-length", "transfer-encoding"}
    answer.headers.each do |name, values|
      context.response.headers[name] = values unless framing.includes?(name.downcase)
    end
    context.response.print(answer.body)
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

private def hk1r_spans(&) : Array(Burl::OTel::Span)
  collected = [] of Burl::OTel::Span
  sink = ->(span : Burl::OTel::Span) { collected << span; nil }
  Burl::Trace.with_tracer(Burl::OTel::Tracer.new(sink)) { yield }
  collected.select { |span| span.name == "burl.serve.host_key" }
end

describe "GET /host offers the public key (plan 2622, HK1)" do
  it "carries the public key and its version beside every field it had" do
    hk1r_with_config do
      hk1r_serving do |host, gate, key|
        body = JSON.parse(hk1r_get(host.base_url, "/host", gate.code, "n1").body)
        body["v"].as_i.should eq(1)
        body["key"].as_s.should eq(key.hex)
        Base64.decode(body["host_public_key"].as_s).should eq(key.pair.public_key)
        body["host_key_version"].as_i.should eq(2)
      end
    end
  end

  it "never holds the secret half, in any spelling, nor the fingerprint" do
    seed = Random::Secure.random_bytes(32)
    held = Burl::Serve::HostKey.new(Random::Secure.random_bytes(32), Burl::Serve::HostKeyPair.from_seed(seed))
    hk1r_with_config do
      hk1r_serving(key: held) do |host, gate, key|
        text = hk1r_get(host.base_url, "/host", gate.code, "n1").body
        text.includes?(Base64.strict_encode(seed)).should be_false
        text.includes?(seed.hexstring).should be_false
        text.includes?(Base64.urlsafe_encode(seed, padding: false)).should be_false
        text.includes?(key.pair.fingerprint).should be_false
      end
    end
  end

  it "keeps the old proof as it was, beside the signature" do
    hk1r_with_config do
      hk1r_serving do |host, gate, key|
        response = hk1r_get(host.base_url, "/host", gate.code, "n1")
        response.headers[Burl::Serve::Host::PROOF_HEADER].should eq(key.proof("n1"))
        hk1r_signed?(key, response, "/host", "n1").should be_true
      end
    end
  end

  it "answers as the code before this did, to an asker that reads only the old fields" do
    hk1r_with_config do
      hk1r_serving do |host, gate, key|
        response = hk1r_get(host.base_url, "/host", gate.code, "n1")
        parsed = JSON.parse(response.body)
        old = Burl::Serve::HostKey.key_from_hex(parsed["key"].as_s)
        Crypto::Subtle.constant_time_compare(Burl::Serve::HostKey.proof_with(old, "n1"),
          response.headers[Burl::Serve::Host::PROOF_HEADER]).should be_true
        Burl::Serve::HostKey.fingerprint_of(old).should eq(key.fingerprint)
      end
    end
  end
end

describe "a proved reply from home is signed (plan 2622, HK1)" do
  it "signs /roots, and no reply to a request that sent no nonce" do
    hk1r_with_config do
      hk1r_serving do |host, gate, key|
        hk1r_signed?(key, hk1r_get(host.base_url, "/roots", gate.code, "n2"), "/roots", "n2").should be_true
        unsigned = hk1r_get(host.base_url, "/roots", gate.code, nil)
        unsigned.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER]?.should be_nil
      end
    end
  end

  it "signs /burl as a 200, and a resumed /burl as a 206" do
    hk1r_with_config do
      hk1r_serving do |host, gate, key|
        whole = hk1r_get(host.base_url, "/burl", gate.code, "n3")
        whole.status_code.should eq(200)
        hk1r_signed?(key, whole, "/burl", "n3").should be_true
        resume = HTTP::Headers{"Range" => "bytes=10-", "If-Range" => whole.headers["ETag"]}
        part = hk1r_get(host.base_url, "/burl", gate.code, "n4", resume)
        part.status_code.should eq(206)
        hk1r_signed?(key, part, "/burl", "n4").should be_true
        hk1r_signed?(key, part, "/burl", "n4", 200).should be_false
      end
    end
  end

  it "signs /fresh's empty 204 as a 204" do
    hk1r_with_config do
      hk1r_serving do |host, gate, key, home, note|
        have = Burl::Fork::Fresh.of_home(home, note.id).not_nil!
        resource = "#{Burl::Serve::Host::FRESH_ROUTE}?note=#{note.stable_id}&have=#{have}"
        response = hk1r_get(host.base_url, resource, gate.code, "n5")
        response.status_code.should eq(204)
        hk1r_signed?(key, response, resource, "n5").should be_true
      end
    end
  end

  it "answers HEAD on a proved route with 405, so no proved 2xx is a HEAD" do
    hk1r_with_config do
      hk1r_serving do |host, gate|
        hk1r_get(host.base_url, "/host", gate.code, "n6", method: "HEAD").status_code.should eq(405)
      end
    end
  end

  it "signs the path as home received it, its mount included" do
    hk1r_with_config do
      hk1r_serving(mount: "/n/recipes") do |host, gate, key|
        response = hk1r_get(host.base_url, "/n/recipes/host", gate.code, "n7")
        hk1r_signed?(key, response, "/n/recipes/host", "n7").should be_true
        hk1r_signed?(key, response, "/host", "n7").should be_false
      end
    end
  end
end

describe "an asker checks the signature where home offers the key (plan 2622, HK1)" do
  it "takes the key from /host and proves the later replies with it" do
    hk1r_with_config do
      hk1r_serving do |host, gate, key|
        identity = Burl::Serve::Client.identify(host.base_url, gate.code)
        identity.public_key.should eq(key.pair.public_key)
        identity.fingerprint.should eq(key.fingerprint)
        Burl::Serve::Client.roots(host.base_url, gate.code, identity).roots.should_not be_empty
        with_scratch_path do |destination|
          Burl::Serve::Client.fetch(host.base_url, gate.code, destination, identity: identity)
          File.exists?(destination).should be_true
        end
      end
    end
  end

  it "goes on as before at a home that offers no key" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: nil, signer: nil) do |url|
      identity = Burl::Serve::Client.identify(url, "123456")
      identity.public_key.should be_nil
      identity.fingerprint.should eq(key.fingerprint)
      Burl::Serve::Client.roots(url, "123456", identity).live.should eq("0" * 64)
    end
  end

  it "refuses a /host offering a key with no signature" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: key.pair.public_key, signer: nil) do |url|
      expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.identify(url, "123456") }
    end
  end

  it "refuses a signature by another home's key over the same nonce" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: key.pair.public_key, signer: Burl::Serve::HostKeyPair.generate) do |url|
      expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.identify(url, "123456") }
    end
  end

  it "refuses a signature made for another nonce" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: key.pair.public_key, signer: key.pair, signed_nonce: "recorded") do |url|
      expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.identify(url, "123456") }
    end
  end

  it "refuses a signature made for another path" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: key.pair.public_key, signer: key.pair, signed_path: "/roots") do |url|
      expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.identify(url, "123456") }
    end
  end

  it "still checks the old proof when the signature is good" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: key.pair.public_key, signer: key.pair, proof: false) do |url|
      expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.identify(url, "123456") }
    end
  end

  it "refuses a later reply with no signature once /host offered the key" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: key.pair.public_key, signer: key.pair, sign_roots: false) do |url|
      identity = Burl::Serve::Client.identify(url, "123456")
      expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.roots(url, "123456", identity) }
    end
  end

  it "refuses a home whose mount differs from the one the asker named" do
    hk1r_with_config do
      hk1r_serving(mount: "/n/recipes") do |host, gate|
        hk1r_forwarding(host.base_url, "/n/recipes") do |front|
          expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.identify(front, gate.code) }
        end
        Burl::Serve::Client.identify("#{host.base_url}/n/recipes", gate.code).public_key.should_not be_nil
      end
    end
  end
end

describe "the asker reports which key it took (plan 2622, HK1)" do
  it "names the signature, and why, when home offers the key" do
    hk1r_with_config do
      hk1r_serving do |host, gate|
        spans = hk1r_spans { Burl::Serve::Client.identify(host.base_url, gate.code) }
        spans.size.should eq(1)
        spans[0].attributes["burl.host_key.chosen"].should eq("signature")
        spans[0].attributes["burl.host_key.why"].should eq("offered")
        spans[0].attributes["burl.host_key.version"].should eq(2_i64)
      end
    end
  end

  it "names the old proof alone, and why, when home offers none" do
    key = Burl::Serve::HostKey.generate
    hk1r_stand_in(key, offered: nil, signer: nil) do |url|
      spans = hk1r_spans { Burl::Serve::Client.identify(url, "123456") }
      spans.size.should eq(1)
      spans[0].attributes["burl.host_key.chosen"].should eq("proof")
      spans[0].attributes["burl.host_key.why"].should eq("not_offered")
    end
  end
end
