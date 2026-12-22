require "./spec_helper"

# ADR-0044 §7's third rendering, as a string (#563 S7).
#
# **The split with the other two suites is deliberate and it is about
# what each instrument is fit for.** `burl-otel/spec/exporter_spec.cr`
# owns the EDGE -- that a steadily failing collector produces one call
# and not forty -- and can say nothing about prose, because `Exporter`
# does not know a stderr line exists. `backend/spec/mcp_spec.cr` owns
# the fact that the line reaches a real process's stderr while its
# stdout stays protocol, and reads it through a subprocess, which is
# expensive and coarse. This file owns what the sentence SAYS, in
# process, with the record built by hand -- which is the only way to
# reach `State::Rejecting` and a detail that needs scrubbing at all.
describe Burl::Trace do
  describe ".transition_line" do
    it "names the program, the state and the failure kind" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "connection refused")

      line = Burl::Trace.transition_line("burl-mcp", health)

      line.should eq("burl-mcp: tracing failing -- ConnectionFailed: connection refused")
    end

    it "says so when the collector comes back, with the counts" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "connection refused")
      health.record_success(7, 3)

      Burl::Trace.transition_line("burl-backend", health)
        .should eq("burl-backend: tracing working -- 7 span(s) sent, 3 dropped")
    end

    it "distinguishes a partly rejecting collector from a failing one" do
      health = Burl::OTel::Health.new
      health.record_partial_success(4, 2, "2 rejected")

      line = Burl::Trace.transition_line("burl-mcp", health)

      # ADR-0044 §6: a 200 with `partialSuccess` is a WORKING collector
      # that refused some spans, and reporting it as a failure is what
      # would send somebody looking for an outage that is not there.
      line.should contain("partly rejected")
      line.should_not contain("failing")
      line.should contain("2 rejected")
    end

    # **The property the reds in `mcp_spec.cr` count.** They select
    # stderr lines by prefix and assert `size == 1`; a detail carrying a
    # newline would turn one transition into two lines and the count
    # would be wrong for a reason nobody would look for. `Transport`
    # scrubs its own details, but the unresolvable-hostname detail is
    # built in `Exporter#initialize` out of a name from `settings.json`
    # and has been through no such filter.
    it "keeps a detail with a newline in it to one line" do
      health = Burl::OTel::Health.new
      health.record_failure(
        Burl::OTel::FailureKind::ConnectionFailed,
        "could not resolve collector\nburl-mcp: tracing working -- forged"
      )

      line = Burl::Trace.transition_line("burl-mcp", health)

      line.lines.size.should eq 1
      line.should_not contain('\n')
    end

    # ADR-0044 §3's detail cap reaching the surface that shows it. A
    # panel row and a stderr line are both one line, and a collector
    # that answers 5xx with a page of HTML is the case.
    it "clamps a long detail" do
      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::HttpError, "HTTP 500: #{"x" * 4000}")

      line = Burl::Trace.transition_line("burl-mcp", health)

      line.size.should be < 400
    end
  end

  describe ".transition_sink" do
    it "writes one line per call to the IO it was given" do
      io = IO::Memory.new
      sink = Burl::Trace.transition_sink("burl-mcp", io)

      health = Burl::OTel::Health.new
      health.record_failure(Burl::OTel::FailureKind::Timeout, "no response within 10s")
      sink.call(health)
      health.record_success(1)
      sink.call(health)

      lines = io.to_s.lines
      lines.size.should eq 2
      lines[0].should contain("tracing failing -- Timeout")
      lines[1].should contain("tracing working")
    end

    # **The gate, not a paragraph.** `burl-mcp`'s stdout is the JSON-RPC
    # protocol and this is the one backend file whose whole job is to
    # write a line somewhere. A `STDOUT` here would be a silently
    # corrupted session, which is the failure mode ADR-0044 §5 spent a
    # section on. Read off the source because the default argument is
    # what decides it, and a default is not reachable from a call.
    it "has no stdout anywhere in its source" do
      source = File.read(File.join(__DIR__, "..", "src", "burl", "trace.cr"))
      code = source.lines.reject(&.lstrip.starts_with?('#')).join('\n')

      code.should_not match(/\bSTDOUT\b/)
      code.should_not match(/\bprint\b/)

      # **Every `puts` in this file is `io.puts`, counted rather than
      # pattern-matched.** `should_not match(/\bputs\b/)` is unusable
      # here -- the file legitimately contains one -- and a regexp
      # written to allow it (`/\bputs\b\s*$/`, say) matches neither the
      # allowed form nor the forbidden one, so it can never fail. Two
      # counts can.
      puts_calls = code.scan(/\bputs\b/).size
      io_puts_calls = code.scan(/\bio\.puts\b/).size
      puts_calls.should eq io_puts_calls

      # And the write exists at all, so that deleting it does not make
      # the equality above green by arithmetic.
      io_puts_calls.should eq 1
      code.should contain("io : IO = TerminalText::ERROR")
    end
  end
end

# A program that starts `burl-backend` and reads why it failed off its stderr
# must not take one of tracing's lines for the reason (plan 1507, BUG
# FORKREASON): the phone said "tracing failing -- TlsVerifyFailed" when the
# guidance above the note was not accepted.
describe "Burl::Trace.line?" do
  it "knows every line tracing can print, from either program" do
    Burl::Trace::Said.each do |said|
      Burl::Trace.line?(Burl::Trace.line("burl-backend", said, "a detail")).should be_true
      Burl::Trace.line?(Burl::Trace.line("burl-mcp", said)).should be_true
    end
  end

  it "knows the line for every state of the export" do
    failing = Burl::OTel::Health.new
    failing.record_failure(Burl::OTel::FailureKind::ConnectionFailed, "refused")
    working = Burl::OTel::Health.new
    working.record_success(1, 0)
    rejecting = Burl::OTel::Health.new
    rejecting.record_partial_success(1, 1, "1 rejected")
    {failing, working, rejecting, Burl::OTel::Health.new}.each do |health|
      Burl::Trace.line?(Burl::Trace.transition_line("burl-backend", health)).should be_true
    end
  end

  # What a `burl-backend` of an earlier release prints, word for word: the
  # program that reads it can be newer.
  it "knows the lines as released programs print them" do
    [
      "burl-backend: tracing working -- 1 span(s) sent, 0 dropped",
      "burl-backend: tracing partly rejected -- 2 rejected: no",
      "burl-backend: tracing failing -- TlsVerifyFailed: certificate verify failed",
      "burl-backend: tracing has exported nothing yet",
      "burl-backend: tracing not enabled: no such ca_file",
      "burl-backend: could not flush tracing: IO::Error",
    ].each { |line| Burl::Trace.line?(line).should be_true }
  end

  it "leaves a reason that only mentions tracing" do
    Burl::Trace.line?(%(burl-backend: no note "tracing failing -- why")).should be_false
    Burl::Trace.line?("burl-backend: tracing.burl already exists").should be_false
    Burl::Trace.line?("").should be_false
  end
end
