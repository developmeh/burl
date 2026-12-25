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

# Home's root as the service reads it for the file; its five words are known (serve_code_spec).
private HOME_ROOT = "SHA256:wYod2nshfFPrQm1RfatsNJz4Yh03zk81lmPCFT1y69w"

# What `code-state`, `show-code` and `hide-code` answer (Burl::Router::CodeState).
private def code_state(showing : Bool, showing_left : Int32 = 278, home : String? = HOME_ROOT) : JSON::Any
  if showing
    JSON.parse({showing: true, code: "482913", seconds_left: 21, showing_left: showing_left, home: home}.to_json)
  else
    JSON.parse({showing: false, code: nil, seconds_left: nil, showing_left: nil, home: home}.to_json)
  end
end

private def served_client : PairsFakeClient
  client = PairsFakeClient.new
  client.answers["pairs"] = JSON.parse("[#{pending("r1", "recipes", PHONE, "pauls-pixel")}, #{pending("r2", "work", OTHER, "tablet")}]")
  client.answers["links"] = JSON.parse(%([{"fingerprint":"SHA256:mbp","name":"pauls-mbp","stopped":false,"last_synced":1795000000},) +
                                       %({"fingerprint":"SHA256:tab","name":"kitchen-tablet","stopped":true,"last_synced":null}]))
  client.answers["code-state"] = code_state(showing: true)
  client.answers["receiving"] = JSON.parse(%({"receive":false,"waiting":0,"forks":0}))
  client.answers["sign-in-requests"] = JSON.parse("[]")
  client.answers["sign-ins"] = JSON.parse("[]")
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
    client.asked.map(&.first).sort.should eq(["code-state", "code-uses", "links", "pairs", "receiving", "sign-in-requests", "sign-ins"])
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

  it "rejects a request: sends its id, drops it, and keeps the service's sentence on a failure" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.reject!("r1", client).should be_true
    client.asked.last.should eq({"refuse", {"id" => "r1"}})
    page.requests.should be_empty

    again = Burl::UI::RouterWindow::PairsPage.read(recipes, served_client)
    failing = PairsFakeClient.new
    failing.failure = Burl::Router::Refused.new("no pair request r1 is waiting: it expired, or was answered")
    again.reject!("r1", failing).should be_false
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
      page.allow!("r1", nothing, client).should be_false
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
    page.reject!("r1", client).should be_false
    page.error.should eq("too slow")
    client.failure = nil
    page.reject!("r1", client).should be_true
    page.error.should be_nil
  end
end

describe Burl::UI::RouterWindow::RevokeKeyDialog do
  it "is about one key of one notebook, and names the machine whose key signs the revocation" do
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, served_client)
    page.removing.should be_nil

    page.ask_remove("SHA256:mbp", "nixos")
    dialog = page.removing.not_nil!
    {dialog.notebook, dialog.key_name, dialog.fingerprint, dialog.signer}.should eq({"recipes", "pauls-mbp", "SHA256:mbp", "nixos"})
  end

  # The press signs with the caller's own agent (`Router::Revoke`), so it is the backend spec's to prove a
  # revocation lands; here, that a refusal leaves the confirmation open with the sentence, the key still listed,
  # and Cancel leaves it alone.
  it "stays open with the sentence when it is not allowed, and Cancel leaves the key alone" do
    dir = File.tempname("burl-router-pairs-spec")
    Dir.mkdir_p(dir)
    saved = ENV["XDG_CONFIG_HOME"]?
    ENV["XDG_CONFIG_HOME"] = dir
    begin
      client = served_client
      page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
      page.ask_remove("SHA256:mbp", "nixos")
      # No notebook is attached under this name in this config, so the revocation cannot be made.
      page.remove!(Burl::Identity::Store.new(File.join(dir, "burl"), nil), client).should be_false
      page.removing.not_nil!.error.not_nil!.should contain("no notebook is attached as")
      page.keys.size.should eq(2)

      page.cancel_remove
      page.removing.should be_nil
      page.keys.size.should eq(2)
    ensure
      saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
      FileUtils.rm_rf(dir)
    end
  end

  it "asks about a key the page does not list as nothing at all" do
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, served_client)
    page.ask_remove("SHA256:nobody")
    page.removing.should be_nil
  end
