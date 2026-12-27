require "./spec_helper"
require "../src/burl/router"
require "../src/burl/code_cli"
require "./support/router_pair_rig"

# SLICE PHONECODE at a router: which notebook a paired phone's `POST /code`
# reaches, what somebody at home sees of it, and what Stop, Revoke key and a
# second phone do to a code that a phone started. `phone_code_spec.cr` holds
# who gets a code and what the answer says. Each "no" stands beside the same
# question asked by a phone that gets a code.

# `method` `/n/NAME/code`, signed by `root` as a paired phone signs a sync.
private def phone_code_at(rig : PairRig, name : String, root : Burl::Identity::Root = rig.phone,
                          method : String = "POST") : HTTP::Client::Response
  path = "/n/#{name}/code"
  nonce = OnChannel.get("#{rig.url(name)}/nonce").body
  statement = Burl::Serve::SignedRequest.statement(method, path, Burl::Serve::SignedRequest::EMPTY_BODY,
    rig.hosts.host_key.pair.fingerprint, nonce)
  headers = Burl::Serve::SignedRequest.headers(root.fingerprint, rig.agent.store.signer(root).sign(statement), nonce)
  OnChannel.exec(method, "#{rig.base}#{path}", headers)
end

# The digits a phone was given.
private def phone_code_digits(response : HTTP::Client::Response) : String
  response.status_code.should eq(200)
  JSON.parse(response.body)["code"].as_s
end

private def phone_code_showing?(rig : PairRig, name : String) : Bool
  rig.hosts.code_state(name).showing
end

# The status of a burl that types `code` at notebook `name`.
private def phone_code_typed(rig : PairRig, name : String, code : String) : Int32
  OnChannel.get("#{rig.url(name)}/roots", HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}).status_code
end

# Pairs `root` with `name`, whose home key is signed first: without that a home
# gives no code at all.
private def phone_code_pair!(rig : PairRig, name : String, root : Burl::Identity::Root = rig.phone) : Nil
  rig.cli("sign-key", name)[0].should eq(0)
  rig.cli("accept", rig.ask(name, root).id)[0].should eq(0)
  rig.hosts.hide_code(name)
end

# A code holds one machine's request, so the second phone to pair types the
# next one.
private def phone_code_pair_next!(rig : PairRig, name : String, root : Burl::Identity::Root) : Nil
  rig.next_code!(name)
  phone_code_pair!(rig, name, root)
end

# A second phone, with a key of its own in the same agent.
private def phone_code_tablet(rig : PairRig) : Burl::Identity::Root
  key = rig.agent.keygen("ed25519", "tablet_ed25519")
  rig.agent.add(key)
  rig.agent.root(key, "tablet")
end

# What `burl-backend code NAME` prints.
private def phone_code_line(rig : PairRig, name : String) : String
  printed = IO::Memory.new
  Burl::CodeCLI.run(printed, IO::Memory.new, name).should eq(0)
  printed.to_s
end

# A tablet that has typed the code and not yet asked. Calling it asks.
private def phone_code_half_paired(rig : PairRig, name : String) : Proc(Burl::Serve::Client::PairTicket)
  asker = phone_code_tablet(rig)
  url = rig.url(name)
  checked = spec_checked(Burl::Serve::Client.pair_home(url, rig.code(name), met: OnChannel.met(url)))
  -> { Burl::Serve::Client.pair_request(url, rig.agent.store.signer(asker), checked, rig.hosts.host_key.pair.public_key) }
end

# A browser signed in to `name` with `code` and allowed at home: its cookie.
private def phone_code_browser(rig : PairRig, name : String, code : String) : HTTP::Headers
  cookie = Burl::Serve::Host.session_cookie_name("/n/#{name}")
  token = OnChannel.post("#{rig.url(name)}/session", form: {"code" => code}).cookies[cookie].value
  # None waits where the code alone signs a browser in (BROWSERCODE).
  rig.hosts.sign_in_requests.each { |waiting| rig.hosts.allow_sign_in(waiting.id) }
  HTTP::Headers{"Cookie" => "#{cookie}=#{token}"}
end

private def phone_code_browser_reads?(rig : PairRig, name : String, cookie : HTTP::Headers) : Bool
  OnChannel.get("#{rig.url(name)}/roots", cookie).status_code == 200
end

# The two ways a router ends a phone. `phone_code_spec.cr` has a key ended in burl.
PHONE_CODE_ENDINGS = {
  "Stop"       => ->(rig : PairRig, key : String) { rig.cli("stop", "a", key)[0] },
  "Revoke key" => ->(rig : PairRig, key : String) { rig.cli("revoke-key", "a", key)[0] },
}

