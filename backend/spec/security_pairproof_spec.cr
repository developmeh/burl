require "./spec_helper"
require "../src/burl/phone_pair"
require "../src/burl/router"
require "./support/before_save"
require "./support/holding_read"

# Plan 2583, PF8: the asker sends nothing until a person has typed one of
# home's words, read off home's own screen. Every home here is a
# `Serve::Host` or a stand-in on loopback, over scratch files, with HOME and
# XDG pointed into a scratch directory.

private PPROOF_CODE = "000000"

private def pproof_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def pproof_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

# A machine that answers at an address and is not the home a person means.
# It takes any code and answers the pair routes as a home would, with its own
# key, accepting at once. Its /host offers its new key, as a current build's
# does: a code meeting one that offers none stops there (plan 2622, HK6a).
# `checks` false answers as a build before the word check did.
private class PproofStandIn
  getter signer : Burl::Identity::DeviceSigner
  # How many pair requests reached it.
  getter posts = 0

  @server : HTTP::Server

  def initialize(@signer : Burl::Identity::DeviceSigner, @notebook : String = "0123456789abcdef0123456789abcdef",
                 @checks : Bool = true)
    @key = Burl::Serve::HostKey.generate
    @asker = ""
    @server = StandIn.on_channel(@key.pair) { |context| answer(context) }
  end

  def listen(&)
    address = @server.bind_tcp("127.0.0.1", 0)
    spawn { @server.listen }
    Fiber.yield
    begin
      yield "http://127.0.0.1:#{address.port}"
    ensure
      @server.close
    end
  end

  private def answer(context : HTTP::Server::Context) : Nil
    request = context.request
    if nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?
      context.response.headers[Burl::Serve::Host::PROOF_HEADER] = @key.proof(nonce)
    end
    context.response.content_type = "application/json"
    root = @signer.root
    case {request.method, request.path}
    when {"GET", "/host"}
      nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]? || ""
      context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = @key.pair.sign_reply("GET", "/host", 200, nonce)
      context.response.print({v: 1, key: @key.hex, host_public_key: Base64.strict_encode(@key.pair.public_key),
                              name: "nixos", notebook: @notebook}.to_json)
    when {"GET", "/pair"}
      answer = {"fingerprint" => JSON::Any.new(root.fingerprint), "public_key" => JSON::Any.new(Base64.strict_encode(root.public_key)),
                "name" => JSON::Any.new(root.name), "notebook" => JSON::Any.new(@notebook)}
      if @checks
        answer["check"] = JSON::Any.new(true)
        answer["ask"] = JSON::Any.new("token")
        sent = Burl::Serve::HostStatement.make(@signer, @key.pair, 1_800_000_000_i64)
        answer["host_statement"] = JSON::Any.new({"made_at"   => JSON::Any.new(sent.made_at),
                                                  "signature" => JSON::Any.new(Base64.strict_encode(sent.signature))})
      end
      context.response.print(answer.to_json)
    when {"POST", "/pair"}
      @posts += 1
      @asker = JSON.parse(request.body.not_nil!.gets_to_end)["root"]["fingerprint"].as_s
      context.response.status_code = 202
      context.response.print({id: "1", poll: "p"}.to_json)
    when {"GET", "/pair/1"}
      half = @signer.sign(Burl::Identity::Link.statement(@notebook, root.fingerprint, @asker))
      sent = Burl::Serve::HostStatement.make(@signer, @key.pair, 1_800_000_000_i64)
      context.response.print({status: "accepted", half: Base64.strict_encode(half),
                              home: {host_statement: {made_at: sent.made_at, signature: Base64.strict_encode(sent.signature)}}}.to_json)
    else
      context.response.status_code = 404
    end
  end
end

# The word a person reads off `shown`'s own screen when asked for the word
# at `home.position`: what they type, whoever answered as `home`.
private def pproof_word(home : Burl::Serve::Client::PairHome, shown : Burl::Identity::Root) : String
  Burl::Identity::Words.list(shown.fingerprint).not_nil![home.position]
end

# A signer whose five words differ from `other`'s at every position, so a
# word read off one screen is never the other's by chance.
private def pproof_signer_unlike(name : String, other : Burl::Identity::Root) : Burl::Identity::DeviceSigner
  theirs = Burl::Identity::Words.list(other.fingerprint).not_nil!
  loop do
    signer = pproof_signer(name)
    mine = Burl::Identity::Words.list(signer.root.fingerprint).not_nil!
    return signer if mine.zip(theirs).none? { |a, b| a == b }
  end
end

