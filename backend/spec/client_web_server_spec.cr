require "./support/channel_rig"
require "./support/web_server_rig"
require "../src/burl/cli"
require "../src/burl/phone_pair"

# Plan 2622, CH8: a computer behind a web server, at an `https://` address
# (Paul, REVIEW 2916). Helpers are prefixed `cws_`.

private alias CwsClient = Burl::Serve::Client

private CWS_NEVER_MET = "The web server at localhost can read and change what passes, the code included. " \
                        "burl cannot check the computer behind it."
private CWS_KEPT  = "The web server at localhost can read and change what passes, the code included."
private CWS_SIGNS = "The web server at localhost can read and change what passes."

private def cws_behind(& : ChannelRig::Home, String, WebServerRig, String ->)
  ChannelRig.config do |dir|
    ChannelRig.home do |home|
      WebServerRig.open(home.url) { |url, rig| yield home, url, rig, dir }
    end
  end
end

private def cws_kept : {String?, String?}
  {Burl::Serve::KnownHosts.path, Burl::Serve::KnownHostKeys.path}.map { |path| File.exists?(path) ? File.read(path) : nil }
end

describe "a computer behind a web server on it (plan 2622, CH8)" do
  it "answers a pull by code, and nothing is kept from there" do
    cws_behind do |home, url, rig, dir|
      identity, verdict = CwsClient.authenticate(url, home.gate.code)
      verdict.should eq(Burl::Serve::KnownHosts::Verdict::Unpinned)
      identity.public_key.should eq(home.pair.public_key)
      CwsClient.fetch(url, home.gate.code, File.join(dir, "pulled.burl"), identity: identity).bytes.should be > 0
      rig.passed.map(&.first).should eq(["GET /host", "GET /burl"])
      rig.passed.each { |_, headers| headers[Burl::Serve::Host::VIA_HTTPS_HEADER]?.should eq("1") }
      cws_kept.should eq({nil, nil})
    end
  end

  it "takes a notebook that is sent, by code" do
    cws_behind do |home, url, rig, dir|
      copy = File.join(dir, "sent.burl")
      home.db.publish_snapshot_to(copy)
      CwsClient.send(url, home.gate.code, copy).nothing_to_do.should be_true
      rig.passed.map(&.first).should eq(["POST /receive"])
    end
  end

  # The length such a server gives is the packed answer's, not the text's.
  it "is understood when the web server packs its answers" do
    cws_behind do |home, url, rig, dir|
      rig.packs = true
      identity, _ = CwsClient.authenticate(url, home.gate.code)
      CwsClient.fetch(url, home.gate.code, File.join(dir, "pulled.burl"), identity: identity).bytes.should be > 0
      copy = File.join(dir, "sent.burl")
      home.db.publish_snapshot_to(copy)
      CwsClient.send(url, home.gate.code, copy).nothing_to_do.should be_true
      rig.passed.map(&.first).should eq(["GET /host", "GET /burl", "POST /receive"])
    end
  end

  # A burl that says nothing about the address it was given is told that it
  # is too old, and so is one whose web server takes the mark off.
  it "turns away what does not say it was asked at an https address" do
    cws_behind do |home, url, rig, _|
      rig.drop << Burl::Serve::Host::VIA_HTTPS_HEADER
      refused = expect_raises(CwsClient::Refused) { CwsClient.authenticate(url, home.gate.code) }
      refused.status.should eq(426)
      refused.detail.to_s.should start_with("Your burl is too old for ")
    end
  end

  it "stops at another key than the one kept, and keeps that one" do
    cws_behind do |home, url, _, _|
      Burl::Serve::KnownHosts.pin!("localhost", Burl::Serve::HostKeyPair.generate.fingerprint)
      before = cws_kept
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { CwsClient.authenticate(url, home.gate.code) }
      # What a paired asker signs names the kept key, so this home turns it away.
      expect_raises(CwsClient::Refused) { CwsClient.authenticate(url, home.signed, roots: [home.signer.root]) }
      cws_kept.should eq(before)
    end
  end

  # On the channel a later statement by the kept root moves the key.
  it "keeps no other key on its root's statement either" do
    ChannelRig.config do
      home, earlier, later = ChannelRig.signer("nixos"), Burl::Serve::HostKeyPair.generate, Burl::Serve::HostKeyPair.generate
      offered = ->(pair : Burl::Serve::HostKeyPair, at : Int64) do
        CwsClient::Identity.new(nil, pair.fingerprint, "nixos", nil, pair.public_key, Burl::Serve::HostStatement.make(home, pair, at))
      end
      meet = ->(url : String, keep : Bool) do
        seen = Burl::Serve::KnownHostKeys.recognized_at(url, offered.call(later, 1_800_000_100_i64), [home.root],
          Burl::Serve::KnownHosts.path, Burl::Serve::KnownHostKeys.path)
        Burl::Serve::KnownHostKeys.meet!(url, seen, [home.root], keep: keep)
      end
      Burl::Serve::KnownHosts.pin!("localhost", earlier.fingerprint)
      Burl::Serve::KnownHostKeys.meet!("https://localhost", offered.call(earlier, 1_800_000_000_i64), [home.root])
      before = cws_kept
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { meet.call("https://localhost", false) }
      cws_kept.should eq(before)
      meet.call("http://localhost", true).moved?.should be_true
    end
  end

  it "goes on by code where only an old key is kept, and leaves that key as it is" do
    cws_behind do |home, url, _, _|
      Burl::Serve::KnownHosts.pin!("localhost", Burl::Serve::HostKey.generate.fingerprint)
      before = cws_kept
      CwsClient.authenticate(url, home.gate.code)[1].should eq(Burl::Serve::KnownHosts::Verdict::Unpinned)
      cws_kept.should eq(before)
    end
  end

  it "answers a paired asker that kept its key, and what is kept stays as it was" do
    cws_behind do |home, url, rig, _|
      Burl::Serve::KnownHosts.pin!("localhost", home.pair.fingerprint)
      before = cws_kept
      identity, _ = CwsClient.authenticate(url, home.signed, roots: [home.signer.root])
      identity.meeting.not_nil!.new_key?.should be_true
      rig.passed.map(&.first).should eq(["GET /nonce", "GET /host"])
      rig.passed.last[1].has_key?(Burl::Serve::Host::CODE_HEADER).should be_false
      cws_kept.should eq(before)
    end
  end
