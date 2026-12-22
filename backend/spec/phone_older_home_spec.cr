require "./spec_helper"
require "../src/burl/phone_pair"

# Plan 2622, HK6c (FRAMES -- HK6, F5a to F5d; Paul, questions 2 and 4;
# rulings R1, Q1 to Q5 in PLAN -- HK6). The phone at a computer whose /host
# offers no new key, the one an older burl serves:
#
# - An add from one it never met stops with "Update burl on <computer>,
#   then add it again.", with a key or without one, and nothing is pinned
#   or pulled. GET /pair is read first, so a pairing the phone keeps for
#   the notebook is known (HK4's "then connect again." is that case's,
#   host_key_move_spec).
# - An add with a key at one it pinned before pulls unpaired, as R1 lets a
#   pull by code go on, and says the pair sentence once pulled.
# - Pair stops before GET /pair, pinned or not: "Update burl on <home>,
#   then pair again."
# - An offer, a first pull and a sync by code stop the same, each in the
#   phone's words, never the desk's "then pull again.".
#
# And home's accepted poll whose statement does not check is its own
# answer, "not-signed", with nothing kept (F5c), and an offer carries the
# fingerprint of the new key a computer offers (F5d).

private HK6C_CODE = "000000"

private def hk6c_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def hk6c_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    end
  end
end

# What known_hosts holds for `host`, or nil.
private def hk6c_pin(host : String = "127.0.0.1") : String?
  Burl::Serve::KnownHosts.fingerprint_for(host)
end

# A computer on `ip` named nixos, with a root that asks for a word. With
# `new_key` it offers its key pair's public half and signs /host and
# /titles, as a current build does; without, it answers as an older one.
# `pairing` false answers GET /pair with the 409 of a home with identity
# off, and `post_refused` answers POST /pair with a 401, as a home that
# stopped showing its code does. Each request is kept as "<method>
# <path>", and POST /pair is counted.
private class Hk6cStandIn
  getter key = Burl::Serve::HostKey.generate
  getter paths = [] of String
  getter posts = 0

  def initialize(@signer : Burl::Identity::DeviceSigner, @new_key : Bool = false, @pairing : Bool = true, @ip : String = "127.0.0.1",
                 @post_refused : Bool = false)
    @root = @signer.root.as(Burl::Identity::Root)
    @notebook = "0123456789abcdef0123456789abcdef"
    @server = HTTP::Server.new { |context| answer(context) }
  end

  def listen(&)
    address = @server.bind_tcp(@ip, 0)
    spawn { @server.listen }
    Fiber.yield
    begin
      yield "http://#{@ip}:#{address.port}"
    ensure
      @server.close
    end
  end

  private def answer(context : HTTP::Server::Context) : Nil
    request = context.request
    @paths << "#{request.method} #{request.path}"
    if nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?
      context.response.headers[Burl::Serve::Host::PROOF_HEADER] = @key.proof(nonce)
    end
    context.response.content_type = "application/json"
    case {request.method, request.path}
    when {"GET", "/host"}
      host = {"v" => JSON::Any.new(1), "key" => JSON::Any.new(@key.hex), "name" => JSON::Any.new("nixos"),
              "notebook" => JSON::Any.new(@notebook)}
      if @new_key
        sign(context, "/host")
        host["host_public_key"] = JSON::Any.new(Base64.strict_encode(@key.pair.public_key))
      end
      context.response.print(host.to_json)
    when {"GET", "/pair"}
      unless @pairing
        context.response.status_code = 409
        context.response.content_type = "text/plain"
        context.response.print("identity is off on this machine, so nothing can pair with it")
        return
      end
      sent = Burl::Serve::HostStatement.make(@signer, @key.pair, 1_800_000_000_i64) if @new_key
      context.response.print({fingerprint: @root.fingerprint, public_key: Base64.strict_encode(@root.public_key),
                              name: @root.name, notebook: @notebook, check: true, ask: "token",
                              host_statement: sent.try { |signed| {made_at: signed.made_at, signature: Base64.strict_encode(signed.signature)} }}.to_json)
    when {"POST", "/pair"}
      @posts += 1
      if @post_refused
        context.response.status_code = 401
        context.response.content_type = "text/plain"
        context.response.print("nixos is not showing a code. Press Show a code on the router, then type the code it shows.")
        return
      end
      context.response.status_code = 202
      context.response.print({id: "1", poll: "p"}.to_json)
    when {"GET", "/titles"}
      sign(context, "/titles") if @new_key
      context.response.print({notes: [{id: "n1", parent: nil, title: "Start", count: 1}]}.to_json)
    else
      context.response.status_code = 404
    end
  end

  private def sign(context : HTTP::Server::Context, resource : String) : Nil
    nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]? || ""
    context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = @key.pair.sign_reply("GET", resource, 200, nonce)
  end
end

private record Hk6cHome, db : Burl::Database, host : Burl::Serve::Host, gate : Burl::Serve::Gate,
  signer : Burl::Identity::DeviceSigner, active : Burl::Note

