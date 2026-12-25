require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/archive"
require "../src/burl/checkout"
require "../src/burl/proposals"
# `IdentitySpecAgent`, a real OpenSSH agent.
require "./identity_spec"
require "./support/channel_rig"

# Plan 411, SLICE ID1-PAIR (note 1556, design section 3): the single-use
# nonces home issues, and the statement a linked machine signs instead of
# typing today's code.

describe Burl::Serve::Nonces do
  it "spends a nonce it issued once, and refuses it the second time" do
    nonces = Burl::Serve::Nonces.new
    nonce = nonces.issue.not_nil!
    nonces.spend?(nonce).should be_true
    nonces.spend?(nonce).should be_false
  end

  it "refuses a nonce it never issued, and nil" do
    nonces = Burl::Serve::Nonces.new
    nonces.issue
    nonces.spend?(Random::Secure.hex(16)).should be_false
    nonces.spend?(nil).should be_false
  end

  it "refuses a nonce older than its lifetime, and forgets it" do
    nonces = Burl::Serve::Nonces.new
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    nonce = nonces.issue(at: t0).not_nil!
    nonces.spend?(nonce, t0 + Burl::Serve::Nonces::LIFETIME).should be_false
    nonces.outstanding(t0 + Burl::Serve::Nonces::LIFETIME).should eq(0)
  end

  it "is still good just inside its lifetime" do
    nonces = Burl::Serve::Nonces.new
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    nonce = nonces.issue(at: t0).not_nil!
    nonces.spend?(nonce, t0 + Burl::Serve::Nonces::LIFETIME - 1.second).should be_true
  end

  it "issues no more than PER_PEER to one address, still issues to another, and again once they expire" do
    nonces = Burl::Serve::Nonces.new
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    Burl::Serve::Nonces::PER_PEER.times { nonces.issue("192.168.1.66", t0).should_not be_nil }
    nonces.issue("192.168.1.66", t0).should be_nil
    # burl-support2's Medium 3: one machine filling its share leaves
    # everyone else theirs.
    nonces.issue("192.168.1.23", t0).should_not be_nil
    nonces.issue("192.168.1.66", t0 + Burl::Serve::Nonces::LIFETIME).should_not be_nil
  end

  it "issues no more than CAP in all" do
    nonces = Burl::Serve::Nonces.new
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    (Burl::Serve::Nonces::CAP // Burl::Serve::Nonces::PER_PEER).times do |peer|
      Burl::Serve::Nonces::PER_PEER.times { nonces.issue("10.0.0.#{peer}", t0).should_not be_nil }
    end
    nonces.issue("10.0.1.1", t0).should be_nil
  end
end

private def sreq_with_agent(&)
  agent = IdentitySpecAgent.new
  begin
    yield agent
  ensure
    agent.close
  end
end

private def sreq_signed(agent : IdentitySpecAgent, root : Burl::Identity::Root, statement : Bytes) : String
  Base64.strict_encode(agent.store.signer(root).sign(statement))
end

describe Burl::Serve::SignedRequest do
  it "starts its statement with its own tag, so it is never an attribution or a link half" do
    statement = Burl::Serve::SignedRequest.statement("get", "/burl", Burl::Serve::SignedRequest::EMPTY_BODY, "SHA256:host", "n1")
    reader = Burl::SshAgent::Reader.new(statement)
    reader.string_utf8.should eq("burl request v1")
    reader.string_utf8.should eq("GET")
    Burl::Serve::SignedRequest::TAG.should_not eq(Burl::Identity::Link::TAG)
  end

  it "names the signer when the signature verifies against a key this file holds for it" do
    sreq_with_agent do |agent|
      key = agent.keygen("ed25519", "burl_ed25519")
      agent.add(key)
      root = agent.root(key, "pauls-pixel")
      with_test_db do |db|
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, root) }
        body = Burl::Serve::SignedRequest.body_sha256("the copy")
        statement = Burl::Serve::SignedRequest.statement("POST", "/receive", body, "SHA256:home", "n1")
        signature = sreq_signed(agent, root, statement)
        Burl::Serve::SignedRequest.verified_signer(db.db, root.fingerprint, signature, statement).should eq(root.fingerprint)

        # Any one field changed, and it no longer verifies: another host,
        # another nonce, another path, another body.
        {
          Burl::Serve::SignedRequest.statement("POST", "/receive", body, "SHA256:other-host", "n1"),
          Burl::Serve::SignedRequest.statement("POST", "/receive", body, "SHA256:home", "n2"),
          Burl::Serve::SignedRequest.statement("POST", "/burl", body, "SHA256:home", "n1"),
          Burl::Serve::SignedRequest.statement("POST", "/receive", Burl::Serve::SignedRequest.body_sha256("another"), "SHA256:home", "n1"),
        }.each do |other|
          Burl::Serve::SignedRequest.verified_signer(db.db, root.fingerprint, signature, other).should be_nil
        end
      end
    end
  end

  it "names nobody for a key this file doesn't hold, a missing header, or junk base64" do
    sreq_with_agent do |agent|
      key = agent.keygen("ed25519", "burl_ed25519")
      agent.add(key)
      root = agent.root(key, "stranger")
      with_test_db do |db|
        statement = Burl::Serve::SignedRequest.statement("GET", "/burl", Burl::Serve::SignedRequest::EMPTY_BODY, "SHA256:home", "n1")
        signature = sreq_signed(agent, root, statement)
        Burl::Serve::SignedRequest.verified_signer(db.db, root.fingerprint, signature, statement).should be_nil
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, root) }
        Burl::Serve::SignedRequest.verified_signer(db.db, nil, signature, statement).should be_nil
        Burl::Serve::SignedRequest.verified_signer(db.db, root.fingerprint, nil, statement).should be_nil
        Burl::Serve::SignedRequest.verified_signer(db.db, root.fingerprint, "!!not base64!!", statement).should be_nil
        # Control: the same request, now that the key is here, verifies.
        Burl::Serve::SignedRequest.verified_signer(db.db, root.fingerprint, signature, statement).should eq(root.fingerprint)
      end
    end
  end
end

# A serving home with identity on, receiving on, and three roots in its
# file: its own (`home`), a phone linked with it both ways (`phone`), and
# a key that is in the file but linked with nobody (`stranger`). `stopped`
# is home's Stop list, which a spec fills; `home_on` turns identity off
# here when false.
private class SignedHome
  getter db : Burl::Database
  @host : Burl::Serve::Host? = nil
  getter agent : IdentitySpecAgent
  getter home : Burl::Identity::Root
  getter phone : Burl::Identity::Root
  getter stranger : Burl::Identity::Root
  property stopped = Set(String).new
  property home_on = true
  property receive = true
  # POST /fork answers (plan 1629 LINK-1); off, as `Host.new` has it.
  property forks = false
  property pairing = true
  # Where home is mounted (plan 1629): "" or "/n/recipes". A path a spec
  # passes to `get` or `signed` then names the mount itself.
  property mount = ""
  # Also bind "::" (start!), so one IPv4 client reaches home under two
  # spellings; `dual_port` is that socket's port.
  property dual_stack = false
  getter dual_port = 0
  property clock = Time.utc(2026, 11, 19, 12, 0, 0)
  # Home's nonces, on `clock`, which a spec moves to cross their lifetime.
  getter nonces : Burl::Serve::Nonces { Burl::Serve::Nonces.new(-> { @clock }) }
  property gate = Burl::Serve::Gate.new

  def initialize(@db, @agent, @home, @phone, @stranger)
  end

  def host : Burl::Serve::Host
    @host.not_nil!
  end

  # This home's own spool, so what one example leaves waiting there
  # (bytes sent ahead of an upload) is not counted by the next.
  getter spool : String { File.join(Dir.tempdir, "sreq-spool-#{Random::Secure.hex(6)}").tap { |dir| Dir.mkdir_p(dir) } }

  def start! : Nil
    host = Burl::Serve::Host.new(@db, @gate, log: nil, receive_enabled: @receive,
      spool: spool,
      home_root: -> { @home_on ? @home.as(Burl::Identity::Root?) : nil },
      stopped: ->(fingerprint : String) { @stopped.includes?(fingerprint) }, pairing: @pairing,
      nonces: nonces, mount: @mount, forks_enabled: @forks)
    @dual_port = host.bind("::", 0).port if @dual_stack
    host.bind("127.0.0.1", 0)
    @host = host
    spawn { host.listen }
    Fiber.yield
  end

  def nonce : String
    response = OnChannel.get("#{host.base_url}#{@mount}/nonce")
    response.status_code.should eq(200)
    response.body
  end

  # The headers for `method path` with `body`, signed by `as` over
  # `nonce` and the host-key fingerprint `host_fp` (home's own unless a
  # spec says otherwise). A POST also carries the head signature, over
  # the body's length, made by `head_by` (`as` unless a spec forges it).
  def signed(as signer : Burl::Identity::Root, method : String, path : String, nonce : String,
             body : Bytes | String = "", host_fp : String = host.host_key.pair.fingerprint,
             head_by : Burl::Identity::Root? = nil) : HTTP::Headers
    hash = body.empty? ? Burl::Serve::SignedRequest::EMPTY_BODY : Burl::Serve::SignedRequest.body_sha256(body)
    statement = Burl::Serve::SignedRequest.statement(method, path, hash, host_fp, nonce)
    headers = Burl::Serve::SignedRequest.headers(signer.fingerprint, @agent.store.signer(signer).sign(statement), nonce)
    if method == "POST"
      head = Burl::Serve::SignedRequest.head_statement(method, path, body.bytesize.to_i64, host_fp, nonce)
      headers[Burl::Serve::SignedRequest::HEAD_SIGNATURE_HEADER] =
        Base64.strict_encode(@agent.store.signer(head_by || signer).sign(head))
    end
    headers
  end

  def get(path : String, headers : HTTP::Headers) : HTTP::Client::Response
    OnChannel.get("#{host.base_url}#{path}", headers: headers)
  end

  def notes : Int64
    @db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64)
  end
end

private def with_signed_home(pairing : Bool = true, dual_stack : Bool = false, mount : String = "", forks : Bool = false,
                             on_demand : Bool = false, &)
  sreq_with_agent do |agent|
    roots = {"home", "phone", "stranger"}.map do |name|
      key = agent.keygen("ed25519", "burl_#{name}")
      agent.add(key)
      agent.root(key, name)
    end
    home, phone, stranger = roots
    with_test_db do |db|
      Burl::Notes.new(db.db).create(title: "Home note", body: "before anything arrives", parent_id: nil)
      db.save
      Burl::WriteTransaction.open(db.db) do |conn|
        roots.each { |root| Burl::Identity.record_root!(conn, root) }
      end
      Burl::Identity::Link.sign_half!(db.db, agent.store.signer(home), phone.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, agent.store.signer(phone), home.fingerprint)
      Burl::Identity::Link.linked?(db.db, home.fingerprint, phone.fingerprint).should be_true
      Burl::Identity::Link.linked?(db.db, home.fingerprint, stranger.fingerprint).should be_false
      signed = SignedHome.new(db, agent, home, phone, stranger)
      signed.pairing = pairing
      signed.dual_stack = dual_stack
      signed.mount = mount
      signed.forks = forks
      signed.gate = Burl::Serve::Gate.new(on_demand: on_demand)
      signed.start!
      begin
        yield signed
      ensure
        signed.host.close
        FileUtils.rm_rf(signed.spool)
      end
    end
  end
end

# The bytes another device would push: a snapshot of `home` with one more
# note of its own.
private def sreq_upload(home : Burl::Database, under : String? = nil) : Bytes
  with_scratch_path do |theirs_path|
    home.publish_snapshot_to(theirs_path)
    theirs = Burl::Database.open(theirs_path)
    begin
      notes = Burl::Notes.new(theirs.db)
      parent = under.try { |stable_id| notes.resolve_stable_id(stable_id) }
      notes.create(title: "Sent back", body: "from the phone", parent_id: parent)
      theirs.save
    ensure
      theirs.close
    end
    File.open(theirs_path, "rb", &.gets_to_end).to_slice
  end
end

