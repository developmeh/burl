require "./spec_helper"
require "../src/burl/serve"

# Paul, 2026-12-24: on burl-ui's own Serve and on
# `burl-backend serve`, a browser's sign-in ends when the code stops
# showing. A router's sign-ins are allowed by somebody first and keep their
# 8 hours (`serve_session_idle_spec.cr`).
#
# The clock is a proc the spec moves; the code is read off the real clock.

private class ShowingClock
  property now : Time = Time.utc(2026, 12, 24, 20, 0, 0)

  def proc : Proc(Time)
    -> { @now }
  end
end

private def sis_gate(clock : ShowingClock) : Burl::Serve::Gate
  Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
end

private def sis_host(gate : Burl::Serve::Gate, router : Bool = false, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil, router: router)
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

private def sis_cookie(host : Burl::Serve::Host, code : String) : HTTP::Headers
  signed_in = OnChannel.post("#{host.base_url}/session", form: {"code" => code})
  HTTP::Headers{"Cookie" => signed_in.headers["Set-Cookie"].split(';').first}
end

private def sis_status(host : Burl::Serve::Host, path : String, cookie : HTTP::Headers) : Int32
  OnChannel.get("#{host.base_url}#{path}", headers: cookie.dup).status_code
end

describe "a browser's sign-in at Serve ends when the code stops showing" do
  it "reads the notebook while the code shows, and asks for a code after its 5 minutes" do
    clock = ShowingClock.new
    gate = sis_gate(clock)
    gate.show!
    sis_host(gate) do |host|
      cookie = sis_cookie(host, gate.code)
      clock.now += 4.minutes + 59.seconds
      sis_status(host, "/burl", cookie).should eq(200)
      clock.now += 1.second
      sis_status(host, "/burl", cookie).should eq(401)
      page = OnChannel.get("#{host.base_url}/", headers: cookie.dup)
      page.body.should contain("Enter the code")
      page.headers["Set-Cookie"]?.should be_nil
    end
  end

  it "ends at Hide, and a later code does not bring it back" do
    clock = ShowingClock.new
    gate = sis_gate(clock)
    gate.show!
    token = gate.mint_session
    gate.valid_session?(token).should be_true
    gate.hide!
    # Not asked in between: the next showing alone must not honor it.
    gate.show!
    gate.valid_session?(token).should be_false
  end

  it "goes on when the code is shown again before it stopped" do
    clock = ShowingClock.new
    gate = sis_gate(clock)
    gate.show!
    token = gate.mint_session
    clock.now += 4.minutes
    gate.show!
    clock.now += 4.minutes
    gate.valid_session?(token).should be_true
    clock.now += 1.minute
    gate.valid_session?(token).should be_false
  end

  it "is never honored when it was made as the code stopped" do
    gate = sis_gate(ShowingClock.new)
    token = gate.mint_session
    gate.valid_session?(token).should be_false
    gate.show!
    gate.valid_session?(token).should be_false
  end

  it "ends an import link it made with the code, which says so, and keeps it while the code shows" do
    gate = sis_gate(ShowingClock.new)
    gate.show!
    sis_host(gate) do |host|
      cookie = sis_cookie(host, gate.code)
      kept, ended = Array.new(2) do
        link = OnChannel.get("#{host.base_url}/import-link", headers: cookie.dup).headers["Location"]
        HTTP::Headers{"Authorization" => "Bearer #{link.split('/').last.split('?').first}"}
      end
      gate.show!
      sis_status(host, "/burl", kept).should eq(200)
      sis_status(host, "/host", ended).should eq(200)
      host.import_tokens.outstanding.should eq(1)

      gate.hide!
      host.import_tokens.outstanding.should eq(0)
      {"/host", "/burl"}.each { |path| {path, sis_status(host, path, ended)}.should eq({path, 410}) }
      gate.show!
      sis_status(host, "/burl", ended).should eq(410)
      # The one that was spent reads as spent.
      sis_status(host, "/burl", kept).should eq(401)
    end
  end

  it "leaves a router's sign-in, once allowed, its 8 hours" do
    clock = ShowingClock.new
    gate = sis_gate(clock)
    gate.show!
    sis_host(gate, router: true) do |host|
      cookie = sis_cookie(host, gate.code)
      list = host.sign_ins.not_nil!
      list.allow!(list.waiting.first.id).should be_true
      gate.hide!
      clock.now += 7.hours + 59.minutes
      sis_status(host, "/burl", cookie).should eq(200)
      clock.now += 8.hours + 1.minute
      sis_status(host, "/burl", cookie).should eq(401)
    end
  end
end
