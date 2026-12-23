require "./spec_helper"
require "../src/burl/serve"

# Plan 2542, WORDS: a refusal says whether its host gave a sentence at all,
# and whether it is a router notebook's "not showing a code", so the Serve
# panel can show the host's own sentence alone. `message` and `detail` stay
# as they were, so the CLI and the phone read them unchanged.

# A server at 127.0.0.1 that answers every request with `status` and `body`,
# empty as a proxy or something that is not burl might send it.
private def with_crw_bare_server(status : Int32, body : String = "", &)
  server = StandIn.on_channel do |context|
    context.response.status_code = status
    context.response.print(body)
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

private def with_crw_host(gate : Burl::Serve::Gate, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Start", body: "Start")
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host
    ensure
      host.close
    end
  end
end

private def crw_refusal(& : -> _) : Burl::Serve::Client::Refused
  yield
  raise "the host did not answer no"
rescue ex : Burl::Serve::Client::Refused
  ex
end

describe "Serve::Client::Refused (plan 2542, WORDS)" do
  it "says the host gave no sentence when its answer has no body, and keeps message and detail" do
    with_crw_bare_server(502) do |url|
      refused = crw_refusal { Burl::Serve::Client.identify(url, "123456") }
      refused.said_nothing?.should be_true
      refused.not_showing?.should be_false
      refused.status.should eq(502)
      refused.message.should eq("the host answered 502: Bad Gateway")
      refused.detail.should eq("Bad Gateway")
    end
  end

  it "keeps a sentence as one line, each run of control characters a space, and other text as it is" do
    with_crw_bare_server(409, "Café \"50%\"\e[2J\r\nis busy\u009B.\n") do |url|
      refused = crw_refusal { Burl::Serve::Client.identify(url, "123456") }
      refused.detail.should eq("Café \"50%\" [2J is busy .")
      refused.message.should eq("the host answered 409: Café \"50%\" [2J is busy .")
      refused.said_nothing?.should be_false
    end
  end

  it "keeps the start of a long sentence" do
    with_crw_bare_server(409, "a" * 5000) do |url|
      refused = crw_refusal { Burl::Serve::Client.identify(url, "123456") }
      refused.detail.should eq("a" * 1000 + "...")
    end
  end

  it "says the host gave no sentence when its body is control characters alone" do
    with_crw_bare_server(502, "\e\u0000") do |url|
      refused = crw_refusal { Burl::Serve::Client.identify(url, "123456") }
      refused.said_nothing?.should be_true
      refused.detail.should eq("Bad Gateway")
    end
  end

  it "says a router notebook is not showing a code, with its sentence" do
    with_crw_host(Burl::Serve::Gate.new(on_demand: true)) do |host|
      refused = crw_refusal { Burl::Serve::Client.identify(host.base_url, "123456") }
      refused.not_showing?.should be_true
      refused.said_nothing?.should be_false
      refused.message.should eq("the host answered 401: #{host.not_showing_sentence}")
      refused.detail.should eq(host.not_showing_sentence)
    end
  end

  it "says neither for a host's other sentences" do
    gate = Burl::Serve::Gate.new
    with_crw_host(gate) do |host|
      refused = crw_refusal { Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url)) }
      refused.said_nothing?.should be_false
      refused.not_showing?.should be_false
      refused.message.should eq("the host answered 409: #{Burl::Serve::Host::PAIR_IDENTITY_OFF}")
    end
  end
end
