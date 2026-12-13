require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 2583, PF5 (Paul, REVIEW 2558 item 3, "as drawn"; frame f2-terminal-links-and-sign-out): a browser's sign-in on a
# router from a terminal. `router pairs` lists a browser waiting for Allow beside the phones, `accept` and `refuse`
# answer either kind by the start of its id, `router links` lists a notebook's keys and the browsers signed in to it,
# and `router sign-out` ends one browser's sign-in at once.

# A browser types `name`'s code; the cookie it holds.
private def browser_signs_in(rig : PairRig, name : String) : HTTP::Headers
  cookie = Burl::Serve::Host.session_cookie_name("/n/#{name}")
  response = HTTP::Client.post("#{rig.url(name)}/session", form: {"code" => rig.code(name)})
  response.status_code.should eq(200)
  HTTP::Headers{"Cookie" => "#{cookie}=#{response.cookies[cookie].value}"}
end

private def browser_reads(rig : PairRig, name : String, cookie : HTTP::Headers) : Int32
  HTTP::Client.get("#{rig.url(name)}/roots", headers: cookie).status_code
end

private def browser_waiting(rig : PairRig) : Burl::Router::SignInRequest
  Array(Burl::Router::SignInRequest).from_json(rig.control.call("sign-in-requests").to_json).first
end

private def waiting_pair(id : String) : Burl::Router::Pending
  Burl::Router::Pending.new("recipes", "/home/p/recipes.burl", nil, id, "SHA256:phone", "pauls-pixel",
    "192.168.1.70:40000", nil, 90)
end

private def waiting_browser(id : String) : Burl::Router::SignInRequest
  Burl::Router::SignInRequest.new("recipes", id, "192.168.1.61:51234", "amber . falcon", 110)
end

describe "a browser's sign-in from a terminal (PF5)" do
  it "lists a browser waiting in router pairs, with its two words, and accept allows it by the start of its id" do
    with_pair_rig do |rig|
      cookie = browser_signs_in(rig, "a")
      waiting = browser_waiting(rig)

      status, printed, err = rig.cli("pairs")
      {status, err}.should eq({0, ""})
      line = printed.lines.find!(&.includes?(waiting.id))
      line.split.first.should eq("a")
      line.should contain(waiting.words)
      line.should contain("  browser  127.0.0.1  ")
      line.should end_with("s left")

      # Before Allow the browser reads nothing.
      browser_reads(rig, "a", cookie).should eq(401)

      status, printed, err = rig.cli("accept", waiting.id[0, 4])
      {status, err}.should eq({0, ""})
      printed.should eq("allowed the browser at 127.0.0.1 into a\n")
      browser_reads(rig, "a", cookie).should eq(200)
      rig.cli("pairs")[1].should_not contain(waiting.id)
    end
  end

  it "rejects a browser by the start of its id, and it reads nothing" do
    with_pair_rig do |rig|
      cookie = browser_signs_in(rig, "a")
      waiting = browser_waiting(rig)
      status, printed, err = rig.cli("refuse", waiting.id[0, 4])
      {status, err}.should eq({0, ""})
      printed.should eq("Sign-in rejected: the browser at 127.0.0.1 for a\n")
      browser_reads(rig, "a", cookie).should eq(401)
    end
  end

  it "lists a notebook's keys and the browsers signed in to it, in router links" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      rig.cli("accept", ticket.id)[0].should eq(0)
      browser_signs_in(rig, "a")
      waiting = browser_waiting(rig)
      rig.cli("accept", waiting.id)[0].should eq(0)

      status, printed, err = rig.cli("links", "a")
      {status, err}.should eq({0, ""})
      lines = printed.lines
      lines[0].should eq("keys")
      lines[1].should start_with("  #{rig.phone.name}")
      lines[1].should contain(rig.phone.fingerprint[0, 11] + "...")
      lines[1].should contain("linked")
      lines[2].should eq("browsers signed in")
      lines[3].should start_with("  #{waiting.id}  127.0.0.1  allowed just now")
      lines.size.should eq(4)

      # Another notebook lists neither.
      rig.cli("links", "b")[1].should eq("keys\n  none\nbrowsers signed in\n  none\n")
    end
  end

  it "signs a browser out by the start of its id, and it reads nothing at once" do
    with_pair_rig do |rig|
      cookie = browser_signs_in(rig, "a")
      waiting = browser_waiting(rig)
      rig.cli("accept", waiting.id)[0].should eq(0)
      browser_reads(rig, "a", cookie).should eq(200)

      status, printed, err = rig.cli("sign-out", "a", waiting.id[0, 4])
      {status, err}.should eq({0, ""})
      printed.should eq("signed out the browser at 127.0.0.1 from a\n")
      browser_reads(rig, "a", cookie).should eq(401)
      rig.cli("links", "a")[1].should end_with("browsers signed in\n  none\n")

      # Once more: none is signed in with that id, in one sentence.
      status, printed, err = rig.cli("sign-out", "a", waiting.id[0, 4])
      {status, printed}.should eq({1, ""})
      err.should eq("burl-backend: no browser signed in to a has a sign-in starting #{waiting.id[0, 4].inspect}\n")
    end
  end

  it "wants a notebook for links, and a notebook and an id for sign-out" do
    with_pair_rig do |rig|
      rig.cli("links")[0].should eq(1)
      rig.cli("sign-out", "a")[0].should eq(1)
      rig.cli("links")[2].should contain("router links NAME")
      rig.cli("sign-out", "a")[2].should contain("router sign-out NAME ID")
    end
  end
