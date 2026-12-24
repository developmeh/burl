require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 2583, PF4 (Paul, REVIEW 2558 item 3): on a router, a browser's
# sign-in waits for Allow, reads nothing before it, is listed once allowed,
# and Sign out ends it at once. Reject and 2 minutes each end the wait.
# burl-ui's own Serve still signs a browser in at once. These replace the
# two examples on lane-sec-pairproof that expected Stop to end a sign-in.

private class SignInClock
  property now : Time

  def initialize(@now : Time)
  end

  def advance(span : Time::Span) : Nil
    @now += span
  end

  def proc : Proc(Time)
    -> { @now }
  end
end

private SIGN_IN_MOUNT = "/n/recipes"

private def with_sign_in_host(gate : Burl::Serve::Gate, mount : String = SIGN_IN_MOUNT, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?, mount: mount)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host
    ensure
      host.close
    end
  end
end

# Signs in at `base` (a notebook's address) with `code`; the response and the
# cookie it set, if any.
private def sign_in_post(base : String, mount : String, code : String) : {HTTP::Client::Response, String?}
  response = OnChannel.post("#{base}/session", form: {"code" => code})
  {response, response.cookies[Burl::Serve::Host.session_cookie_name(mount)]?.try(&.value)}
end

private def sign_in_headers(mount : String, token : String) : HTTP::Headers
  HTTP::Headers{"Cookie" => "#{Burl::Serve::Host.session_cookie_name(mount)}=#{token}"}
end

# Every route a cookie could be admitted to: all of `Host::ROUTES` but the
# root (which answers anyone), the exchange itself, the public nonce, and the
# pair routes, which take a code and nothing else. `/code` takes a paired key's
# signature and nothing else (PHONECODE).
private def sign_in_cookie_routes : Array({String, String})
  skipped = ["/", Burl::Serve::Web::SESSION_ROUTE, Burl::Serve::Host::SIGNED_NONCE_ROUTE,
             Burl::Serve::Host::PAIR_ROUTE, "/pair/:id", "/code"]
  (Burl::Serve::Host::ROUTES - skipped).map do |route|
    method = Burl::Serve::Host::NON_GET_ROUTES.includes?(route) ? "POST" : "GET"
    path = route.sub(":hash", "0" * 64)
    # This route checks its query's shape before admission, and names no
    # notebook data in doing so; a well-formed one reaches admission.
    path += "?digest=#{"0" * 64}" if route == Burl::Serve::Host::SYNC_UP_FILE_ROUTE
    {method, path}
  end
end

private def sign_in_statuses(base : String, headers : HTTP::Headers) : Hash(String, Int32)
  sign_in_cookie_routes.to_h do |(method, path)|
    response = OnChannel.exec(method, "#{base}#{path}", headers: headers, body: method == "POST" ? "" : nil)
    {"#{method} #{path}", response.status_code}
  end
end

private def sign_in_waiting(rig : PairRig) : Array(JSON::Any)
  JSON.parse(rig.control.call("sign-in-requests").to_json).as_a
end

