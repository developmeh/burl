require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/phone_pair"

# Plan 2622, HK2: home's root signs that this machine serves with its host
# key pair ("burl host statement v1", the root's fingerprint, the host key's
# v2 fingerprint, and when it was made). GET /pair and the accepted poll
# carry it; the asker checks it against the host key /host proved in the
# same meeting before it keeps that key or sends anything. A home that sends
# none is met as before.

private HST_CODE_HEADER = Burl::Serve::Host::CODE_HEADER

private def hst_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def hst_with_config(&)
  base = File.tempname("burl-spec-hst-config")
  Dir.mkdir_p(base)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield base
  ensure
    saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    FileUtils.rm_rf(base)
  end
end

private def hst_held(signer : Burl::Identity::Signs, pair : Burl::Serve::HostKeyPair, made_at : Int64 = Time.utc.to_unix) : Burl::Serve::HostStatement::Held
  Burl::Serve::HostStatement::Held.new(signer.root.fingerprint, Burl::Serve::HostStatement.make(signer, pair, made_at))
end

# A home served on loopback for `home`'s root, with a fresh host key.
private def hst_with_home(home : Burl::Identity::Signs, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Home note", body: "on home")
    db.save
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil, host_key: Burl::Serve::HostKey.generate,
      home_root: -> { home.root.as(Burl::Identity::Root?) })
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

private def hst_pair_json(host : Burl::Serve::Host, gate : Burl::Serve::Gate, query : String = "") : JSON::Any
  response = OnChannel.get("#{host.base_url}#{Burl::Serve::Host::PAIR_ROUTE}#{query}", headers: HTTP::Headers{HST_CODE_HEADER => gate.code})
  response.status_code.should eq(200)
  JSON.parse(response.body)
end

private def hst_word(home : Burl::Serve::Client::PairHome) : String
  Burl::Identity::Words.list(home.root.fingerprint).not_nil![home.position]
end

private def hst_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    end
  end
end

private def hst_pin : String?
  Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1")
end

describe "a host statement (plan 2622, HK2)" do
  it "verifies for the root that made it and the host key it names" do
    root = hst_signer("nixos")
    pair = Burl::Serve::HostKeyPair.generate
    sent = Burl::Serve::HostStatement.make(root, pair, 1_800_000_000_i64)
    Burl::Serve::HostStatement.verify?(root.root, pair.public_key, sent).should be_true
  end

  it "does not verify for another root, another host key, or another time" do
    root = hst_signer("nixos")
    pair = Burl::Serve::HostKeyPair.generate
    sent = Burl::Serve::HostStatement.make(root, pair, 1_800_000_000_i64)
    Burl::Serve::HostStatement.verify?(hst_signer("nixos").root, pair.public_key, sent).should be_false
    Burl::Serve::HostStatement.verify?(root.root, Burl::Serve::HostKeyPair.generate.public_key, sent).should be_false
    later = Burl::Serve::HostStatement::Sent.new(sent.made_at + 1, sent.signature)
    Burl::Serve::HostStatement.verify?(root.root, pair.public_key, later).should be_false
  end
end