# The desk asker's Pair, in the order the Serve panel runs it: check and pin,
# home's root, the word a person types (read off `shown`'s screen), the
# request, the asked record, one poll, the accepted record. "stopped" when
# the word is not the answering machine's.
private def pproof_desk_pair(db : Burl::Database, me : Burl::Identity::DeviceSigner, url : String,
                             shown : Burl::Identity::Root) : String
  identity, _ = Burl::Serve::Client.authenticate(url, PPROOF_CODE)
  home = Burl::Serve::Client.pair_home(url, PPROOF_CODE, met: OnChannel.met(url))
  checked = home.confirm(pproof_word(home, shown)) || return "stopped"
  ticket = Burl::Serve::Client.pair_request(url, me, checked, identity.public_key)
  Burl::Serve::Client.record_asked!(db.db, me.root, ticket)
  answer = Burl::Serve::Client.pair_poll(url, ticket, me.root.fingerprint)
  if half = answer.home_half
    Burl::Serve::Client.record_accepted!(db.db, me.root, ticket, half)
  end
  db.save
  answer.status
end

# An asker's file and key, the home its person means (`real`, whose screen
# they read), and another machine answering at the address with its own key
# and the asker's notebook id.
private def pproof_asker(checks : Bool = true, &)
  pproof_env do |_app|
    with_test_db do |db|
      me = pproof_signer("laptop")
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, me.root) }
      db.save
      notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
      real = pproof_signer("nixos")
      other = pproof_signer_unlike("nixos", real.root)
      stand_in = PproofStandIn.new(other, notebook, checks)
      stand_in.listen { |url| yield db, me, real, stand_in, url }
    end
  end
end

# A real home with pairing on: its host, gate and root signer.
private def pproof_home(&)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Start", body: "Start")
    db.save
    signer = pproof_signer("nixos")
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, signer.root) }
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil,
      home_root: -> { signer.root.as(Burl::Identity::Root?) }, pairing: true)
    spec_sign_key!(host, signer)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, signer, db
    ensure
      host.close
    end
  end
end

private def pproof_signed_read(url : String, signer : Burl::Identity::Signs, host_fingerprint : String) : Int32
  Burl::Serve::Client.roots(url, Burl::Serve::Client::Signed.new(signer, host_fingerprint))
  200
rescue ex : Burl::Serve::Client::Refused
  ex.status || 0
end

# A build before the word check: `GET /pair` and `POST /pair`, each with the
# code, and no token. The status of the request.
private def pproof_older_ask(host : Burl::Serve::Host, code : String, me : Burl::Identity::DeviceSigner) : Int32
  uri = URI.parse(host.base_url)
  OnChannel.new(uri) do |http|
    home = JSON.parse(http.get("/pair", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}).body)
    half = me.sign(Burl::Identity::Link.statement(home["notebook"].as_s, me.root.fingerprint, home["fingerprint"].as_s))
    body = {root: {fingerprint: me.root.fingerprint, public_key: Base64.strict_encode(me.root.public_key), name: me.root.name},
            half: Base64.strict_encode(half)}.to_json
    http.post("/pair", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code, "Content-Type" => "application/json"}, body: body).status_code
  end
end

