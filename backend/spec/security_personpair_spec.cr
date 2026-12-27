require "./spec_helper"
require "../src/burl/serve"

# Adding a person by code: what the shown code and the asker's proof are
# worth beyond the pairing they were made for. Each example has a control
# beside it for what must keep working. Real `Serve::Host` on loopback,
# raw Ed25519 keys, no agent.

private class SecPPKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  # Every statement this key was asked to sign, in order.
  getter signed = [] of Bytes
  @seed : Bytes

  def initialize(name : String)
    key = OpenSSL::PKey::Ed25519.generate
    @seed = key.raw_private_key
    public_key = key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    @signed << statement.dup
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

# Serve's gate, answering every request as if it arrived at `at`, so an
# example that spends a step's attempts stays in that step however long
# its requests take (serve_spec's `PinnedGate`, named for this file).
private class SecPPPinnedGate < Burl::Serve::Gate
  def initialize(@at : Time)
    super()
  end

  def admit(code : String?, at : Time = Time.utc, use_up : Bool = false) : Burl::Serve::Gate::Verdict
    super(code, @at, use_up)
  end
end

# One notebook served on loopback as `home`'s machine, with Show a code
# open when `showing`. `same_secret` gives Show a code's gate Serve's own
# secret, so the two codes are equal at every step; `pairing_only` is a
# host started only to show a code; `pairing` false is a host with
# machine pairing off, as `burl-backend serve` runs.
# `gate` is Serve's own, a fresh one unless an example pins its clock.
private def secpp_serve(home : SecPPKey, showing : Bool = true, same_secret : Bool = false,
                        pairing_only : Bool = false, pairing : Bool = true,
                        gate : Burl::Serve::Gate = Burl::Serve::Gate.new, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, home.root) }
      host = Burl::Serve::Host.new(db, gate, log: nil, pairing: pairing, home_root: -> { home.root.as(Burl::Identity::Root?) })
      host.person_gate_for = -> { Burl::Serve::Gate.new(gate.secret) } if same_secret
      host.pairing_only = pairing_only
      host.bind("127.0.0.1", 0)
      host.person_pairing = showing
      spawn { host.listen }
      Fiber.yield
      begin
        yield host, gate, db
      ensure
        host.close
      end
    ensure
      db.close
    end
  end
end

private def secpp_get(host : Burl::Serve::Host, route : String, headers : HTTP::Headers) : HTTP::Client::Response
  OnChannel.get("#{host.base_url}#{route}", headers: headers)
end

private def secpp_code(gate : Burl::Serve::Gate) : HTTP::Headers
  HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
end

# The code Show a code shows, as the asker types it.
private def secpp_shown(host : Burl::Serve::Host) : HTTP::Headers
  HTTP::Headers{Burl::Serve::Host::CODE_HEADER => host.person_code.not_nil!}
end

# POST /session with `code`, as the sign-in form sends it.
private def secpp_sign_in(host : Burl::Serve::Host, code : String) : HTTP::Client::Response
  OnChannel.post("#{host.base_url}/session",
    headers: HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, body: "code=#{code}")
end

# A sign-in cookie bought with today's code at POST /session.
private def secpp_session(host : Burl::Serve::Host, gate : Burl::Serve::Gate) : String
  posted = secpp_sign_in(host, gate.code)
  posted.status_code.should eq(303)
  posted.headers["Set-Cookie"].split(';').first
end

# A machine's pair request, signed or not: only how far it gets matters.
private def secpp_machine_pair(host : Burl::Serve::Host, headers : HTTP::Headers, asker : SecPPKey) : HTTP::Client::Response
  body = {root: {fingerprint: asker.fingerprint, public_key: Base64.strict_encode(asker.root.public_key), name: asker.root.name},
          half: Base64.strict_encode(Bytes.new(64))}.to_json
  headers = headers.dup
  headers["Content-Type"] = "application/json"
  OnChannel.post("#{host.base_url}#{Burl::Serve::Host::PAIR_ROUTE}", headers: headers, body: body)
end

# A home that is known by its root and by the key that answers at `url`, and
# gave no number: one from before the number.
private def secpp_root_home(url : String, root : Burl::Identity::Root) : Burl::Serve::Client::PairHome
  Burl::Serve::Client::PairHome.new(root, nil, answered_by: OnChannel.met(url).public_key)
end

