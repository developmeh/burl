require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 2583, PF1 (Paul, REVIEW 2558 items 1a and 1b): a router notebook's
# code works only while it shows. Show a code starts 5 minutes, showing it
# again starts the 5 minutes over, and Hide ends it. A request that carries
# a code while none shows is answered 401 with X-Burl-Code-State and costs
# no attempt. burl-ui's own Serve keeps a code that works whenever it runs.
#
# The gate's clock is a proc the spec moves, as serve_session_idle_spec's
# is, so 5 minutes pass without waiting for them. The code itself is still
# read off the real clock.

private class CodeShowClock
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

private CODE_SHOW_MOUNT = "/n/recipes"

# A host mounted as `Router::Hosts#serve` mounts one, over `gate`.
private def with_code_show_host(gate : Burl::Serve::Gate, mount : String = CODE_SHOW_MOUNT, &)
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

private def code_show_roots(host : Burl::Serve::Host, code : String, mount : String = CODE_SHOW_MOUNT) : HTTP::Client::Response
  OnChannel.get("#{host.base_url}#{mount}/roots", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code})
end

# A six-digit code that is not `right`.
private def code_show_wrong(right : String) : String
  right == "000000" ? "111111" : "000000"
end

private def code_show_state(rig : PairRig, name : String) : JSON::Any
  JSON.parse(rig.control.call("code-state", {"name" => name}).to_json)
end

# What `code` answers while no code shows: an empty code and 0, not a
# refusal, and asking it starts nothing.
private def code_show_empty(rig : PairRig, name : String) : Nil
  answer = JSON.parse(rig.control.call("code", {"name" => name}).to_json)
  answer["code"].as_s.should eq("")
  answer["seconds_left"].as_i.should eq(0)
  code_show_state(rig, name)["showing"].as_bool.should be_false
end