describe "pairing asks the person at the asker for one of home's words before it sends anything (plan 2583, PF8)" do
  it "pairs with the home whose word was typed, on the home's Accept, and sends no code with the request (control)" do
    pproof_env do |_app|
      pproof_home do |host, gate, home|
        me = pproof_signer("laptop")
        identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code)
        met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
        met.checks?.should be_true
        checked = met.confirm("  #{pproof_word(met, home.root).upcase} ").not_nil!
        ticket = Burl::Serve::Client.pair_request(host.base_url, me, checked, identity.public_key)
        Burl::Serve::Client.pair_poll(host.base_url, ticket, me.root.fingerprint).status.should eq("waiting")
        host.accept_pair!(ticket.id, home)
        Burl::Serve::Client.pair_poll(host.base_url, ticket, me.root.fingerprint).status.should eq("accepted")
      end
    end
  end

  it "writes no half into the asker's file, and sends nothing, for a machine whose word the person did not type" do
    pproof_asker do |db, me, real, stand_in, url|
      pproof_desk_pair(db, me, url, real.root).should eq("stopped")
      stand_in.posts.should eq(0)
      Burl::Identity::Link.state(db.db, me.root.fingerprint, stand_in.signer.root.fingerprint).should eq(Burl::Identity::Link::State::None)
    end
  end

  it "links with the machine that answered when the person types that machine's own word (the other arm)" do
    pproof_asker do |db, me, _real, stand_in, url|
      pproof_desk_pair(db, me, url, stand_in.signer.root).should eq("accepted")
      stand_in.posts.should eq(1)
      Burl::Identity::Link.state(db.db, me.root.fingerprint, stand_in.signer.root.fingerprint).should eq(Burl::Identity::Link::State::Linked)
    end
  end

  it "admits no signature at the asker's own Serve from a machine whose word the person did not type" do
    pproof_asker do |db, me, real, stand_in, url|
      pproof_desk_pair(db, me, url, real.root)
      host = Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: nil,
        home_root: -> { me.root.as(Burl::Identity::Root?) }, pairing: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        # Both are at 127.0.0.1 here, and a pin has no port.
        Burl::Serve::KnownHosts.unpin!("127.0.0.1")
        pproof_signed_read(host.base_url, stand_in.signer, host.host_key.pair.fingerprint).should eq(401)
      ensure
        host.close
      end
    end
  end

  it "keeps no pairing on the phone, and sends nothing, for a machine whose word the person did not type" do
    pproof_env do |app|
      phone = pproof_signer("Galaxy S24")
      real = pproof_signer("nixos")
      stand_in = PproofStandIn.new(pproof_signer_unlike("nixos", real.root))
      stand_in.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PPROOF_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pproof_word(checking.home, real.root), phone).should be_nil
        stand_in.posts.should eq(0)
        Burl::PhoneEngine.paired(app, app).should be_nil
        Burl::PhoneEngine.pairings(app).should be_empty
      end
    end
  end

  it "sends nothing to a home that shows no words to check" do
    pproof_asker(checks: false) do |db, me, _real, stand_in, url|
      home = Burl::Serve::Client.pair_home(url, PPROOF_CODE, met: OnChannel.met(url))
      home.checks?.should be_false
      expect_raises(Burl::Serve::Client::Error, Burl::Serve::Host::PAIR_HEADLESS) do
        home.confirm(pproof_word(home, stand_in.signer.root))
      end
      stand_in.posts.should eq(0)
      Burl::Identity::Link.state(db.db, me.root.fingerprint, stand_in.signer.root.fingerprint).should eq(Burl::Identity::Link::State::None)
    end
  end

  it "hands the phone nothing to check at a home that shows no words" do
    pproof_env do |app|
      stand_in = PproofStandIn.new(pproof_signer("nixos"), checks: false)
      stand_in.listen do |url|
        Burl::PhoneEngine.connect(url, PPROOF_CODE, app, pproof_signer("Galaxy S24"), app).checking.should be_nil
        stand_in.posts.should eq(0)
      end
    end
  end
end

describe "home takes one machine's pair request for each code (plan 2583, PF8)" do
  it "tells a second machine with the same code to type the one showing now" do
    pproof_env do |_app|
      pproof_home do |host, gate, _home|
        code = gate.code
        first = spec_pair_request(host.base_url, code, pproof_signer("laptop"))
        refused = expect_raises(Burl::Serve::Client::Refused) { spec_pair_request(host.base_url, code, pproof_signer("desk")) }
        refused.status.should eq(401)
        refused.refusal.should eq(Burl::Serve::Host::REFUSED_CODE_USED)
        refused.detail.should eq(Burl::Serve::Host::PAIR_CODE_USED)
        host.pair_requests.map(&.id).should eq([first.id])
      end
    end
  end

  it "lets the same machine ask again with the same code" do
    pproof_env do |_app|
      pproof_home do |host, gate, _home|
        me = pproof_signer("laptop")
        code = gate.code
        spec_pair_request(host.base_url, code, me)
        again = spec_pair_request(host.base_url, code, me)
        host.pair_requests.map(&.id).should eq([again.id])
      end
    end
  end

  it "still takes a request sent with the code and no token, as a build before the word check sends it" do
    pproof_env do |_app|
      pproof_home do |host, gate, _home|
        me = pproof_signer("old phone")
        pproof_older_ask(host, gate.code, me).should eq(202)
        host.pair_requests.map(&.root.fingerprint).should eq([me.root.fingerprint])
      end
    end
  end

  it "takes no request to add a person on a machine's token, whatever code comes with it" do
    pproof_env do |_app|
      pproof_home do |host, gate, _home|
        host.person_pairing = true
        token = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url)).ask.not_nil!
        status = OnChannel.new(URI.parse(host.base_url)) do |http|
          headers = HTTP::Headers{Burl::Serve::Host::PAIR_ASK_HEADER => token, Burl::Serve::Host::CODE_HEADER => "not a code",
                                  "Content-Type" => "application/json"}
          http.post("/pair", headers: headers, body: {kind: "person"}.to_json).status_code
        end
        status.should eq(401)
        host.person_requests.should be_empty
        host.pair_requests.should be_empty
      end
    end
  end

  it "takes no request on a token it did not hand out" do
    pproof_env do |_app|
      pproof_home do |host, gate, home|
        met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
        forged = Burl::Serve::Client::PairHome.new(met.root, met.notebook, "0" * 32, met.position, answered_by: met.answered_by)
        refused = expect_raises(Burl::Serve::Client::Refused) do
          Burl::Serve::Client.pair_request(host.base_url, pproof_signer("laptop"), forged.confirm(pproof_word(forged, home.root)).not_nil!)
        end
        refused.status.should eq(401)
        host.pair_requests.should be_empty
      end
    end
  end