describe "Adding a person by code: the code Show a code shows (REVIEW 2558 item 6)" do
  # Show a code has a code of its own that adds a person and does nothing
  # else: no pull, no key, no sign-in. This is the acceptance for finding 1.
  it "admits only pairing with the code shown to add a person" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo) do |host, _gate, _db|
      secpp_get(host, "/burl", secpp_shown(host)).status_code.should eq(401)
      secpp_get(host, "/host", secpp_shown(host)).status_code.should eq(401)
      signed_in = secpp_sign_in(host, host.person_code.not_nil!)
      signed_in.status_code.should eq(401)
      signed_in.headers["Set-Cookie"]?.should be_nil
    end
  end

  it "control: the code shown to add a person reads home's root on /pair" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo) do |host, _gate, _db|
      answer = secpp_get(host, "#{Burl::Serve::Host::PAIR_ROUTE}?kind=person", secpp_shown(host))
      answer.status_code.should eq(200)
      JSON.parse(answer.body)["fingerprint"].as_s.should eq(lenovo.fingerprint)
    end
  end

  it "takes only the code shown to add a person, and Serve's code still pulls" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo) do |host, gate, _db|
      secpp_get(host, "#{Burl::Serve::Host::PAIR_ROUTE}?kind=person", secpp_code(gate)).status_code.should eq(401)
      secpp_get(host, "/burl", secpp_code(gate)).status_code.should eq(200)
    end
  end

  # Finding 6: the code shown to add a person opens no machine pairing.
  it "never opens a machine's pair request with the code shown to add a person" do
    lenovo, other = SecPPKey.new("lenovo"), SecPPKey.new("pauls-mbp")
    secpp_serve(lenovo) do |host, _gate, _db|
      secpp_get(host, Burl::Serve::Host::PAIR_ROUTE, secpp_shown(host)).status_code.should eq(401)
      secpp_machine_pair(host, secpp_shown(host), other).status_code.should eq(401)
      host.pair_requests.should be_empty
    end
  end

  it "control: Serve's own code still reaches a machine's pairing" do
    lenovo, other = SecPPKey.new("lenovo"), SecPPKey.new("pauls-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      secpp_get(host, Burl::Serve::Host::PAIR_ROUTE, secpp_code(gate)).status_code.should eq(200)
      # Past the code: refused for its half, not for its code.
      secpp_machine_pair(host, secpp_code(gate), other).status_code.should eq(400)
    end
  end

  # The two codes come from two secrets, and can be equal for a step.
  # While they are, Serve's code is refused, so the shown one never pulls.
  it "refuses Serve's code while it is the code shown to add a person" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo, same_secret: true) do |host, gate, _db|
      host.person_code.should eq(gate.code)
      secpp_get(host, "/burl", secpp_code(gate)).status_code.should eq(401)
      secpp_sign_in(host, gate.code).status_code.should eq(401)
    end
  end

  it "control: the same code pulls once Show a code has closed" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo, same_secret: true) do |host, gate, _db|
      host.person_pairing = false
      host.person_code.should be_nil
      secpp_get(host, "/burl", secpp_code(gate)).status_code.should eq(200)
    end
  end

  # The same with both gates on a clock of their own, far from the real one:
  # the code Show a code shows is told from Serve's at the gate's time.
  it "refuses the shown code at a Serve route when the gates are given a clock" do
    lenovo = SecPPKey.new("lenovo")
    at = Time.utc(2030, 1, 1, 12, 0, 5)
    clock = -> { at }
    secpp_serve(lenovo, showing: false, gate: Burl::Serve::Gate.new(clock: clock)) do |host, gate, _db|
      host.person_gate_for = -> { Burl::Serve::Gate.new(gate.secret, clock: clock) }
      host.person_pairing = true
      host.person_code.should eq(gate.code)
      secpp_get(host, "/burl", secpp_code(gate)).status_code.should eq(401)

      host.person_pairing = false
      secpp_get(host, "/burl", secpp_code(gate)).status_code.should eq(200)
    end
  end

  # Serve's gate answers first. Once its attempts for a step are spent,
  # a Serve route answers the code Show a code shows as it answers any
  # other, and Show a code's gate is never asked.
  it "answers a Serve route alike for the shown code and any other once Serve's attempts are spent" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo, gate: SecPPPinnedGate.new(Time.utc)) do |host, _gate, _db|
      made = [] of Burl::Serve::Gate
      host.person_gate_for = -> { Burl::Serve::Gate.new.tap { |g| made << g } }
      host.person_pairing = false
      host.person_pairing = true
      wrong = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => "wrong"}
      Burl::Serve::Gate::MAX_ATTEMPTS.times do
        secpp_get(host, "/burl", wrong).status_code.should eq(401)
      end
      secpp_get(host, "/burl", wrong).status_code.should eq(429)
      secpp_get(host, "/burl", secpp_shown(host)).status_code.should eq(429)
      secpp_sign_in(host, "wrong").status_code.should eq(429)
      secpp_sign_in(host, host.person_code.not_nil!).status_code.should eq(429)
      made.size.should eq(1)
      made.first.failures.should eq(0)
    end
  end

  # Show a code opened with Serve off starts a host for pairing only:
  # its own gate's code admits nothing, and only the pair routes answer.
  it "serves nothing but pairing on a host started only to show a code" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo, pairing_only: true) do |host, gate, _db|
      secpp_get(host, "/burl", secpp_code(gate)).status_code.should eq(409)
      secpp_get(host, "/", HTTP::Headers.new).status_code.should eq(409)
      secpp_sign_in(host, gate.code).status_code.should eq(409)
      secpp_get(host, Burl::Serve::Host::PAIR_ROUTE, secpp_code(gate)).status_code.should eq(401)
      secpp_get(host, "#{Burl::Serve::Host::PAIR_ROUTE}?kind=person", secpp_shown(host)).status_code.should eq(200)
    end
  end

  # Adding a person answers on Show a code alone: a host with machine
  # pairing off still reads home's root and holds a person's request.
  it "adds a person with the shown code on a host whose machine pairing is off" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo, pairing: false) do |host, _gate, _db|
      secpp_get(host, "#{Burl::Serve::Host::PAIR_ROUTE}?kind=person", secpp_shown(host)).status_code.should eq(200)
      home = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
      Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, dana, home)
      host.person_requests.map(&.root.fingerprint).should eq([dana.fingerprint])
    end
  end

  it "control: a machine's pairing on that host is refused, with Serve's code" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo, pairing: false) do |host, gate, _db|
      answer = secpp_get(host, Burl::Serve::Host::PAIR_ROUTE, secpp_code(gate))
      answer.status_code.should eq(409)
      answer.body.should contain(Burl::Serve::Host::PAIR_HEADLESS)
    end
  end
