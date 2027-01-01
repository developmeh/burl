require "./spec_helper"
require "./support/before_save"
require "../src/burl_ui/*"
require "./support/write_causes"
# `IdentityAppSpecAgent`, a real OpenSSH agent in a scratch HOME.
require "./identity_app_spec"

# Plan 411, PAIR-PERSON (REVIEW 2187, frames trust-p2 to trust-p4): adding
# a person by pairing, through the app's own verbs, against a real
# `Serve::Host` on loopback and a real ssh-agent. One app at a time: the
# typing side (P3, P4) against a host as lenovo, then the showing side
# (P2) with dana-mbp's requests sent by `Serve::Client`.

class Burl::UI::App
  def ppapp_serve!(host : Burl::Serve::Host?) : Nil
    @serve_host = host
  end

  # Show a code's own host listens on loopback in a spec, never on the
  # network, at a port the system picks.
  def person_listen_at : {String, Int32}
    {"127.0.0.1", 0}
  end

  # What Serve holds: its host, the LAN box, and its start error.
  def ppapp_serve_state : {Burl::Serve::Host?, Bool, String?}
    {@serve_host, @serve_lan, @serve_error}
  end

  def ppapp_person_host : Burl::Serve::Host?
    @person_host
  end

  # P3 filled in: the address typed, the code typed.
  def ppapp_type!(url : String, code : String) : Nil
    trust_pair_type!
    @person_addr_field.set(url)
    @person_code_field.set(code)
  end

  # P3 with the one row the network lists picked: a burl showing a code at
  # `url`, whose row shows `key`.
  def ppapp_pick!(url : String, key : String?, code : String) : Nil
    at = URI.parse(url)
    row = Burl::Discovery::Listing::Row.new("nixos", "nixos", at.host.not_nil!, at.port.not_nil!.to_u16,
      Burl::Discovery::Listing::Sources::Lan, nil, pairing: true, new_fingerprint: key)
    trust_pair_type!
    use_discovery_source!(Burl::Discovery::FakeListing.new(Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Listed, [row], taken_at: Time.utc)))
    person_pick_row!(0)
    @person_code_field.set(code)
  end

  def ppapp_error : String?
    @person_error
  end

  def ppapp_card_error : String?
    @person_card_error
  end

  def ppapp_wait_status!(want : String) : Nil
    deadline = Time.instant + 10.seconds
    until person_status == want
      raise "the poll never read #{want} (#{person_status})" if Time.instant > deadline
      sleep 20.milliseconds
      update_person_pair!
    end
  end
end

private def ppapp_key(agent : IdentityAppSpecAgent, name : String, add : Bool = true) : Burl::Identity::Root
  path = File.join(agent.dir, ".ssh", "#{name}_ed25519")
  # A locked key has a passphrase and is not in ssh-agent: with no
  # passphrase burl would sign from the file itself, which is not locked.
  agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", add ? "" : "correct horse", "-C", name, "-f", path])
  agent.ssh("ssh-add", [path]) if add
  Burl::Identity::Root.from_pub("#{path}.pub", name).not_nil!
end

