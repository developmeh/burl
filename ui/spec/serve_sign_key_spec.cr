require "./spec_helper"
require "file_utils"
require "../src/burl_ui/*"

# Plan 2622, SIGNBTN (frames on note 2738): "Sign this computer's key" on
# the running Serve panel. Home's root signs that this machine serves with
# its host key, as a job, so the window does not wait on the key.
#
# The jobs launcher is the spec's (`SpecHeldJobs`): a press submits the
# job and nothing runs it until the example does. The signer is a key made
# here, counted, and able to refuse the way an agent does.

class Burl::UI::App
  class_property ssk_signer : Burl::Identity::Signs? = nil
  class_property ssk_holds : Bool = false

  private def sign_key_signer(me : Burl::Identity::Root) : Burl::Identity::Signs
    self.class.ssk_signer || previous_def
  end

  private def sign_key_agent_holds(me : Burl::Identity::Root) : Proc(Bool)
    return previous_def unless self.class.ssk_signer
    holds = self.class.ssk_holds
    -> { holds }
  end

  # The signer a press would use with nothing standing in for it.
  def ssk_signer_for(me : Burl::Identity::Root) : Burl::Identity::Signs
    sign_key_signer(me)
  end

  def ssk_jobs=(jobs : Jobs) : Nil
    @jobs = jobs
  end

  # Serve as `#start_serving!` leaves it, on a host the spec bound.
  def ssk_start!(host : Burl::Serve::Host) : Nil
    @serve_host = host
    keep_stored_statement(host, host.host_key.pair)
  end

  def ssk_stop! : Nil
    stop_serving!
  end

  # What a frame does with the jobs that finished.
  def ssk_frame! : Nil
    apply_finished_jobs!(false)
  end
end

private SSK_KEY_PATH = "/keys/nixos_ed25519"

private def ssk_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, SSK_KEY_PATH)
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

# `inner`, counting its signatures, and refusing with `refuse` when given.
private def ssk_counting(inner : Burl::Identity::DeviceSigner, count : Array(Int32),
                         refuse : Exception? = nil) : Burl::Identity::DeviceSigner
  Burl::Identity::DeviceSigner.new(inner.root, ->(data : Bytes) {
    count[0] += 1
    if error = refuse
      raise error
    end
    inner.@sign_data.call(data)
  })
end

# One app with a scratch HOME and config folder, its identity store (the
# window's 10 s sign deadline), and the held jobs. Identity is off until
# the example sets the store's root.
private def with_ssk(&)
  base = File.tempname("burl-ui-spec-ssk")
  Dir.mkdir_p(base)
  saved = {"HOME", "XDG_CONFIG_HOME", "BURL_UI_SETTINGS"}.map { |v| {v, ENV[v]?} }
  saved_identity = Burl::Attribution.identity
  ENV["HOME"] = base
  ENV["XDG_CONFIG_HOME"] = File.join(base, "xdg")
  ENV["BURL_UI_SETTINGS"] = File.join(base, "settings.json")
  store = Burl::Identity::Store.new(File.join(base, "identity"), nil, Burl::Identity::UI_SIGN_TIMEOUT)
  Burl::Attribution.identity = store
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Welcome", body: "Start here.")
      db.save
      app = Burl::UI::App.new(notes, db)
      held = SpecHeldJobs.new
      app.ssk_jobs = Burl::UI::Jobs.new(held.launcher)
      begin
        yield app, store, held, db
      ensure
        app.ssk_stop!
      end
    end
  ensure
    Burl::UI::App.ssk_signer = nil
    Burl::UI::App.ssk_holds = false
    Burl::Attribution.identity = saved_identity
    saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    FileUtils.rm_rf(base)
  end
end

# Identity on with `home`'s root, and `signer` standing in for the agent.
private def ssk_identity!(store : Burl::Identity::Store, home : Burl::Identity::DeviceSigner,
                          signer : Burl::Identity::Signs = home) : Nil
  store.update! { |c| c.global = home.root }
  Burl::UI::App.ssk_signer = signer
end

# A host on loopback for the app's own root, serving with `key`, as
# `#start_serving!` would leave it. `with_ssk` stops it.
private def ssk_serve!(app : Burl::UI::App, db : Burl::Database,
                       key : Burl::Serve::HostKey = Burl::Serve::HostKey.generate) : Burl::Serve::Host
  host = Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: nil, host_key: key,
    home_root: -> { app.link_home })
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  app.ssk_start!(host)
  host
end