end

# A phone's record for `home` at `url`, by the fingerprint `pinned`, with the
# new key `kept`; the phone's credential there.
private def cws_paired(dir : String, url : String, home : Burl::Identity::DeviceSigner, phone : Burl::Identity::DeviceSigner,
                       pinned : String, kept : String?, notebook : String = "a1" * 16) : CwsClient::Signed
  made_at = kept ? 1_800_000_000_i64 : nil
  host = Burl::PhoneEngine::PairedHost.new(pinned, url, kept, kept ? home.root.fingerprint : nil, made_at)
  paired = Burl::PhoneEngine::Paired.new(home.root.fingerprint, "nixos", home.root.public_key, pinned, url,
    Time.utc(2026, 12, 22), notebook, [host])
  Burl::PhoneEngine.keep_record!(dir, paired)
  Burl::PhoneEngine.bind!(File.join(dir, "notebook"), paired, dir)
  Burl::PhoneEngine.credential(File.join(dir, "notebook"), dir, phone, url)
end

private def cws_records(dir : String) : Array(String)
  Dir.glob(File.join(dir, "**", "*.json")).sort!.map { |path| File.read(path) }
end

# A phone keeps a computer's key in its pairing's record and has no pin for
# an https address, so the record alone stops it there.
describe "a paired phone at an https address (plan 2622, CH8)" do
  it "syncs with the computer whose key its record keeps" do
    cws_behind do |home, url, rig, dir|
      path = File.join(dir, "phone.burl")
      Burl::PhoneEngine.pull_first(url, home.gate.code, home.note.stable_id, path)
      Burl::Serve::KnownHosts.fingerprint_for("localhost").should be_nil
      credential = cws_paired(dir, url, home.signer, home.phone, home.pair.fingerprint, home.pair.fingerprint)
      before = cws_records(dir)
      engine = Burl::PhoneEngine.open(path, "pixel", dir)
      begin
        engine.sync(url, credential, home.note.stable_id).answers.should eq(0)
      ensure
        engine.close
      end
      rig.passed.map(&.first).should contain("GET /roots")
      cws_records(dir).should eq(before)
      cws_kept.should eq({nil, nil})
    end
  end

  it "stops at a computer whose key is not signed" do
    ChannelRig.config do |dir|
      ChannelRig.home(sign: false) do |home|
        WebServerRig.open(home.url) do |url, rig|
          credential = cws_paired(dir, url, home.signer, home.phone, home.pair.fingerprint, nil)
          stop = expect_raises(CwsClient::HomeNotSigned) { CwsClient.authenticate(url, credential) }
          stop.message.should eq("nixos has not signed its key. Sign its key on nixos, then sync again. Nothing was sent or fetched.")
          rig.passed.map(&.first).should eq(["GET /nonce", "GET /host"])
        end
      end
    end
  end

  # No key is proved to a phone there, so a pin that reads as the key the
  # answer names is no match for it. On the channel it is.
  it "does not take the key an answer names for the pinned one" do
    cws_behind do |home, url, _rig, dir|
      old, kept = home.host.host_key.fingerprint, home.pair.fingerprint
      Burl::Serve::KnownHosts.pin!("localhost", kept)
      Burl::Serve::KnownHosts.pin!("127.0.0.1", kept)
      expect_raises(Burl::Serve::KnownHosts::Mismatch) do
        CwsClient.authenticate(url, cws_paired(dir, url, home.signer, home.phone, old, kept))
      end
      CwsClient.authenticate(home.url, cws_paired(dir, home.url, home.signer, home.phone, old, kept))[1].matched?.should be_true
    end
  end

  # The web server could write the notebook's id into the answer itself.
  it "takes no new address there for a record that holds no new key, and keeps the one it has" do
    cws_behind do |home, url, _rig, dir|
      old = home.host.host_key.fingerprint
      id = CwsClient.identify(home.url, home.gate.code).notebook.not_nil!
      cws_paired(dir, "http://192.0.2.9:7373", home.signer, home.phone, old, nil, id)
      before = cws_records(dir)
      move = ->(to : String) { Burl::PhoneEngine.move_address(File.join(dir, "notebook"), dir, to, home.phone) }
      move.call(url).should eq(Burl::PhoneEngine::AddressMove::Other)
      cws_records(dir).should eq(before)
      # The control: the same computer at its own address.
      move.call(home.url).should eq(Burl::PhoneEngine::AddressMove::Same)
    end
  end

  # The answer is another computer's, proved by that computer's own key. In
  # the second round it also sends the old key the pairing was made by, which
  # every asker was once given.
  it "stops at a computer whose key is not the one its record keeps" do
    ChannelRig.config do |dir|
      home, phone = ChannelRig.signer("nixos"), ChannelRig.signer("Galaxy S24")
      kept, old = Burl::Serve::HostKeyPair.generate, Burl::Serve::HostKey.generate
      {nil, old}.each do |sent|
        other = Burl::Serve::HostKeyPair.generate
        server = HTTP::Server.new do |context|
          next context.response.print(Random::Secure.hex(16)) if context.request.path == "/nonce"
          nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]
          sent.try { |key| context.response.headers[Burl::Serve::Host::PROOF_HEADER] = key.proof(nonce) }
          context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = other.sign_reply("GET", "/host", 200, nonce)
          said = {"v" => JSON::Any.new(1_i64), "name" => JSON::Any.new("nixos"),
                  "host_public_key" => JSON::Any.new(Base64.strict_encode(other.public_key))}
          sent.try { |key| said["key"] = JSON::Any.new(key.hex) }
          context.response.print(said.to_json)
        end
        port = server.bind_tcp("127.0.0.1", 0).port
        spawn { server.listen }
        Fiber.yield
        begin
          WebServerRig.open("http://127.0.0.1:#{port}") do |url, rig|
            credential = cws_paired(dir, url, home, phone, sent ? old.fingerprint : kept.fingerprint, kept.fingerprint)
            before = cws_records(dir)
            stop = sent ? Burl::Serve::KnownHosts::Mismatch : CwsClient::OtherHost
            raised = begin
              CwsClient.authenticate(url, credential)
              nil
            rescue ex
              ex
            end
            raised.class.should eq(stop)
            rig.passed.map(&.first).should eq(["GET /nonce", "GET /host"])
            cws_records(dir).should eq(before)
          end
        ensure
          server.close
        end
      end
    end
  end