# One app, its notebook, a scratch HOME and config, and the agent.
private def with_ppapp(&)
  agent = IdentityAppSpecAgent.new
  saved = {"HOME" => ENV["HOME"]?, "XDG_CONFIG_HOME" => ENV["XDG_CONFIG_HOME"]?,
           "BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?, "BURL_HOSTNAME" => ENV["BURL_HOSTNAME"]?}
  saved_identity = Burl::Attribution.identity
  saved_process = Burl::Attribution.process
  ENV["HOME"] = agent.dir
  ENV["XDG_CONFIG_HOME"] = File.join(agent.dir, "xdg")
  ENV["BURL_UI_SETTINGS"] = File.join(agent.dir, "settings.json")
  ENV["BURL_HOSTNAME"] = "dana-mbp"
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

# A burl showing a code to add a person, in its own notebook, as `home`.
private def with_showing(home : Burl::Identity::Root, db : Burl::Database? = nil, showing : Bool = true, &)
  with_test_db do |own|
    served = db || own
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(served, gate, log: nil, home_root: -> { home.as(Burl::Identity::Root?) })
    host.bind("127.0.0.1", 0)
    host.person_pairing = showing
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, served
    ensure
      host.close
    end
  end
end

private def ppapp_records(db : Burl::Database) : Array({String, String, String})
  db.db.query_all("SELECT signer_fingerprint, subject_fingerprint, level FROM trust_records ORDER BY rowid",
    as: {String, String, String})
end

private def ppapp_halves(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
end

describe "Add a person by pairing, the typing side (PAIR-PERSON P3, P4)" do
  it "says what a web server can read as soon as an https address is typed, and at no other address" do
    with_ppapp do |app, _, _, _|
      app.ppapp_type!("https://burl.example.com", "")
      app.person_server_warning.should eq("The web server at burl.example.com can read and change what passes, the code included. " \
                                          "burl cannot check the computer behind it.")
      {"", "https:/", "http://burl.example.com", "burl.example.com"}.each do |other|
        app.ppapp_type!(other, "482913")
        app.person_server_warning.should be_nil
      end
    end
  end

  it "asks a web server at its own port, and a burl at 7373 when none is typed" do
    with_ppapp do |app, _, _, _|
      {"https://burl.example.com"      => "https://burl.example.com",
       "https://burl.example.com:8443" => "https://burl.example.com:8443",
       "192.168.1.40"                  => "http://192.168.1.40:7373",
       "http://192.168.1.40"           => "http://192.168.1.40:7373"}.each do |typed, asked|
        app.ppapp_type!(typed, "482913")
        app.person_target.not_nil![0].should eq(asked)
      end
    end
  end

  it "pairs by the code, shows lenovo's root, and each Allow writes that side's record only" do
    with_ppapp do |app, agent, store, db|
      dana = ppapp_key(agent, "dana-mbp")
      lenovo = ppapp_key(agent, "lenovo")
      store.update! { |c| c.global = dana }
      with_showing(lenovo) do |host, gate, home_db|
        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        app.ppapp_error.should be_nil
        app.person_stage.typer?.should be_true
        # P4's rows are lenovo's root and this machine's; P2's are the same two.
        app.person_ticket.not_nil!.home.fingerprint.should eq(lenovo.fingerprint)
        request = host.person_requests.first
        request.root.fingerprint.should eq(dana.fingerprint)

        host.allow_person!(request.id, store.signer(lenovo), "trusted")
        # Nothing picked: P4 starts on Verified.
        app.person_typer_allow!
        app.ppapp_error.should be_nil
        app.ppapp_wait_status!("accepted")
        host.person_requests.first.asker_allowed?.should be_true

        ppapp_records(db).should eq([{dana.fingerprint, lenovo.fingerprint, "verified"}])
        ppapp_records(home_db).should eq([{lenovo.fingerprint, dana.fingerprint, "trusted"}])
        ppapp_halves(db).should eq(0)
        ppapp_halves(home_db).should eq(0)
      end
    end
  end

  # As Pull and Send do with a listed row.
  it "stops when the computer at the picked row's address proves another key than the row's, asking it nothing" do
    with_ppapp do |app, agent, store, _db|
      dana = ppapp_key(agent, "dana-mbp")
      lenovo = ppapp_key(agent, "lenovo")
      store.update! { |c| c.global = dana }
      with_showing(lenovo) do |host, _gate, _|
        app.ppapp_pick!(host.base_url, Burl::Serve::HostKeyPair.generate.fingerprint, host.person_code.not_nil!)
        app.person_pair!
        app.ppapp_error.should eq("#{host.base_url} is not nixos. Nothing was sent.")
        app.person_stage.type?.should be_true
        host.person_requests.should be_empty

        # The same address typed is the listed row's too.
        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        app.ppapp_error.should eq("#{host.base_url} is not nixos. Nothing was sent.")
        host.person_requests.should be_empty
      end
    end
  end

  it "goes on when it proves the row's key, and when the row shows none" do
    with_ppapp do |app, agent, store, _db|
      dana = ppapp_key(agent, "dana-mbp")
      lenovo = ppapp_key(agent, "lenovo")
      store.update! { |c| c.global = dana }
      with_showing(lenovo) do |host, _gate, _|
        {host.host_key.pair.fingerprint, nil}.each do |key|
          app.ppapp_pick!(host.base_url, key, host.person_code.not_nil!)
          app.person_pair!
          app.ppapp_error.should be_nil
          app.person_stage.typer?.should be_true
        end
      end
    end
  end

  it "says so when another key is kept for the address than the one that answers" do
    with_ppapp do |app, agent, store, _db|
      dana = ppapp_key(agent, "dana-mbp")
      lenovo = ppapp_key(agent, "lenovo")
      store.update! { |c| c.global = dana }
      with_showing(lenovo) do |host, _gate, _|
        Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKeyPair.generate.fingerprint)
        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        app.ppapp_error.not_nil!.should contain("127.0.0.1")
        app.person_stage.type?.should be_true
        host.person_requests.should be_empty
      end
    end
  end

  it "keeps its record when only it allows, and withdraws the request on Cancel before Allow" do
    with_ppapp do |app, agent, store, db|
      dana = ppapp_key(agent, "dana-mbp")
      lenovo = ppapp_key(agent, "lenovo")
      store.update! { |c| c.global = dana }
      with_showing(lenovo) do |host, gate, home_db|
        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        # Trusted is one click away.
        app.person_pick_level!("trusted")
        app.person_typer_allow!
        ppapp_records(db).should eq([{dana.fingerprint, lenovo.fingerprint, "trusted"}])
        ppapp_records(home_db).should be_empty
        app.person_close!

        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        host.person_requests.size.should eq(1)
        app.person_close!
        host.person_requests.should be_empty
        ppapp_records(home_db).should be_empty
      end
    end
  end

  it "refuses a wrong code, a burl not showing a code, this machine, a linked machine and a locked key, writing nothing" do
    with_ppapp do |app, agent, store, db|
      dana = ppapp_key(agent, "dana-mbp")
      lenovo = ppapp_key(agent, "lenovo")
      store.update! { |c| c.global = dana }
      with_showing(lenovo) do |host, gate, home_db|
        wrong = host.person_code.not_nil! == "000000" ? "111111" : "000000"
        app.ppapp_type!(host.base_url, wrong)
        app.person_pair!
        app.ppapp_error.should eq(Burl::UI::App::PERSON_WRONG_CODE)
        app.person_stage.type?.should be_true

        # Linked: this file links dana-mbp with lenovo, both halves.
        Burl::WriteTransaction.open(db.db) do |tx|
          Burl::Identity.record_root!(tx, lenovo)
          Burl::Identity.record_root!(tx, dana)
        end
        Burl::Identity::Link.sign_half!(db.db, store.signer(dana), lenovo.fingerprint)
        Burl::Identity::Link.sign_half!(db.db, store.signer(lenovo), dana.fingerprint)
        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        app.ppapp_error.should eq("lenovo is one of your linked machines. Nothing to add.")
        host.person_requests.should be_empty
        ppapp_records(db).should be_empty
        ppapp_records(home_db).should be_empty
      end

      # This machine: the burl showing the code is lenovo, and so is this one.
      store.update! { |c| c.global = lenovo }
      with_showing(lenovo) do |host, gate, _home_db|
        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        app.ppapp_error.should eq("lenovo is this machine.")
        host.person_requests.should be_empty
      end

      # Not showing: Serve is on, but Show a code is not open there.
      store.update! { |c| c.global = dana }
      with_showing(lenovo, showing: false) do |host, gate, _home_db|
        app.ppapp_type!(host.base_url, gate.code)
        app.person_pair!
        app.ppapp_error.should eq("127.0.0.1 is not showing a code.")
      end

      # Locked: this machine's key is not in ssh-agent. Nothing is sent.
      locked = ppapp_key(agent, "dana-air", add: false)
      store.update! { |c| c.global = locked }
      with_showing(lenovo) do |host, gate, home_db|
        app.ppapp_type!(host.base_url, host.person_code.not_nil!)
        app.person_pair!
        app.ppapp_error.not_nil!.should contain("ssh-agent")
        host.person_requests.should be_empty
        ppapp_records(home_db).should be_empty
      end
      ppapp_records(db).should be_empty
    end
  end
end

describe "Add a person by pairing, the showing side (PAIR-PERSON P2)" do
  it "shows the code on the Serve it did not start, takes a request's card, allows at Verified with nothing picked, and leaves Serve on at Close" do
    with_ppapp do |app, agent, store, db|
      lenovo = ppapp_key(agent, "lenovo")
      dana = ppapp_key(agent, "dana-mbp")
      store.update! { |c| c.global = lenovo }
      with_showing(lenovo, db: db, showing: false) do |host, gate, _db|
        app.ppapp_serve!(host)
        app.trust_pair_show!
        app.person_stage.show?.should be_true
        host.person_pairing?.should be_true

        other = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
        other.fingerprint.should eq(lenovo.fingerprint)
        ticket = Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, store.signer(dana), other)
        app.person_card.not_nil!.root.fingerprint.should eq(dana.fingerprint)

        # Nothing picked: P2's card starts on Verified.
        app.person_card_allow!
        app.ppapp_card_error.should be_nil
        ppapp_records(db).should eq([{lenovo.fingerprint, dana.fingerprint, "verified"}])
        Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("accepted")
        ppapp_halves(db).should eq(0)

        app.person_close!
        host.person_pairing?.should be_false
        app.person_stage.none?.should be_true
        # Show a code did not start this Serve, so Close leaves it serving.
        OnChannel.get("#{host.base_url}/").status_code.should eq(200)
      end
    end
  end

  # REVIEW 2558 item 6: with Serve off, Show a code starts a host that
  # serves pairing only, and Close stops it, leaving Serve as it was.
  it "shows a code with Serve off on a host for pairing only, and Close leaves Serve as it found it" do
    with_ppapp do |app, agent, store, db|
      lenovo = ppapp_key(agent, "lenovo")
      dana = ppapp_key(agent, "dana-mbp")
      store.update! { |c| c.global = lenovo }
      before = app.ppapp_serve_state
      before.should eq({nil, false, nil})

      app.trust_pair_show!
      app.person_listening?.should be_true
      app.ppapp_serve_state.should eq(before)
      host = app.ppapp_person_host.not_nil!
      host.pairing_only?.should be_true
      code = host.person_code.not_nil!
      OnChannel.get("#{host.base_url}/burl", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}).status_code.should eq(409)
      other = Burl::Serve::Client.person_home(host.base_url, code)
      Burl::Serve::Client.person_request(host.base_url, code, store.signer(dana), other)
      app.person_card.not_nil!.root.fingerprint.should eq(dana.fingerprint)
      app.person_card_allow!
      ppapp_records(db).should eq([{lenovo.fingerprint, dana.fingerprint, "verified"}])

      url = host.base_url
      app.person_close!
      app.person_listening?.should be_false
      app.ppapp_person_host.should be_nil
      app.ppapp_serve_state.should eq(before)
      host.person_code.should be_nil
      expect_raises(Socket::ConnectError) { OnChannel.get("#{url}/") }
    end
  end

  # Every place that stops Serve before its notebook goes away (a file
  # opened, a new one, quitting) stops Show a code's own host too.
  it "closes P2 and its own host wherever Serve is stopped" do
    with_ppapp do |app, agent, store, _db|
      lenovo = ppapp_key(agent, "lenovo")
      store.update! { |c| c.global = lenovo }
      app.trust_pair_show!
      app.person_listening?.should be_true
      app.stop_serving!
      app.person_listening?.should be_false
      app.person_stage.none?.should be_true
    end
  end

  it "says the locked-key line on the card and writes nothing, and Reject tells the asker" do
    with_ppapp do |app, agent, store, db|
      lenovo = ppapp_key(agent, "lenovo", add: false)
      dana = ppapp_key(agent, "dana-mbp")
      store.update! { |c| c.global = lenovo }
      with_showing(lenovo, db: db, showing: false) do |host, gate, _db|
        app.ppapp_serve!(host)
        app.trust_pair_show!
        other = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
        ticket = Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, store.signer(dana), other)
        app.person_card_allow!
        app.ppapp_card_error.not_nil!.should contain("ssh-agent")
        ppapp_records(db).should be_empty
        host.person_requests.first.status.waiting?.should be_true

        app.person_card_reject!
        Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("refused")
        app.person_card.should be_nil
      end
    end
  end
