require "./spec_helper"

# Plan 1507, SLICE DROID-KEY (note 1561), step 1: a key made in Paul's
# phone's Keystore, and a signature it made, read by burl's own verifier.
# The bytes were captured on his SM-S921U (Android 17) on 2026-11-20 by the
# throwaway probe in android/keyprobe: KeyPairGenerator "EC" in
# "AndroidKeyStore" with ECGenParameterSpec("ed25519"), signed with
# Signature "Ed25519" over Identity.signed_data(STATEMENT). Its attestation
# put the key in the TEE. These are a phone's bytes, not bytes this suite
# made, so a change to signed_data or verify? that breaks the phone shows.
module PhoneKeySpec
  # The public key as the Keystore hands it back: an X.509
  # SubjectPublicKeyInfo, 12 bytes of header and then the raw 32.
  SPKI      = "302a300506032b65700321009a2f14470fc38f881f9563fc2205722feaea0016b06e2d8b42b6bcb4b79f3db9".hexbytes
  STATEMENT = "burl droidkey probe 2026-11-20".to_slice
  SIGNATURE = "71561d258233b1bc49c2af18f8a96da2e11308135b8580d4b1c69bda9c65b88a" \
              "0314edb6a2287491312a710f71c283b1ec215be9761503c12ab57a2c1c4e3300".hexbytes
  # What `ssh-keygen -l` printed for the same key, written as an
  # ssh-ed25519 line by hand.
  FINGERPRINT = "SHA256:JpeTNJ0Mn/FKscAP0+P4zhVcRePECUucUruOjL/m0yc"
  # The same probe's P-256 key: KeyPairGenerator "Ed25519" with no
  # parameter spec makes one of these on this phone, without complaint.
  P256_SPKI = ("3059301306072a8648ce3d020106082a8648ce3d03010703420004c4df1811113bdb7a" \
               "b9a9b755468c20887330efd1bb3bb878652f33c18a467d170c9627699818bf38d18edad3d3bae99648a3268e2309da76eaab568d6c0813cc").hexbytes

  def self.raw : Bytes
    SPKI[12, 32]
  end
end

describe "a key from Paul's phone's Keystore" do
  it "verifies with Identity.verify? once its X.509 header is cut to the raw 32 bytes" do
    Burl::Identity.verify?(PhoneKeySpec.raw, PhoneKeySpec::STATEMENT, PhoneKeySpec::SIGNATURE).should be_true
  end

  it "refuses the same signature over another statement" do
    Burl::Identity.verify?(PhoneKeySpec.raw, "burl droidkey probe 2026-11-21".to_slice, PhoneKeySpec::SIGNATURE).should be_false
  end

  it "refuses the key left in its X.509 wrapping" do
    Burl::Identity.verify?(PhoneKeySpec::SPKI, PhoneKeySpec::STATEMENT, PhoneKeySpec::SIGNATURE).should be_false
  end

  it "refuses the last 32 bytes of the P-256 key the wrong spelling makes" do
    p256 = PhoneKeySpec::P256_SPKI
    Burl::Identity.verify?(p256[p256.size - 32, 32], PhoneKeySpec::STATEMENT, PhoneKeySpec::SIGNATURE).should be_false
  end

  it "has the fingerprint ssh-keygen -l gives it" do
    Burl::SshAgent::Identity.ed25519(PhoneKeySpec.raw).fingerprint.should eq PhoneKeySpec::FINGERPRINT
  end
end
