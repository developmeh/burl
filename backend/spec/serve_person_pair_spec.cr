require "./spec_helper"
require "../src/burl/serve"
require "./support/before_save"
require "./support/holding_read"

# Plan 411, PAIR-PERSON (REVIEW 2187, frames trust-p2 to trust-p4): adding
# a person by pairing on the same network. lenovo shows a code; dana-mbp
# types it. Each side writes only its own trust record when it presses
# Allow, and nothing ever writes a link half. Real `Serve::Host` on
# loopback; each machine signs with a raw Ed25519 key, so no agent is needed.

private class PersonPairKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  @seed : Bytes

  def initialize(name : String, @locked : Bool = false)
    key = OpenSSL::PKey::Ed25519.generate
    @seed = key.raw_private_key
    public_key = key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  # The same key, locked: every sign is refused, as ssh-agent refuses a
  # key that is not added.
  def locked : PersonPairKey
    copy = dup
    copy.lock!
    copy
  end

  protected def lock! : Nil
    @locked = true
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    raise Burl::Identity::SignRefused.new("the key for #{@root.name} is not in ssh-agent: run ssh-add") if @locked
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

# Claims one machine's root and signs with another's key.
private class PersonPairImpostor
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(@root : Burl::Identity::Root, @signer : PersonPairKey)
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    @signer.sign(statement)
  end
end

# lenovo's file, served on loopback with Show a code open, and dana-mbp's
# own file. Both hold their own roots.
private def with_person_pair(showing : Bool = true, &)
  lenovo, dana = PersonPairKey.new("lenovo"), PersonPairKey.new("dana-mbp")
  with_scratch_path do |home_path|
    with_scratch_path do |dana_path|
      home = Burl::Database.create(home_path)
      theirs = Burl::Database.create(dana_path)
      begin
        {home => lenovo, theirs => dana}.each do |db, machine|
          Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, machine.root) }
        end
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil, home_root: -> { lenovo.root.as(Burl::Identity::Root?) })
        host.bind("127.0.0.1", 0)
        host.person_pairing = showing
        spawn { host.listen }
        Fiber.yield
        begin
          yield host, gate, home, theirs, lenovo, dana
        ensure
          host.close
        end
      ensure
        home.close
        theirs.close
      end
    end
  end
end

private def person_records(db : Burl::Database) : Array({String, String, String})
  db.db.query_all("SELECT signer_fingerprint, subject_fingerprint, level FROM trust_records ORDER BY rowid",
    as: {String, String, String})
end

private def person_halves(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
end

# dana-mbp's side up to P4: the code typed, lenovo's root read, the request sent.
private def person_ask(host : Burl::Serve::Host, gate : Burl::Serve::Gate, dana : Burl::Identity::Signs) : Burl::Serve::Client::PersonTicket
  home = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
  Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, dana, home)
end

# dana-mbp's Allow on P4: its own record for lenovo, then the answer.
private def person_typer_allow!(host : Burl::Serve::Host, theirs : Burl::Database, dana : PersonPairKey,
                                ticket : Burl::Serve::Client::PersonTicket, level : String) : Nil
  Burl::Identity::Trust.record!(theirs.db, dana, ticket.home.fingerprint, level,
    key: ticket.home.public_key, name: ticket.home.name)
  Burl::Serve::Client.person_answer(host.base_url, ticket, allowed: true)
end

# A home that is known by its root and by the key that answers at `url`, and
# gave no number: one from before the number.
private def person_root_home(url : String, root : Burl::Identity::Root) : Burl::Serve::Client::PairHome
  Burl::Serve::Client::PairHome.new(root, nil, answered_by: OnChannel.met(url).public_key)
end