end

class Burl::UI::App
  def ppapp_address!(typed : String) : Nil
    @person_addr_field.set(typed)
  end

  def ppapp_address : String
    @person_addr_field.text
  end

  # P3 open on a list of exactly `rows`.
  def ppapp_listed!(rows : Array(Burl::Discovery::Listing::Row)) : Nil
    use_discovery_source!(Burl::Discovery::FakeListing.new(Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Listed, rows, taken_at: Time.utc)))
  end
end

private def ppapp_row(host : String, address : String, mark : String, pairing = true) : Burl::Discovery::Listing::Row
  Burl::Discovery::Listing::Row.new("notes on #{host}", host, address, 7373_u16,
    Burl::Discovery::Listing::Sources::Lan, "SHA256:#{mark}" + "A" * (43 - mark.size), pairing: pairing)
end

describe "the person picker and the row that was picked" do
  # The pick is the row, not its place in the list: when the list changes
  # under it, Pair goes to that row where it is now, or nowhere.
  it "sends to the picked row after an earlier row leaves the list" do
    with_ppapp do |app, _agent, _store, _db|
      lenovo, nixos = ppapp_row("lenovo", "192.168.1.40", "len"), ppapp_row("nixos", "192.168.1.57", "nix")
      app.trust_pair_type!
      app.ppapp_listed!([lenovo, nixos])
      app.person_pick_row!(1)
      app.ppapp_listed!([nixos])
      app.person_target.should eq({"http://192.168.1.57:7373", "nixos"})
      app.person_pick_index.should eq(0)
    end
  end

  it "sends nowhere when another row sits where the picked one was" do
    with_ppapp do |app, _agent, _store, _db|
      lenovo, nixos = ppapp_row("lenovo", "192.168.1.40", "len"), ppapp_row("nixos", "192.168.1.57", "nix")
      app.trust_pair_type!
      app.ppapp_listed!([lenovo, nixos])
      app.person_pick_row!(0)
      app.ppapp_listed!([nixos])
      app.person_target.should be_nil
      app.person_pick_index.should be_nil
    end
  end

  it "sends nowhere when the picked row's key is now listed at another address, or shows no code" do
    with_ppapp do |app, _agent, _store, _db|
      lenovo = ppapp_row("lenovo", "192.168.1.40", "len")
      app.trust_pair_type!
      app.ppapp_listed!([lenovo])
      app.person_pick_row!(0)
      app.ppapp_listed!([ppapp_row("lenovo", "192.168.1.99", "len")])
      app.person_target.should be_nil
      app.ppapp_listed!([ppapp_row("lenovo", "192.168.1.40", "len", pairing: false)])
      app.person_target.should be_nil
    end
  end

  it "control: sends to the picked row while the list stays as it was" do
    with_ppapp do |app, _agent, _store, _db|
      lenovo, nixos = ppapp_row("lenovo", "192.168.1.40", "len"), ppapp_row("nixos", "192.168.1.57", "nix")
      app.trust_pair_type!
      app.ppapp_listed!([lenovo, nixos])
      app.person_pick_row!(0)
      app.person_target.should eq({"http://192.168.1.40:7373", "lenovo"})
      app.person_pick_index.should eq(0)
    end
  end

  # The code goes to what the box shows: the typed address with no row lit,
  # or the lit row with no address typed.
  it "lights no row while an address is typed, and a click on a row empties the address" do
    with_ppapp do |app, _agent, _store, _db|
      lenovo, nixos = ppapp_row("lenovo", "192.168.1.40", "len"), ppapp_row("nixos", "192.168.1.57", "nix")
      app.trust_pair_type!
      app.ppapp_listed!([lenovo, nixos])
      app.person_pick_row!(0)
      app.ppapp_address!("https://burl.example.com")
      app.person_pick_index.should be_nil
      app.person_target.should eq({"https://burl.example.com", "burl.example.com"})
      app.person_pick_row!(1)
      app.ppapp_address.should eq("")
      app.person_pick_index.should eq(1)
      app.person_target.should eq({"http://192.168.1.57:7373", "nixos"})
      app.person_server_warning.should be_nil
      # The pick is still there when a typed address is taken out again.
      app.ppapp_address!("192.168.1.99")
      app.person_pick_index.should be_nil
      app.ppapp_address!("")
      app.person_pick_index.should eq(1)
    end
  end

  # A host that changes address moves its row once the old address stops
  # answering, and the row says where from. A pick made before the move
  # was of the row at the old address, so it does not follow.
  it "sends nowhere when the picked row moved to another address, and says nothing is picked" do
    with_ppapp do |app, agent, store, _db|
      store.update! { |c| c.global = ppapp_key(agent, "dana-mbp") }
      lenovo = ppapp_row("lenovo", "192.168.1.40", "len")
      app.trust_pair_type!
      app.ppapp_listed!([lenovo])
      app.person_pick_row!(0)
      moved = Burl::Discovery::Listing::Row.new("notes on lenovo", "lenovo", "192.168.1.99", 7373_u16,
        Burl::Discovery::Listing::Sources::Lan, lenovo.fingerprint, pairing: true, moved_from: "192.168.1.40:7373")
      app.ppapp_listed!([moved])
      app.person_pick_index.should be_nil
      app.person_target.should be_nil
      app.person_pair!
      app.ppapp_error.should eq(Burl::UI::App::PERSON_NO_PICK)
      # Picked again where it is now, it is sent to there.
      app.person_pick_row!(0)
      app.person_target.should eq({"http://192.168.1.99:7373", "lenovo"})
    end
  end