describe "Serve::Host's signed requests (ID1-PAIR)" do
  it "issues a fresh nonce on GET /nonce, without a code" do
    with_signed_home do |s|
      first = s.nonce
      first.should match(/\A[0-9a-f]{32}\z/)
      s.nonce.should_not eq(first)
    end
  end

  it "admits a linked machine's signed GET without a code, once per nonce" do
    with_signed_home do |s|
      nonce = s.nonce
      headers = s.signed(s.phone, "GET", "/roots", nonce)
      s.get("/roots", headers).status_code.should eq(200)
      # The same request again: its nonce is spent.
      s.get("/roots", headers).status_code.should eq(401)
    end
  end

  it "refuses a key that is in the file but not linked, a stopped machine, and any request with identity off here" do
    with_signed_home do |s|
      s.get("/roots", s.signed(s.stranger, "GET", "/roots", s.nonce)).status_code.should eq(401)

      s.stopped << s.phone.fingerprint
      s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce)).status_code.should eq(403)
      s.stopped.clear

      s.home_on = false
      s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce)).status_code.should eq(401)
      s.home_on = true

      # Control: the same machine, started and with identity on, is in.
      s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce)).status_code.should eq(200)
    end
  end

  # REVIEW 2939: a Serve's code shows only when asked, and a paired machine
  # signs, so it needs none.
  it "answers a paired machine's signed request while no code shows" do
    with_signed_home(on_demand: true) do |s|
      s.gate.showing?.should be_false
      s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce)).status_code.should eq(200)
      s.host.code_asked.should be_nil
    end
  end

  it "refuses a statement for another host key, another path, or a nonce home never issued" do
    with_signed_home do |s|
      s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce, host_fp: "SHA256:another-home")).status_code.should eq(401)
      s.get("/roots", s.signed(s.phone, "GET", "/burl", s.nonce)).status_code.should eq(401)
      s.get("/roots", s.signed(s.phone, "GET", "/roots", Random::Secure.hex(16))).status_code.should eq(401)
    end
  end

  # Plan 1507, SLICE DROID-KEY, REVIEW 1625 Q3 (Paul, 2026-11-21: "home
  # answers a verified-but-stopped key with its own reason"). Three
  # refusals, told apart: a stopped machine whose signature verifies gets
  # 403 and the stopped header; a key not linked here, a bad signature,
  # and a stranger's signature naming the stopped machine all get the one
  # 401, so nobody but the key's holder learns it was stopped. Since FIX B3
  # (REVIEW 1628) that 401 names its kind, "unlinked", and the property is
  # that the three answers are the same answer, header and body included.
  it "tells a stopped machine it was stopped, and nobody else" do
    with_signed_home do |s|
      s.stopped << s.phone.fingerprint
      stopped = s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce))
      stopped.status_code.should eq(403)
      stopped.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("stopped")
      stopped.body.should contain("stopped")

      unlinked = s.get("/roots", s.signed(s.stranger, "GET", "/roots", s.nonce))
      unlinked.status_code.should eq(401)
      unlinked.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("unlinked")

      bad = s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce, host_fp: "SHA256:another-home"))
      bad.status_code.should eq(401)
      bad.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq(unlinked.headers[Burl::Serve::Host::REFUSAL_HEADER]?)
      bad.body.should eq(unlinked.body)

      forged = s.signed(s.stranger, "GET", "/roots", s.nonce)
      forged[Burl::Serve::SignedRequest::SIGNER_HEADER] = s.phone.fingerprint
      forged_answer = s.get("/roots", forged)
      forged_answer.status_code.should eq(401)
      forged_answer.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq(unlinked.headers[Burl::Serve::Host::REFUSAL_HEADER]?)
      forged_answer.body.should eq(unlinked.body)
    end
  end

  it "tells a stopped machine's push it was stopped, before reading its body, and merges nothing" do
    with_signed_home do |s|
      upload = sreq_upload(s.db)
      before = s.notes
      s.stopped << s.phone.fingerprint
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: upload)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload)
      response.status_code.should eq(403)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("stopped")
      s.notes.should eq(before)

      # Control: a stranger's push is refused as not linked, not as stopped.
      headers = s.signed(s.stranger, "POST", "/receive", s.nonce, body: upload)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload)
      response.status_code.should eq(401)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("unlinked")
    end
  end

  # Plan 430 TRIGGER, condition d of security-coordinator's page: a stopped
  # machine's changes never arrive, so they start no triggered recipe.
  it "starts no triggered recipe for a stopped machine's push, and starts it once that machine is let in" do
    with_signed_home do |s|
      notes = Burl::Notes.new(s.db.db)
      trial = notes.create(nil, "Trial", "")
      notes.create(nil, "Log", "")
      recipe = notes.create(nil, "Count", body: "Recipe: Count\n  Trigger: the notes under [[Trial]] change\n" \
                                                "  Add text \"ran\" to [[Log]]", format: "recipe")
      s.db.save
      acceptance = Burl::Recipe::Acceptance.new(s.db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      state = File.tempname("burl-trigger-push")
      seen = Burl::Recipe::Trigger::Seen.new("/pushed.burl", state)
      Burl::Recipe::Trigger.accepted!(notes, seen, recipe)
      check = -> do
        # A check takes this computer's wall time as if it were UTC. A second
        # on, the wait after a pushed note is over.
        now = Time.utc + Time.local.offset.seconds + 1.second
        Burl::Recipe::Trigger.run_due!(notes, acceptance, Burl::Recipe::Trigger::RunLog.new(s.db.db), seen, now,
          "device-a").map(&.title)
      end
      upload = sreq_upload(s.db, under: trial.stable_id)
      push = -> do
        headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: upload)
        OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload).status_code
      end
      begin
        s.stopped << s.phone.fingerprint
        push.call.should eq(403)
        check.call.should be_empty
        s.stopped.clear
        push.call.should eq(200)
        check.call.should eq(["Count"])
      ensure
        FileUtils.rm_rf(state)
      end
    end
  end

  it "spends the nonce even when the signature fails, so a good one cannot follow on it" do
    with_signed_home do |s|
      nonce = s.nonce
      s.get("/roots", s.signed(s.phone, "GET", "/roots", nonce, host_fp: "SHA256:another-home")).status_code.should eq(401)
      s.get("/roots", s.signed(s.phone, "GET", "/roots", nonce)).status_code.should eq(401)
    end
  end

  it "drains a linked machine's signed push, and refuses one whose body is not the body it signed" do
    with_signed_home do |s|
      upload = sreq_upload(s.db)
      before = s.notes

      # Signed over other bytes of the same length, sent with these: the
      # head (which covers only the length) passes, and the request
      # signature over the spooled hash refuses it; nothing drained.
      tampered = upload.dup
      tampered[tampered.size // 2] ^= 0xff_u8
      nonce = s.nonce
      headers = s.signed(s.phone, "POST", "/receive", nonce, body: tampered)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload)
      response.status_code.should eq(401)
      response.body.should contain("not the file this machine signed")
      s.notes.should eq(before)

      nonce = s.nonce
      headers = s.signed(s.phone, "POST", "/receive", nonce, body: upload)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload)
      response.status_code.should eq(200)
      s.notes.should eq(before + 1)
    end
  end

  it "reads no signed push from a stranger, and takes none as a form" do
    with_signed_home do |s|
      upload = sreq_upload(s.db)
      before = s.notes
      headers = s.signed(s.stranger, "POST", "/receive", s.nonce, body: upload)
      OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload).status_code.should eq(401)

      io = IO::Memory.new
      builder = HTTP::FormData::Builder.new(io)
      builder.file("burl", IO::Memory.new(upload), HTTP::FormData::FileMetadata.new(filename: "n.burl"))
      builder.finish
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: upload)
      headers["Content-Type"] = builder.content_type
      OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: io.to_s).status_code.should eq(400)
      s.notes.should eq(before)
    end
  end
end

# A pull by diff from a paired machine (plan 247 slice B, design note 1930):
# the body says which roots it wants and holds, and the signature covers it.
private def sreq_tree_body(s : SignedHome) : String
  {want: [] of String, held: s.db.merkle.roots.map(&.hash).uniq}.to_json
end

describe "POST /sync/tree from a paired machine" do
  # Predicted: home answers a linked key's signed pull with its live root,
  # and refuses a stranger's.
  it "answers a linked key with no code and refuses a stranger" do
    with_signed_home do |s|
      held = s.db.merkle.roots.map(&.hash).uniq
      credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
      got = Burl::Serve::Client.sync_tree(s.host.base_url, credential, [] of String, held).not_nil!
      got.tree.live.should eq(s.db.merkle.root_hash)
      stranger = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.stranger), s.host.host_key.pair.fingerprint)
      expect_raises(Burl::Serve::Client::Refused) do
        Burl::Serve::Client.sync_tree(s.host.base_url, stranger, [] of String, held)
      end
    end
  end

  # Predicted: a body other than the one signed is refused with the one
  # 401, and the same request with the signed body is answered. The other
  # body is the signed one's length, so the head signature, which covers
  # only the length, passes it and the body signature is what refuses it.
  it "refuses a body other than the one the key signed" do
    with_signed_home do |s|
      body = sreq_tree_body(s)
      at = body.index!(%("held":[")) + %("held":[").size
      other = "#{body[0, at]}#{body[at] == '0' ? '1' : '0'}#{body[(at + 1)..]}"
      other.bytesize.should eq(body.bytesize)
      other.should_not eq(body)
      headers = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: body)
      OnChannel.post("#{s.host.base_url}/sync/tree", headers: headers, body: other).status_code.should eq(401)
      # The control: the body it signed.
      headers = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: body)
      OnChannel.post("#{s.host.base_url}/sync/tree", headers: headers, body: body).status_code.should eq(200)
    end
  end

  # Predicted: the signature names a nonce home issued once, so the same
  # signed request sent again is refused with the one 401.
  it "refuses a signed request replayed whole" do
    with_signed_home do |s|
      body = sreq_tree_body(s)
      headers = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: body)
      OnChannel.post("#{s.host.base_url}/sync/tree", headers: headers, body: body).status_code.should eq(200)
      OnChannel.post("#{s.host.base_url}/sync/tree", headers: headers, body: body).status_code.should eq(401)
    end
  end

  # Predicted: a caller with no credential at all gets the code-entry 401.
  it "refuses a caller with no credential" do
    with_signed_home do |s|
      OnChannel.post("#{s.host.base_url}/sync/tree", body: sreq_tree_body(s)).status_code.should eq(401)
    end
  end

  # Predicted: a machine paired by the code, which signs nothing, pulls by
  # diff with today's code as on every other route.
  it "answers a pull by today's code" do
    with_signed_home do |s|
      held = s.db.merkle.roots.map(&.hash).uniq
      got = Burl::Serve::Client.sync_tree(s.host.base_url, s.gate.code, [] of String, held).not_nil!
      got.tree.live.should eq(s.db.merkle.root_hash)
    end
  end

  # Burl-coordinator's break pass on 34d819f14, F1: the head is checked
  # before a byte of the body is read. Predicted: a head signed by
  # another key is refused at once, though the declared body never
  # arrives; the control, the same request with a good head, is still
  # waiting for its body when the client gives up.
  it "refuses a bad head signature without reading the body" do
    with_signed_home do |s|
      declared = "x" * 1_000_000
      forged = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: declared, head_by: s.stranger)
      sreq_raw_status(s, "/sync/tree", forged, declared.bytesize).should eq("401")
      good = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: declared)
      sreq_raw_status(s, "/sync/tree", good, declared.bytesize).should eq("timeout")
    end
  end

  # F1 too: a body over the cap is refused on its declared length, before
  # it is read or the signature asked; and a signed request must declare
  # one. Predicted: 413 without the body, and 411 for a chunked body.
  it "refuses a declared body over the cap, and a signed one that declares no length, before reading it" do
    with_signed_home do |s|
      over = Burl::Serve::Host::SYNC_TREE_MAX_BODY + 1
      headers = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: "x" * over)
      sreq_raw_status(s, "/sync/tree", headers, over).should eq("413")
      coded = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code}
      sreq_raw_status(s, "/sync/tree", coded, over).should eq("413")

      body = sreq_tree_body(s)
      chunked = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: body)
      response = OnChannel.post("#{s.host.base_url}/sync/tree", headers: chunked, body: IO::Memory.new(body))
      response.status_code.should eq(411)
    end
  end

  # The break pass on 8ba928a4e, low 3: a caller with the code or a
  # session sends no length, and its body is cut off at the cap as it is
  # read. Predicted: 413 for each, and the control, the same caller's
  # body under the cap, is answered.
  it "refuses a code or session caller's chunked body over the cap" do
    with_signed_home do |s|
      over = IO::Memory.new("x" * (Burl::Serve::Host::SYNC_TREE_MAX_BODY + 1))
      coded = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code}
      OnChannel.post("#{s.host.base_url}/sync/tree", headers: coded, body: over).status_code.should eq(413)
      session = HTTP::Headers{"Cookie" => sreq_session(s)}
      over.rewind
      OnChannel.post("#{s.host.base_url}/sync/tree", headers: session, body: over).status_code.should eq(413)
      # The next code, since the sign-in used this one up.
      coded[Burl::Serve::Host::CODE_HEADER] = s.gate.code(Time.utc + Burl::Totp::STEP_SECONDS.seconds)
      under = IO::Memory.new(sreq_tree_body(s))
      OnChannel.post("#{s.host.base_url}/sync/tree", headers: coded, body: under).status_code.should eq(200)
    end
  end

  # Low 1: the body's buffer grows as bytes arrive. Predicted: eight
  # admitted requests that each declare a body just under the cap and send
  # none of it make the process allocate far less than one such body, not
  # eight. The headers are signed before the count starts, since signing
  # a length means building a body that long here.
  it "holds no memory for a declared body that has not arrived" do
    with_signed_home do |s|
      declared = Burl::Serve::Host::SYNC_TREE_MAX_BODY
      heads = Array.new(8) { s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: "x" * declared) }
      GC.collect
      before = GC.stats.total_bytes
      sockets = heads.map { |headers| sreq_raw_open(s, "/sync/tree", headers, declared) }
      begin
        sleep 0.5.seconds
        grew = GC.stats.total_bytes - before
        grew.should be < declared // 2
      ensure
        sockets.each(&.close)
      end
    end
  end

  # Low 2: a home with the route off answers 404 before it reads a body.
  # Predicted: 404 at once for a good head whose body never arrives; with
  # the route on, the same request is still waiting for its body.
  it "answers 404 before reading a body when the route is off" do
    with_signed_home do |s|
      declared = "x" * 1_000_000
      s.host.sync_enabled = false
      good = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: declared)
      sreq_raw_status(s, "/sync/tree", good, declared.bytesize).should eq("404")
      s.host.sync_enabled = true
      good = s.signed(s.phone, "POST", "/sync/tree", s.nonce, body: declared)
      sreq_raw_status(s, "/sync/tree", good, declared.bytesize).should eq("timeout")
    end
  end
end

# A POST of `path` with `headers` and a declared Content-Length of
# `declared`, its head sent and none of its body, left open.
private def sreq_raw_open(s : SignedHome, path : String, headers : HTTP::Headers, declared : Int) : OpenSSL::SSL::Socket::Client
  uri = URI.parse(s.host.base_url)
  socket = OnChannel.socket(uri.host.not_nil!, uri.port.not_nil!)
  socket << "POST #{path} HTTP/1.1\r\nHost: #{uri.host}:#{uri.port}\r\nContent-Length: #{declared}\r\n"
  headers.each { |name, values| values.each { |value| socket << name << ": " << value << "\r\n" } }
  socket << "\r\n"
  socket.flush
  socket
end

# The status a POST of `path` with `headers` and a declared Content-Length
# of `declared` answers before any of its body is sent, or "timeout" when
# the host is still waiting for the body after two seconds.
private def sreq_raw_status(s : SignedHome, path : String, headers : HTTP::Headers, declared : Int) : String
  uri = URI.parse(s.host.base_url)
  socket = OnChannel.socket(uri.host.not_nil!, uri.port.not_nil!)
  socket.read_timeout = 2.seconds
  begin
    socket << "POST #{path} HTTP/1.1\r\nHost: #{uri.host}:#{uri.port}\r\nContent-Length: #{declared}\r\n"
    headers.each { |name, values| values.each { |value| socket << name << ": " << value << "\r\n" } }
    socket << "\r\n"
    socket.flush
    line = socket.gets || return "closed"
    line.split(' ')[1]
  rescue IO::TimeoutError
    "timeout"
  ensure
    socket.close
  end
end

# A browser session's cookie, bought with today's code at POST /session.
private def sreq_session(s : SignedHome) : String
  posted = OnChannel.post("#{s.host.base_url}/session",
    headers: HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, body: "code=#{s.gate.code}")
  posted.status_code.should eq(303)
  posted.headers["Set-Cookie"].split(';').first
end

