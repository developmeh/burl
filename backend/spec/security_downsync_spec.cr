require "./spec_helper"
require "../src/burl/phone_pair"

# Which machine a paired phone takes for its home. Homes are real Serve
# hosts on loopback, as in phone_pairings_spec. Helpers are prefixed
# `sdown_`, since every backend spec shares one binary.

private def sdown_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private record SdownHome, db : Burl::Database, host : Burl::Serve::Host, gate : Burl::Serve::Gate,
  signer : Burl::Identity::DeviceSigner, active : Burl::Note do
  def notebook : String
    Burl::Identity::Link.notebook_of(db.db).not_nil!
  end
end

private def sdown_env(&)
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

# A home serving one notebook, signed by `signer`, with the host key
# `host_key`.
private def sdown_home(signer : Burl::Identity::DeviceSigner,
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
        stopped: ->(_fp : String) { false }, pairing: true, host_key: host_key)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield SdownHome.new(db, host, gate, signer, active)
      ensure
        host.close
      end
    end
  end
end

# Connect, pull, Accept at home and poll: the notebook in `dir` is paired.
private def sdown_add(home : SdownHome, store : String, dir : String, phone : Burl::Identity::DeviceSigner) : Nil
  code = home.gate.code
  connected = Burl::PhoneEngine.connect(home.host.base_url, code, store, phone)
  Burl::PhoneEngine.pull_first(home.host.base_url, code, home.active.stable_id, File.join(dir, "phone.burl"))
  asking = connected.asking.not_nil!
  home.host.accept_pair!(asking.ticket.id, home.signer)
  Burl::PhoneEngine.pair_poll(store, dir, asking, phone).should eq("accepted")
end

# A server on `ip` that answers GET /nonce and GET /host as a home does,
# proving `key` and naming `notebook`. It checks no signature and has no
# other route.
private def sdown_proves(ip : String, key : Burl::Serve::HostKey, notebook : String, &)
  server = HTTP::Server.new do |context|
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
  bound = server.bind_tcp(ip, 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://#{ip}:#{bound.port}"
  ensure
    server.close
  end
end

# Points the pairing the notebook in `dir` uses at `address`, as the
# record would read after its address was changed.
private def sdown_readdress!(store : String, dir : String, address : String) : Nil
  was = Burl::PhoneEngine.paired(dir, store).not_nil!
  moved = Burl::PhoneEngine::Paired.new(was.home_fingerprint, was.home_name, was.home_public_key,
    was.host_fingerprint, address, was.since, was.notebook)
  File.write(File.join(store, Burl::PhoneEngine::PAIRINGS_DIR, was.key.file_name), moved.to_json)
  Burl::PhoneEngine.paired(dir, store).not_nil!.address.should eq(address)
end

# One signed sync of the notebook in `dir` to the address its pairing
# holds.
private def sdown_sync(store : String, dir : String, phone : Burl::Identity::DeviceSigner, note : String) : Nil
  engine = Burl::PhoneEngine.open(File.join(dir, "phone.burl"), "Galaxy S24", store)
  begin
    paired = Burl::PhoneEngine.paired(dir, store).not_nil!
    engine.sync(paired.address, Burl::PhoneEngine.credential(dir, store, phone), note)
  ensure
    engine.close
  end
end

describe "Burl::PhoneEngine#sync, signed, and the host it paired with" do
  # 127.0.0.2 is an address this phone has never pinned: the pin store is
  # keyed by host, and every home above is 127.0.0.1.
  it "stops at a never-seen address whose host proves a key other than the one paired, and pins nothing" do
    sdown_env do |app|
      phone = sdown_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      sdown_home(sdown_signer("nixos")) do |home|
        sdown_add(home, app, dir, phone)
        sdown_proves("127.0.0.2", Burl::Serve::HostKey.generate, home.notebook) do |elsewhere|
          sdown_readdress!(app, dir, elsewhere)
          Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should be_nil
          expect_raises(Burl::Serve::Client::Unverified) do
            sdown_sync(app, dir, phone, home.active.stable_id)
          end
          Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should be_nil
        end
      end
    end
  end

  # The control: a host there that proves the paired key is taken for
  # home, pinned, and asked for its roots, which this stand-in lacks.
  it "goes on at a never-seen address whose host proves the paired key" do
    sdown_env do |app|
      phone = sdown_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      host_key = Burl::Serve::HostKey.generate
      sdown_home(sdown_signer("nixos"), host_key) do |home|
        sdown_add(home, app, dir, phone)
        sdown_proves("127.0.0.2", host_key, home.notebook) do |elsewhere|
          sdown_readdress!(app, dir, elsewhere)
          refused = expect_raises(Burl::Serve::Client::Refused) do
            sdown_sync(app, dir, phone, home.active.stable_id)
          end
          refused.status.should eq(404)
          Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should eq(host_key.fingerprint)
        end
      end
    end
  end
end