describe "a paired phone asks a router for the code (PHONECODE)" do
  it "reaches only the notebook the phone is linked in, and starts no other notebook's code" do
    with_pair_rig do |rig|
      phone_code_pair!(rig, "a")
      phone_code_at(rig, "b").status_code.should eq(401)
      phone_code_showing?(rig, "b").should be_false

      phone_code_digits(phone_code_at(rig, "a")).should match(/\A\d{6}\z/)
      phone_code_showing?(rig, "a").should be_true
      phone_code_showing?(rig, "b").should be_false
    end
  end

  it "gives digits that let burl on another computer in" do
    with_pair_rig do |rig|
      phone_code_pair!(rig, "a")
      phone_code_typed(rig, "a", phone_code_digits(phone_code_at(rig, "a"))).should eq(200)
    end
  end

  it "says at home which key asked, by the name home has for it, also when it only joined" do
    with_pair_rig do |rig|
      phone_code_pair!(rig, "a")
      phone_code_line(rig, "a").should_not contain("pixel asked for it") # home started this one
      phone_code_digits(phone_code_at(rig, "a"))
      phone_code_line(rig, "a").should contain("pixel asked for it")
    end
  end

  # Home is told whom to stop, and stopping them ends what it says they
  # asked for.
  # On the router's own clock, as the others are not: the next code is waited
  # for.
  it "names the phone that started the showing, also after another joins it" do
    with_pair_rig do |rig|
      tablet = phone_code_tablet(rig)
      phone_code_pair!(rig, "a")
      phone_code_pair_next!(rig, "a", tablet)
      rig.hosts.hide_code("a") # pairing left home's own showing on
      phone_code_digits(phone_code_at(rig, "a"))
      phone_code_digits(phone_code_at(rig, "a", tablet))
      # Read, not shown: `code a` is a press of Show, which takes the showing over.
      line = rig.hosts.code_state("a").asked.to_s
      line.should contain("pixel asked for it")
      line.should_not contain("tablet asked for it")
    end
  end

  it "names no phone that home has stopped" do
    with_pair_rig do |rig|
      phone_code_pair!(rig, "a")
      rig.hosts.show_code("a")
      phone_code_digits(phone_code_at(rig, "a"))
      phone_code_line(rig, "a").should contain("pixel asked for it") # the control
      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)
      phone_code_showing?(rig, "a").should be_true # home's showing goes on
      phone_code_line(rig, "a").should_not contain("pixel asked for it")
    end
  end

  it "leaves a showing home took over going when the phone that started it is stopped, and frees the count" do
    with_pair_rig(movable: true) do |rig|
      tablet = phone_code_tablet(rig)
      phone_code_pair!(rig, "a")
      phone_code_pair_next!(rig, "a", tablet)
      rig.hosts.hide_code("a")
      9.times do
        phone_code_digits(phone_code_at(rig, "a"))
        rig.hosts.hide_code("a")
      end
      phone_code_digits(phone_code_at(rig, "a")) # the tenth, still showing
      rig.hosts.show_code("a")
      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)
      phone_code_showing?(rig, "a").should be_true
      rig.hosts.hide_code("a")
      phone_code_digits(phone_code_at(rig, "a", tablet)) # "limit" would be no digits
    end
  end

  it "ends a pairing under way when the phone that started the showing is stopped, for good" do
    with_pair_rig(movable: true) do |rig|
      phone_code_pair!(rig, "a")
      # The next code: the one that paired the phone holds no second request.
      rig.next_code!("a")
      rig.hosts.hide_code("a")
      asker = phone_code_tablet(rig)
      url = rig.url("a")
      digits = phone_code_digits(phone_code_at(rig, "a"))
      checked = spec_checked(Burl::Serve::Client.pair_home(url, digits, met: OnChannel.met(url)))
      ask = -> { Burl::Serve::Client.pair_request(url, rig.agent.store.signer(asker), checked, rig.hosts.host_key.pair.public_key) }
      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)
      expect_raises(Burl::Serve::Client::Refused) { ask.call }
      rig.hosts.show_code("a")
      expect_raises(Burl::Serve::Client::Refused) { ask.call }
    end
  end

  {"pause", "detach"}.each do |verb|
    it "answers no code and starts none for a notebook after #{verb}" do
      with_pair_rig do |rig|
        phone_code_pair!(rig, "a")
        phone_code_digits(phone_code_at(rig, "a"))
        url = rig.url("a")
        rig.cli(verb, "a")[0].should eq(0)
        {OnChannel.get("#{url}/code"), OnChannel.post("#{url}/code")}.each do |response|
          response.status_code.should_not eq(200)
          response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq(Burl::Serve::Host::REFUSED_NOT_SERVED)
          response.body.should_not match(/\d{6}/)
        end
      end
    end
  end

  it "does not end a pairing when Show a code is pressed again at home (CODEAGAIN)" do
    with_pair_rig do |rig|
      ask = phone_code_half_paired(rig, "a")
      rig.hosts.show_code("a")
      ask.call.id.should_not be_empty
    end
  end

  it "ends a pairing when home hides the code and a phone shows one again" do
    with_pair_rig do |rig|
      phone_code_pair!(rig, "a")
      ask = phone_code_half_paired(rig, "a")
      rig.hosts.hide_code("a")
      phone_code_digits(phone_code_at(rig, "a"))
      expect_raises(Burl::Serve::Client::Refused) { ask.call }
    end
  end

  PHONE_CODE_ENDINGS.each do |name, ending|
    it "#{name} ends the code this phone started, at once, and the next ask gets none" do
      with_pair_rig do |rig|
        phone_code_pair!(rig, "a")
        digits = phone_code_digits(phone_code_at(rig, "a"))
        phone_code_showing?(rig, "a").should be_true # the control
        ending.call(rig, rig.phone.fingerprint).should eq(0)
        phone_code_showing?(rig, "a").should be_false
        phone_code_at(rig, "a").status_code.should_not eq(200)
        phone_code_showing?(rig, "a").should be_false
        # Somebody at home shows one: the phone's digits are spent all the same.
        rig.hosts.show_code("a")
        phone_code_typed(rig, "a", digits).should eq(401)
      end
    end

    it "#{name} leaves a code going that home started, and spends the digits this phone was given" do
      with_pair_rig do |rig|
        phone_code_pair!(rig, "a")
        rig.hosts.show_code("a")
        digits = phone_code_digits(phone_code_at(rig, "a"))
        ending.call(rig, rig.phone.fingerprint).should eq(0)
        phone_code_showing?(rig, "a").should be_true
        phone_code_typed(rig, "a", digits).should eq(401)
      end
    end

    it "#{name} signs out a browser that came in with this phone's digits" do
      with_pair_rig do |rig|
        phone_code_pair!(rig, "a")
        browser = phone_code_browser(rig, "a", phone_code_digits(phone_code_at(rig, "a")))
        phone_code_browser_reads?(rig, "a", browser).should be_true # the control
        ending.call(rig, rig.phone.fingerprint).should eq(0)
        phone_code_browser_reads?(rig, "a", browser).should be_false
      end
    end

    it "#{name} leaves a browser signed in that came in before this phone asked" do
      with_pair_rig do |rig|
        phone_code_pair!(rig, "a")
        browser = phone_code_browser(rig, "a", rig.code("a"))
        phone_code_digits(phone_code_at(rig, "a"))
        ending.call(rig, rig.phone.fingerprint).should eq(0)
        phone_code_browser_reads?(rig, "a", browser).should be_true
      end
    end

    it "#{name} on a phone that was given no digits spends none" do
      with_pair_rig do |rig|
        phone_code_pair!(rig, "a")
        digits = rig.code("a")
        ending.call(rig, rig.phone.fingerprint).should eq(0)
        phone_code_typed(rig, "a", digits).should eq(200)
      end
    end

    it "#{name} on one phone does not end a code the other phone started" do
      with_pair_rig(movable: true) do |rig|
        tablet = phone_code_tablet(rig)
        phone_code_pair!(rig, "a")
        phone_code_pair_next!(rig, "a", tablet)
        phone_code_digits(phone_code_at(rig, "a", tablet))
        ending.call(rig, rig.phone.fingerprint).should eq(0)
        phone_code_showing?(rig, "a").should be_true
        phone_code_digits(phone_code_at(rig, "a", tablet))
      end
    end
  end

  # ENDEDKEYPAIRS. Accepting it would write a pairing that never works.
  it "does not accept a phone whose key was ended here, and says why" do
    with_pair_rig(movable: true) do |rig|
      phone_code_pair!(rig, "a")
      rig.cli("revoke-key", "a", rig.phone.fingerprint)[0].should eq(0)
      again = rig.ask("a")
      code, _, err = rig.cli("accept", again.id)
      code.should_not eq(0)
      err.should contain("key was ended")
      # Another phone still pairs.
      phone_code_pair_next!(rig, "a", phone_code_tablet(rig))
    end
  end