private def ssk_pair_json(host : Burl::Serve::Host) : JSON::Any
  response = HTTP::Client.get("#{host.base_url}#{Burl::Serve::Host::PAIR_ROUTE}",
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => host.gate.code})
  response.status_code.should eq(200)
  JSON.parse(response.body)
end

# Presses the button, runs the job's work and lets a frame take its result.
private def ssk_sign!(app : Burl::UI::App, held : SpecHeldJobs) : Nil
  app.sign_key!
  held.run_next
  app.ssk_frame!
end

private def ssk_press_view(line : String) : Burl::UI::App::SignKeyView
  Burl::UI::App::SignKeyView.new(line, Burl::UI::App::SignKeyButton::Press, Burl::UI::App::SERVE_TEXT_MAX_LINES)
end

describe "the Serve panel's Sign this computer's key (plan 2622, SIGNBTN)" do
  it "shows the not-signed line and the button while serving with identity on and no statement held" do
    with_ssk do |app, store, _held, db|
      ssk_identity!(store, ssk_signer("nixos"))
      host = ssk_serve!(app, db)
      app.sign_key_view(host).should eq(ssk_press_view(Burl::UI::App::SIGN_KEY_NOT_SIGNED))
    end
  end

  it "shows neither with identity off, before Start, or when Start read a stored statement that verifies" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      key = Burl::Serve::HostKey.generate

      # Before Start a press does nothing.
      ssk_identity!(store, home)
      app.sign_key!
      held.bodies.should be_empty

      store.update! { |c| c.global = nil }
      host = ssk_serve!(app, db, key)
      app.sign_key_view(host).should be_nil
      app.sign_key!
      held.bodies.should be_empty
      app.ssk_stop!

      store.update! { |c| c.global = home.root }
      stored = Burl::Serve::HostStatement.load(home, key.pair)
      host = ssk_serve!(app, db, key)
      host.host_statement.not_nil!.sent.should eq(stored)
      app.sign_key_view(host).should be_nil
      app.sign_key!
      held.bodies.should be_empty
    end
  end

  it "wraps the not-signed sentence to two lines and cuts nothing, and gives the saved-failed sentence a third" do
    # 7 px a letter: the not-signed sentence is 665 px against the panel's 420.
    measure = ->(s : String) { s.size * 7 }
    sentence = Burl::UI::App::SIGN_KEY_NOT_SIGNED
    lines = Burl::UI::App.sign_key_lines(sentence, 420, Burl::UI::App::SERVE_TEXT_MAX_LINES) { |s| measure.call(s) }
    lines.size.should eq(2)
    lines.join(' ').should eq(sentence)
    lines.each { |part| measure.call(part).should be <= 420 }

    saved = Burl::UI::App.sign_key_not_saved("Error opening file with mode 'w': '/home/paul/.config/burl/x': Permission denied")
    three = Burl::UI::App.sign_key_lines(saved, 420, Burl::UI::App::SIGN_KEY_NOT_SAVED_MAX_LINES) { |s| measure.call(s) }
    three.size.should eq(3)
    three.join(' ').should eq(saved)
    two = Burl::UI::App.sign_key_lines(saved, 420, Burl::UI::App::SERVE_TEXT_MAX_LINES) { |s| measure.call(s) }
    two.join(' ').should_not eq(saved)
  end

  it "draws the waiting line and a greyed button on the frame after the press, before the signer has answered" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      ssk_identity!(store, home, ssk_counting(home, count))
      host = ssk_serve!(app, db)
      app.sign_key!
      held.bodies.size.should eq(1)
      count[0].should eq(0)
      app.ssk_frame!
      app.sign_key_view(host).should eq(Burl::UI::App::SignKeyView.new(Burl::UI::App::SIGN_KEY_WAITING,
        Burl::UI::App::SignKeyButton::Busy, Burl::UI::App::SERVE_TEXT_MAX_LINES))
      host.host_statement.should be_nil
    end
  end

  it "signs nothing on the frame's thread: the signer is called only by the job, and the job does not touch the host" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      ssk_identity!(store, home, ssk_counting(home, count))
      host = ssk_serve!(app, db)
      app.sign_key!
      count[0].should eq(0)
      held.run_next
      count[0].should eq(1)
      # The work is done and stored; the host learns of it only on a frame.
      Burl::Serve::HostStatement.stored(home.root, host.host_key.pair).should_not be_nil
      host.host_statement.should be_nil
      app.sign_key_view(host).not_nil!.button.should eq(Burl::UI::App::SignKeyButton::Busy)
    end
  end

  it "keeps the statement the job made on the host, shows the signed line, and GET /pair carries it" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      ssk_identity!(store, home)
      host = ssk_serve!(app, db)
      ssk_pair_json(host)["host_statement"]?.should be_nil
      ssk_sign!(app, held)
      kept = host.host_statement.not_nil!
      kept.root.should eq(home.root.fingerprint)
      Burl::Serve::HostStatement.verify?(home.root, host.host_key.pair.public_key, kept.sent).should be_true
      app.sign_key_view(host).should eq(Burl::UI::App::SignKeyView.new(Burl::UI::App::SIGN_KEY_SIGNED,
        Burl::UI::App::SignKeyButton::None, Burl::UI::App::SERVE_TEXT_MAX_LINES))
      json = ssk_pair_json(host)
      json["host_statement"]["made_at"].as_i64.should eq(kept.sent.made_at)
      Base64.decode(json["host_statement"]["signature"].as_s).should eq(kept.sent.signature)
    end
  end

  it "stores the same statement an Accept would have made, and a second Start reads it without signing" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      counting = ssk_counting(home, count)
      ssk_identity!(store, home, counting)
      key = Burl::Serve::HostKey.generate
      host = ssk_serve!(app, db, key)
      ssk_sign!(app, held)
      kept = host.host_statement.not_nil!.sent
      count[0].should eq(1)
      # Accept's own call answers with the stored one and signs nothing.
      Burl::Serve::HostStatement.load(counting, key.pair).should eq(kept)
      count[0].should eq(1)

      app.ssk_stop!
      again = ssk_serve!(app, db, key)
      again.host_statement.not_nil!.sent.should eq(kept)
      count[0].should eq(1)
      # Neither line nor button: the panel as it was before the button.
      app.sign_key_view(again).should be_nil
    end
  end

  it "says the key did not sign and brings the button back when the signature is refused, and holds no statement" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      refused = Burl::Identity::AgentFailed.new("ssh-agent failed")
      ssk_identity!(store, home, ssk_counting(home, count, refused))
      host = ssk_serve!(app, db)
      ssk_sign!(app, held)
      count[0].should eq(1)
      app.sign_key_view(host).should eq(ssk_press_view(Burl::UI::App::SIGN_KEY_NO))
      host.host_statement.should be_nil
      Burl::Serve::HostStatement.stored(home.root, host.host_key.pair).should be_nil

      # The button is back: the next press signs again.
      app.sign_key!
      held.bodies.size.should eq(1)
    end
  end

  it "says the key is locked when the agent would not sign and does not hold the key" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      would_not = Burl::Identity::KeyNotInAgent.new(SSK_KEY_PATH, "ssh-agent would not sign")
      ssk_identity!(store, home, ssk_counting(home, [0], would_not))
      Burl::UI::App.ssk_holds = false
      host = ssk_serve!(app, db)
      ssk_sign!(app, held)
      app.sign_key_view(host).should eq(ssk_press_view("nixos's key is locked in ssh-agent. Run ssh-add, then retry."))
      host.host_statement.should be_nil
    end
  end

  # A confirm the person declined reaches burl as the refusal a key the
  # agent does not hold gets. Whether the agent holds the key is all that
  # tells the two apart.
  it "says the key did not sign when the confirm is declined: the agent would not sign and holds the key" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      declined = Burl::Identity::KeyNotInAgent.new(SSK_KEY_PATH, "ssh-agent would not sign")
      ssk_identity!(store, home, ssk_counting(home, count, declined))
      Burl::UI::App.ssk_holds = true
      host = ssk_serve!(app, db)
      ssk_sign!(app, held)
      count[0].should eq(1)
      app.sign_key_view(host).should eq(ssk_press_view("Your key did not sign. Nothing changed."))
      host.host_statement.should be_nil
      Burl::Serve::HostStatement.stored(home.root, host.host_key.pair).should be_nil
    end
  end

  it "says no ssh-agent is running, or that it did not answer, when the person was asked nothing" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      host = ssk_serve!(app, db)

      no_agent = Burl::Identity::NoAgent.new(SSK_KEY_PATH, "no ssh-agent")
      ssk_identity!(store, home, ssk_counting(home, [0], no_agent))
      ssk_sign!(app, held)
      app.sign_key_view(host).should eq(ssk_press_view("No ssh-agent is running. Start one and add your key, then press Sign again."))

      silent = Burl::Identity::AgentSilent.new("ssh-agent did not answer within 60 s", 60.seconds, Time::Span.zero)
      ssk_identity!(store, home, ssk_counting(home, [0], silent))
      ssk_sign!(app, held)
      app.sign_key_view(host).should eq(ssk_press_view(
        "ssh-agent did not answer. If it is asking for a passphrase, answer it, then press Sign again."))
      host.host_statement.should be_nil
    end
  end

  it "says signed but not saved when the file cannot be written, and holds no statement" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      ssk_identity!(store, home, ssk_counting(home, count))
      host = ssk_serve!(app, db)
      # A file where the config folder would be: nothing can be made in it.
      FileUtils.rm_rf(Burl::Paths.config_dir)
      Dir.mkdir_p(File.dirname(Burl::Paths.config_dir))
      File.write(Burl::Paths.config_dir, "")
      ssk_sign!(app, held)
      count[0].should eq(1)
      view = app.sign_key_view(host).not_nil!
      view.line.should start_with("Signed, but the signature could not be saved: ")
      view.line.should end_with(". Nothing changed.")
      view.button.should eq(Burl::UI::App::SignKeyButton::Press)
      view.max_lines.should eq(3)
      host.host_statement.should be_nil
    end
  end

  it "ignores a second press while one signing runs" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      ssk_identity!(store, home, ssk_counting(home, count))
      ssk_serve!(app, db)
      app.sign_key!
      app.sign_key!
      held.bodies.size.should eq(1)
      # Still one while the work is done and no frame has taken it.
      held.run_next
      app.sign_key!
      held.bodies.should be_empty
      count[0].should eq(1)
    end
  end

  it "changes nothing on screen when Serve stopped before the answer landed, and the next Start reads the stored statement" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      count = [0]
      ssk_identity!(store, home, ssk_counting(home, count))
      key = Burl::Serve::HostKey.generate
      host = ssk_serve!(app, db, key)
      app.sign_key!
      held.run_next
      app.ssk_stop!
      app.ssk_frame!
      host.host_statement.should be_nil

      again = ssk_serve!(app, db, key)
      again.host_statement.not_nil!.sent.should eq(Burl::Serve::HostStatement.stored(home.root, key.pair))
      app.sign_key_view(again).should be_nil
      count[0].should eq(1)
    end
  end

  it "reaches the host serving now when Serve stopped and started again with the same key before the answer landed" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      refused = Burl::Identity::AgentFailed.new("ssh-agent failed")
      ssk_identity!(store, home, ssk_counting(home, [0], refused))
      key = Burl::Serve::HostKey.generate
      ssk_serve!(app, db, key)
      app.sign_key!
      app.ssk_stop!
      again = ssk_serve!(app, db, key)
      # The signing still runs, so the new panel shows the waiting line.
      app.sign_key_view(again).not_nil!.button.should eq(Burl::UI::App::SignKeyButton::Busy)
      held.run_next
      app.ssk_frame!
      app.sign_key_view(again).should eq(ssk_press_view(Burl::UI::App::SIGN_KEY_NO))

      # Another key's host takes nothing from a signing made for this one.
      app.sign_key!
      app.ssk_stop!
      other = ssk_serve!(app, db)
      held.run_next
      app.ssk_frame!
      app.sign_key_view(other).should eq(ssk_press_view(Burl::UI::App::SIGN_KEY_NOT_SIGNED))
    end
  end

  it "clears the signed line and the did-not-sign line at Stop" do
    with_ssk do |app, store, held, db|
      home = ssk_signer("nixos")
      refused = Burl::Identity::AgentFailed.new("ssh-agent failed")
      ssk_identity!(store, home, ssk_counting(home, [0], refused))
      key = Burl::Serve::HostKey.generate
      host = ssk_serve!(app, db, key)
      ssk_sign!(app, held)
      app.sign_key_view(host).not_nil!.line.should eq(Burl::UI::App::SIGN_KEY_NO)
      app.ssk_stop!
      again = ssk_serve!(app, db, key)
      app.sign_key_view(again).should eq(ssk_press_view(Burl::UI::App::SIGN_KEY_NOT_SIGNED))

      ssk_identity!(store, home)
      ssk_sign!(app, held)
      app.sign_key_view(again).not_nil!.line.should eq(Burl::UI::App::SIGN_KEY_SIGNED)
      app.ssk_stop!
      # Start reads the stored statement: neither line nor button.
      app.sign_key_view(ssk_serve!(app, db, key)).should be_nil
    end
  end

  it "gives the agent 60 s for this signature, where the window's own signing gives it 10" do
    with_ssk do |app, store, _held, _db|
      home = ssk_signer("nixos")
      store.update! { |c| c.global = home.root }
      mine = app.ssk_signer_for(home.root).as(Burl::Identity::AgentOrFileSigner)
      mine.@agent.@timeout.should eq(60.seconds)
      store.signer(home.root).as(Burl::Identity::AgentOrFileSigner).@agent.@timeout.should eq(10.seconds)
    end
  end
end