# Break pass F2: a session holder names a phone in X-Burl-Signer and signs
# nothing. The holder of what it asks for is the code's, never the phone's.
describe "The holder of a sync or a fork, behind a session (break pass F2)" do
  # Predicted: home's record of the pending sync is under `code`, and
  # nothing is recorded under the phone it named.
  it "records a session's /sync under the code, not the signer it names" do
    with_signed_home(forks: true) do |s|
      stable_id = s.db.db.scalar("SELECT stable_id FROM notes LIMIT 1").as(String)
      headers = HTTP::Headers{"Cookie" => sreq_session(s), Burl::Serve::SignedRequest::SIGNER_HEADER => s.phone.fingerprint}
      OnChannel.post("#{s.host.base_url}/sync?note=#{stable_id}", headers: headers).status_code.should eq(200)
      peers = s.db.db.query_all("SELECT DISTINCT peer FROM sync_peers", as: String)
      peers.should eq([Burl::Fork::CODE_HOLDER])
    end
  end

  # Predicted: the phone's own signed sync leaves a pending record; a
  # session naming the phone cannot confirm it (404), and the phone's
  # record is still pending afterward, so its own ack still lands.
  it "lets no session confirm a phone's pending sync" do
    with_signed_home(forks: true) do |s|
      stable_id = s.db.db.scalar("SELECT stable_id FROM notes LIMIT 1").as(String)
      route = "/sync?note=#{stable_id}"
      synced = OnChannel.post("#{s.host.base_url}#{route}", headers: s.signed(s.phone, "POST", route, s.nonce))
      synced.status_code.should eq(200)
      copy_id = synced.headers[Burl::Serve::Host::COPY_HEADER]
      ack = "/sync/ack?note=#{stable_id}&copy=#{copy_id}"
      headers = HTTP::Headers{"Cookie" => sreq_session(s), Burl::Serve::SignedRequest::SIGNER_HEADER => s.phone.fingerprint}
      OnChannel.post("#{s.host.base_url}#{ack}", headers: headers).status_code.should eq(404)
      # The control: the phone's own signed ack confirms it.
      OnChannel.post("#{s.host.base_url}#{ack}", headers: s.signed(s.phone, "POST", ack, s.nonce)).status_code.should eq(204)
    end
  end

  # Predicted: the fork's holder is `code`, not the phone it named.
  it "records a session's /fork for the code, not the signer it names" do
    with_signed_home(forks: true) do |s|
      stable_id = s.db.db.scalar("SELECT stable_id FROM notes LIMIT 1").as(String)
      headers = HTTP::Headers{"Cookie" => sreq_session(s), Burl::Serve::SignedRequest::SIGNER_HEADER => s.phone.fingerprint}
      forked = OnChannel.post("#{s.host.base_url}/fork?note=#{stable_id}", headers: headers)
      forked.status_code.should eq(200)
      copy_id = forked.headers[Burl::Serve::Host::COPY_HEADER]
      s.db.db.scalar("SELECT holder FROM published_copies WHERE copy_id = ?", copy_id).as(String).should eq(Burl::Fork::CODE_HOLDER)
    end
  end
end

describe "Serve::Client with a Signed credential (ID1-PAIR)" do
  it "reads /roots and pushes a file with no code, signing each request" do
    with_signed_home do |s|
      credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
      Burl::Serve::Client.roots(s.host.base_url, credential).live.should_not be_empty

      before = s.notes
      with_scratch_path do |path|
        File.write(path, sreq_upload(s.db))
        sent = Burl::Serve::Client.send(s.host.base_url, credential, path)
        sent.nothing_to_do.should be_false
      end
      s.notes.should eq(before + 1)
    end
  end

  # Plan 2622, OLDBASE: where a computer and home last met is kept under the
  # key that signed, shown to that computer alone, and gone with its link.
  it "keeps where a computer and home last met, and shows it only to that computer" do
    ChannelRig.config do
      with_signed_home do |s|
        credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
        url = s.host.base_url
        met = ->(code : Burl::Serve::Client::Credential) do
          Burl::Serve::Client.roots(url, code).roots.select { |r| Burl::Meetings.record?(r.name) }.to_h { |r| {r.name, r.hash} }
        end
        # The desk is paired: it knows the key home signs with.
        pair = s.host.host_key.pair
        signs = Burl::Serve::HostStatement.make(s.agent.store.signer(s.home), pair, 1_800_000_000_i64)
        Burl::Serve::KnownHosts.pin!("127.0.0.1", pair.fingerprint)
        Burl::Serve::KnownHostKeys.meet!(url, Burl::Serve::Client::Identity.new(nil, pair.fingerprint, "home", nil, pair.public_key, signs), [s.home])
        with_scratch_path do |path|
          s.db.publish_snapshot_to(path)
          desk = Burl::Database.open(path)
          begin
            Burl::Notes.new(desk.db).create(nil, "Made on the desk", body: "x")
            desk.save
            met.call(credential).should be_empty
            with_scratch_path do |pulled|
              identity = Burl::Serve::Client.identify(url, credential)
              Burl::Serve::Client.pull_by_diff(desk, url, credential, identity, Burl::Serve::Client.roots(url, credential, identity), pulled).should_not be_nil
              file = Burl::Database.open(pulled)
              begin
                file.merkle.root_hash_named("pulled from:#{s.home.fingerprint}").should eq(s.db.merkle.root_hash)
              ensure
                file.close
              end
            end
            handed = s.db.merkle.root_hash
            met.call(credential).should eq({"met:offered" => handed})
            held = s.db.merkle.roots.map(&.hash).select { |hash| desk.merkle.object_kind(hash) }
            Burl::Serve::Client.send_up(url, credential, desk, held).should_not be_nil
            met.call(credential).should eq({"met:offered" => handed, "met:took" => desk.merkle.root_hash})
            desk.merkle.root_hash_named("met:#{s.home.fingerprint}:sent").should eq(desk.merkle.root_hash)
            met.call(s.gate.code).should be_empty
            Burl::Identity::Link.revoke_key!(s.db.db, s.agent.store.signer(s.home), s.phone.fingerprint)
            s.db.merkle.roots.any? { |root| Burl::Meetings.record?(root.name) }.should be_false
          ensure
            desk.close
          end
        end
      end
    end
  end

  # Plan 1507, SLICE DROID-KEY (note 1561): the phone signs through its
  # Keystore, not an agent. An OpenSSL key stands in for the Keystore.
  it "syncs with no code when a DeviceSigner signs, and is refused once its root is stopped" do
    with_signed_home do |s|
      key = OpenSSL::PKey::Ed25519.generate
      raw = key.raw_public_key
      device = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, "Galaxy S24", "")
      signer = Burl::Identity::DeviceSigner.new(device, ->(data : Bytes) { key.sign(data) })
      Burl::WriteTransaction.open(s.db.db) { |conn| Burl::Identity.record_root!(conn, device) }
      credential = Burl::Serve::Client::Signed.new(signer, s.host.host_key.pair.fingerprint)

      # Control: not linked yet, so home refuses it.
      expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(s.host.base_url, credential) }

      Burl::Identity::Link.sign_half!(s.db.db, s.agent.store.signer(s.home), device.fingerprint)
      Burl::Identity::Link.sign_half!(s.db.db, signer, s.home.fingerprint)
      Burl::Serve::Client.roots(s.host.base_url, credential).live.should_not be_empty
      before = s.notes
      with_scratch_path do |path|
        File.write(path, sreq_upload(s.db))
        Burl::Serve::Client.send(s.host.base_url, credential, path).nothing_to_do.should be_false
      end
      s.notes.should eq(before + 1)

      s.stopped << device.fingerprint
      expect_raises(Burl::Serve::Client::Stopped) { Burl::Serve::Client.roots(s.host.base_url, credential) }
      # The phone's pull reads its refusal off a stream, by another path.
      expect_raises(Burl::Serve::Client::Stopped) do
        with_scratch_path { |dest| Burl::Serve::Client.fork(s.host.base_url, credential, "any-note", dest) }
      end
    end
  end

  it "raises Stopped only for the stopped refusal; a stranger's is a plain Refused" do
    with_signed_home do |s|
      stranger = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.stranger), s.host.host_key.pair.fingerprint)
      ex = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(s.host.base_url, stranger) }
      ex.should_not be_a(Burl::Serve::Client::Stopped)
    end
  end

  # Plan 1629, ROUTER-3 (DROID-KEY's rule): the link is checked before the Stop
  # list, so a stopped key that this file holds but does not link gets the
  # one 401 and learns nothing about a Stop, where a linked one gets the 403.
  it "answers a stopped key that is not linked here with the 401, not the stopped refusal" do
    with_signed_home do |s|
      s.stopped << s.stranger.fingerprint
      stranger = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.stranger), s.host.host_key.pair.fingerprint)
      ex = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(s.host.base_url, stranger) }
      ex.should_not be_a(Burl::Serve::Client::Stopped)
      ex.status.should eq(401)
      ex.refusal.should eq(Burl::Serve::Host::REFUSED_UNLINKED)

      # Control: the linked phone, stopped, is told so.
      s.stopped << s.phone.fingerprint
      phone = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
      ex = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(s.host.base_url, phone) }
      ex.should be_a(Burl::Serve::Client::Stopped)
      ex.status.should eq(403)
    end
  end

  it "stops at another host key than the one it names, and is refused with the host's sentence as a stranger" do
    with_signed_home do |s|
      wrong_host = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), Burl::Serve::HostKeyPair.generate.fingerprint)
      expect_raises(Burl::Serve::Client::ReplyNotProved) { Burl::Serve::Client.roots(s.host.base_url, wrong_host) }
      stranger = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.stranger), s.host.host_key.pair.fingerprint)
      expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(s.host.base_url, stranger) }
    end
  end
end

describe Burl::Serve::Stopped do
  it "stops and starts a fingerprint, in a 0600 file beside identity.json, and reads another burl's change" do
    dir = File.join(Dir.tempdir, "burl-stopped-#{Random::Secure.hex(6)}")
    begin
      list = Burl::Serve::Stopped.new(dir)
      list.stopped?("SHA256:phone").should be_false
      list.stop!("SHA256:phone")
      list.stopped?("SHA256:phone").should be_true
      list.stopped?("SHA256:other").should be_false
      File.info(list.path).permissions.value.should eq(0o600)

      # Another burl, another instance, the same file.
      Burl::Serve::Stopped.new(dir).start!("SHA256:phone")
      list.stopped?("SHA256:phone").should be_false
      list.list.should eq([] of String)
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "stops every machine while the file cannot be read, and will not write over it" do
    dir = File.join(Dir.tempdir, "burl-stopped-#{Random::Secure.hex(6)}")
    begin
      Dir.mkdir_p(dir)
      list = Burl::Serve::Stopped.new(dir)
      File.write(list.path, "{not json")
      list.stopped?("SHA256:anyone").should be_true
      list.list.should be_nil
      expect_raises(Burl::Serve::Stopped::Unreadable) { list.start!("SHA256:anyone") }
      File.read(list.path).should eq("{not json")

      # Control: once it is removed, nobody is stopped.
      File.delete(list.path)
      list.stopped?("SHA256:anyone").should be_false
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end

private def pair_body(s : SignedHome, asker : Burl::Identity::Root, home_fp : String) : String
  half = s.agent.store.signer(asker).sign(Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(s.db.db).not_nil!, asker.fingerprint, home_fp))
  {root: {fingerprint: asker.fingerprint, public_key: Base64.strict_encode(asker.public_key), name: asker.name},
   half: Base64.strict_encode(half)}.to_json
end

private def pair_post(s : SignedHome, body : String, code : String? = nil) : HTTP::Client::Response
  headers = HTTP::Headers{"Content-Type" => "application/json"}
  headers[Burl::Serve::Host::CODE_HEADER] = code || s.gate.code
  OnChannel.post("#{s.host.base_url}/pair", headers: headers, body: body)
end

private def pair_poll(s : SignedHome, id : String, secret : String) : JSON::Any
  response = OnChannel.get("#{s.host.base_url}/pair/#{id}", headers: HTTP::Headers{"X-Burl-Pair-Poll" => secret})
  response.status_code.should eq(200)
  JSON.parse(response.body)
end

private def pair_halves(s : SignedHome, a : String, b : String) : Int64
  s.db.db.scalar("SELECT COUNT(*) FROM cross_signatures WHERE (signer_fingerprint = ? AND signed_fingerprint = ?) OR (signer_fingerprint = ? AND signed_fingerprint = ?)",
    a, b, b, a).as(Int64)
end

describe "Serve::Host's pair requests (ID1-PAIR)" do
  it "gives home's root for today's code, and nothing without it" do
    with_signed_home do |s|
      response = OnChannel.get("#{s.host.base_url}/pair", headers: HTTP::Headers{"X-Burl-Code" => s.gate.code})
      response.status_code.should eq(200)
      JSON.parse(response.body)["fingerprint"].as_s.should eq(s.home.fingerprint)
      OnChannel.get("#{s.host.base_url}/pair").status_code.should eq(401)
      # A linked machine's signature is not a code here.
      OnChannel.get("#{s.host.base_url}/pair", headers: s.signed(s.phone, "GET", "/pair", s.nonce)).status_code.should eq(401)
    end
  end

  it "holds a verified request until Accept on home, then both halves are written and the asker reads home's" do
    with_signed_home do |s|
      asker = s.stranger
      response = pair_post(s, pair_body(s, asker, s.home.fingerprint))
      response.status_code.should eq(202)
      answer = JSON.parse(response.body)
      id, secret = answer["id"].as_s, answer["poll"].as_s

      pair_poll(s, id, secret)["status"].as_s.should eq("waiting")
      s.host.pair_requests.map(&.root.fingerprint).should eq([asker.fingerprint])
      # Nothing is written before Accept.
      pair_halves(s, s.home.fingerprint, asker.fingerprint).should eq(0)

      s.host.accept_pair!(id, s.agent.store.signer(s.home))
      Burl::Identity::Link.linked?(s.db.db, s.home.fingerprint, asker.fingerprint).should be_true
      polled = pair_poll(s, id, secret)
      polled["status"].as_s.should eq("accepted")
      polled["home"]["fingerprint"].as_s.should eq(s.home.fingerprint)
      home_half = Base64.decode(polled["half"].as_s)
      Burl::Identity.verify?(s.home.public_key, Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(s.db.db).not_nil!, s.home.fingerprint, asker.fingerprint), home_half).should be_true
      s.host.pair_requests.should be_empty
      # And the asker, so linked, is admitted by signature.
      s.get("/roots", s.signed(asker, "GET", "/roots", s.nonce)).status_code.should eq(200)
    end
  end

  it "writes nothing on Refuse, and the asker reads refused" do
    with_signed_home do |s|
      answer = JSON.parse(pair_post(s, pair_body(s, s.stranger, s.home.fingerprint)).body)
      id, secret = answer["id"].as_s, answer["poll"].as_s
      s.host.refuse_pair!(id)
      pair_poll(s, id, secret)["status"].as_s.should eq("refused")
      pair_halves(s, s.home.fingerprint, s.stranger.fingerprint).should eq(0)
      expect_raises(ArgumentError) { s.host.accept_pair!(id, s.agent.store.signer(s.home)) }
      pair_halves(s, s.home.fingerprint, s.stranger.fingerprint).should eq(0)
    end
  end

  it "refuses a half signed for another home, a key without its fingerprint, a wrong code, and a wrong poll secret" do
    with_signed_home do |s|
      pair_post(s, pair_body(s, s.stranger, "SHA256:another-home")).status_code.should eq(400)
      forged = JSON.parse(pair_body(s, s.stranger, s.home.fingerprint)).as_h
      forged["root"] = JSON::Any.new(forged["root"].as_h.merge({"fingerprint" => JSON::Any.new(s.phone.fingerprint)}))
      pair_post(s, forged.to_json).status_code.should eq(400)
      pair_post(s, pair_body(s, s.stranger, s.home.fingerprint), code: "000000x").status_code.should eq(401)
      s.host.pair_requests.should be_empty

      answer = JSON.parse(pair_post(s, pair_body(s, s.stranger, s.home.fingerprint)).body)
      OnChannel.get("#{s.host.base_url}/pair/#{answer["id"].as_s}",
        headers: HTTP::Headers{"X-Burl-Pair-Poll" => "0" * 64}).status_code.should eq(404)
    end
  end

  it "pairs nothing while identity is off on home" do
    with_signed_home do |s|
      s.home_on = false
      pair_post(s, pair_body(s, s.stranger, s.home.fingerprint)).status_code.should eq(409)
    end
  end