end

describe "Adding a person by code: what a sign-in made while it shows reaches" do
  # A sign-in bought with the code while Show a code is open ends when it
  # closes, even when Serve stays running.
  it "ends a sign-in made while Show a code was open once it closes" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo) do |host, gate, _db|
      cookie = secpp_session(host, gate)
      host.person_pairing = false
      secpp_get(host, "/burl", HTTP::Headers{"Cookie" => cookie}).status_code.should eq(401)
    end
  end

  it "control: a sign-in made with Show a code closed keeps working" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo, showing: false) do |host, gate, _db|
      cookie = secpp_session(host, gate)
      host.person_pairing = true
      host.person_pairing = false
      secpp_get(host, "/burl", HTTP::Headers{"Cookie" => cookie}).status_code.should eq(200)
    end
  end
end

# A person request body, as `Client.person_request` builds it, with any
# name and any proof.
private def secpp_body(asker : SecPPKey, proof : Bytes, name : String = asker.root.name) : String
  {kind:  "person",
   root:  {fingerprint: asker.fingerprint, public_key: Base64.strict_encode(asker.root.public_key), name: name},
   proof: Base64.strict_encode(proof)}.to_json
end

private def secpp_post_request(host : Burl::Serve::Host, body : String) : HTTP::Client::Response
  headers = secpp_shown(host)
  headers["Content-Type"] = "application/json"
  OnChannel.post("#{host.base_url}#{Burl::Serve::Host::PAIR_ROUTE}", headers: headers, body: body)
end

# The proof the real client sent `home`'s machine in one notebook, as a
# listener on the wire or a relay would hold it.
private def secpp_captured_proof(home : SecPPKey, asker : SecPPKey) : Bytes
  proof = Bytes.empty
  secpp_serve(home) do |host, gate, _db|
    answer = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
    Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, asker, answer)
    proof = host.person_requests.first.half.dup
  end
  proof
end

# A server that takes a person request in a home's place: it keeps the
# body it was sent and answers as a home that held it.
private def secpp_keeps(pair : Burl::Serve::HostKeyPair, &)
  kept = [] of String
  server = StandIn.on_channel(pair) do |context|
    kept << (context.request.body.try(&.gets_to_end) || "")
    context.response.status_code = 202
    context.response.content_type = "application/json"
    context.response.print({id: "kept", poll: "kept"}.to_json)
  end
  bound = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{bound.port}", kept
  ensure
    server.close
  end
end

