require "./spec_helper"
require "./support/before_save"
require "./support/write_causes"
require "../src/burl_ui/*"
# `IdentityAppSpecAgent`, a real OpenSSH agent in a scratch HOME.
require "./identity_app_spec"

# Plan 411, SLICE ID1-PAIR (note 1556; frames on REVIEW 1557): the Serve
# panel's Pair on the machine that asks, and Accept and Stop on home,
# against a real `Serve::Host` on loopback and a real ssh-agent.

class Burl::UI::App
  def pairapp_fields!(url : String, code : String) : Nil
    @mode = Mode::Serve
    @pull_url_field.set(url)
    @pull_code_field.set(code)
  end

  def pairapp_serve!(host : Burl::Serve::Host?) : Nil
    @serve_host = host
  end

  def pairapp_error : String?
    @pair_error
  end

  def pairapp_message : String?
    @pair_message
  end

  def pairapp_older!(computer : String, url : String) : Nil
    pair_stop_older!(computer, url)
  end

  def pairapp_stop : {String, String?}?
    @pair_stop
  end

  def pairapp_code : String
    @pull_code_field.text
  end

  def pairapp_focus : String
    @pull_focus
  end

  # Whether the field with the keyboard is Pair's word field.
  def pairapp_word_has_keyboard? : Bool
    field = focused_field
    !field.nil? && field.same?(@pair_word_field)
  end

  def pairapp_pull_error : String?
    @pull_error
  end

  def pairapp_pull_stage : String
    @pull_stage
  end

  def pairapp_open!(notes : Burl::Notes, db : Burl::Database) : Nil
    reset_to!(notes, db)
    end_notebook_swap!
  end

  def pairapp_send_error : String?
    @send_error
  end

  def pairapp_send_failed : String?
    @send_failed
  end

  def pairapp_finish_send! : Nil
    deadline = Time.monotonic + 20.seconds
    until @send_done
      raise "the send never finished" if Time.monotonic > deadline
      sleep 5.milliseconds
    end
    send_handoff!
  end

  # Waits for the poll fiber's answer, then applies it as a frame does.
  def pairapp_wait_answer! : Nil
    deadline = Time.instant + 10.seconds
    until @pair_answer
      raise "no answer to the pair request" if Time.instant > deadline
      sleep 20.milliseconds
    end
    update_pair!
  end
end

private def pairapp_key(agent : IdentityAppSpecAgent, name : String) : Burl::Identity::Root
  path = File.join(agent.dir, ".ssh", "#{name}_ed25519")
  agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", name, "-f", path])
  agent.ssh("ssh-add", [path])
  Burl::Identity::Root.from_pub("#{path}.pub", name).not_nil!
end

# One app, its notebook, a scratch HOME and config (KnownHosts and
# stopped.json land there), and the agent. Identity is on with `me`.
private def with_pairapp(&)
  agent = IdentityAppSpecAgent.new
  saved = {"HOME" => ENV["HOME"]?, "XDG_CONFIG_HOME" => ENV["XDG_CONFIG_HOME"]?,
           "BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?, "BURL_HOSTNAME" => ENV["BURL_HOSTNAME"]?}
  saved_identity = Burl::Attribution.identity
  saved_process = Burl::Attribution.process
  ENV["HOME"] = agent.dir
  ENV["XDG_CONFIG_HOME"] = File.join(agent.dir, "xdg")
  ENV["BURL_UI_SETTINGS"] = File.join(agent.dir, "settings.json")
  ENV["BURL_HOSTNAME"] = "pauls-mbp"
  store = Burl::Identity::Store.new(File.join(agent.dir, "config"), agent.socket)
  Burl::Attribution.identity = store
  Burl::Attribution.process = Burl::Attribution.person("ui")
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Welcome", body: "Start here.")
      db.save
      app = Burl::UI::App.new(notes, db)
      yield app, agent, store, db
    end
  ensure
    Burl::Attribution.identity = saved_identity
    Burl::Attribution.process = saved_process
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    agent.close
  end
end

# Home's root's statement for a host key: made now with `home`'s key in the agent.
private def pairapp_statement(store, home : Burl::Identity::Root, pair : Burl::Serve::HostKeyPair) : Burl::Serve::HostStatement::Held
  Burl::Serve::HostStatement::Held.new(home.fingerprint, Burl::Serve::HostStatement.make(store.signer(home), pair, Time.utc.to_unix))
end

# A serving home in its own notebook, with `home` as its root, which has
# signed its key unless `signed` is false.
private def with_pair_home(home : Burl::Identity::Root, receive : Bool = false,
                           gate : Burl::Serve::Gate = Burl::Serve::Gate.new, signed : Bool = true, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Home note", body: "on home")
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?, receive_enabled: receive,
      home_root: -> { home.as(Burl::Identity::Root?) })
    host.host_statement = pairapp_statement(Burl::Attribution.identity.not_nil!, home, host.host_key.pair) if signed
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, db
    ensure
      host.close
    end
  end
end

describe "Pair in the Serve panel (ID1-PAIR)" do
  it "asks with today's code, waits, and on Accept is linked and pulls by signature, its row trusted" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, home_db|
        # This notebook is a copy of home's, as one a person pairs from is: a link names the notebook
        # it was made in (ADR-0059), so a half made against another notebook would read as nothing here.
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pairapp_error.should be_nil
        app.pair_stage.should eq("waiting")
        # This machine's half is written at once: home reads as pending.
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::Pending)
        host.pair_requests.map(&.root.fingerprint).should eq([me.fingerprint])

        host.accept_pair!(host.pair_requests.first.id, store.signer(home))
        app.pairapp_wait_answer!
        app.pair_stage.should eq("ask")
        # The window pulls by itself. These two notebooks share no history, so
        # that pull stops, and the panel says so once.
        said = app.pairapp_message.not_nil!
        said.should start_with("Paired with nixos, but the first sync did not finish: no shared root")
        said.should end_with(". Pull to finish.")
        app.pairapp_pull_error.should be_nil
        Burl::Identity::Link.linked?(db.db, me.fingerprint, home.fingerprint).should be_true
        Burl::Identity::Link.linked?(home_db.db, home.fingerprint, me.fingerprint).should be_true

        # No code now: Pull signs, and home admits it -- but the pull goes no
        # further, so the row is not green (Paul: green only after a real
        # signed sync).
        app.pairapp_fields!(host.base_url, "")
        app.pull_check!
        # Admitted by signature: /roots answered, and the refusal is the
        # two scratch notebooks sharing no history, not a missing code.
        app.pairapp_pull_error.not_nil!.should start_with("Pull cannot join this notebook and theirs")
        host.signed_seen(me.fingerprint).should_not be_nil
        app.paired_computer(host.base_url, fresh: true).not_nil!.synced?.should be_false
      end
    end
  end

  it "asks at an address typed without http://" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        app.pairapp_fields!(host.base_url.lchop("http://"), gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pairapp_error.should be_nil
        app.pair_stage.should eq("waiting")
      end
    end
  end

  it "reads refused, and Cancel stops waiting with home still pending" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, home_db|
        # This notebook is a copy of home's, as one a person pairs from is: a link names the notebook
        # it was made in (ADR-0059), so a half made against another notebook would read as nothing here.
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        host.refuse_pair!(host.pair_requests.first.id)
        app.pairapp_wait_answer!
        app.pairapp_message.should eq("Pairing rejected.")

        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pair_stage.should eq("waiting")
        app.pair_cancel!
        app.pair_stage.should eq("ask")
        app.pairapp_message.not_nil!.should contain("pending")
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::Pending)
      end
    end
  end

  it "sends nothing with identity off here" do
    with_pairapp do |app, _agent, _store, _db|
      with_pair_home(Burl::Identity::Root.new("SHA256:x", Bytes.new(32), "nixos", ""), signed: false) do |host, gate, _home_db|
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        app.pairapp_error.should eq(Burl::UI::App::PAIR_NEEDS_IDENTITY)
        app.pair_stage.should eq("ask")
        host.pair_requests.should be_empty
      end
    end
  end
