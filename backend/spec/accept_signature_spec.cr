require "./spec_helper"

# An accept is signed by this computer's host key over a statement that
# names what was accepted, where, and by which computer. Helpers are
# prefixed `acs_`, since every backend spec shares one binary.

private ACS_CLAIM = Burl::AcceptSignature::Claim.new(
  kind: Burl::AcceptSignature::Kind::Guidance,
  notebook: "0123456789abcdef0123456789abcdef",
  subject: "01a2a73c8b4078d28fbfb0c9d531e6c5",
  hash: Burl::Merkle.bin(Burl::Merkle.digest("Lanes never push.")),
  detail: "7",
  device: "device-a",
  at: "2026-12-24T09:00:00.000Z")

# Every way a claim can differ from `ACS_CLAIM` in one part.
private def acs_others : Array(Burl::AcceptSignature::Claim)
  [
    ACS_CLAIM.copy_with(kind: Burl::AcceptSignature::Kind::Recipe),
    ACS_CLAIM.copy_with(kind: Burl::AcceptSignature::Kind::Line),
    ACS_CLAIM.copy_with(kind: Burl::AcceptSignature::Kind::Lines),
    ACS_CLAIM.copy_with(notebook: "fedcba9876543210fedcba9876543210"),
    ACS_CLAIM.copy_with(subject: "01a2a73c8b4078d28fbfb0c9d531e6c6"),
    ACS_CLAIM.copy_with(hash: Burl::Merkle.bin(Burl::Merkle.digest("Lanes always push."))),
    ACS_CLAIM.copy_with(detail: "8"),
    ACS_CLAIM.copy_with(detail: ""),
    ACS_CLAIM.copy_with(device: "device-b"),
    ACS_CLAIM.copy_with(at: "2026-12-24T09:00:00.001Z"),
  ]
end

# A config folder of its own holding the host key, and nothing kept from
# an earlier example.
private def with_acs_keys(&)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    saved = Burl::AcceptSignature.keys
    keys = Burl::AcceptSignature::FileKeys.new(File.join(dir, "serve_host_key_ed25519"))
    Burl::AcceptSignature.keys = keys
    Burl::AcceptSignature::VERDICTS.clear
    begin
      yield keys, dir
    ensure
      Burl::AcceptSignature.keys = saved
    end
  end
end