end

describe Burl::Serve::PairAsks do
  it "keeps a token good after its code has changed, and for no longer than a request waits" do
    asks = Burl::Serve::PairAsks.new
    made = Time.utc(2026, 12, 13, 9, 0, 0)
    token = asks.mint("482913", made)
    asks.code_of(token, made + 119.seconds).should eq("482913")
    asks.code_of(token, made + Burl::Serve::PairRequests::LIFETIME).should be_nil
    asks.code_of("not a token", made).should be_nil
    asks.code_of(nil, made).should be_nil
  end

  it "remembers the machine a code held a request for" do
    asks = Burl::Serve::PairAsks.new
    at = Time.utc(2026, 12, 13, 9, 0, 0)
    asks.used?("482913", "SHA256:a", at).should be_false
    asks.used!("482913", "SHA256:a", at)
    asks.used?("482913", "SHA256:a", at).should be_false
    asks.used?("482913", "SHA256:b", at).should be_true
    asks.used?("482913", "SHA256:b", at + Burl::Serve::PairAsks::USED_FOR).should be_false
  end
end

# The desk asker's request, waiting on `host`: its ticket's id and key.
private def pproof_waiting(host : Burl::Serve::Host, gate : Burl::Serve::Gate, home : Burl::Identity::DeviceSigner)
  me = pproof_signer("laptop")
  identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code)
  met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
  checked = met.confirm(pproof_word(met, home.root)).not_nil!
  {me, Burl::Serve::Client.pair_request(host.base_url, me, checked, identity.public_key)}
end

private def pproof_halves(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
end

describe "a machine's pairing or ended key that is committed and whose save is then refused" do
  it "answers the request as accepted: the link is written" do
    pproof_env do |_app|
      pproof_home do |host, gate, home, db|
        me, ticket = pproof_waiting(host, gate, home)
        holding_read(db.path) do
          Burl::WriteTransaction.with_busy_timeout(0) { host.accept_pair!(ticket.id, home) }
        end
        Burl::Serve::Client.pair_poll(host.base_url, ticket, me.root.fingerprint).status.should eq("accepted")
        pproof_halves(db).should eq(2)
      end
    end
  end

  it "answers neither as done where the file went away before the save" do
    pproof_env do |_app|
      pproof_home do |host, gate, home, db|
        me, ticket = pproof_waiting(host, gate, home)
        with_file_gone_at_save(db.path) do
          expect_raises(Burl::PathEmptyRefused) { host.accept_pair!(ticket.id, home) }
        end
        Burl::Serve::Client.pair_poll(host.base_url, ticket, me.root.fingerprint).status.should_not eq("accepted")
        notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
        signature = home.sign(Burl::Identity::Link.revocation_statement(notebook, home.root.fingerprint, me.root.fingerprint))
        with_file_gone_at_save(db.path) do
          expect_raises(Burl::PathEmptyRefused) { host.revoke_key!(me.root.fingerprint, signature) }
        end
      end
    end
  end

  it "answers that the key is ended: the revocation is written" do
    pproof_env do |_app|
      pproof_home do |host, gate, home, db|
        me, ticket = pproof_waiting(host, gate, home)
        host.accept_pair!(ticket.id, home)
        notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
        signature = home.sign(Burl::Identity::Link.revocation_statement(notebook, home.root.fingerprint, me.root.fingerprint))
        holding_read(db.path) do
          Burl::WriteTransaction.with_busy_timeout(0) { host.revoke_key!(me.root.fingerprint, signature).should eq(1) }
        end
        Burl::Identity::Link.revoked?(db.db, me.root.fingerprint).should be_true
      end
    end
  end
end