# The request the client builds for `host`, signed by `asker`, that has
# not reached `host`: a stand-in took it.
private def secpp_unsent_request(host : Burl::Serve::Host, asker : SecPPKey) : String
  body = ""
  home = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
  secpp_keeps(host.host_key.pair) do |url, kept|
    Burl::Serve::Client.person_request(url, host.person_code.not_nil!, asker, home)
    body = kept.first
  end
  body
end

describe "Adding a person by code: what the asker's proof is good for" do
  # A proof made for one request is good for that request only: not
  # again in another notebook the same machine serves, and not under
  # another name.
  it "refuses a person's proof sent again in another notebook of the same machine" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    proof = secpp_captured_proof(lenovo, dana)
    secpp_serve(lenovo) do |other, other_gate, _db|
      secpp_post_request(other, secpp_body(dana, proof)).status_code.should eq(400)
    end
  end

  it "refuses a person's proof sent again under another name" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      home = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
      Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, dana, home)
      proof = host.person_requests.first.half.dup
      secpp_post_request(host, secpp_body(dana, proof, name: "lenovo")).status_code.should eq(400)
    end
  end

  it "control: a fresh request made by the client is held in each notebook" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    2.times do
      secpp_serve(lenovo) do |host, gate, _db|
        home = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
        Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, dana, home)
        host.person_requests.map(&.root.fingerprint).should eq([dana.fingerprint])
      end
    end
  end

  # The name is part of what the asker signed: the request as the client
  # built it is held, and the same request under another name is not.
  it "refuses a request whose name is not the one its proof was made for" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      built = JSON.parse(secpp_unsent_request(host, dana)).as_h
      root = built["root"].as_h
      root["name"].as_s.should eq("dana-mbp")
      renamed = built.merge({"root" => JSON::Any.new(root.merge({"name" => JSON::Any.new("lenovo")}))})
      secpp_post_request(host, renamed.to_json).status_code.should eq(400)
      host.person_requests.should be_empty
    end
  end

  it "control: the request the client built is held when it arrives as built" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      secpp_post_request(host, secpp_unsent_request(host, dana)).status_code.should eq(202)
      host.person_requests.map(&.root.name).should eq(["dana-mbp"])
    end
  end

  # A machine that pairs is handed a token its request rides on. A
  # request to add a person rides on the code, through the gate: with a
  # token it is refused, whatever its body and whatever code comes too.
  it "refuses the request the client built when it arrives with a machine's token and a wrong code" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      built = secpp_unsent_request(host, dana)
      token = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url)).ask.not_nil!
      headers = HTTP::Headers{Burl::Serve::Host::PAIR_ASK_HEADER => token, Burl::Serve::Host::CODE_HEADER => "not a code",
                              "Content-Type" => "application/json"}
      answer = OnChannel.post("#{host.base_url}#{Burl::Serve::Host::PAIR_ROUTE}", headers: headers, body: built)
      answer.status_code.should eq(401)
      host.person_requests.should be_empty
      host.pair_requests.should be_empty
      # The same request with the code Show a code shows and no token is held.
      secpp_post_request(host, built).status_code.should eq(202)
    end
  end

  # A person's asker is never handed a machine's token, so a request to
  # add a person that carries one is not taken, right code or not.
  it "refuses the request the client built when it arrives with the shown code and a machine's token" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      built = secpp_unsent_request(host, dana)
      headers = secpp_shown(host)
      headers[Burl::Serve::Host::PAIR_ASK_HEADER] = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url)).ask.not_nil!
      headers["Content-Type"] = "application/json"
      answer = OnChannel.post("#{host.base_url}#{Burl::Serve::Host::PAIR_ROUTE}", headers: headers, body: built)
      answer.status_code.should eq(401)
      host.person_requests.should be_empty
      host.pair_requests.should be_empty
    end
  end

  # A machine's token is not a code, so Serve's gate never sees it. A
  # burl that has since come to serve nothing but Show a code takes no
  # machine's request on one.
  it "takes no machine's request on a token once it serves nothing but Show a code" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      token = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url)).ask.not_nil!
      riding = HTTP::Headers{Burl::Serve::Host::PAIR_ASK_HEADER => token}
      # Control: on the host as it stands the token is taken, and the
      # request gets as far as its half being read.
      secpp_machine_pair(host, riding, dana).status_code.should eq(400)
      host.pairing_only = true
      answer = secpp_machine_pair(host, riding, dana)
      answer.status_code.should eq(409)
      answer.body.should contain(Burl::Serve::Host::PAIRING_ONLY)
      host.pair_requests.should be_empty
    end
  end

  it "holds the request the client built once, and refuses it when it arrives again" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      built = secpp_unsent_request(host, dana)
      secpp_post_request(host, built).status_code.should eq(202)
      again = secpp_post_request(host, built)
      again.status_code.should eq(400)
      again.body.should contain(Burl::Serve::Host::PERSON_NONCE_GONE)
      host.person_requests.size.should eq(1)
    end
  end

  # The statement from before the number names only the two keys. A home
  # that gives numbers takes it from nobody, with a number in the body
  # or without one: it is not the signature asked for.
  it "refuses the older statement, with a number in the body and without one" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, _db|
      older = dana.sign(Burl::Serve::Host.person_legacy_statement(dana.fingerprint, lenovo.fingerprint))
      bare = secpp_post_request(host, secpp_body(dana, older))
      bare.status_code.should eq(400)
      bare.body.should contain("that proof is not this key's signature")
      given = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!).nonce.not_nil!
      numbered = JSON.parse(secpp_body(dana, older)).as_h.merge({"nonce" => JSON::Any.new(given)})
      answer = secpp_post_request(host, numbered.to_json)
      answer.status_code.should eq(400)
      answer.body.should contain("that proof is not this key's signature")
      host.person_requests.should be_empty
    end
  end

  it "signs the statement that names the notebook, the number and the name when home gives a number" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_serve(lenovo) do |host, gate, db|
      home = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
      notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
      home.notebook.should eq(notebook)
      secpp_keeps(host.host_key.pair) { |url, _kept| Burl::Serve::Client.person_request(url, host.person_code.not_nil!, dana, home) }
      dana.signed.should eq([Burl::Serve::Host.person_statement(notebook, dana.fingerprint, lenovo.fingerprint,
        home.nonce.not_nil!, "dana-mbp")])
    end
  end

  # A home from before the number sends none and checks only the older
  # statement, so that is the one it is sent, with no number in the body.
  it "control: signs the older statement for a home that gives no number" do
    lenovo, dana = SecPPKey.new("lenovo"), SecPPKey.new("dana-mbp")
    secpp_keeps(Burl::Serve::HostKeyPair.generate) do |url, kept|
      Burl::Serve::Client.person_request(url, "000000", dana, secpp_root_home(url, lenovo.root))
      dana.signed.should eq([Burl::Serve::Host.person_legacy_statement(dana.fingerprint, lenovo.fingerprint)])
      JSON.parse(kept.first).as_h.has_key?("nonce").should be_false
    end
  end