describe "a router notebook's code works only while it shows (PF1)" do
  it "answers a code sent while none shows with 401 and X-Burl-Code-State, and spends no attempt" do
    clock = CodeShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    with_code_show_host(gate) do |host|
      right = gate.code
      (gate.max_attempts + 2).times do
        refused = code_show_roots(host, code_show_wrong(right))
        refused.status_code.should eq(401)
        refused.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should eq(Burl::Serve::Host::CODE_NOT_SHOWING)
      end
      refused = code_show_roots(host, right)
      refused.status_code.should eq(401)
      refused.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should eq("not-showing")
      refused.body.should contain("recipes is not showing a code. Press Show a code on the router, then type the code it shows.")
      gate.failures.should eq(0)

      # The control: once it shows, the same right code is admitted, after
      # more wrong ones than a step allows were sent while none showed.
      gate.show!
      code_show_roots(host, right).status_code.should eq(200)
      wrong = code_show_roots(host, code_show_wrong(right))
      wrong.status_code.should eq(401)
      wrong.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should be_nil
      gate.failures.should eq(1)
    end
  end

  it "ends the code 5 minutes after Show, and Show again starts the 5 minutes over" do
    clock = CodeShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    with_code_show_host(gate) do |host|
      gate.showing?.should be_false
      gate.show!
      gate.showing_seconds_left.should eq(300)

      clock.advance(4.minutes)
      gate.showing?.should be_true
      code_show_roots(host, gate.code).status_code.should eq(200)

      # Shown again 4 minutes in: 5 minutes from now, not from the first.
      gate.show!
      gate.showing_seconds_left.should eq(300)
      clock.advance(4.minutes + 59.seconds)
      gate.showing?.should be_true
      code_show_roots(host, gate.code).status_code.should eq(200)

      clock.advance(1.second)
      gate.showing?.should be_false
      gate.showing_seconds_left.should be_nil
      ended = code_show_roots(host, gate.code)
      ended.status_code.should eq(401)
      ended.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should eq("not-showing")
    end
  end

  it "ends the code at Hide" do
    clock = CodeShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    with_code_show_host(gate) do |host|
      gate.show!
      code_show_roots(host, gate.code).status_code.should eq(200)
      gate.hide!
      gate.showing?.should be_false
      code_show_roots(host, gate.code).headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should eq("not-showing")
    end
  end

  it "trades a code for a sign-in only while one shows" do
    clock = CodeShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    with_code_show_host(gate) do |host|
      refused = OnChannel.post("#{host.base_url}#{CODE_SHOW_MOUNT}/session", form: {"code" => gate.code})
      refused.status_code.should eq(401)
      refused.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should eq("not-showing")
      refused.body.should contain("recipes is not showing a code.")
      refused.cookies[Burl::Serve::Host.session_cookie_name(CODE_SHOW_MOUNT)]?.should be_nil
      gate.failures.should eq(0)

      # While it shows, the code makes a sign-in, which waits for Allow (PF4).
      gate.show!
      signed_in = OnChannel.post("#{host.base_url}#{CODE_SHOW_MOUNT}/session", form: {"code" => gate.code})
      signed_in.status_code.should eq(200)
      signed_in.body.should contain("Waiting for Allow")
      signed_in.cookies[Burl::Serve::Host.session_cookie_name(CODE_SHOW_MOUNT)]?.should_not be_nil
    end
  end

  it "keeps burl-ui's own Serve code working with no Show, as before" do
    gate = Burl::Serve::Gate.new
    with_code_show_host(gate, "") do |host|
      gate.on_demand?.should be_false
      gate.showing?.should be_true
      ok = code_show_roots(host, gate.code, "")
      ok.status_code.should eq(200)
      ok.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should be_nil
      # Its limit is the one it always had: the wrong codes a step allows,
      # then 429 for the right one too.
      gate.max_attempts.times { code_show_roots(host, code_show_wrong(gate.code), "").status_code.should eq(401) }
      code_show_roots(host, gate.code, "").status_code.should eq(429)
    end
  end

  it "reports each showing's end, and each code refused because none showed" do
    clock = CodeShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    ended = [] of Burl::Serve::Gate::ShowEnded
    refused = [] of Int32?
    gate.on_show_ended = ->(event : Burl::Serve::Gate::ShowEnded) { ended << event; nil }
    gate.on_not_showing = ->(since : Int32?) { refused << since; nil }
    with_code_show_host(gate) do |host|
      code_show_roots(host, gate.code)
      gate.show!
      code_show_roots(host, gate.code)
      clock.advance(1.minute)
      gate.show!
      clock.advance(2.minutes)
      gate.hide!
      gate.show!
      clock.advance(6.minutes)
      gate.showing?.should be_false
      clock.advance(30.seconds)
      code_show_roots(host, gate.code)
    end
    ended.map(&.ended_by).should eq(["shown_again", "hidden", "expired"])
    ended.map(&.shown_seconds).should eq([60, 120, 300])
    ended.map(&.admitted).should eq([1, 0, 0])
    refused.should eq([nil, 90])
  end
end

