require "./spec_helper"

# REVIEW 1989, I1, as Paul ruled on review 2000 item 1: compaction drops the
# identity rows that verify against nothing, and nothing else. A drain copies
# every identity row home lacks without checking it (`Import.union_identity!`),
# so an admitted device could pad home with junk; these rows were already
# inert when read, and the prune is what makes them go away.
#
# Rows are written with SQL, the way a drain brings them in, and signed with
# keys made here rather than through ssh-agent: what the prune reads is the
# rows, not how they were made. Helpers are prefixed `Prune`/`prune_`: every
# backend spec shares one binary.

private class PruneKey
  getter key : OpenSSL::PKey::Ed25519
  getter public_key : Bytes
  getter fp : String

  def initialize
    @key = OpenSSL::PKey::Ed25519.generate
    @public_key = @key.raw_public_key
    @fp = Burl::Identity.fingerprint(@public_key)
  end

  def sign(statement : Bytes) : Bytes
    @key.sign(Burl::Identity.signed_data(statement))
  end
end

private def prune_key!(db : Burl::Database, fingerprint : String, key : Bytes, name : String, kind : String = "root") : Nil
  db.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, ?)",
    fingerprint, key, name, kind)
end

private def prune_half!(db : Burl::Database, signer : String, signed : String, signature : Bytes) : Nil
  db.db.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
    signer, signed, signature)
end

private def prune_revocation!(db : Burl::Database, revoker : String, revoked : String, signature : Bytes) : Nil
  db.db.exec("INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES (?, ?, ?)",
    revoker, revoked, signature)
end

private def prune_certificate!(db : Burl::Database, alias_fp : String, root_fp : String, name : String, signature : Bytes) : Nil
  db.db.exec("INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature) VALUES (?, ?, ?, ?)",
    alias_fp, root_fp, name, signature)
end

private def prune_count(db : Burl::Database, table : String) : Int64
  db.db.scalar("SELECT count(*) FROM #{table}").as(Int64)
end

private def prune_has?(db : Burl::Database, table : String, where : String, *args) : Bool
  !db.db.query_one?("SELECT 1 FROM #{table} WHERE #{where}", *args, as: Int64).nil?
end

private def prune_junk_signature : Bytes
  Random::Secure.random_bytes(64)
end

private def prune_link!(db : Burl::Database, notebook : String, a : PruneKey, b : PruneKey) : Nil
  prune_half!(db, a.fp, b.fp, a.sign(Burl::Identity::Link.statement(notebook, a.fp, b.fp)))
  prune_half!(db, b.fp, a.fp, b.sign(Burl::Identity::Link.statement(notebook, b.fp, a.fp)))
end

# Everything a reader answers from the identity tables, for every pair of
# machines: the same before and after a prune is the proof that a dropped
# row was inert.
private def prune_answers(db : Burl::Database, machines : Array(PruneKey), alias_key : PruneKey, alias_name : String)
  states = machines.flat_map do |home|
    machines.map { |other| Burl::Identity::Link.state(db.db, home.fp, other.fp) }
  end
  revoked = machines.map { |m| Burl::Identity::Link.ended_by(db.db, m.fp) }
  legacy = machines.flat_map do |home|
    machines.map { |other| Burl::Identity::Link.legacy_linked?(db.db, home.fp, other.fp) }
  end
  listed = machines.map do |home|
    Burl::Identity::Link.machines(db.db, home.fp).map { |m| {m.fingerprint, m.name, m.state} }
  end
  certified = Burl::Identity::Alias.certified_roots(db.db, alias_key.fp, alias_name)
  {states, revoked, legacy, listed, certified}
end

