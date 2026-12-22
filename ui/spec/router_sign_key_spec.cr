require "./spec_helper"
require "file_utils"
require "base64"
require "../src/burl_ui/router_pairs"
require "../src/burl_ui/router_sign_key"

# Plan 2745, HK6e (frames F7a and F7b on 2746, approved by Paul): "Sign this
# computer's key" on a notebook's page in the router window. It is the
# window's counterpart of the Serve panel's button (SIGNBTN) and of
# `burl-backend router sign-key`: home's root signs that this computer
# serves with its host key, through `Burl::Router::Statement`, on the
# burl-jobs thread, so the window never waits on the agent (R2).
#
# The router render harness has no rules, so the words the page shows are
# held here, one example per state and per kind of refusal; the goldens
# are not the only thing holding them.
#
# The jobs launcher is the spec's (`SpecHeldJobs`): a press submits the
# job and nothing runs it until the example does.

# A control socket that answers from a table and remembers what it was asked.
class RskFakeClient < Burl::Router::Control::Client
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

  def commands : Array(String)
    @asked.map(&.first)
  end
end

# The caller's identity: one root for every file, whose signer counts what
# it is asked and fails as `fail_on` says, on the signature counted there.
class RskStore < Burl::Identity::Store
  getter asked = 0
  property fail_on = {} of Int32 => Exception

  def initialize(dir : String, @device : Burl::Identity::DeviceSigner)
    super(dir, nil)
  end

  def signer(root : Burl::Identity::Root) : Burl::Identity::Signs
    store = self
    device = @device
    Burl::Identity::DeviceSigner.new(device.root, ->(data : Bytes) {
      count = store.ask!
      store.fail_on[count]?.try { |ex| raise ex }
      device.@sign_data.call(data)
    })
  end

  def ask! : Int32
    @asked += 1
  end
end

private RSK_PATH = "/home/p/work.burl"
private RSK_HOST = "SHA256:" + "h" * 43

private def rsk_device : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, "nixos", "/keys/nixos_ed25519")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

# A store in its own folder whose root is `device`'s for every file.
private def with_rsk_store(&)
  dir = File.join(Dir.tempdir, "burl-rsk-#{Random::Secure.hex(5)}")
  Dir.mkdir_p(dir)
  device = rsk_device
  Burl::Identity::Config.new(device.root).save!(dir)
  begin
    yield RskStore.new(dir, device), device.root
  ensure
    FileUtils.rm_rf(dir)
  end
end

# A service serving "work" from RSK_PATH, whose file reads `root`, that holds
# no statement for it yet and keeps the one it is sent. With `request`, a pair
# request waits on it.
private def rsk_client(root : Burl::Identity::Root, held : Bool = false, request : Bool = false) : RskFakeClient
  client = RskFakeClient.new
  client.answers["list"] = JSON.parse([{name: "work", path: RSK_PATH, address: "/n/work/", state: "serving", key_signed: held}].to_json)
  client.answers["statement-ask"] = JSON.parse({root: root.fingerprint, host: RSK_HOST, held: held, after: nil}.to_json)
  client.answers["keep-statement"] = JSON.parse({notebooks: ["work"]}.to_json)
  client.answers["accept"] = JSON.parse({notebook: "work"}.to_json)
  waiting = request ? [{notebook: "work", path: RSK_PATH, notebook_id: "nb-work", id: "r1", asker: "SHA256:" + "p" * 43,
                        asker_name: "pauls-pixel", address: "192.168.1.61:51234", home: root.fingerprint, seconds_left: 100}] : [] of Nil
  client.answers["pairs"] = JSON.parse(waiting.to_json)
  client.answers["links"] = JSON.parse("[]")
  client.answers["code-state"] = JSON.parse({showing: false, code: nil, seconds_left: nil, showing_left: nil, home: root.fingerprint}.to_json)
  client.answers["receiving"] = JSON.parse(%({"receive":false,"waiting":0,"forks":0}))
  client.answers["sign-in-requests"] = JSON.parse("[]")
  client.answers["sign-ins"] = JSON.parse("[]")
  client
end

private def rsk_work : Burl::UI::RouterWindow::Entry
  Burl::UI::RouterWindow::Entry.new("work", RSK_PATH, "/n/work/", "serving", key_signed: false)
end

# The signature the service was sent, checked as the service checks it: the
# root's, over this computer's host key and the made-at it was sent with.
private def rsk_sent_verifies?(client : RskFakeClient, root : Burl::Identity::Root) : Bool
  _, args = client.asked.find! { |(cmd, _)| cmd == "keep-statement" }
  args["name"].should eq("work")
  text = Burl::Identity::HostStatementText.statement(root.fingerprint, RSK_HOST, args["made_at"].to_i64)
  Burl::Identity.verify?(root.public_key, text, Base64.decode(args["signature"]))