end

# Plan 2583 PF9 (REVIEW 2558 item 4, B; frames f3-desk-asker-check-typed-word,
# f3-desk-asker-sent-waiting, f3-desk-asker-words-differ): Pair asks for one
# of home's words before anything is sent.
describe "Pair asks for one of home's words first (PF9)" do
  it "asks for the word burl picked, with the field holding the keyboard, and sends nothing yet" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, _home_db|
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        app.pairapp_error.should be_nil
        app.pair_checking.not_nil!.fingerprint.should eq(home.fingerprint)
        app.pair_word_field.should_not be_nil
        app.pairapp_word_has_keyboard?.should be_true
        app.pairapp_focus.should eq("word")
        app.pair_cancellable?.should be_true
        app.pair_stage.should eq("ask")
        host.pair_requests.should be_empty
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::None)
      end
    end
  end

  it "does nothing on Continue until a word is typed, then sends on the right one" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        app.pair_continue!
        app.pair_checking.should_not be_nil
        host.pair_requests.should be_empty

        checking = app.pair_checking.not_nil!
        word = Burl::Identity::Words.list(checking.fingerprint).not_nil![checking.position]
        app.pair_word_field.not_nil!.set("  #{word.upcase} ")
        app.pair_continue!
        app.pair_stage.should eq("waiting")
        app.pair_checking.should be_nil
        app.pairapp_stop.should be_nil
        app.pairapp_focus.should eq("code")
        host.pair_requests.map(&.root.fingerprint).should eq([me.fingerprint])
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::Pending)
      end
    end
  end

  it "stops on a word that is not home's: nothing sent, nothing written, the code cleared" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, _home_db|
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        checking = app.pair_checking.not_nil!
        words = Burl::Identity::Words.list(checking.fingerprint).not_nil!
        # Another of home's own words: right home, wrong position.
        app.pair_check!(words[(checking.position + 1) % words.size])
        app.pairapp_stop.should eq({"Pairing stopped. Only the code was sent.",
                                    "The words at this address are not nixos's. Check the address on nixos's screen, then type its code again."})
        app.pairapp_code.should eq("")
        app.pair_checking.should be_nil
        app.pair_cancellable?.should be_false
        app.pair_stage.should eq("ask")
        host.pair_requests.should be_empty
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::None)

        # Pair again starts over, with no stop on screen.
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        app.pairapp_stop.should be_nil
        app.pair_checking.should_not be_nil
      end
    end
  end

  it "says the code is used up when another machine asked with it first" do
    with_pairapp do |app, agent, store, _db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      other = pairapp_key(agent, "pauls-pixel")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, _home_db|
        code = gate.code
        spec_pair_request(host.base_url, code, store.signer(other))
        app.pairapp_fields!(host.base_url, code)
        app.pair_start!
        pairapp_check!(app)
        app.pairapp_stop.should eq({"That code is used up. Type the one nixos shows now.", nil})
        app.pairapp_code.should eq("")
        app.pair_stage.should eq("ask")
        host.pair_requests.map(&.root.fingerprint).should eq([other.fingerprint])
      end
    end
  end

  it "Cancel during the check sends nothing and says nothing" do
    with_pairapp do |app, agent, store, _db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, _home_db|
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        app.pair_cancel!
        app.pair_checking.should be_nil
        app.pairapp_message.should be_nil
        app.pairapp_stop.should be_nil
        app.pairapp_focus.should eq("code")
        app.pair_cancellable?.should be_false
        host.pair_requests.should be_empty
      end
    end
  end
end

describe "Accept and Stop on home's Serve panel (ID1-PAIR)" do
  it "accepts with home's agent, and a stopped machine's signature is refused until Start" do
    with_pairapp do |app, agent, store, db|
      home = pairapp_key(agent, "nixos")
      phone = pairapp_key(agent, "pauls-pixel")
      store.update! { |c| c.global = home }
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?, home_root: -> { app.link_home },
        stopped: ->(fingerprint : String) { app.serve_stopped_list.stopped?(fingerprint, app.stop_notebook) })
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      app.pairapp_serve!(host)
      begin
        ticket = spec_pair_request(host.base_url, gate.code, store.signer(phone))
        app.pair_accept_first!
        app.pairapp_error.should be_nil
        Burl::Identity::Link.linked?(db.db, home.fingerprint, phone.fingerprint).should be_true
        app.link_machines.map(&.name).should eq(["pauls-pixel"])

        signed = Burl::Serve::Client::Signed.new(store.signer(phone), host.host_key.pair.fingerprint)
        Burl::Serve::Client.roots(host.base_url, signed).live.should_not be_empty
        app.pair_stop!(phone.fingerprint)
        expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(host.base_url, signed) }
        app.pair_start_machine!(phone.fingerprint)
        Burl::Serve::Client.roots(host.base_url, signed).live.should_not be_empty
        ticket.home.fingerprint.should eq(home.fingerprint)
      ensure
        app.pairapp_serve!(nil)
        host.close
      end
    end
  end

  it "stops and starts a machine in this notebook only, and reads a stop made before notebooks as stopped here" do
    with_pairapp do |app, _agent, _store, db|
      notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
      app.stop_notebook.should eq(notebook)
      list = app.serve_stopped_list

      app.pair_stop!("SHA256:phone")
      list.stopped?("SHA256:phone", notebook).should be_true
      list.stopped?("SHA256:phone", "another-notebook").should be_false
      # Kept per notebook, not in the old everywhere list.
      JSON.parse(File.read(list.path))["stopped"].as_a.should be_empty

      app.pair_start_machine!("SHA256:phone")
      list.stopped?("SHA256:phone", notebook).should be_false

      # A stop written before notebooks reads as stopped here, and Start here
      # leaves it stopped elsewhere.
      File.write(list.path, %({"version":1,"stopped":["SHA256:old"]}))
      list.stopped?("SHA256:old", app.stop_notebook).should be_true
      app.pair_start_machine!("SHA256:old")
      list.stopped?("SHA256:old", app.stop_notebook).should be_false
      list.stopped?("SHA256:old", "another-notebook").should be_true
    end
  end
