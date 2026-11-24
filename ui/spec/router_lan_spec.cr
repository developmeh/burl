require "./spec_helper"
require "../src/burl_ui/router_panels"

# "Who can reach this router" (plan 1629, ROUTER-4b-4b; frame router-8 on REVIEW 1633): the tick for the LAN,
# what the window says about a choice that has not taken effect yet, and the restart that applies it. The
# drawing and the mouse are the router-8 scenarios.
private def status(bind : String, all : Bool, saved : Bool) : Burl::UI::RouterWindow::ServiceStatus
  Burl::UI::RouterWindow::ServiceStatus.from_json(%({"host":"nixos","bind":"#{bind}","port":7374,"all_interfaces":#{all},"up_seconds":60,"notebooks":2,"serving":2,"lan_saved":#{saved}}))
end

describe Burl::UI::RouterWindow::LanChoice do
  it "is unticked, and takes nothing on trust, for a service on loopback with nothing saved" do
    choice = Burl::UI::RouterWindow::LanChoice.for(status("127.0.0.1", false, false))
    {choice.checked?, choice.pending?}.should eq({false, false})
  end

  it "ticks to the saved choice, whatever the running service bound" do
    Burl::UI::RouterWindow::LanChoice.for(status("127.0.0.1", false, true)).checked?.should be_true
    Burl::UI::RouterWindow::LanChoice.for(status("0.0.0.0", true, false)).checked?.should be_false
  end

  it "is pending when the saved choice is not what the service bound, in either direction" do
    Burl::UI::RouterWindow::LanChoice.for(status("127.0.0.1", false, true)).pending?.should be_true
    Burl::UI::RouterWindow::LanChoice.for(status("0.0.0.0", true, false)).pending?.should be_true
    Burl::UI::RouterWindow::LanChoice.for(status("0.0.0.0", true, true)).pending?.should be_false
  end

  it "asks for the opposite of what is saved" do
    Burl::UI::RouterWindow::LanChoice.for(status("127.0.0.1", false, false)).toggle_args.should eq({"on" => "true"})
    Burl::UI::RouterWindow::LanChoice.for(status("0.0.0.0", true, true)).toggle_args.should eq({"on" => "false"})
  end

  it "says where only this machine reaches the router, in the words of the main app's Serve panel" do
    text = Burl::UI::RouterWindow::LanChoice.for(status("127.0.0.1", false, false)).help_lines.join(" ")
    text.should contain("only this machine reaches the router, at 127.0.0.1:7374")
    text.should contain("nothing is announced on the network")
    text.should contain("a phone or another computer can find and reach it")
  end

  it "sends the choice, and keeps the service's sentence when it refuses" do
    sent = [] of Hash(String, String)
    choice = Burl::UI::RouterWindow::LanChoice.for(status("127.0.0.1", false, false))
    choice.submit! { |args| sent << args }.should be_nil
    sent.should eq([{"on" => "true"}])
    choice.submit! { |_| raise Burl::Router::Refused.new("\"on\" must be true or false") }.should eq("\"on\" must be true or false")
    choice.submit! { |_| raise Burl::Router::Control::Down.new("no router service is answering at /x") }.should eq("no router service is answering at /x")
  end
end

describe Burl::UI::RouterWindow::RestartAttempt do
  t0 = Time.instant
  fresh = -> { Burl::UI::RouterWindow::RestartAttempt.new(t0) }
  grace = Burl::UI::RouterWindow::RestartAttempt::GRACE

  it "waits while the service is still up, having been asked to stop" do
    step = fresh.call.poll(running: true, now: t0 + 1.second)
    {step.attempt.not_nil!.failed?, step.launch}.should eq({false, false})
  end

  it "waits out a grace period once it is down, so a supervisor can bring it back itself" do
    attempt = fresh.call
    down = attempt.poll(running: false, now: t0 + 1.second)
    down.launch.should be_false
    still = down.attempt.not_nil!.poll(running: false, now: t0 + 1.second + grace - 1.millisecond)
    still.launch.should be_false
  end

  it "starts it itself, once, when nothing brought it back" do
    first = fresh.call.poll(running: false, now: t0 + 1.second)
    launch = first.attempt.not_nil!.poll(running: false, now: t0 + 1.second + grace)
    launch.launch.should be_true
    again = launch.attempt.not_nil!.poll(running: false, now: t0 + 1.second + grace + 1.second)
    again.launch.should be_false
  end

  it "is finished, with no launch, when a supervisor brought it back inside the grace period" do
    first = fresh.call.poll(running: false, now: t0 + 1.second)
    back = first.attempt.not_nil!.poll(running: true, now: t0 + 2.seconds)
    {back.attempt, back.launch}.should eq({nil, false})
  end

  it "is finished once it answers after being launched" do
    first = fresh.call.poll(running: false, now: t0 + 1.second)
    launched = first.attempt.not_nil!.poll(running: false, now: t0 + 1.second + grace)
    done = launched.attempt.not_nil!.poll(running: true, now: t0 + 4.seconds)
    done.attempt.should be_nil
  end

  it "fails, saying so, when the service never stops" do
    step = fresh.call.poll(running: true, now: t0 + Burl::UI::RouterWindow::RestartAttempt::TIMEOUT)
    step.attempt.not_nil!.failed?.should be_true
    step.attempt.not_nil!.message.not_nil!.should contain("did not stop")
  end

  it "fails, saying so, when it was launched and never answered" do
    first = fresh.call.poll(running: false, now: t0 + 1.second)
    launched = first.attempt.not_nil!.poll(running: false, now: t0 + 1.second + grace)
    step = launched.attempt.not_nil!.poll(running: false, now: t0 + Burl::UI::RouterWindow::RestartAttempt::TIMEOUT + 1.second)
    step.attempt.not_nil!.message.not_nil!.should contain("did not come back")
  end

  # The launched phase's deadline, either side of exactly TIMEOUT: a restart that has run for TIMEOUT has run out of time
  # (#532, `now - @since < TIMEOUT` in `poll`).
  describe "once launched" do
    timeout = Burl::UI::RouterWindow::RestartAttempt::TIMEOUT
    launched = -> {
      first = fresh.call.poll(running: false, now: t0 + 1.second)
      first.attempt.not_nil!.poll(running: false, now: t0 + 1.second + grace).attempt.not_nil!
    }

    it "keeps waiting just before TIMEOUT" do
      step = launched.call.poll(running: false, now: t0 + timeout - 1.millisecond)
      {step.attempt.not_nil!.failed?, step.launch}.should eq({false, false})
    end

    it "fails at exactly TIMEOUT" do
      step = launched.call.poll(running: false, now: t0 + timeout)
      step.attempt.not_nil!.failed?.should be_true
      step.attempt.not_nil!.message.not_nil!.should contain("did not come back")
    end

    it "still fails just after TIMEOUT" do
      step = launched.call.poll(running: false, now: t0 + timeout + 1.millisecond)
      step.attempt.not_nil!.failed?.should be_true
    end
  end
end