end

describe "the page's sentence" do
  it "keeps the sentence about a press that was not allowed through the next reading, and drops it on the next press" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    client.failure = Burl::Router::Refused.new("no pair request r1 is waiting: it expired, or was answered")
    page.reject!("r1", client).should be_false
    client.failure = nil

    # The window reads the page again every couple of seconds; that must not wipe what the last press said.
    page.reload!(client)
    page.error.should eq("no pair request r1 is waiting: it expired, or was answered")

    # The next press that goes clears it.
    page.stop!(PHONE, client).should be_true
    page.error.should be_nil
  end

  it "drops a sentence about reading the service once the service answers again" do
    client = PairsFakeClient.new
    client.failure = Burl::Router::Control::Down.new("no router service is answering at /x")
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.error.should eq("no router service is answering at /x")

    served = served_client
    page.reload!(served)
    page.error.should be_nil
    page.code.should eq("482913")
  end
end

describe Burl::UI::RouterWindow::Summary do
  it "counts, per notebook, the keys linked in it, the requests waiting on it and when it last saw a key sign in" do
    client = served_client
    client.answers["links"] = JSON.parse(%([{"fingerprint":"SHA256:mbp","name":"pauls-mbp","stopped":false,"last_synced":1795000000},) +
                                         %({"fingerprint":"SHA256:tab","name":"tab","stopped":true,"last_synced":1795000500}]))
    entries = [recipes, Burl::UI::RouterWindow::Entry.new("work", "/home/p/work.burl", "/n/work/", "serving"),
               Burl::UI::RouterWindow::Entry.new("old", "/home/p/old.burl", "/n/old/", "paused")]

    summaries = Burl::UI::RouterWindow::Summary.read(entries, client)
    summaries["recipes"].should eq(Burl::UI::RouterWindow::Summary.new(2, 1, 1795000500_i64))
    summaries["work"].waiting.should eq(1)
    # A notebook that is not being served is not asked about.
    summaries.has_key?("old").should be_false
    client.asked.select { |(cmd, args)| cmd == "links" && args["name"] == "old" }.should be_empty
  end

  it "says nothing when the service does not answer" do
    client = PairsFakeClient.new
    client.failure = Burl::Router::Control::Down.new("no router service is answering at /x")
    Burl::UI::RouterWindow::Summary.read([recipes], client).should be_empty
  end
end

describe Burl::UI::RouterWindow::Panels do
  it "does not quit on Escape while only the page is open" do
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, served_client)
    panels = Burl::UI::RouterWindow::Panels.new
    panels.escape_quits?.should be_true
    panels.pairs = page
    panels.escape_quits?.should be_false
    panels.escape!
    panels.escape_quits?.should be_true
  end

  it "closes one thing per Escape: the remove dialog, then the detach dialog, then the page, then the selection" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    panels = Burl::UI::RouterWindow::Panels.new(selected: "recipes")
    panels.pairs = page
    page.ask_remove("SHA256:mbp")
    panels.dialog = Burl::UI::RouterWindow::DetachDialog.for(recipes)

    panels.escape_quits?.should be_false
    panels.escape!
    panels.dialog.should be_nil
    page.removing.should_not be_nil
    panels.escape!
    page.removing.should be_nil
    panels.pairs.should_not be_nil
    panels.escape!
    panels.pairs.should be_nil
    panels.selected.should eq("recipes")
    panels.escape!
    panels.selected.should be_nil
    panels.escape_quits?.should be_true
  end
end

