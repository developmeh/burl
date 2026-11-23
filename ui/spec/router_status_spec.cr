require "./spec_helper"
require "../src/burl_ui/router_state"

# What the router window says about the service it is talking to (plan 1629, ROUTER-4b-4a; frames router-2,
# router-5 and router-8 on REVIEW 1633): the address it listens on, who can reach it, how long it has run,
# and the address "Copy address" copies. The drawing is the router-4 scenarios.
describe Burl::UI::RouterWindow::ServiceStatus do
  json = ->(bind : String, all : Bool, up : Int32) do
    Burl::UI::RouterWindow::ServiceStatus.from_json(%({"host":"nixos","bind":"#{bind}","port":7374,"all_interfaces":#{all},"up_seconds":#{up},"notebooks":2,"serving":2,"lan_saved":#{all}}))
  end

  it "names a loopback service by its address and says only this machine reaches it" do
    status = json.call("127.0.0.1", false, 60)
    status.address_text.should eq("127.0.0.1:7374")
    status.scope_text.should eq("this machine only")
  end

  it "names a service on every interface by the machine's name" do
    status = json.call("0.0.0.0", true, 60)
    status.address_text.should eq("nixos:7374")
    status.scope_text.should eq("all interfaces")
  end

  it "says how long it has run, in the largest units that read well" do
    json.call("127.0.0.1", false, 5).uptime_text.should eq("up 5 s")
    json.call("127.0.0.1", false, 59).uptime_text.should eq("up 59 s")
    json.call("127.0.0.1", false, 60).uptime_text.should eq("up 1 min")
    json.call("127.0.0.1", false, 59 * 60 + 59).uptime_text.should eq("up 59 min")
    json.call("127.0.0.1", false, 3 * 3600 + 12 * 60).uptime_text.should eq("up 3 h 12 min")
    json.call("127.0.0.1", false, 3 * 86400 + 4 * 3600 + 1800).uptime_text.should eq("up 3 d 4 h")
  end

  it "builds the address a phone or another machine types, from where it listens" do
    json.call("127.0.0.1", false, 1).url_for("/n/recipes/").should eq("http://127.0.0.1:7374/n/recipes/")
    json.call("0.0.0.0", true, 1).url_for("/n/recipes/").should eq("http://nixos:7374/n/recipes/")
  end

  it "says in the status bar where it listens and who can reach it" do
    json.call("127.0.0.1", false, 1).bar_text(2).should eq("service running on 127.0.0.1:7374 (this machine only) - 2 notebooks")
    json.call("0.0.0.0", true, 1).bar_text(1).should eq("service running on 0.0.0.0:7374 - 1 notebook")
  end

  it "reads a state with no status, as a service older than the command answers" do
    state = Burl::UI::RouterWindow::State.from_json(%({"running":true,"entries":[]}))
    state.status.should be_nil
  end
end