describe "a browser's sign-in on a router waits for Allow (PF4)" do
  it "reads nothing on any route before Allow, everything a sign-in reads after it" do
    with_pair_rig do |rig|
      rig.control.call("set-receive", {"name" => "a", "on" => "true"})
      response, token = sign_in_post(rig.url("a"), "/n/a", rig.code("a"))
      response.status_code.should eq(200)
      response.body.should contain("Waiting for Allow")
      waiting = sign_in_headers("/n/a", token.not_nil!)

      before = sign_in_statuses(rig.url("a"), waiting)
      before.size.should be >= 12
      before.each { |route, status| {route, status}.should eq({route, 401}) }

      rig.control.call("allow-sign-in", {"id" => sign_in_waiting(rig).first["id"].as_s})
      # The control: the same cookie, allowed, is admitted on each of them.
      sign_in_statuses(rig.url("a"), waiting).each { |route, status| {route, status}.should_not eq({route, 401}) }
    end
  end

  it "shows the browser its two words, which the router lists beside the request" do
    with_pair_rig do |rig|
      _, token = sign_in_post(rig.url("a"), "/n/a", rig.code("a"))
      request = sign_in_waiting(rig).first
      request["notebook"].as_s.should eq("a")
      request["seconds_left"].as_i.should be_close(120, 2)
      words = request["words"].as_s
      words.split(" . ").size.should eq(2)

      page = OnChannel.get("#{rig.url("a")}/", headers: sign_in_headers("/n/a", token.not_nil!))
      page.status_code.should eq(200)
      page.body.should contain("Waiting for Allow")
      page.body.should contain("a on #{System.hostname}")
      page.body.should contain("This browser's words:")
      page.body.should contain(words)
      page.body.should contain("Allow on the router only if it shows these words.")
      page.body.should contain("This page goes on by itself after Allow.")
      page.body.should contain(%(http-equiv="refresh"))
    end
  end

  it "lists an allowed sign-in, and Sign out ends it at once" do
    with_pair_rig do |rig|
      _, token = sign_in_post(rig.url("a"), "/n/a", rig.code("a"))
      headers = sign_in_headers("/n/a", token.not_nil!)
      id = sign_in_waiting(rig).first["id"].as_s
      rig.control.call("allow-sign-in", {"id" => id})["notebook"].as_s.should eq("a")
      sign_in_waiting(rig).should be_empty
      OnChannel.get("#{rig.url("a")}/roots", headers: headers).status_code.should eq(200)
      OnChannel.get("#{rig.url("a")}/", headers: headers).body.should_not contain("Enter the code")

      signed_in = JSON.parse(rig.control.call("sign-ins", {"name" => "a"}).to_json).as_a
      signed_in.map(&.["id"].as_s).should eq([id])
      signed_in.first["address"].as_s.should contain("127.0.0.1")
      signed_in.first["seen_at"].raw.should_not be_nil
      # Listed in its own notebook only.
      JSON.parse(rig.control.call("sign-ins", {"name" => "b"}).to_json).as_a.should be_empty

      rig.control.call("sign-out", {"name" => "a", "id" => id})
      OnChannel.get("#{rig.url("a")}/roots", headers: headers).status_code.should eq(401)
      OnChannel.get("#{rig.url("a")}/", headers: headers).body.should contain("Sign-in ended on the router.")
      JSON.parse(rig.control.call("sign-ins", {"name" => "a"}).to_json).as_a.should be_empty
      expect_raises(Burl::Router::Refused, /no browser with sign-in/) { rig.control.call("sign-out", {"name" => "a", "id" => id}) }
    end
  end

  it "ends the wait at Reject, and reads nothing after it" do
    with_pair_rig do |rig|
      _, token = sign_in_post(rig.url("a"), "/n/a", rig.code("a"))
      headers = sign_in_headers("/n/a", token.not_nil!)
      id = sign_in_waiting(rig).first["id"].as_s
      rig.control.call("reject-sign-in", {"id" => id})["notebook"].as_s.should eq("a")
      sign_in_waiting(rig).should be_empty
      OnChannel.get("#{rig.url("a")}/roots", headers: headers).status_code.should eq(401)
      OnChannel.get("#{rig.url("a")}/", headers: headers).body.should contain("Sign-in rejected")
      expect_raises(Burl::Router::Refused, /no sign-in #{id} is waiting/) { rig.control.call("allow-sign-in", {"id" => id}) }
    end
  end

  it "ends the wait after 2 minutes with no answer" do
    clock = SignInClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    with_sign_in_host(gate) do |host|
      gate.show!
      _, token = sign_in_post("#{host.base_url}#{SIGN_IN_MOUNT}", SIGN_IN_MOUNT, gate.code)
      list = host.sign_ins.not_nil!
      id = list.waiting.first.id

      clock.advance(1.minute + 59.seconds)
      list.waiting.size.should eq(1)
      clock.advance(1.second)
      list.waiting.should be_empty
      list.allow!(id).should be_false
      headers = sign_in_headers(SIGN_IN_MOUNT, token.not_nil!)
      OnChannel.get("#{host.base_url}#{SIGN_IN_MOUNT}/", headers: headers).body.should contain("Sign-in expired")
      OnChannel.get("#{host.base_url}#{SIGN_IN_MOUNT}/roots", headers: headers).status_code.should eq(401)
    end
  end

  it "lets 8 sign-ins wait at once, and says so to the ninth" do
    gate = Burl::Serve::Gate.new(on_demand: true)
    with_sign_in_host(gate) do |host|
      gate.show!
      base = "#{host.base_url}#{SIGN_IN_MOUNT}"
      # The first by the form; the rest as it would add them, since a code signs in one browser.
      sign_in_post(base, SIGN_IN_MOUNT, gate.code)[0].status_code.should eq(200)
      (Burl::Serve::SignIns::CAP - 1).times { |n| host.sign_ins.not_nil!.wait!("nonce-#{n}", "127.0.0.1").should_not be_nil }
      full, token = sign_in_post(base, SIGN_IN_MOUNT, gate.code(Time.utc + Burl::Totp::STEP_SECONDS.seconds))
      full.status_code.should eq(429)
      full.body.should contain("too many sign-ins are waiting; try again in a few minutes")
      token.should be_nil
    end
  end

  it "signs a browser in at once on burl-ui's own Serve, as before" do
    gate = Burl::Serve::Gate.new
    with_sign_in_host(gate, "") do |host|
      host.sign_ins.should be_nil
      response, token = sign_in_post(host.base_url, "", gate.code)
      response.status_code.should eq(303)
      OnChannel.get("#{host.base_url}/roots", headers: sign_in_headers("", token.not_nil!)).status_code.should eq(200)
    end
  end
end
