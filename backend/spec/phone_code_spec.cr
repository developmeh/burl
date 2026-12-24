require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/phone_code"
require "./support/on_channel"

# SLICE PHONECODE: a paired phone asks home for the six digits with
# `POST /code` and reads them again with `GET /code`. Who gets them, and what
# asking does to the showing, at a router and at a Serve. Each "no" stands beside the same
# question asked by a phone that does get a code, so no example can pass
# because nothing works. The gate's clock is one the spec moves; the digits
# themselves follow the real clock.
#
# The answer is JSON: `code` (null when none shows), `changes_in` (seconds
# until the digits change), `shows_for` (seconds the code goes on showing),
# `browser_waits` (whether a browser that types it waits for Allow), `pairing`
# (whether home can pair a phone or a computer) and `ended` (why none shows: "hidden", "expired", or
# null when none has shown).

private class PhoneCodeClock
  property now = Time.utc(2026, 12, 22, 9, 0, 0)

  def proc : Proc(Time)
    -> { @now }
  end
end

private def phone_code_key(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

# A serving home linked both ways with `phone`. The file also holds
# `stranger`, linked with nobody, and `half`, which home never signed back.
private class PhoneCodeHome
  getter db : Burl::Database
  getter gate : Burl::Serve::Gate
  getter clock : PhoneCodeClock
  getter log = IO::Memory.new
  getter home : Burl::Identity::DeviceSigner = phone_code_key("nixos")
  getter phone : Burl::Identity::DeviceSigner = phone_code_key("pixel")
  getter stranger : Burl::Identity::DeviceSigner = phone_code_key("stranger")
  getter half : Burl::Identity::DeviceSigner = phone_code_key("half")
  getter stopped = Set(String).new
  getter host : Burl::Serve::Host
  @closed = false

  def initialize(@db, @router : Bool, @mount : String, signed_home : Bool)
    @clock = PhoneCodeClock.new
    @gate = Burl::Serve::Gate.new(clock: @clock.proc, on_demand: true)
    Burl::WriteTransaction.open(@db.db) do |conn|
      [@home, @phone, @stranger, @half].each { |key| Burl::Identity.record_root!(conn, key.root) }
    end
    link!(@phone)
    Burl::Identity::Link.sign_half!(@db.db, @half, @home.root.fingerprint)
    root = @home.root
    stopped = @stopped
    @host = Burl::Serve::Host.new(@db, @gate, log: @log, mount: @mount, pairing: true,
      router: @router, home_root: -> { root.as(Burl::Identity::Root?) }, stopped: ->(key : String) { stopped.includes?(key) })
    spec_sign_key!(@host, @home) if signed_home
    @host.bind("127.0.0.1", 0)
  end

  # The same notebook and keys served again, as after a restart: a new gate
  # with a secret of its own, and nothing remembered.
  def restart! : Nil
    @host.close
    root = @home.root
    @gate = Burl::Serve::Gate.new(clock: @clock.proc, on_demand: true)
    @host = Burl::Serve::Host.new(@db, @gate, log: @log, mount: @mount, pairing: true,
      host_key: @host.host_key, router: @router, home_root: -> { root.as(Burl::Identity::Root?) })
    spec_sign_key!(@host, @home)
    @host.bind("127.0.0.1", 0)
    host = @host
    spawn { host.listen }
    Fiber.yield
  end

  def link!(key : Burl::Identity::DeviceSigner) : Nil
    Burl::WriteTransaction.open(@db.db) { |conn| Burl::Identity.record_root!(conn, key.root) }
    Burl::Identity::Link.sign_half!(@db.db, @home, key.root.fingerprint)
    Burl::Identity::Link.sign_half!(@db.db, key, @home.root.fingerprint)
  end

  # Closing twice raises, and one example closes home early.
  def close : Nil
    @host.close unless @closed
    @closed = true
  end

  def path : String
    "#{@mount}/code"
  end

  def nonce : String
    OnChannel.get("#{@host.base_url}#{@mount}/nonce").body
  end

  # What a signed request to `/code` carries. Each argument is what one
  # example gets wrong.
  def signed(method : String, as key : Burl::Identity::DeviceSigner = @phone, path : String = self.path,
             nonce : String = self.nonce, host_key : String = @host.host_key.pair.fingerprint,
             web_server : Bool = false) : HTTP::Headers
    statement = Burl::Serve::SignedRequest.statement(method, path, Burl::Serve::SignedRequest::EMPTY_BODY,
      host_key, nonce, web_server: web_server)
    Burl::Serve::SignedRequest.headers(key.root.fingerprint, key.sign(statement), nonce)
  end

  def send(method : String, headers : HTTP::Headers) : HTTP::Client::Response
    OnChannel.exec(method, "#{@host.base_url}#{path}", headers)
  end

  def ask(as key : Burl::Identity::DeviceSigner = @phone) : HTTP::Client::Response
    send("POST", signed("POST", key))
  end

  def read(as key : Burl::Identity::DeviceSigner = @phone) : HTTP::Client::Response
    send("GET", signed("GET", key))
  end
end

private def with_phone_code_home(router : Bool = true, mount : String = "/n/recipes", signed_home : Bool = true, &)
  with_test_db do |db|
    # A config of its own: a phone's request pins home's key for 127.0.0.1,
    # and every other spec's home is at that address. `spec_helper`'s
    # around_each puts the variable back.
    ENV["XDG_CONFIG_HOME"] = File.tempname("pc").tap { |dir| Dir.mkdir_p(dir) }
    Burl::Notes.new(db.db).create(nil, "Start", body: "Start")
    db.save
    home = PhoneCodeHome.new(db, router, mount, signed_home)
    spawn { home.host.listen }
    Fiber.yield
    begin
      yield home
    ensure
      home.close
    end
  end
end

private def phone_code_answer(response : HTTP::Client::Response) : JSON::Any
  response.status_code.should eq(200)
  JSON.parse(response.body)
end

# The digits in an answer are the ones home shows, read on both sides of the
# request because they may change between the two.
private def phone_code_as_home(home : PhoneCodeHome, & : -> HTTP::Client::Response) : JSON::Any
  before = home.gate.code
  answer = phone_code_answer(yield)
  [before, home.gate.code].should contain(answer["code"].as_s)
  answer
end

# No digits, no word on whether a code shows, and none started.
private def phone_code_none(home : PhoneCodeHome, response : HTTP::Client::Response, status : Int32) : Nil
  response.status_code.should eq(status)
  response.body.should_not match(/\d{6}/)
  response.body.should_not contain("shows_for")
  response.headers["X-Burl-Code-State"]?.should be_nil
end

describe "a paired phone asks for the code: who gets it (PHONECODE)" do
  it "gives a linked phone the digits home shows, at a router" do
    with_phone_code_home do |home|
      answer = phone_code_as_home(home) { home.ask }
      answer["changes_in"].as_i.should be_close(home.gate.seconds_remaining, 2)
      answer["shows_for"].as_i.should eq(300)
      answer["browser_waits"].as_bool.should be_true
      answer["pairing"].as_bool.should be_true
      phone_code_as_home(home) { home.read }
    end
  end

  it "gives them at a Serve too, where a browser does not wait" do
    with_phone_code_home(router: false, mount: "") do |home|
      answer = phone_code_as_home(home) { home.ask }
      answer["shows_for"].as_i.should eq(300)
      answer["browser_waits"].as_bool.should be_false
      phone_code_as_home(home) { home.read }
    end
  end

  {"POST", "GET"}.each do |method|
    it "gives none to a #{method} that no linked phone signed for this request, whether or not a code shows" do
      with_phone_code_home do |home|
        ended = phone_code_key("ended")
        home.link!(ended)
        # The control for the key ended below: it is given the code first.
        phone_code_as_home(home) { home.ask(ended) }
        Burl::Identity::Link.revoke_key!(home.db.db, home.home, ended.root.fingerprint)
        other = method == "POST" ? "GET" : "POST"
        [true, false].each do |showing|
          showing ? home.gate.show! : home.gate.hide!
          {
            "a key linked with nobody"       => home.signed(method, home.stranger),
            "a key home never signed back"   => home.signed(method, home.half),
            "a key that was ended"           => home.signed(method, ended),
            "a signature for another path"   => home.signed(method, path: "/n/recipes/roots"),
            "a signature for another verb"   => home.signed(other),
            "a signature for another home"   => home.signed(method, host_key: "v2:another"),
            "a signature for the other road" => home.signed(method, web_server: true),
            "a nonce home never issued"      => home.signed(method, nonce: Random::Secure.hex(16)),
          }.each do |what, headers|
            response = home.send(method, headers)
            fail "#{what} got #{response.status_code}: #{response.body}" unless response.status_code == 401
            phone_code_none(home, response, 401)
          end
          home.gate.showing?.should eq(showing)
        end
        # The control: the same request, signed by the linked phone.
        home.gate.show!
        phone_code_as_home(home) { home.send(method, home.signed(method)) }
      end
    end

    it "gives none to a #{method} with the right code, a browser's sign-in or an import link in place of a signature" do
      with_phone_code_home(router: false, mount: "") do |home|
        home.gate.show!
        cookie = "#{Burl::Serve::Host.session_cookie_name("")}=#{home.gate.mint_session(from: "127.0.0.1")}"
        # A link is minted by the host alone, for a browser that is signed in.
        minted = OnChannel.get("#{home.host.base_url}/import-link", HTTP::Headers{"Cookie" => cookie}).headers["Location"]
        link = minted.split("/").last.split("?").first
        code = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => home.gate.code}
        # The controls: each of the three opens what it is for.
        OnChannel.get("#{home.host.base_url}/roots", code).status_code.should eq(200)
        OnChannel.get("#{home.host.base_url}/roots", HTTP::Headers{"Cookie" => cookie}).status_code.should eq(200)
        OnChannel.get("#{home.host.base_url}/host", HTTP::Headers{"Authorization" => "Bearer #{link}"}).status_code.should eq(200)

        [code, HTTP::Headers{"Cookie" => cookie}, HTTP::Headers{"Authorization" => "Bearer #{link}"}, HTTP::Headers.new].each do |headers|
          phone_code_none(home, home.send(method, headers), 401)
        end
        phone_code_as_home(home) { home.send(method, home.signed(method)) }
      end
    end

    it "gives none to a #{method} sent a second time" do
      with_phone_code_home do |home|
        home.gate.show!
        headers = home.signed(method)
        phone_code_as_home(home) { home.send(method, headers) }
        phone_code_none(home, home.send(method, headers), 401)
      end
    end

    it "gives none to a #{method} from a phone on the Stop list, and starts none" do
      with_phone_code_home do |home|
        home.stopped << home.phone.root.fingerprint
        phone_code_none(home, home.send(method, home.signed(method)), 403)
        home.gate.showing?.should be_false
        home.stopped.clear
        phone_code_as_home(home) { home.ask }
      end
    end

    it "gives none to a #{method} off burl's own connection, with a good signature" do
      with_phone_code_home do |home|
        home.gate.show!
        url = "#{home.host.base_url}#{home.path}"
        # In clear, as an old app or a stranger's proxy would send it.
        phone_code_none(home, HTTP::Client.exec(method, url, home.signed(method, web_server: true)), 426)
        # Passed on by a web server on this computer: a reason of its own.
        headers = home.signed(method, web_server: true)
        headers[Burl::Serve::Host::VIA_HTTPS_HEADER] = "1"
        passed_on = HTTP::Client.exec(method, url, headers)
        phone_code_none(home, passed_on, 403)
        # The same reason with no code showing, so it does not tell.
        home.gate.hide!
        headers = home.signed(method, web_server: true)
        headers[Burl::Serve::Host::VIA_HTTPS_HEADER] = "1"
        HTTP::Client.exec(method, url, headers).body.should eq(passed_on.body)
        home.gate.showing?.should be_false
        phone_code_as_home(home) { home.ask }
      end
    end

    it "gives none to a #{method} while home's key is not signed" do
      with_phone_code_home(signed_home: false) do |home|
        phone_code_none(home, home.send(method, home.signed(method)), 409)
        home.gate.showing?.should be_false
        spec_sign_key!(home.host, home.home)
        phone_code_as_home(home) { home.ask }
      end
    end
  end

  # Home trusts Dana, and Dana trusts home back; an assistant works under home's
  # key. Neither is one of this person's own computers or phones.
  it "gives none to a person added with Add a person, nor to an assistant's key" do
    with_phone_code_home do |home|
      home.gate.show!
      dana, assistant = phone_code_key("dana"), phone_code_key("assistant")
      Burl::Identity::Trust.record!(home.db.db, home.home, dana.root.fingerprint, "trusted",
        key: dana.root.public_key, name: "dana")
      Burl::Identity::Trust.record!(home.db.db, dana, home.home.root.fingerprint, "trusted",
        key: home.home.root.public_key, name: "nixos")
      home.db.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
        assistant.root.fingerprint, assistant.root.public_key, "assistant")
      [dana, assistant].each do |key|
        phone_code_none(home, home.ask(key), 401)
        phone_code_none(home, home.read(key), 401)
      end
      phone_code_as_home(home) { home.ask }
    end
  end

  # The specs that walk these lists then ask `/code` too: 426 in clear, and
  # what each method gets.
  it "is on the route lists, for GET and for POST" do
    Burl::Serve::Host::ROUTES.should contain("/code")
    Burl::Serve::Host::NON_GET_ROUTES.should contain("/code")
    with_phone_code_home do |home|
      home.send("DELETE", home.signed("DELETE")).status_code.should eq(405)
    end
  end

  it "is not kept by anything on the way, and is in no log line" do
    with_phone_code_home do |home|
      response = home.ask
      response.headers["Cache-Control"].should eq("no-store")
      read = home.read
      read.headers["Cache-Control"].should eq("no-store")
      codes = [response, read].map { |answer| phone_code_answer(answer)["code"].as_s }
      home.log.to_s.should contain("/code") # the request is logged
      codes.each { |code| home.log.to_s.should_not contain(code) }
    end
  end
