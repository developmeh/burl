require "./spec_helper"
require "../src/burl_ui/router_pairs"

# One notebook's pairings page of the router window (plan 1629, ROUTER-5; frame router-4s on REVIEW 1696):
# what it reads from the service, and what each button does with the service's answer. The drawing and the
# mouse are the router-4 scenarios.

# A control socket that answers from a table and remembers what it was asked.
class PairsFakeClient < Burl::Router::Control::Client
  getter asked = [] of {String, Hash(String, String)}
  property answers = {} of String => JSON::Any
  property failure : Exception? = nil

  def initialize
    super("/nonexistent.sock")
  end

  def call(cmd : String, args : Hash(String, String) = {} of String => String) : JSON::Any
    @asked << {cmd, args}
    @failure.try { |ex| raise ex }
    @answers[cmd]? || JSON::Any.new(nil)
  end
end

private PHONE = "SHA256:" + "p" * 43
private OTHER = "SHA256:" + "o" * 43

private def pending(id : String, notebook : String, asker : String, name : String, left : Int32 = 100) : String
  {notebook: notebook, path: "/home/p/#{notebook}.burl", notebook_id: "nb-#{notebook}", id: id, asker: asker, asker_name: name,
   address: "192.168.1.61:51234", home: "SHA256:home", seconds_left: left}.to_json
end

private def served_client : PairsFakeClient
  client = PairsFakeClient.new
  client.answers["pairs"] = JSON.parse("[#{pending("r1", "recipes", PHONE, "pauls-pixel")}, #{pending("r2", "work", OTHER, "tablet")}]")
  client.answers["links"] = JSON.parse(%([{"fingerprint":"SHA256:mbp","name":"pauls-mbp","stopped":false,"last_synced":1795000000},) +
                                       %({"fingerprint":"SHA256:tab","name":"kitchen-tablet","stopped":true,"last_synced":null}]))
  client.answers["code"] = JSON.parse(%({"code":"482913","seconds_left":21}))
  client
end

private def recipes : Burl::UI::RouterWindow::Entry
  Burl::UI::RouterWindow::Entry.new("recipes", "/home/p/recipes.burl", "/n/recipes/", "serving")
end

describe Burl::UI::RouterWindow::PairsPage do
  it "reads this notebook's code, its waiting requests with their five words, and its linked keys" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)

    page.name.should eq("recipes")
    page.code.should eq("482913")
    page.code_left.should eq(21)
    # Only this notebook's request: the service lists every notebook's, and the other one is not drawn here.
    page.requests.map(&.id).should eq(["r1"])
    page.requests[0].name.should eq("pauls-pixel")
    page.requests[0].words.should eq(Burl::Identity::Words.for(PHONE).not_nil!)
    page.requests[0].words.split(" . ").size.should eq(5)
    page.keys.map(&.name).should eq(["pauls-mbp", "kitchen-tablet"])
    page.keys.map(&.stopped).should eq([false, true])
    page.keys[0].last_synced.should eq(1795000000_i64)
    page.keys[1].last_synced.should be_nil
    page.error.should be_nil

    # It asked each question of this notebook.
    client.asked.map(&.first).sort.should eq(["code", "links", "pairs"])
    client.asked.find! { |(cmd, _)| cmd == "links" }[1].should eq({"name" => "recipes"})
  end

  it "says so, on the page, when no service answers" do
    client = PairsFakeClient.new
    client.failure = Burl::Router::Control::Down.new("no router service is answering at /x")
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.error.should eq("no router service is answering at /x")
    page.requests.should be_empty
    page.keys.should be_empty
  end

  it "does not allow a request: sends its id, drops it, and keeps the service's sentence on a failure" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.refuse!("r1", client).should be_true
    client.asked.last.should eq({"refuse", {"id" => "r1"}})
    page.requests.should be_empty

    again = Burl::UI::RouterWindow::PairsPage.read(recipes, served_client)
    failing = PairsFakeClient.new
    failing.failure = Burl::Router::Refused.new("no pair request r1 is waiting: it expired, or was answered")
    again.refuse!("r1", failing).should be_false
    again.error.should eq("no pair request r1 is waiting: it expired, or was answered")
    again.requests.map(&.id).should eq(["r1"])
  end

  it "stops and starts a key in this notebook" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.stop!(PHONE, client).should be_true
    client.asked.last.should eq({"stop-key", {"name" => "recipes", "key" => PHONE}})
    page.start!(PHONE, client).should be_true
    client.asked.last.should eq({"start-key", {"name" => "recipes", "key" => PHONE}})

    client.failure = Burl::Router::Refused.new("recipes is not being served, so its Stop list cannot be changed")
    page.stop!(PHONE, client).should be_false
    page.error.should eq("recipes is not being served, so its Stop list cannot be changed")
  end

  it "keeps a request waiting and says why when the caller cannot sign for it" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    dir = File.join(Dir.tempdir, "burl-pairs-spec-#{Random::Secure.hex(5)}")
    begin
      nothing = Burl::Identity::Store.new(dir, nil)
      page.accept!("r1", nothing, client).should be_false
      page.error.to_s.should contain("you have no identity for /home/p/recipes.burl")
      page.requests.map(&.id).should eq(["r1"])
      # Nothing was sent to the service.
      client.asked.map(&.first).should_not contain("accept")
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "clears the error when something else is tried, so a sentence about an old press does not stay" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    client.failure = Burl::Router::Refused.new("too slow")
    page.refuse!("r1", client).should be_false
    page.error.should eq("too slow")
    client.failure = nil
    page.refuse!("r1", client).should be_true
    page.error.should be_nil
  end
end

describe Burl::UI::RouterWindow::RemoveLinkDialog do
  it "is about one key of one notebook, and sends them when it is pressed" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.removing.should be_nil

    page.ask_remove("SHA256:mbp")
    dialog = page.removing.not_nil!
    {dialog.notebook, dialog.key_name, dialog.fingerprint}.should eq({"recipes", "pauls-mbp", "SHA256:mbp"})

    client.answers["remove-link"] = JSON.parse(%({"notebook":"recipes","key":"SHA256:mbp","removed":2}))
    page.remove!(client).should be_true
    client.asked.last.should eq({"remove-link", {"name" => "recipes", "key" => "SHA256:mbp"}})
    page.removing.should be_nil
    page.keys.map(&.fingerprint).should eq(["SHA256:tab"])
  end

  it "stays open with the service's sentence when it is not allowed, and Cancel leaves the link alone" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.ask_remove("SHA256:mbp")
    client.failure = Burl::Router::Refused.new("SHA256:mbp is not linked with recipes")
    page.remove!(client).should be_false
    page.removing.not_nil!.error.should eq("SHA256:mbp is not linked with recipes")
    page.keys.size.should eq(2)

    page.cancel_remove
    page.removing.should be_nil
    page.keys.size.should eq(2)
  end

  it "asks about a key the page does not list as nothing at all" do
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, served_client)
    page.ask_remove("SHA256:nobody")
    page.removing.should be_nil
  end
end