describe Burl::UI::RouterWindow::PairedKey do
  zone = Time::Location.fixed("test", 0)
  at = Time.utc(2026, 11, 23, 14, 30, 0)

  it "says when a key was last seen signing in, today by the hour and another day by the date" do
    same_day = Time.utc(2026, 11, 23, 14, 22, 0).to_unix
    earlier = Time.utc(2026, 11, 20, 9, 5, 0).to_unix
    Burl::UI::RouterWindow::PairedKey.new("SHA256:a", "pauls-mbp", false, same_day).detail(at, zone).should eq("linked . last synced 14:22 today")
    Burl::UI::RouterWindow::PairedKey.new("SHA256:a", "pauls-mbp", false, earlier).detail(at, zone).should eq("linked . last synced Nov 20 09:05")
  end

  it "says only that it is linked when this service has not seen it sign in, and says stopped first when it is stopped" do
    Burl::UI::RouterWindow::PairedKey.new("SHA256:a", "pauls-mbp", false).detail(at, zone).should eq("linked")
    Burl::UI::RouterWindow::PairedKey.new("SHA256:a", "kitchen-tablet", true).detail(at, zone).should eq("stopped . linked")
    Burl::UI::RouterWindow::PairedKey.new("SHA256:a", "kitchen-tablet", true, Time.utc(2026, 11, 23, 14, 22, 0).to_unix).detail(at, zone)
      .should eq("stopped . linked . last synced 14:22 today")
  end
end

describe Burl::UI::RouterWindow::PairsPage do
  it "is built from a scenario's fixture, with the requests, keys and the remove confirmation it states" do
    json = JSON.parse(%({"notebook":"recipes","code":"482913","code_left":21,"showing_left":278,"error":"too slow",) +
                      %("requests":[{"id":"r1","fingerprint":"#{PHONE}","name":"pauls-pixel","address":"192.168.1.61","seconds_left":90}],) +
                      %("keys":[{"fingerprint":"SHA256:mbp","name":"pauls-mbp","stopped":false},{"fingerprint":"SHA256:tab","name":"tab","stopped":true}],) +
                      %("remove":"SHA256:mbp","remove_error":"SHA256:mbp is not linked with recipes"}))
    page = Burl::UI::RouterWindow::PairsPage.from_fixture(json, recipes)
    page.name.should eq("recipes")
    page.code.should eq("482913")
    page.requests.map(&.name).should eq(["pauls-pixel"])
    page.requests[0].words.should eq(Burl::Identity::Words.for(PHONE).not_nil!)
    page.keys.map(&.stopped).should eq([false, true])
    page.error.should eq("too slow")
    page.removing.not_nil!.fingerprint.should eq("SHA256:mbp")
    page.removing.not_nil!.error.should eq("SHA256:mbp is not linked with recipes")
  end
end