end

describe "a paired phone asks for the code: what asking does at a router (PHONECODE)" do
  it "starts the 5 minutes when no code shows, and reading never does" do
    with_phone_code_home do |home|
      none = phone_code_answer(home.read)
      none["code"].raw.should be_nil
      none["ended"].raw.should be_nil
      home.gate.showing?.should be_false

      phone_code_as_home(home) { home.ask }
      home.gate.showing_seconds_left.should eq(300)
    end
  end

  it "joins a code that shows, and leaves its end where it was" do
    with_phone_code_home do |home|
      home.gate.show!
      number = home.gate.showing_now
      home.clock.now += 2.minutes
      3.times { phone_code_as_home(home) { home.ask }["shows_for"].as_i.should eq(180) }
      home.gate.showing_now.should eq(number)

      # Asking until the end does not carry it past the end.
      home.clock.now += 3.minutes
      home.gate.showing?.should be_false
    end
  end

  it "leaves a pairing under way as it was" do
    with_phone_code_home do |home|
      home.gate.show!
      url = "#{home.host.base_url}/n/recipes"
      laptop = phone_code_key("laptop")
      met = Burl::Serve::Client.pair_home(url, home.gate.code, met: OnChannel.met(url))
      checked = met.confirm(Burl::Identity::Words.list(home.home.root.fingerprint).not_nil![met.position]).not_nil!

      phone_code_as_home(home) { home.ask }

      Burl::Serve::Client.pair_request(url, laptop, checked)
      home.host.pair_requests.map(&.root.fingerprint).should eq([laptop.root.fingerprint])
    end
  end

  it "says that home hid the code, and shows one again when it is asked to" do
    with_phone_code_home do |home|
      phone_code_as_home(home) { home.ask }
      first = home.gate.showing_now
      home.gate.hide!
      hidden = phone_code_answer(home.read)
      hidden["code"].raw.should be_nil
      hidden["ended"].as_s.should eq("hidden")
      home.gate.showing?.should be_false

      phone_code_as_home(home) { home.ask }["shows_for"].as_i.should eq(300)
      home.gate.showing_now.should_not eq(first)
    end
  end

  it "says that the 5 minutes are over, and shows one again when it is asked to" do
    with_phone_code_home do |home|
      phone_code_as_home(home) { home.ask }
      home.clock.now += 5.minutes
      over = phone_code_answer(home.read)
      over["code"].raw.should be_nil
      over["ended"].as_s.should eq("expired")
      phone_code_as_home(home) { home.ask }
    end
  end

  # Nothing else keeps a phone that asks all day from keeping a code showing all
  # day, and somebody guessing at it.
  it "starts at most 10 showings in 24 hours for all phones together, until home shows one or the day has passed" do
    {"home shows one", "the day has passed"}.each do |freed|
      with_phone_code_home do |home|
        tablet = phone_code_key("tablet")
        home.link!(tablet)
        phones = {home.phone, tablet}
        10.times do |i|
          phone_code_as_home(home) { home.ask(phones[i % 2]) }
          # Joining a code that shows is not counted.
          phone_code_as_home(home) { home.ask(phones[(i + 1) % 2]) }
          home.clock.now += 6.minutes
        end
        phones.each do |phone|
          home.ask(phone).body.should_not match(/\d{6}/)
          home.gate.showing?.should be_false
        end
        if freed == "home shows one"
          home.gate.show!
          home.gate.hide!
        else
          home.clock.now += 24.hours
        end
        phone_code_as_home(home) { home.ask }
        home.gate.showing?.should be_true
      end
    end
  end

  it "forgets the showing and why it ended when home starts again" do
    with_phone_code_home do |home|
      phone_code_as_home(home) { home.ask }
      home.gate.hide!
      phone_code_answer(home.read)["ended"].as_s.should eq("hidden") # the control
      phone_code_as_home(home) { home.ask }
      home.restart!
      after = phone_code_answer(home.read)
      after["code"].raw.should be_nil
      after["ended"].raw.should be_nil
      phone_code_as_home(home) { home.ask }
    end
  end