# A home on loopback, a real Serve host for one notebook, whose root is
# `signer`'s.
private def hk6c_home(signer : Burl::Identity::DeviceSigner, &)
  with_test_db do |db|
    active = Burl::Notes.new(db.db).create(nil, "Active", body: "The subtree the phone holds.")
    db.save
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, signer.root) }
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
        home_root: -> { signer.root.as(Burl::Identity::Root?) },
        stopped: ->(_fp : String) { false }, pairing: true, host_key: Burl::Serve::HostKey.generate)
      spec_sign_key!(host, signer)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield Hk6cHome.new(db, host, gate, signer, active)
      ensure
        host.close
      end
    end
  end
end

private HK6C_ADD  = "Update burl on nixos, then add it again."
private HK6C_PAIR = "Update burl on nixos, then pair again."
private HK6C_SYNC = "Update burl on nixos, then sync again. Nothing was sent or fetched."

describe "an add from a computer never met that offers no new key (plan 2622, HK6c, F5a)" do
  it "stops with Paul's sentence, with a key or without one, and pins and pulls nothing" do
    [hk6c_signer("Galaxy S24"), nil].each do |phone|
      hk6c_env do |app|
        home = Hk6cStandIn.new(hk6c_signer("nixos"))
        home.listen do |url|
          connected = Burl::PhoneEngine.connect(url, HK6C_CODE, app, phone, app)
          connected.stop.should eq(HK6C_ADD)
          connected.checking.should be_nil
          connected.kept.should be_nil
          connected.problem.should be_nil
        end
        home.paths.should eq(["GET /host", "GET /pair"])
        home.posts.should eq(0)
        hk6c_pin.should be_nil
      end
    end
  end

  it "stops the same at one that cannot pair (409)" do
    hk6c_env do |app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"), pairing: false)
      home.listen do |url|
        Burl::PhoneEngine.connect(url, HK6C_CODE, app, hk6c_signer("Galaxy S24"), app).stop.should eq(HK6C_ADD)
      end
      home.paths.should eq(["GET /host", "GET /pair"])
      hk6c_pin.should be_nil
    end
  end

  it "goes on as before at one that offers its new key: a word to check, and nothing pinned yet" do
    hk6c_env do |app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"), new_key: true)
      home.listen do |url|
        connected = Burl::PhoneEngine.connect(url, HK6C_CODE, app, hk6c_signer("Galaxy S24"), app)
        connected.stop.should be_nil
        connected.checking.should_not be_nil
      end
      hk6c_pin.should be_nil
    end
  end
end

describe "an add with a key at a computer pinned before that offers no new key (plan 2622, HK6c, Q3 and R1)" do
  it "asks for no word and sends no request, and says the pair sentence for after the pull" do
    hk6c_env do |app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"))
      home.listen do |url|
        Burl::Serve::KnownHosts.check!(url, home.key.fingerprint)
        connected = Burl::PhoneEngine.connect(url, HK6C_CODE, app, hk6c_signer("Galaxy S24"), app)
        connected.stop.should be_nil
        connected.checking.should be_nil
        connected.problem.should eq(HK6C_PAIR)
      end
      home.posts.should eq(0)
      hk6c_pin.should eq(home.key.fingerprint)
    end
  end
end

describe "Pair at a computer that offers no new key (plan 2622, HK6c, F5b)" do
  it "stops before GET /pair with Paul's sentence, pinned or not" do
    hk6c_env do |_app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"))
      home.listen do |url|
        2.times do
          expect_raises(Burl::Serve::Client::OlderHome, HK6C_PAIR) { Burl::PhoneEngine.pair_meet(url, HK6C_CODE) }
          Burl::Serve::KnownHosts.check!(url, home.key.fingerprint)
        end
      end
      home.paths.should eq(["GET /host", "GET /host"])
    end
  end
end

describe "the phone's offer, first pull and sync by code at a computer never met that offers no new key (plan 2622, HK6c)" do
  it "stops the offer and the first pull with the add sentence, never the pull sentence, and pins nothing" do
    hk6c_env do |app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"))
      home.listen do |url|
        expect_raises(Burl::Serve::Client::OlderHome, HK6C_ADD) { Burl::PhoneEngine.offer(url, HK6C_CODE) }
        path = File.join(app, "pulled.burl")
        expect_raises(Burl::Serve::Client::OlderHome, HK6C_ADD) do
          Burl::PhoneEngine.pull_first(url, HK6C_CODE, "0123456789abcdef", path)
        end
        File.exists?(path).should be_false
      end
      home.paths.should eq(["GET /host", "GET /host"])
      hk6c_pin.should be_nil
    end
  end

  it "stops a sync by code with the sync sentence, before anything is sent (Q1)" do
    hk6c_env do |app|
      hk6c_home(hk6c_signer("nixos")) do |home|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(home.host.base_url, home.gate.code, home.active.stable_id, path)
        older = Hk6cStandIn.new(hk6c_signer("nixos"), ip: "127.0.0.2")
        older.listen do |url|
          engine = Burl::PhoneEngine.open(path, "Galaxy S24", app)
          begin
            expect_raises(Burl::Serve::Client::OlderHome, HK6C_SYNC) do
              engine.sync(url, HK6C_CODE, home.active.stable_id)
            end
          ensure
            engine.close
          end
        end
        older.paths.should eq(["GET /host"])
        hk6c_pin("127.0.0.2").should be_nil
      end
    end
  end

  it "meets one pinned before as before, with the old key (R1)" do
    hk6c_env do |_app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"))
      home.listen do |url|
        Burl::Serve::KnownHosts.check!(url, home.key.fingerprint)
        offer = Burl::PhoneEngine.offer(url, HK6C_CODE)
        offer.fingerprint.should eq(home.key.fingerprint)
        offer.key_fingerprint.should be_nil
      end
    end
  end
