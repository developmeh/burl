require "./spec_helper"
# `IdentitySpecAgent`, a real OpenSSH agent per machine.
require "./identity_spec"

# Plan 411, SLICE F4b (note 1862): ending a machine's key is a record that
# travels. One file holds every machine's public key and halves, and each
# machine signs through its own ssh-agent, as the Mac does in
# identity_link_spec. Helpers are prefixed `Rev`/`rev_`: every backend spec
# shares one binary.

private class RevMachine
  getter agent : IdentitySpecAgent
  getter root : Burl::Identity::Root
  getter store : Burl::Identity::Store

  def initialize(host : String)
    @agent = IdentitySpecAgent.new
    key = @agent.keygen("ed25519", "burl_ed25519")
    @agent.add(key)
    @root = @agent.root(key, host)
    @store = @agent.store
    root = @root
    @store.update! { |config| config.global = root }
  end

  def fp : String
    @root.fingerprint
  end

  def signer : Burl::Identity::Signs
    @store.signer(@root)
  end

  def close : Nil
    @agent.close
  end
end

private def rev_machines(names : Array(String), &)
  machines = names.map { |name| RevMachine.new(name) }
  begin
    yield machines
  ensure
    machines.each(&.close)
  end
end

# A file that holds every machine's public key, as a drain of each one's
# writes would leave it.
private def rev_file(machines : Array(RevMachine), &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) do |conn|
        machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
      end
      yield db
    ensure
      db.close
    end
  end
end

# Both halves of a link, each signed by its own machine.
private def rev_link(db : Burl::Database, a : RevMachine, b : RevMachine) : Nil
  Burl::Identity::Link.sign_half!(db.db, a.signer, b.fp)
  Burl::Identity::Link.sign_half!(db.db, b.signer, a.fp)
end

private def rev_state(db : Burl::Database, home : RevMachine, other : RevMachine)
  Burl::Identity::Link.state(db.db, home.fp, other.fp)
end