end

# Types the word a person would read off home's screen for the home Pair met.
private def pairapp_check!(app) : Nil
  home = app.pair_checking.not_nil!
  app.pair_check!(Burl::Identity::Words.list(home.fingerprint).not_nil![home.position])
end

# Pairs `app` with home through the panel, as the first example does.
private def pairapp_pair!(app, store, me, home, host, gate) : Nil
  app.pairapp_fields!(host.base_url, gate.code)
  app.pair_start!
  pairapp_check!(app)
  host.accept_pair!(host.pair_requests.first.id, store.signer(home))
  app.pairapp_wait_answer!
  app.pairapp_message.not_nil!.should match(/\A(Pairing approved\.|Paired with )/)
end

private def pairapp_locked_key(agent : IdentityAppSpecAgent, name : String, passphrase : String) : Burl::Identity::Root
  path = File.join(agent.dir, ".ssh", "#{name}_ed25519")
  agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", passphrase, "-C", name, "-f", path])
  Burl::Identity::Root.from_pub("#{path}.pub", name).not_nil!
end

# PAIRCHECK (REVIEW 1685, Paul: A on C1 and C2). Home's request box shows the
# same two rows the phone shows, in the same order (c3), and an Accept whose
# key is locked says so first, then unlocks it with the passphrase (c5).
private def with_pair_request(&)
  with_pairapp do |app, agent, store, db|
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?, home_root: -> { app.link_home },
      stopped: ->(fingerprint : String) { app.serve_stopped_list.stopped?(fingerprint, app.stop_notebook) })
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    app.pairapp_serve!(host)
    begin
      yield app, agent, store, db, host, gate
    ensure
      app.pairapp_serve!(nil)
      host.close
    end
  end
end

describe "PAIRCHECK on home's Serve panel (REVIEW 1685)" do
  it "shows the phone's words, then this machine's: the two rows the phone shows (c3, C1 = A)" do
    with_pair_request do |app, agent, store, _db, host, gate|
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = home }
      phone = pairapp_key(agent, "pauls-pixel")
      spec_pair_request(host.base_url, gate.code, store.signer(phone))
      request = host.pair_requests.first
      app.pair_request_rows(request).should eq([
        {"THE PHONE", Burl::Identity::Words.for(phone.fingerprint).not_nil!},
        {"THIS MACHINE (nixos)", Burl::Identity::Words.for(home.fingerprint).not_nil!},
      ])
      Burl::UI::App::PAIR_RULE.should eq("Allow only if the phone shows the same two rows.")
      app.pair_key_locked?.should be_false
      # Plan 1509 IDLECPU: the next ask is the redraw deadline, so a key
      # that unlocks shows within one ask with nothing else moving.
      app.begin_redraw_due!
      app.pair_key_locked?
      ask = app.redraw_due_at.not_nil! - app.elapsed
      ask.should be > 0.0
      ask.should be <= 2.1
    end
  end

  it "says a locked key before Accept, and Accept… unlocks it with the passphrase, then accepts (c5, C2 = A)" do
    with_pair_request do |app, agent, store, db, host, gate|
      home = pairapp_locked_key(agent, "nixos", "correct horse")
      store.update! { |c| c.global = home }
      phone = pairapp_key(agent, "pauls-pixel")
      spec_pair_request(host.base_url, gate.code, store.signer(phone))
      request = host.pair_requests.first

      app.pair_key_locked?.should be_true
      Burl::UI::App::PAIR_LOCKED.should eq("To allow, burl signs with this machine’s key, which is locked.")

      app.pair_accept_unlocking!(request.id, "wrong")
      # ssh-add says nothing on a wrong passphrase (rc 1, no output); the
      # panel must still say what happened (real-display pass, 2026-11-23).
      app.pairapp_error.should eq("Passphrase rejected: it does not unlock nixos_ed25519.")
      Burl::Identity::Link.linked?(db.db, home.fingerprint, phone.fingerprint).should be_false
      host.pair_requests.size.should eq(1)

      app.pair_accept_unlocking!(request.id, "correct horse")
      app.pairapp_error.should be_nil
      Burl::Identity::Link.linked?(db.db, home.fingerprint, phone.fingerprint).should be_true
      Burl::Identity.held_keys(agent.socket).should contain(home.public_key)
    end
  end
end

describe "The trusted chip (ID1-PAIR; Paul: green only after a real signed sync)" do
  it "turns green when a signed send completes, for that address alone" do
    with_pairapp do |app, agent, store, _db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home, receive: true) do |host, gate, home_db|
        pairapp_pair!(app, store, me, home, host, gate)
        with_scratch_path do |path|
          # A copy of home, so the send has history in common with it.
          home_db.publish_snapshot_to(path)
          copy = Burl::Database.open(path)
          app.pairapp_open!(Burl::Notes.new(copy.db), copy)
          app.pairapp_fields!(host.base_url, "")
          app.send_check!
          app.pairapp_send_error.should be_nil
          # The check alone is no sync.
          app.paired_computer(host.base_url, fresh: true).should be_nil
          app.send_now!
          app.pairapp_finish_send!
          app.pairapp_send_failed.should be_nil
          app.paired_computer(host.base_url, fresh: true).not_nil!.synced?.should be_true
          # An advert at another address claiming the same host key is not it.
          app.paired_computer("http://192.168.1.40:7373", fresh: true).should be_nil
          copy.close
        end
      end
    end
  end

  it "stays amber when home refuses the signed send" do
    with_pairapp do |app, agent, store, _db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home, receive: false) do |host, gate, home_db|
        pairapp_pair!(app, store, me, home, host, gate)
        with_scratch_path do |path|
          home_db.publish_snapshot_to(path)
          copy = Burl::Database.open(path)
          app.pairapp_open!(Burl::Notes.new(copy.db), copy)
          app.pairapp_fields!(host.base_url, "")
          app.send_check!
          app.pairapp_send_error.should be_nil
          app.send_now!
          app.pairapp_finish_send!
          app.pairapp_send_failed.not_nil!.should contain("receiving is disabled")
          app.paired_computer(host.base_url, fresh: true).try(&.synced?).should_not be_true
          copy.close
        end
      end
    end
  end