end

# Plan 3242: what each side's Allow says when its record is not saved.
describe "an Allow that cannot be written" do
  {"a held lock", "a table from outside"}.each do |cause|
    it "on the typing side says the file is busy, after #{cause}" do
      with_ppapp do |app, agent, store, db|
        dana = ppapp_key(agent, "dana-mbp")
        lenovo = ppapp_key(agent, "lenovo")
        store.update! { |c| c.global = dana }
        with_showing(lenovo) do |host, _gate, _|
          app.ppapp_type!(host.base_url, host.person_code.not_nil!)
          app.person_pair!
          if cause == "a held lock"
            wc_holding_lock(db) { app.person_typer_allow! }
          else
            wc_add_unknown_table(db)
            app.person_typer_allow!
          end
          app.ppapp_error.should eq("Not saved: the file is busy. Press it again.")
          ppapp_records(db).should be_empty
        end
      end
    end

    it "on the showing side's card says the file is busy, after #{cause}" do
      with_ppapp do |app, agent, store, db|
        lenovo = ppapp_key(agent, "lenovo")
        dana = ppapp_key(agent, "dana-mbp")
        store.update! { |c| c.global = lenovo }
        with_showing(lenovo, db: db, showing: false) do |host, _gate, _db|
          app.ppapp_serve!(host)
          app.trust_pair_show!
          other = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
          Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, store.signer(dana), other)
          if cause == "a held lock"
            wc_holding_lock(db) { app.person_card_allow! }
          else
            wc_add_unknown_table(db)
            app.person_card_allow!
          end
          app.ppapp_card_error.should eq("Not saved: the file is busy. Press it again.")
          ppapp_records(db).should be_empty
        end
      end
    end
  end