describe "Burl::Database#compact! identity prune (I1)" do
  it "drops identity rows that verify against nothing, keeps every good row, and changes no answer" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
        a, b, c, d, e = PruneKey.new, PruneKey.new, PruneKey.new, PruneKey.new, PruneKey.new
        alias_key = PruneKey.new
        machines = [a, b, c, d, e]
        {a, b, c, d, e}.each_with_index { |m, i| prune_key!(db, m.fp, m.public_key, "machine-#{i}") }
        prune_key!(db, alias_key.fp, alias_key.public_key, "agent-x", "alias")

        # Good rows: links a-b and a-c, a revocation of c by a (complete
        # pair), a revocation of c by b that verifies but whose pair is not
        # complete yet (it counts once the pair arrives, so it is kept), a
        # v1 link a-d as an older build signed it, and a's certificate over
        # its alias.
        prune_link!(db, notebook, a, b)
        prune_link!(db, notebook, a, c)
        prune_revocation!(db, a.fp, c.fp, a.sign(Burl::Identity::Link.revocation_statement(notebook, a.fp, c.fp)))
        pending_revocation = b.sign(Burl::Identity::Link.revocation_statement(notebook, b.fp, e.fp))
        prune_revocation!(db, b.fp, e.fp, pending_revocation)
        prune_half!(db, a.fp, d.fp, a.sign(Burl::Identity::Link.legacy_statement(a.fp, d.fp)))
        prune_half!(db, d.fp, a.fp, d.sign(Burl::Identity::Link.legacy_statement(d.fp, a.fp)))
        certificate = a.sign(Burl::Identity::Alias.statement(a.fp, alias_key.public_key, "agent-x"))
        prune_certificate!(db, alias_key.fp, a.fp, "agent-x", certificate)

        # Junk: a key under a's fingerprint that does not hash to it, a key
        # under a made-up fingerprint, halves whose signature is noise or
        # whose signer has no key here, a half a signed for another
        # notebook, a noise revocation, and noise certificates.
        junk_key = PruneKey.new.public_key
        prune_key!(db, a.fp, junk_key, "impostor")
        prune_key!(db, "SHA256:made-up", junk_key, "nobody")
        prune_half!(db, a.fp, b.fp, prune_junk_signature)
        prune_half!(db, "SHA256:made-up", a.fp, prune_junk_signature)
        prune_half!(db, a.fp, e.fp, a.sign(Burl::Identity::Link.statement("another-notebook", a.fp, e.fp)))
        prune_revocation!(db, a.fp, b.fp, prune_junk_signature)
        prune_certificate!(db, alias_key.fp, a.fp, "agent-x", prune_junk_signature)
        prune_certificate!(db, alias_key.fp, "SHA256:made-up", "agent-x", prune_junk_signature)

        # Attribution rows, one of them naming a key nobody holds: never
        # this prune's to drop.
        db.db.exec("INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) VALUES ('w1', 'paul', 'ui', 'lenovo', ?, ?)",
          a.fp, prune_junk_signature)
        db.db.exec("INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature) VALUES ('w2', 'paul', 'ui', 'lenovo', 'SHA256:made-up', ?)",
          prune_junk_signature)
        db.db.exec("INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES ('l1', ?, 0, 'w2')",
          Random::Secure.random_bytes(32))
        db.save

        before = prune_answers(db, machines, alias_key, "agent-x")
        before[0].should contain(Burl::Identity::Link::State::Linked)
        before[1][2].should eq(a.fp)
        before[2].should contain(true)
        before[4].should eq([a.fp])

        db.compact!

        prune_count(db, "identity_keys").should eq(6)
        prune_has?(db, "identity_keys", "public_key = ?", junk_key).should be_false
        prune_count(db, "cross_signatures").should eq(6)
        prune_has?(db, "cross_signatures", "signer_fingerprint = 'SHA256:made-up'").should be_false
        prune_has?(db, "cross_signatures", "signer_fingerprint = ? AND signed_fingerprint = ?", a.fp, e.fp).should be_false
        prune_count(db, "key_revocations").should eq(2)
        prune_has?(db, "key_revocations", "signature = ?", pending_revocation).should be_true
        prune_count(db, "alias_certificates").should eq(1)
        prune_has?(db, "alias_certificates", "signature = ?", certificate).should be_true
        prune_count(db, "attribution_writes").should eq(2)
        prune_count(db, "line_attributions").should eq(1)

        prune_answers(db, machines, alias_key, "agent-x").should eq(before)

        # The kept revocation counts once its pair arrives, as it would have
        # with no prune.
        prune_link!(db, notebook, b, e)
        Burl::Identity::Link.ended_by(db.db, e.fp).should eq(b.fp)
      ensure
        db.close
      end
    end
  end

  it "prunes nothing in a file with no notebook id, where no half can be checked" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        a = PruneKey.new
        prune_key!(db, a.fp, a.public_key, "lenovo")
        prune_key!(db, a.fp, PruneKey.new.public_key, "impostor")
        prune_half!(db, a.fp, "SHA256:made-up", prune_junk_signature)
        db.db.exec("DELETE FROM notebook_identity")
        db.save

        db.compact!

        # Keys are checked against their own fingerprint, which needs no
        # notebook; halves are not touched.
        prune_count(db, "identity_keys").should eq(1)
        prune_count(db, "cross_signatures").should eq(1)
      ensure
        db.close
      end
    end
  end

  it "deletes nothing when the keys changed between the check and the delete" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
        a, late = PruneKey.new, PruneKey.new
        prune_key!(db, a.fp, a.public_key, "lenovo")
        # A half whose signer's key is not here yet: it verifies against
        # nothing when checked.
        half = late.sign(Burl::Identity::Link.statement(notebook, late.fp, a.fp))
        prune_half!(db, late.fp, a.fp, half)

        plan = Burl::Identity::Prune.plan(db.db)
        plan.halves.size.should eq(1)

        # A drain lands the signer's key before the delete.
        prune_key!(db, late.fp, late.public_key, "late")
        Burl::Identity::Prune.apply!(db.db, plan).should eq(0)
        prune_has?(db, "cross_signatures", "signature = ?", half).should be_true
        Burl::Identity::Link.half?(db.db, late.fp, a.fp).should be_true
      ensure
        db.close
      end
    end
  end
end