end

private def with_scratch_path(&)
  path = File.tempname("burl-pairapp", ".burl")
  begin
    yield path
  ensure
    {path, "#{path}-wal", "#{path}-shm"}.each { |p| File.delete(p) if File.exists?(p) }
  end
end

class Burl::UI::App
  def pairapp_log!(io : IO) : Nil
    @refusal_log = io
  end
end

# Answers every request with 502 and no body, as a proxy might.
private def with_pairapp_bare_server(&)
  server = StandIn.on_channel { |context| context.response.status_code = 502 }
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}", "127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

# Plan 2542, WORDS: Pair shows the host's own sentence, with no "the host
# answered N:" before it; the status goes to the log line.
describe "What Pair says when home answers no (plan 2542, WORDS)" do
  it "shows a router notebook's not-showing sentence alone, the status in the log line only" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home, gate: Burl::Serve::Gate.new(on_demand: true)) do |host, _gate, _home_db|
        log = IO::Memory.new
        app.pairapp_log!(log)
        app.pairapp_fields!(host.base_url, "123456")
        app.pair_start!
        app.pairapp_error.should eq(host.not_showing_sentence)
        log.to_s.should contain("401")
      end
    end
  end

  it "shows the not-showing sentence when the showing ends before the word is typed" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = pairapp_key(agent, "nixos")
      gate = Burl::Serve::Gate.new(on_demand: true)
      with_pair_home(home, gate: gate) do |host, _gate, _home_db|
        app.pairapp_log!(IO::Memory.new)
        gate.show!
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        gate.hide!
        pairapp_check!(app)
        app.pairapp_error.should eq(host.not_showing_sentence)
        host.pair_requests.should be_empty
      end
    end
  end

  it "says a wrong code in plain words" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, _home_db|
        app.pairapp_log!(IO::Memory.new)
        app.pairapp_fields!(host.base_url, gate.code == "000000" ? "111111" : "000000")
        app.pair_start!
        app.pairapp_error.should eq(
          "That code is not the one #{host.base_url.sub("http://", "")} shows. Type the code it shows now.")
      end
    end
  end

  it "says Pairing stopped when the answer has no sentence" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      with_pairapp_bare_server do |url, host_port|
        log = IO::Memory.new
        app.pairapp_log!(log)
        app.pairapp_fields!(url, "123456")
        app.pair_start!
        app.pairapp_error.should eq("Pairing stopped. #{host_port} gave no reason.")
        log.to_s.should contain("502")
      end
    end
  end
end

# A home on loopback that proves its host key and answers `GET /pair` with
# its root (REVIEW 2611 N1). `checks` false answers as a home before the
# word check, with no "check"; `refuse_first` refuses the first request and
# takes the next. `new_key` false answers /host as an older build does,
# with no new key (plan 2622, HK6a). Counts the requests that reached it.
private class PairappStandInHome
  getter key = Burl::Serve::HostKey.generate
  getter posts = 0
  getter meets = 0

  @server : HTTP::Server

  def initialize(@root : Burl::Identity::Root, @checks : Bool = false, @refuse_first : Bool = false,
                 @new_key : Bool = true)
    @server = @new_key ? StandIn.on_channel(@key.pair) { |context| answer(context) } : StandIn.older { |context| answer(context) }
  end

  def listen(&)
    address = @server.bind_tcp("127.0.0.1", 0)
    spawn { @server.listen }
    Fiber.yield
    begin
      yield "http://127.0.0.1:#{address.port}"
    ensure
      @server.close
    end
  end

  private def answer(context : HTTP::Server::Context) : Nil
    if nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]?
      context.response.headers[Burl::Serve::Host::PROOF_HEADER] = @key.proof(nonce)
    end
    context.response.content_type = "application/json"
    case {context.request.method, context.request.path}
    when {"GET", "/host"}
      said = {"v" => 1, "key" => @key.hex, "name" => "nixos"}
      if @new_key
        said["host_public_key"] = Base64.strict_encode(@key.pair.public_key)
        nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]? || ""
        context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = @key.pair.sign_reply("GET", "/host", 200, nonce)
      end
      context.response.print(said.to_json)
    when {"GET", "/pair"}
      @meets += 1
      answer = {"fingerprint" => JSON::Any.new(@root.fingerprint), "public_key" => JSON::Any.new(Base64.strict_encode(@root.public_key)),
                "name" => JSON::Any.new(@root.name), "notebook" => JSON::Any.new("0123456789abcdef0123456789abcdef")}
      if @checks
        answer["check"] = JSON::Any.new(true)
        answer["ask"] = JSON::Any.new("token")
        sent = pairapp_statement(Burl::Attribution.identity.not_nil!, @root, @key.pair).sent
        answer["host_statement"] = JSON::Any.new({"made_at"   => JSON::Any.new(sent.made_at),
                                                  "signature" => JSON::Any.new(Base64.strict_encode(sent.signature))})
      end
      context.response.print(answer.to_json)
    when {"POST", "/pair"}
      @posts += 1
      if @refuse_first && @posts == 1
        context.response.status_code = 503
        context.response.content_type = "text/plain"
        context.response.print("busy")
        return
      end
      context.response.status_code = 202
      context.response.print({id: "1", poll: "p"}.to_json)
    when {"GET", "/pair/1"}
      context.response.print({status: "waiting"}.to_json)
    else
      context.response.status_code = 404
    end
  end
end

private def pairapp_pin : String?
  Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1")
end

