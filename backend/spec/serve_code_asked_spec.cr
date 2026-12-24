require "./spec_helper"
require "openssl"

# Paul, REVIEW 2939, 2026-12-22: Serve shows a code only when somebody at
# home asks for one. A gate made `on_demand` admits no code until `#show!`,
# and for 5 minutes after it. While none shows, a request that carries a
# code or asks to pair leaves one line at home (`Host#code_asked`), with the
# connection's address and the time.
#
# The clock is a proc the spec moves, so 5 minutes pass without waiting.
# The code itself is still read off the real clock.

private class AskedClock
  property now : Time

  def initialize(@now : Time = Time.utc(2026, 12, 23, 14, 31, 0))
  end

  def advance(span : Time::Span) : Nil
    @now += span
  end

  def proc : Proc(Time)
    -> { @now }
  end
end

private def with_asked_host(gate : Burl::Serve::Gate, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil)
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

private def asked_gate(clock : AskedClock) : Burl::Serve::Gate
  Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
end

private def with_code(code : String, extra : HTTP::Headers = HTTP::Headers.new) : HTTP::Headers
  extra[Burl::Serve::Host::CODE_HEADER] = code
  extra
end

private def roots(host : Burl::Serve::Host, headers : HTTP::Headers) : HTTP::Client::Response
  OnChannel.get("#{host.base_url}/roots", headers: headers)
end

private def sign_in(host : Burl::Serve::Host, code : String) : HTTP::Client::Response
  OnChannel.post("#{host.base_url}/session",
    headers: HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, body: "code=#{code}")
end

private def wrong_for(right : String) : String
  right == "000000" ? "111111" : "000000"
end

# The answer without what differs between any two replies.
private def answered(response : HTTP::Client::Response) : {Int32, String, String?}
  {response.status_code, response.body, response.headers[Burl::Serve::Host::CODE_STATE_HEADER]?}
end

describe "Serve takes a code only while somebody at home shows one" do
  it "takes none before Show, takes one after, and none after 5 minutes or Hide" do
    clock = AskedClock.new
    gate = asked_gate(clock)
    with_asked_host(gate) do |host|
      roots(host, with_code(gate.code)).status_code.should eq(401)

      gate.show!
      roots(host, with_code(gate.code)).status_code.should eq(200)
      clock.advance(4.minutes + 59.seconds)
      roots(host, with_code(gate.code)).status_code.should eq(200)
      clock.advance(1.second)
      roots(host, with_code(gate.code)).status_code.should eq(401)

      gate.show!
      roots(host, with_code(gate.code)).status_code.should eq(200)
      gate.hide!
      roots(host, with_code(gate.code)).status_code.should eq(401)
    end
  end

  it "gives the right digits the answer wrong ones get while none shows, and counts neither" do
    gate = asked_gate(AskedClock.new)
    with_asked_host(gate) do |host|
      right = gate.code
      right_answer = answered(roots(host, with_code(right)))
      wrong_answer = answered(roots(host, with_code(wrong_for(right))))
      right_answer.should eq(wrong_answer)
      right_answer[0].should eq(401)
      right_answer[2].should eq(Burl::Serve::Host::CODE_NOT_SHOWING)
      (gate.max_attempts + 2).times { roots(host, with_code(wrong_for(right))) }
      gate.failures.should eq(0)
      gate.showing?.should be_false
    end
  end

  it "names this computer in the sentence, not the router" do
    gate = asked_gate(AskedClock.new)
    with_asked_host(gate) do |host|
      body = roots(host, with_code(gate.code)).body
      body.should contain("is not showing a code. Press Show a code on #{System.hostname}, then type the code it shows.")
      body.should_not contain("router")
      sign_in(host, gate.code).body.should contain("Press Show a code on #{System.hostname}")
    end
  end

  it "does not let wrong codes end a showing or move its end" do
    clock = AskedClock.new
    gate = asked_gate(clock)
    with_asked_host(gate) do |host|
      gate.show!
      wrong = wrong_for(gate.code)
      (gate.max_attempts + 2).times { roots(host, with_code(wrong)) }
      gate.showing_seconds_left.should eq(300)
    end
  end

  it "signs a browser in without Allow while a code shows, and signs it out when the code is hidden" do
    clock = AskedClock.new
    gate = asked_gate(clock)
    with_asked_host(gate) do |host|
      host.sign_ins.should be_nil
      gate.show!
      response = sign_in(host, gate.code)
      response.status_code.should eq(303)
      cookie = HTTP::Headers{"Cookie" => response.headers["Set-Cookie"].split(';').first}
      OnChannel.get("#{host.base_url}/roots", headers: cookie).status_code.should eq(200)
      gate.hide!
      OnChannel.get("#{host.base_url}/roots", headers: cookie).status_code.should eq(401)
    end
  end
end

describe "the line at home for somebody who wants to connect" do
  it "is there after a code, with the connection's address and the time, and nothing the asker wrote" do
    clock = AskedClock.new
    gate = asked_gate(clock)
    with_asked_host(gate) do |host|
      host.code_asked.should be_nil
      roots(host, with_code(gate.code, HTTP::Headers{"X-Forwarded-For" => "203.0.113.9", "User-Agent" => "Paul's phone"}))
      asked = host.code_asked.not_nil!
      asked.address.should eq("127.0.0.1")
      asked.at.should eq(clock.now)
    end
  end

  it "is there after a sign-in form and after an ask to pair" do
    gate = asked_gate(AskedClock.new)
    with_asked_host(gate) do |host|
      sign_in(host, gate.code)
      host.code_asked.should_not be_nil
    end
    with_asked_host(gate) do |host|
      OnChannel.get("#{host.base_url}/pair").status_code.should eq(401)
      host.code_asked.should_not be_nil
    end
  end

  it "is not there after a request with no code, such as a look at recent hosts" do
    gate = asked_gate(AskedClock.new)
    with_asked_host(gate) do |host|
      OnChannel.get("#{host.base_url}/host").status_code.should eq(401)
      OnChannel.get("#{host.base_url}/roots").status_code.should eq(401)
      OnChannel.get("#{host.base_url}/").status_code.should eq(200)
      host.code_asked.should be_nil
    end
  end

  it "is one line after a hundred, the latest, and starts no code" do
    clock = AskedClock.new
    gate = asked_gate(clock)
    with_asked_host(gate) do |host|
      100.times do
        roots(host, with_code("123456"))
        clock.advance(1.second)
      end
      host.code_asked.not_nil!.at.should eq(clock.now - 1.second)
      gate.showing?.should be_false
    end
  end

  it "goes when a code is shown, and does not come back when the showing ends" do
    clock = AskedClock.new
    gate = asked_gate(clock)
    with_asked_host(gate) do |host|
      roots(host, with_code(gate.code))
      host.code_asked.should_not be_nil
      gate.show!
      host.code_asked.should be_nil
      roots(host, with_code(wrong_for(gate.code)))
      host.code_asked.should be_nil
      gate.hide!
      host.code_asked.should be_nil
      roots(host, with_code(gate.code))
      host.code_asked.should_not be_nil
    end
  end

  it "is not there on a Serve that shows its code the whole time it runs" do
    with_asked_host(Burl::Serve::Gate.new) do |host|
      roots(host, with_code(wrong_for(host.gate.code)))
      host.code_asked.should be_nil
    end
  end
end
