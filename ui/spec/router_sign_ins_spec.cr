require "./spec_helper"
require "../src/burl_ui/router_pairs"

# A browser's sign-ins on a router notebook's page (plan 2583, PF5; Paul, REVIEW 2558 item 3, "as drawn"; frames
# f2-router-sign-in-request and f2-router-signed-in-list): a browser that typed the code waits for Allow on a card
# beside the devices' requests, and once allowed it is listed under "Browsers signed in" with Sign out. What each
# button sends and what the page then says; the drawing is the router-render scenarios, the presses router-presses.

# A control socket that answers from a table and remembers what it was asked.
class SignInsFakeClient < Burl::Router::Control::Client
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

private SIGN_IN_PHONE = "SHA256:" + "p" * 43

private def sign_in_pending(id : String, notebook : String, left : Int32) : String
  {notebook: notebook, path: "/home/p/#{notebook}.burl", notebook_id: "nb-#{notebook}", id: id, asker: SIGN_IN_PHONE,
   asker_name: "pauls-pixel", address: "192.168.1.70:40000", home: "SHA256:home", seconds_left: left}.to_json
end

private def sign_in_request(id : String, notebook : String, left : Int32) : String
  {notebook: notebook, id: id, address: "192.168.1.61:51234", words: "amber . falcon", seconds_left: left}.to_json
end

# The service of frame f2-router-sign-in-request: a device's request on recipes, two browsers waiting (one on recipes,
# one on work), and one browser signed in to recipes.
private def sign_ins_client(now : Time = Time.utc) : SignInsFakeClient
  client = SignInsFakeClient.new
  client.answers["code-state"] = JSON.parse(%({"showing":false,"code":null,"seconds_left":null,"showing_left":null,"home":null}))
  client.answers["pairs"] = JSON.parse("[#{sign_in_pending("r1", "recipes", 96)}]")
  client.answers["links"] = JSON.parse("[]")
  client.answers["receiving"] = JSON.parse(%({"receive":false,"waiting":0,"forks":0}))
  client.answers["sign-in-requests"] = JSON.parse("[#{sign_in_request("4f2a7d11", "recipes", 110)}, #{sign_in_request("9c9c0000", "work", 50)}]")
  row = {id: "7b7b7b7b", address: "192.168.1.61:51234", allowed_at: (now - 12.minutes).to_unix, seen_at: (now - 1.minute).to_unix}
  client.answers["sign-ins"] = JSON.parse("[#{row.to_json}]")
  client
end

private def sign_ins_recipes : Burl::UI::RouterWindow::Entry
  Burl::UI::RouterWindow::Entry.new("recipes", "/home/p/recipes.burl", "/n/recipes/", "serving")
end

private def sign_ins_page(client : SignInsFakeClient) : Burl::UI::RouterWindow::PairsPage
  Burl::UI::RouterWindow::PairsPage.read(sign_ins_recipes, client)
end

