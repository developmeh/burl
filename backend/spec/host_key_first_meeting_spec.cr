require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/cli"
require "../src/burl/phone_engine"

# Plan 2622, HK6a and CH7 (Paul, question 2). A computer that has not
# updated does not answer on the channel, so it is asked for nothing: a
# caller stops before its code goes, at an address it pinned before as at
# one it never met. "Update burl on <computer>, then pull again." names it
# by its address, since nothing it said is known to be its own.

# A computer on loopback that proves `key` at GET /host and gives `name`.
# With `new_key` it also offers the key pair's public half and signs its
# reply, as a current home does; without, it is an older home. GET /nonce
# answers a nonce for a signed caller and GET /titles no notes; every other
# path is 404. Each path asked is kept, in order, but for the older home's
# GET /nonce (`StandIn.older`), the one question it is asked.
private class Hk6aHome
  getter key = Burl::Serve::HostKey.generate
  getter paths = [] of String

  def initialize(@name : String = "nixos", @new_key : Bool = false)
  end

  def listen(&)
    server = @new_key ? StandIn.on_channel(@key.pair) { |context| answer(context) } : StandIn.older { |context| answer(context) }
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen }
    Fiber.yield
    begin
      yield "http://127.0.0.1:#{address.port}"
    ensure
      server.close
    end
  end

  private def answer(context : HTTP::Server::Context) : Nil
    request = context.request
    @paths << request.path
    nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?
    context.response.headers[Burl::Serve::Host::PROOF_HEADER] = @key.proof(nonce) if nonce
    if request.path == Burl::Serve::Host::SIGNED_NONCE_ROUTE
      context.response.print(Random::Secure.hex(16))
      return
    end
    if request.path == Burl::Serve::Host::TITLES_ROUTE
      context.response.print({notes: [] of String}.to_json)
      return
    end
    unless request.path == "/host"
      context.response.status_code = 404
      return
    end
    said = {"v" => 1, "key" => @key.hex, "name" => @name}
    if @new_key
      said["host_public_key"] = Base64.strict_encode(@key.pair.public_key)
      context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = @key.pair.sign_reply("GET", "/host", 200, nonce || "")
    end
    context.response.content_type = "application/json"
    context.response.print(said.to_json)
  end
end

# Scratch known_hosts and known_host_keys.
private def hk6a_files(&)
  dir = File.join(Dir.tempdir, "hk6a-pins-#{Random::Secure.hex(4)}")
  Dir.mkdir(dir)
  begin
    yield File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "a first meeting by code with a computer that offers no new key (plan 2622, HK6a, question 2)" do
  it "stops with Paul's sentence, and pins and fetches nothing, for a code and for a link" do
    hk6a_files do |known, keys|
      home = Hk6aHome.new
      home.listen do |url|
        {"123456", Burl::Serve::Client::Bearer.new("token"), Burl::Serve::Client::Bearer.new("token", "0" * 64)}.each do |credential|
          error = expect_raises(Burl::Serve::Client::OlderHome) do
            Burl::Serve::Client.authenticate(url, credential, known_hosts: known, keys: keys)
          end
          error.message.should eq("Update burl on 127.0.0.1, then pull again.")
          error.computer.should eq("127.0.0.1")
        end
      end
      File.exists?(known).should be_false
      File.exists?(keys).should be_false
      home.paths.should be_empty
    end
  end

  it "names the computer as other shown names are" do
    Burl::Serve::Client::OlderHome.new("nix\u0007os").message.should eq("Update burl on nix os, then pull again.")
  end

  it "stops the same at an address pinned before, and keeps the pin" do
    hk6a_files do |known, keys|
      home = Hk6aHome.new
      home.listen do |url|
        Burl::Serve::KnownHosts.check!(url, home.key.fingerprint, known)
        expect_raises(Burl::Serve::Client::OlderHome, "Update burl on 127.0.0.1, then pull again.") do
          Burl::Serve::Client.authenticate(url, "123456", known_hosts: known, keys: keys)
        end
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1", known).should eq(home.key.fingerprint)
      end
      home.paths.should be_empty
    end
  end

  it "pins as before a computer that offers its new key and no statement" do
    hk6a_files do |known, keys|
      home = Hk6aHome.new(new_key: true)
      home.listen do |url|
        identity, verdict = Burl::Serve::Client.authenticate(url, "123456", known_hosts: known, keys: keys)
        verdict.should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
        identity.public_key.should eq(home.key.pair.public_key)
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1", known).should eq(home.key.fingerprint)
      end
    end
  end

  # A paired caller is require_new_key!'s. security_downsync_spec's phone
  # sync shows the same; this example holds it on the client itself.
  it "leaves a paired caller to the update sentence, with nothing pinned" do
    hk6a_files do |known, keys|
      home = Hk6aHome.new
      home.listen do |url|
        key = OpenSSL::PKey::Ed25519.generate
        raw = key.raw_public_key
        root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, "Galaxy S24", "")
        signer = Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
        credential = Burl::Serve::Client::Signed.new(signer, home.key.fingerprint, "nixos")
        expect_raises(Burl::Serve::Client::HomeNeedsUpdate, Burl::Serve::Client.sync_needs_update("nixos")) do
          Burl::Serve::Client.authenticate(url, credential, known_hosts: known, keys: keys)
        end
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1", known).should be_nil
      end
      home.paths.should be_empty
    end
  end

  it "stops a meeting that pins nothing, as Pair's is, before its code goes" do
    hk6a_files do |known, keys|
      home = Hk6aHome.new
      home.listen do |url|
        expect_raises(Burl::Serve::Client::OlderHome) do
          Burl::Serve::Client.authenticate(url, "123456", known_hosts: known, keys: keys, pin: false)
        end
      end
      home.paths.should be_empty
      File.exists?(known).should be_false
    end
  end