private def rev_rows(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM key_revocations").as(Int64)
end

describe "Burl::Identity::Link key revocation (F4b)" do
  it "ends a linked machine's key: the link reads revoked on both sides, and the row is the one record" do
    rev_machines(%w[lenovo mac]) do |(lenovo, mac)|
      rev_file([lenovo, mac]) do |db|
        rev_link(db, lenovo, mac)
        rev_state(db, lenovo, mac).should eq(Burl::Identity::Link::State::Linked)
        Burl::Identity::Link.revoked?(db.db, mac.fp).should be_false

        Burl::Identity::Link.revoke_key!(db.db, lenovo.signer, mac.fp)

        Burl::Identity::Link.revoked?(db.db, mac.fp).should be_true
        Burl::Identity::Link.revoked?(db.db, lenovo.fp).should be_false
        rev_state(db, lenovo, mac).should eq(Burl::Identity::Link::State::Revoked)
        Burl::Identity::Link.linked?(db.db, lenovo.fp, mac.fp).should be_false
        rev_rows(db).should eq(1)

        # Ed25519 is deterministic: ending the same key twice is one row.
        Burl::Identity::Link.revoke_key!(db.db, lenovo.signer, mac.fp)
        rev_rows(db).should eq(1)
      end
    end
  end

  it "needs a complete pair: a revoker with one half, or none, cannot end a key, and a row planted by SQL ends nothing" do
    rev_machines(%w[a b c]) do |(a, b, c)|
      rev_file([a, b, c]) do |db|
        # c signed its half over b, b never signed over c: one half is what
        # any machine can write about any other.
        Burl::Identity::Link.sign_half!(db.db, c.signer, b.fp)
        expect_raises(ArgumentError, /complete link/) { Burl::Identity::Link.revoke_key!(db.db, c.signer, b.fp) }
        expect_raises(ArgumentError, /complete link/) { Burl::Identity::Link.revoke_key!(db.db, a.signer, b.fp) }
        rev_rows(db).should eq(0)

        # The same statement, signed for real, written straight into the
        # table: it verifies, but its revoker holds no pair with b.
        notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
        signature = c.signer.sign(Burl::Identity::Link.revocation_statement(notebook, c.fp, b.fp))
        db.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES (?, ?, ?)", c.fp, b.fp, signature
        Burl::Identity::Link.revoked?(db.db, b.fp).should be_false

        # The pair arrives later and the same row counts from that read.
        Burl::Identity::Link.sign_half!(db.db, b.signer, c.fp)
        Burl::Identity::Link.revoked?(db.db, b.fp).should be_true
      end
    end
  end

  it "ignores a row whose signature does not verify, and one signed for another notebook" do
    rev_machines(%w[a b]) do |(a, b)|
      rev_file([a, b]) do |db|
        rev_link(db, a, b)
        db.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES (?, ?, zeroblob(64))", a.fp, b.fp
        Burl::Identity::Link.revoked?(db.db, b.fp).should be_false
        other = a.signer.sign(Burl::Identity::Link.revocation_statement("0" * 32, a.fp, b.fp))
        db.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES (?, ?, ?)", a.fp, b.fp, other
        Burl::Identity::Link.revoked?(db.db, b.fp).should be_false
        rev_state(db, a, b).should eq(Burl::Identity::Link::State::Linked)
      end
    end
  end

  it "reaches every link the key has, and is honored by a machine that never linked the revoker" do
    rev_machines(%w[k b c e]) do |(k, b, c, e)|
      rev_file([k, b, c, e]) do |db|
        rev_link(db, k, b)
        rev_link(db, k, c)
        rev_link(db, e, b) # e is linked with b, never with k

        expect_raises(ArgumentError, /complete link/) { Burl::Identity::Link.revoke_key!(db.db, e.signer, k.fp) }
        Burl::Identity::Link.revoke_key!(db.db, b.signer, k.fp)

        # c holds no pair with b, and reads k's key as ended all the same.
        rev_state(db, c, k).should eq(Burl::Identity::Link::State::Revoked)
        rev_state(db, b, k).should eq(Burl::Identity::Link::State::Revoked)
        # The revocation names k alone.
        rev_state(db, e, b).should eq(Burl::Identity::Link::State::Linked)
      end
    end
  end

  # The control for 1862's AC 6: whether a revoker "is cross-signed" is read
  # from the halves alone, never from `linked?`, which revocation changes.
  # Two machines that end each other in separate copies both read ended,
  # whichever row a reader meets first.
  it "ends both keys when two machines revoke each other, in either order of arrival" do
    rev_machines(%w[a b]) do |(a, b)|
      rev_file([a, b]) do |first|
        rev_link(first, a, b)
        first.save
        with_scratch_path do |copy_path|
          # One notebook, two copies: a revocation names the notebook's id.
          first.publish_copy_to(copy_path)
          second = Burl::Database.open(copy_path)
          begin
            # Each machine revokes the other in its own copy, offline.
            Burl::Identity::Link.revoke_key!(first.db, a.signer, b.fp)
            Burl::Identity::Link.revoke_key!(second.db, b.signer, a.fp)
            # The copies meet: each row goes into the other file, in the opposite order.
            row_a = first.db.query_one("SELECT signature FROM key_revocations", as: Bytes)
            row_b = second.db.query_one("SELECT signature FROM key_revocations", as: Bytes)
            first.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES (?, ?, ?)", b.fp, a.fp, row_b
            second.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES (?, ?, ?)", a.fp, b.fp, row_a
            [first, second].each do |db|
              Burl::Identity::Link.revoked?(db.db, a.fp).should be_true
              Burl::Identity::Link.revoked?(db.db, b.fp).should be_true
            end
          ensure
            second.close
          end
        end
      end
    end
  end

  it "reads a revocation by a revoker that is revoked later as still standing" do
    rev_machines(%w[a b c]) do |(a, b, c)|
      rev_file([a, b, c]) do |db|
        rev_link(db, a, b)
        rev_link(db, c, b)
        Burl::Identity::Link.revoke_key!(db.db, b.signer, a.fp)
        Burl::Identity::Link.revoke_key!(db.db, c.signer, b.fp)
        Burl::Identity::Link.revoked?(db.db, b.fp).should be_true
        Burl::Identity::Link.revoked?(db.db, a.fp).should be_true
      end
    end
  end

  it "reads every machine as not linked when home's own key is ended, and refuses to sign a half with its sentence" do
    rev_machines(%w[home other third]) do |(home, other, third)|
      rev_file([home, other, third]) do |db|
        rev_link(db, home, other)
        rev_link(db, third, home)
        rev_link(db, third, other)
        Burl::Identity::Link.revoke_key!(db.db, other.signer, home.fp)
        rev_state(db, home, other).should eq(Burl::Identity::Link::State::None)
        rev_state(db, home, third).should eq(Burl::Identity::Link::State::None)
        error = expect_raises(ArgumentError) { Burl::Identity::Link.sign_half!(db.db, home.signer, third.fp) }
        error.message.to_s.should eq("home's key was ended by other, so it cannot link. Set up a new key for this file.")
        # An ended `other` is refused too, naming its key.
        Burl::Identity::Link.revoke_key!(db.db, third.signer, other.fp)
        expect_raises(ArgumentError, /other's key was ended by third/) { Burl::Identity::Link.sign_half!(db.db, third.signer, other.fp) }
      end
    end
  end
end

# Plan 411 F4b, AC 1: ending a key un-reads its lines, old and new alike, and an
# alias reads as yours only through its root (`Attribution.line_author` asks
# `yours?` of the root that certified it), so an ended root takes its aliases
# with it. The alias path is `yours?` on the root's fingerprint, which is what
# this asks.
describe "who reads as yours after a key is ended (F4b)" do
  it "stops counting an ended machine's key as yours, and keeps this machine's own" do
    rev_machines(%w[lenovo mac]) do |(lenovo, mac)|
      rev_file([lenovo, mac]) do |db|
        saved = Burl::Attribution.identity
        Burl::Attribution.identity = lenovo.store
        begin
          rev_link(db, lenovo, mac)
          Burl::Attribution.yours?(db.db, mac.fp).should be_true
          Burl::Attribution.yours?(db.db, lenovo.fp).should be_true

          Burl::Identity::Link.revoke_key!(db.db, lenovo.signer, mac.fp)

          Burl::Attribution.yours?(db.db, mac.fp).should be_false
          # Home's own key is the file's own: it still reads as yours.
          Burl::Attribution.yours?(db.db, lenovo.fp).should be_true
        ensure
          Burl::Attribution.identity = saved
        end
      end
    end
  end
end