end

# What the phone's app is handed: home's answer, or which of its sheets says
# there is none (`CodeSheet.No`). Asked of a Serve, as the phone keeps one
# address for one notebook.
private def phone_code_engine(home : PhoneCodeHome, show : Bool, as key = home.phone) : JSON::Any
  # As the app builds it: what the phone's record keeps of home, so home's
  # signed key is one it can meet.
  store = File.tempname("ps").tap { |dir| Dir.mkdir_p(dir) }
  root = home.home.root
  paired = Burl::PhoneEngine::Paired.new(root.fingerprint, "nixos", root.public_key,
    home.host.host_key.pair.fingerprint, home.host.base_url, Time.utc, "a1" * 16)
  Burl::PhoneEngine.keep_record!(store, paired)
  record = Burl::PhoneEngine::RecordPins.new(store, paired.key)
  credential = Burl::Serve::Client::Signed.new(key, home.host.host_key.pair.fingerprint, "nixos",
    address: home.host.base_url, pairing: record)
  JSON.parse(Burl::PhoneEngine.code_asked(home.host.base_url, credential, show))
end

describe "what the phone's app is told (PHONECODE)" do
  it "puts the digits in no trace, at home or at the phone" do
    spans = [] of Burl::OTel::Span
    sink = ->(span : Burl::OTel::Span) { spans << span; nil }
    with_phone_code_home(router: false, mount: "") do |home|
      Burl::Trace.with_tracer(Burl::OTel::Tracer.new(sink)) do
        digits = phone_code_engine(home, show: true)["code"].as_s
        phone_code_engine(home, show: false)["code"].as_s
        spans.should_not be_empty
        spans.each(&.inspect.should_not(contain(digits)))
      end
    end
  end

  it "is home's digits when it asks, and starts none when it only reads" do
    with_phone_code_home(router: false, mount: "") do |home|
      read = phone_code_engine(home, show: false)
      read["code"].raw.should be_nil
      home.gate.showing?.should be_false

      shown = phone_code_engine(home, show: true)
      shown["code"].as_s.should match(/\A\d{6}\z/)
      shown["shows_for"].as_i.should eq(300)
    end
  end

  it "names a stopped phone and one that is not paired" do
    with_phone_code_home(router: false, mount: "") do |home|
      phone_code_engine(home, show: true, as: home.stranger)["no"].as_s.should eq("unpaired")
      home.stopped << home.phone.root.fingerprint
      phone_code_engine(home, show: true)["no"].as_s.should eq("stopped")
      home.gate.showing?.should be_false
    end
  end

  it "names a home whose key is not signed" do
    with_phone_code_home(router: false, mount: "", signed_home: false) do |home|
      phone_code_engine(home, show: true)["no"].as_s.should eq("not_signed")
    end
  end

  it "names a home that does not answer" do
    with_phone_code_home(router: false, mount: "") do |home|
      url = home.host.base_url
      credential = Burl::Serve::Client::Signed.new(home.phone, home.host.host_key.pair.fingerprint, address: url)
      home.close
      said = JSON.parse(Burl::PhoneEngine.code_asked(url, credential, show: true))
      said["no"].as_s.should eq("no_answer")
      # Refused at once: nothing was waited, so the sheet names no time.
      said["waited"].raw.should be_nil
    end
  end

  it "gives the connection's own limit to a connection that was never made" do
    [true, false].each do |asked|
      ran_out = -> { raise Burl::Serve::Client::ConnectTimeout.new("timed out") }
      ex = expect_raises(Burl::Serve::Client::Unreachable) do
        asked ? Burl::Serve::Client.silent_is_unreachable("http://127.0.0.1:1") { ran_out.call } : Burl::PhoneEngine.reach("http://127.0.0.1:1") { ran_out.call }
      end
      ex.waited.should eq(Burl::Serve::Client::CONNECT_TIMEOUT)
    end
  end

  it "says how long it waited for a home that took the connection and went silent" do
    silent = TCPServer.new("127.0.0.1", 0)
    was = Burl::Serve::Client.idle_timeout
    Burl::Serve::Client.idle_timeout = 1.second
    begin
      with_phone_code_home(router: false, mount: "") do |home|
        url = "http://127.0.0.1:#{silent.local_address.port}"
        credential = Burl::Serve::Client::Signed.new(home.phone, home.host.host_key.pair.fingerprint, address: url)
        said = JSON.parse(Burl::PhoneEngine.code_asked(url, credential, show: true))
        said["no"].as_s.should eq("no_answer")
        said["waited"].as_i.should eq(1)
      end
    ensure
      Burl::Serve::Client.idle_timeout = was
      silent.close
    end
  end
end