# The code box (plan 2583, PF3; frames f1-router-no-code-showing, f1-router-code-showing,
# f1-router-code-ended-request-still-waits and f3-router-code-with-words): a notebook's code shows only after Show a
# code, for 5 minutes. The window reads the page every 2 seconds, and reading must never start a code.
describe "the pairings page's code box" do
  it "reads whether a code shows, and no reading ever asks the service to show one" do
    client = served_client
    client.answers["code-state"] = code_state(showing: false)
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    3.times { page.reload!(client) }

    page.showing?.should be_false
    page.code.should eq("")
    page.words.should be_nil
    page.no_code_line.should eq("Devices pair only while one shows.")
    client.asked.count { |(cmd, _)| cmd == "code-state" }.should eq(4)
    client.asked.find! { |(cmd, _)| cmd == "code-state" }[1].should eq({"name" => "recipes"})
    # The absence the page is built on: not one reading said show-code, or the old code that a window read.
    client.asked.map(&.first).should_not contain("show-code")
    client.asked.map(&.first).should_not contain("code")
  end

  it "shows a code on Show a code, with its step, the time it keeps showing and this router's words" do
    client = served_client
    client.answers["code-state"] = code_state(showing: false)
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    client.answers["show-code"] = code_state(showing: true)

    page.show_code!(client).should be_true
    client.asked.last.should eq({"show-code", {"name" => "recipes"}})
    page.showing?.should be_true
    page.code.should eq("482913")
    page.code_left.should eq(21)
    page.showing_line.should eq("shows 4 min 38 s more")
    page.words.should eq("screen . extend . isolate . wagon . blind")

    # The next readings keep it, and still only read.
    client.answers["code-state"] = code_state(showing: true, showing_left: 276)
    page.reload!(client)
    page.showing_line.should eq("shows 4 min 36 s more")
    client.asked.count { |(cmd, _)| cmd == "show-code" }.should eq(1)
  end

  it "says the time left in minutes and seconds, in whole minutes, and in seconds alone under a minute" do
    Burl::UI::RouterWindow::PairsPage.showing_text(278).should eq("shows 4 min 38 s more")
    Burl::UI::RouterWindow::PairsPage.showing_text(300).should eq("shows 5 min more")
    Burl::UI::RouterWindow::PairsPage.showing_text(38).should eq("shows 38 s more")
  end

  it "ends the code on Hide, and the box says how devices pair, not that it ran out" do
    client = served_client
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.showing?.should be_true
    client.answers["hide-code"] = code_state(showing: false)

    page.hide_code!(client).should be_true
    client.asked.last.should eq({"hide-code", {"name" => "recipes"}})
    page.showing?.should be_false
    page.code.should eq("")
    page.words.should be_nil
    page.no_code_line.should eq("Devices pair only while one shows.")
  end

  it "says Stopped after 5 minutes when a code ran out between two readings, and not when it was hidden early" do
    client = served_client
    client.answers["code-state"] = code_state(showing: true, showing_left: 1)
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    client.answers["code-state"] = code_state(showing: false)
    page.reload!(client)
    page.showing?.should be_false
    page.no_code_line.should eq("Stopped after 5 minutes.")

    # Showing it again clears that.
    client.answers["show-code"] = code_state(showing: true)
    page.show_code!(client)
    client.answers["hide-code"] = code_state(showing: false)
    page.hide_code!(client)
    page.no_code_line.should eq("Devices pair only while one shows.")

    # The control: hidden from a terminal with minutes left is not running out.
    early = served_client
    early.answers["code-state"] = code_state(showing: true, showing_left: 200)
    other = Burl::UI::RouterWindow::PairsPage.read(recipes, early)
    early.answers["code-state"] = code_state(showing: false)
    other.reload!(early)
    other.no_code_line.should eq("Devices pair only while one shows.")
  end

  it "draws no words when the service reads no root for the file" do
    client = served_client
    client.answers["code-state"] = code_state(showing: true, home: nil)
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    page.showing?.should be_true
    page.words.should be_nil
  end

  it "keeps the service's sentence when Show a code or Hide is not allowed, and changes nothing else" do
    client = served_client
    client.answers["code-state"] = code_state(showing: false)
    page = Burl::UI::RouterWindow::PairsPage.read(recipes, client)
    client.failure = Burl::Router::Refused.new("recipes is not being served, so it has no code")
    page.show_code!(client).should be_false
    page.error.should eq("recipes is not being served, so it has no code")
    page.showing?.should be_false
  end

  it "is built from a scenario's fixture: no code, a code showing with home's words, and a code that ran out" do
    none = Burl::UI::RouterWindow::PairsPage.from_fixture(JSON.parse(%({"notebook":"recipes"})), recipes)
    none.showing?.should be_false
    none.no_code_line.should eq("Devices pair only while one shows.")

    showing = Burl::UI::RouterWindow::PairsPage.from_fixture(
      JSON.parse(%({"notebook":"recipes","code":"482913","code_left":21,"showing_left":278,"home":"#{HOME_ROOT}"})), recipes)
    showing.showing?.should be_true
    showing.showing_line.should eq("shows 4 min 38 s more")
    showing.words.should eq("screen . extend . isolate . wagon . blind")

    ended = Burl::UI::RouterWindow::PairsPage.from_fixture(JSON.parse(%({"notebook":"recipes","code_ended":true})), recipes)
    ended.showing?.should be_false
    ended.no_code_line.should eq("Stopped after 5 minutes.")
  end
end
