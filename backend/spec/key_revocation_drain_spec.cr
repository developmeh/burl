require "./spec_helper"
# `IdentitySpecAgent`, a real OpenSSH agent per machine.
require "./identity_spec"

# Plan 411, SLICE F4b (note 1862): what a drain does with the key
# revocations a fork carries, and what its preview says (frames
# f4b-p1, f4b-p2 and f4b-p3). Revocations need real signatures, so each
# machine is a real agent as in key_revocation_spec. Helpers are prefixed
# `Rd`/`rd_`: every backend spec shares one binary.

private class RdMachine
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

# Home with every machine's key, a note, and a fork of that note edited so
# there is something to drain. Yields home, the fork's path and the machines.
private def rd_fork(names : Array(String), &)
  machines = names.map { |name| RdMachine.new(name) }
  begin
    with_test_db do |home|
      Burl::WriteTransaction.open(home.db) do |conn|
        machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
      end
      plan = Burl::Notes.new(home.db).create(nil, "Plan", body: "plan line")
      home.save
      yield home, plan.id, machines
    end
  ensure
    machines.each(&.close)
  end
end

# The fork edited so there is a change to drain: a fork whose tree is
# unchanged is "nothing to do" before its identity rows are read, as in
# import_report_identity_spec.
private def rd_edit(fork : Burl::Database) : Nil
  blocks = Burl::Blocks.new(fork.db)
  note = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Plan" }
  blocks.set_text(blocks.of(note.id)[0].stable_id, "edited in the fork")
end

private def rd_link(db : Burl::Database, a : RdMachine, b : RdMachine) : Nil
  Burl::Identity::Link.sign_half!(db.db, a.signer, b.fp)
  Burl::Identity::Link.sign_half!(db.db, b.signer, a.fp)
end

private def rd_revoked_rows(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM key_revocations").as(Int64)
end

describe "the drain and a key revocation (plan 411 F4b)" do
  # f4b-p1: laptop-2's key is ended by studio-mac inside the fork. Before
  # Apply, home still reads laptop-2 as linked (the offline case); after,
  # as revoked.
  it "names a revocation the fork carries, and Apply makes it true" do
    rd_fork(%w[home laptop-2 studio-mac]) do |home, note_id, (h, l, s)|
      rd_link(home, h, l)
      rd_link(home, s, l)
      home.save
      with_scratch_path do |path|
        Burl::Fork.write!(home, note_id, path)
        fork = Burl::Database.open(path)
        begin
          rd_edit(fork)
          Burl::Identity::Link.revoke_key!(fork.db, s.signer, l.fp)
          fork.save
        ensure
          fork.close
        end

        report = Burl::Import.report(home, path)
        report.identity_revocations.map(&.row_text).should eq(["laptop-2: key ended by studio-mac"])
        report.identity_line.should eq("0 link statement(s), 1 revocation(s)")
        report.empty?.should be_false
        Burl::Identity::Link.linked?(home.db, h.fp, l.fp).should be_true
        rd_revoked_rows(home).should eq(0)

        home.import_from!(path).conflict_count.should eq(0)
        rd_revoked_rows(home).should eq(1)
        Burl::Identity::Link.state(home.db, h.fp, l.fp).should eq(Burl::Identity::Link::State::Revoked)
      end
    end
  end

  # f4b-p2: the key being ended is this machine's own.
  it "names it as this machine's own when the revoked key is the one the identity store uses" do
    rd_fork(%w[home studio-mac]) do |home, note_id, (h, s)|
      rd_link(home, h, s)
      home.save
      with_scratch_path do |path|
        Burl::Fork.write!(home, note_id, path)
        fork = Burl::Database.open(path)
        begin
          rd_edit(fork)
          Burl::Identity::Link.revoke_key!(fork.db, s.signer, h.fp)
          fork.save
        ensure
          fork.close
        end
        saved = Burl::Attribution.identity
        Burl::Attribution.identity = h.store
        begin
          report = Burl::Import.report(home, path)
          report.identity_revocations.map(&.row_text).should eq(["this machine: key ended by studio-mac"])
          report.identity_line.should eq("0 link statement(s), 1 revocation(s)")
        ensure
          Burl::Attribution.identity = saved
        end
      end
    end
  end

  # f4b-p3: a half of an ended key is added and counts for nothing.
  it "sets aside a half whose key is ended in home, and counts no conflict" do
    rd_fork(%w[home laptop-2 studio-mac newcomer]) do |home, note_id, (h, l, s, n)|
      rd_link(home, h, l)
      rd_link(home, s, l)
      Burl::Identity::Link.revoke_key!(home.db, s.signer, l.fp)
      home.save
      with_scratch_path do |path|
        # The half of an ended key: laptop-2 signs a half over the newcomer
        # in a fork of a home that already ended it.
        with_scratch_path do |path2|
          Burl::Fork.write!(home, note_id, path2)
          fork2 = Burl::Database.open(path2)
          begin
            rd_edit(fork2)
            statement = Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(fork2.db).not_nil!, l.fp, n.fp)
            fork2.db.exec "INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
              l.fp, n.fp, l.signer.sign(statement)
            fork2.save
          ensure
            fork2.close
          end
          report = Burl::Import.report(home, path2)
          report.identity_kept.map(&.row_text).should eq(["laptop-2: its half ignored, key ended here"])
          report.identity_links.should be_empty
          report.identity_line.should eq("1 identity statement(s) ignored: key ended here")
          report.conflict_count.should eq(0)
        end
      end
    end
  end

  it "counts a revocation that does not count, and names no row for it" do
    rd_fork(%w[home laptop-2]) do |home, note_id, (h, l)|
      rd_link(home, h, l)
      home.save
      with_scratch_path do |path|
        Burl::Fork.write!(home, note_id, path)
        fork = Burl::Database.open(path)
        begin
          rd_edit(fork)
          fork.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES (?, ?, zeroblob(64))", h.fp, l.fp
          fork.save
        ensure
          fork.close
        end
        report = Burl::Import.report(home, path)
        report.identity_revocations.should be_empty
        report.identity_line.should eq("0 link statement(s), 1 revocation(s)")
        home.import_from!(path)
        Burl::Identity::Link.linked?(home.db, h.fp, l.fp).should be_true
      end
    end
  end

  it "carries the revocations into a fork, and a fork made before v38 still drains" do
    rd_fork(%w[home laptop-2]) do |home, note_id, (h, l)|
      rd_link(home, h, l)
      Burl::Identity::Link.revoke_key!(home.db, h.signer, l.fp)
      home.save
      with_scratch_path do |path|
        Burl::Fork.write!(home, note_id, path)
        fork = Burl::Database.open(path)
        begin
          rd_edit(fork)
          fork.db.scalar("SELECT count(*) FROM key_revocations").as(Int64).should eq(1)
          Burl::Identity::Link.revoked?(fork.db, l.fp).should be_true
        ensure
          fork.close
        end
      end
      # A v37 fork: the table never existed there. The drain's guard skips
      # a table the source lacks.
      with_scratch_path do |old|
        Burl::Fork.write!(home, note_id, old)
        DB.open("sqlite3://#{URI.encode_path(File.expand_path(old))}") do |raw|
          raw.exec "DROP TABLE key_revocations"
          raw.exec "PRAGMA user_version = 37"
        end
        home.import_from!(old).conflict_count.should eq(0)
      end
    end
  end
end