describe "the statement a home keeps (plan 2622, HK2)" do
  it "is made once, stored at 0600, and read back without signing again" do
    hst_with_config do |_config|
      root = hst_signer("nixos")
      pair = Burl::Serve::HostKeyPair.generate
      first = Burl::Serve::HostStatement.load(root, pair)
      path = Burl::Serve::HostStatement.path(root.root.fingerprint)
      (File.info(path).permissions.value.to_i32 & 0o777).should eq(0o600)
      Dir.children(File.dirname(path)).select(&.starts_with?(".")).should be_empty
      refusing = Burl::Identity::DeviceSigner.new(root.root, ->(_data : Bytes) { raise "signed again" })
      Burl::Serve::HostStatement.load(refusing, pair).should eq(first)
    end
  end

  it "replaces a stored statement that does not verify for this root and host key, and never answers with it" do
    hst_with_config do |_config|
      root = hst_signer("nixos")
      old_pair = Burl::Serve::HostKeyPair.generate
      old = Burl::Serve::HostStatement.load(root, old_pair)
      pair = Burl::Serve::HostKeyPair.generate
      made = Burl::Serve::HostStatement.load(root, pair)
      made.should_not eq(old)
      Burl::Serve::HostStatement.verify?(root.root, pair.public_key, made).should be_true
      made.made_at.should be > old.made_at
      Burl::Serve::HostStatement.load(root, pair).should eq(made)
    end
  end

  it "replaces a stored statement whose signature was changed" do
    hst_with_config do |_config|
      root = hst_signer("nixos")
      pair = Burl::Serve::HostKeyPair.generate
      Burl::Serve::HostStatement.load(root, pair)
      path = Burl::Serve::HostStatement.path(root.root.fingerprint)
      stored = JSON.parse(File.read(path)).as_h
      stored["signature"] = JSON::Any.new(Base64.strict_encode(Bytes.new(64, 7_u8)))
      File.write(path, stored.to_json)
      made = Burl::Serve::HostStatement.load(root, pair)
      Burl::Serve::HostStatement.verify?(root.root, pair.public_key, made).should be_true
      Burl::Serve::HostStatement.verify?(root.root, pair.public_key,
        Burl::Serve::HostStatement::Sent.new(made.made_at, Bytes.new(64, 7_u8))).should be_false
    end
  end
end

describe "GET /pair and the accepted poll with a statement (plan 2622, HK2)" do
  it "carry the statement the host holds for its root" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      held = hst_held(home, host.host_key.pair)
      host.host_statement = held
      json = hst_pair_json(host, gate)
      json["host_statement"]["made_at"].as_i64.should eq(held.sent.made_at)
      Base64.decode(json["host_statement"]["signature"].as_s).should eq(held.sent.signature)
    end
  end

  it "carry none when the host holds none, or holds one for another root" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      hst_pair_json(host, gate)["host_statement"]?.should be_nil
      host.host_statement = hst_held(hst_signer("other"), host.host_key.pair)
      hst_pair_json(host, gate)["host_statement"]?.should be_nil
    end
  end

  it "carry none for a person's pairing" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      host.host_statement = hst_held(home, host.host_key.pair)
      response = OnChannel.get("#{host.base_url}#{Burl::Serve::Host::PAIR_ROUTE}?kind=person", headers: HTTP::Headers{HST_CODE_HEADER => gate.code})
      if response.status_code == 200
        JSON.parse(response.body)["host_statement"]?.should be_nil
      end
    end
  end
end

describe "the asker's check of a statement (plan 2622, HK2)" do
  it "passes a statement home's root made for the host key that answered" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      host.host_statement = hst_held(home, host.host_key.pair)
      identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code, pin: false)
      met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
      met.statement.should_not be_nil
      Burl::Serve::Client.check_statement!(met, identity.public_key)
    end
  end

  it "stops at a statement made for another host key than the one that answered" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      host.host_statement = hst_held(home, Burl::Serve::HostKeyPair.generate)
      identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code, pin: false)
      met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
      expect_raises(Burl::Serve::Client::StatementRefused, Burl::Serve::Client.statement_refused(home.root.name)) do
        Burl::Serve::Client.check_statement!(met, identity.public_key)
      end
    end
  end

  it "stops at a statement another root made" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      other = hst_signer("nixos")
      host.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint,
        Burl::Serve::HostStatement.make(other, host.host_key.pair, Time.utc.to_unix))
      identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code, pin: false)
      met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
      expect_raises(Burl::Serve::Client::StatementRefused) { Burl::Serve::Client.check_statement!(met, identity.public_key) }
    end
  end

  it "stops at a statement when no host key was proved to check it against" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      host.host_statement = hst_held(home, host.host_key.pair)
      met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
      expect_raises(Burl::Serve::Client::StatementRefused) { Burl::Serve::Client.check_statement!(met, nil) }
    end
  end

  it "passes a home that sends no statement, as before" do
    home = hst_signer("nixos")
    hst_with_home(home) do |host, gate, _db|
      identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code, pin: false)
      met = Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url))
      met.statement.should be_nil
      Burl::Serve::Client.check_statement!(met, identity.public_key)
    end
  end