end

describe "Serve::Client pairing (ID1-PAIR)" do
  it "asks with today's code, waits for Accept, writes the link into its own file, then syncs by signing" do
    with_signed_home do |s|
      asker = s.stranger
      signer = s.agent.store.signer(asker)
      home = Burl::Serve::Client.pair_home(s.host.base_url, s.gate.code, met: OnChannel.met(s.host.base_url))
      home.fingerprint.should eq(s.home.fingerprint)
      identity, _ = Burl::Serve::Client.authenticate(s.host.base_url, s.gate.code, pin: false)
      ticket = Burl::Serve::Client.pair_request(s.host.base_url, signer, spec_checked(home), identity.public_key)
      Burl::Serve::Client.pair_poll(s.host.base_url, ticket, asker.fingerprint).status.should eq("waiting")

      s.host.accept_pair!(ticket.id, s.agent.store.signer(s.home))
      answer = Burl::Serve::Client.pair_poll(s.host.base_url, ticket, asker.fingerprint)
      answer.status.should eq("accepted")

      # The asker's own file is the notebook it pulls from home, a copy of it, so it carries home's
      # notebook id and the halves, which name that notebook, read as they did (ADR-0059).
      with_test_db do |mine|
        mine.db.exec("UPDATE notebook_identity SET id = ?", home.notebook.not_nil!)
        # At Pair: this machine's half, so home reads as pending here.
        Burl::Serve::Client.record_asked!(mine.db, asker, ticket)
        Burl::Identity::Link.state(mine.db, asker.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::Pending)
        # On Accept: home's half, and linked.
        Burl::Serve::Client.record_accepted!(mine.db, asker, ticket, answer.home_half.not_nil!)
        Burl::Identity::Link.linked?(mine.db, asker.fingerprint, home.fingerprint).should be_true
      end

      # The control: in a notebook that is not home's the same halves are recorded and read as nothing,
      # because a pairing belongs to the notebook it was made for.
      with_test_db do |elsewhere|
        Burl::Serve::Client.record_asked!(elsewhere.db, asker, ticket)
        Burl::Serve::Client.record_accepted!(elsewhere.db, asker, ticket, answer.home_half.not_nil!)
        elsewhere.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64).should eq(2)
        Burl::Identity::Link.state(elsewhere.db, asker.fingerprint, home.fingerprint).should eq(Burl::Identity::Link::State::None)
      end

      s.host.signed_seen(asker.fingerprint).should be_nil
      credential = Burl::Serve::Client::Signed.new(signer, s.host.host_key.pair.fingerprint)
      Burl::Serve::Client.roots(s.host.base_url, credential).live.should_not be_empty
      s.host.signed_seen(asker.fingerprint).should_not be_nil
    end
  end

  it "reads refused, and writes nothing" do
    with_signed_home do |s|
      signer = s.agent.store.signer(s.stranger)
      ticket = spec_pair_request(s.host.base_url, s.gate.code, signer)
      s.host.refuse_pair!(ticket.id)
      answer = Burl::Serve::Client.pair_poll(s.host.base_url, ticket, s.stranger.fingerprint)
      answer.status.should eq("refused")
      answer.home_half.should be_nil
    end
  end
end

describe "Pairing's two refusals no other example reaches (ID1-PAIR)" do
  it "refuses an accepted answer whose half is not home's signature for this machine" do
    with_signed_home do |s|
      signer = s.agent.store.signer(s.stranger)
      ticket = spec_pair_request(s.host.base_url, s.gate.code, signer)
      # A host answering "accepted" with a half another root made -- which
      # a real home now refuses to make (`accept_pair!` checks), so a stub
      # stands in for a hostile one.
      forged = s.agent.store.signer(s.phone).sign(Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(s.db.db).not_nil!, s.phone.fingerprint, s.stranger.fingerprint))
      stub = StandIn.on_channel(s.host.host_key.pair) do |context|
        context.response.content_type = "application/json"
        context.response.print({status: "accepted", half: Base64.strict_encode(forged)}.to_json)
      end
      address = stub.bind_tcp("127.0.0.1", 0)
      spawn { stub.listen }
      Fiber.yield
      begin
        expect_raises(Burl::Serve::Client::Error, /not .* signature for this machine/) do
          Burl::Serve::Client.pair_poll("http://127.0.0.1:#{address.port}", ticket, s.stranger.fingerprint)
        end
      ensure
        stub.close
      end
    end
  end

  it "takes no session cookie for today's code on /pair" do
    with_signed_home do |s|
      exchange = OnChannel.post("#{s.host.base_url}/session", form: {"code" => s.gate.code})
      token = exchange.cookies[Burl::Serve::Host::SESSION_COOKIE].value
      cookie = HTTP::Headers{"Cookie" => "#{Burl::Serve::Host::SESSION_COOKIE}=#{token}"}
      # Control: the cookie admits an ordinary route.
      OnChannel.get("#{s.host.base_url}/roots", headers: cookie).status_code.should eq(200)
      OnChannel.get("#{s.host.base_url}/pair", headers: cookie).status_code.should eq(401)
      cookie["Content-Type"] = "application/json"
      OnChannel.post("#{s.host.base_url}/pair", headers: cookie,
        body: pair_body(s, s.stranger, s.home.fingerprint)).status_code.should eq(401)
    end
  end
end

describe "A headless serve (ID1-PAIR)" do
  it "refuses to pair, since nothing there can press Accept, and still admits a linked machine's signature" do
    with_signed_home(pairing: false) do |s|
      response = pair_post(s, pair_body(s, s.stranger, s.home.fingerprint))
      response.status_code.should eq(409)
      response.body.should contain("no window to accept a pair")
      s.host.pair_requests.should be_empty
      s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce)).status_code.should eq(200)
    end
  end
end

# A POST /receive written by hand: `headers` and the declared length, then
# only `first` of the body; the socket, for the spec to finish or not.
private def sreq_raw_push(s : SignedHome, headers : HTTP::Headers, length : Int32, first : Bytes) : OpenSSL::SSL::Socket::Client
  socket = OnChannel.socket("127.0.0.1", s.host.address.not_nil!.port)
  socket << "POST /receive HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/octet-stream\r\n"
  socket << "Content-Length: #{length}\r\n"
  headers.each { |name, values| values.each { |value| socket << name << ": " << value << "\r\n" } }
  socket << "\r\n"
  socket.write(first)
  socket.flush
  socket
end

describe "Signed pushes before and during the spool (ID1-PAIR, burl-support2's Mediums 1 and 2)" do
  it "refuses a push naming a linked machine whose head is not its signature, before reading a byte of body" do
    with_signed_home do |s|
      upload = sreq_upload(s.db)
      # The phone's fingerprint is public; its key is not. The head is
      # signed by the stranger.
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: upload, head_by: s.stranger)
      socket = sreq_raw_push(s, headers, upload.size, Bytes.empty)
      socket.read_timeout = 3.seconds
      response = HTTP::Client::Response.from_io(socket)
      response.status_code.should eq(401)
      response.body.should contain("signature was refused")
      socket.close

      # Control: with the phone's own head, home is waiting for the body.
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: upload)
      socket = sreq_raw_push(s, headers, upload.size, Bytes.empty)
      socket.read_timeout = 2.seconds
      expect_raises(IO::TimeoutError) { HTTP::Client::Response.from_io(socket) }
      socket.close
    end
  end

  it "drains a push whose upload outlasts the nonce's lifetime, since the nonce was spent at the head" do
    with_signed_home do |s|
      upload = sreq_upload(s.db)
      before = s.notes
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: upload)
      half = upload.size // 2
      socket = sreq_raw_push(s, headers, upload.size, upload[0, half])
      sleep 200.milliseconds
      s.clock += Burl::Serve::Nonces::LIFETIME + 1.second
      socket.write(upload[half..])
      socket.flush
      socket.read_timeout = 10.seconds
      response = HTTP::Client::Response.from_io(socket)
      socket.close
      response.status_code.should eq(200)
      s.notes.should eq(before + 1)
    end
  end

  it "refuses a push with no Content-Length" do
    with_signed_home do |s|
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: "x")
      headers["Transfer-Encoding"] = "chunked"
      OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: IO::Memory.new("x")).status_code.should eq(411)
    end
  end
end

describe "A link with one half, read by the signed arm (ID1-PAIR)" do
  it "refuses a machine whose half is here without home's, and one home signed for that never signed back" do
    with_signed_home do |s|
      # The stranger's half for home alone: it asks to link.
      half = s.agent.store.signer(s.stranger).sign(Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(s.db.db).not_nil!, s.stranger.fingerprint, s.home.fingerprint))
      Burl::WriteTransaction.open(s.db.db) do |conn|
        conn.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
          s.stranger.fingerprint, s.home.fingerprint, half)
      end
      Burl::Identity::Link.state(s.db.db, s.home.fingerprint, s.stranger.fingerprint).should eq(Burl::Identity::Link::State::Theirs)
      s.get("/roots", s.signed(s.stranger, "GET", "/roots", s.nonce)).status_code.should eq(401)

      # Home's half alone for a fresh machine: pending.
      Burl::Identity::Link.sign_half!(s.db.db, s.agent.store.signer(s.home), s.stranger.fingerprint)
      Burl::WriteTransaction.open(s.db.db) do |conn|
        conn.exec("DELETE FROM cross_signatures WHERE signer_fingerprint = ?", s.stranger.fingerprint)
      end
      Burl::Identity::Link.state(s.db.db, s.home.fingerprint, s.stranger.fingerprint).should eq(Burl::Identity::Link::State::Pending)
      s.get("/roots", s.signed(s.stranger, "GET", "/roots", s.nonce)).status_code.should eq(401)
    end
  end
end

describe Burl::Serve::PairRequests do
  it "drops a request unanswered after LIFETIME, and keeps an answer a whole LIFETIME from when it was given" do
    requests = Burl::Serve::PairRequests.new(Random::Secure.random_bytes(32))
    root = Burl::Identity::Root.new("SHA256:x", Bytes.new(32), "pauls-pixel", "")
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    id, secret = requests.add(root, Bytes.new(64), "192.168.1.61:5000", t0).not_nil!
    requests.waiting_request(id, t0 + Burl::Serve::PairRequests::LIFETIME - 1.second).should_not be_nil
    requests.waiting_request(id, t0 + Burl::Serve::PairRequests::LIFETIME).should be_nil
    requests.poll(id, secret, t0 + Burl::Serve::PairRequests::LIFETIME).should be_nil
  end
end

describe "Accept on home (ID1-PAIR, burl-support2's Low)" do
  it "refuses a request whose half was made for another root than the one accepting" do
    with_signed_home do |s|
      ticket = spec_pair_request(s.host.base_url, s.gate.code, s.agent.store.signer(s.stranger))
      expect_raises(ArgumentError, /another root/) { s.host.accept_pair!(ticket.id, s.agent.store.signer(s.phone)) }
      pair_halves(s, s.phone.fingerprint, s.stranger.fingerprint).should eq(0)
      # Control: the root it asked for accepts it.
      s.host.accept_pair!(ticket.id, s.agent.store.signer(s.home))
      Burl::Identity::Link.linked?(s.db.db, s.home.fingerprint, s.stranger.fingerprint).should be_true
    end
  end
end

describe "What a signed request covers beyond its path (ID1-PAIR)" do
  it "signs the query too, so a request for one query is refused for another" do
    with_signed_home do |s|
      s.get("/roots?x=1", s.signed(s.phone, "GET", "/roots", s.nonce)).status_code.should eq(401)
      s.get("/roots?x=1", s.signed(s.phone, "GET", "/roots?x=1", s.nonce)).status_code.should eq(200)
    end
  end

  it "refuses a signed request outside a push that carries a body, which its signature does not cover" do
    with_signed_home do |s|
      headers = s.signed(s.phone, "GET", "/roots", s.nonce)
      OnChannel.get("#{s.host.base_url}/roots", headers: headers, body: "unsigned").status_code.should eq(401)
    end
  end
end

describe "Nonces.bucket (burl-support2 on 13fb386b)" do
  it "spells one address one way: IPv6 expanded and without its zone, IPv4-mapped as IPv4" do
    Burl::Serve::Nonces.bucket("192.168.1.66").should eq("192.168.1.66")
    Burl::Serve::Nonces.bucket("fd00:1:2:3::1").should eq("fd00:1:2:3:0:0:0:1")
    Burl::Serve::Nonces.bucket("FD00:0001:2:3:0:0:0:1").should eq("fd00:1:2:3:0:0:0:1")
    Burl::Serve::Nonces.bucket("fe80::1%eth0").should eq("fe80:0:0:0:0:0:0:1")
    Burl::Serve::Nonces.bucket("::ffff:192.168.1.66").should eq("192.168.1.66")
  end

  it "counts two hosts in one /64 separately, so one cannot take the other's share" do
    nonces = Burl::Serve::Nonces.new
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    Burl::Serve::Nonces::PER_PEER.times { nonces.issue(Burl::Serve::Nonces.bucket("fd00:1:2:3::66"), t0).should_not be_nil }
    nonces.issue(Burl::Serve::Nonces.bucket("fd00:1:2:3::66"), t0).should be_nil
    # Another spelling of the same address is the same peer.
    nonces.issue(Burl::Serve::Nonces.bucket("fd00:1:2:3:0:0:0:66"), t0).should be_nil
    # The laptop beside it on the same LAN still gets one.
    nonces.issue(Burl::Serve::Nonces.bucket("fd00:1:2:3::23"), t0).should_not be_nil
  end
end
describe "Serve::Host's nonce budget per machine (burl-support2 on 70419ddd)" do
  # A host bound on "::" as well as an IPv4 address hears one IPv4
  # machine under two spellings: "::ffff:127.0.0.1" on the dual-stack
  # socket, "127.0.0.1" on the other. Both are one peer, so both draw on
  # one PER_PEER; counted apart, that machine holds twice its share.
  it "counts one machine's two address spellings against one nonce budget" do
    with_signed_home(dual_stack: true) do |s|
      dual = "http://127.0.0.1:#{s.dual_port}/nonce"
      # Control: the dual-stack socket really does answer.
      OnChannel.get(dual).status_code.should eq(200)
      (Burl::Serve::Nonces::PER_PEER - 1).times { s.nonce }
      # The machine has spent its budget through the IPv4 socket.
      OnChannel.get("#{s.host.base_url}/nonce").status_code.should eq(429)
      # And the same machine through the dual-stack socket gets none either.
      OnChannel.get(dual).status_code.should eq(429)
    end
  end
end

