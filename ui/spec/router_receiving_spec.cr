require "./spec_helper"
require "../src/burl_ui/router_pairs"

# The Receiving section of one notebook's pairings page and its Held forks page (plan 1702; frames router-9a to
# router-9f on REVIEW 1708): what they read from the service and what each button sends. The drawing is the
# router-9 scenarios. A fake control socket answers from a table and remembers what it was asked.

class ReceivingFakeClient < Burl::Router::Control::Client
  getter asked = [] of {String, Hash(String, String)}
  property answers = {} of String => JSON::Any
  property failures = {} of String => Exception

  def initialize
    super("/nonexistent.sock")
  end

  def call(cmd : String, args : Hash(String, String) = {} of String => String) : JSON::Any
    @asked << {cmd, args}
    @failures[cmd]?.try { |ex| raise ex }
    @answers[cmd]? || JSON::Any.new(nil)
  end
end

private def held_row(copy : String, note : String?, created : String, consumed : String?, bytes : Int64) : String
  {copy_id: copy, note: note, created_at: created, consumed_at: consumed, bytes: bytes}.to_json
end

private def client_for(receive : Bool = false, waiting : Int32 = 0, forks : Int32 = 0) : ReceivingFakeClient
  client = ReceivingFakeClient.new
  client.answers["pairs"] = JSON.parse("[]")
  client.answers["links"] = JSON.parse("[]")
  client.answers["code-state"] = JSON.parse(%({"showing":true,"code":"482913","seconds_left":21,"showing_left":278,"home":null}))
  client.answers["receiving"] = JSON.parse(%({"receive":#{receive},"waiting":#{waiting},"forks":#{forks}}))
  client.answers["sign-in-requests"] = JSON.parse("[]")
  client.answers["sign-ins"] = JSON.parse("[]")
  client.answers["forks"] = JSON.parse("[#{held_row("c-new", %("Welcome"), "2026-11-19T21:12:44Z", nil, 293)}," \
                                       "#{held_row("c-old", %("Second root note" (not in this notebook now)), "2026-11-18T21:12:00Z", "2026-11-18T21:40:09Z", 517)}]")
  client
end

private def recipes : Burl::UI::RouterWindow::Entry
  Burl::UI::RouterWindow::Entry.new("recipes", "/home/p/recipes.burl", "/n/recipes/", "serving")
end

private def read_page(client : ReceivingFakeClient) : Burl::UI::RouterWindow::PairsPage
  Burl::UI::RouterWindow::PairsPage.read(recipes, client)
end

describe "the Receiving section of the pairings page" do
  it "reads whether the notebook receives, how many changes wait in it and how many forks it holds" do
    client = client_for(receive: true, waiting: 2, forks: 3)
    page = read_page(client)
    page.receive.should be_true
    page.waiting_changes.should eq(2)
    page.forks_held.should eq(3)
    client.asked.find! { |(cmd, _)| cmd == "receiving" }[1].should eq({"name" => "recipes"})

    off = read_page(client_for)
    off.receive.should be_false
    off.waiting_changes.should eq(0)
    off.forks_held.should eq(0)
  end

  it "ticks and unticks: sends the choice for this notebook and shows the service's answer" do
    client = client_for
    page = read_page(client)
    client.answers["set-receive"] = JSON.parse(%({"name":"recipes","path":"/home/p/recipes.burl","address":"/n/recipes/","state":"serving","receive":true}))
    page.set_receive!(true, client).should be_true
    client.asked.last.should eq({"set-receive", {"name" => "recipes", "on" => "true"}})
    page.receive.should be_true

    client.answers["set-receive"] = JSON.parse(%({"name":"recipes","path":"/home/p/recipes.burl","address":"/n/recipes/","state":"serving","receive":false}))
    page.set_receive!(false, client).should be_true
    client.asked.last.should eq({"set-receive", {"name" => "recipes", "on" => "false"}})
    page.receive.should be_false
  end

  it "keeps the service's sentence and the old choice when the service does not allow the change" do
    client = client_for
    page = read_page(client)
    client.failures["set-receive"] = Burl::Router::Refused.new("no notebook named recipes is attached; `burl-backend router list` shows the names")
    page.set_receive!(true, client).should be_false
    page.receive.should be_false
    page.error.should eq("no notebook named recipes is attached; `burl-backend router list` shows the names")
  end
end

describe Burl::UI::RouterWindow::HeldForksPage do
  it "opens from the pairings page and lists each fork as the app's panel words it, the newest marked" do
    client = client_for(forks: 2)
    page = read_page(client)
    page.open_forks!(client).should be_true
    held = page.held.not_nil!
    held.notebook.should eq("recipes")
    held.cards.map(&.title).should eq(["Welcome", "Second root note"])
    held.cards[0].served_line.should eq("served 2026-11-19 21:12 . never drained")
    held.cards[0].holds_line(true).should eq("holds 293 B . the newest: a phone likely holds it")
    held.cards[1].served_line.should eq("served 2026-11-18 21:12 . drained 2026-11-18 21:40")
    held.cards[1].holds_line(false).should eq("holds 517 B")
    client.asked.last.should eq({"forks", {"name" => "recipes", "sizes" => "no"}})
  end

  it "says sizes the way the app does" do
    sizes = [{0_i64, "0 B"}, {1023_i64, "1023 B"}, {1024_i64, "1 KB"}, {1536_i64, "2 KB"}, {1_048_576_i64, "1.0 MB"}, {5_452_595_i64, "5.2 MB"}]
    sizes.each do |bytes, said|
      Burl::UI::RouterWindow::HeldForksPage.size_text(bytes).should eq(said)
    end
  end

  it "asks before forgetting, and forgets only the fork asked about" do
    client = client_for(forks: 2)
    page = read_page(client)
    page.open_forks!(client)
    held = page.held.not_nil!
    held.ask(1)
    held.question.should eq("Forget the fork of “Second root note”?")
    held.question_body.should eq("It frees 517 B here. If a phone still holds this copy, its next Sync still sends its " \
                                 "answers home and pulls a new fork. Forgetting cannot be undone.")
    # Nothing was sent by asking.
    client.asked.map(&.first).should_not contain("forget-fork")

    client.answers["forget-fork"] = JSON.parse(%({"forgot":true}))
    client.answers["forks"] = JSON.parse("[#{held_row("c-new", %("Welcome"), "2026-11-19T21:12:44Z", nil, 293)}]")
    held.forget!(client).should be_true
    client.asked.find! { |(cmd, _)| cmd == "forget-fork" }[1].should eq({"name" => "recipes", "copy" => "c-old"})
    held.cards.map(&.title).should eq(["Welcome"])
    held.confirming.should be_nil
  end

  it "cancels without sending, and says so when the fork was already gone or the service refuses" do
    client = client_for(forks: 2)
    page = read_page(client)
    page.open_forks!(client)
    held = page.held.not_nil!
    held.ask(0)
    held.cancel
    held.confirming.should be_nil
    client.asked.map(&.first).should_not contain("forget-fork")

    held.ask(0)
    client.answers["forget-fork"] = JSON.parse(%({"forgot":false}))
    held.forget!(client).should be_true
    held.notice.should eq("That fork is already gone")

    held.ask(0)
    client.failures["forget-fork"] = Burl::Router::Refused.new("recipes is not being served, so it holds no forks")
    held.forget!(client).should be_false
    held.error.should eq("recipes is not being served, so it holds no forks")
  end

  it "is empty, with the app's two sentences, when no fork is held" do
    client = client_for
    client.answers["forks"] = JSON.parse("[]")
    page = read_page(client)
    page.open_forks!(client)
    page.held.not_nil!.cards.should be_empty
  end

  it "does not open, and keeps the service's sentence on the pairings page, when the service refuses" do
    client = client_for
    page = read_page(client)
    client.failures["forks"] = Burl::Router::Control::Down.new("no router service is answering at /x")
    page.open_forks!(client).should be_false
    page.held.should be_nil
    page.error.should eq("no router service is answering at /x")
  end

  it "closes back to the pairings page" do
    client = client_for(forks: 1)
    page = read_page(client)
    page.open_forks!(client)
    page.close_forks
    page.held.should be_nil
  end

  # The page's own reading refreshes the open list, except while a Forget
  # is being asked: a new list then would move the card the question is
  # about out from under the person answering it (RESULTS 2083,
  # router_pairs.cr:299).
  it "reads the list again with the pairings page, and not while a Forget is being asked" do
    client = client_for(forks: 2)
    page = read_page(client)
    page.open_forks!(client)
    held = page.held.not_nil!

    client.answers["forks"] = JSON.parse("[#{held_row("c-old", %("Second root note"), "2026-11-18T21:12:00Z", nil, 517)}]")
    page.reload!(client)
    held.cards.map(&.title).should eq(["Second root note"])

    held.ask(0)
    client.answers["forks"] = JSON.parse("[#{held_row("c-new", %("Welcome"), "2026-11-19T21:12:44Z", nil, 293)}," \
                                         "#{held_row("c-old", %("Second root note"), "2026-11-18T21:12:00Z", nil, 517)}]")
    page.reload!(client)
    held.cards.map(&.title).should eq(["Second root note"])
    held.question.should eq("Forget the fork of “Second root note”?")
  end
end
