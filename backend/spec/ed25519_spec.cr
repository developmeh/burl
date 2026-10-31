require "./spec_helper"
# Not reachable from `spec_helper`'s `require "../src/burl"`: nothing in
# burl signs yet, and plan 411 decides where signing lives. This is the
# narrow require plan 420 measured: the whole shard pulls in `big`, and with
# it a gmp link that burl does not otherwise need.
require "openssl_ext/pkey/ed25519"

# Crystal's stdlib binds the BIO_METHOD setters but not this getter.
lib Ed25519SpecLibCrypto
  fun bio_meth_get_gets = BIO_meth_get_gets(biom : Void*) : Void*
end

# openssl_ext, pinned to Paul's fork (plan 420, slice 2).
describe OpenSSL::PKey::Ed25519 do
  # Before PR #22, openssl_ext installed a `gets` on stdlib's own
  # `CRYSTAL_BIO`, at program start, in any program that compiled one of its
  # PEM readers, and that method drops stdlib's KTLS handling (plan 420's
  # audit, note 421). The fork gives its readers a BIO_METHOD of their own.
  # The example calls a PEM reader itself: without a caller, the reader is
  # not compiled, and the check would pass even against the released shard.
  it "leaves stdlib's BIO method without a gets" do
    OpenSSL::PKey::Ed25519.new(OpenSSL::PKey::Ed25519.generate.to_pem).private?.should be_true
    Ed25519SpecLibCrypto.bio_meth_get_gets(OpenSSL::BIO::CRYSTAL_BIO.as(Void*)).null?.should be_true
  end

  it "signs and verifies with a key burl generated" do
    key = OpenSSL::PKey::Ed25519.generate
    signature = key.sign("a line of a note")

    signature.size.should eq OpenSSL::PKey::Ed25519::SIGNATURE_SIZE
    key.public_key.verify(signature, "a line of a note").should be_true
  end

  it "refuses a tampered signature, a changed message and another key" do
    key = OpenSSL::PKey::Ed25519.generate
    signature = key.sign("a line of a note")
    tampered = signature.dup.tap { |copy| copy[0] ^= 0x01 }

    key.public_key.verify(tampered, "a line of a note").should be_false
    key.public_key.verify(signature, "a line of a note!").should be_false
    OpenSSL::PKey::Ed25519.generate.public_key.verify(signature, "a line of a note").should be_false
  end

  # ssh-agent hands back a public key as its 32 raw bytes, which is how plan
  # 411 expects to verify an agent's signature.
  it "verifies against the 32 raw bytes of the public key" do
    key = OpenSSL::PKey::Ed25519.generate
    raw = key.raw_public_key

    raw.size.should eq OpenSSL::PKey::Ed25519::KEY_SIZE
    OpenSSL::PKey::Ed25519.from_raw_public_key(raw).verify(key.sign("x"), "x").should be_true
  end

  it "reads back a key it wrote as PEM" do
    key = OpenSSL::PKey::Ed25519.generate
    OpenSSL::PKey::Ed25519.new(key.to_pem).raw_private_key.should eq key.raw_private_key
  end

  # RFC 8032 section 7.1, TEST 2: the pinned commit is the real algorithm, not
  # only one that agrees with itself.
  it "reproduces RFC 8032's TEST 2" do
    key = OpenSSL::PKey::Ed25519.from_raw_private_key("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb".hexbytes)

    key.raw_public_key.hexstring.should eq "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"
    key.sign("72".hexbytes).hexstring.should eq "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"
  end
end