end

private alias RskKeySign = Burl::UI::RouterWindow::KeySign
private alias RskButton = Burl::UI::RouterWindow::KeySign::Button

describe "the words of Sign this computer's key (Paul's: FRAME 2731, 2740, 2746)" do
  it "are the Serve panel's, word for word" do
    Burl::UI::SignKeyWords::LABEL.should eq("Sign this computer's key")
    Burl::UI::SignKeyWords::BUSY_LABEL.should eq("Signing...")
    Burl::UI::SignKeyWords::NOT_SIGNED.should eq("This computer's key is not signed yet. Phones and computers cannot pair, and paired ones cannot sync, until it is.")
    Burl::UI::SignKeyWords::WAITING.should eq("Waiting for your key. If it asks you to confirm, answer it there.")
    Burl::UI::SignKeyWords::SIGNED.should eq("This computer's key is signed.")
    Burl::UI::SignKeyWords::NO.should eq("Your key did not sign. Nothing changed.")
    Burl::UI::SignKeyWords::NO_AGENT.should eq("No ssh-agent is running. Start one and add your key, then press Sign again.")
    Burl::UI::SignKeyWords::SILENT.should eq("ssh-agent did not answer. If it is asking for a passphrase, answer it, then press Sign again.")
  end
end

describe Burl::UI::RouterWindow::KeySign do
  it "shows the not-signed sentence and Sign on a page whose key is not signed" do
    sign = RskKeySign.new(Burl::UI::Jobs.new(SpecHeldJobs.new.launcher))
    view = sign.view(false).not_nil!
    view.line.should eq(Burl::UI::SignKeyWords::NOT_SIGNED)
    view.button.should eq(RskButton::Press)
  end

  it "shows nothing when the key is signed, or the row says nothing about it" do
    sign = RskKeySign.new(Burl::UI::Jobs.new(SpecHeldJobs.new.launcher))
    sign.view(true).should be_nil
    sign.view(nil).should be_nil
  end

  it "draws the waiting state on the press, before the agent is asked" do
    with_rsk_store do |store, root|
      held = SpecHeldJobs.new
      client = rsk_client(root)
      sign = RskKeySign.new(Burl::UI::Jobs.new(held.launcher), ->(name : String, path : String) { RskKeySign.sign(name, path, store, client) })
      sign.press!("work", RSK_PATH)

      view = sign.view(false).not_nil!
      view.line.should eq(Burl::UI::SignKeyWords::WAITING)
      view.button.should eq(RskButton::Busy)
      # The press only submitted the job: nothing was signed or asked on the frame.
      store.asked.should eq(0)
      client.asked.should be_empty
      held.bodies.size.should eq(1)
    end
  end

  it "takes one press at a time" do
    held = SpecHeldJobs.new
    sign = RskKeySign.new(Burl::UI::Jobs.new(held.launcher), ->(name : String, path : String) { RskKeySign::Outcome.new(true, "x") })
    sign.press!("work", RSK_PATH)
    sign.press!("work", RSK_PATH)
    held.bodies.size.should eq(1)
  end

  it "signs the statement the service checks, and then says the key is signed, with no button" do
    with_rsk_store do |store, root|
      held = SpecHeldJobs.new
      jobs = Burl::UI::Jobs.new(held.launcher)
      client = rsk_client(root)
      sign = RskKeySign.new(jobs, ->(name : String, path : String) { RskKeySign.sign(name, path, store, client) })
      sign.press!("work", RSK_PATH)
      held.run_next
      jobs.apply_finished.should eq(1)

      store.asked.should eq(1)
      client.commands.should contain("keep-statement")
      rsk_sent_verifies?(client, root).should be_true
      view = sign.view(false).not_nil!
      view.line.should eq(Burl::UI::SignKeyWords::SIGNED)
      view.button.should eq(RskButton::None)
      # The list says signed at its next reading; the page keeps the sentence until it is left.
      sign.view(true).not_nil!.line.should eq(Burl::UI::SignKeyWords::SIGNED)
    end
  end

  it "says the key is signed, and asks nothing of the agent, when the notebook already serves a statement" do
    with_rsk_store do |store, root|
      client = rsk_client(root, held: true)
      outcome = RskKeySign.sign("work", RSK_PATH, store, client)
      outcome.should eq(RskKeySign::Outcome.new(true, Burl::UI::SignKeyWords::SIGNED))
      store.asked.should eq(0)
      client.commands.should_not contain("keep-statement")
    end
  end

  it "shows a refusal with the button back, and a second press may try again" do
    with_rsk_store do |store, root|
      store.fail_on[1] = Burl::Identity::SignRefused.new("agent refused operation")
      held = SpecHeldJobs.new
      jobs = Burl::UI::Jobs.new(held.launcher)
      client = rsk_client(root)
      sign = RskKeySign.new(jobs, ->(name : String, path : String) { RskKeySign.sign(name, path, store, client) })
      sign.press!("work", RSK_PATH)
      held.run_next
      jobs.apply_finished

      view = sign.view(false).not_nil!
      view.line.should eq(Burl::UI::SignKeyWords::NO)
      view.button.should eq(RskButton::Press)
      client.commands.should_not contain("keep-statement")

      sign.press!("work", RSK_PATH)
      sign.view(false).not_nil!.line.should eq(Burl::UI::SignKeyWords::WAITING)
      held.run_next
      jobs.apply_finished
      sign.view(false).not_nil!.line.should eq(Burl::UI::SignKeyWords::SIGNED)
      rsk_sent_verifies?(client, root).should be_true
    end
  end