end

describe "an Allow whose record is written and whose save is then refused" do
  it "shows no failure on the card, and Settings > Identity lists the person" do
    with_ppapp do |app, agent, store, db|
      lenovo = ppapp_key(agent, "lenovo")
      dana = ppapp_key(agent, "dana-mbp")
      store.update! { |c| c.global = lenovo }
      with_showing(lenovo, db: db, showing: false) do |host, _gate, _db|
        app.ppapp_serve!(host)
        app.trust_pair_show!
        other = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
        Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, store.signer(dana), other)
        app.trust_people.should be_empty
        wc_holding_read(db) { app.person_card_allow! }
        app.ppapp_card_error.should be_nil
        ppapp_records(db).map { |record| record[1] }.should eq([dana.fingerprint])
        app.trust_people.map(&.fingerprint).should eq([dana.fingerprint])
        app.spec_save_owed?.should be_true
      end
    end
  end
end

describe "an Allow whose file went away before the save" do
  it "says on the card that it is not saved, and decides again whose shaders draw" do
    with_ppapp do |app, agent, store, db|
      lenovo = ppapp_key(agent, "lenovo")
      dana = ppapp_key(agent, "dana-mbp")
      store.update! { |c| c.global = lenovo }
      with_showing(lenovo, db: db, showing: false) do |host, _gate, _db|
        app.ppapp_serve!(host)
        app.trust_pair_show!
        other = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
        Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, store.signer(dana), other)
        before = app.spec_redecided
        with_file_gone_at_save(db.path) { app.person_card_allow! }
        app.ppapp_card_error.should_not be_nil
        (app.spec_redecided - before).should be > 0
      end
    end
  end
end