# Plan 1629, D1 (Paul, 2026-11-21: a path prefix, signed): a host mounted
# at `/n/recipes` answers its routes under the mount, a signed request
# signs the path as sent, and a client keeps the path of its base URL.
describe "Serve::Host mounted under a prefix (plan 1629)" do
  it "answers its routes under the mount and nowhere else" do
    with_signed_home(mount: "/n/recipes") do |s|
      code = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code}
      OnChannel.get("#{s.host.base_url}/n/recipes/roots", headers: code).status_code.should eq(200)
      OnChannel.get("#{s.host.base_url}/roots", headers: code).status_code.should eq(404)
      OnChannel.get("#{s.host.base_url}/n/other/roots", headers: code).status_code.should eq(404)
      OnChannel.get("#{s.host.base_url}/n/recipesx/roots", headers: code).status_code.should eq(404)
      # The mount alone is the host's `/`: the sign-in page, which asks for no code.
      OnChannel.get("#{s.host.base_url}/n/recipes").status_code.should eq(200)
      # The control: a host with no mount answers `/roots` as it always did.
    end
    with_signed_home do |s|
      code = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code}
      OnChannel.get("#{s.host.base_url}/roots", headers: code).status_code.should eq(200)
    end
  end

  it "refuses a mount that is not a path of lowercase segments" do
    with_test_db do |db|
      ["n/recipes", "/n/recipes/", "/N/recipes", "/", "/n//recipes", "/n/a b"].each do |bad|
        expect_raises(ArgumentError, /a mount is empty or looks like/) { Burl::Serve::Host.new(db, mount: bad) }
      end
      Burl::Serve::Host.new(db, mount: "/n/recipes").mount.should eq("/n/recipes")
    end
  end

  it "signs the path as sent, so a signature for another path or notebook is refused" do
    with_signed_home(mount: "/n/recipes") do |s|
      s.get("/n/recipes/roots", s.signed(s.phone, "GET", "/n/recipes/roots", s.nonce)).status_code.should eq(200)
      s.get("/n/recipes/roots", s.signed(s.phone, "GET", "/roots", s.nonce)).status_code.should eq(401)
      s.get("/n/recipes/roots", s.signed(s.phone, "GET", "/n/work/roots", s.nonce)).status_code.should eq(401)
    end
  end

  it "has a client keep the path of its base URL, and sign it" do
    with_signed_home(mount: "/n/recipes") do |s|
      credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
      base = "#{s.host.base_url}/n/recipes/"
      Burl::Serve::Client.roots(base, credential).live.should_not be_empty

      before = s.notes
      with_scratch_path do |path|
        File.write(path, sreq_upload(s.db))
        Burl::Serve::Client.send(base, credential, path).nothing_to_do.should be_false
      end
      s.notes.should eq(before + 1)

      # The control: the same credential at the bare address reaches nothing.
      expect_raises(Burl::Serve::Client::Error) { Burl::Serve::Client.roots(s.host.base_url, credential) }
    end
  end

  it "carries its mount on the sign-in page, the cookie and the redirect" do
    with_signed_home(mount: "/n/recipes") do |s|
      login = OnChannel.get("#{s.host.base_url}/n/recipes/")
      login.body.should contain(%(action="/n/recipes/session"))

      posted = OnChannel.post("#{s.host.base_url}/n/recipes/session",
        headers: HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, body: "code=#{s.gate.code}")
      posted.status_code.should eq(303)
      posted.headers["Location"].should eq("/n/recipes/")
      posted.headers["Set-Cookie"].downcase.should contain("path=/n/recipes")

      cookie = posted.headers["Set-Cookie"].split(';').first
      home = OnChannel.get("#{s.host.base_url}/n/recipes/", headers: HTTP::Headers{"Cookie" => cookie})
      home.body.should contain(%(href="/n/recipes/burl"))
      home.body.should contain(%(action="/n/recipes/receive"))
      home.body.should_not contain("import-link")
    end
  end

  # A browser holding a stale cookie of the same name beside a fresh one
  # sends both in one Cookie header, and either order is possible.
  it "admits a valid session cookie whichever side of a stale one of the same name it sits" do
    with_signed_home do |s|
      name = Burl::Serve::Host::SESSION_COOKIE
      posted = OnChannel.post("#{s.host.base_url}/session", form: {"code" => s.gate.code})
      token = posted.cookies[name].value

      {"#{name}=#{token}", "#{name}=#{token}; #{name}=stale", "#{name}=stale; #{name}=#{token}"}.each do |header|
        OnChannel.get("#{s.host.base_url}/roots", headers: HTTP::Headers{"Cookie" => header})
          .status_code.should eq(200), "Cookie: #{header}"
      end

      # The absence control: two stale values admit nothing.
      OnChannel.get("#{s.host.base_url}/roots", headers: HTTP::Headers{"Cookie" => "#{name}=stale; #{name}=also-stale"})
        .status_code.should eq(401)
    end
  end

  it "names a mounted serve's cookie for its mount, so an unmounted serve's cookie does not shadow it" do
    with_signed_home(mount: "/n/recipes") do |s|
      name = Burl::Serve::Host.session_cookie_name("/n/recipes")
      name.should eq("burl_session_n_recipes")
      Burl::Serve::Host.session_cookie_name("").should eq(Burl::Serve::Host::SESSION_COOKIE)
      Burl::Serve::Host.session_cookie_name("/n/recipes-2").should_not eq(name)

      posted = OnChannel.post("#{s.host.base_url}/n/recipes/session",
        headers: HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, body: "code=#{s.gate.code}")
      posted.headers["Set-Cookie"].should start_with("#{name}=")
      token = posted.cookies[name].value

      # An unmounted serve's cookie, on path `/`, arrives last. The mounted
      # serve still reads its own.
      beside = HTTP::Headers{"Cookie" => "#{name}=#{token}; #{Burl::Serve::Host::SESSION_COOKIE}=left-by-another-serve"}
      OnChannel.get("#{s.host.base_url}/n/recipes/", headers: beside)
        .body.should contain(%(href="/n/recipes/burl"))

      # The absence control: the same valid token under the unmounted name
      # is not this serve's cookie, so a session from before the rename
      # lands on the code page once.
      under_old_name = HTTP::Headers{"Cookie" => "#{Burl::Serve::Host::SESSION_COOKIE}=#{token}"}
      OnChannel.get("#{s.host.base_url}/n/recipes/", headers: under_old_name)
        .body.should contain(%(action="/n/recipes/session"))
    end
  end
end

# FIX B3 (REVIEW 1628, b3-refused-after, Paul: "Yes, as drawn"): a phone
# draws a different banner for each of home's refusals, so home names the
# kind in REFUSAL_HEADER rather than leaving the phone to read the
# sentence. At the desk (note 1625) a 403 with receiving off and a 409
# with no shared history both reached the pair screen.
describe "Serve::Host's refusal kinds (FIX B3)" do
  it "names a signed request from a key not linked here as unlinked, on a pull and on a push" do
    with_signed_home do |s|
      response = s.get("/roots", s.signed(s.stranger, "GET", "/roots", s.nonce))
      response.status_code.should eq(401)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("unlinked")
      response.body.should contain("not linked with this host")

      upload = sreq_upload(s.db)
      headers = s.signed(s.stranger, "POST", "/receive", s.nonce, body: upload)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload)
      response.status_code.should eq(401)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("unlinked")

      # The client carries the kind, and it is not Stopped.
      stranger = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.stranger), s.host.host_key.pair.fingerprint)
      ex = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.roots(s.host.base_url, stranger) }
      ex.should_not be_a(Burl::Serve::Client::Stopped)
      ex.refusal.should eq("unlinked")
    end
  end

  it "names an unsigned request with no code as no kind at all: it was never a machine" do
    with_signed_home do |s|
      response = s.get("/roots", HTTP::Headers.new)
      response.status_code.should eq(401)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should be_nil
    end
  end

  it "names a linked phone's push as receive-off when receiving is off, and merges nothing" do
    with_signed_home do |s|
      s.host.close
      s.receive = false
      s.start!
      upload = sreq_upload(s.db)
      before = s.notes
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: upload)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: upload)
      response.status_code.should eq(403)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("receive-off")
      s.notes.should eq(before)

      credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
      ex = with_scratch_path do |path|
        File.write(path, upload)
        expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.send(s.host.base_url, credential, path) }
      end
      ex.refusal.should eq("receive-off")
    end
  end

  it "names a linked phone's push of a file with no history in common as no-common-root" do
    with_signed_home do |s|
      stray = with_test_db do |other|
        Burl::Notes.new(other.db).create(title: "Elsewhere", body: "never forked from home", parent_id: nil)
        other.save
        with_scratch_path do |path|
          other.publish_snapshot_to(path)
          File.open(path, "rb", &.gets_to_end).to_slice
        end
      end
      before = s.notes
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: stray)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: stray)
      response.status_code.should eq(409)
      response.body.should contain("no common root")
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("no-common-root")
      s.notes.should eq(before)

      # Control: a drain refused for another reason carries no kind.
      garbage = "not a burl file".to_slice
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: garbage)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: garbage)
      response.status_code.should_not eq(200)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should be_nil
    end
  end

  # The refusal the desk test met (note 1639, 15:39): a file that names no
  # tree home names, not even the empty one every database starts at,
  # which is what two real notebooks share once checkpoints have thinned.
  # The example above reaches the empty-tree sentence instead, so this one
  # removes the stray's rows for every tree home also names, and checks
  # the sentence, so it is this raise site that carries the kind.
  it "names a push that shares no named tree at all as no-common-root" do
    with_signed_home do |s|
      home_trees = [] of Bytes
      s.db.db.query("SELECT hash FROM merkle_roots") { |rs| rs.each { home_trees << rs.read(Bytes) } }
      stray = with_test_db do |other|
        Burl::Notes.new(other.db).create(title: "Elsewhere", body: "never forked from home", parent_id: nil)
        other.save
        home_trees.each { |hash| other.db.exec("DELETE FROM merkle_roots WHERE hash = ? AND kind != 'live'", hash) }
        with_scratch_path do |path|
          other.publish_snapshot_to(path)
          File.open(path, "rb", &.gets_to_end).to_slice
        end
      end
      before = s.notes
      headers = s.signed(s.phone, "POST", "/receive", s.nonce, body: stray)
      response = OnChannel.post("#{s.host.base_url}/receive", headers: headers, body: stray)
      response.status_code.should eq(409)
      response.body.should contain("names no tree that file also names")
      response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq("no-common-root")
      s.notes.should eq(before)
    end
  end
end

# Plan 1507, F5-A (burl-router's review on 1643): an admitted `GET /roots`
# says whether home takes a `.burl` back, so a phone with answers waiting
# is told before it uploads. Only after admission: the unlinked caller is
# the control that the header leaks nothing.
describe "Serve::Host's receive header on /roots (F5-A)" do
  it "says on or off to an admitted caller, and nothing to one refused" do
    with_signed_home do |s|
      admitted = s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce))
      admitted.status_code.should eq(200)
      admitted.headers[Burl::Serve::Host::RECEIVE_HEADER]?.should eq("on")

      refused = s.get("/roots", s.signed(s.stranger, "GET", "/roots", s.nonce))
      refused.status_code.should eq(401)
      refused.headers[Burl::Serve::Host::RECEIVE_HEADER]?.should be_nil

      s.host.close
      s.receive = false
      s.start!
      off = s.get("/roots", s.signed(s.phone, "GET", "/roots", s.nonce))
      off.headers[Burl::Serve::Host::RECEIVE_HEADER]?.should eq("off")

      credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
      Burl::Serve::Client.roots(s.host.base_url, credential).receive.should be_false
    end
  end
end

# Plan 1629 LINK-1 (ADR-0059 section 6): a served fork records who it was
# made for, and a retire by another holder is refused before anything is
# said about the fork's state.
describe "POST /fork and the fork's holder (ADR-0059)" do
  it "records the signer for a signed caller and `code` for a code caller, and refuses a retire by the other" do
    with_signed_home(forks: true) do |s|
      stable_id = s.db.db.scalar("SELECT stable_id FROM notes LIMIT 1").as(String)
      route = "/fork?note=#{stable_id}"

      # A code caller's fork: holder `code`.
      by_code = OnChannel.post("#{s.host.base_url}#{route}", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code})
      by_code.status_code.should eq(200)
      code_copy = by_code.headers[Burl::Serve::Host::COPY_HEADER]
      s.db.db.scalar("SELECT holder FROM published_copies WHERE copy_id = ?", code_copy).as(String).should eq("code")

      # A signed caller's fork: holder is the signer's fingerprint.
      signed_route = ->(path : String) { s.signed(as: s.phone, method: "POST", path: path, nonce: s.nonce) }
      mine = OnChannel.post("#{s.host.base_url}#{route}", headers: signed_route.call(route))
      mine.status_code.should eq(200)
      phone_copy = mine.headers[Burl::Serve::Host::COPY_HEADER]
      s.db.db.scalar("SELECT holder FROM published_copies WHERE copy_id = ?", phone_copy).as(String).should eq(s.phone.fingerprint)

      # The signer asking to retire the code caller's fork is refused as not its own...
      retire_code = "#{route}&retire=#{code_copy}"
      refused = OnChannel.post("#{s.host.base_url}#{retire_code}", headers: signed_route.call(retire_code))
      refused.headers[Burl::Serve::Host::RETIRED_HEADER].should contain("made for another device")
      refused.headers[Burl::Serve::Host::RETIRED_HEADER].should_not contain(s.phone.fingerprint)
      # ... and the control: its own fork is past that check (it has not drained, which is the next answer).
      retire_mine = "#{route}&retire=#{phone_copy}"
      own = OnChannel.post("#{s.host.base_url}#{retire_mine}", headers: signed_route.call(retire_mine))
      own.headers[Burl::Serve::Host::RETIRED_HEADER].should contain("not drained yet")

      # A code caller asking to retire the signer's fork is refused too.
      other = OnChannel.post("#{s.host.base_url}#{route}&retire=#{phone_copy}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code})
      other.headers[Burl::Serve::Host::RETIRED_HEADER].should contain("made for another device")
    end
  end
end

# Plan 1629 LINK-2c (burl-droidkey's LINK-A, o4): GET /host names the notebook, so a phone that kept a
# pairing can learn with one signed read, and no code, which notebook is at an address and whether it
# is linked there. The id is for links only (ADR-0059) and goes only to a caller /host already admits:
# the code, a linked signature, or an import bearer.
describe "GET /host names the notebook (LINK-2c)" do
  it "tells a linked key's signed read which notebook this is" do
    with_signed_home do |s|
      response = s.get("/host", s.signed(s.phone, "GET", "/host", s.nonce))
      response.status_code.should eq(200)
      JSON.parse(response.body)["notebook"].as_s.should eq(Burl::Identity::Link.notebook_of(s.db.db))
    end
  end

  it "tells a caller holding the code, who could read it at GET /pair anyway" do
    with_signed_home do |s|
      response = s.get("/host", HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code})
      response.status_code.should eq(200)
      JSON.parse(response.body)["notebook"].as_s.should eq(Burl::Identity::Link.notebook_of(s.db.db))
    end
  end

  it "tells a signed key that is not linked nothing: the one 401, marked unlinked, with no id in it" do
    with_signed_home do |s|
      response = s.get("/host", s.signed(s.stranger, "GET", "/host", s.nonce))
      response.status_code.should eq(401)
      response.headers[Burl::Serve::Host::REFUSAL_HEADER].should eq(Burl::Serve::Host::REFUSED_UNLINKED)
      response.body.should_not contain(Burl::Identity::Link.notebook_of(s.db.db).not_nil!)
    end
  end

  it "tells an unauthenticated caller nothing" do
    with_signed_home do |s|
      response = s.get("/host", HTTP::Headers.new)
      response.status_code.should eq(401)
      response.body.should_not contain(Burl::Identity::Link.notebook_of(s.db.db).not_nil!)
    end
  end

  it "leaves the field out of a file that has no id, and admits no signed key there at all" do
    with_signed_home do |s|
      s.db.db.exec("DELETE FROM notebook_identity")
      Burl::Identity::Link.notebook_of(s.db.db).should be_nil
      # The code still reads /host, and its answer has no notebook: that is how an older home reads, and a
      # phone falls back to the code screen. A link verifies under the file's id (LINK-2), so a file with
      # none admits no signed key, the linked phone included: the one 401.
      coded = s.get("/host", HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code})
      coded.status_code.should eq(200)
      JSON.parse(coded.body)["notebook"]?.should be_nil
      s.get("/host", s.signed(s.phone, "GET", "/host", s.nonce)).status_code.should eq(401)
    end
  end