end

# The code ends 5 minutes after it is shown, as every other code does.
describe "Adding a person by code: how long the code works" do
  it "shows no code and takes none once 5 minutes have gone, and shows one again when asked" do
    lenovo = SecPPKey.new("lenovo")
    now = Time.utc(2026, 12, 23, 9, 0, 0)
    secpp_serve(lenovo, showing: false) do |host, _gate, _db|
      host.person_gate_for = -> { Burl::Serve::Gate.new(on_demand: true, clock: -> { now }) }
      host.person_pairing = true
      secpp_get(host, "/pair?kind=person", secpp_shown(host)).status_code.should eq(200)
      old = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => host.person_code.not_nil!}

      now += Burl::Serve::Gate::SHOW_FOR - 1.second
      host.person_code.should_not be_nil

      now += 1.second
      host.person_code.should be_nil
      host.person_seconds_remaining.should be_nil
      host.person_pairing?.should be_true
      secpp_get(host, "/pair?kind=person", old).status_code.should eq(409)

      host.show_person_code!
      secpp_get(host, "/pair?kind=person", secpp_shown(host)).status_code.should eq(200)
    end
  end

  it "takes a code that was never typed in time for nothing, not as a guess" do
    lenovo = SecPPKey.new("lenovo")
    now = Time.utc(2026, 12, 23, 9, 0, 0)
    made = [] of Burl::Serve::Gate
    secpp_serve(lenovo, showing: false) do |host, _gate, _db|
      host.person_gate_for = -> { Burl::Serve::Gate.new(on_demand: true, clock: -> { now }).tap { |g| made << g } }
      host.person_pairing = true
      now += Burl::Serve::Gate::SHOW_FOR
      wrong = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => "000000"}
      (Burl::Serve::Gate::MAX_ATTEMPTS + 1).times do
        secpp_get(host, "/pair?kind=person", wrong).status_code.should eq(409)
      end
      made.first.failures.should eq(0)
    end
  end
end
