require "./spec_helper"
require "../src/burl/router"

# Plan 2542 backlog, "Hide clears the host's pair tokens": the token `GET /pair` hands an asker (`PairAsks`, plan 2583
# PF8) is good only in the showing of a router notebook's code it was made in. Once that showing ends, by Hide or by its
# five minutes running out, a `POST /pair` carrying it is answered as a code sent while none shows, and nothing is held;
# a token from an earlier showing is not taken in a later one. A request already held still waits for Allow (frame
# f1-router-code-ended-request-still-waits). burl-ui's own Serve, whose gate is not on demand, keeps its tokens for
# `PairRequests::LIFETIME` as before.
#
# The gate's clock is a proc the spec moves, as router_code_show_spec's is; the code itself is read off the real clock.

private class TokenShowClock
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

private def token_show_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

# A home with pairing on over `gate`: its host and its root's signer. `reading` runs each time the host reads its root,
# which for a `POST /pair` is after the code let it in and before the request is held.
private def with_token_show_home(gate : Burl::Serve::Gate, reading : Proc(Nil) = -> { }, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Start", body: "Start")
    db.save
    signer = token_show_signer("nixos")
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, signer.root) }
    host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?, home_root: -> { reading.call; signer.root.as(Burl::Identity::Root?) }, pairing: true)
    spec_sign_key!(host, signer)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, signer
    ensure
      host.close
    end
  end
end

# The asker's first step with the code showing now: home's root and the token it hands out, with home's word typed as a
# person reads it off home's screen.
private def token_show_checked(host : Burl::Serve::Host, gate : Burl::Serve::Gate,
                               home : Burl::Identity::DeviceSigner) : Burl::Serve::Client::Confirmed
  answer = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
  answer.confirm(Burl::Identity::Words.list(home.root.fingerprint).not_nil![answer.position]).not_nil!
end

private def token_show_refused(host : Burl::Serve::Host, me : Burl::Identity::DeviceSigner,
                               checked : Burl::Serve::Client::Confirmed) : Burl::Serve::Client::Refused
  expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.pair_request(host.base_url, me, checked) }
end

