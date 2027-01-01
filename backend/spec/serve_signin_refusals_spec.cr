require "./spec_helper"
require "digest/sha256"
require "../src/burl/serve"
require "./support/channel_rig"

# SIGNINSPANS (plan 411), the decisions a host takes around its gate. Every
# way a request can be turned away for its credential is one
# `burl.serve.signin` span that names the true reason, and no span is made
# while the gate's lock is held.

private NOISE_BYTES = 48 * 1024 * 1024

# The spans an example made, and whether one was made under the gate's lock:
# asking the gate for its sign-ins takes that lock, which raises if this
# fiber holds it already.
private class SigninSink
  getter spans = [] of Burl::OTel::Span
  getter? locked = false
  property gate : Burl::Serve::Gate? = nil

  def take(span : Burl::OTel::Span) : Nil
    return unless span.name == "burl.serve.signin"
    begin
      @gate.try(&.sessions_held)
    rescue
      @locked = true
    end
    @spans << span
  end

  def verdicts : Array(String)
    @spans.map(&.attributes["burl.signin.verdict"].to_s)
  end

  def reasons : Array(String)
    @spans.compact_map { |span| span.attributes["burl.signin.reason"]?.try(&.to_s) }
  end

  # What the block adds, and nothing before it.
  def during(&) : Array(String)
    @spans.clear
    yield
    verdicts
  end
end

private def with_signin_sink(&)
  sink = SigninSink.new
  Burl::Trace.with_tracer(Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { sink.take(span); nil })) { yield sink }
  sink.locked?.should be_false
end

private def with_refusal_host(sink : SigninSink, *, router : Bool = false, big : Bool = false,
                              pairing : Bool = true, mount : String = "",
                              home : Burl::Identity::Root? = nil,
                              gate : Burl::Serve::Gate = Burl::Serve::Gate.new(on_demand: true), &)
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    bytes = Random.new(7).random_bytes(big ? NOISE_BYTES : 16)
    Burl::Attachments.new(db.db).add(note.id, "a.bin", bytes)
    db.save
    gate.show!
    sink.gate = gate
    host = Burl::Serve::Host.new(db, gate, log: nil, router: router, mount: mount, forks_enabled: true,
      pairing: pairing, home_root: -> { home.as(Burl::Identity::Root?) })
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, Digest::SHA256.hexdigest(bytes)
    ensure
      host.close unless host.closed?
    end
  end
end

private def code_header(code : String) : HTTP::Headers
  HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}
end

private def cookie_of(response : HTTP::Client::Response) : HTTP::Headers
  HTTP::Headers{"Cookie" => response.headers["Set-Cookie"].split(';').first}
end

private def bearer(token : String) : HTTP::Headers
  HTTP::Headers{"Authorization" => "Bearer #{token}"}
end

private def status(host : Burl::Serve::Host, path : String, headers : HTTP::Headers = HTTP::Headers.new) : Int32
  OnChannel.get("#{host.base_url}#{path}", headers: headers.dup).status_code
end

# A `POST /pair` with a token, and a body that is no pair request: what
# admits or turns away the token comes first.
private def post_token(host : Burl::Serve::Host, token : String) : Int32
  uri = URI.parse(host.base_url)
  OnChannel.new(uri) do |http|
    http.post("/pair", headers: HTTP::Headers{Burl::Serve::Host::PAIR_ASK_HEADER => token}, body: "{}").status_code
  end
end

# A request on a connection that is not the channel: one span, which says
# nothing of what was carried or whether it was right.
private def turned_away(sink : SigninSink, host : Burl::Serve::Host, path : String, headers : HTTP::Headers) : Nil
  sink.during { HTTP::Client.get("#{host.base_url}#{path}", headers: headers).status_code.should eq(426) }
    .should eq(["signed_refused"])
  sink.reasons.should eq(["too_old"])
  sink.spans.first.attributes.has_key?("burl.signin.failures").should be_false
end