end

describe "Pair's stop at a computer that offers no new key (plan 2622, HK6a, question 4)" do
  it "is Paul's sentence, whether the address is pinned or not" do
    hk6a_files do |known, _keys|
      url = "http://127.0.0.1:7373"
      key = Burl::Serve::HostKey.generate
      identity = Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos")
      2.times do
        expect_raises(Burl::Serve::Client::OlderHome, "Update burl on nixos, then pair again.") do
          Burl::Serve::Client.require_offered_key!(url, identity)
        end
        Burl::Serve::KnownHosts.check!(url, identity.fingerprint, known)
      end
    end
  end

  it "passes a computer that offers its new key" do
    Hk6aHome.new(new_key: true).listen do |url|
      Burl::Serve::Client.require_offered_key!(url, Burl::Serve::Client.identify(url, "123456"))
    end
  end
end

# A config directory that is not the person's own, so known_hosts lands
# in it (serve_spec.cr's reason).
private def hk6a_config(&)
  base = File.tempname("hk6a-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

describe "the command line at a computer met for the first time that offers no new key (plan 2622, HK6a, R3)" do
  it "prints the verb's sentence and exits 1, with nothing pinned, fetched or sent" do
    hk6a_config do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Here", body: "x")
        db.save
        with_scratch_path do |path|
          db.publish_snapshot_to(path)
          destination = "#{path}.pulled"
          home = Hk6aHome.new
          home.listen do |url|
            pull = "burl-backend: Update burl on 127.0.0.1, then pull again.\n"
            {
              ["roots", url, "--code=123456"]                   => pull,
              ["fetch", url, destination, "--code=123456"]      => pull,
              ["related", path, url, "--code=123456"]           => pull,
              ["pull", path, url, destination, "--code=123456"] => pull,
              ["send", path, url, "--code=123456"]              => "burl-backend: Update burl on 127.0.0.1, then send again.\n",
            }.each do |argv, said|
              stdout = IO::Memory.new
              stderr = IO::Memory.new
              Burl::CLI.run(argv, stdout, stderr).should eq(Burl::CLI::REFUSED)
              stderr.to_s.should eq(said)
              stdout.to_s.should be_empty
            end
          end
          home.paths.should be_empty
          File.exists?(destination).should be_false
          File.exists?(Burl::Serve::KnownHosts.path).should be_false
        end
      end
    end
  end
end

# The phone engine stops at the same first meeting in its own words, Paul's
# "then add it again.", and never shows the pull sentence (plan 2622, HK6c;
# phone_older_home_spec has the rest).
describe "the phone engine at a computer that offers no new key (plan 2622, HK6c)" do
  it "stops a first meeting by code with the phone's sentence, and pins and fetches nothing" do
    hk6a_config do
      home = Hk6aHome.new
      home.listen do |url|
        expect_raises(Burl::Serve::Client::OlderHome, "Update burl on 127.0.0.1, then add it again.") do
          Burl::PhoneEngine.offer(url, "123456")
        end
      end
      home.paths.should be_empty
      File.exists?(Burl::Serve::KnownHosts.path).should be_false
    end
  end
end
