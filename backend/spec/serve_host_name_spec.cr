require "./spec_helper"
require "../src/burl/serve"

# Home sends its name (Paul, 2026-11-19, on note 1564), so the phone's
# chip can read "nixos · 14:22". The name rides in the gated `/host` body
# only: a client holding the code learns it, and a stranger learns
# nothing. That is J2 of NOTE 594, narrowed to code-holders.

HOST_NAME_SPEC_NAME = "nixos-spec-name"

private def with_named_host(&)
  saved = ENV[Burl::Attribution::HOST_ENV_VAR]?
  ENV[Burl::Attribution::HOST_ENV_VAR] = HOST_NAME_SPEC_NAME
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil, receive_enabled: true, forks_enabled: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate
    ensure
      host.close
    end
  end
ensure
  saved ? (ENV[Burl::Attribution::HOST_ENV_VAR] = saved) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
end

describe "Serve's /host names the machine, for code-holders only (plan 1507, DROID-SCREENS)" do
  it "puts the machine's name in /host's body, and the client reads it" do
    with_named_host do |host, gate|
      raw = HTTP::Client.get("#{host.base_url}/host",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      raw.status_code.should eq(200)
      JSON.parse(raw.body)["name"].as_s.should eq(HOST_NAME_SPEC_NAME)
      Burl::Serve::Client.identify(host.base_url, gate.code).name.should eq(HOST_NAME_SPEC_NAME)
    end
  end

  it "says the name on no route a client without the code can reach" do
    with_named_host do |host, _gate|
      # Every route the host dispatches, by the registry and not a copy of
      # it, asked without a code. A route with a path parameter is asked
      # for a made-up value.
      Burl::Serve::Host::ROUTES.each do |route|
        path = route.gsub(/:\w+/, "0" * 64)
        method = Burl::Serve::Host::NON_GET_ROUTES.includes?(route) ? "POST" : "GET"
        answer = HTTP::Client.exec(method, "#{host.base_url}#{path}")
        answer.body.includes?(HOST_NAME_SPEC_NAME).should be_false, "#{method} #{route} said the name without a code"
        answer.headers.each do |key, values|
          values.join.includes?(HOST_NAME_SPEC_NAME).should be_false, "#{method} #{route}'s #{key} header said the name"
        end
      end
    end
  end

  # The absence control for the example above: the same probe with the
  # code finds the name, so a probe that could not see it would fail here.
  it "finds the name by that same probe once the code is sent" do
    with_named_host do |host, gate|
      answer = HTTP::Client.exec("GET", "#{host.base_url}/host",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      answer.body.includes?(HOST_NAME_SPEC_NAME).should be_true
    end
  end
end
