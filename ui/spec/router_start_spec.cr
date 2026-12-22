require "./spec_helper"
require "../src/burl_ui/router_start"

# "Start the service now" in the router window (plan 1629, ROUTER-4b-3; frame router-6): what the
# window knows while it waits for a service it has started, and how it finds the program. The
# button and the drawing are the router-6 scenarios.
describe Burl::UI::RouterWindow::StartAttempt do
  t0 = Time.instant
  starting = -> { Burl::UI::RouterWindow::StartAttempt.starting(t0) }

  it "keeps waiting while the service is not up, the process lives and the time is not out" do
    attempt = starting.call.poll(running: false, exited: nil, now: t0 + 2.seconds)
    attempt.not_nil!.starting?.should be_true
  end

  it "is finished (nothing to show) as soon as the service answers" do
    starting.call.poll(running: true, exited: nil, now: t0 + 1.second).should be_nil
  end

  it "fails with the reason when the process ended before it answered" do
    attempt = starting.call.poll(running: false, exited: "burl-backend stopped (exit 1): the control socket is in use", now: t0 + 1.second).not_nil!
    attempt.starting?.should be_false
    attempt.message.should eq("burl-backend stopped (exit 1): the control socket is in use")
  end

  it "fails with the time it waited when nothing answers" do
    attempt = starting.call.poll(running: false, exited: nil, now: t0 + Burl::UI::RouterWindow::StartAttempt::TIMEOUT).not_nil!
    attempt.message.not_nil!.should contain("did not answer within 8 s")
  end

  it "stays failed, and does not turn into success if the service answers later" do
    failed = Burl::UI::RouterWindow::StartAttempt.failed("no")
    failed.poll(running: true, exited: nil, now: t0).should be(failed)
  end
end

describe Burl::UI::RouterWindow::ServiceLauncher do
  it "starts the burl-backend that sits beside burl-router, and logs to its file" do
    dir = File.join(Dir.tempdir, "burl-launcher-#{Random::Secure.hex(6)}")
    begin
      Dir.mkdir_p(dir)
      File.write(File.join(dir, "burl-backend"), "#!/bin/sh\necho \"started with: $@\"\n")
      File.chmod(File.join(dir, "burl-backend"), 0o755)
      launcher = Burl::UI::RouterWindow::ServiceLauncher.new(File.join(dir, "log", "router.log"), File.join(dir, "burl-router"))
      launcher.program.should eq(File.join(dir, "burl-backend"))
      launcher.start
      until launcher.exit_status
        sleep 10.milliseconds
      end
      launcher.exit_status.not_nil!.success?.should be_true
      launcher.last_line.should eq("started with: router")
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "says burl-backend is missing when it is neither beside the window nor on PATH" do
    saved = ENV["PATH"]?
    begin
      ENV["PATH"] = "/nonexistent-dir-for-the-spec"
      launcher = Burl::UI::RouterWindow::ServiceLauncher.new("/tmp/unused.log", "/nonexistent/burl-router")
      expect_raises(Burl::UI::RouterWindow::ServiceLauncher::Missing, "burl-backend was not found") { launcher.program }
    ensure
      saved ? (ENV["PATH"] = saved) : ENV.delete("PATH")
    end
  end

  # The service prints tracing's lines to the same log, as it exits too
  # (plan 1507, BUG FORKREASON).
  it "leaves tracing's lines out of the last line, and has none when there is no other" do
    dir = File.join(Dir.tempdir, "burl-launcher-#{Random::Secure.hex(6)}")
    begin
      Dir.mkdir_p(dir)
      log = File.join(dir, "router.log")
      launcher = Burl::UI::RouterWindow::ServiceLauncher.new(log, nil)
      File.write(log, "burl-backend: the port is in use\nburl-backend: tracing failing -- TlsVerifyFailed: x\n\n")
      launcher.last_line.should eq("burl-backend: the port is in use")
      File.write(log, "burl-backend: tracing failing -- TlsVerifyFailed: x\n")
      launcher.last_line.should be_nil
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "has no last line before the service has written anything" do
    Burl::UI::RouterWindow::ServiceLauncher.new("/nonexistent-dir/router.log", nil).last_line.should be_nil
  end
end