describe Burl::AcceptSignature do
  it "states the tag first, and a different statement for a claim that differs in any one part" do
    with_acs_keys do |_keys, _dir|
      print = "SHA256:somefingerprint"
      statement = Burl::AcceptSignature.statement(ACS_CLAIM, print)
      String.new(statement[4, 14]).should eq("burl accept v1")
      all = acs_others.map { |claim| Burl::AcceptSignature.statement(claim, print) }
      all << Burl::AcceptSignature.statement(ACS_CLAIM, "SHA256:anotherfingerprint")
      all << statement
      all.map(&.hexstring).uniq.size.should eq(all.size)
    end
  end

  # No part can borrow bytes from its neighbor: each is written with its
  # length, so moving a character across a boundary is another statement.
  it "keeps the parts apart" do
    with_acs_keys do |_keys, _dir|
      one = ACS_CLAIM.copy_with(subject: "ab", detail: "c")
      two = ACS_CLAIM.copy_with(subject: "a", detail: "bc")
      Burl::AcceptSignature.statement(one, "f").should_not eq(Burl::AcceptSignature.statement(two, "f"))
    end
  end

  it "signs a claim so that it counts for that claim and for no other" do
    with_acs_keys do |_keys, _dir|
      signature = Burl::AcceptSignature.sign(ACS_CLAIM)
      signature.size.should eq(64)
      Burl::AcceptSignature.signed?(ACS_CLAIM, signature).should be_true
      acs_others.each { |claim| Burl::AcceptSignature.signed?(claim, signature).should be_false }
    end
  end

  it "does not count no signature, a short one, or one of another length" do
    with_acs_keys do |_keys, _dir|
      signature = Burl::AcceptSignature.sign(ACS_CLAIM)
      Burl::AcceptSignature.signed?(ACS_CLAIM, nil).should be_false
      Burl::AcceptSignature.signed?(ACS_CLAIM, Bytes.empty).should be_false
      Burl::AcceptSignature.signed?(ACS_CLAIM, signature[0, 63]).should be_false
      Burl::AcceptSignature.signed?(ACS_CLAIM, signature + Bytes[0]).should be_false
      changed = signature.dup
      changed[10] ^= 1_u8
      Burl::AcceptSignature.signed?(ACS_CLAIM, changed).should be_false
    end
  end

  it "does not count a signature made with another computer's key" do
    with_acs_keys do |_keys, _dir|
      Burl::AcceptSignature.sign(ACS_CLAIM)
      here = Burl::AcceptSignature.keys.checking.not_nil!
      other = Burl::Serve::HostKeyPair.generate
      theirs = other.sign(Burl::AcceptSignature.statement(ACS_CLAIM, other.fingerprint))
      Burl::AcceptSignature.signed?(ACS_CLAIM, theirs).should be_false
      # Nor one of theirs made over this computer's fingerprint.
      forged = other.sign(Burl::AcceptSignature.statement(ACS_CLAIM, here.fingerprint))
      Burl::AcceptSignature.signed?(ACS_CLAIM, forged).should be_false
    end
  end

  it "checks with no key file by counting nothing, and makes no file" do
    with_acs_keys do |keys, dir|
      other = Burl::Serve::HostKeyPair.generate
      signature = other.sign(Burl::AcceptSignature.statement(ACS_CLAIM, other.fingerprint))
      Burl::AcceptSignature.signed?(ACS_CLAIM, signature).should be_false
      keys.checking.should be_nil
      Dir.children(dir).should be_empty
    end
  end

  it "makes the key file at the first signature, for its owner alone" do
    with_acs_keys do |keys, dir|
      Burl::AcceptSignature.sign(ACS_CLAIM)
      Dir.children(dir).should eq(["serve_host_key_ed25519"])
      (File.info(keys.path).permissions.value & 0o077).should eq(0)
      keys.checking.not_nil!.fingerprint.should eq(Burl::Serve::HostKeyPair.load(keys.path).fingerprint)
    end
  end

  it "refuses to sign when the key file cannot be read or made, and says which file" do
    with_acs_keys do |keys, dir|
      File.chmod(dir, 0o500)
      begin
        error = expect_raises(Burl::Serve::HostKey::Error) { Burl::AcceptSignature.sign(ACS_CLAIM) }
        error.message.not_nil!.should contain(keys.path)
        Dir.children(dir).should be_empty
      ensure
        File.chmod(dir, 0o700)
      end
    end
  end

  it "counts nothing signed by a key that has since been replaced" do
    with_acs_keys do |keys, _dir|
      signature = Burl::AcceptSignature.sign(ACS_CLAIM)
      Burl::AcceptSignature.signed?(ACS_CLAIM, signature).should be_true
      File.delete(keys.path)
      Burl::AcceptSignature.signed?(ACS_CLAIM, signature).should be_false
      again = Burl::AcceptSignature.sign(ACS_CLAIM)
      again.should_not eq(signature)
      Burl::AcceptSignature.signed?(ACS_CLAIM, signature).should be_false
      Burl::AcceptSignature.signed?(ACS_CLAIM, again).should be_true
    end
  end

  # A verdict is kept for the key, the statement and the signature that
  # verified, so a second look costs no verification and no other claim
  # is answered by it. A signature that did not verify is checked each time.
  it "verifies a signature once, and keeps only what verified" do
    with_acs_keys do |_keys, _dir|
      signature = Burl::AcceptSignature.sign(ACS_CLAIM)
      before = Burl::AcceptSignature::VERDICTS.computed
      3.times { Burl::AcceptSignature.signed?(ACS_CLAIM, signature).should be_true }
      (Burl::AcceptSignature::VERDICTS.computed - before).should eq(1)
      other = ACS_CLAIM.copy_with(subject: "another")
      2.times { Burl::AcceptSignature.signed?(other, signature).should be_false }
      (Burl::AcceptSignature::VERDICTS.computed - before).should eq(3)
    end
  end
end