end

describe "which waiting request the start of an id names (PF5)" do
  it "names a phone's request or a browser's, whichever alone starts with it" do
    pairs = [waiting_pair("9c1e2b40")]
    browsers = [waiting_browser("4f2a7d11")]
    Burl::Router::SignInCLI.pick("9c1", pairs, browsers).should eq(pairs[0])
    Burl::Router::SignInCLI.pick("4f2a", pairs, browsers).should eq(browsers[0])
  end

  it "names both kinds, and asks for more of it, when the start of an id is a phone's and a browser's" do
    error = expect_raises(Burl::Router::Refused) do
      Burl::Router::SignInCLI.pick("4f", [waiting_pair("4f00aa11")], [waiting_browser("4f2a7d11")])
    end
    error.message.should eq(%("4f" starts a pair request from pauls-pixel and a browser's sign-in from 192.168.1.61; type more of it))
  end

  it "asks for more of it when the start names two of one kind, and says when it names none" do
    error = expect_raises(Burl::Router::Refused) do
      Burl::Router::SignInCLI.pick("4f", [] of Burl::Router::Pending, [waiting_browser("4f2a7d11"), waiting_browser("4f9e0000")])
    end
    error.message.should eq(%("4f" starts more than one waiting request; type more of it))
    error = expect_raises(Burl::Router::Refused) do
      Burl::Router::SignInCLI.pick("zz", [waiting_pair("9c1e2b40")], [waiting_browser("4f2a7d11")])
    end
    error.message.should eq(%(no pair request or browser's sign-in starting "zz" is waiting: it expired, or was answered))
  end

  it "names a browser by its address without the port" do
    Burl::Router::SignInCLI.address_of("192.168.1.61:51234").should eq("192.168.1.61")
    Burl::Router::SignInCLI.address_of("[fe80::1]:51234").should eq("fe80::1")
    Burl::Router::SignInCLI.address_of("").should eq("")
  end

  it "says how long ago, as the window does" do
    Burl::Router::SignInCLI.ago(20).should eq("just now")
    Burl::Router::SignInCLI.ago(12 * 60).should eq("12 min ago")
    Burl::Router::SignInCLI.ago(3 * 3600).should eq("3 h ago")
    Burl::Router::SignInCLI.ago(50 * 3600).should eq("2 d ago")
  end
end