describe "the router's control socket and a notebook's code (PF1)" do
  it "answers code-state, show-code and hide-code, and a code only while one shows" do
    with_pair_rig do |rig|
      state = code_show_state(rig, "a")
      state["showing"].as_bool.should be_false
      state["code"]?.try(&.raw).should be_nil
      state["home"].as_s.should eq(rig.home.fingerprint)
      code_show_empty(rig, "a")

      shown = JSON.parse(rig.control.call("show-code", {"name" => "a"}).to_json)
      shown["showing"].as_bool.should be_true
      shown["code"].as_s.should match(/\A\d{6}\z/)
      shown["showing_left"].as_i.should be_close(300, 2)
      JSON.parse(rig.control.call("code", {"name" => "a"}).to_json)["code"].as_s.should eq(shown["code"].as_s)
      # Shown in a, and in no other notebook.
      code_show_state(rig, "b")["showing"].as_bool.should be_false

      hidden = JSON.parse(rig.control.call("hide-code", {"name" => "a"}).to_json)
      hidden["showing"].as_bool.should be_false
      code_show_empty(rig, "a")
      expect_raises(Burl::Router::Refused, /no notebook is attached as "nope"/) { rig.control.call("show-code", {"name" => "nope"}) }
    end
  end

  # A window from before PF1 (master's, or the 1.82.2 one) reloads a page by
  # asking code, pairs, links and receiving, in that order, and gives up the
  # whole page on any refusal (router_pairs.cr, reload!). Against a notebook
  # showing no code it must still list the requests, and its reload must
  # never start a code.
  it "lets a window from before PF1 reload a notebook with no code showing, list its requests, and start nothing" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      rig.control.call("hide-code", {"name" => "a"})
      3.times do
        code_show_empty(rig, "a")
        pairs = JSON.parse(rig.control.call("pairs").to_json).as_a
        pairs.map(&.["id"].as_s).should contain(ticket.id)
        rig.control.call("links", {"name" => "a"})
        rig.control.call("receiving", {"name" => "a"})
      end
      code_show_state(rig, "a")["showing"].as_bool.should be_false
      # And it can still allow what it lists.
      rig.cli("accept", ticket.id)[0].should eq(0)
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "never starts a code when code-state is asked, as the window asks every 2 seconds" do
    with_pair_rig do |rig|
      3.times { code_show_state(rig, "a")["showing"].as_bool.should be_false }
      code = JSON.parse(rig.control.call("show-code", {"name" => "a"}).to_json)["code"].as_s
      rig.control.call("hide-code", {"name" => "a"})
      3.times { code_show_state(rig, "a")["showing"].as_bool.should be_false }
      refused = OnChannel.get("#{rig.url("a")}/roots", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code})
      refused.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should eq("not-showing")
    end
  end

  it "admits a linked machine's signature and a sign-in made while a code showed, once none shows" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      signed_in = OnChannel.post("#{rig.url("a")}/session", form: {"code" => rig.code("a")})
      cookie = signed_in.cookies[Burl::Serve::Host.session_cookie_name("/n/a")].value
      # Allowed at the router (PF4), so the sign-in reads.
      waiting = JSON.parse(rig.control.call("sign-in-requests").to_json).as_a
      rig.control.call("allow-sign-in", {"id" => waiting.first["id"].as_s})
      rig.control.call("hide-code", {"name" => "a"})
      code_show_state(rig, "a")["showing"].as_bool.should be_false

      rig.signed_roots("a").should eq({200, nil})
      with_cookie = HTTP::Headers{"Cookie" => "#{Burl::Serve::Host.session_cookie_name("/n/a")}=#{cookie}"}
      OnChannel.get("#{rig.url("a")}/roots", headers: with_cookie).status_code.should eq(200)
      # The control: with neither, the same read is refused.
      OnChannel.get("#{rig.url("a")}/roots").status_code.should eq(401)
    end
  end

  it "still answers a pair request made while the code showed, after it stops showing" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      rig.control.call("hide-code", {"name" => "a"})
      Burl::Serve::Client.pair_poll(rig.url("a"), ticket, rig.phone.fingerprint).status.should eq("waiting")
      rig.cli("accept", ticket.id)[0].should eq(0)
      Burl::Serve::Client.pair_poll(rig.url("a"), ticket, rig.phone.fingerprint).status.should eq("accepted")
    end
  end

  it "asks for a pair only while the code shows" do
    with_pair_rig do |rig|
      code = rig.code("a")
      rig.control.call("hide-code", {"name" => "a"})
      refused = OnChannel.get("#{rig.url("a")}/pair", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code})
      refused.status_code.should eq(401)
      refused.headers[Burl::Serve::Host::CODE_STATE_HEADER]?.should eq("not-showing")
    end
  end
end
