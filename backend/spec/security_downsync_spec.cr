require "./spec_helper"
require "../src/burl/phone_pair"

# Which machine a paired phone takes for its home, and what a pull leaves
# behind when it stops halfway. Homes are real Serve hosts on loopback, as
# in phone_pairings_spec. Helpers are prefixed `sdown_`, since every
# backend spec shares one binary.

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
      spec_sign_key!(host, signer)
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
  asking = spec_phone_send(connected, phone).not_nil!
  home.host.accept_pair!(asking.ticket.id, home.signer)
  Burl::PhoneEngine.pair_poll(store, dir, asking, phone).should eq("accepted")
end

# A server on `ip` that answers GET /nonce and GET /host as a home does,
# proving `key` and naming `notebook`. It checks no signature and has no
# other route. With `signer`, /host also offers `key`'s pair, signs
# its reply with it and says `signer` signed it, as a current home does; without, it is an older
# home that offers neither.
private def sdown_proves(ip : String, key : Burl::Serve::HostKey, notebook : String, signer : Burl::Identity::DeviceSigner? = nil, &)
  answers = ->(context : HTTP::Server::Context) do
    request = context.request
    if signer.nil? && (nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?)
      context.response.headers[Burl::Serve::Host::PROOF_HEADER] = key.proof(nonce)
    end
    case request.path
    when Burl::Serve::Host::SIGNED_NONCE_ROUTE
      context.response.print Random::Secure.hex(16)
    when "/host"
      context.response.content_type = "application/json"
      answer = {"v" => JSON::Any.new(1), "name" => JSON::Any.new("nixos"), "notebook" => JSON::Any.new(notebook)}
      answer["key"] = JSON::Any.new(key.hex) unless signer
      if signer
        sent = Burl::Serve::HostStatement.make(signer, key.pair, 1_800_000_000_i64)
        answer["statement"] = JSON::Any.new({"made_at"   => JSON::Any.new(sent.made_at),
                                             "signature" => JSON::Any.new(Base64.strict_encode(sent.signature))})
        answer["host_public_key"] = JSON::Any.new(Base64.strict_encode(key.pair.public_key))
        context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] =
          key.pair.sign_reply("GET", "/host", 200, request.headers[Burl::Serve::Host::NONCE_HEADER]? || "")
      end
      context.response.print(answer.to_json)
    else
      context.response.status_code = 404
    end
    nil
  end
  server = signer ? StandIn.on_channel(key.pair, &answers) : StandIn.older(&answers)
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
    engine.sync(paired.address, Burl::PhoneEngine.credential(dir, store, phone, paired.address), note)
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
        sdown_proves("127.0.0.2", Burl::Serve::HostKey.generate, home.notebook, sdown_signer("nixos")) do |elsewhere|
          sdown_readdress!(app, dir, elsewhere)
          Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should be_nil
          expect_raises(Burl::Serve::Client::Unverified, "#{elsewhere} is not nixos. Nothing was fetched.") do
            sdown_sync(app, dir, phone, home.active.stable_id)
          end
          Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should be_nil
        end
      end
    end
  end

  # The control: a host there that proves the paired key, and offers a
  # new key as a current home does, is taken for home, pinned, and asked
  # for its roots, which this stand-in lacks.
  it "goes on at a never-seen address whose host proves the paired key" do
    sdown_env do |app|
      phone = sdown_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      host_key = Burl::Serve::HostKey.generate
      signer = sdown_signer("nixos")
      sdown_home(signer, host_key) do |home|
        sdown_add(home, app, dir, phone)
        sdown_proves("127.0.0.2", host_key, home.notebook, signer) do |elsewhere|
          sdown_readdress!(app, dir, elsewhere)
          refused = expect_raises(Burl::Serve::Client::Refused) do
            sdown_sync(app, dir, phone, home.active.stable_id)
          end
          refused.status.should eq(404)
          Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should eq(host_key.pair.fingerprint)
        end
      end
    end
  end

  # The same address served as an older home serves it, with no channel: the
  # sync stops there with the update sentence before anything is asked.
  it "stops at a never-seen older home with the update sentence, and pins nothing" do
    sdown_env do |app|
      phone = sdown_signer("Galaxy S24")
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      host_key = Burl::Serve::HostKey.generate
      sdown_home(sdown_signer("nixos"), host_key) do |home|
        sdown_add(home, app, dir, phone)
        sdown_proves("127.0.0.2", host_key, home.notebook) do |elsewhere|
          sdown_readdress!(app, dir, elsewhere)
          expect_raises(Burl::Serve::Client::HomeNeedsUpdate, Burl::Serve::Client.sync_needs_update("nixos")) do
            sdown_sync(app, dir, phone, home.active.stable_id)
          end
          Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should be_nil
        end
      end
    end
  end

  # A credential that keeps no name for home (the desk's) says the line a
  # named fingerprint gets.
  it "names both fingerprints when the credential keeps no name for home" do
    sdown_env do |_app|
      paired_with = Burl::Serve::HostKey.generate.fingerprint
      sdown_proves("127.0.0.2", other = Burl::Serve::HostKey.generate, "nb", sdown_signer("nixos")) do |elsewhere|
        credential = Burl::Serve::Client::Signed.new(sdown_signer("Galaxy S24"), paired_with)
        expect_raises(Burl::Serve::Client::Unverified,
          "#{elsewhere} offered #{other.pair.fingerprint} and you named #{paired_with}. Nothing was fetched") do
          Burl::Serve::Client.authenticate(elsewhere, credential)
        end
      end
    end
  end

  it "names both fingerprints when a person named one, whatever the credential keeps" do
    sdown_env do |_app|
      named = Burl::Serve::HostKey.generate.fingerprint
      sdown_proves("127.0.0.2", other = Burl::Serve::HostKey.generate, "nb", sdown_signer("nixos")) do |elsewhere|
        credential = Burl::Serve::Client::Signed.new(sdown_signer("Galaxy S24"), named, "lenovo")
        expect_raises(Burl::Serve::Client::Unverified,
          "#{elsewhere} offered #{other.pair.fingerprint} and you named #{named}. Nothing was fetched") do
          Burl::Serve::Client.authenticate(elsewhere, credential, expect: named)
        end
      end
    end
  end
