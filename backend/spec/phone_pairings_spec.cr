require "./spec_helper"
require "../src/burl/phone_pair"

# Plan 1507 with plan 1629, LINK-A (ADR-0059 §7; frames o1-o7 on REVIEW
# 1672, Paul ticked A on L1 and L2). The phone keeps one pairing per (home,
# notebook id) in a store beside its notebooks:
#
# - ONECODE: Connect sends the pair request with the code just typed, and
#   the pull follows with the same code.
# - F2 = A: removing a notebook keeps its pairing, so adding it again
#   needs no Accept.
# - A kept pairing is never used for another notebook, even at the same
#   address (burl-coordinator, 2026-11-22: the leak LINK-2 closed on home).
#
# Homes are real Serve hosts on loopback, as in phone_pair_spec; each
# `with_test_db` mints its own notebook id, so two homes with one root are
# two notebooks on one machine.

private def plink_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private record PlinkHome, db : Burl::Database, host : Burl::Serve::Host, gate : Burl::Serve::Gate,
  signer : Burl::Identity::DeviceSigner, active : Burl::Note do
  def notebook : String
    Burl::Identity::Link.notebook_of(db.db).not_nil!
  end
end

private def plink_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

# A home serving one notebook, signed by `signer`, on `port` (0 for any).
private def plink_home(signer : Burl::Identity::DeviceSigner, port : Int32 = 0, pairing : Bool = true,
                       host_key : Burl::Serve::HostKey = Burl::Serve::HostKey.generate, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    db.save
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, signer.root) }
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
        home_root: -> { signer.root.as(Burl::Identity::Root?) },
        stopped: ->(_fp : String) { false }, pairing: pairing, host_key: host_key)
      spec_sign_key!(host, signer)
      host.bind("127.0.0.1", port)
      spawn { host.listen }
      Fiber.yield
      begin
        yield PlinkHome.new(db, host, gate, signer, active)
      ensure
        host.close
      end
    end
  end
end

# Connect, pull with the same code, then Accept at home and poll: the add
# as o1-o3 draw it. The notebook's directory is `dir`.
private def plink_add(home : PlinkHome, store : String, dir : String, phone : Burl::Identity::DeviceSigner) : Burl::PhoneEngine::Connected
  code = home.gate.code
  connected = Burl::PhoneEngine.connect(home.host.base_url, code, store, phone)
  Burl::PhoneEngine.pull_first(home.host.base_url, code, home.active.stable_id, File.join(dir, "phone.burl"))
  if asking = spec_phone_send(connected, phone)
    home.host.accept_pair!(asking.ticket.id, home.signer)
    Burl::PhoneEngine.pair_poll(store, dir, asking, phone).should eq("accepted")
  end
  connected
end

private def plink_sync(home : PlinkHome, store : String, dir : String, phone : Burl::Identity::DeviceSigner) : Int32
  engine = Burl::PhoneEngine.open(File.join(dir, "phone.burl"), "Galaxy S24", dir)
  begin
    engine.publish(File.join(dir, "pages")) # an answer returns its page, as the app opens it
    question = Burl::Notes.new(engine.db.db).all.find { |n| n.title == "Question" }.not_nil!.id
    engine.answer(question, 0, 0, true)
    engine.sync(home.host.base_url, Burl::PhoneEngine.credential(dir, store, phone, home.host.base_url), home.active.stable_id).answers
  ensure
    engine.close
  end
end