end

describe "a router's count of the showings phones started (PHONECODE)" do
  it "keeps the count when a notebook is paused and resumed" do
    with_pair_rig do |rig|
      phone_code_pair!(rig, "a")
      10.times do
        phone_code_digits(phone_code_at(rig, "a"))
        rig.hosts.hide_code("a")
      end
      rig.cli("pause", "a")[0].should eq(0)
      # A paused notebook gives no number to sign over.
      OnChannel.get("#{rig.url("a")}/nonce").status_code.should_not eq(200)
      rig.cli("resume", "a")[0].should eq(0)
      JSON.parse(phone_code_at(rig, "a").body)["ended"].as_s.should eq("limit")
      phone_code_showing?(rig, "a").should be_false
      # Home shows one, and phones have their ten again.
      rig.hosts.show_code("a")
      rig.hosts.hide_code("a")
      phone_code_digits(phone_code_at(rig, "a"))
    end
  end
end

# The rig's movable clock reaches the digits only if the gate reads it.
describe "a code gate given a clock" do
  it "shows and admits the code of that clock's time" do
    at = Time.utc(2030, 1, 1, 12, 0, 5)
    gate = Burl::Serve::Gate.new(clock: -> { at })
    gate.code.should eq(Burl::Totp.now(gate.secret, at: at))
    gate.seconds_remaining.should eq(25)
    gate.admit(Burl::Totp.now(gate.secret, at: at)).admitted?.should be_true
    gate.admit(Burl::Totp.now(gate.secret, at: at + 1.hour)).admitted?.should be_false
  end
end
