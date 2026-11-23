require "./spec_helper"
require "../src/burl_ui/tracing_status"

# The Tracing panel's status sentence (#563 S6b, ADR-0044 §7).
#
# **This suite is the instrument the render corpus cannot be**, and the
# reason is worth stating where it will be read rather than only in
# `tracing_status.cr`: nothing in burl installs a tracer yet, so
# `Burl::Trace.tracer.health` is `nil` in every binary and every scripted
# frame. `State::Working`, `State::Rejecting` and six of the eight
# `FailureKind`s are therefore states no golden can hold — they are
# reachable only by driving `Health` through its own `#record_*` verbs,
# which is what every example below does.
#
# The one state a scenario *can* reach is `CaUnreadable`, because the
# panel refuses it itself before any socket exists
# (`App#toggle_tracing_enabled!`); `tracing-ca-missing` is that frame.
describe Burl::UI::TracingStatus do
  # A record in the state its own verbs put it in, rather than one built
  # by hand: `Health` has no constructor that takes a state, on purpose,
  # and a fixture that reached around the verbs would be asserting a
  # shape this feature never sees.
  describe "the states a scenario cannot reach" do
    it "says Off when the setting is off, whatever the record holds" do
      health = Burl::OTel::Health.new
      health.record_success(12)
      Burl::UI::TracingStatus.line(health, enabled: false).should eq("Off")
    end

    it "says the setting is on but this process has no tracer" do
      Burl::UI::TracingStatus.line(nil, enabled: true)
        .should eq("On. Takes effect the next time burl starts.")
    end

    it "distinguishes a live tracer that has sent nothing from one that is off" do
      Burl::UI::TracingStatus.line(Burl::OTel::Health.new, enabled: true)
        .should eq("On. Nothing has been sent yet.")
    end

    # Frame 3 as approved, to the comma in `1,284`.
    it "reports the count and the age of the last batch while working" do
      health = Burl::OTel::Health.new
      health.record_success(1284)
      now = health.last_success_at.not_nil! + 3.seconds
      Burl::UI::TracingStatus.line(health, enabled: true, now: now)
        .should eq("Sending. 1,284 spans, last batch 3s ago.")
    end

    it "coarsens the age past a minute and past an hour" do
      health = Burl::OTel::Health.new
      health.record_success(1)
      at = health.last_success_at.not_nil!
      Burl::UI::TracingStatus.line(health, enabled: true, now: at + 4.minutes)
        .should eq("Sending. 1 span, last batch 4m ago.")
      Burl::UI::TracingStatus.line(health, enabled: true, now: at + 2.hours)
        .should eq("Sending. 1 span, last batch 2h ago.")
    end

    # A working exporter that has *also* lost items to a full queue is the
    # case ADR-0044 §7 is about -- "it stopped working and lost nothing"
    # is the reading it exists to prevent -- so the drop count survives
    # into the working sentence rather than only into the failing one.
    it "names drops that happened while it was otherwise working" do
      health = Burl::OTel::Health.new
      health.record_success(10, dropped: 4)
      now = health.last_success_at.not_nil!
      Burl::UI::TracingStatus.line(health, enabled: true, now: now)
        .should eq("Sending. 10 spans, last batch 0s ago. 4 dropped.")
    end

    # `State::Rejecting` must never say "retrying": ADR-0044 §6 makes a
    # partial success the one outcome that MUST NOT be retried, and a
    # sentence claiming otherwise would describe the opposite of what the
    # exporter does.
    it "reports a partial success without promising a retry" do
      health = Burl::OTel::Health.new
      health.record_partial_success(90, 10, "10 rejected")
      line = Burl::UI::TracingStatus.line(health, enabled: true)
      line.should eq("Sending, but 10 of them were rejected by the collector. 90 spans accepted.")
      line.should_not contain("retry")
    end
  end

  # The boundary the wireframes never named. Every approved frame used a
  # plausible 512 or 1,284, so every fixture written from them inherited
  # a plural -- and the real binary read `Sending. 1 spans` the first
  # time a live tracer put a count of one in front of the panel. Found
  # by driving it, and unfindable from the frames.
  describe "counts of exactly one" do
    it "says 1 span, not 1 spans, while sending" do
      health = Burl::OTel::Health.new
      health.record_success(1)
      Burl::UI::TracingStatus.line(health, enabled: true, now: health.last_success_at.not_nil!)
        .should eq("Sending. 1 span, last batch 0s ago.")
    end

    it "still says spans for two" do
      health = Burl::OTel::Health.new
      health.record_success(2)
      Burl::UI::TracingStatus.line(health, enabled: true, now: health.last_success_at.not_nil!)
        .should contain("2 spans")
    end

    it "says 1 span dropped in the failure line" do
      health = Burl::OTel::Health.new
      health.record_dropped(1)
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "refused")
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("Could not reach the collector. 1 span dropped, retrying.")
    end
  end

  # One example per `FailureKind`, which is what makes the exhaustive
  # `case` in `#failure_sentence` worth having: a member added to that
  # enum fails the compile there and is missing a line here.
  describe "the failure sentences" do
    it "names an unreadable CA as a typo and says nothing is being sent" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::CaUnreadable, "no such file")
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("Cannot read that certificate file. Nothing is being sent.")
    end

    # Frame 5 as approved. Its whole point is being a *different* sentence
    # from the one above -- `FailureKind`'s own header calls these "the
    # pair most often confused for each other" -- so the assertion is that
    # the two differ, not only that each is a string.
    it "names a rejected certificate separately from an unreadable one" do
      verify = Burl::OTel::Health.new
      verify.record_dropped(512)
      verify.record_failure(Burl::OTel::FailureKind::TlsVerifyFailed, "certificate verify failed")
      unreadable = Burl::OTel::Health.new
      unreadable.record_failure(Burl::OTel::FailureKind::CaUnreadable, "no such file")

      line = Burl::UI::TracingStatus.line(verify, enabled: true)
      line.should eq("The collector's certificate was not accepted by that CA. " \
                     "512 spans dropped, retrying.")
      line.should_not eq(Burl::UI::TracingStatus.line(unreadable, enabled: true))
    end

    # Frame 6 as approved, and the status now comes off `Health` rather
    # than out of the detail string. S6b parsed it back with an anchored
    # regex and flagged that as a gap in the record rather than a
    # preference; the field exists, so the parse is gone.
    #
    # **The detail here still says `HTTP 400` while the status is passed
    # separately, and that is deliberate** -- it is what `Transport`
    # actually records, so it is also the case in which a regex would
    # quietly go on working after the field arrived. The example after
    # this one is the one that cannot be satisfied that way.
    it "renders the status code off Health" do
      health = Burl::OTel::Health.new
      health.record_dropped(512)
      health.record_failure(Burl::OTel::FailureKind::HttpError, "HTTP 400: bad request", 400)
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("The collector answered 400. Check the address scheme is https. " \
                   "512 spans dropped, retrying.")
    end

    # The one a regex over the detail CANNOT pass: no `HTTP nnn` anywhere
    # in the prose, the code supplied only as a field. A reader that went
    # back to parsing would say "the collector refused the batch:
    # upstream closed" and this goes red.
    it "renders a status the detail string does not mention" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::HttpError, "upstream closed", 502)
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("The collector answered 502. Check the address scheme is https.")
    end

    # The `nil` arm, which is no longer a fallback for a failed match --
    # there is no match to fail. It is a failure that genuinely had no
    # HTTP status, which is most of them, and the diagnosis must survive.
    it "keeps the whole detail when there was no status at all" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::HttpError, "proxy ate it")
      health.last_failure_status.should be_nil
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("Batch rejected by the collector: proxy ate it.")
    end

    # A status left over from an earlier HTTP failure must not be
    # rendered beside a fresh failure of another kind. `#record_failure`
    # assigns the field unconditionally, including the nil; this is that
    # rule seen from the reader's side, where it would actually mislead.
    it "does not carry a stale status into the next failure" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::HttpError, "HTTP 503", 503)
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "connection refused")
      health.last_failure_status.should be_nil
      Burl::UI::TracingStatus.line(health, enabled: true).should_not contain("503")
    end

    it "names an unreachable collector" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "connection refused")
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("Could not reach the collector.")
    end

    it "names a timeout" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::Timeout, "no response within 10s")
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("The collector did not answer in time.")
    end

    # `Misconfigured`'s detail is `Resolution.protocol_refusal`'s own
    # sentence, already written for a person, so the panel forwards it
    # rather than writing a second one that says less.
    it "forwards a refusal's own wording" do
      health = Burl::OTel::Health.new
      refusal = "OTEL_EXPORTER_OTLP_PROTOCOL=grpc is configured, and burl-otel speaks http/json only"
      health.record_failure(Burl::OTel::FailureKind::Misconfigured, refusal)
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("#{refusal}.")
    end

    it "names an internal failure as tracing's own" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::Internal, "IO::Error")
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("Tracing itself failed: IO::Error.")
    end

    it "says what it saw for a failure with no stated cause" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::None)
      Burl::UI::TracingStatus.line(health, enabled: true)
        .should eq("Tracing reported a failure with no stated cause.")
    end
  end

  # ADR-0044 §7: a CA that will not load is refused while the person is
  # looking at the panel, so the refusal is a fact about the *typing* and
  # there is no export attempt for a record to have an opinion about.
  describe "a refusal made before any export" do
    it "beats every other state, including a record that once worked" do
      health = Burl::OTel::Health.new
      health.record_success(99)
      Burl::UI::TracingStatus.line(health, enabled: true,
        refusal: "Cannot read that certificate file. Nothing is being sent.")
        .should eq("Cannot read that certificate file. Nothing is being sent.")
    end

    # The control for the example above: with the refusal taken away and
    # everything else identical, the sentence must change. Without this
    # the assertion is satisfied by a function that ignores `health`
    # entirely.
    it "and the same record without a refusal says something else" do
      health = Burl::OTel::Health.new
      health.record_success(99)
      now = health.last_success_at.not_nil!
      Burl::UI::TracingStatus.line(health, enabled: true, now: now)
        .should eq("Sending. 99 spans, last batch 0s ago.")
    end
  end
end