describe "Pair keeps home's host key once a word of home's matches (REVIEW 2611 N1)" do
  it "keeps no host key while home's word is asked for" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      with_pair_home(pairapp_key(agent, "nixos")) do |host, gate, _home_db|
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        app.pair_checking.should_not be_nil
        pairapp_pin.should be_nil
      end
    end
  end

  it "keeps no host key after a word that is not home's" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      with_pair_home(pairapp_key(agent, "nixos")) do |host, gate, _home_db|
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        checking = app.pair_checking.not_nil!
        words = Burl::Identity::Words.list(checking.fingerprint).not_nil!
        app.pair_check!(words[(checking.position + 1) % words.size])
        app.pairapp_stop.not_nil![0].should eq("Pairing stopped. Only the code was sent.")
        host.pair_requests.should be_empty
        pairapp_pin.should be_nil
      end
    end
  end

  it "keeps the host key that answered once the word matches, and then asks" do
    with_pairapp do |app, agent, store, db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      with_pair_home(pairapp_key(agent, "nixos")) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pair_stage.should eq("waiting")
        host.pair_requests.size.should eq(1)
        pairapp_pin.should eq(host.host_key.pair.fingerprint)
      end
    end
  end

  it "keeps the host key at once, and sends nothing, for a home with no words to check" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = PairappStandInHome.new(pairapp_key(agent, "nixos"))
      home.listen do |url|
        app.pairapp_fields!(url, "000000")
        app.pair_start!
        app.pairapp_error.should eq(Burl::Serve::Host::PAIR_HEADLESS)
        app.pair_checking.should be_nil
        pairapp_pin.should eq(Burl::Serve::HostKey.fingerprint_of(home.key.key))
      end
    end
  end

  it "keeps the same host key when a request that failed is asked again with Pair" do
    with_pairapp do |app, agent, store, db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = PairappStandInHome.new(pairapp_key(agent, "nixos"), checks: true, refuse_first: true)
      db.db.exec("UPDATE notebook_identity SET id = ?", "0123456789abcdef0123456789abcdef")
      home.listen do |url|
        app.pairapp_log!(IO::Memory.new)
        app.pairapp_fields!(url, "000000")
        app.pair_start!
        pairapp_check!(app)
        app.pairapp_error.should_not be_nil
        app.pair_word_field.should be_nil
        pinned = Burl::Serve::HostKey.fingerprint_of(home.key.key)
        pairapp_pin.should eq(pinned)

        app.pair_start!
        pairapp_check!(app)
        app.pairapp_error.should be_nil
        app.pair_stage.should eq("waiting")
        home.posts.should eq(2)
        pairapp_pin.should eq(pinned)
      end
    end
  end
end

describe "Pair checks home's statement for the host key that answered (plan 2622, HK2)" do
  it "keeps the host key and asks, once the word matches, at a home whose statement checks" do
    with_pairapp do |app, agent, store, db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        host.host_statement = pairapp_statement(store, home, host.host_key.pair)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pair_stage.should eq("waiting")
        host.pair_requests.size.should eq(1)
        pairapp_pin.should eq(host.host_key.pair.fingerprint)
      end
    end
  end

  it "stops, keeps no host key and asks nothing, when home's statement names another host key" do
    with_pairapp do |app, agent, store, db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        host.host_statement = pairapp_statement(store, home, Burl::Serve::HostKeyPair.generate)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pairapp_stop.should eq({Burl::Serve::Client.statement_refused(home.name), nil})
        host.pair_requests.should be_empty
        pairapp_pin.should be_nil
      end
    end
  end
end

class Burl::UI::App
  def hk4app_pull_check! : Nil
    pull_check!
  end

  def hk4app_pull_verdict : String?
    @pull_verdict
  end
end

# A home as an older build serves it: it has no channel, so Pull stops
# before /host, where it would prove `key`, is asked.
private def hk4app_older_home(key : Burl::Serve::HostKey, notebook : String, &)
  server = StandIn.older do |context|
    request = context.request
    if nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?
      context.response.headers[Burl::Serve::Host::PROOF_HEADER] = key.proof(nonce)
    end
    case request.path
    when Burl::Serve::Host::SIGNED_NONCE_ROUTE
      context.response.print Random::Secure.hex(16)
    when "/host"
      context.response.content_type = "application/json"
      context.response.print({"v" => 1, "key" => key.hex, "name" => "nixos", "notebook" => notebook}.to_json)
    else
      context.response.status_code = 404
    end
  end
  bound = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{bound.port}"
  ensure
    server.close
  end
end

describe "Pull at a home's new key (plan 2622, HK4)" do
  it "shows the new-key line when it learns the key of a home it pinned before" do
    with_pairapp do |app, agent, _store, _db|
      with_pair_home(pairapp_key(agent, "nixos")) do |host, gate, _home_db|
        name = Burl::Serve::Client.identify(host.base_url, gate.code).name || fail "no home name"
        Burl::Serve::KnownHosts.check!(host.base_url, host.host_key.pair.fingerprint)
        File.delete?(Burl::Serve::KnownHostKeys.path)
        app.pairapp_fields!(host.base_url, gate.code)
        app.hk4app_pull_check!
        app.hk4app_pull_verdict.should eq(Burl::Serve::Client.new_key_line(name))
      end
    end
  end

  it "stops a paired Pull with the update sentence at a home that offers no new key" do
    with_pairapp do |app, agent, store, _db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        pairapp_pair!(app, store, me, home, host, gate)
        File.delete?(Burl::Serve::KnownHostKeys.path)
        hk4app_older_home(host.host_key, Burl::Identity::Link.notebook_of(home_db.db).not_nil!) do |older|
          app.pairapp_fields!(older, "")
          app.hk4app_pull_check!
          app.pairapp_pull_error.should eq(Burl::Serve::Client.sync_needs_update("127.0.0.1"))
        end
      end
    end
  end

  it "signs nothing for a home whose key is ended in this file, the key line loses its root, and a second Pull still asks for a code" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        # One notebook on both machines, so the halves the pairing signed hold in this file.
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        pairapp_pair!(app, store, me, home, host, gate)
        Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").not_nil!.root.should eq(home.fingerprint)
        app.serve_credential(host.base_url, "").should be_a(Burl::Serve::Client::Signed)
        notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
        ended = store.signer(me).sign(Burl::Identity::Link.revocation_statement(notebook, me.fingerprint, home.fingerprint))
        Burl::WriteTransaction.open(db.db) do |conn|
          Burl::Identity::Link.store_revocation!(conn, me.fingerprint, home.fingerprint, ended)
        end
        Burl::Identity::Link.revoked?(db.db, home.fingerprint).should be_true
        app.serve_credential(host.base_url, "").should be_nil
        Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").not_nil!.root.should be_nil
        Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").not_nil!.ended.should eq(home.fingerprint)
        app.serve_credential(host.base_url, "").should be_nil
      end
    end
  end
end

# Both halves of a link between `me` and `other` in this file, as two
# pairings would leave them.
private def hk4app_link!(db : Burl::Database, store : Burl::Identity::Store, me : Burl::Identity::Root,
                         other : Burl::Identity::Root) : Nil
  Burl::Identity::Link.sign_half!(db.db, store.signer(me), other.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, store.signer(other), me.fingerprint)
end