end

# Plan 247, WIRECOMPRESS: a signature covers the method, the path, the
# body's SHA-256, the host key and the nonce (`SignedRequest.statement`),
# and no header. X-Burl-Encoding is a header, so asking for gzip changes
# nothing the signature says, and a compressed answer is still the answer
# to the request that was signed.
describe "Serve::Host's signed requests with a gzip answer (WIRECOMPRESS)" do
  it "verifies a signed GET /burl that accepts gzip, and answers it compressed" do
    with_signed_home do |s|
      headers = s.signed(s.phone, "GET", "/burl", s.nonce)
      headers["X-Burl-Encoding"] = "gzip"
      answer = OnChannel.new(URI.parse(s.host.base_url)) do |client|
        client.compress = false
        client.get("/burl", headers: headers)
      end
      answer.status_code.should eq(200)
      answer.headers["Content-Encoding"]?.should eq("gzip")
      raw = Compress::Gzip::Reader.open(IO::Memory.new(answer.body.to_slice), &.getb_to_end)
      Digest::SHA256.new.update(raw).final.hexstring.should eq(answer.headers[Burl::Serve::Host::DIGEST_HEADER])

      # Controls: the same request signed for another path is refused with
      # the header on, and a replayed nonce is spent.
      forged = s.signed(s.phone, "GET", "/roots", s.nonce)
      forged["X-Burl-Encoding"] = "gzip"
      s.get("/burl", forged).status_code.should eq(401)
      s.get("/burl", headers).status_code.should eq(401)
    end
  end

  it "fetches a snapshot with a Signed credential through the compressed stream" do
    with_signed_home do |s|
      credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
      with_scratch_path do |path|
        done = Burl::Serve::Client.fetch(s.host.base_url, credential, path, gzip: true)
        done.bytes.should eq(File.size(path))
        Burl::Database.open(path).tap(&.close)
      end
    end
  end
end

# The up direction by diff (plan 247 slice B, design note 1930, "Up by
# diff"): a sender's live tree as the objects home lacks. The sender here
# is a snapshot of home with one edit, as a desk's would be.
private def sreq_sender(s : SignedHome, &)
  with_scratch_path do |path|
    s.db.publish_snapshot_to(path)
    sender = Burl::Database.open(path)
    begin
      id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
      Burl::Notes.new(sender.db).append_body(id, "sent by diff")
      sender.save
      yield sender
    ensure
      sender.close
    end
  end
end

private def sreq_up_body(s : SignedHome, sender : Burl::Database) : String
  Burl::SyncExchange.up(sender, s.db.merkle.roots.map(&.hash).uniq).to_json
end

private def sreq_home_body(s : SignedHome) : String
  s.db.db.query_one("SELECT body FROM notes WHERE title = 'Home note'", as: String)
end

describe "POST /sync/up from a paired machine" do
  # Predicted: a linked key's signed upload is drained and its line lands;
  # a stranger's is refused and lands nothing.
  it "drains a linked key's upload and refuses a stranger's" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        body = sreq_up_body(s, sender)
        stranger = s.signed(s.stranger, "POST", "/sync/up", s.nonce, body: body)
        OnChannel.post("#{s.host.base_url}/sync/up", headers: stranger, body: body).status_code.should eq(401)
        sreq_home_body(s).should_not contain("sent by diff")
        headers = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: body)
        response = OnChannel.post("#{s.host.base_url}/sync/up", headers: headers, body: body)
        response.status_code.should eq(200)
        JSON.parse(response.body)["theirs_root"].as_s.should eq(sender.merkle.root_hash)
        sreq_home_body(s).should contain("sent by diff")
        s.db.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'sync-up:%'").as(Int64).should eq(0)
        # And an upload that sent no bytes leaves nothing in the host's folder
        # (burl-ui-spec's leak guard found them on 57e8494e0): its body is
        # gone, and no sender's folder was made.
        Dir.children(s.host.@up_bytes_root.not_nil!).should be_empty
      end
    end
  end

  # As `/sync/tree` (the break pass on 34d819f14, F1): the head is checked
  # before a byte of the body is read. Predicted: a forged head is refused
  # at once; the control, a good head, is still waiting for its body.
  it "refuses a bad head signature without reading the body" do
    with_signed_home do |s|
      declared = "x" * 1_000_000
      forged = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: declared, head_by: s.stranger)
      sreq_raw_status(s, "/sync/up", forged, declared.bytesize).should eq("401")
      good = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: declared)
      sreq_raw_status(s, "/sync/up", good, declared.bytesize).should eq("timeout")
    end
  end

  # Predicted: over the cap is 413 on the declared length, signed or by
  # the code, and a signed upload with no length is 411; the route off is
  # 404 before any of the body is read.
  it "refuses by length before reading, and answers 404 with the route off" do
    with_signed_home do |s|
      over = s.host.@max_receive_bytes + 1
      headers = s.signed(s.phone, "POST", "/sync/up", s.nonce)
      sreq_raw_status(s, "/sync/up", headers, over).should eq("413")
      coded = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => s.gate.code}
      sreq_raw_status(s, "/sync/up", coded, over).should eq("413")
      chunked = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: "{}")
      OnChannel.post("#{s.host.base_url}/sync/up", headers: chunked, body: IO::Memory.new("{}")).status_code.should eq(411)
      s.host.sync_enabled = false
      good = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: "x" * 1000)
      sreq_raw_status(s, "/sync/up", good, 1000).should eq("404")
    end
  end

  # Predicted: a body other than the one signed, of the same length, is
  # refused by the body signature and lands nothing.
  it "refuses a body other than the one the key signed" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        body = sreq_up_body(s, sender)
        at = body.index!(%("root":")) + %("root":").size
        other = "#{body[0, at]}#{body[at] == '0' ? '1' : '0'}#{body[(at + 1)..]}"
        other.bytesize.should eq(body.bytesize)
        headers = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: body)
        OnChannel.post("#{s.host.base_url}/sync/up", headers: headers, body: other).status_code.should eq(401)
        sreq_home_body(s).should_not contain("sent by diff")
      end
    end
  end

  # Predicted: an attachment's bytes home lacks are asked for by digest
  # (409), sent to /sync/up/file, and the upload then drains, by the
  # client in one call; bytes that are not the digest named are 400.
  it "asks for the attachment bytes it lacks, and checks them" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        bytes = "picture bytes".to_slice
        Burl::Attachments.new(sender.db).add(id, "pic.png", bytes, "image/png")
        sender.save
        digest = Burl::Attachments.content_digest(bytes)
        body = sreq_up_body(s, sender)
        headers = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: body)
        asked = OnChannel.post("#{s.host.base_url}/sync/up", headers: headers, body: body)
        asked.status_code.should eq(409)
        JSON.parse(asked.body)["lacking"].as_a.map(&.as_s).should eq([digest])

        wrong = "other bytes".to_slice
        path = "/sync/up/file?digest=#{digest}"
        headers = s.signed(s.phone, "POST", path, s.nonce, body: wrong)
        OnChannel.post("#{s.host.base_url}#{path}", headers: headers, body: wrong).status_code.should eq(400)

        credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
        sent = Burl::Serve::Client.send_up(s.host.base_url, credential, sender, s.db.merkle.roots.map(&.hash).uniq).not_nil!
        sent.nothing_to_do.should be_false
        sreq_home_body(s).should contain("sent by diff")
        home_id = s.db.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        Burl::Attachments.new(s.db.db).list(home_id).map(&.filename).should contain("pic.png")
      end
    end
  end

  # Predicted: an older home (404) and a refused drain from objects (409)
  # each answer nil, for the caller to upload its whole file instead.
  it "answers nil for an older home and for a refused drain" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        held = s.db.merkle.roots.map(&.hash).uniq
        s.host.sync_enabled = false
        Burl::Serve::Client.send_up(s.host.base_url, s.gate.code, sender, held).should be_nil
        s.host.sync_enabled = true
        # A sender that shares nothing with home: no base, so the drain
        # from objects is refused, as a whole snapshot of it would be.
        with_test_db do |stranger|
          Burl::Notes.new(stranger.db).create(title: "Elsewhere", body: "x", parent_id: nil)
          stranger.save
          Burl::Serve::Client.send_up(s.host.base_url, s.gate.code, stranger, held).should be_nil
        end
        # The control: the related sender drains by diff.
        Burl::Serve::Client.send_up(s.host.base_url, s.gate.code, sender, held).not_nil!.nothing_to_do.should be_false
      end
    end
  end

  # The /sync/up break pass on 7c88b1e95, M1: bytes sent ahead of an
  # upload used to land in the notebook as `files` rows no note held, and
  # stayed for good. Predicted: they wait in the spool instead, the
  # notebook unchanged; the upload that names them drains and spends them;
  # bytes no upload comes for are dropped once they are an hour old.
  it "keeps bytes sent ahead out of the notebook, and drops them once spent or stale" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        bytes = "picture bytes".to_slice
        Burl::Attachments.new(sender.db).add(id, "pic.png", bytes, "image/png")
        sender.save
        digest = Burl::Attachments.content_digest(bytes)
        files_before = s.db.db.scalar("SELECT count(*) FROM files").as(Int64)
        path = "/sync/up/file?digest=#{digest}"
        headers = s.signed(s.phone, "POST", path, s.nonce, body: bytes)
        OnChannel.post("#{s.host.base_url}#{path}", headers: headers, body: bytes).status_code.should eq(204)
        s.db.db.scalar("SELECT count(*) FROM files").as(Int64).should eq(files_before)
        waiting = sreq_waiting(s, s.phone.fingerprint, digest)
        File.exists?(waiting).should be_true
        credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
        Burl::Serve::Client.send_up(s.host.base_url, credential, sender, s.db.merkle.roots.map(&.hash).uniq).not_nil!
        File.exists?(waiting).should be_false
        # Spent, its sender's directory goes too; the host's own folder
        # stays until the host stops.
        Dir.exists?(File.dirname(waiting)).should be_false
        Dir.children(s.host.@up_bytes_root.not_nil!).should be_empty

        # Never drained: an hour old, it goes at the next request.
        stale = "stale bytes".to_slice
        stale_digest = Burl::Attachments.content_digest(stale)
        path = "/sync/up/file?digest=#{stale_digest}"
        headers = s.signed(s.phone, "POST", path, s.nonce, body: stale)
        OnChannel.post("#{s.host.base_url}#{path}", headers: headers, body: stale).status_code.should eq(204)
        stale_path = sreq_waiting(s, s.phone.fingerprint, stale_digest)
        File.touch(stale_path, Time.utc - 2.hours)
        headers = s.signed(s.phone, "POST", path, s.nonce, body: "x")
        OnChannel.post("#{s.host.base_url}#{path}", headers: headers, body: "x").status_code.should eq(400)
        File.exists?(stale_path).should be_false
      end
    end
  end

  # M2: the JSON is parsed whole, so its cap is far below /receive's.
  # Predicted: an upload over it is a 413 on its declared length, and the
  # client then sends the whole file, which drains.
  it "turns away an upload over its own cap, and the client sends the whole file" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        s.host.sync_up_json_cap = 1000_i64
        body = sreq_up_body(s, sender)
        body.bytesize.should be > 1000
        headers = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: body)
        sreq_raw_status(s, "/sync/up", headers, body.bytesize).should eq("413")
        Burl::Serve::Client.send_up(s.host.base_url, s.gate.code, sender, s.db.merkle.roots.map(&.hash).uniq).should be_nil
      end
    end
  end

  # M3: an absent handle home holds for the same digest used to be taken
  # as it was, and the attachment arrived with no bytes. Predicted: home
  # asks for the bytes, and the drain fills the handle with them.
  it "fills an absent handle home holds with the bytes the upload sends" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        bytes = Random.new(5).random_bytes(300_000)
        Burl::Attachments.new(sender.db).add_chunked(id, "big.bin", bytes, "application/octet-stream")
        sender.save
        digest = Burl::Attachments.content_digest(bytes)
        handle = Burl::WriteTransaction.open(s.db.db) do |conn|
          conn.scalar("INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec) VALUES (?, 'big.bin', NULL, ?, 0, 'stored') RETURNING id",
            digest, bytes.size.to_i64).as(Int64)
        end
        up = Burl::SyncExchange.up(sender, s.db.merkle.roots.map(&.hash).uniq)
        Burl::SyncExchange.lacking(s.db, up).should eq([digest])
        credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
        Burl::Serve::Client.send_up(s.host.base_url, credential, sender, s.db.merkle.roots.map(&.hash).uniq).not_nil!
        Burl::Attachments.file_bytes?(s.db.db, handle).should eq(bytes)
      end
    end
  end

  # M1 too: bytes no upload names could pile up in the spool for an hour
  # each. Predicted: past the cap on what may wait at once, the next bytes
  # are a 413 and are not kept; bytes under it are taken.
  it "caps the bytes that may wait for uploads at once" do
    with_signed_home do |s|
      s.host.up_bytes_cap = 30_i64
      first = "twenty bytes, give or".to_slice
      second = "and twenty more bytes".to_slice
      [{first, 204}, {second, 413}].each do |(bytes, status)|
        digest = Burl::Attachments.content_digest(bytes)
        path = "/sync/up/file?digest=#{digest}"
        headers = s.signed(s.phone, "POST", path, s.nonce, body: bytes)
        OnChannel.post("#{s.host.base_url}#{path}", headers: headers, body: bytes).status_code.should eq(status)
        File.exists?(sreq_waiting(s, s.phone.fingerprint, digest)).should eq(status == 204)
      end
    end
  end

  # The second re-run on ea60c7056, HIGH: an attachment's digest named a
  # spool file before anything checked it. Predicted: an upload naming a
  # "../" digest is refused as itself, never answered with a "lacking"
  # list that would say whether such a file exists.
  it "refuses a digest that is not a hash before looking anything up by it" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        Burl::Attachments.new(sender.db).add(id, "pic.png", "picture".to_slice, "image/png")
        sender.save
        up = Burl::SyncExchange.up(sender, s.db.merkle.roots.map(&.hash).uniq)
        evil = up.copy_with(notes: up.notes.map { |n| n.copy_with(attachments: n.attachments.map { |a| a.copy_with(digest: "../../../no-such-file-here") }) })
        body = evil.to_json
        headers = s.signed(s.phone, "POST", "/sync/up", s.nonce, body: body)
        response = OnChannel.post("#{s.host.base_url}/sync/up", headers: headers, body: body)
        response.status_code.should eq(409)
        response.body.should_not contain("lacking")
        response.body.should contain("not a hash")
      end
    end
  end

  # LOW 7: one sender's upload spent another's bytes. Predicted: bytes the
  # phone sent ahead stay waiting after a code holder's upload naming the
  # same digest drains.
  it "keeps one sender's waiting bytes out of another's upload" do
    with_signed_home do |s|
      sreq_sender(s) do |sender|
        id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        bytes = "shared picture".to_slice
        Burl::Attachments.new(sender.db).add(id, "pic.png", bytes, "image/png")
        sender.save
        digest = Burl::Attachments.content_digest(bytes)
        path = "/sync/up/file?digest=#{digest}"
        headers = s.signed(s.phone, "POST", path, s.nonce, body: bytes)
        OnChannel.post("#{s.host.base_url}#{path}", headers: headers, body: bytes).status_code.should eq(204)
        Burl::Serve::Client.send_up(s.host.base_url, s.gate.code, sender, s.db.merkle.roots.map(&.hash).uniq).not_nil!
        File.exists?(sreq_waiting(s, s.phone.fingerprint, digest)).should be_true
        File.exists?(sreq_waiting(s, Burl::Fork::CODE_HOLDER, digest)).should be_false
      end
    end
  end

  # MEDIUM 4: the spool's cap counted bytes, not files. Predicted: past the
  # cap on files that may wait at once, the next is a 413 and not kept.
  it "caps the files that may wait for uploads at once" do
    with_signed_home do |s|
      s.host.up_files_cap = 1
      ["one".to_slice, "two".to_slice].each_with_index do |bytes, i|
        digest = Burl::Attachments.content_digest(bytes)
        path = "/sync/up/file?digest=#{digest}"
        headers = s.signed(s.phone, "POST", path, s.nonce, body: bytes)
        OnChannel.post("#{s.host.base_url}#{path}", headers: headers, body: bytes).status_code.should eq(i.zero? ? 204 : 413)
        File.exists?(sreq_waiting(s, s.phone.fingerprint, digest)).should eq(i.zero?)
      end
      # And when its bytes are turned away, send_up answers nil, so the
      # client sends its whole file instead.
      sreq_sender(s) do |sender|
        id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
        Burl::Attachments.new(sender.db).add(id, "pic.png", "a third".to_slice, "image/png")
        sender.save
        credential = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), s.host.host_key.pair.fingerprint)
        Burl::Serve::Client.send_up(s.host.base_url, credential, sender, s.db.merkle.roots.map(&.hash).uniq).should be_nil
      end
    end
  end