end

describe "what the router window's Sign says when it did not sign" do
  it "says the key did not sign when the agent says no" do
    with_rsk_store do |store, root|
      store.fail_on[1] = Burl::Identity::SignRefused.new("agent refused operation")
      RskKeySign.sign("work", RSK_PATH, store, rsk_client(root))
        .should eq(RskKeySign::Outcome.new(false, "Your key did not sign. Nothing changed."))
    end
  end

  it "says to start an agent when none is running" do
    with_rsk_store do |store, root|
      store.fail_on[1] = Burl::Identity::NoAgent.new("/keys/nixos_ed25519", "no ssh-agent")
      RskKeySign.sign("work", RSK_PATH, store, rsk_client(root))
        .should eq(RskKeySign::Outcome.new(false, "No ssh-agent is running. Start one and add your key, then press Sign again."))
    end
  end

  it "says the agent did not answer when it is silent" do
    with_rsk_store do |store, root|
      store.fail_on[1] = Burl::Identity::AgentSilent.new("ssh-agent did not answer within 60 s", 60.seconds, 60.seconds)
      RskKeySign.sign("work", RSK_PATH, store, rsk_client(root))
        .should eq(RskKeySign::Outcome.new(false, "ssh-agent did not answer. If it is asking for a passphrase, answer it, then press Sign again."))
    end
  end

  it "says the key is locked when the agent does not hold it" do
    with_rsk_store do |store, root|
      store.fail_on[1] = Burl::Identity::KeyNotInAgent.new("/keys/nixos_ed25519", "ssh-agent does not hold it")
      RskKeySign.sign("work", RSK_PATH, store, rsk_client(root), -> { false })
        .should eq(RskKeySign::Outcome.new(false, "nixos's key is locked in ssh-agent. Run ssh-add, then retry."))
    end
  end

  # ssh-agent answers a declined confirm as it answers a key it does not
  # hold, so the window asks it which this was, as the Serve panel does.
  it "says the key did not sign when the agent holds the key and still said no" do
    with_rsk_store do |store, root|
      store.fail_on[1] = Burl::Identity::KeyNotInAgent.new("/keys/nixos_ed25519", "ssh-agent does not hold it")
      RskKeySign.sign("work", RSK_PATH, store, rsk_client(root), -> { true })
        .should eq(RskKeySign::Outcome.new(false, "Your key did not sign. Nothing changed."))
    end
  end

  it "says the router is not running when no service answers" do
    with_rsk_store do |store, root|
      client = rsk_client(root)
      client.failures["statement-ask"] = Burl::Router::Control::Down.new("no router service is answering at /x")
      RskKeySign.sign("work", RSK_PATH, store, client)
        .should eq(RskKeySign::Outcome.new(false, "The router is not running. Start it, then run this again."))
      store.asked.should eq(0)
    end
  end

  it "says what the service said when it does not keep the statement" do
    with_rsk_store do |store, root|
      client = rsk_client(root)
      client.failures["keep-statement"] = Burl::Router::Refused.new("work is not being served, so this computer's key cannot be signed for it")
      RskKeySign.sign("work", RSK_PATH, store, client)
        .should eq(RskKeySign::Outcome.new(false, "work is not being served, so this computer's key cannot be signed for it"))
    end
  end

  it "says what the service said when it is too slow to answer" do
    with_rsk_store do |store, root|
      client = rsk_client(root)
      client.failures["statement-ask"] = Burl::Router::Control::Slow.new("the router service did not answer within 5 s")
      RskKeySign.sign("work", RSK_PATH, store, client)
        .should eq(RskKeySign::Outcome.new(false, "the router service did not answer within 5 s"))
    end
  end

  it "says the key belongs to another when the router reads another key for the notebook" do
    with_rsk_store do |store, root|
      client = rsk_client(root)
      other = "SHA256:" + "o" * 43
      client.answers["statement-ask"] = JSON.parse({root: other, host: RSK_HOST, held: false, after: nil}.to_json)
      RskKeySign.sign("work", RSK_PATH, store, client)
        .should eq(RskKeySign::Outcome.new(false, "work belongs to key #{other}, and yours is #{root.fingerprint}. Run this as the user the router runs as."))
      store.asked.should eq(0)
    end
  end