describe "Serve person pairing (plan 411, PAIR-PERSON)" do
  it "shows both sides the same two rows of words, and each Allow writes that side's record only" do
    with_person_pair do |host, gate, home, theirs, lenovo, dana|
      ticket = person_ask(host, gate, dana)
      request = host.person_requests.first
      # P2's rows and P4's rows are the same two fingerprints, sides swapped.
      request.root.fingerprint.should eq(dana.fingerprint)
      ticket.home.fingerprint.should eq(lenovo.fingerprint)
      Burl::Identity::Words.for(request.root.fingerprint).should eq(Burl::Identity::Words.for(dana.fingerprint))
      Burl::Identity::Words.for(ticket.home.fingerprint).should eq(Burl::Identity::Words.for(lenovo.fingerprint))

      Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("waiting")
      host.allow_person!(request.id, lenovo, "trusted")
      Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("accepted")
      host.person_requests.first.asker_allowed?.should be_false

      person_typer_allow!(host, theirs, dana, ticket, "verified")
      host.person_requests.first.asker_allowed?.should be_true

      person_records(home).should eq([{lenovo.fingerprint, dana.fingerprint, "trusted"}])
      person_records(theirs).should eq([{dana.fingerprint, lenovo.fingerprint, "verified"}])
      Burl::Identity::Trust.level_of(home.db, dana.fingerprint, lenovo.fingerprint).should eq("trusted")
      Burl::Identity::Trust.level_of(theirs.db, lenovo.fingerprint, dana.fingerprint).should eq("verified")
      person_halves(home).should eq(0)
      person_halves(theirs).should eq(0)
    end
  end

  it "leaves only the typing side's record when only it allows, and only the showing side's when only it does" do
    with_person_pair do |host, gate, home, theirs, lenovo, dana|
      ticket = person_ask(host, gate, dana)
      person_typer_allow!(host, theirs, dana, ticket, "trusted")
      person_records(theirs).size.should eq(1)
      person_records(home).should be_empty
      Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("waiting")
    end
    with_person_pair do |host, gate, home, theirs, lenovo, dana|
      person_ask(host, gate, dana)
      host.allow_person!(host.person_requests.first.id, lenovo, "trusted")
      person_records(home).size.should eq(1)
      person_records(theirs).should be_empty
    end
  end

  it "refuses a wrong code, and a burl not showing a code, and writes nothing" do
    with_person_pair do |host, gate, home, theirs, _lenovo, dana|
      wrong = host.person_code.not_nil! == "000000" ? "111111" : "000000"
      ex = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.person_home(host.base_url, wrong) }
      ex.status.should eq(401)
      ex = expect_raises(Burl::Serve::Client::Refused) do
        Burl::Serve::Client.person_request(host.base_url, wrong, dana, person_root_home(host.base_url, PersonPairKey.new("lenovo").root))
      end
      ex.status.should eq(401)
      host.person_requests.should be_empty
      person_records(home).should be_empty
      person_records(theirs).should be_empty
    end
    with_person_pair(showing: false) do |host, gate, home, _theirs, _lenovo, _dana|
      ex = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.person_home(host.base_url, gate.code) }
      ex.refusal.should eq(Burl::Serve::Host::REFUSED_NOT_SHOWING)
      person_records(home).should be_empty
    end
  end

  it "refuses this machine's own key, a linked key and an ended key with the frames' lines, and writes nothing" do
    with_person_pair do |host, gate, home, theirs, lenovo, dana|
      # Own key: the typing side refuses before it asks, and the showing
      # side refuses a request naming its own key.
      ex = expect_raises(Burl::Identity::Trust::Refused) do
        Burl::Identity::Trust.check!(home.db, lenovo.root, lenovo.fingerprint, "trusted", lenovo.root.public_key)
      end
      ex.message.should eq("that key is this machine's.")
      expect_raises(Burl::Serve::Client::Refused, /cannot add itself/) do
        Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, lenovo, person_root_home(host.base_url, lenovo.root))
      end

      # Linked: dana-mbp is one of lenovo's linked machines in lenovo's file.
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Identity.record_root!(conn, dana.root) }
      Burl::Identity::Link.sign_half!(home.db, lenovo, dana.fingerprint)
      Burl::Identity::Link.sign_half!(home.db, dana, lenovo.fingerprint)
      person_ask(host, gate, dana)
      ex = expect_raises(Burl::Identity::Trust::Refused) { host.allow_person!(host.person_requests.first.id, lenovo, "trusted") }
      ex.message.should eq("dana-mbp is one of your linked machines. Nothing to add.")

      # Ended: lenovo ends dana-mbp's key; Allow now says it was ended.
      Burl::Identity::Link.revoke_key!(home.db, lenovo, dana.fingerprint)
      ex = expect_raises(Burl::Identity::Trust::Refused) { host.allow_person!(host.person_requests.first.id, lenovo, "trusted") }
      ex.message.should eq("that key was ended by lenovo; it cannot be trusted.")
      person_records(home).should be_empty
      host.person_requests.first.status.waiting?.should be_true
    end
  end

  it "refuses a locked key on either side, before anything is sent or written" do
    with_person_pair do |host, gate, home, theirs, lenovo, dana|
      lenovo_root = Burl::Serve::Client.person_home(host.base_url, host.person_code.not_nil!)
      expect_raises(Burl::Identity::SignRefused) do
        Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, dana.locked, lenovo_root)
      end
      host.person_requests.should be_empty

      person_ask(host, gate, dana)
      expect_raises(Burl::Identity::SignRefused) { host.allow_person!(host.person_requests.first.id, lenovo.locked, "trusted") }
      person_records(home).should be_empty
      person_records(theirs).should be_empty
      host.person_requests.first.status.waiting?.should be_true
    end
  end

  it "tells the typing side when it was rejected, and takes the card away when it withdraws" do
    with_person_pair do |host, gate, home, _theirs, _lenovo, dana|
      ticket = person_ask(host, gate, dana)
      host.reject_person!(host.person_requests.first.id)
      Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("refused")
      host.person_requests.should be_empty

      ticket = person_ask(host, gate, dana)
      host.person_requests.size.should eq(1)
      Burl::Serve::Client.person_answer(host.base_url, ticket, allowed: false)
      host.person_requests.should be_empty
      person_records(home).should be_empty
    end
  end

  it "refuses a proof made for another burl, or signed by another key, and holds no request" do
    with_person_pair do |host, gate, home, theirs, _lenovo, dana|
      elsewhere = PersonPairKey.new("lenovo").root
      ex = expect_raises(Burl::Serve::Client::Refused) do
        Burl::Serve::Client.person_request(host.base_url, host.person_code.not_nil!, dana, person_root_home(host.base_url, elsewhere))
      end
      ex.status.should eq(400)
      impostor = PersonPairImpostor.new(dana.root, PersonPairKey.new("mallory"))
      ex = expect_raises(Burl::Serve::Client::Refused) { person_ask(host, gate, impostor) }
      ex.status.should eq(400)
      host.person_requests.should be_empty
      person_records(home).should be_empty
      person_records(theirs).should be_empty
    end
  end

  it "never answers a person request as a machine pairing, and never lists it as one" do
    with_person_pair do |host, gate, home, _theirs, lenovo, dana|
      person_ask(host, gate, dana)
      host.pair_requests.should be_empty
      id = host.person_requests.first.id
      expect_raises(ArgumentError, /add a person/) do
        host.accept_pair!(id, lenovo)
      end
      person_halves(home).should eq(0)
    end
  end

  it "takes an answer only with the request's poll secret" do
    with_person_pair do |host, gate, _home, _theirs, _lenovo, dana|
      ticket = person_ask(host, gate, dana)
      forged = Burl::Serve::Client::PersonTicket.new(ticket.id, "0" * 64, ticket.home, ticket.answered_by)
      ex = expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.person_answer(host.base_url, forged, allowed: true) }
      ex.status.should eq(404)
      host.person_requests.first.asker_allowed?.should be_false
    end
  end
