require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/phone_engine"
require "../src/burl/phone_pair"

# Plan 2622, CH3: the pin and pairing files burl 1.84.0 leaves behind are
# read as they are. The texts below were written by the 1.84.0 release's own
# code, for a phone paired with one computer and with two, on 2026-12-22.
# Their keys are made from the fixed seeds here and are used for nothing
# else.

private F184_ONE_NAME = "a250768ed95b962f5fc64d9286dd6ff8-d0f85e97afe6b932a73cbd89c6f45c27.json"
private F184_ONE      = %({"home_fingerprint":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","home_name":"nixos","home_public_key":"1UIH2hlJd9z0atv+wrwudbUtWopCGE/t/cAAJPDj6No=","host_fingerprint":"SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0","address":"http://127.0.0.1:41567","since":"2026-12-22T11:31:34Z","notebook":"d0f85e97afe6b932a73cbd89c6f45c27","hosts":[{"host_fingerprint":"SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0","address":"http://127.0.0.1:41567","new_fingerprint":"v2:X4Aegh3ACPV3IVOfYWxNWCSgg5DcF3u0JAddMWSnVf4","root":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","made_at":1800000000}]})
private F184_TWO_NAME = "a250768ed95b962f5fc64d9286dd6ff8-a51266e0e2d25bdda554e63f0e2f160b.json"
private F184_TWO      = %({"home_fingerprint":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","home_name":"nixos","home_public_key":"1UIH2hlJd9z0atv+wrwudbUtWopCGE/t/cAAJPDj6No=","host_fingerprint":"SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0","address":"http://127.0.0.1:38069","since":"2026-12-22T11:31:34Z","notebook":"a51266e0e2d25bdda554e63f0e2f160b","hosts":[{"host_fingerprint":"SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0","address":"http://127.0.0.1:38069","new_fingerprint":"v2:X4Aegh3ACPV3IVOfYWxNWCSgg5DcF3u0JAddMWSnVf4","root":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","made_at":1800000000},{"host_fingerprint":"SHA256:d07BxKRw4kfOeGlEWNdBxVsmSzUsonwDTEKsjcP7OuE","address":"http://127.0.0.2:37261","new_fingerprint":"v2:AZmYCYBsMYv8d8T0KpTAytXNZpo0nRvYgQ7MJ+dTi5E","root":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","made_at":1800000000}]})
private F184_BOUND    = %({"home_fingerprint":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","notebook":"d0f85e97afe6b932a73cbd89c6f45c27"})

private F184_PINS = <<-TEXT
  127.0.0.1 SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0
  127.0.0.2 SHA256:d07BxKRw4kfOeGlEWNdBxVsmSzUsonwDTEKsjcP7OuE

  TEXT
# With no root kept, a line ends in two dashes.
private F184_KEYS = "127.0.0.1 SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0 v2:X4Aegh3ACPV3IVOfYWxNWCSgg5DcF3u0JAddMWSnVf4 - -\n"

# With home's root known, the line names it and when it signed.
private F184_ROOTED = "127.0.0.1 SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0 v2:X4Aegh3ACPV3IVOfYWxNWCSgg5DcF3u0JAddMWSnVf4 SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo 1800000000\n"

# The statement 1.84.0 keeps on home for its own key: an Accept there makes it.
private F184_STATEMENT = %({"root":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","host":"v2:X4Aegh3ACPV3IVOfYWxNWCSgg5DcF3u0JAddMWSnVf4","made_at":1797941981,"signature":"iQfx0PhvnEEjgYw2lnJtAiq1Ree9Ph5gZaZta0bbMhZCph76aMrDq6SfJaIZ97nu/B4OBMJHyBVyTddu3tecDQ=="})

# What burl 1.83.0 left on a phone it paired, before a home had a new key:
# the record names no computer list, and nothing holds a new key.
private F183_NAME  = "a250768ed95b962f5fc64d9286dd6ff8-3ebbaf946711a715fbf45871cfb038b3.json"
private F183_PHONE = %({"home_fingerprint":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","home_name":"nixos","home_public_key":"1UIH2hlJd9z0atv+wrwudbUtWopCGE/t/cAAJPDj6No=","host_fingerprint":"SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0","address":"http://127.0.0.1:33331","since":"2026-12-22T15:53:39Z","notebook":"3ebbaf946711a715fbf45871cfb038b3"})
private F183_BOUND = %({"home_fingerprint":"SHA256:AVClTvWgXEolKWcHEcUxJSIs44sDGtNJ5xliK7332fo","notebook":"3ebbaf946711a715fbf45871cfb038b3"})
private F183_PINS  = "127.0.0.1 SHA256:7CkSUsldeJgfWS7/QZzjS/AZ1MF8HeAXd1QsqCeJZi0\n"

private def f184_signer(name : String, byte : UInt8) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.from_raw_private_key(Bytes.new(32, byte))
  raw = key.raw_public_key
  Burl::Identity::DeviceSigner.new(Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, ""), ->(data : Bytes) { key.sign(data) })
end

private def f184_host_key(byte : UInt8) : Burl::Serve::HostKey
  Burl::Serve::HostKey.new(Bytes.new(32, byte), Burl::Serve::HostKeyPair.from_seed(Bytes.new(32, byte + 1)))
end

private F184_PHONE  = f184_signer("Galaxy S24", 11_u8)
private F184_HOME   = f184_signer("nixos", 21_u8)
private F184_FIRST  = f184_host_key(31_u8)
private F184_SECOND = f184_host_key(41_u8)

private def f184_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  before = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = before
    end
  end
end

# What `key`'s computer proves at /host: both keys, or its new one alone.
private def f184_identity(key : Burl::Serve::HostKey, old : Bool) : Burl::Serve::Client::Identity
  Burl::Serve::Client::Identity.new(old ? key.key : nil, old ? key.fingerprint : key.pair.fingerprint, "nixos", nil,
    key.pair.public_key, nil)
end

# The record in `text`, as the phone's store gives it back.
private def f184_record(store : String, name : String, text : String) : Burl::PhoneEngine::Paired
  dir = File.join(store, Burl::PhoneEngine::PAIRINGS_DIR)
  Dir.mkdir_p(dir)
  File.write(File.join(dir, name), text)
  Burl::PhoneEngine.pairings(store).find! { |kept| kept.key.file_name == name }
end

private def f184_text(store : String, name : String) : String
  File.read(File.join(store, Burl::PhoneEngine::PAIRINGS_DIR, name))
end

describe "a pairing record burl 1.84.0 wrote (plan 2622, CH3)" do
  it "is found under its name, and written back as it was, every field kept" do
    f184_env do |app|
      { {F184_ONE_NAME, F184_ONE, 1}, {F184_TWO_NAME, F184_TWO, 2} }.each do |name, text, computers|
        paired = f184_record(app, name, text)
        paired.hosts.size.should eq(computers)
        paired.home_fingerprint.should eq(F184_HOME.root.fingerprint)
        Burl::PhoneEngine.pairing(app, paired.key).should_not be_nil
        Burl::PhoneEngine.keep_record!(app, paired)
        f184_text(app, name).should eq(text)
      end
    end
  end

  it "knows each of its computers, with both keys and with the new one alone, and no other" do
    f184_env do |app|
      paired = f184_record(app, F184_TWO_NAME, F184_TWO)
      pins = Burl::PhoneEngine::RecordPins.new(app, paired.key)
      {F184_FIRST, F184_SECOND}.zip(paired.hosts) do |key, kept|
        {true, false}.each do |old|
          identity = f184_identity(key, old)
          kept.keeps?(identity).should be_true
          seen = pins.recognized(kept.address, identity)
          seen.fingerprint.should eq(kept.host_fingerprint)
          pins.meet!(kept.address, seen).matched?.should be_true
        end
      end
      first, second = paired.hosts
      first.keeps?(f184_identity(F184_SECOND, true)).should be_false
      second.keeps?(f184_identity(F184_FIRST, false)).should be_false
      f184_text(app, F184_TWO_NAME).should eq(F184_TWO)
    end
  end

  # The phone pairs here and then gets the record 1.84.0 wrote for the same
  # keys, with this run's port and notebook in it.
  it "syncs with no code, and stays as it was" do
    f184_env do |app|
      with_test_db do |db|
        active = Burl::Notes.new(db.db).create(nil, "Active", body: "one")
        db.save
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, F184_HOME.root) }
        with_scratch_path(".spool") do |spool|
          Dir.mkdir_p(spool)
          gate = Burl::Serve::Gate.new
          host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
            home_root: -> { F184_HOME.root.as(Burl::Identity::Root?) }, host_key: F184_FIRST)
          spec_sign_key!(host, F184_HOME)
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            url = host.base_url
            connected = Burl::PhoneEngine.connect(url, gate.code, app, F184_PHONE, app)
            Burl::PhoneEngine.pull_first(url, gate.code, active.stable_id, File.join(app, "phone.burl"))
            asking = spec_phone_send(connected, F184_PHONE).not_nil!
            host.accept_pair!(asking.ticket.id, F184_HOME)
            Burl::PhoneEngine.pair_poll(app, app, asking, F184_PHONE).should eq("accepted")

            now = Burl::PhoneEngine.paired(app, app).not_nil!
            notebook = now.notebook.not_nil!
            fit = ->(text : String) { text.gsub("d0f85e97afe6b932a73cbd89c6f45c27", notebook).gsub("http://127.0.0.1:41567", url) }
            name = fit.call(F184_ONE_NAME)
            name.should eq(now.key.file_name)
            f184_record(app, name, fit.call(F184_ONE))
            File.write(File.join(app, Burl::PhoneEngine::REF_FILE), fit.call(F184_BOUND))

            engine = Burl::PhoneEngine.open(File.join(app, "phone.burl"), "Galaxy S24", app)
            begin
              engine.sync(url, Burl::PhoneEngine.credential(app, app, F184_PHONE, url), active.stable_id, home: F184_HOME.root)
            ensure
              engine.close
            end
            f184_text(app, name).should eq(fit.call(F184_ONE))
          ensure
            host.close
          end
        end
      end
    end
  end
end

describe "the pin files burl 1.84.0 wrote (plan 2622, CH3)" do
  it "match each computer by what is kept for it, and stay as they are" do
    with_scratch_path(".pins") do |dir|
      Dir.mkdir_p(dir)
      known, keys = File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
      File.write(known, F184_PINS)
      File.write(keys, F184_KEYS)
      meet = ->(url : String, identity : Burl::Serve::Client::Identity) do
        seen = Burl::Serve::KnownHostKeys.recognized_at(url, identity, [] of Burl::Identity::Root, known, keys)
        Burl::Serve::KnownHosts.check!(url, seen.fingerprint, known)
      end

      # Both keys kept for the first one, only the old key for the second.
      meet.call("http://127.0.0.1:7373", f184_identity(F184_FIRST, true)).matched?.should be_true
      meet.call("http://127.0.0.1:7373", f184_identity(F184_FIRST, false)).matched?.should be_true
      meet.call("http://127.0.0.2:7373", f184_identity(F184_SECOND, true)).matched?.should be_true
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { meet.call("http://127.0.0.2:7373", f184_identity(F184_SECOND, false)) }
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { meet.call("http://127.0.0.1:7373", f184_identity(F184_SECOND, true)) }
      File.read(known).should eq(F184_PINS)
      File.read(keys).should eq(F184_KEYS)
    end
  end
end

describe "what burl 1.84.0 kept with a root's signature (plan 2622, CH3)" do
  it "is home's statement for its key, read as it is" do
    with_scratch_path(".statement") do |path|
      File.write(path, F184_STATEMENT)
      Burl::Serve::HostStatement.stored(F184_HOME.root, F184_FIRST.pair, path).should_not be_nil
      Burl::Serve::HostStatement.stored(F184_HOME.root, F184_SECOND.pair, path).should be_nil
      File.read(path).should eq(F184_STATEMENT)
    end
  end

  it "is a key line that follows home to a later key its root signs for, and to no other" do
    with_scratch_path(".pins") do |dir|
      Dir.mkdir_p(dir)
      known, keys = File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
      File.write(known, F184_PINS)
      File.write(keys, F184_ROOTED)
      url, moved = "http://127.0.0.1:7373", F184_SECOND.pair
      seen = ->(by : Burl::Identity::DeviceSigner, made_at : Int64) do
        statement = Burl::Serve::HostStatement.make(by, moved, made_at)
        identity = Burl::Serve::Client::Identity.new(nil, moved.fingerprint, "nixos", nil, moved.public_key, statement)
        Burl::Serve::KnownHostKeys.recognized_at(url, identity, [F184_HOME.root], known, keys).fingerprint
      end
      seen.call(F184_HOME, 1_800_000_001_i64).should eq(F184_FIRST.fingerprint)
      seen.call(F184_HOME, 1_800_000_000_i64).should eq(moved.fingerprint)
      seen.call(f184_signer("nixos", 51_u8), 1_800_000_001_i64).should eq(moved.fingerprint)
    end
  end
end

private def f183_put!(app : String, url : String, notebook : String) : Nil
  fit = ->(text : String) { text.gsub("3ebbaf946711a715fbf45871cfb038b3", notebook).gsub("http://127.0.0.1:33331", url) }
  config = File.join(app, "config", "burl")
  FileUtils.rm_rf(File.join(app, Burl::PhoneEngine::PAIRINGS_DIR))
  File.delete?(File.join(config, "known_host_keys"))
  File.write(File.join(config, "known_hosts"), F183_PINS)
  File.write(File.join(app, Burl::PhoneEngine::REF_FILE), fit.call(F183_BOUND))
  f184_record(app, fit.call(F183_NAME), fit.call(F183_PHONE)).key.file_name.should eq(fit.call(F183_NAME))
end

private def f183_record(app : String) : String
  File.read(Dir.glob(File.join(app, Burl::PhoneEngine::PAIRINGS_DIR, "*.json")).first)
end

private F183_NOT_SIGNED = "nixos has not signed its key. Sign its key on nixos, then "

# A phone paired with home, holding a copy, with the files 1.83.0 wrote for
# the same keys put in place, this run's address and notebook in them.
# Yields the phone's folder, home, and a sync.
private def f183_phone(& : String, Burl::Serve::Host, Burl::Note, Proc(String, Burl::PhoneEngine::Synced) ->)
  f184_env do |app|
    with_test_db do |db|
      active = Burl::Notes.new(db.db).create(nil, "Active", body: "one")
      db.save
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, F184_HOME.root) }
      with_scratch_path(".spool") do |spool|
        Dir.mkdir_p(spool)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
          home_root: -> { F184_HOME.root.as(Burl::Identity::Root?) }, host_key: F184_FIRST)
        spec_sign_key!(host, F184_HOME)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          url = host.base_url
          connected = Burl::PhoneEngine.connect(url, gate.code, app, F184_PHONE, app)
          Burl::PhoneEngine.pull_first(url, gate.code, active.stable_id, File.join(app, "phone.burl"))
          asking = spec_phone_send(connected, F184_PHONE).not_nil!
          host.accept_pair!(asking.ticket.id, F184_HOME)
          Burl::PhoneEngine.pair_poll(app, app, asking, F184_PHONE).should eq("accepted")
          f183_put!(app, url, Burl::PhoneEngine.paired(app, app).not_nil!.notebook.not_nil!)
          sync = ->(at : String) do
            engine = Burl::PhoneEngine.open(File.join(app, "phone.burl"), "Galaxy S24", app)
            begin
              engine.sync(at, Burl::PhoneEngine.credential(app, app, F184_PHONE, at), active.stable_id, home: F184_HOME.root)
            ensure
              engine.close
            end
          end
          yield app, host, active, sync
        ensure
          host.close
        end
      end
    end
  end
end

describe "a phone burl 1.83.0 paired, updated together with home (plan 2622, CH7)" do
  it "syncs with no code once home's owner signed, and keeps home's new key under its root" do
    f183_phone do |app, host, _active, sync|
      sync.call(host.base_url)
      kept = Burl::PhoneEngine.paired(app, app).not_nil!.hosts.first
      {kept.host_fingerprint, kept.new_fingerprint, kept.root}
        .should eq({F184_FIRST.fingerprint, F184_FIRST.pair.fingerprint, F184_HOME.root.fingerprint})
      sync.call(host.base_url)
    end
  end

  it "says to sign home's key until then, at a sync and at a change of address, and keeps its record" do
    f183_phone do |app, host, _active, sync|
      before = f183_record(app)
      host.host_statement = nil
      expect_raises(Burl::Serve::Client::HomeNotSigned, "#{F183_NOT_SIGNED}sync again. Nothing was sent or fetched.") { sync.call(host.base_url) }
      moved = host.base_url.sub("127.0.0.1", "localhost")
      expect_raises(Burl::Serve::Client::HomeNotSigned, "#{F183_NOT_SIGNED}change the address again.") do
        Burl::PhoneEngine.move_address(app, app, moved, F184_PHONE)
      end
      f183_record(app).should eq(before)
      # The same phone goes on when it is signed.
      spec_sign_key!(host, F184_HOME)
      sync.call(host.base_url)
    end
  end

  it "stops at a computer whose statement is not by home's root, as at another computer" do
    f183_phone do |app, host, _active, sync|
      before = f183_record(app)
      other = Burl::Serve::HostStatement.make(f184_signer("nixos", 51_u8), F184_FIRST.pair, Time.utc.to_unix)
      host.host_statement = Burl::Serve::HostStatement::Held.new(F184_HOME.root.fingerprint, other)
      expect_raises(Burl::Serve::Client::OtherHost, "is not nixos. Nothing was fetched.") { sync.call(host.base_url) }
      Burl::PhoneEngine.move_address(app, app, host.base_url.sub("127.0.0.1", "localhost"), F184_PHONE)
        .should eq(Burl::PhoneEngine::AddressMove::Other)
      f183_record(app).should eq(before)
    end
  end

  # A computer that sends an old key has said which one it is.
  it "stops at a computer that sends another old key, as at another computer" do
    f183_phone do |app, host, _active, sync|
      notebook = Burl::PhoneEngine.paired(app, app).not_nil!.notebook.not_nil!
      old, pair = Burl::Serve::HostKey.generate, Burl::Serve::HostKeyPair.generate
      other = StandIn.on_channel(pair) do |context|
        next context.response.print(Random::Secure.hex(16)) if context.request.path == "/nonce"
        nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]
        context.response.headers[Burl::Serve::Host::PROOF_HEADER] = old.proof(nonce)
        context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = pair.sign_reply("GET", "/host", 200, nonce)
        context.response.print({"v" => 1, "name" => "nixos", "key" => old.hex, "notebook" => notebook,
                                "host_public_key" => Base64.strict_encode(pair.public_key)}.to_json)
      end
      port = other.bind_tcp("127.0.0.1", 0).port
      spawn { other.listen }
      Fiber.yield
      begin
        url, before = "http://127.0.0.1:#{port}", f183_record(app)
        Burl::PhoneEngine.move_address(app, app, url, F184_PHONE).should eq(Burl::PhoneEngine::AddressMove::Other)
        f183_record(app).should eq(before)
        f183_put!(app, url, notebook)
        before = f183_record(app)
        expect_raises(Burl::Serve::Client::OtherHost, "is not nixos. Nothing was fetched.") { sync.call(url) }
        f183_record(app).should eq(before)
      ensure
        other.close
      end
    end
  end

  it "takes home's new address before its first sync, and then syncs there" do
    f183_phone do |app, host, _active, sync|
      moved = host.base_url.sub("127.0.0.1", "localhost")
      Burl::PhoneEngine.move_address(app, app, moved, F184_PHONE).should eq(Burl::PhoneEngine::AddressMove::Same)
      kept = Burl::PhoneEngine.paired(app, app).not_nil!.hosts.first
      {kept.address, kept.host_fingerprint, kept.new_fingerprint}
        .should eq({moved, F184_FIRST.fingerprint, F184_FIRST.pair.fingerprint})
      sync.call(moved)
    end
  end
end
