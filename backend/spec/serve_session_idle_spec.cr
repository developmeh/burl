require "./spec_helper"
require "../src/burl/serve"

# ROUTERSESSION (plan 411, note 2197). Paul, 2026-12-05: a router sign-in
# lasts 8 hours and slides, so each visit pushes it out again and it ends
# after 8 idle hours. His browser was still signed in almost a day after
# its last visit, because the cookie had no Max-Age and the gate's
# sessions lived as long as the router process.
#
# The gate's clock is a proc the spec moves. The host asks the gate, so
# moving it moves what a browser sees without waiting 8 hours.

private class SessionClock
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

private SESSION_MOUNT = "/n/recipes"

# A router-style host: mounted, so the cookie and the pages carry the
# mount exactly as `Router::Hosts#serve` builds them.
private def with_session_host(gate : Burl::Serve::Gate, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil, mount: SESSION_MOUNT)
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

private def session_cookie_header(token : String) : HTTP::Headers
  HTTP::Headers{"Cookie" => "#{Burl::Serve::Host.session_cookie_name(SESSION_MOUNT)}=#{token}"}
end

private def session_max_age(response : HTTP::Client::Response) : Int64?
  name = Burl::Serve::Host.session_cookie_name(SESSION_MOUNT)
  response.cookies[name]?.try(&.max_age).try(&.total_seconds.to_i64)
end

describe "a sign-in ends after 8 idle hours, and each visit pushes it out (ROUTERSESSION)" do
  it "refuses a session idle for 8 h 1 min" do
    clock = SessionClock.new(Time.utc(2026, 12, 5, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc)
    token = gate.mint_session

    clock.advance(8.hours + 1.minute)
    gate.valid_session?(token).should be_false
  end

  it "keeps a session seen at 7 h 59 min for another 8 hours from that visit" do
    clock = SessionClock.new(Time.utc(2026, 12, 5, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc)
    token = gate.mint_session

    clock.advance(7.hours + 59.minutes)
    gate.valid_session?(token).should be_true
    # 15 h 58 min after sign-in, 7 h 59 min after the last visit.
    clock.advance(7.hours + 59.minutes)
    gate.valid_session?(token).should be_true
    clock.advance(8.hours + 1.minute)
    gate.valid_session?(token).should be_false
  end

  it "stays refused once expired, even if the clock is set back" do
    clock = SessionClock.new(Time.utc(2026, 12, 5, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc)
    token = gate.mint_session

    clock.advance(8.hours + 1.minute)
    gate.valid_session?(token).should be_false
    clock.advance(-1.hour)
    gate.valid_session?(token).should be_false
  end

  # Each sign-in holds one entry until it goes idle. A sign-in costs a
  # correct code, so entries arrive at a person's pace, and a new sign-in
  # drops every entry already past the limit.
  it "drops idle sessions when a new one is minted" do
    clock = SessionClock.new(Time.utc(2026, 12, 5, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc)
    3.times { gate.mint_session }
    gate.sessions_held.should eq(3)

    clock.advance(8.hours + 1.minute)
    gate.mint_session
    gate.sessions_held.should eq(1)
  end

  it "gives the cookie a Max-Age of 8 hours, refreshes it on each visit, and asks for the code again after 8 idle hours" do
    clock = SessionClock.new(Time.utc(2026, 12, 5, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc)
    with_session_host(gate) do |host|
      exchange = HTTP::Client.post("#{host.base_url}#{SESSION_MOUNT}/session", form: {"code" => gate.code})
      exchange.status_code.should eq(303)
      session_max_age(exchange).should eq(8 * 3600)
      token = exchange.cookies[Burl::Serve::Host.session_cookie_name(SESSION_MOUNT)].value

      # A visit at 7 h 59 min: still signed in, and the cookie is sent
      # again with its Max-Age started over.
      clock.advance(7.hours + 59.minutes)
      home = HTTP::Client.get("#{host.base_url}#{SESSION_MOUNT}/", headers: session_cookie_header(token))
      home.status_code.should eq(200)
      home.body.should_not contain("Enter the code")
      session_max_age(home).should eq(8 * 3600)

      # Any admitted route refreshes it, not only the home page.
      snapshot = HTTP::Client.get("#{host.base_url}#{SESSION_MOUNT}/burl", headers: session_cookie_header(token))
      snapshot.status_code.should eq(200)
      session_max_age(snapshot).should eq(8 * 3600)

      # 8 h 1 min after that visit: the next page asks for the code, and
      # sends no cookie.
      clock.advance(8.hours + 1.minute)
      expired = HTTP::Client.get("#{host.base_url}#{SESSION_MOUNT}/", headers: session_cookie_header(token))
      expired.status_code.should eq(200)
      expired.body.should contain("Enter the code")
      expired.headers["Set-Cookie"]?.should be_nil
      HTTP::Client.get("#{host.base_url}#{SESSION_MOUNT}/burl", headers: session_cookie_header(token)).status_code.should eq(401)
    end
  end
end