end

private SDOWN_PEER = "SHA256:phone"

# A home with Work > Log, a phone fork of Work, and the payload of a
# second sync after home edited: the live tree the phone would switch to.
private def sdown_live(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    work = notes.create(nil, "Work", body: "w1")
    log = notes.create(work.id, "Log", body: "line 1")
    home.save
    with_scratch_path do |phone_path|
      first = Burl::Fork.write!(home, work.id, phone_path)
      phone = Burl::Database.open(phone_path)
      begin
        notes.append_body(log.id, "line 2")
        home.save
        with_scratch_path do |fresh_path|
          result = Burl::Fork.write!(home, work.id, fresh_path)
          fresh = Burl::Database.open(fresh_path)
          begin
            payload = Burl::SyncExchange.down(home, SDOWN_PEER, work.stable_id,
              held_roots: [first.root], fork: fresh, copy_id: result.copy_id)
            Burl::SyncExchange.apply!(phone, payload)
            yield phone, payload.live.not_nil!, first.copy_id, result.copy_id
          ensure
            fresh.close
          end
        end
      ensure
        phone.close
      end
    end
  end
end

describe "Burl::SyncExchange.switch! that stops before the checkout" do
  it "leaves the copy the fork it was when a row of the live tree cannot be written" do
    sdown_live do |phone, live, was, _now|
      Burl::Copies.own_copy_id(phone.db).should eq(was)
      bytes = "not a filename".to_slice
      digest = Burl::Attachments.content_digest(bytes)
      first = live.notes[0]
      bad = Burl::SyncExchange::NoteRow.new(first.stable_id, first.created_at, first.updated_at, first.view,
        [Burl::SyncExchange::AttachmentRow.new("a/b", "text/plain", digest)])
      crafted = Burl::SyncExchange::Live.new(live.copy_id, live.root, live.objects, [bad] + live.notes[1..],
        live.retired, live.identity, live.write_conflicts)
      tree = phone.merkle.root_hash
      expect_raises(Exception) do
        Burl::SyncExchange.switch!(phone, crafted) { |_hash| bytes }
      end
      # The checkout did not happen: the rows are the old tree.
      phone.merkle.root_hash.should eq(tree)
      # So the copy must still say it is the fork it was.
      Burl::Copies.own_copy_id(phone.db).should eq(was)
      phone.merkle.root_hash_named("fork:#{was}").should_not be_nil
      phone.merkle.root_hash_named("fork:#{live.copy_id}").should be_nil
    end
  end

  # The control: the same live tree as home sent it switches the copy.
  it "moves the copy onto the new fork when every row can be written" do
    sdown_live do |phone, live, was, now|
      Burl::SyncExchange.switch!(phone, live) { |hash| raise "no bytes asked for, got #{hash}" }
      now.should_not eq(was)
      Burl::Copies.own_copy_id(phone.db).should eq(now)
      phone.merkle.root_hash.should eq(live.root)
      phone.merkle.root_hash_named("fork:#{now}").should eq(live.root)
    end
  end
end

# A server that answers every request 200 with `sent`, gzip encoded,
# while saying its decoded length is `announced`. The digest it states is
# the digest of what it sends.
private def sdown_sends(sent : Bytes, announced : Int32, &)
  packed = IO::Memory.new
  Compress::Gzip::Writer.open(packed) { |gzip| gzip.write(sent) }
  digest = OpenSSL::Digest.new("SHA256").update(sent).final.hexstring
  server = StandIn.on_channel do |context|
    context.request.body.try(&.skip_to_end)
    answer = context.response
    answer.headers["Content-Encoding"] = "gzip"
    answer.headers[Burl::Serve::Host::RAW_LENGTH_HEADER] = announced.to_s
    answer.headers[Burl::Serve::Host::DIGEST_HEADER] = digest
    answer.headers[Burl::Serve::Host::COPY_HEADER] = "c" * 32
    answer.write(packed.to_slice)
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

private SDOWN_ANNOUNCED = 1024
private SDOWN_CODE      = "000000"

# Two mebibytes that pack to a few kilobytes.
private def sdown_long : Bytes
  Bytes.new(2 * 1024 * 1024, '0'.ord.to_u8)
end

describe "Burl::Serve::Client and an answer longer than its announced length" do
  it "stops reading a tree by diff at the announced length" do
    sdown_sends(sdown_long, SDOWN_ANNOUNCED) do |url|
      seen = 0_i64
      expect_raises(Burl::Serve::Client::Corrupt, "#{url} sent more than it said it would. Nothing was kept.") do
        Burl::Serve::Client.sync_tree(url, SDOWN_CODE, [] of String, [] of String,
          progress: ->(got : Int64, _total : Int64?) { seen = got; nil })
      end
      seen.should be <= SDOWN_ANNOUNCED
    end
  end

  it "stops reading a fork at the announced length and keeps no file" do
    sdown_sends(sdown_long, SDOWN_ANNOUNCED) do |url|
      with_scratch_path do |destination|
        seen = 0_i64
        expect_raises(Burl::Serve::Client::Corrupt) do
          Burl::Serve::Client.fork(url, SDOWN_CODE, "note", destination, gzip: true,
            progress: ->(got : Int64, _total : Int64) { seen = got; true })
        end
        seen.should be <= SDOWN_ANNOUNCED
        File.exists?(destination).should be_false
        File.exists?(File.join(Burl::Serve::Client.pull_dir_for(destination), "fork.part")).should be_false
      end
    end
  end

  it "stops reading an attachment at the announced length" do
    sdown_sends(sdown_long, SDOWN_ANNOUNCED) do |url|
      expect_raises(Burl::Serve::Client::Corrupt) do
        Burl::Serve::Client.blob?(url, SDOWN_CODE, "ab" * 32)
      end
    end
  end

  it "stops reading a snapshot at the announced length" do
    sdown_sends(sdown_long, SDOWN_ANNOUNCED) do |url|
      with_scratch_path do |destination|
        seen = 0_i64
        expect_raises(Burl::Serve::Client::Corrupt) do
          Burl::Serve::Client.fetch(url, SDOWN_CODE, destination,
            progress: ->(got : Int64, _total : Int64?) { seen = got; nil })
        end
        seen.should be <= SDOWN_ANNOUNCED
        File.exists?(destination).should be_false
      end
    end
  end

  # The controls: an answer as long as it says is read whole.
  it "reads a fork whose length is the one announced" do
    sent = sdown_long
    sdown_sends(sent, sent.size) do |url|
      with_scratch_path do |destination|
        forked = Burl::Serve::Client.fork(url, SDOWN_CODE, "note", destination, gzip: true)
        forked.bytes.should eq(sent.size)
        File.size(destination).should eq(sent.size)
      end
    end
  end

  it "reads an attachment whose length is the one announced" do
    sent = sdown_long
    sdown_sends(sent, sent.size) do |url|
      Burl::Serve::Client.blob?(url, SDOWN_CODE, "ab" * 32).should eq(sent)
    end
  end
end