# A machine that can sign its half of a pair.
private def asker(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

# `me`'s `POST /pair` with the code itself and no token, for the home that
# `home` describes (`GET /pair`'s answer).
private def post_pair(host : Burl::Serve::Host, code : String, me : Burl::Identity::DeviceSigner, home : JSON::Any) : Int32
  half = me.sign(Burl::Identity::Link.statement(home["notebook"].as_s, me.root.fingerprint, home["fingerprint"].as_s))
  body = {root: {fingerprint: me.root.fingerprint, public_key: Base64.strict_encode(me.root.public_key), name: me.root.name},
          half: Base64.strict_encode(half)}.to_json
  OnChannel.post("#{host.base_url}/pair", headers: code_header(code), body: body).status_code
end

private def fake_root : Burl::Identity::Root
  key = Random::Secure.random_bytes(32)
  Burl::Identity::Root.new(Burl::Identity.fingerprint(key), key, "home", "")
end

describe "Serve's sign-in spans (SIGNINSPANS), around the gate" do
  it "says a sign-in made as access ended was not kept, with no count" do
    with_signin_sink do |sink|
      gate = Burl::Serve::Gate.new
      sink.gate = gate
      let_in = gate.access_number
      gate.end_access!
      token = ""
      sink.during { token = gate.mint_session(let_in: let_in) }.should eq(["session_access_ended"])
      sink.spans.first.attributes.has_key?("burl.signin.sessions_held").should be_false
      gate.valid_session?(token).should be_false
    end
  end

  it "says a reply was cut off because access was ended, once" do
    with_signin_sink do |sink|
      with_refusal_host(sink, big: true) do |host, gate, hash|
        headers = code_header(gate.code)
        headers["Connection"] = "close"
        uri = URI.parse(host.base_url)
        socket = OnChannel.socket(uri.hostname.not_nil!, uri.port.not_nil!)
        begin
          sink.spans.clear
          HTTP::Request.new("GET", "/file/#{hash}", headers).to_io(socket)
          socket.flush
          socket.read(Bytes.new(64 * 1024)).should be > 0
          host.end_code_access!
          IO.copy(socket, IO::Memory.new) rescue nil
          400.times do
            break if sink.verdicts.includes?("access_ended")
            sleep 25.milliseconds
          end
        ensure
          socket.close rescue nil
        end
        sink.verdicts.should eq(["code_admitted", "access_ended"])
      end
    end
  end

  it "says a code that is Show a code's was turned away as that" do
    with_signin_sink do |sink|
      secret = Burl::Totp.secret
      with_refusal_host(sink, gate: Burl::Serve::Gate.new(secret, on_demand: true)) do |host, gate, _|
        host.person_gate_for = -> { Burl::Serve::Gate.new(secret, on_demand: true) }
        host.person_pairing = true
        sink.during { status(host, "/burl", code_header(gate.code)).should eq(401) }
          .should eq(["code_for_show_a_code"])
      end
    end
  end

  it "says why a host that takes no code turned one away" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, gate, _|
        host.pairing_only = true
        sink.during { status(host, "/burl", code_header(gate.code)).should eq(409) }
          .should eq(["serve_code_off"])
      end
      with_refusal_host(sink, pairing: false) do |host, gate, _|
        sink.during { status(host, "/pair", code_header(gate.code)).should eq(409) }
          .should eq(["pairing_no_window"])
      end
      with_refusal_host(sink) do |host, gate, _|
        sink.during { status(host, "/pair?kind=person", code_header(gate.code)).should eq(409) }
          .should eq(["code_not_showing"])
      end
    end
  end

  it "says a pairing token was taken, or that its showing ended" do
    with_signin_sink do |sink|
      with_refusal_host(sink, home: fake_root) do |host, gate, _|
        reply = OnChannel.get("#{host.base_url}/pair", headers: code_header(gate.code))
        token = JSON.parse(reply.body)["ask"].as_s
        sink.during { post_token(host, token).should eq(400) }.should eq(["token_admitted"])
        gate.hide!
        gate.show!
        sink.during { post_token(host, token).should eq(401) }.should eq(["token_showing_ended"])
      end
    end
  end

  it "says a second machine with a code another's request used was turned away as that" do
    with_signin_sink do |sink|
      with_refusal_host(sink, home: fake_root) do |host, gate, _|
        code = gate.code
        home = JSON.parse(OnChannel.get("#{host.base_url}/pair", headers: code_header(code)).body)
        post_pair(host, code, asker("laptop"), home).should eq(202)
        # The gate admits the code, and the request it came with is turned away.
        sink.during { post_pair(host, code, asker("desk"), home).should eq(401) }
          .should eq(["code_admitted", "code_taken"])
      end
    end
  end

  it "says a person's request that came with a machine's token was turned away as that" do
    with_signin_sink do |sink|
      with_refusal_host(sink, home: fake_root) do |host, _, _|
        headers = HTTP::Headers{Burl::Serve::Host::PAIR_ASK_HEADER => "a-token"}
        sink.during do
          OnChannel.post("#{host.base_url}/pair", headers: headers, body: %({"kind": "person"})).status_code.should eq(401)
        end.should eq(["token_not_for_person"])
      end
    end
  end

  it "says a link was taken, is not one, or has expired" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, gate, _|
        signed_in = OnChannel.post("#{host.base_url}/session", form: {"code" => gate.code})
        location = OnChannel.get("#{host.base_url}/import-link", headers: cookie_of(signed_in)).headers["Location"]
        link = location.split('/').last.split('?').first
        sink.during { status(host, "/host", bearer(link)).should eq(200) }.should eq(["link_admitted"])
        sink.during { status(host, "/burl", bearer("nonsense")).should eq(401) }.should eq(["link_refused"])
        gate.hide!
        sink.during { status(host, "/burl", bearer(link)).should eq(410) }.should eq(["link_expired"])
      end
    end
  end

  it "says a post from another page was turned away, and nothing of its code" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, gate, _|
        headers = HTTP::Headers{"Origin" => "http://elsewhere.example", "Content-Type" => "application/x-www-form-urlencoded"}
        sink.during do
          OnChannel.post("#{host.base_url}/session", headers: headers, body: "code=#{gate.code}").status_code.should eq(403)
        end.should eq(["other_page"])
      end
    end
  end

  # A burl's request that came unencrypted is turned away (CH8), and
  # what it carried is used up. That is one span, whatever it carried.
  it "says an unencrypted request was turned away, with nothing on it" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, _, _|
        turned_away(sink, host, "/code", HTTP::Headers.new)
      end
    end
  end

  it "says the same of a right code sent unencrypted, which is then used up" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, gate, _|
        code = gate.code
        turned_away(sink, host, "/titles", code_header(code))
        sink.during { status(host, "/titles", code_header(code)).should eq(401) }.should eq(["code_reused"])
      end
    end
  end

  it "says the same of a wrong code sent unencrypted, which still counts as a failure" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, gate, _|
        before = Time.utc
        turned_away(sink, host, "/titles", code_header(gate.code == "000000" ? "111111" : "000000"))
        {gate.failures(before), gate.failures}.max.should eq(1)
      end
    end
  end

  it "says the same of a link's token sent unencrypted, which is then spent" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, gate, _|
        signed_in = OnChannel.post("#{host.base_url}/session", form: {"code" => gate.code})
        location = OnChannel.get("#{host.base_url}/import-link", headers: cookie_of(signed_in)).headers["Location"]
        link = location.split('/').last.split('?').first
        turned_away(sink, host, "/host", bearer(link))
        sink.during { status(host, "/host", bearer(link)).should eq(401) }.should eq(["link_refused"])
      end
    end
  end

  it "names a signed request turned away before its signature is read" do
    with_signin_sink do |sink|
      with_refusal_host(sink) do |host, _, _|
        sink.during { status(host, "/code").should eq(401) }.should eq(["signed_refused"])
        sink.reasons.should eq(["unsigned"])

        signer = HTTP::Headers{Burl::Serve::SignedRequest::SIGNER_HEADER => "x"}
        sink.during do
          OnChannel.post("#{host.base_url}/fork", headers: signer, body: "a body").status_code.should eq(401)
        end.should eq(["signed_refused"])
        sink.reasons.should eq(["body"])

        sink.during { HTTP::Client.get("#{host.base_url}/code").status_code.should eq(426) }.should eq(["signed_refused"])
        sink.reasons.should eq(["too_old"])
        via = HTTP::Headers{Burl::Serve::Host::VIA_HTTPS_HEADER => "1"}
        sink.during { HTTP::Client.get("#{host.base_url}/code", headers: via).status_code.should eq(403) }.should eq(["signed_refused"])
        sink.reasons.should eq(["web_server"])
      end
    end
  end

  it "says a router's sign-in is not allowed yet, never that it was held" do
    with_signin_sink do |sink|
      gate = Burl::Serve::Gate.new(on_demand: true, who: "router")
      with_refusal_host(sink, router: true, mount: "/n/recipes", gate: gate) do |host, _, _|
        base = "#{host.base_url}/n/recipes"
        cookie = cookie_of(OnChannel.post("#{base}/session", form: {"code" => gate.code}))
        sink.during { OnChannel.get("#{base}/burl", headers: cookie.dup).status_code.should eq(401) }
          .should eq(["session_not_allowed", "code_missing"])
        sink.during { OnChannel.get("#{base}/", headers: cookie.dup).status_code.should eq(200) }
          .should eq(["session_not_allowed"])
      end
    end
  end

  it "says a sign-in was turned away because too many wait" do
    with_signin_sink do |sink|
      gate = Burl::Serve::Gate.new(on_demand: true, who: "router")
      with_refusal_host(sink, router: true, mount: "/n/recipes", gate: gate) do |host, _, _|
        base = "#{host.base_url}/n/recipes"
        Burl::Serve::SignIns::CAP.times { |n| host.sign_ins.not_nil!.wait!("nonce-#{n}", "127.0.0.1").should_not be_nil }
        sink.during { OnChannel.post("#{base}/session", form: {"code" => gate.code}).status_code.should eq(429) }
          .should eq(["code_admitted", "session_started", "sign_in_full"])
      end
    end
  end
end
