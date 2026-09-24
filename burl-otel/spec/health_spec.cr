require "./spec_helper"

describe Burl::OTel::Health do
  it "starts unused, which is not the same as working" do
    # A burl started with tracing on that has had nothing to send is not
    # broken and is not proven either. ADR-0044 §7 -- a rendering that
    # said "working" here would be the false reassurance the section
    # exists to forbid.
    health = Burl::OTel::Health.new

    health.state.should eq(Burl::OTel::State::Unused)
    health.ever_succeeded?.should be_false
    health.ever_failed?.should be_false
    health.last_failure_kind.should eq(Burl::OTel::FailureKind::None)
  end

  describe "transitions" do
    # Each `#record_*` returns whether it changed the state, because
    # §7's stderr line fires on a working/failing *transition* and its
    # footer line on the *first* failure. Both are edges, and the record
    # cannot be asked about an edge after the fact.
    it "reports the first success as a change and the second as not" do
      health = Burl::OTel::Health.new

      health.record_success(10).should be_true
      health.record_success(10).should be_false
      health.state.should eq(Burl::OTel::State::Working)
    end

    it "reports a failure after a success as a change" do
      health = Burl::OTel::Health.new
      health.record_success(1)

      health.record_failure(Burl::OTel::FailureKind::Timeout, "10s").should be_true
      health.record_failure(Burl::OTel::FailureKind::Timeout, "10s").should be_false
      health.state.should eq(Burl::OTel::State::Failing)
    end

    it "reports a recovery as a change" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed)

      health.record_success(3).should be_true
      health.state.should eq(Burl::OTel::State::Working)
    end
  end

  it "keeps the last failure after a recovery, because the panel shows history" do
    health = Burl::OTel::Health.new
    health.record_failure(Burl::OTel::FailureKind::TlsVerifyFailed, "self-signed")
    health.record_success(5)

    health.state.should eq(Burl::OTel::State::Working)
    health.last_failure_kind.should eq(Burl::OTel::FailureKind::TlsVerifyFailed)
    health.last_failure_detail.should eq("self-signed")
    health.ever_failed?.should be_true
  end

  describe "partial success" do
    it "is its own state, distinct from failing" do
      # ADR-0044 §6: it arrives as HTTP 200 and MUST NOT be retried.
      # Anything that read this as a failure would produce a retry storm
      # against a collector that is working.
      health = Burl::OTel::Health.new
      health.record_partial_success(sent: 8, rejected: 2, detail: "2 spans rejected")

      # `should eq(Rejecting)` already excludes `Failing`; a second
      # assertion spelling that out could not fail on its own.
      health.state.should eq(Burl::OTel::State::Rejecting)
      health.sent.should eq(8)
      health.rejected.should eq(2)
      health.ever_succeeded?.should be_true
      health.last_failure_kind.should eq(Burl::OTel::FailureKind::PartialSuccess)
    end
  end

  describe "counters" do
    it "accumulates what was sent across exports" do
      health = Burl::OTel::Health.new
      health.record_success(10)
      health.record_success(7)

      health.sent.should eq(17)
    end

    it "takes the queue's drop count as a ride-along on a success" do
      health = Burl::OTel::Health.new
      health.record_success(10, dropped: 4)

      health.dropped.should eq(4)
    end

    it "accepts drops with no export, because an outage never produces one" do
      # The ride-along alone would report `dropped == 0` for the whole
      # of a fortnight-long outage, and "it stopped working and lost
      # nothing" is the reading §7 exists to prevent.
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed)
      health.record_dropped(2048)

      health.dropped.should eq(2048)
      health.state.should eq(Burl::OTel::State::Failing)
    end
  end

  it "clamps a detail string so a panel row stays a row" do
    health = Burl::OTel::Health.new
    health.record_failure(Burl::OTel::FailureKind::HttpError, "x" * 500)

    health.last_failure_detail.size.should eq(Burl::OTel::Health::DETAIL_LIMIT)
  end
end