end

describe "the phone's offer names the new key a computer offers (plan 2622, HK6c, F5d)" do
  it "carries the key pair's fingerprint beside the old key's" do
    hk6c_env do |_app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"), new_key: true)
      home.listen do |url|
        offer = Burl::PhoneEngine.offer(url, HK6C_CODE)
        offer.fingerprint.should eq(home.key.fingerprint)
        offer.key_fingerprint.should eq(Burl::Serve::HostKeyPair.fingerprint_of(home.key.pair.public_key))
      end
    end
  end
end

describe "the phone's poll when home accepts but its statement does not check (plan 2622, HK6c, F5c)" do
  it "answers not-signed when the statement names another key, and keeps and binds nothing" do
    hk6c_env do |app|
      signer = hk6c_signer("nixos")
      hk6c_home(signer) do |home|
        phone = hk6c_signer("Galaxy S24")
        connected = Burl::PhoneEngine.connect(home.host.base_url, home.gate.code, app, phone, app)
        asking = spec_phone_send(connected, phone).not_nil!
        home.host.host_statement = Burl::Serve::HostStatement::Held.new(signer.root.fingerprint,
          Burl::Serve::HostStatement.make(signer, Burl::Serve::HostKeyPair.generate, Time.utc.to_unix))
        home.host.accept_pair!(asking.ticket.id, signer)
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("not-signed")
        Burl::PhoneEngine.paired(app, app).should be_nil
        Burl::PhoneEngine.pairings(app).should be_empty
      end
    end
  end

  it "answers the same when the statement is older than the one GET /pair sent" do
    hk6c_env do |app|
      signer = hk6c_signer("nixos")
      hk6c_home(signer) do |home|
        pair = home.host.host_key.pair
        home.host.host_statement = Burl::Serve::HostStatement::Held.new(signer.root.fingerprint,
          Burl::Serve::HostStatement.make(signer, pair, Time.utc.to_unix))
        phone = hk6c_signer("Galaxy S24")
        connected = Burl::PhoneEngine.connect(home.host.base_url, home.gate.code, app, phone, app)
        asking = spec_phone_send(connected, phone).not_nil!
        home.host.host_statement = Burl::Serve::HostStatement::Held.new(signer.root.fingerprint,
          Burl::Serve::HostStatement.make(signer, pair, Time.utc.to_unix - 3600))
        home.host.accept_pair!(asking.ticket.id, signer)
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("not-signed")
        Burl::PhoneEngine.paired(app, app).should be_nil
      end
    end
  end

  it "still answers accepted when the statement checks" do
    hk6c_env do |app|
      signer = hk6c_signer("nixos")
      hk6c_home(signer) do |home|
        phone = hk6c_signer("Galaxy S24")
        connected = Burl::PhoneEngine.connect(home.host.base_url, home.gate.code, app, phone, app)
        asking = spec_phone_send(connected, phone).not_nil!
        home.host.accept_pair!(asking.ticket.id, signer)
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("accepted")
        Burl::PhoneEngine.paired(app, app).should_not be_nil
      end
    end
  end
end

describe "a pair request that does not go (plan 2622, HK6c, Q2)" do
  it "pins nothing when home answers POST /pair with a refusal, after the word matched" do
    hk6c_env do |app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"), new_key: true, post_refused: true)
      home.listen do |url|
        phone = hk6c_signer("Galaxy S24")
        connected = Burl::PhoneEngine.connect(url, HK6C_CODE, app, phone, app)
        expect_raises(Burl::Serve::Client::Refused) { spec_phone_send(connected, phone) }
      end
      home.posts.should eq(1)
      hk6c_pin.should be_nil
    end
  end

  it "still compares a pin already kept before it sends, and sends nothing to a machine that does not match it" do
    hk6c_env do |app|
      home = Hk6cStandIn.new(hk6c_signer("nixos"), new_key: true)
      home.listen do |url|
        phone = hk6c_signer("Galaxy S24")
        connected = Burl::PhoneEngine.connect(url, HK6C_CODE, app, phone, app)
        Burl::Serve::KnownHosts.check!(url, "SHA256:somebodyelse")
        expect_raises(Burl::Serve::KnownHosts::Mismatch) { spec_phone_send(connected, phone) }
      end
      home.posts.should eq(0)
      hk6c_pin.should eq("SHA256:somebodyelse")
    end
  end
end