end

# Where `holder`'s bytes for `digest` wait on `s`'s home.
private def sreq_waiting(s : SignedHome, holder : String, digest : String) : String
  File.join(s.host.@up_bytes_root.not_nil!, Digest::SHA256.hexdigest(holder)[0, 16], digest)
end

private def tie_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |note| note.title == title }
end

private def tie_set(db : Burl::Database, title : String, body : String) : Nil
  Burl::Notes.new(db.db).set_body(tie_note(db, title).id, body)
  db.save
end

# `title`'s body as `lines`, each keeping the id of the line in its place.
private def tie_edit(db : Burl::Database, title : String, lines : Array(String)) : Nil
  notes = Burl::Notes.new(db.db)
  id = tie_note(db, title).id
  ids = notes.blocks.of(id).map(&.stable_id.as(String?))
  notes.set_body_lines(id, lines.map_with_index { |text, i| {ids[i]?, text} })
  db.save
end

private def tie_last_drain(db : Burl::Database) : String
  db.db.scalar("SELECT import_id FROM imports ORDER BY rowid DESC LIMIT 1").as(String)
end

# Home goes back to the tree from before drain `import_id`, by the checkout
# History and checkpoints use.
private def tie_revert_before_drain(home : Burl::Database, import_id : String) : Nil
  name = "spec:before-drain"
  home.merkle.pin!(name, Burl::Drains.pre_import_of(home.db, import_id).not_nil!)
  begin
    Burl::Checkout.revert!(home, name)
  ensure
    home.merkle.unpin!(name)
  end
end

private def tie_file_merge(into : Burl::Database, from : Burl::Database) : Nil
  with_scratch_path do |path|
    from.publish_snapshot_to(path)
    into.import_from!(path)
    into.save
  end
end

private def tie_push(s : SignedHome, code, sender : Burl::Database, held : Array(String)? = nil) : Nil
  held ||= s.db.merkle.roots.map(&.hash).uniq.select { |hash| sender.merkle.object_kind(hash) }
  Burl::Serve::Client.send_up(s.host.base_url, code, sender, held).should_not be_nil
end

private def tie_pull(s : SignedHome, code, desk : Burl::Database) : Nil
  url = s.host.base_url
  with_scratch_path do |pulled|
    identity = Burl::Serve::Client.identify(url, code)
    Burl::Serve::Client.pull_by_diff(desk, url, code, identity, Burl::Serve::Client.roots(url, code, identity), pulled).should_not be_nil
    desk.import_from!(pulled, from_network: true)
    desk.save
  end
end

# A serving home with three notes, a second paired key for B, and A, a whole
# copy taken now. Yields the two signing credentials.
private def tie_home(&)
  ChannelRig.config do
    with_signed_home do |s|
      home = s.db
      Burl::Identity::Link.sign_half!(home.db, s.agent.store.signer(s.home), s.stranger.fingerprint)
      Burl::Identity::Link.sign_half!(home.db, s.agent.store.signer(s.stranger), s.home.fingerprint)
      {"Plan", "Other"}.each { |title| Burl::Notes.new(home.db).create(nil, title, body: title.downcase) }
      home.save
      pair = s.host.host_key.pair
      signs = Burl::Serve::HostStatement.make(s.agent.store.signer(s.home), pair, 1_800_000_000_i64)
      Burl::Serve::KnownHosts.pin!("127.0.0.1", pair.fingerprint)
      Burl::Serve::KnownHostKeys.meet!(s.host.base_url, Burl::Serve::Client::Identity.new(nil, pair.fingerprint, "home", nil, pair.public_key, signs), [s.home])
      a_key = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.phone), pair.fingerprint)
      b_key = Burl::Serve::Client::Signed.new(s.agent.store.signer(s.stranger), pair.fingerprint)
      with_scratch_path do |a_path|
        home.publish_snapshot_to(a_path)
        a = Burl::Database.open(a_path)
        begin
          yield s, a, a_key, b_key
        ensure
          a.close
        end
      end
    end
  end
end

# B's line replaced, for a line home changed before the merge (Plan) and one
# the merged sender A changed (Other).
private def tie_b_replaces(home : Burl::Database, b : Burl::Database, come_back : -> Nil) : Nil
  tie_note(b, "Plan").body.should eq("home plan")
  tie_note(b, "Other").body.should eq("a other")
  tie_set(b, "Plan", "b plan")
  tie_set(b, "Other", "b other")
  come_back.call
  {tie_note(home, "Plan").body, tie_note(home, "Other").body}.should eq({"b plan", "b other"})
end

describe "a merge's record of a meeting is not the base for another copy (TIEBASE)" do
  {"by a file merge", "sending with a code", "sending for the first time after pairing",
   "paired and synced before"}.each do |way|
    {false, true}.each do |edit_between|
      between = edit_between ? ", home edited after the merge" : ""
      it "keeps B's replaced lines replaced, B coming back #{way}#{between}" do
        tie_home do |s, a, a_key, b_key|
          home = s.db
          with_scratch_path do |b_path|
            b = nil.as(Burl::Database?)
            if way == "paired and synced before"
              home.publish_snapshot_to(b_path)
              b = first = Burl::Database.open(b_path)
              Burl::Notes.new(first.db).create(nil, "B was here", body: "x")
              first.save
              tie_pull(s, b_key, first)
              tie_push(s, b_key, first)
            end
            tie_set(home, "Plan", "home plan")
            tie_set(a, "Other", "a other")
            way == "by a file merge" ? tie_file_merge(home, a) : tie_push(s, a_key, a)
            tie_set(home, "Home note", "home edited since") if edit_between
            if synced = b
              tie_pull(s, b_key, synced)
            else
              home.publish_snapshot_to(b_path)
              b = Burl::Database.open(b_path)
            end
            copy = b.not_nil!
            begin
              tie_b_replaces(home, copy, -> do
                case way
                when "by a file merge"     then tie_file_merge(home, copy)
                when "sending with a code" then tie_push(s, s.gate.code, copy)
                else                            tie_push(s, b_key, copy)
                end
              end)
            ensure
              copy.close
            end
          end
        end
      end
    end
  end

  # The merge's record and home's next edit in one millisecond, and a clock
  # that steps back between them: the record's time is then not before the
  # edit's. Written here, since no run can be made to tick that way.
  {0, 5}.each do |ahead_ms|
    it "keeps B's replaced line replaced when the record is #{ahead_ms} ms ahead of home's next edit" do
      tie_home do |s, a, _a_key, _b_key|
        home = s.db
        tie_set(home, "Plan", "home plan")
        tie_set(a, "Other", "a other")
        tie_file_merge(home, a)
        tie_set(home, "Home note", "home edited since")
        home.db.exec(<<-SQL, "+#{ahead_ms / 1000.0} seconds")
          UPDATE merkle_roots SET created_at = (SELECT strftime('%Y-%m-%dT%H:%M:%fZ', max(created_at), ?)
            FROM merkle_roots WHERE kind = 'checkpoint') WHERE name LIKE 'import:%:consumed'
          SQL
        with_scratch_path do |b_path|
          home.publish_snapshot_to(b_path)
          b = Burl::Database.open(b_path)
          begin
            tie_b_replaces(home, b, -> { tie_file_merge(home, b) })
          ensure
            b.close
          end
        end
      end
    end
  end

  # A phone carries one note and below, as a fork home recorded.
  it "keeps a phone's replaced line replaced when the phone forked after the merge" do
    tie_home do |s, a, a_key, _b_key|
      home = s.db
      tie_set(home, "Plan", "home plan")
      tie_set(a, "Other", "a other")
      tie_push(s, a_key, a)
      with_scratch_path do |path|
        Burl::Fork.write!(home, tie_note(home, "Plan").id, path)
        phone = Burl::Database.open(path)
        begin
          held = [Burl::Merkle.hex(phone.db.query_one("SELECT fork_root FROM published_copies WHERE is_copy = 1", as: Bytes))]
          tie_set(phone, "Plan", "phone plan")
          tie_push(s, s.gate.code, phone, held)
          tie_note(home, "Plan").body.should eq("phone plan")
        ensure
          phone.close
        end
      end
    end
  end
end

# Home edits again, then `later` passes for both files' checkpoints, which are
# thinned as a save would.
private def tie_thin(dbs : Array(Burl::Database), later : Time::Span) : Nil
  dbs.each do |db|
    db.db.exec(<<-SQL, "-#{later.total_seconds.to_i} seconds")
      UPDATE merkle_roots SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', created_at, ?)
      SQL
    db.merkle.prune_checkpoints!(48, 365, 3650)
  end
end

# Home edits the note `title`, which the only merge here brought, and archives
# it, as a build up to 1.85 did, when the rows it has left are the one from before the merge and, if it
# still has it, the merge's history row: the merge's result names the version
# from before the edit.
private def tie_hole_result(home : Burl::Database, title : String) : Nil
  result = home.db.query_one("SELECT merged_root FROM imports", as: Bytes)
  tie_set(home, title, "edited since")
  home.db.exec(<<-SQL)
    DELETE FROM merkle_roots WHERE kind <> 'live' AND coalesce(reason, '') <> 'before' AND coalesce(reason, '') NOT LIKE 'import %'
    SQL
  note = tie_note(home, title)
  Burl::Archive.archive!(Burl::Notes.new(home.db), note.id)
  squash_as_1_85(home, note.stable_id)
  home.save
end

describe "what a merge leaves for a copy that returns later (TIEBASE)" do
  it "adds no row for five more syncs with nothing edited" do
    tie_home do |s, a, a_key, _b_key|
      home = s.db
      tie_set(home, "Plan", "home plan")
      tie_set(a, "Other", "a other")
      tie_push(s, a_key, a)
      rows = -> { {home.merkle.roots.size, a.merkle.roots.size} }
      # A meeting's last pin lands on the second sync.
      2.times do
        tie_pull(s, a_key, a)
        tie_push(s, a_key, a)
      end
      first = rows.call
      5.times do
        tie_pull(s, a_key, a)
        tie_push(s, a_key, a)
      end
      rows.call.should eq(first)
    end
  end

  {1.hour, 1.day}.each do |later|
    {"home", "B"}.each do |editor|
      it "keeps the replaced lines replaced #{later.total_hours.to_i} h later, #{editor} edited after the merge" do
        tie_home do |s, a, _a_key, _b_key|
          home = s.db
          tie_set(home, "Plan", "home plan")
          tie_set(a, "Other", "a other")
          tie_file_merge(home, a)
          with_scratch_path do |b_path|
            home.publish_snapshot_to(b_path)
            b = Burl::Database.open(b_path)
            begin
              tie_set(editor == "home" ? home : b, "Home note", "edited since")
              tie_thin([home, b], later)
              tie_b_replaces(home, b, -> { tie_file_merge(home, b) })
            ensure
              b.close
            end
          end
        end
      end
    end
  end

  # A merges by file, which fast-forwards home; B's copy is merged back; then
  # A returns, having replaced a line of its own.
  it "keeps A's replaced line replaced after a third notebook merged in between" do
    tie_home do |s, a, _a_key, _b_key|
      home = s.db
      tie_set(a, "Other", "a other")
      tie_file_merge(home, a)
      with_scratch_path do |b_path|
        home.publish_snapshot_to(b_path)
        b = Burl::Database.open(b_path)
        begin
          tie_set(b, "Plan", "b plan")
          tie_file_merge(home, b)
          tie_set(a, "Other", "a again")
          tie_file_merge(home, a)
          {tie_note(home, "Plan").body, tie_note(home, "Other").body}.should eq({"b plan", "a again"})
        ensure
          b.close
        end
      end
    end
  end

  # The sender confirms what it has after home's next save, so the record of
  # that is newer than the checkpoint B's copy was taken at.
  it "keeps B's replaced lines replaced when A's meeting is newer than B's copy" do
    tie_home do |s, a, a_key, _b_key|
      home = s.db
      tie_set(a, "Other", "a other")
      tie_push(s, a_key, a)
      tie_set(home, "Plan", "home plan")
      home.db.exec("UPDATE merkle_roots SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', created_at, '+1 second') WHERE name LIKE 'met:%' OR name LIKE 'import:%:consumed'")
      with_scratch_path do |b_path|
        home.publish_snapshot_to(b_path)
        b = Burl::Database.open(b_path)
        begin
          tie_b_replaces(home, b, -> { tie_file_merge(home, b) })
        ensure
          b.close
        end
      end
    end
  end

  # A compaction keeps a merge's result while the history row of that merge
  # is kept and it is one of the newest that changed something.
  it "keeps the replaced lines replaced after a compaction" do
    tie_home do |s, a, _a_key, _b_key|
      home = s.db
      tie_set(home, "Plan", "home plan")
      tie_set(a, "Other", "a other")
      tie_file_merge(home, a)
      with_scratch_path do |b_path|
        home.publish_snapshot_to(b_path)
        b = Burl::Database.open(b_path)
        begin
          tie_set(home, "Home note", "edited since")
          tie_thin([home, b], 1.day)
          home.compact!
          tie_b_replaces(home, b, -> { tie_file_merge(home, b) })
        ensure
          b.close
        end
      end
    end
  end

  # Past the bound the result goes, and the tree from before the merge is
  # what is left: both lines stay.
  it "keeps both lines once the result is past the newest that are kept" do
    tie_after_merge(false, false) do |home, a, b|
      # Home moves on, so that no row of its own names the result.
      tie_set(home, "Plan", "home plan, edited since")
      tie_thin([home, b], 1.day)
      Burl::Notes.new(a.db).create(nil, "Busy", body: "busy")
      a.save
      33.times do |i|
        tie_set(a, "Busy", "busy #{i}")
        tie_file_merge(home, a)
      end
      home.compact!
      tie_set(b, "Other", "b other")
      tie_file_merge(home, b)
      tie_note(home, "Other").body.should eq("a other\nb other")
    end
  end

  # An archive in a build up to 1.85 deleted the old versions of a note that
  # nothing kept, and could
  # leave a merge's result naming one. Such a result is no base.
  {true, false}.each do |with_history|
    it "merges a copy that comes back after a note it holds was archived#{with_history ? "" : ", its merge's history row gone"}" do
      tie_home do |s, a, _a_key, _b_key|
        home = s.db
        Burl::Notes.new(a.db).create(nil, "Brought", body: "brought by a")
        a.save
        home.merkle.retain!("before")
        tie_file_merge(home, a)
        with_scratch_path do |b_path|
          home.publish_snapshot_to(b_path)
          b = Burl::Database.open(b_path)
          begin
            home.db.exec("DELETE FROM merkle_roots WHERE reason LIKE 'import %'") unless with_history
            result = home.db.query_one("SELECT merged_root FROM imports", as: Bytes)
            tie_hole_result(home, "Brought")
            # The result is kept, whole, while its merge's history row is.
            home.merkle.whole?(result).should eq(with_history)
            tie_set(b, "Plan", "b plan")
            tie_file_merge(home, b)
            tie_note(home, "Plan").body.should eq("b plan")
          ensure
            b.close
          end
        end
      end
    end
  end