end

describe "Allow on a page whose key is not signed (F7b: no new line)" do
  it "turns the band to signed when Allow signed the statement too" do
    with_rsk_store do |store, root|
      client = rsk_client(root, request: true)
      page = Burl::UI::RouterWindow::PairsPage.read(rsk_work, client, Burl::UI::Jobs.new(SpecHeldJobs.new.launcher))
      page.sign_key.view(false).not_nil!.line.should eq(Burl::UI::SignKeyWords::NOT_SIGNED)

      page.allow!("r1", store, client).should be_true
      store.asked.should eq(2)
      rsk_sent_verifies?(client, root).should be_true
      page.error.should be_nil
      page.requests.should be_empty
      view = page.sign_key.view(true).not_nil!
      view.line.should eq(Burl::UI::SignKeyWords::SIGNED)
      view.button.should eq(RskButton::None)
    end
  end

  it "keeps the pairing and leaves the band at not signed when the statement did not sign" do
    with_rsk_store do |store, root|
      store.fail_on[2] = Burl::Identity::SignRefused.new("agent refused operation")
      client = rsk_client(root, request: true)
      page = Burl::UI::RouterWindow::PairsPage.read(rsk_work, client, Burl::UI::Jobs.new(SpecHeldJobs.new.launcher))
      page.allow!("r1", store, client).should be_true
      client.commands.should contain("accept")
      client.commands.should_not contain("keep-statement")
      page.error.should be_nil
      page.requests.should be_empty
      view = page.sign_key.view(false).not_nil!
      view.line.should eq(Burl::UI::SignKeyWords::NOT_SIGNED)
      view.button.should eq(RskButton::Press)
    end
  end

  it "changes nothing about the key when the notebook already served a statement" do
    with_rsk_store do |store, root|
      client = rsk_client(root, held: true, request: true)
      page = Burl::UI::RouterWindow::PairsPage.read(rsk_work, client, Burl::UI::Jobs.new(SpecHeldJobs.new.launcher))
      page.allow!("r1", store, client).should be_true
      store.asked.should eq(1)
      page.sign_key.view(true).should be_nil
    end
  end
end

describe "the page's Sign press" do
  it "signs for the page's notebook and its file" do
    pressed = [] of {String, String}
    held = SpecHeldJobs.new
    page = Burl::UI::RouterWindow::PairsPage.new("work", "/n/work/", RSK_PATH, "serving",
      jobs: Burl::UI::Jobs.new(held.launcher),
      sign_work: ->(name : String, path : String) { pressed << {name, path}; RskKeySign::Outcome.new(true, "x") })
    page.sign_key!
    held.run_next
    pressed.should eq([{"work", RSK_PATH}])
  end
end

describe "a scenario's Sign state" do
  entry = Burl::UI::RouterWindow::Entry.new("Work", "~/notes/work.burl", "/n/work/", "serving", key_signed: false)

  it "pins the waiting, signed and did-not-sign states, and a refusal's own sentence" do
    {
      {({notebook: "Work", sign: "waiting"}.to_json), Burl::UI::SignKeyWords::WAITING, RskButton::Busy},
      {({notebook: "Work", sign: "signed"}.to_json), Burl::UI::SignKeyWords::SIGNED, RskButton::None},
      {({notebook: "Work", sign: "no"}.to_json), Burl::UI::SignKeyWords::NO, RskButton::Press},
      {({notebook: "Work", sign_refused: "The router is not running. Start it, then run this again."}.to_json),
       "The router is not running. Start it, then run this again.", RskButton::Press},
      {({notebook: "Work"}.to_json), Burl::UI::SignKeyWords::NOT_SIGNED, RskButton::Press},
    }.each do |json, line, button|
      page = Burl::UI::RouterWindow::PairsPage.from_fixture(JSON.parse(json), entry)
      view = page.sign_key.view(false).not_nil!
      {view.line, view.button}.should eq({line, button})
    end
  end

  it "refuses a state it does not know" do
    expect_raises(Exception, /sign/) do
      Burl::UI::RouterWindow::PairsPage.from_fixture(JSON.parse(%({"notebook": "Work", "sign": "maybe"})), entry)
    end
  end
end
