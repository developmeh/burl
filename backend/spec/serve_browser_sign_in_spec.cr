require "./spec_helper"
require "../src/burl/serve"

# Plan 2622, CH5 (Paul, REVIEW 2858 item 2): a browser's sign-in works only
# from the address it was made from, and the code it was made with is not
# taken again. What a burl sends does not use a code up, because a pull
# sends one code several times.

private BSI_AT = Time.utc(2026, 12, 22, 9, 0, 0)

private def bsi_host(gate : Burl::Serve::Gate = Burl::Serve::Gate.new, mount : String = "", &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?, mount: mount)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate
    ensure
      host.close
    end
  end
end

# One request to `host` from the loopback address `from`.
private def bsi_ask(host : Burl::Serve::Host, from : String, method : String, path : String,
                    headers : HTTP::Headers = HTTP::Headers.new, body : String? = nil) : HTTP::Client::Response
  port = URI.parse(host.base_url).port.not_nil!
  socket = TCPSocket.new(Socket::Family::INET)
  socket.bind(from, 0)
  socket.connect("127.0.0.1", port)
  begin
    headers["Connection"] = "close"
    # A code comes from a burl, so on the channel; the rest is a browser's.
    io = headers.has_key?(Burl::Serve::Host::CODE_HEADER) ? OpenSSL::SSL::Socket::Client.new(socket, Burl::Serve::HomeChannel.client_context, sync_close: true) : socket
    HTTP::Client.new(io, "127.0.0.1", port).exec(method, path, headers, body)
  ensure
    socket.close
  end
end

private def bsi_sign_in(host : Burl::Serve::Host, code : String, from : String = "127.0.0.1", mount : String = "") : HTTP::Client::Response
  bsi_ask(host, from, "POST", "#{mount}/session",
    HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, "code=#{code}")
end

private def bsi_cookie(signed_in : HTTP::Client::Response) : HTTP::Headers
  HTTP::Headers{"Cookie" => signed_in.headers["Set-Cookie"].split(';').first}
end

private def bsi_code(code : String) : HTTP::Headers
  HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}
end

describe "a browser's sign-in and the address it came from (plan 2622, CH5)" do
  it "works from that address and not from another, which does not end it" do
    bsi_host do |host, gate|
      cookie = bsi_cookie(bsi_sign_in(host, gate.code))
      bsi_ask(host, "127.0.0.1", "GET", "/burl", cookie.dup).status_code.should eq(200)

      bsi_ask(host, "127.0.0.2", "GET", "/burl", cookie.dup).status_code.should eq(401)
      page = bsi_ask(host, "127.0.0.2", "GET", "/", cookie.dup)
      page.body.should contain("Enter the code")
      page.headers["Set-Cookie"]?.should be_nil

      bsi_ask(host, "127.0.0.1", "GET", "/burl", cookie.dup).status_code.should eq(200)
    end
  end

  it "is not a visit when it comes from another address" do
    now = BSI_AT
    gate = Burl::Serve::Gate.new(clock: -> { now })
    token = gate.mint_session(from: "192.0.2.7")
    now += 5.hours
    gate.valid_session?(token, "192.0.2.8").should be_false
    now += 4.hours
    gate.valid_session?(token, "192.0.2.7").should be_false
  end

  # Everybody on a home network shares the first half of an IPv6 address.
  it "tells apart two IPv6 addresses on one network, and knows one address in its other spellings" do
    {"2001:db8:1:2::7" => "2001:db8:1:2::8", "fe80::1%eth0" => "fe80::2%eth0"}.each do |mine, other|
      gate = Burl::Serve::Gate.new
      token = gate.mint_session(from: Burl::Serve::Nonces.bucket(mine))
      gate.valid_session?(token, Burl::Serve::Nonces.bucket(other)).should be_false
      gate.valid_session?(token, Burl::Serve::Nonces.bucket(mine)).should be_true
    end
    Burl::Serve::Nonces.bucket("2001:db8:1:2:0:0:0:7").should eq(Burl::Serve::Nonces.bucket("2001:db8:1:2::7"))
    Burl::Serve::Nonces.bucket("::ffff:192.0.2.7").should eq("192.0.2.7")
  end

  it "shows another address neither a waiting sign-in nor its words, on a router" do
    gate = Burl::Serve::Gate.new(on_demand: true)
    gate.show!
    bsi_host(gate, "/n/recipes") do |host, _|
      cookie = bsi_cookie(bsi_sign_in(host, gate.code, mount: "/n/recipes"))
      entry = host.sign_ins.not_nil!.waiting.first
      bsi_ask(host, "127.0.0.1", "GET", "/n/recipes/", cookie.dup).body.should contain(entry.words)
      other = bsi_ask(host, "127.0.0.2", "GET", "/n/recipes/", cookie.dup).body
      other.should contain("Enter the code")
      other.should_not contain(entry.words)

      host.sign_ins.not_nil!.allow!(entry.id).should be_true
      bsi_ask(host, "127.0.0.1", "GET", "/n/recipes/burl", cookie.dup).status_code.should eq(200)
      bsi_ask(host, "127.0.0.2", "GET", "/n/recipes/burl", cookie.dup).status_code.should eq(401)
    end
  end
end

describe "the code a browser signed in with (plan 2622, CH5)" do
  it "is not taken again, by a browser or by a burl, and says what a wrong code says" do
    bsi_host do |host, gate|
      code = gate.code
      bsi_sign_in(host, code).status_code.should eq(303)
      again = bsi_sign_in(host, code)
      again.status_code.should eq(401)
      again.headers["Set-Cookie"]?.should be_nil
      wrong = code == "000000" ? "000001" : "000000"
      again.body.should eq(bsi_sign_in(host, wrong).body)
      bsi_ask(host, "127.0.0.1", "GET", "/roots", bsi_code(code)).status_code.should eq(401)
    end
  end

  it "does not count toward the three tries, however often it comes again" do
    gate = Burl::Serve::Gate.new
    code = gate.code(BSI_AT)
    gate.admit(code, BSI_AT, use_up: true).admitted?.should be_true
    5.times { gate.admit(code, BSI_AT, use_up: true).denied?.should be_true }
    gate.failures(BSI_AT).should eq(0)
    gate.admit(gate.code(BSI_AT + 30.seconds), BSI_AT, use_up: true).admitted?.should be_true
  end

  # The code of the next step is right for the longest: from the step before
  # its own to the step after it.
  it "stays used for as long as it would have been right" do
    gate = Burl::Serve::Gate.new
    code = gate.code(BSI_AT + 30.seconds)
    gate.admit(code, BSI_AT, use_up: true).admitted?.should be_true
    {30, 60}.each { |later| gate.admit(code, BSI_AT + later.seconds).denied?.should be_true }
    gate.failures(BSI_AT + 60.seconds).should eq(0)
    # A step later it is a wrong code like any other.
    gate.admit(code, BSI_AT + 90.seconds).denied?.should be_true
    gate.failures(BSI_AT + 90.seconds).should eq(1)
  end

  it "is taken as often as a burl sends it, and then once by a browser" do
    bsi_host do |host, gate|
      code = gate.code
      3.times { bsi_ask(host, "127.0.0.1", "GET", "/roots", bsi_code(code)).status_code.should eq(200) }
      bsi_sign_in(host, code).status_code.should eq(303)
      bsi_sign_in(host, code).status_code.should eq(401)
    end
  end
end