describe "Burl::PhoneEngine pairings per (home, notebook id) (plan 1507, LINK-A)" do
  it "sends the pair request at Connect, with the code the pull then uses, and keys the record by home's notebook id" do
    plink_env do |app|
      plink_home(plink_signer("nixos")) do |home|
        phone = plink_signer("Galaxy S24")
        dir = File.join(app, "notebooks", "nb1")
        Dir.mkdir_p(dir)
        code = home.gate.code
        connected = Burl::PhoneEngine.connect(home.host.base_url, code, app, phone)
        connected.kept.should be_nil
        connected.notebook.should eq(home.notebook)
        # Nothing waits at home until the word is typed; then the request
        # is there before the pick and the pull.
        home.host.pair_requests.should be_empty
        asking = spec_phone_send(connected, phone).not_nil!
        home.host.pair_requests.size.should eq(1)
        # rule:onecode -- the same code still pulls while the request waits.
        Burl::PhoneEngine.pull_first(home.host.base_url, code, home.active.stable_id, File.join(dir, "phone.burl"))
        File.exists?(File.join(dir, "phone.burl")).should be_true

        Burl::PhoneEngine.pair_poll(app, dir, asking, phone).should eq("waiting")
        Burl::PhoneEngine.paired(dir, app).should be_nil
        home.host.accept_pair!(asking.ticket.id, home.signer)
        Burl::PhoneEngine.pair_poll(app, dir, asking, phone).should eq("accepted")

        paired = Burl::PhoneEngine.paired(dir, app).not_nil!
        paired.notebook.should eq(home.notebook)
        paired.v1?.should be_false
        paired.home_fingerprint.should eq(home.signer.root.fingerprint)
        Burl::PhoneEngine.pairings(app).map(&.notebook).should eq([home.notebook])
        plink_sync(home, app, dir, phone).should eq(1)
      end
    end
  end

  it "keeps the pairing when its notebook is removed, and an add of it again asks for no Accept (F2 = A)" do
    plink_env do |app|
      plink_home(plink_signer("nixos")) do |home|
        phone = plink_signer("Galaxy S24")
        first = File.join(app, "notebooks", "nb1")
        Dir.mkdir_p(first)
        plink_add(home, app, first, phone).checking.should_not be_nil
        waiting = home.host.pair_requests.size

        FileUtils.rm_rf(first) # m6's Remove
        Burl::PhoneEngine.pairings(app).size.should eq(1)

        again = File.join(app, "notebooks", "nb2")
        Dir.mkdir_p(again)
        connected = Burl::PhoneEngine.connect(home.host.base_url, home.gate.code, app, phone)
        kept = connected.kept.not_nil! # rule:keptreuse
        connected.checking.should be_nil
        home.host.pair_requests.size.should eq(waiting) # no new request: nothing to Accept
        Burl::PhoneEngine.pull_first(home.host.base_url, home.gate.code, home.active.stable_id, File.join(again, "phone.burl"))
        Burl::PhoneEngine.bind!(again, kept)
        plink_sync(home, app, again, phone).should eq(1)
      end
    end
  end

  it "never uses a kept pairing for another notebook at the same address, and asks that one to pair" do
    plink_env do |app|
      machine = plink_signer("nixos")          # one root, two notebooks: plan 1629 D12 = A
      host_key = Burl::Serve::HostKey.generate # and one machine, so one host key
      phone = plink_signer("Galaxy S24")
      first = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(first)
      port = 0
      notebook_a = ""
      plink_home(machine, host_key: host_key) do |home|
        port = home.host.address.not_nil!.port
        notebook_a = home.notebook
        plink_add(home, app, first, phone)
      end

      # Another notebook, served by the same machine at the same address.
      plink_home(machine, port, host_key: host_key) do |other|
        other.host.base_url.should eq(Burl::PhoneEngine.paired(first, app).not_nil!.address)
        other.notebook.should_not eq(notebook_a)
        Burl::PhoneEngine.pairing(app, Burl::PhoneEngine::Key.new(machine.root.fingerprint, other.notebook)).should be_nil

        connected = Burl::PhoneEngine.connect(other.host.base_url, other.gate.code, app, phone)
        connected.kept.should be_nil
        spec_phone_send(connected, phone).should_not be_nil
        other.host.pair_requests.size.should eq(1)

        # And home agrees: notebook A's pairing admits nothing here (LINK-2).
        second = File.join(app, "notebooks", "nb2")
        Dir.mkdir_p(second)
        Burl::PhoneEngine.pull_first(other.host.base_url, other.gate.code, other.active.stable_id, File.join(second, "phone.burl"))
        Burl::PhoneEngine.bind!(second, Burl::PhoneEngine.paired(first, app).not_nil!)
        error = expect_raises(Burl::Serve::Client::Refused) { plink_sync(other, app, second, phone) }
        error.refusal.should eq(Burl::Serve::Host::REFUSED_UNLINKED)
      end
    end
  end

  it "reads a record filed under another notebook's name as no pairing at all" do
    plink_env do |app|
      plink_home(plink_signer("nixos")) do |home|
        phone = plink_signer("Galaxy S24")
        dir = File.join(app, "notebooks", "nb1")
        Dir.mkdir_p(dir)
        plink_add(home, app, dir, phone)
        kept = Burl::PhoneEngine.paired(dir, app).not_nil!
        other = Burl::PhoneEngine::Key.new(kept.home_fingerprint, "0" * 32)
        records = File.join(app, Burl::PhoneEngine::PAIRINGS_DIR)
        File.copy(File.join(records, kept.key.file_name), File.join(records, other.file_name))
        Burl::PhoneEngine.pairing(app, other).should be_nil
        Burl::PhoneEngine.pairing(app, kept.key).should_not be_nil # control
      end
    end
  end

  it "forgets one pairing, and the notebook that used it reads as unpaired (o7)" do
    plink_env do |app|
      plink_home(plink_signer("nixos")) do |home|
        phone = plink_signer("Galaxy S24")
        dir = File.join(app, "notebooks", "nb1")
        Dir.mkdir_p(dir)
        plink_add(home, app, dir, phone)
        key = Burl::PhoneEngine.paired(dir, app).not_nil!.key
        Burl::PhoneEngine.forget!(app, key)
        Burl::PhoneEngine.pairings(app).should be_empty
        Burl::PhoneEngine.paired(dir, app).should be_nil
        expect_raises(Burl::PhoneEngine::Refused) { Burl::PhoneEngine.credential(dir, app, phone, "http://127.0.0.1:1") }
      end
    end
  end

  it "moves a pairing written before LINK-A into the store, as a v1 pairing (o6)" do
    plink_env do |app|
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      home = plink_signer("nixos").root
      legacy = %({"home_fingerprint":#{home.fingerprint.to_json},"home_name":"nixos",) +
               %("home_public_key":#{Base64.strict_encode(home.public_key).to_json},) +
               %("host_fingerprint":"SHA256:host","address":"http://192.168.1.42:7373","since":"2026-11-20T10:00:00Z"})
      File.write(File.join(dir, Burl::PhoneEngine::LEGACY_FILE), legacy)

      paired = Burl::PhoneEngine.paired(dir, app).not_nil!
      paired.v1?.should be_true
      paired.address.should eq("http://192.168.1.42:7373")
      File.exists?(File.join(dir, Burl::PhoneEngine::LEGACY_FILE)).should be_false
      Burl::PhoneEngine.pairings(app).size.should eq(1)
      Burl::PhoneEngine.paired(dir, app).not_nil!.key.should eq(paired.key) # read again: the same record
    end
  end

  it "adds unpaired, with home's sentence, from a serve that cannot pair (a router's, until ROUTER-3)" do
    plink_env do |app|
      plink_home(plink_signer("nixos"), pairing: false) do |home|
        connected = Burl::PhoneEngine.connect(home.host.base_url, home.gate.code, app, plink_signer("Galaxy S24"))
        connected.home.should be_nil
        connected.checking.should be_nil
        connected.problem.should eq(Burl::Serve::Host::PAIR_HEADLESS)
        # The add goes on: the code still pulls.
        Burl::PhoneEngine.pull_first(home.host.base_url, home.gate.code, home.active.stable_id, File.join(app, "phone.burl"))
      end
    end
  end

  it "sends no pair request from a phone with no key (k9), and still learns the notebook" do
    plink_env do |app|
      plink_home(plink_signer("nixos")) do |home|
        connected = Burl::PhoneEngine.connect(home.host.base_url, home.gate.code, app, nil)
        connected.checking.should be_nil
        connected.notebook.should eq(home.notebook)
        home.host.pair_requests.should be_empty
      end
    end
  end

  # o4 on REVIEW 1672 (F9), now that home's GET /host names its notebook to
  # a key linked for it (LINK-2c): a phone that keeps a pairing for the
  # notebook at an address adds it again with no code and no Accept.
  # Paul, at the 2026-11-22 device run: "why did it need a code if it was paired".
  it "adds a notebook it keeps a pairing for with no code: a signed /host, then a signed offer and pull (o4)" do
    plink_env do |app|
      machine = plink_signer("nixos")
      phone = plink_signer("Galaxy S24")
      first = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(first)
      plink_home(machine) do |home|
        plink_add(home, app, first, phone)
        FileUtils.rm_rf(first) # Remove (m6): the record stays in the store
        waiting = home.host.pair_requests.size

        kept = Burl::PhoneEngine.kept_at(home.host.base_url, app, phone).not_nil!
        kept.notebook.should eq(home.notebook)
        kept.home_name.should eq("nixos")

        signed = Burl::PhoneEngine.kept_credential(app, kept, phone, home.host.base_url)
        offer = Burl::PhoneEngine.offer(home.host.base_url, signed)
        offer.titles.map(&.id).should contain(home.active.stable_id)
        again = File.join(app, "notebooks", "nb2")
        Dir.mkdir_p(again)
        Burl::PhoneEngine.pull_first(home.host.base_url, signed, home.active.stable_id, File.join(again, "phone.burl"))
        Burl::PhoneEngine.bind!(again, kept)
        Burl::PhoneEngine.paired(again, app).not_nil!.key.should eq(kept.key)
        home.host.pair_requests.size.should eq(waiting)
        plink_sync(home, app, again, phone).should eq(1) # its one answer went home, signed
      end
    end
  end

  it "finds no kept pairing at an address whose home now serves another notebook, so the add asks for a code (o4)" do
    plink_env do |app|
      machine = plink_signer("nixos")
      host_key = Burl::Serve::HostKey.generate
      phone = plink_signer("Galaxy S24")
      first = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(first)
      port = 0
      plink_home(machine, host_key: host_key) do |home|
        port = home.host.address.not_nil!.port
        plink_add(home, app, first, phone)
      end
      plink_home(machine, port, host_key: host_key) do |other|
        Burl::PhoneEngine.pairings(app).size.should eq(1) # A's, at this very address
        Burl::PhoneEngine.kept_at(other.host.base_url, app, phone).should be_nil
      end
    end
  end

  it "asks nothing of an address it keeps no pairing for (o4)" do
    plink_env do |app|
      plink_home(plink_signer("nixos")) do |home|
        Burl::PhoneEngine.kept_at(home.host.base_url, app, plink_signer("Galaxy S24")).should be_nil
      end
    end
  end

  it "returns only the pairing for the notebook home serves, even when home admits the key for it (o4)" do
    plink_env do |app|
      machine = plink_signer("nixos")
      host_key = Burl::Serve::HostKey.generate
      phone = plink_signer("Galaxy S24")
      first = File.join(app, "notebooks", "nb1")
      second = File.join(app, "notebooks", "nb2")
      Dir.mkdir_p(first)
      Dir.mkdir_p(second)
      port = 0
      notebook_a = ""
      plink_home(machine, host_key: host_key) do |home|
        port = home.host.address.not_nil!.port
        notebook_a = home.notebook
        plink_add(home, app, first, phone)
      end
      plink_home(machine, port, host_key: host_key) do |other|
        plink_add(other, app, second, phone) # the key is now linked for B too
        Burl::PhoneEngine.kept_at(other.host.base_url, app, phone).not_nil!.notebook.should eq(other.notebook)

        # Forget B's: home still admits the key for B, and A's record sits at
        # this very address, but it is not B's, so there is none to use.
        Burl::PhoneEngine.forget!(app, Burl::PhoneEngine::Key.new(machine.root.fingerprint, other.notebook))
        Burl::PhoneEngine.pairing(app, Burl::PhoneEngine::Key.new(machine.root.fingerprint, notebook_a)).should_not be_nil
        Burl::PhoneEngine.kept_at(other.host.base_url, app, phone).should be_nil
      end
    end
  end

  # A home that checks signatures refuses one made for another host's
  # fingerprint, so only a host that does not check reaches `kept_at`'s
  # own comparison: one that answers /host for the paired notebook, at the
  # paired address, with a valid proof for a key of its own, or with the key
  # paired but not its new half (plan 2622, HK7). The first
  # call, with the key the phone pinned, is the control that the fake
  # answers well enough to be believed.
  it "returns no pairing when the host at the address proves a key other than the one paired, though it names the notebook (o4)" do
    plink_env do |app|
      machine = plink_signer("nixos")
      host_key = Burl::Serve::HostKey.generate
      phone = plink_signer("Galaxy S24")
      first = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(first)
      port = 0
      notebook = ""
      plink_home(machine, host_key: host_key) do |home|
        port = home.host.address.not_nil!.port
        notebook = home.notebook
        plink_add(home, app, first, phone)
      end
      kept = Burl::PhoneEngine.pairings(app).first
      kept.host_fingerprint.should eq(host_key.pair.fingerprint)

      plink_impostor(port, host_key, notebook) do |base_url|
        base_url.should eq(kept.address)
        Burl::PhoneEngine.kept_at(base_url, app, phone).not_nil!.key.should eq(kept.key)
      end
      plink_impostor(port, Burl::Serve::HostKey.generate, notebook) do |base_url|
        Burl::PhoneEngine.kept_at(base_url, app, phone).should be_nil
      end
      plink_impostor(port, host_key, notebook, new_key: false) do |base_url|
        Burl::PhoneEngine.kept_at(base_url, app, phone).should be_nil
      end
    end
  end
end

# A host on `port` that answers GET /nonce and GET /host as a home does,
# proving `key` and naming `notebook`, and checks no signature.
private def plink_impostor(port : Int32, key : Burl::Serve::HostKey, notebook : String, new_key : Bool = true, &)
  answer = ->(context : HTTP::Server::Context) do
    request = context.request
    if new_key
      Burl::Serve::ReplySignature.when_asked(context, key)
    elsif nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?
      context.response.headers[Burl::Serve::Host::PROOF_HEADER] = key.proof(nonce)
    end
    case request.path
    when Burl::Serve::Host::SIGNED_NONCE_ROUTE
      context.response.print Random::Secure.hex(16)
    when "/host"
      context.response.content_type = "application/json"
      said = {"v" => 1, "name" => "nixos", "notebook" => notebook} of String => Int32 | String
      said[new_key ? "host_public_key" : "key"] = new_key ? Base64.strict_encode(key.pair.public_key) : key.hex
      context.response.print(said.to_json)
    else
      context.response.status_code = 404
    end
    nil
  end
  server = new_key ? StandIn.on_channel(key.pair, &answer) : StandIn.older(&answer)
  bound = server.bind_tcp("127.0.0.1", port)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{bound.port}"
  ensure
    server.close
  end
end

# The same home answering at another address: a second Host on home's own
# database, with its host key, as a laptop's new IP or a move from `burl
# serve` to the router looks from the phone.
private def plink_second_host(home : PlinkHome, stopped : Bool = false, &)
  with_scratch_path(".spool2") do |spool|
    Dir.mkdir_p(spool)
    other = Burl::Serve::Host.new(home.db, home.gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
      home_root: -> { home.signer.root.as(Burl::Identity::Root?) },
      stopped: ->(_fp : String) { stopped }, pairing: true, host_key: home.host.host_key)
    spec_sign_key!(other, home.signer)
    other.bind("127.0.0.1", 0)
    spawn { other.listen }
    Fiber.yield
    begin
      yield other
    ensure
      other.close
    end
  end
end

# REVIEW 1744 (Paul, 2026-11-24): the phone changes a paired notebook's
# home address. One signed GET /host to the new address says whether the
# same home answers; only then is the record's address replaced.
describe "Burl::PhoneEngine.move_address (plan 247 change-address, REVIEW 1744)" do
  it "keeps the pairing and takes the new address when the same home answers one signed request" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(plink_signer("nixos")) do |home|
        plink_add(home, app, dir, phone)
        before = Burl::PhoneEngine.paired(dir, app).not_nil!
        before.address.should eq(home.host.base_url)
        waiting = home.host.pair_requests.size
        plink_second_host(home) do |other|
          other.base_url.should_not eq(home.host.base_url)
          Burl::PhoneEngine.move_address(dir, app, other.base_url, phone).should eq(Burl::PhoneEngine::AddressMove::Same)
          after = Burl::PhoneEngine.paired(dir, app).not_nil!
          after.address.should eq(other.base_url)
          after.key.should eq(before.key)
          after.host_fingerprint.should eq(before.host_fingerprint)
          after.home_public_key.should eq(before.home_public_key)
          after.since.should eq(before.since)
          home.host.pair_requests.size.should eq(waiting) # nothing to Accept again
          # And the record is the one kept_at finds at the new address.
          Burl::PhoneEngine.kept_at(other.base_url, app, phone).not_nil!.key.should eq(before.key)
        end
      end
    end
  end

  # REVIEW 2567 (Paul, 2026-12-13: "Yes, as drawn"), which replaces the
  # stopped case of c4: a new address that answers 403 stopped is not
  # saved, and the answer is its own state so the sheet can say so.
  it "saves nothing and answers Stopped when home answers 403 stopped at the new address" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(plink_signer("nixos")) do |home|
        plink_add(home, app, dir, phone)
        before = Burl::PhoneEngine.paired(dir, app).not_nil!
        plink_second_host(home, stopped: true) do |other|
          # Control: home does answer this key 403 stopped there.
          expect_raises(Burl::Serve::Client::Stopped) do
            Burl::Serve::Client.identify(other.base_url, Burl::Serve::Client::Signed.new(phone, before.host_fingerprint))
          end
          Burl::PhoneEngine.move_address(dir, app, other.base_url, phone).should eq(Burl::PhoneEngine::AddressMove::Stopped)
          Burl::PhoneEngine.paired(dir, app).not_nil!.to_json.should eq(before.to_json)
        end
        # Control: started again, the same call at such an address is taken.
        plink_second_host(home) do |started|
          Burl::PhoneEngine.move_address(dir, app, started.base_url, phone).should eq(Burl::PhoneEngine::AddressMove::Same)
          Burl::PhoneEngine.paired(dir, app).not_nil!.address.should eq(started.base_url)
        end
      end
    end
  end

  it "saves nothing and answers Stopped for a 403 stopped from a server that holds no key" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(plink_signer("nixos")) do |home|
        plink_add(home, app, dir, phone)
        before = Burl::PhoneEngine.paired(dir, app).not_nil!
        server = StandIn.on_channel(home.host.host_key.pair) do |context|
          context.response.status_code = 403
          context.response.headers[Burl::Serve::Host::REFUSAL_HEADER] = Burl::Serve::Host::REFUSED_STOPPED
          context.response.print "this phone was stopped"
        end
        bound = server.bind_tcp("127.0.0.1", 0)
        spawn { server.listen }
        Fiber.yield
        begin
          elsewhere = "http://127.0.0.1:#{bound.port}"
          # Control: the client reads this server's answer as stopped.
          expect_raises(Burl::Serve::Client::Stopped) do
            Burl::Serve::Client.identify(elsewhere, Burl::Serve::Client::Signed.new(phone, before.host_fingerprint))
          end
          Burl::PhoneEngine.move_address(dir, app, elsewhere, phone).should eq(Burl::PhoneEngine::AddressMove::Stopped)
          Burl::PhoneEngine.paired(dir, app).not_nil!.to_json.should eq(before.to_json)
        ensure
          server.close
        end
      end
    end
  end

  it "saves nothing, and says to update home, where home offers no new key and none was kept" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(plink_signer("nixos")) do |home|
        plink_add(home, app, dir, phone)
        paired = Burl::PhoneEngine.paired(dir, app).not_nil!
        Burl::PhoneEngine.keep_record!(app, paired.with_hosts([Burl::PhoneEngine::PairedHost.new(paired.host_fingerprint, paired.address)]))
        before = Burl::PhoneEngine.paired(dir, app).not_nil!.to_json
        plink_impostor(0, home.host.host_key, home.notebook, new_key: false) do |older|
          expect_raises(Burl::Serve::Client::OlderHome, "Update burl on nixos, then change the address again.") do
            Burl::PhoneEngine.move_address(dir, app, older, phone)
          end
        end
        Burl::PhoneEngine.paired(dir, app).not_nil!.to_json.should eq(before)
      end
    end
  end

  it "saves nothing when a different notebook answers at the new address" do
    plink_env do |app|
      machine = plink_signer("nixos")
      host_key = Burl::Serve::HostKey.generate
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(machine, host_key: host_key) { |home| plink_add(home, app, dir, phone) }
      before = Burl::PhoneEngine.paired(dir, app).not_nil!
      plink_home(machine, host_key: host_key) do |other|
        Burl::PhoneEngine.move_address(dir, app, other.host.base_url, phone).should eq(Burl::PhoneEngine::AddressMove::Other)
        Burl::PhoneEngine.paired(dir, app).not_nil!.address.should eq(before.address)
      end
    end
  end

  it "saves nothing and says nobody answered when the new address is closed" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(plink_signer("nixos")) do |home|
        plink_add(home, app, dir, phone)
        # A port that was just free.
        server = TCPServer.new("127.0.0.1", 0)
        port = server.local_address.port
        server.close
        ex = expect_raises(Burl::Serve::Client::Unreachable) do
          Burl::PhoneEngine.move_address(dir, app, "http://127.0.0.1:#{port}", phone)
        end
        ex.message.to_s.should start_with("No answer from")
        Burl::PhoneEngine.paired(dir, app).not_nil!.address.should eq(home.host.base_url)
      end
    end
  end

  it "refuses a notebook that is not paired, which has nothing to sign with" do
    plink_env do |app|
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      expect_raises(Burl::PhoneEngine::Refused) do
        Burl::PhoneEngine.move_address(dir, app, "http://127.0.0.1:1", plink_signer("Galaxy S24"))
      end
    end
  end
end

# Plan 1967, pass 6, F1: a notebook on the phone stays with the home it
# came from. A host on the LAN that announces the same notebook is another
# home (another root), and must neither be asked to pair nor take over the
# notebook's next sync.
describe "a notebook that came from one home is not taken by another (plan 1967, pass 6, F1)" do
  it "reports the home a notebook came from at Connect, and sends the other home no pair request" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      machine = Burl::Serve::HostKey.generate
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(plink_signer("nixos"), host_key: machine) { |home| plink_add(home, app, dir, phone) }

      # One machine and one host key, so the pin holds: only the root differs.
      plink_home(plink_signer("laptop"), host_key: machine) do |other|
        connected = Burl::PhoneEngine.connect(other.host.base_url, other.gate.code, app, phone, dir)
        elsewhere = connected.elsewhere.not_nil!
        elsewhere.name.should eq("nixos")
        connected.checking.should be_nil
        connected.kept.should be_nil
        other.host.pair_requests.size.should eq(0)
      end
    end
  end

  it "does not report the home a notebook came from when that home answers" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      plink_home(plink_signer("nixos")) do |home|
        plink_add(home, app, dir, phone)
        connected = Burl::PhoneEngine.connect(home.host.base_url, home.gate.code, app, phone, dir)
        connected.elsewhere.should be_nil
        connected.kept.should_not be_nil
      end
    end
  end

  it "refuses to bind an accepted pair from another home, and keeps no record for it" do
    plink_env do |app|
      phone = plink_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      machine = Burl::Serve::HostKey.generate
      first = plink_signer("nixos")
      plink_home(first, host_key: machine) { |home| plink_add(home, app, dir, phone) }

      other_root = plink_signer("laptop")
      plink_home(other_root, host_key: machine) do |other|
        asking = spec_phone_send(Burl::PhoneEngine.connect(other.host.base_url, other.gate.code, app, phone), phone).not_nil!
        other.host.accept_pair!(asking.ticket.id, other.signer)
        error = expect_raises(Burl::PhoneEngine::BoundToOther) { Burl::PhoneEngine.pair_poll(app, dir, asking, phone) }
        error.message.to_s.should contain("nixos")
        error.message.to_s.should contain("laptop")
        Burl::PhoneEngine.paired(dir, app).not_nil!.home_fingerprint.should eq(first.root.fingerprint)
        Burl::PhoneEngine.pairing(app, Burl::PhoneEngine::Key.new(other_root.root.fingerprint, other.notebook)).should be_nil
      end
    end
  end
end