end

describe "the warning at an https address (plan 2622, CH8)" do
  it "says what the web server can do, by what is kept and what is sent" do
    ChannelRig.config do
      url = "https://localhost:8443"
      CwsClient.web_server_warning(url, code: true).should eq(CWS_NEVER_MET)
      CwsClient.web_server_warning(url, code: false).should eq(CWS_SIGNS)
      # An old key does not say who answers there.
      Burl::Serve::KnownHosts.pin!("localhost", Burl::Serve::HostKey.generate.fingerprint)
      CwsClient.web_server_warning(url, code: true).should eq(CWS_NEVER_MET)
      File.write(Burl::Serve::KnownHosts.path, "localhost #{Burl::Serve::HostKeyPair.generate.fingerprint}\n")
      CwsClient.web_server_warning(url, code: true).should eq(CWS_KEPT)
      CwsClient.web_server_warning("HTTPS://localhost", code: true).should eq(CWS_KEPT)
      {"http://localhost:7373", "localhost:7373", ""}.each { |other| CwsClient.web_server_warning(other, code: true).should be_nil }
    end
  end

  it "is the terminal's first line, before anything is sent" do
    cws_behind do |home, url, rig, _|
      stdout = CwsFirstWrite.new(-> { rig.passed.size })
      Burl::CLI.run(["roots", url, "--code=#{home.gate.code}"], stdout, IO::Memory.new).should eq(Burl::CLI::OK)
      stdout.to_s.lines.first.should eq(CWS_NEVER_MET)
      stdout.asked_before.should eq(0)
      stdout.to_s.should contain("(not pinned: a web server answers at #{url})")
      printed = IO::Memory.new
      Burl::CLI.run(["roots", home.url, "--code=#{home.gate.code}"], printed, IO::Memory.new).should eq(Burl::CLI::OK)
      printed.to_s.should_not contain("web server")
    end
  end
end

# An output that remembers how many requests had gone when it was first written.
private class CwsFirstWrite < IO::Memory
  getter asked_before : Int32? = nil

  def initialize(@asked : -> Int32)
    super()
  end

  def write(slice : Bytes) : Nil
    @asked_before ||= @asked.call
    super
  end
end