end

describe "the phone's pairing with a statement (plan 2622, HK2)" do
  it "keeps home's host key and asks, once the word matches, at a home whose statement checks" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        host.host_statement = hst_held(home, host.host_key.pair)
        checking = Burl::PhoneEngine.pair_meet(host.base_url, gate.code)
        Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).should_not be_nil
        host.pair_requests.size.should eq(1)
        hst_pin.should eq(host.host_key.pair.fingerprint)
      end
    end
  end

  it "keeps no host key and sends nothing when the statement names another host key" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        host.host_statement = hst_held(home, Burl::Serve::HostKeyPair.generate)
        checking = Burl::PhoneEngine.pair_meet(host.base_url, gate.code)
        expect_raises(Burl::Serve::Client::StatementRefused, Burl::Serve::Client.statement_refused(home.root.name)) do
          Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone)
        end
        host.pair_requests.should be_empty
        hst_pin.should be_nil
      end
    end
  end
end

describe "the accepted poll's statement (plan 2622, HK2)" do
  it "is taken when it names the same root and host key, made no earlier" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        host.host_statement = hst_held(home, host.host_key.pair)
        checking = Burl::PhoneEngine.pair_meet(host.base_url, gate.code)
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        host.accept_pair!(host.pair_requests.first.id, home)
        Burl::Serve::Client.pair_poll(host.base_url, asking.ticket, phone.root.fingerprint).status.should eq("accepted")
      end
    end
  end

  it "is refused, and nothing kept, when it names another host key" do
    hst_env do |app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        host.host_statement = hst_held(home, host.host_key.pair)
        checking = Burl::PhoneEngine.pair_meet(host.base_url, gate.code)
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        host.accept_pair!(host.pair_requests.first.id, home)
        host.host_statement = hst_held(home, Burl::Serve::HostKeyPair.generate)
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("not-signed")
        Burl::PhoneEngine.paired(app, app).should be_nil
      end
    end
  end

  it "is refused when it was made earlier than the one /pair sent" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        now = Time.utc.to_unix
        host.host_statement = hst_held(home, host.host_key.pair, now)
        checking = Burl::PhoneEngine.pair_meet(host.base_url, gate.code)
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        host.accept_pair!(host.pair_requests.first.id, home)
        host.host_statement = hst_held(home, host.host_key.pair, now - 60)
        expect_raises(Burl::Serve::Client::StatementRefused) do
          Burl::Serve::Client.pair_poll(host.base_url, asking.ticket, phone.root.fingerprint)
        end
      end
    end
  end

  it "is refused when /pair sent a statement and the accepted answer carries none" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        host.host_statement = hst_held(home, host.host_key.pair)
        checking = Burl::PhoneEngine.pair_meet(host.base_url, gate.code)
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        host.accept_pair!(host.pair_requests.first.id, home)
        host.host_statement = nil
        expect_raises(Burl::Serve::Client::StatementRefused) do
          Burl::Serve::Client.pair_poll(host.base_url, asking.ticket, phone.root.fingerprint)
        end
      end
    end
  end
end

# A signer for `inner`'s root that counts its signatures and refuses the
# ones whose number is in `refuse`.
private def hst_counting(inner : Burl::Identity::DeviceSigner, count : Array(Int32), refuse : Array(Int32) = [] of Int32) : Burl::Identity::DeviceSigner
  Burl::Identity::DeviceSigner.new(inner.root, ->(data : Bytes) {
    count[0] += 1
    raise "refused" if refuse.includes?(count[0])
    inner.@sign_data.call(data)
  })
end

