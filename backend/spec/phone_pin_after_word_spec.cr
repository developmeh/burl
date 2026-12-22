require "./spec_helper"
require "../src/burl/phone_pair"

# Plan 2583, REVIEW 2611 N1 (Paul: "After the word matches"): the phone
# keeps home's host key in known_hosts once a person has typed one of
# home's words, and not before. A home with no words to check is pinned at
# Connect, as before, and a key already pinned is still compared at once.
# Every home here is a stand-in on loopback with its own host key, over a
# scratch HOME.

private PINAFT_CODE = "000000"

private def pinaft_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def pinaft_env(&)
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

# What known_hosts holds for 127.0.0.1, or nil.
private def pinaft_pin : String?
  Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1")
end

# A home at an address: its own host key and root, accepting a request at
# once. It offers its new key and signs /host and /titles, as a current
# home does: what it stands in for is when a host key is pinned, not an
# older build, which the phone now stops at (plan 2622, HK6c). `checks`
# false answers as a build before the word check did;
# `pairing` false answers `GET /pair` with the 409 a home with identity off
# gives. Counts what reached it, and how often today's code came with it.
private class PinaftHome
  getter signer : Burl::Identity::DeviceSigner
  getter key : Burl::Serve::HostKey
  getter paths = [] of String
  getter codes = 0
  getter posts = 0

  @server : HTTP::Server

  def initialize(@signer : Burl::Identity::DeviceSigner, @checks : Bool = true, @pairing : Bool = true,
                 @titles_refused : String? = nil)
    @key = Burl::Serve::HostKey.generate
    @notebook = "0123456789abcdef0123456789abcdef"
    @asker = ""
    @server = StandIn.on_channel(@key.pair) { |context| answer(context) }
  end

  def host_fingerprint : String
    @key.pair.fingerprint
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
    @paths << "#{request.method} #{request.path}"
    @codes += 1 if request.headers[Burl::Serve::Host::CODE_HEADER]?
    if nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?
      context.response.headers[Burl::Serve::Host::PROOF_HEADER] = @key.proof(nonce)
    end
    context.response.content_type = "application/json"
    root = @signer.root
    case {request.method, request.path}
    when {"GET", "/host"}
      sign(context, "GET", "/host", 200)
      context.response.print({v: 1, host_public_key: Base64.strict_encode(@key.pair.public_key),
                              name: "nixos", notebook: @notebook}.to_json)
    when {"GET", "/pair"}
      unless @pairing
        context.response.status_code = 409
        context.response.content_type = "text/plain"
        context.response.print("identity is off on this machine, so nothing can pair with it")
        return
      end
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
    when {"GET", "/titles"}
      if said = @titles_refused
        context.response.status_code = 401
        context.response.content_type = "text/plain"
        context.response.print(said)
        return
      end
      sign(context, "GET", "/titles", 200)
      context.response.print({notes: [{id: "n1", parent: nil, title: "Start", count: 1}]}.to_json)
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

  # Signs the reply with the key pair's private half, as a current home
  # signs each reply to a request with a nonce.
  private def sign(context : HTTP::Server::Context, method : String, resource : String, status : Int32) : Nil
    nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]? || ""
    context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = @key.pair.sign_reply(method, resource, status, nonce)
  end
end

# The word a person reads off `shown`'s own screen, at the position `home` asks for.
private def pinaft_word(home : Burl::Serve::Client::PairHome, shown : Burl::Identity::Root) : String
  Burl::Identity::Words.list(shown.fingerprint).not_nil![home.position]
end

# A signer whose five words differ from `other`'s at every position.
private def pinaft_signer_unlike(name : String, other : Burl::Identity::Root) : Burl::Identity::DeviceSigner
  theirs = Burl::Identity::Words.list(other.fingerprint).not_nil!
  loop do
    signer = pinaft_signer(name)
    mine = Burl::Identity::Words.list(signer.root.fingerprint).not_nil!
    return signer if mine.zip(theirs).none? { |a, b| a == b }
  end
end

