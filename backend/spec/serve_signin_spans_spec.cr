require "./spec_helper"
require "../src/burl/serve"

# SIGNINSPANS (plan 411). ROUTERSESSION made `Gate::SESSION_IDLE`, a
# hand-set 8 hours, decide whether a sign-in still holds, and nothing
# reported it (Work guidance: a tool that decides reports its decisions).
# Every decision the gate makes is now one `burl.serve.signin` span,
# carrying its verdict and, for a session, how idle it was against the
# limit; never the code, the token or anything that names a person.

private class SigninClock
  property now : Time

  def initialize(@now : Time)
  end

  def proc : Proc(Time)
    -> { @now }
  end
end

private def signin_spans(&) : Array(Burl::OTel::Span)
  spans = [] of Burl::OTel::Span
  Burl::Trace.with_tracer(Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { spans << span; nil })) { yield }
  spans.select { |span| span.name == "burl.serve.signin" }
end

private def signin_verdicts(spans : Array(Burl::OTel::Span)) : Array(String)
  spans.map(&.attributes["burl.signin.verdict"].to_s)
end

describe "Serve::Gate's sign-in spans (SIGNINSPANS)" do
  t0 = Time.utc(2026, 12, 6, 12, 0, 0)

  it "reports a code admitted, denied, missing and throttled, with the step's failures" do
    gate = Burl::Serve::Gate.new
    spans = signin_spans do
      gate.admit(gate.code(t0), t0)
      gate.admit(nil, t0)
      3.times { gate.admit("000000" == gate.code(t0) ? "111111" : "000000", t0) }
      gate.admit(gate.code(t0), t0)
    end
    signin_verdicts(spans).should eq(["code_admitted", "code_missing", "code_denied", "code_denied", "code_denied", "code_throttled"])
    spans.map(&.attributes["burl.signin.failures"]).should eq([0_i64, 0_i64, 1_i64, 2_i64, 3_i64, 3_i64])
    spans.all? { |span| span.attributes["burl.signin.who"] == "serve" }.should be_true
  end

  it "reports a session started, held just under the idle limit, and expired just over it, with how idle it was" do
    clock = SigninClock.new(t0)
    gate = Burl::Serve::Gate.new(clock: clock.proc, who: "router")
    limit = Burl::Serve::Gate::SESSION_IDLE.total_seconds.to_i64
    spans = signin_spans do
      held = gate.mint_session
      clock.now += Burl::Serve::Gate::SESSION_IDLE - 1.second
      gate.valid_session?(held).should be_true
      expiring = gate.mint_session
      clock.now += Burl::Serve::Gate::SESSION_IDLE + 1.second
      gate.valid_session?(expiring).should be_false
    end
    signin_verdicts(spans).should eq(["session_started", "session_held", "session_started", "session_expired"])
    spans[1].attributes["burl.signin.idle_s"].should eq(limit - 1)
    spans[3].attributes["burl.signin.idle_s"].should eq(limit + 1)
    spans.each { |span| span.attributes["burl.signin.idle_limit_s"].should eq(limit) }
    spans[0].attributes["burl.signin.sessions_held"].should eq(1_i64)
    spans.all? { |span| span.attributes["burl.signin.who"] == "router" }.should be_true
  end

  it "reports no cookie, a forged token and one this gate has forgotten, each by name" do
    clock = SigninClock.new(t0)
    gate = Burl::Serve::Gate.new(clock: clock.proc)
    # A token another gate minted: well formed, and not this gate's.
    foreign = Burl::Serve::Gate.new(clock: clock.proc).mint_session
    spans = signin_spans do
      gate.valid_session?(nil)
      gate.valid_session?("no-dot-here")
      gate.valid_session?(foreign)
      token = gate.mint_session
      clock.now += Burl::Serve::Gate::SESSION_IDLE + 1.second
      gate.valid_session?(token)
      gate.valid_session?(token)
    end
    signin_verdicts(spans).should eq(["session_missing", "session_forged", "session_forged",
                                      "session_started", "session_expired", "session_unknown"])
  end

  it "names each refusal of a code not showing, a code used up, another address and an ended showing" do
    clock = SigninClock.new(t0)
    gate = Burl::Serve::Gate.new(clock: clock.proc, on_demand: true)
    spans = signin_spans do
      gate.admit(gate.code(t0)).should eq(Burl::Serve::Gate::Verdict::NotShowing)
      gate.show!
      gate.admit(gate.code(t0), use_up: true).should eq(Burl::Serve::Gate::Verdict::Admitted)
      gate.admit(gate.code(t0)).should eq(Burl::Serve::Gate::Verdict::Denied)
      token = gate.mint_session(from: "192.0.2.1")
      gate.valid_session?(token, "192.0.2.2").should be_false
      gate.hide!
      gate.valid_session?(token, "192.0.2.1").should be_false
    end
    signin_verdicts(spans).should eq(["code_not_showing", "code_admitted", "code_reused",
                                      "session_started", "session_elsewhere", "session_showing_ended"])
  end

  it "puts no code, token or secret on any span" do
    clock = SigninClock.new(t0)
    gate = Burl::Serve::Gate.new(clock: clock.proc)
    code = gate.code(t0)
    token = ""
    spans = signin_spans do
      gate.admit(code, t0)
      token = gate.mint_session
      gate.valid_session?(token)
    end
    spans.size.should eq(3)
    nonce = token.partition('.')[0]
    spans.each do |span|
      span.attributes.each do |_, value|
        text = value.to_s
        text.should_not contain(code)
        text.should_not contain(nonce)
      end
    end
  end
end
