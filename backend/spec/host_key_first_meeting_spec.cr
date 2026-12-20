require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/cli"
require "../src/burl/phone_engine"

# Plan 2622, HK6a (Paul, question 2; ruling R1). A caller with a code or a
# link, meeting for the first time a computer whose /host offers no new
# key, stops before anything is pinned or fetched: "Update burl on
# <computer>, then pull again." An address it pinned before goes on as
# before, until the old key ends. A paired caller is require_new_key!'s
# (question 1): security_downsync_spec's "pins the paired key a never-seen
# older home proves, then stops with the update sentence" is that case.

# A computer on loopback that proves `key` at GET /host and gives `name`.
# With `new_key` it also offers the key pair's public half and signs its
# reply, as a current home does; without, it is an older home. GET /nonce
# answers a nonce for a signed caller and GET /titles no notes; every other
# path is 404. Each path asked is kept, in
# order.
private class Hk6aHome
  getter key = Burl::Serve::HostKey.generate
  getter paths = [] of String

  def initialize(@name : String = "nixos", @new_key : Bool = false)
  end

  def listen(&)
    server = HTTP::Server.new { |context| answer(context) }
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
        {"123456", Burl::Serve::Client::Bearer.new("token")}.each do |credential|
          error = expect_raises(Burl::Serve::Client::OlderHome) do
            Burl::Serve::Client.authenticate(url, credential, known_hosts: known, keys: keys)
          end
          error.message.should eq("Update burl on nixos, then pull again.")
          error.computer.should eq("nixos")
        end
      end
      File.exists?(known).should be_false
      File.exists?(keys).should be_false
      home.paths.should eq(["/host", "/host"])
    end
  end

  it "names the computer as other shown names are, and by its address when /host gives no name" do
    hk6a_files do |known, keys|
      {"nix\u0007os" => "nix os", "" => "127.0.0.1"}.each do |name, shown|
        Hk6aHome.new(name).listen do |url|
          expect_raises(Burl::Serve::Client::OlderHome, "Update burl on #{shown}, then pull again.") do
            Burl::Serve::Client.authenticate(url, "123456", known_hosts: known, keys: keys)
          end
        end
      end
    end
  end

  it "goes on as before at an address pinned before, with the old key (R1)" do
    hk6a_files do |known, keys|
      home = Hk6aHome.new
      home.listen do |url|
        Burl::Serve::KnownHosts.check!(url, home.key.fingerprint, known)
        identity, verdict = Burl::Serve::Client.authenticate(url, "123456", known_hosts: known, keys: keys)
        verdict.should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        identity.public_key.should be_nil
      end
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

  # A paired caller is require_new_key!'s, on a path with no guard: the
  # phone engine's sync skips this stop until HK6c, so it cannot show this.
  it "leaves a paired caller to the update sentence, pinned as before" do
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
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1", known).should eq(home.key.fingerprint)
      end
    end
  end

  it "leaves a meeting that pins nothing to its caller, as Pair's is" do
    hk6a_files do |known, keys|
      home = Hk6aHome.new
      home.listen do |url|
        identity, verdict = Burl::Serve::Client.authenticate(url, "123456", known_hosts: known, keys: keys, pin: false)
        verdict.should eq(Burl::Serve::KnownHosts::Verdict::Unpinned)
        identity.public_key.should be_nil
      end
      File.exists?(known).should be_false
    end
  end
end

describe "Pair's stop at a computer that offers no new key (plan 2622, HK6a, question 4)" do
  it "is Paul's sentence, whether the address is pinned or not" do
    hk6a_files do |known, _keys|
      home = Hk6aHome.new
      home.listen do |url|
        identity = Burl::Serve::Client.identify(url, "123456")
        2.times do
          expect_raises(Burl::Serve::Client::OlderHome, "Update burl on nixos, then pair again.") do
            Burl::Serve::Client.require_offered_key!(url, identity)
          end
          Burl::Serve::KnownHosts.check!(url, identity.fingerprint, known)
        end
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
            pull = "burl-backend: Update burl on nixos, then pull again.\n"
            {
              ["roots", url, "--code=123456"]                   => pull,
              ["fetch", url, destination, "--code=123456"]      => pull,
              ["related", path, url, "--code=123456"]           => pull,
              ["pull", path, url, destination, "--code=123456"] => pull,
              ["send", path, url, "--code=123456"]              => "burl-backend: Update burl on nixos, then send again.\n",
            }.each do |argv, said|
              stdout = IO::Memory.new
              stderr = IO::Memory.new
              Burl::CLI.run(argv, stdout, stderr).should eq(Burl::CLI::REFUSED)
              stderr.to_s.should eq(said)
              stdout.to_s.should be_empty
            end
          end
          home.paths.should eq(["/host"] * 5)
          File.exists?(destination).should be_false
          File.exists?(Burl::Serve::KnownHosts.path).should be_false
        end
      end
    end
  end
end

# Until HK6c, the phone engine meets a computer that offers no new key as
# it did before HK6a: the phone's own stop, with Paul's "then add it
# again.", comes with HK6c, and a phone never shows the pull sentence
# (security-coordinator's ruling on HK6a). PhoneEngine.offer, pull_first
# and a sync by code share the one guard.
describe "the phone engine at a computer that offers no new key, until HK6c (plan 2622, HK6a)" do
  it "meets it by code for the first time as before: no stop, and its old key pinned" do
    hk6a_config do
      home = Hk6aHome.new
      home.listen do |url|
        offer = Burl::PhoneEngine.offer(url, "123456")
        offer.fingerprint.should eq(home.key.fingerprint)
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1").should eq(home.key.fingerprint)
      end
      home.paths.should eq(["/host", "/titles"])
    end
  end
end
