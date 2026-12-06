require "./spec_helper"
require "http/server"

# SERVESTOP-SPANS (plan 411). `burl-backend serve` stops on Ctrl-C with
# `exit 0` from inside its trap, and the exporter's flush used to run only
# after `CLI.run` returned, so a serve stopped inside its batch window
# exported nothing from that window (measured 2026-12-06: six sign-in
# spans, stopped 1 s later, none reached Tempo). `Burl::Trace.start_cli`
# now registers the flush with `at_exit`, which every `exit` runs.
#
# `spec/support/serve_stop_probe.cr` stops exactly that way, and a stub
# collector here is what has to receive the span.

# Built on first use and never at load, as `mcp_spec.cr`'s probe is: this
# spec binary is re-run as a child by other specs, and a top-level build
# would run once per child (plan 281, CHECKMEM).
private module ServeStopProbe
  @@binary : String?

  def self.binary : String
    @@binary ||= begin
      binary = File.tempname("burl-serve-stop-probe")
      source = File.join(__DIR__, "support", "serve_stop_probe.cr")
      status = Process.run("crystal", ["build", "--no-debug", "-o", binary, source])
      raise "could not build #{source}" unless status.success?
      binary
    end
  end
end

# A collector that keeps every POST body it is sent.
private class StopStubCollector
  getter bodies = Channel(String).new(16)
  getter port : Int32

  def initialize
    @server = HTTP::Server.new do |context|
      @bodies.send(context.request.body.try(&.gets_to_end) || "")
      context.response.status_code = 200
      context.response.content_type = "application/json"
      context.response.print("{}")
    end
    @port = @server.bind_tcp("127.0.0.1", 0).port
    spawn { @server.listen }
    Fiber.yield
  end

  def close : Nil
    @server.close
  end
end

# Runs the probe with tracing pointed at `endpoint` (nil: tracing off),
# waits for "ready", stops it with SIGINT `after` that, and returns its
# exit status.
private def stop_probe(endpoint : String?, after : Time::Span) : Process::Status
  home = File.tempname("burl-serve-stop-home")
  Dir.mkdir_p(home)
  env = {"HOME" => home, "XDG_CONFIG_HOME" => File.join(home, "config"),
         "BURL_TRACE" => endpoint ? "1" : "0", "BURL_TRACE_ENDPOINT" => endpoint || ""}
  process = Process.new(ServeStopProbe.binary, env: env, clear_env: false, output: :pipe, error: :inherit)
  begin
    process.output.gets.should eq("ready")
    sleep after
    process.signal(Signal::INT)
    process.wait
  ensure
    process.terminate rescue nil
    FileUtils.rm_rf(home)
  end
end

describe "a CLI process stopped inside its batch window (SERVESTOP-SPANS)" do
  it "still exports the window's spans when a trap ends it with exit" do
    collector = StopStubCollector.new
    begin
      status = stop_probe("http://127.0.0.1:#{collector.port}", 200.milliseconds)
      status.success?.should be_true
      body = select
      when received = collector.bodies.receive
        received
      when timeout(5.seconds)
        ""
      end
      body.should contain("burl.spec.stop_probe")
    ensure
      collector.close
    end
  end

  it "sends nothing when tracing is off (the absence control)" do
    collector = StopStubCollector.new
    begin
      stop_probe(nil, 200.milliseconds).success?.should be_true
      got = select
      when received = collector.bodies.receive
        received
      when timeout(1.second)
        nil
      end
      got.should be_nil
    ensure
      collector.close
    end
  end
end