# Plan 2622, HK6a: a computer that has not updated offers no new key at
# /host. Pair stops there before it asks, pinned or not (question 4); Pull
# and Send by code stop at one met for the first time (Paul, question 2;
# R1, R3). Frames F1 to F3 on FRAMES -- HK6.
describe "Pair at a computer whose key is not signed (plan 2622, CH6)" do
  it "stops before it asks for a word: nothing pinned, written or sent, and the code cleared" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home, signed: false) do |host, gate, _home_db|
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        app.pairapp_stop.should eq({"Pairing stopped. Only the code was sent.",
                                    "nixos has not signed its key. Sign its key on nixos, then pair again."})
        app.pairapp_error.should be_nil
        app.pairapp_code.should eq("")
        app.pair_checking.should be_nil
        app.pair_stage.should eq("ask")
        host.pair_requests.should be_empty
        pairapp_pin.should be_nil
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::None)
      end
    end
  end
end

describe "Pair, Pull and Send at a computer that has not updated (plan 2622, HK6a)" do
  it "stops Pair before it asks: nothing pinned, written or sent, and the code cleared" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      nixos = pairapp_key(agent, "nixos")
      home = PairappStandInHome.new(nixos, checks: true, new_key: false)
      home.listen do |url|
        app.pairapp_fields!(url, "000000")
        app.pair_start!
        app.pairapp_stop.should eq({"Pairing stopped. Nothing was sent.", "Update burl on 127.0.0.1, then pair again."})
        app.pairapp_error.should be_nil
        app.pairapp_code.should eq("")
        app.pair_checking.should be_nil
        app.pair_stage.should eq("ask")
        home.meets.should eq(0)
        home.posts.should eq(0)
        pairapp_pin.should be_nil
        Burl::Identity::Link.state(db.db, me.fingerprint, nixos.fingerprint).should eq(Burl::Identity::Link::State::None)
      end
    end
  end

  it "says the code went out when it is behind a web server, and only then" do
    with_pairapp do |app, _, _, _|
      app.pairapp_older!("nixos", "https://notes.example.com")
      app.pairapp_stop.should eq({"Pairing stopped. Only the code was sent.", "Update burl on nixos, then pair again."})
      app.pairapp_older!("nixos", "http://192.0.2.14:7373")
      app.pairapp_stop.should eq({"Pairing stopped. Nothing was sent.", "Update burl on nixos, then pair again."})
    end
  end

  it "stops Pair the same at a computer pinned before, and keeps the pin" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = PairappStandInHome.new(pairapp_key(agent, "nixos"), checks: true, new_key: false)
      home.listen do |url|
        pinned = Burl::Serve::HostKey.fingerprint_of(home.key.key)
        Burl::Serve::KnownHosts.check!(url, pinned)
        app.pairapp_fields!(url, "000000")
        app.pair_start!
        app.pairapp_stop.should eq({"Pairing stopped. Nothing was sent.", "Update burl on 127.0.0.1, then pair again."})
        home.meets.should eq(0)
        home.posts.should eq(0)
        pairapp_pin.should eq(pinned)
      end
    end
  end

  it "stops a Pull by code at a computer never met, with nothing pinned" do
    with_pairapp do |app, _agent, _store, _db|
      key = Burl::Serve::HostKey.generate
      hk4app_older_home(key, "0123456789abcdef0123456789abcdef") do |older|
        app.pairapp_fields!(older, "123456")
        app.hk4app_pull_check!
        app.pairapp_pull_error.should eq("Update burl on 127.0.0.1, then pull again.")
        app.pairapp_pull_stage.should eq("ask")
        pairapp_pin.should be_nil
      end
    end
  end

  it "stops a Send by code at a computer never met, with nothing pinned" do
    with_pairapp do |app, _agent, _store, _db|
      key = Burl::Serve::HostKey.generate
      hk4app_older_home(key, "0123456789abcdef0123456789abcdef") do |older|
        app.pairapp_fields!(older, "123456")
        app.send_check!
        app.pairapp_send_error.should eq("Update burl on 127.0.0.1, then send again.")
        pairapp_pin.should be_nil
      end
    end
  end
end

describe "a paired Pull at a home it has no key line for (plan 2622, HK4, line 454)" do
  it "is vouched for only by the machines linked with this file both ways whose keys are not ended" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      laptop = pairapp_key(agent, "laptop")
      ended = pairapp_key(agent, "old-desk")
      one_half = pairapp_key(agent, "tablet")
      person = pairapp_key(agent, "pat")
      Burl::WriteTransaction.open(db.db) do |conn|
        [me, home, laptop, ended, one_half, person].each { |root| Burl::Identity.record_root!(conn, root) }
      end
      [home, laptop, ended].each { |root| hk4app_link!(db, store, me, root) }
      Burl::Identity::Link.sign_half!(db.db, store.signer(me), one_half.fingerprint)
      Burl::Identity::Link.revoke_key!(db.db, store.signer(me), ended.fingerprint)
      Burl::Identity::Trust.record!(db.db, store.signer(me), person.fingerprint, "trusted")
      url = "http://192.0.2.7:7373"
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(url, key.fingerprint)
      # An old key alone is not signed for: that computer is met by code.
      app.pair_signed_credential(url).should be_nil
      credential = Burl::Serve::Client::Signed.new(store.signer(me), key.fingerprint)
      roots = app.pair_line_roots(url, credential)
      roots.map(&.fingerprint).sort.should eq([home.fingerprint, laptop.fingerprint].sort)
      app.pair_line_roots(url, "a typed code").should be_empty
      {person, ended, one_half}.each do |root|
        statement = Burl::Serve::HostStatement.make(store.signer(root), key.pair, 1_800_000_000_i64)
        met = Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos", nil, key.pair.public_key, statement)
        Burl::Serve::KnownHostKeys.meet!(url, met, roots).should eq(Burl::Serve::KnownHostKeys::Meeting::OldKeyOnly)
        Burl::Serve::KnownHostKeys.entry_for("192.0.2.7").should be_nil
      end
      statement = Burl::Serve::HostStatement.make(store.signer(home), key.pair, 1_800_000_000_i64)
      met = Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos", nil, key.pair.public_key, statement)
      Burl::Serve::KnownHostKeys.meet!(url, met, roots).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7").not_nil!.root.should eq(home.fingerprint)
    end
  end

  # One computer may serve notebooks of two owners, and has one key line.
  it "is vouched for by the line's owner only while this file is linked with it" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home, other = pairapp_key(agent, "nixos"), pairapp_key(agent, "studio")
      Burl::WriteTransaction.open(db.db) do |conn|
        [me, home, other].each { |root| Burl::Identity.record_root!(conn, root) }
      end
      hk4app_link!(db, store, me, home)
      url = "http://192.0.2.7:7373"
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(url, key.fingerprint)
      statement = Burl::Serve::HostStatement.make(store.signer(other), key.pair, 1_800_000_000_i64)
      met = Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos", nil, key.pair.public_key, statement)
      Burl::Serve::KnownHostKeys.meet!(url, met, [other]).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      credential = app.pair_signed_credential(url).not_nil!
      app.pair_line_roots(url, credential).map(&.fingerprint).should eq([home.fingerprint])
      app.pair_line_roots(url, "a typed code").map(&.fingerprint).should eq([other.fingerprint])
      hk4app_link!(db, store, me, other)
      app.pair_line_roots(url, credential).map(&.fingerprint).should eq([other.fingerprint])
    end
  end

  it "keeps home's new key under home's root once home's statement names it, and shows the new-key line" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        pairapp_pair!(app, store, me, home, host, gate)
        name = Burl::Serve::Client.identify(host.base_url, gate.code).name || fail "no home name"
        File.delete(Burl::Serve::KnownHostKeys.path)
        app.pairapp_fields!(host.base_url, "")
        app.hk4app_pull_check!
        app.hk4app_pull_verdict.should eq(Burl::Serve::Client.new_key_line(name))
        entry = Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").not_nil!
        entry.root.should eq(home.fingerprint)
        entry.fingerprint.should eq(host.host_key.pair.fingerprint)
      end
    end
  end

  it "stops Pull and Send at a home whose key is not signed, and keeps nothing" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        pairapp_pair!(app, store, me, home, host, gate)
        name = Burl::Serve::Client.identify(host.base_url, gate.code).name || fail "no home name"
        File.delete(Burl::Serve::KnownHostKeys.path)
        host.host_statement = nil
        stop = "#{name} has not signed its key. Sign its key on #{name}, then sync again. Nothing was sent or fetched."
        app.pairapp_fields!(host.base_url, "")
        app.hk4app_pull_check!
        app.pairapp_pull_error.should eq(stop)
        app.pairapp_fields!(host.base_url, "")
        app.send_check!
        app.pairapp_send_error.should eq(stop)
        Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").should be_nil
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1").should eq(host.host_key.pair.fingerprint)
      end
    end
  end

  it "keeps home's new key with no root when the code is typed, as for any first meeting by code" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        pairapp_pair!(app, store, me, home, host, gate)
        name = Burl::Serve::Client.identify(host.base_url, gate.code).name || fail "no home name"
        File.delete(Burl::Serve::KnownHostKeys.path)
        app.pairapp_fields!(host.base_url, gate.code)
        app.hk4app_pull_check!
        app.hk4app_pull_verdict.should eq(Burl::Serve::Client.new_key_line(name))
        entry = Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").not_nil!
        entry.root.should be_nil
        entry.fingerprint.should eq(host.host_key.pair.fingerprint)
      end
    end
  end