describe "a pair token is good only in the showing it was made in (plan 2542, Hide clears the host's pair tokens)" do
  it "is not taken after Hide, holds nothing and spends no attempt, and the asker reads the not-showing sentence" do
    gate = Burl::Serve::Gate.new(clock: TokenShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0)).proc, on_demand: true)
    with_token_show_home(gate) do |host, home|
      me = token_show_signer("laptop")
      gate.show!
      checked = token_show_checked(host, gate, home)
      gate.hide!

      refused = token_show_refused(host, me, checked)
      refused.status.should eq(401)
      refused.detail.should eq(host.not_showing_sentence)
      refused.detail.not_nil!.should contain("is not showing a code. Press Show a code on the router, then type the code it shows.")
      # What the desk's Pair screen shows (`AppPair#pair_check!` keeps the message); not a used code, and not a wrong
      # word, which is raised before anything is sent.
      refused.message.should eq("the host answered 401: #{host.not_showing_sentence}")
      refused.refusal.should be_nil
      host.pair_requests.should be_empty
      gate.failures.should eq(0)

      # The control: in a showing, a token made in it is taken and the request is held.
      gate.show!
      ticket = Burl::Serve::Client.pair_request(host.base_url, me, token_show_checked(host, gate, home))
      host.pair_requests.map(&.id).should eq([ticket.id])
    end
  end

  it "is not taken once the five minutes run out, and is taken a second before" do
    clock = TokenShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    with_token_show_home(gate) do |host, home|
      me = token_show_signer("laptop")
      gate.show!
      checked = token_show_checked(host, gate, home)
      clock.advance(Burl::Serve::Gate::SHOW_FOR + 1.second)
      token_show_refused(host, me, checked).detail.should eq(host.not_showing_sentence)
      host.pair_requests.should be_empty

      gate.show!
      checked = token_show_checked(host, gate, home)
      clock.advance(Burl::Serve::Gate::SHOW_FOR - 1.second)
      ticket = Burl::Serve::Client.pair_request(host.base_url, me, checked)
      host.pair_requests.map(&.id).should eq([ticket.id])
    end
  end

  it "is not taken in a later showing, while a token made in that showing is" do
    gate = Burl::Serve::Gate.new(clock: TokenShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0)).proc, on_demand: true)
    with_token_show_home(gate) do |host, home|
      me = token_show_signer("laptop")
      gate.show!
      earlier = token_show_checked(host, gate, home)
      gate.hide!
      gate.show!
      token_show_refused(host, me, earlier).detail.should eq(host.not_showing_sentence)
      host.pair_requests.should be_empty

      ticket = Burl::Serve::Client.pair_request(host.base_url, me, token_show_checked(host, gate, home))
      host.pair_requests.map(&.id).should eq([ticket.id])
    end
  end

  it "holds no request for a code whose access has ended since it let the request in" do
    gate = Burl::Serve::Gate.new(clock: TokenShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0)).proc, on_demand: true)
    ending = nil.as(Burl::Serve::Host?)
    ended = 0
    reading = -> do
      if host = ending
        ended += 1
        host.end_code_access!
      end
      nil
    end
    with_token_show_home(gate, reading) do |host, home|
      me = token_show_signer("laptop")
      gate.show!
      checked = token_show_checked(host, gate, home)
      ending = host
      expect_raises(Exception) { Burl::Serve::Client.pair_request(host.base_url, me, checked) }
      ending = nil
      ended.should be > 0
      host.pair_requests.should be_empty

      # The control: with a code shown after it, the same device's request is held.
      gate.show!
      ticket = Burl::Serve::Client.pair_request(host.base_url, me, token_show_checked(host, gate, home))
      host.pair_requests.map(&.id).should eq([ticket.id])
    end
  end

  it "leaves a request held while the code showed waiting after Hide, and Allow still links it" do
    gate = Burl::Serve::Gate.new(clock: TokenShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0)).proc, on_demand: true)
    with_token_show_home(gate) do |host, home|
      me = token_show_signer("laptop")
      gate.show!
      identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code, pin: false)
      ticket = Burl::Serve::Client.pair_request(host.base_url, me, token_show_checked(host, gate, home), identity.public_key)
      gate.hide!

      host.pair_requests.map(&.id).should eq([ticket.id])
      Burl::Serve::Client.pair_poll(host.base_url, ticket, me.root.fingerprint).status.should eq("waiting")
      host.accept_pair!(ticket.id, home)
      Burl::Serve::Client.pair_poll(host.base_url, ticket, me.root.fingerprint).status.should eq("accepted")
    end
  end

  it "holds no waiting request after End access, and says before it that there is one" do
    gate = Burl::Serve::Gate.new(clock: TokenShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0)).proc, on_demand: true)
    with_token_show_home(gate) do |host, home|
      me = token_show_signer("laptop")
      gate.show!
      ticket = Burl::Serve::Client.pair_request(host.base_url, me, token_show_checked(host, gate, home))
      host.pair_requests.map(&.id).should eq([ticket.id])
      host.code_access_open.requests.should eq(1)

      host.end_code_access!
      host.pair_requests.should be_empty
      host.code_access_open.requests.should eq(0)
      expect_raises(ArgumentError, "that request is gone") { host.accept_pair!(ticket.id, home) }
      # The asker reads what it reads once its two minutes are over.
      gone = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.pair_poll(host.base_url, ticket, me.root.fingerprint) }
      gone.status.should eq(404)
      gone.detail.should eq("no such pair request; it may have expired")
    end
  end

  it "keeps a plain Serve's token, whose gate is not on demand, good whatever Hide is called" do
    gate = Burl::Serve::Gate.new
    with_token_show_home(gate) do |host, home|
      me = token_show_signer("laptop")
      checked = token_show_checked(host, gate, home)
      gate.hide!
      ticket = Burl::Serve::Client.pair_request(host.base_url, me, checked)
      host.pair_requests.map(&.id).should eq([ticket.id])
    end
  end
end

describe "the showing a gate is in (plan 2542, Hide clears the host's pair tokens)" do
  it "numbers each showing of an on-demand gate, and has none between them" do
    # Show again while one shows keeps the number (CODEAGAIN, rule 11): a
    # pairing under way goes on.
    clock = TokenShowClock.new(Time.utc(2026, 12, 13, 9, 0, 0))
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    gate.showing_now.should be_nil
    gate.show!
    first = gate.showing_now.not_nil!
    gate.show!
    second = gate.showing_now.not_nil!
    second.should eq(first)
    gate.hide!
    gate.showing_now.should be_nil
    gate.show!
    third = gate.showing_now.not_nil!
    third.should_not eq(first)
    clock.advance(Burl::Serve::Gate::SHOW_FOR)
    gate.showing_now.should be_nil
    gate.show!
    [first, third].should_not contain(gate.showing_now.not_nil!)
  end

  it "has one showing that never ends for a gate that is not on demand" do
    gate = Burl::Serve::Gate.new
    before = gate.showing_now
    before.should_not be_nil
    gate.show!
    gate.hide!
    gate.showing_now.should eq(before)
  end
end
