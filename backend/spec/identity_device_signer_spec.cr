require "./spec_helper"

# Plan 1507, SLICE DROID-KEY (note 1561): the engine's second signer. On
# the phone the key lives in the Android Keystore and cannot leave it, so
# the engine hands the bytes to sign to a callback (the Kotlin shell's
# `Signature.sign`) and checks what comes back. Here the callback is an
# OpenSSL key standing in for the Keystore.

private def dsig_key_and_root(name = "Galaxy S24") : {OpenSSL::PKey::Ed25519, Burl::Identity::Root}
  key = OpenSSL::PKey::Ed25519.generate
  public_key = key.raw_public_key
  {key, Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "")}
end

describe Burl::Identity::DeviceSigner do
  it "hands the callback exactly SSHSIG's signed data, and returns a signature verify? accepts" do
    key, root = dsig_key_and_root
    seen = [] of Bytes
    signer = Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { seen << data; key.sign(data) })
    statement = "an answer from the phone".to_slice
    signature = signer.sign(statement)
    seen.should eq([Burl::Identity.signed_data(statement)])
    Burl::Identity.verify?(root.public_key, statement, signature).should be_true
    signer.root.should eq(root)
  end

  it "refuses a signature made by another key, as a BadSignature, so nothing is written" do
    _, root = dsig_key_and_root
    other, _ = dsig_key_and_root
    signer = Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { other.sign(data) })
    expect_raises(Burl::Identity::BadSignature, /does not verify against #{Regex.escape(root.fingerprint)}/) do
      signer.sign("x".to_slice)
    end
  end

  it "turns the device's own refusal into a SignRefused that carries the device's words" do
    _, root = dsig_key_and_root
    signer = Burl::Identity::DeviceSigner.new(root, ->(_data : Bytes) : Bytes { raise "Keystore: key permanently invalidated" })
    ex = expect_raises(Burl::Identity::DeviceRefused) { signer.sign("x".to_slice) }
    ex.should be_a(Burl::Identity::SignRefused)
    ex.message.not_nil!.should contain("Keystore: key permanently invalidated")
  end

  it "refuses a reply that is not 64 bytes before checking it" do
    _, root = dsig_key_and_root
    signer = Burl::Identity::DeviceSigner.new(root, ->(_data : Bytes) { Bytes.new(71) })
    expect_raises(Burl::Identity::BadSignature, /71 bytes/) { signer.sign("x".to_slice) }
  end

  it "signs a link half that Link reads as this machine's" do
    key, root = dsig_key_and_root
    _, home = dsig_key_and_root("nixos")
    with_test_db do |db|
      Burl::WriteTransaction.open(db.db) do |conn|
        Burl::Identity.record_root!(conn, root)
        Burl::Identity.record_root!(conn, home)
      end
      signer = Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
      Burl::Identity::Link.sign_half!(db.db, signer, home.fingerprint)
      Burl::Identity::Link.half?(db.db, root.fingerprint, home.fingerprint).should be_true
    end
  end
end