end

describe "a merge's result that is only kept (TIEBASE)" do
  it "does not count what a kept result holds as freed with a root" do
    tie_home do |s, a, _a_key, _b_key|
      home = s.db
      tie_set(home, "Plan", "home plan")
      tie_set(a, "Other", "a other")
      tie_file_merge(home, a)
      result = home.db.query_one("SELECT merged_root FROM imports", as: Bytes)
      tie_set(home, "Plan", "home plan, edited since")
      home.db.exec("DELETE FROM merkle_roots WHERE kind <> 'history' AND hash = ?", result)
      home.merkle.roots.map(&.hash).should_not contain(Burl::Merkle.hex(result))
      name = home.merkle.retain!("probe", Burl::Merkle.hex(result))
      home.merkle.held_only_by(name).should eq({0_i64, 0_i64})
    end
  end
end

# A merge whose result has lost a part and is named by no row, and the tree
# from before it, which is whole. Yields home, the result, that tree, and the
# result's row as `.merged_names` gives it.
private def tie_holed_result(&)
  tie_home do |s, a, _a_key, _b_key|
    home = s.db
    Burl::Notes.new(a.db).create(nil, "Brought", body: "brought by a")
    a.save
    before = home.merkle.root_hash
    home.merkle.retain!("before")
    tie_file_merge(home, a)
    home.db.exec("DELETE FROM merkle_roots WHERE reason LIKE 'import %'")
    result = home.db.query_one("SELECT merged_root FROM imports", as: Bytes)
    tie_hole_result(home, "Brought")
    home.merkle.whole?(result).should be_false
    row = Burl::Drains.merged_names(home.db).first
    yield home, Burl::Merkle.hex(result), before, row
  end
end

# The base chosen for a file that shows `rows` and is in no other way known.
private def tie_base(home : Burl::Database, rows : Array({String, String, String})) : String
  home.db.using_connection { |conn| Burl::Import.spec_base(conn, rows) }
end

module Burl::Import
  def self.spec_base(conn : DB::Connection, rows : Array({String, String, String})) : String
    discover_base(conn, rows.first[1], rows)
  end
end

describe "choosing a base past a result that is short of a part (TIEBASE)" do
  # A pull: the records are the host's, and the newest names the result.
  it "takes an older record where the newest names such a result" do
    tie_holed_result do |home, result, before, _row|
      rows = [{"met:took", result, "2099-01-01T00:00:00.000Z"}, {"met:sent", before, "2000-01-01T00:00:00.000Z"}]
      tie_base(home, rows).should eq(before)
    end
  end

  # The result is the only shared row that votes. The next to be asked are
  # this file's own trees, and then every shared row. Home names a newer tree
  # that the other file names otherwise: the old rule would take it.
  {"met:offered", "import:earlier:base"}.each do |name|
    it "chooses again from #{name} where the only vote is such a result" do
      tie_holed_result do |home, _result, before, row|
        home.merkle.pin!(name, before)
        shared = home.merkle.named_rows.find! { |each| each[0] == name }
        newer = home.merkle.retain!("later")
        home.db.exec("UPDATE merkle_roots SET created_at = '2099-01-01T00:00:00.000Z' WHERE name = ?", newer)
        other = {"checkpoint:elsewhere", home.merkle.root_hash, "2000-01-01T00:00:00.000Z"}
        tie_base(home, [{shared[0], shared[1], shared[2]}, row, other]).should eq(before)
      end
    end
  end

  # A base pin is no tree of either computer, and this one is the newest row
  # both hold. The record of what was sent is asked first.
  it "asks this file's own trees before every shared row" do
    tie_holed_result do |home, _result, before, row|
      home.merkle.pin!("met:sent", before)
      home.merkle.pin!("import:later:base", home.merkle.root_hash)
      home.db.exec("UPDATE merkle_roots SET created_at = '2099-01-01T00:00:00.000Z' WHERE name = 'import:later:base'")
      sent, later = {"met:sent", "import:later:base"}.map do |name|
        found = home.merkle.named_rows.find! { |each| each[0] == name }
        {found[0], found[1], found[2]}
      end
      tie_base(home, [sent, row, later]).should eq(before)
    end
  end
end

# What a person does on the way: goes back to an earlier tree, the one from
# before an arrival among them.
describe "going back before a merge (TIEBASE)" do
  # The sync of a paired computer is from the last tree the two exchanged.
  it "carries home what a paired computer went back on" do
    tie_home do |s, a, a_key, _b_key|
      home = s.db
      tie_set(a, "Other", "a one")
      tie_push(s, a_key, a)
      before = a.merkle.retain!("before")
      tie_set(a, "Other", "a two")
      tie_push(s, a_key, a)
      Burl::Checkout.revert!(a, before)
      a.save
      tie_push(s, a_key, a)
      tie_note(home, "Other").body.should eq("a one")
    end
  end

  # A copy taken after a merge and put back to before it: what it took back
  # arrives, home's own earlier lines included.
  it "carries home what a whole copy went back on, merged by file" do
    tie_home do |s, a, _a_key, _b_key|
      home = s.db
      before = home.merkle.retain!("before")
      tie_set(home, "Plan", "home plan")
      tie_set(a, "Other", "a other")
      tie_file_merge(home, a)
      with_scratch_path do |b_path|
        home.publish_snapshot_to(b_path)
        b = Burl::Database.open(b_path)
        begin
          Burl::Checkout.revert!(b, before)
          b.save
          tie_file_merge(home, b)
          {tie_note(home, "Plan").body, tie_note(home, "Other").body}.should eq({"plan", "other"})
        ensure
          b.close
        end
      end
    end
  end

  # The copy went back on "home plan", and home edited the line since: one
  # line takes both where they touch different words.
  {
    {"home plan, edited since", "plan, edited since", 0},
    {"house plan", "house plan", 1},
  }.each do |(edit, merged, waiting)|
    it "keeps home's edit of a line the copy went back on, home now reading #{edit.inspect}" do
      tie_home do |s, a, _a_key, _b_key|
        home = s.db
        before = home.merkle.retain!("before")
        tie_edit(home, "Plan", ["home plan"])
        tie_set(a, "Other", "a other")
        tie_file_merge(home, a)
        with_scratch_path do |b_path|
          home.publish_snapshot_to(b_path)
          b = Burl::Database.open(b_path)
          begin
            Burl::Checkout.revert!(b, before)
            b.save
            tie_edit(home, "Plan", [edit])
            tie_file_merge(home, b)
            tie_note(home, "Plan").body.should eq(merged)
            Burl::Conflicts.pending(home).size.should eq(waiting)
          ensure
            b.close
          end
        end
      end
    end
  end

  # The same two edits from a paired computer that went back.
  it "keeps home's edit of a line a paired computer went back on" do
    tie_home do |s, a, a_key, _b_key|
      home = s.db
      before = a.merkle.retain!("before")
      tie_edit(home, "Plan", ["home plan"])
      tie_pull(s, a_key, a)
      tie_push(s, a_key, a)
      Burl::Checkout.revert!(a, before)
      a.save
      tie_edit(home, "Plan", ["home plan, edited since"])
      tie_push(s, a_key, a)
      tie_note(home, "Plan").body.should eq("plan, edited since")
      Burl::Conflicts.pending(home).size.should eq(0)
    end
  end

  # Home's edit beats the copy's removal: the line stays, and nothing waits.
  it "keeps a line home edited after the merge that the copy no longer has" do
    tie_home do |s, a, _a_key, _b_key|
      home = s.db
      before = home.merkle.retain!("before")
      tie_edit(home, "Plan", ["plan", "added"])
      tie_set(a, "Other", "a other")
      tie_file_merge(home, a)
      with_scratch_path do |b_path|
        home.publish_snapshot_to(b_path)
        b = Burl::Database.open(b_path)
        begin
          Burl::Checkout.revert!(b, before)
          b.save
          tie_edit(home, "Plan", ["plan", "added, edited since"])
          tie_file_merge(home, b)
          tie_note(home, "Plan").body.should eq("plan\nadded, edited since")
          Burl::Conflicts.pending(home).size.should eq(0)
        ensure
          b.close
        end
      end
    end
  end

  it "brings every line back when home goes back to before a clean arrival" do
    tie_home do |s, a, _a_key, _b_key|
      home = s.db
      before = tie_note(home, "Other").body
      tie_set(a, "Other", "a other")
      tie_file_merge(home, a)
      tie_revert_before_drain(home, tie_last_drain(home))
      home.save
      tie_note(home, "Other").body.should eq(before)
    end
  end

  # Going back moves a stamped copy's pin back and keeps that drain's time
  # on it.
  it "keeps a replaced line replaced after home went back on a second drain of one copy" do
    tie_home do |s, _plain, _a_key, _b_key|
      home = s.db
      with_scratch_path do |a_path|
        home.publish_copy_to(a_path)
        a = Burl::Database.open(a_path)
        begin
          tie_set(a, "Other", "a one")
          tie_file_merge(home, a)
          tie_set(home, "Plan", "home plan")
          tie_set(a, "Other", "a two")
          tie_file_merge(home, a)
          tie_revert_before_drain(home, tie_last_drain(home))
          home.save
          with_scratch_path do |b_path|
            home.publish_snapshot_to(b_path)
            b = Burl::Database.open(b_path)
            begin
              tie_set(b, "Plan", "b plan")
              tie_file_merge(home, b)
              tie_note(home, "Plan").body.should eq("b plan")
            ensure
              b.close
            end
          end
        ensure
          a.close
        end
      end
    end
  end
end

# The one line of "Home note", rewritten under its own id.
private def tie_reword(db : Burl::Database, text : String) : Nil
  notes = Burl::Notes.new(db.db)
  id = tie_note(db, "Home note").id
  notes.set_body_lines(id, [{notes.blocks.of(id).first.stable_id.as(String?), text}])
  db.save
end

# A takes a copy of its own before home changes Plan, is merged, and B's copy
# is taken with no edit at home since. `stamped` is Save a copy rather than a
# plain one.
private def tie_after_merge(stamped : Bool, contested : Bool, &)
  tie_home do |s, plain, _a_key, _b_key|
    home = s.db
    with_scratch_path do |a_path|
      stamped ? home.publish_copy_to(a_path) : home.publish_snapshot_to(a_path)
      a = Burl::Database.open(a_path)
      begin
        tie_set(home, "Plan", "home plan")
        tie_reword(home, "before anything arrives, said home") if contested
        tie_reword(a, "before anything arrives, said a") if contested
        tie_set(a, "Other", "a other")
        tie_file_merge(home, a)
        Burl::Conflicts.pending(home).size.should eq(contested ? 1 : 0)
        with_scratch_path do |b_path|
          home.publish_snapshot_to(b_path)
          b = Burl::Database.open(b_path)
          begin
            yield home, a, b
          ensure
            b.close
          end
        end
      ensure
        a.close
      end
    end
  end
end

describe "the rows a merge writes after its result (TIEBASE)" do
  {false, true}.each do |stamped|
    {false, true}.each do |contested|
      next unless stamped || contested
      it "keeps B's replaced line replaced after a #{stamped ? "stamped" : "plain"} copy's #{contested ? "contested " : ""}merge" do
        tie_after_merge(stamped, contested) do |home, _a, b|
          tie_set(b, "Plan", "b plan")
          tie_file_merge(home, b)
          tie_note(home, "Plan").body.should eq("b plan")
        end
      end
    end
  end

  # A second drain moves a stamped copy's pin before the copy taken between
  # the two comes back.
  it "keeps B's replaced line replaced after the merged copy was drained again" do
    tie_after_merge(true, false) do |home, a, b|
      tie_set(a, "Other", "a again")
      tie_file_merge(home, a)
      tie_set(b, "Plan", "b plan")
      tie_file_merge(home, b)
      tie_note(home, "Plan").body.should eq("b plan")
    end
  end

  # More merges than `.merged_names` gives, between the copy and its return.
  it "keeps B's replaced line replaced after more merges than a sync names" do
    tie_after_merge(false, false) do |home, a, b|
      (Burl::Drains::MERGED_NAMES_MAX + 2).times do |i|
        tie_set(a, "Other", "a #{i}")
        tie_file_merge(home, a)
      end
      tie_set(b, "Plan", "b plan")
      tie_file_merge(home, b)
      tie_note(home, "Plan").body.should eq("b plan")
    end
  end
end