end

class Burl::UI::App
  def pairapp_jobs=(jobs : Jobs) : Nil
    @jobs = jobs
  end
end

# A serving home in the app's own notebook, with a request from `phone`
# waiting for Accept.
private def with_pairapp_request(app, store, db, phone : Burl::Identity::Root, &)
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?, home_root: -> { app.link_home })
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  app.pairapp_serve!(host)
  begin
    spec_pair_request(host.base_url, gate.code, store.signer(phone))
    yield host
  ensure
    app.pairapp_serve!(nil)
    host.close
  end
end

# Plan 2622, SIGNBTN: the Serve panel's Sign button signs home's statement
# for this computer's key as a job. 2731: "An Accept that arrives meanwhile
# signs its half as today, and does not sign a second statement."
describe "Accept beside the Sign button's signing (plan 2622, SIGNBTN)" do
  it "an Accept while the button's signing runs signs its half and no statement" do
    with_pairapp do |app, agent, store, db|
      home = pairapp_key(agent, "nixos")
      phone = pairapp_key(agent, "pauls-pixel")
      store.update! { |c| c.global = home }
      held = SpecHeldJobs.new
      app.pairapp_jobs = Burl::UI::Jobs.new(held.launcher)
      with_pairapp_request(app, store, db, phone) do |host|
        app.sign_key!
        held.bodies.size.should eq(1)
        app.pair_accept_first!
        app.pairapp_error.should be_nil
        Burl::Identity::Link.linked?(db.db, home.fingerprint, phone.fingerprint).should be_true
        host.host_statement.should be_nil
        Burl::Serve::HostStatement.stored(home, host.host_key.pair).should be_nil
      end
    end
  end

  it "an Accept with no signing running signs a statement as before, and the line and button leave the panel" do
    with_pairapp do |app, agent, store, db|
      home = pairapp_key(agent, "nixos")
      phone = pairapp_key(agent, "pauls-pixel")
      store.update! { |c| c.global = home }
      with_pairapp_request(app, store, db, phone) do |host|
        app.sign_key_view(host).not_nil!.line.should eq(Burl::UI::App::SIGN_KEY_NOT_SIGNED)
        app.pair_accept_first!
        app.pairapp_error.should be_nil
        kept = host.host_statement.not_nil!
        kept.root.should eq(home.fingerprint)
        Burl::Serve::HostStatement.stored(home, host.host_key.pair).should eq(kept.sent)
        app.sign_key_view(host).should be_nil
      end
    end
  end
end

# Plan 2622, HK6b (FRAMES -- HK6, F4; Paul, question 4): home accepted, but
# the statement in its answer does not name the host key that answered, or
# is older than the one GET /pair sent. The wait ends at once with the stop,
# where it used to run to "Pairing expired.". This machine keeps its own
# half, so home reads as pending here; home's half is not written.
private PAIRAPP_NOT_KEPT = {"Pairing stopped. Nothing was kept here.",
                            "nixos approved it, but the machine at this address is not one nixos signed for."}

# A home on loopback whose /host offers its new key, that asks for a word,
# takes the request, and answers its poll as accepted, with a statement that
# checks and a half that is no signature at all.
private class PairappPollHome
  getter key = Burl::Serve::HostKey.generate

  @server : HTTP::Server

  def initialize(@root : Burl::Identity::Root)
    @server = StandIn.on_channel(@key.pair) { |context| answer(context) }
  end

  def listen(&)
    address = @server.bind_tcp("127.0.0.1", 0)
    spawn { @server.listen }
    Fiber.yield
    begin
      yield "http://127.0.0.1:#{address.port}"
    ensure
      @server.close
    end
  end

  private def answer(context : HTTP::Server::Context) : Nil
    nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]?
    context.response.headers[Burl::Serve::Host::PROOF_HEADER] = @key.proof(nonce) if nonce
    context.response.content_type = "application/json"
    case {context.request.method, context.request.path}
    when {"GET", "/host"}
      context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = @key.pair.sign_reply("GET", "/host", 200, nonce || "")
      context.response.print({v: 1, key: @key.hex, host_public_key: Base64.strict_encode(@key.pair.public_key), name: "nixos"}.to_json)
    when {"GET", "/pair"}
      context.response.print({fingerprint: @root.fingerprint, public_key: Base64.strict_encode(@root.public_key),
                              name: @root.name, notebook: "0123456789abcdef0123456789abcdef", check: true, ask: "token",
                              host_statement: statement}.to_json)
    when {"POST", "/pair"}
      context.response.status_code = 202
      context.response.print({id: "1", poll: "p"}.to_json)
    when {"GET", "/pair/1"}
      context.response.print({status: "accepted", half: "AAAA", home: {host_statement: statement}}.to_json)
    else
      context.response.status_code = 404
    end
  end

  private getter statement : {made_at: Int64, signature: String} do
    sent = pairapp_statement(Burl::Attribution.identity.not_nil!, @root, @key.pair).sent
    {made_at: sent.made_at, signature: Base64.strict_encode(sent.signature)}
  end