describe "a router notebook's page: browsers" do
  it "reads this notebook's waiting sign-ins and the browsers signed in to it, and none of another notebook's" do
    client = sign_ins_client
    page = sign_ins_page(client)

    page.browser_requests.map(&.id).should eq(["4f2a7d11"])
    request = page.browser_requests[0]
    request.address.should eq("192.168.1.61")
    request.words.should eq("amber . falcon")
    request.seconds_left.should eq(110)
    page.browsers.map(&.id).should eq(["7b7b7b7b"])
    page.browsers[0].address.should eq("192.168.1.61")
    client.asked.find! { |(cmd, _)| cmd == "sign-ins" }[1].should eq({"name" => "recipes"})
  end

  it "puts a device's request and a browser's on one list of cards, the one dropped soonest first" do
    page = sign_ins_page(sign_ins_client)
    page.cards.map { |card| card.is_a?(Burl::UI::RouterWindow::BrowserRequest) ? "browser #{card.id}" : "device #{card.id}" }
      .should eq(["device r1", "browser 4f2a7d11"])
  end

  it "says when a browser was allowed and last read" do
    now = Time.utc(2026, 12, 13, 14, 30, 0)
    at = ->(span : Time::Span) { (now - span).to_unix }
    browser = ->(allowed : Int64, seen : Int64?) { Burl::UI::RouterWindow::SignedInBrowser.new("b", "192.168.1.61:1", allowed, seen) }
    browser.call(at.call(12.minutes), at.call(1.minute)).detail(now).should eq("allowed 12 min ago . seen 1 min ago")
    browser.call(at.call(20.seconds), nil).detail(now).should eq("allowed just now")
    browser.call(at.call(3.hours), at.call(2.hours)).detail(now).should eq("allowed 3 h ago . seen 2 h ago")
    browser.call(at.call(50.hours), nil).detail(now).should eq("allowed 2 d ago")
  end

  it "names a browser by its address, without the port" do
    Burl::UI::RouterWindow::BrowserRequest.new("a", "192.168.1.61:51234", "amber . falcon", 9).address.should eq("192.168.1.61")
    Burl::UI::RouterWindow::BrowserRequest.new("a", "[fe80::1]:51234", "amber . falcon", 9).address.should eq("fe80::1")
    Burl::UI::RouterWindow::BrowserRequest.new("a", "", "amber . falcon", 9).address.should eq("")
  end

  it "allows a browser: sends its id, and the card goes" do
    client = sign_ins_client
    page = sign_ins_page(client)
    client.answers["allow-sign-in"] = JSON.parse(%({"notebook":"recipes"}))
    page.allow_browser!("4f2a7d11", client).should be_true
    client.asked.last.should eq({"allow-sign-in", {"id" => "4f2a7d11"}})
    page.browser_requests.should be_empty
    page.error.should be_nil
  end

  it "rejects a browser: sends its id, and the card goes" do
    client = sign_ins_client
    page = sign_ins_page(client)
    client.answers["reject-sign-in"] = JSON.parse(%({"notebook":"recipes"}))
    page.reject_browser!("4f2a7d11", client).should be_true
    client.asked.last.should eq({"reject-sign-in", {"id" => "4f2a7d11"}})
    page.browser_requests.should be_empty
  end

  it "signs a browser out of this notebook, and it leaves the list" do
    client = sign_ins_client
    page = sign_ins_page(client)
    client.answers["sign-out"] = JSON.parse(%({"notebook":"recipes","id":"7b7b7b7b"}))
    page.sign_out_browser!("7b7b7b7b", client).should be_true
    client.asked.last.should eq({"sign-out", {"name" => "recipes", "id" => "7b7b7b7b"}})
    page.browsers.should be_empty
  end

  it "keeps the service's sentence, and the card or the row, when a press does not go" do
    client = sign_ins_client
    page = sign_ins_page(client)
    client.failure = Burl::Router::Refused.new("no browser's sign-in 4f2a7d11 is waiting: it expired, or was answered")
    page.allow_browser!("4f2a7d11", client).should be_false
    page.error.should eq("no browser's sign-in 4f2a7d11 is waiting: it expired, or was answered")
    page.browser_requests.map(&.id).should eq(["4f2a7d11"])
    page.sign_out_browser!("7b7b7b7b", client).should be_false
    page.browsers.map(&.id).should eq(["7b7b7b7b"])
  end

  it "is built from a scenario's fixture, with the waiting browsers and the ones signed in" do
    json = JSON.parse(%({"notebook":"recipes",) +
                      %("browser_requests":[{"id":"4f2a7d11","address":"192.168.1.61","words":"amber . falcon","seconds_left":96}],) +
                      %("browsers":[{"id":"7b7b7b7b","address":"192.168.1.61","allowed_ago":720,"seen_ago":60}]}))
    page = Burl::UI::RouterWindow::PairsPage.from_fixture(json, sign_ins_recipes)
    page.browser_requests.map(&.words).should eq(["amber . falcon"])
    page.browsers[0].detail.should eq("allowed 12 min ago . seen 1 min ago")
  end
end

describe "the notebook list's count of what needs you" do
  it "counts a browser waiting for Allow with the devices' requests" do
    client = sign_ins_client
    client.answers["links"] = JSON.parse("[]")
    summaries = Burl::UI::RouterWindow::Summary.read([sign_ins_recipes], client)
    summaries["recipes"].waiting.should eq(2)
  end
end