describe "the phone keeps home's host key once a word of home's matches (plan 2583, REVIEW 2611 N1)" do
  it "keeps no host key after Connect at a home whose word is still to be typed" do
    pinaft_env do |app|
      home = PinaftHome.new(pinaft_signer("nixos"))
      home.listen do |url|
        Burl::PhoneEngine.connect(url, PINAFT_CODE, app, pinaft_signer("Galaxy S24"), app).checking.should_not be_nil
        pinaft_pin.should be_nil
      end
    end
  end

  # REVIEW 2611 N1b (Paul: "Read titles after the word matches"): until the
  # word matches, home sees today's code on /host and /pair and nothing else.
  it "sends the code on /host and /pair only, and reads no titles, before a wrong word stops the add" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      real = pinaft_signer("nixos")
      other = PinaftHome.new(pinaft_signer_unlike("nixos", real.root))
      other.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, real.root), phone).should be_nil
        other.paths.should eq(["GET /host", "GET /pair"])
        other.codes.should eq(2)
      end
    end
  end

  it "keeps no host key, and sends nothing, when the word typed is not the answering machine's" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      real = pinaft_signer("nixos")
      other = PinaftHome.new(pinaft_signer_unlike("nixos", real.root))
      other.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, real.root), phone).should be_nil
        other.posts.should eq(0)
        pinaft_pin.should be_nil
      end
    end
  end

  it "keeps the host key that answered at Connect once the word matches, before the request goes" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      home = PinaftHome.new(pinaft_signer("nixos"))
      home.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, home.signer.root), phone).should_not be_nil
        home.posts.should eq(1)
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end

  it "meets the real home at the same address with no changed key after a wrong word at another machine" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      real = PinaftHome.new(pinaft_signer("nixos"))
      other = PinaftHome.new(pinaft_signer_unlike("nixos", real.signer.root))
      other.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, real.signer.root), phone).should be_nil
      end
      real.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, real.signer.root), phone).should_not be_nil
        pinaft_pin.should eq(real.host_fingerprint)
      end
    end
  end

  # N1b: titles are read once the word matches, with the code typed at
  # Connect. Home's 401 for a code it no longer takes is the refusal the
  # phone words as "The code changed: type the one <home> shows now."
  # (SyncWords; MobileTest), so the phone asks for the current code there.
  it "reads titles after the word matches, and a code home no longer takes comes back as home's 401" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      home = PinaftHome.new(pinaft_signer("nixos"),
        titles_refused: "a current code is required in X-Burl-Code, or sign in at /")
      home.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, home.signer.root), phone).should_not be_nil
        error = expect_raises(Burl::Serve::Client::Refused) { Burl::PhoneEngine.offer(url, PINAFT_CODE) }
        error.status.should eq(401)
        error.message.should eq("the host answered 401: a current code is required in X-Burl-Code, or sign in at /")
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end

  it "passes on a home's own sentence when, after the word matches, it is not showing a code" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      said = "scratch is not showing a code. Press Show a code on the router, then type the code it shows."
      home = PinaftHome.new(pinaft_signer("nixos"), titles_refused: said)
      home.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, home.signer.root), phone).should_not be_nil
        error = expect_raises(Burl::Serve::Client::Refused) { Burl::PhoneEngine.offer(url, PINAFT_CODE) }
        error.message.should eq("the host answered 401: #{said}")
      end
    end
  end

  it "stops at a pinned host whose key changed before anything is sent, the code included" do
    pinaft_env do |app|
      other = Burl::Serve::HostKeyPair.generate.fingerprint
      Burl::Serve::KnownHosts.pin!("127.0.0.1", other)
      home = PinaftHome.new(pinaft_signer("nixos"))
      home.listen do |url|
        expect_raises(Burl::Serve::KnownHosts::Mismatch, /host key for 127.0.0.1 changed/) do
          Burl::PhoneEngine.connect(url, PINAFT_CODE, app, pinaft_signer("Galaxy S24"), app)
        end
        home.paths.should be_empty
        home.codes.should eq(0)
        pinaft_pin.should eq(other)
      end
    end
  end

  it "keeps the host key at Connect for a home with no words to check" do
    pinaft_env do |app|
      home = PinaftHome.new(pinaft_signer("nixos"), checks: false)
      home.listen do |url|
        Burl::PhoneEngine.connect(url, PINAFT_CODE, app, pinaft_signer("Galaxy S24"), app).checking.should be_nil
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end

  it "keeps the host key at Connect for a home that cannot pair (identity off)" do
    pinaft_env do |app|
      home = PinaftHome.new(pinaft_signer("nixos"), pairing: false)
      home.listen do |url|
        Burl::PhoneEngine.connect(url, PINAFT_CODE, app, pinaft_signer("Galaxy S24"), app).problem.should_not be_nil
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end

  it "keeps the host key at Connect for a phone with no key" do
    pinaft_env do |app|
      home = PinaftHome.new(pinaft_signer("nixos"))
      home.listen do |url|
        Burl::PhoneEngine.connect(url, PINAFT_CODE, app, nil, app).checking.should be_nil
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end

  it "keeps the host key at Connect for a home this phone already keeps a pairing with" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      home = PinaftHome.new(pinaft_signer("nixos"))
      home.listen do |url|
        checking = Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).checking.not_nil!
        asking = Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, home.signer.root), phone).not_nil!
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("accepted")
        File.delete(Burl::Serve::KnownHosts.path)
        Burl::PhoneEngine.connect(url, PINAFT_CODE, app, phone, app).kept.should_not be_nil
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end
end

describe "the phone's Pair keeps home's host key once a word of home's matches (plan 2583, REVIEW 2611 N1)" do
  it "keeps no host key after meeting home, nor after a wrong word" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      real = pinaft_signer("nixos")
      other = PinaftHome.new(pinaft_signer_unlike("nixos", real.root))
      other.listen do |url|
        checking = Burl::PhoneEngine.pair_meet(url, PINAFT_CODE)
        pinaft_pin.should be_nil
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, real.root), phone).should be_nil
        other.posts.should eq(0)
        pinaft_pin.should be_nil
      end
    end
  end

  it "keeps the host key once the word matches" do
    pinaft_env do |app|
      phone = pinaft_signer("Galaxy S24")
      home = PinaftHome.new(pinaft_signer("nixos"))
      home.listen do |url|
        checking = Burl::PhoneEngine.pair_meet(url, PINAFT_CODE)
        Burl::PhoneEngine.pair_send(checking, pinaft_word(checking.home, home.signer.root), phone).should_not be_nil
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end

  it "keeps the host key at the meeting for a home with no words to check" do
    pinaft_env do |app|
      home = PinaftHome.new(pinaft_signer("nixos"), checks: false)
      home.listen do |url|
        Burl::PhoneEngine.pair_meet(url, PINAFT_CODE).home.checks?.should be_false
        pinaft_pin.should eq(home.host_fingerprint)
      end
    end
  end
end
