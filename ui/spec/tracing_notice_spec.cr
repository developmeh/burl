require "./spec_helper"
require "../src/burl_ui/tracing_notice"

# #563's footer line (note 201, option A): once, on the first export
# failure after tracing is enabled, for 2.5 seconds.
private def failing(kind = Burl::OTel::FailureKind::ConnectionFailed) : Burl::OTel::Health
  h = Burl::OTel::Health.new
  h.record_failure(kind, "refused")
  h
end

describe Burl::UI::TracingNotice do
  it "says the approved frame's sentence on a refused connection" do
    Burl::UI::TracingNotice.new.observe(failing, 0.0)
      .should eq("tracing: could not reach the collector - see Settings > Tracing")
  end

  it "is shown for 2.5 seconds from the failure, then gone" do
    n = Burl::UI::TracingNotice.new
    h = failing
    n.observe(h, 10.0).should_not be_nil
    n.observe(h, 12.49).should_not be_nil
    n.observe(h, 12.5).should be_nil
  end

  it "is shown ONCE: a later failure, or a recovery and a new failure, does not bring it back" do
    n = Burl::UI::TracingNotice.new
    h = failing
    n.observe(h, 0.0)
    n.observe(h, 3.0).should be_nil
    h.record_success(5)
    n.observe(h, 4.0).should be_nil
    h.record_failure(Burl::OTel::FailureKind::Timeout, "slow")
    n.observe(h, 5.0).should be_nil
  end

  it "is never shown when tracing works, or is off" do
    n = Burl::UI::TracingNotice.new
    ok = Burl::OTel::Health.new
    ok.record_success(3)
    n.observe(ok, 0.0).should be_nil
    n.observe(nil, 1.0).should be_nil
  end

  it "waits for the failure: nothing before it, the line from the frame it lands" do
    n = Burl::UI::TracingNotice.new
    h = Burl::OTel::Health.new
    n.observe(h, 0.0).should be_nil
    h.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "refused")
    n.observe(h, 30.0).should_not be_nil
    n.observe(h, 32.4).should_not be_nil
  end

  it "uses the panel's sentence for other kinds, so the two never say different things" do
    Burl::UI::TracingNotice.new.observe(failing(Burl::OTel::FailureKind::Timeout), 0.0)
      .should eq("tracing: the collector did not answer in time - see Settings > Tracing")
  end
end