describe "the statement a home reads at Serve start (plan 2622, HK2)" do
  it "is the stored one when it verifies for this root and host key, and nil otherwise, with nothing signed" do
    hst_with_config do |_config|
      root = hst_signer("nixos")
      pair = Burl::Serve::HostKeyPair.generate
      Burl::Serve::HostStatement.stored(root.root, pair).should be_nil
      made = Burl::Serve::HostStatement.load(root, pair)
      Burl::Serve::HostStatement.stored(root.root, pair).should eq(made)
      Burl::Serve::HostStatement.stored(root.root, Burl::Serve::HostKeyPair.generate).should be_nil
      Burl::Serve::HostStatement.stored(hst_signer("nixos").root, pair).should be_nil
    end
  end
end

# Home met as 1.84 meets it: that burl asks to pair whether or not home has
# signed its key, and Accept signs it then.
private def hst_older_meet(host : Burl::Serve::Host, gate : Burl::Serve::Gate) : Burl::PhoneEngine::PairChecking
  identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code, pin: false)
  Burl::PhoneEngine::PairChecking.new(Burl::Serve::Client.pair_home(host.base_url, gate.code, met: OnChannel.met(host.base_url)), identity.fingerprint,
    host.base_url, identity.public_key)
end

describe "Accept and the statement (plan 2622, HK2)" do
  it "signs one after the half when none is held, keeps it, and the poll carries it to an asker /pair sent none" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        checking = hst_older_meet(host, gate)
        checking.home.statement.should be_nil
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        count = [0]
        host.accept_pair!(host.pair_requests.first.id, hst_counting(home, count))
        count[0].should eq(2)
        held = host.host_statement.not_nil!
        held.root.should eq(home.root.fingerprint)
        Burl::Serve::HostStatement.verify?(home.root, host.host_key.pair.public_key, held.sent).should be_true
        Burl::Serve::HostStatement.stored(home.root, host.host_key.pair).should eq(held.sent)
        Burl::Serve::Client.pair_poll(host.base_url, asking.ticket, phone.root.fingerprint).status.should eq("accepted")
      end
    end
  end

  # SIGNBTN: burl-ui's Serve panel passes `statement: false` while its own
  # button is signing the statement, so the person is asked for one.
  it "signs only the half when told to make no statement" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        checking = hst_older_meet(host, gate)
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        count = [0]
        host.accept_pair!(host.pair_requests.first.id, hst_counting(home, count), statement: false)
        count[0].should eq(1)
        host.host_statement.should be_nil
        Burl::Serve::HostStatement.stored(home.root, host.host_key.pair).should be_nil
        Burl::Serve::Client.pair_poll(host.base_url, asking.ticket, phone.root.fingerprint).status.should eq("accepted")
      end
    end
  end

  it "signs only the half when a stored statement verifies" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        stored = Burl::Serve::HostStatement.load(home, host.host_key.pair)
        checking = hst_older_meet(host, gate)
        Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        count = [0]
        host.accept_pair!(host.pair_requests.first.id, hst_counting(home, count))
        count[0].should eq(1)
        host.host_statement.not_nil!.sent.should eq(stored)
      end
    end
  end

  it "is complete when the statement's signature is refused, and holds no statement" do
    hst_env do |_app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        checking = hst_older_meet(host, gate)
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        count = [0]
        host.accept_pair!(host.pair_requests.first.id, hst_counting(home, count, refuse: [2]))
        host.host_statement.should be_nil
        Burl::Serve::Client.pair_poll(host.base_url, asking.ticket, phone.root.fingerprint).status.should eq("accepted")
      end
    end
  end

  it "stops before Paired is written when the poll's statement does not verify and /pair sent none" do
    hst_env do |app|
      phone = hst_signer("Galaxy S24")
      home = hst_signer("nixos")
      hst_with_home(home) do |host, gate, _db|
        checking = hst_older_meet(host, gate)
        asking = Burl::PhoneEngine.pair_send(checking, hst_word(checking.home), phone).not_nil!
        host.accept_pair!(host.pair_requests.first.id, home)
        host.host_statement = hst_held(home, Burl::Serve::HostKeyPair.generate)
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("not-signed")
        Burl::PhoneEngine.paired(app, app).should be_nil
      end
    end
  end
end