end

describe "Discovery::Advert's pair=person (plan 411, PAIR-PERSON)" do
  it "carries pair=person only while a code to add a person shows, and reads it back" do
    fp = "SHA256:#{"A" * 43}"
    advert = Burl::Discovery::Advert.serving("notes", "lenovo", fp, 7373_u16, "192.168.1.40")
    advert.pairing?.should be_false
    advert.txt_strings.map { |s| String.new(s) }.should_not contain("pair=person")
    showing = advert.with_pairing(true)
    showing.txt_strings.map { |s| String.new(s) }.should contain("pair=person")
    showing.at("10.0.0.1").pairing?.should be_true
    Burl::Discovery::Advert.decode_txt(showing.txt_strings)["pair"]?.should eq("person")
  end
end

describe "an Allow whose record is committed and whose save is then refused" do
  it "is answered as allowed, and a second press writes nothing" do
    with_person_pair do |host, gate, home, _theirs, lenovo, dana|
      ticket = person_ask(host, gate, dana)
      id = host.person_requests.first.id
      holding_read(home.path) do
        Burl::WriteTransaction.with_busy_timeout(0) { host.allow_person!(id, lenovo, "trusted") }
      end
      Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("accepted")
      person_records(home).should eq([{lenovo.fingerprint, dana.fingerprint, "trusted"}])
      host.allow_person!(id, lenovo, "trusted")
      person_records(home).size.should eq(1)
    end
  end

  it "is not answered as allowed where the file went away before the save" do
    with_person_pair do |host, gate, home, _theirs, lenovo, dana|
      ticket = person_ask(host, gate, dana)
      id = host.person_requests.first.id
      with_file_gone_at_save(home.path) do
        expect_raises(Burl::PathEmptyRefused) { host.allow_person!(id, lenovo, "trusted") }
      end
      Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("waiting")
    end
  end

  it "is not counted when the record itself is refused" do
    with_person_pair do |host, gate, home, _theirs, lenovo, dana|
      ticket = person_ask(host, gate, dana)
      id = host.person_requests.first.id
      other = Burl::Database.open(home.path)
      begin
        other.db.exec "BEGIN IMMEDIATE"
        begin
          expect_raises(Burl::WriteRefused) do
            Burl::WriteTransaction.with_busy_timeout(0) { host.allow_person!(id, lenovo, "trusted") }
          end
        ensure
          other.db.exec "ROLLBACK"
        end
      ensure
        other.close
      end
      Burl::Serve::Client.person_poll(host.base_url, ticket).should eq("waiting")
      person_records(home).should be_empty
    end
  end
end