end

describe "Pair when home's accepted answer carries a statement that does not check (plan 2622, HK6b)" do
  it "ends the wait at once with the stop when the statement names another key, and writes no home half" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pair_stage.should eq("waiting")
        # Home's root signs for another key pair; Accept keeps the statement it holds.
        host.host_statement = pairapp_statement(store, home, Burl::Serve::HostKeyPair.generate)
        host.accept_pair!(host.pair_requests.first.id, store.signer(home))
        app.pairapp_wait_answer!
        app.pairapp_stop.should eq(PAIRAPP_NOT_KEPT)
        app.pairapp_message.should be_nil
        app.pairapp_error.should be_nil
        app.pair_stage.should eq("ask")
        app.pairapp_code.should eq("")
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::Pending)
      end
    end
  end

  it "ends the same when the statement is older than the one GET /pair sent" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      store.update! { |c| c.global = me }
      home = pairapp_key(agent, "nixos")
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        host.host_statement = pairapp_statement(store, home, host.host_key.pair)
        app.pairapp_fields!(host.base_url, gate.code)
        app.pair_start!
        pairapp_check!(app)
        app.pair_stage.should eq("waiting")
        older = Burl::Serve::HostStatement.make(store.signer(home), host.host_key.pair, Time.utc.to_unix - 3600)
        host.host_statement = Burl::Serve::HostStatement::Held.new(home.fingerprint, older)
        host.accept_pair!(host.pair_requests.first.id, store.signer(home))
        app.pairapp_wait_answer!
        app.pairapp_stop.should eq(PAIRAPP_NOT_KEPT)
        Burl::Identity::Link.state(db.db, me.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::Pending)
      end
    end
  end

  it "keeps waiting through a poll that fails for any other reason" do
    with_pairapp do |app, agent, store, _db|
      store.update! { |c| c.global = pairapp_key(agent, "pauls-mbp") }
      home = PairappPollHome.new(pairapp_key(agent, "nixos"))
      home.listen do |url|
        app.pairapp_fields!(url, "000000")
        app.pair_start!
        pairapp_check!(app)
        app.pair_stage.should eq("waiting")
        sleep 3.seconds
        app.update_pair!
        app.pair_stage.should eq("waiting")
        app.pairapp_stop.should be_nil
        app.pairapp_message.should be_nil
        app.pair_cancel!
      end
    end
  end
end

describe "Pull and Send where the paired computer's key differs, or a web server is in front (plan 2622, CH7 and CH8)" do
  it "names the file and the line where the computer is not paired" do
    with_pairapp do |app, _agent, _store, _db|
      Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKeyPair.generate.fingerprint)
      with_test_db do |home_db|
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home_db, gate, log: nil)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          app.pairapp_fields!(host.base_url, gate.code)
          app.pull_check!
          app.pairapp_pull_error.to_s.should contain("remove the 127.0.0.1 line from #{Burl::Serve::KnownHosts.path}")
        ensure
          host.close
        end
      end
    end
  end

  it "leaves the code out of the warning where a pairing signs" do
    with_pairapp do |app, agent, store, db|
      me = pairapp_key(agent, "pauls-mbp")
      home = pairapp_key(agent, "nixos")
      store.update! { |c| c.global = me }
      with_pair_home(home) do |host, gate, home_db|
        db.db.exec("UPDATE notebook_identity SET id = ?", Burl::Identity::Link.notebook_of(home_db.db).not_nil!)
        pairapp_pair!(app, store, me, home, host, gate)
        app.pairapp_fields!("https://127.0.0.1", "")
        app.web_server_warning.should eq("The web server at 127.0.0.1 can read and change what passes.")
        app.pairapp_fields!("https://127.0.0.1", "482913")
        app.web_server_warning.should eq("The web server at 127.0.0.1 can read and change what passes, the code included.")
      end
    end
  end
end

describe "an Accept whose link is written and whose save is then refused" do
  it "answers the request as accepted, with no failure on the panel" do
    with_pairapp do |app, agent, store, db|
      home = pairapp_key(agent, "nixos")
      phone = pairapp_key(agent, "pauls-pixel")
      store.update! { |c| c.global = home }
      with_pairapp_request(app, store, db, phone) do |host|
        wc_holding_read(db) { app.pair_accept_first! }
        app.pairapp_error.should be_nil
        host.pair_requests.should be_empty
        Burl::Identity::Link.linked?(db.db, home.fingerprint, phone.fingerprint).should be_true
        app.link_machines.map(&.name).should eq(["pauls-pixel"])
        app.spec_save_owed?.should be_true
      end
    end
  end
end

describe "an Accept on home's Serve panel" do
  it "decides again whose shaders draw: the accepted machine is linked now" do
    with_pairapp do |app, agent, store, db|
      home = pairapp_key(agent, "nixos")
      phone = pairapp_key(agent, "pauls-pixel")
      store.update! { |c| c.global = home }
      with_pairapp_request(app, store, db, phone) do |_host|
        before = app.spec_redecided
        app.pair_accept_first!
        app.pairapp_error.should be_nil
        (app.spec_redecided - before).should be > 0
      end
    end
  end
end

describe "an Accept whose file went away before the save" do
  it "raises, and decides again whose shaders draw" do
    with_pairapp do |app, agent, store, db|
      home = pairapp_key(agent, "nixos")
      phone = pairapp_key(agent, "pauls-pixel")
      store.update! { |c| c.global = home }
      with_pairapp_request(app, store, db, phone) do |_host|
        before = app.spec_redecided
        with_file_gone_at_save(db.path) do
          expect_raises(Burl::PathEmptyRefused) { app.pair_accept_first! }
        end
        (app.spec_redecided - before).should be > 0
      end
    end
  end
end
