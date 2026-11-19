require "./spec_helper"
require "../src/burl/serve"
# `IdentitySpecAgent`, a real OpenSSH agent.
require "./identity_spec"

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
    nonce = nonces.issue(t0).not_nil!
    nonces.spend?(nonce, t0 + Burl::Serve::Nonces::LIFETIME).should be_false
    nonces.outstanding(t0 + Burl::Serve::Nonces::LIFETIME).should eq(0)
  end

  it "is still good just inside its lifetime" do
    nonces = Burl::Serve::Nonces.new
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    nonce = nonces.issue(t0).not_nil!
    nonces.spend?(nonce, t0 + Burl::Serve::Nonces::LIFETIME - 1.second).should be_true
  end

  it "issues no more than its cap while they are outstanding, and again once they expire" do
    nonces = Burl::Serve::Nonces.new
    t0 = Time.utc(2026, 11, 19, 12, 0, 0)
    Burl::Serve::Nonces::CAP.times { nonces.issue(t0).should_not be_nil }
    nonces.issue(t0).should be_nil
    nonces.issue(t0 + Burl::Serve::Nonces::LIFETIME).should_not be_nil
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
