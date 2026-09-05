require "./spec_helper"
# Not reachable from `spec_helper`'s `require "../src/burl"`, and
# deliberately: ADR-0034 SS6 keeps everything the network surface needs out
# of the library `ui/` links, and this is the credential half of it.
require "../src/burl/totp"

# RFC 6238's own Appendix B vectors, and the properties `Serve` leans on.
#
# The vectors are the point of this file. An OTP implementation that is
# subtly wrong -- a missed sign-bit mask, a little-endian counter, a
# truncation offset read off the wrong byte -- still produces six
# plausible digits, still matches itself, and still passes every
# round-trip test anybody writes against it. It only fails against
# somebody else's arithmetic, which is what these are.
#
# Appendix B publishes eight-digit codes, so `Totp.at_counter` takes a
# digit count: reaching the RFC's numbers through the same code path the
# server runs is worth more than a spec that asserts burl agrees with
# burl.
describe Burl::Totp do
  # "12345678901234567890" -- Appendix B's SHA-1 seed, ASCII.
  secret = "12345678901234567890".to_slice

  describe "RFC 6238 Appendix B" do
    {
      {59_i64, "94287082"},
      {1111111109_i64, "07081804"},
      {1111111111_i64, "14050471"},
      {1234567890_i64, "89005924"},
      {2000000000_i64, "69279037"},
      {20000000000_i64, "65353130"},
    }.each do |(unix_time, expected)|
      it "matches the published code at T=#{unix_time}" do
        counter = Burl::Totp.counter_at(Time.unix(unix_time))
        Burl::Totp.at_counter(secret, counter, digits: 8).should eq(expected)
      end

      it "matches its last six digits at T=#{unix_time}, which is what burl shows" do
        Burl::Totp.now(secret, at: Time.unix(unix_time)).should eq(expected[2, 6])
      end
    end

    it "counts steps from the epoch in 30-second blocks, as T0 = 0 and X = 30" do
      Burl::Totp.counter_at(Time.unix(0)).should eq(0)
      Burl::Totp.counter_at(Time.unix(29)).should eq(0)
      Burl::Totp.counter_at(Time.unix(30)).should eq(1)
      Burl::Totp.counter_at(Time.unix(59)).should eq(1)
    end
  end

  describe ".at_counter" do
    it "pads a short code rather than shortening it" do
      # A code whose numeric value is small is still six characters, or a
      # client that compares lengths rejects a legitimate one -- and
      # `.valid?` does compare lengths.
      1000.times do |i|
        code = Burl::Totp.at_counter(secret, i.to_i64)
        code.size.should eq(6)
        code.should match(/\A[0-9]{6}\z/)
      end
    end

    it "refuses a digit count the modulus cannot hold" do
      expect_raises(ArgumentError, /digits/) { Burl::Totp.at_counter(secret, 1_i64, digits: 0) }
      expect_raises(ArgumentError, /digits/) { Burl::Totp.at_counter(secret, 1_i64, digits: 10) }
    end
  end

  describe ".valid?" do
    it "accepts the code for the current step" do
      at = Time.unix(1_700_000_000)
      Burl::Totp.valid?(secret, Burl::Totp.now(secret, at: at), at: at).should be_true
    end

    it "accepts one step either side, and refuses two" do
      # The window is RFC 6238 SS5.2's recommendation, and it is what
      # forgives a person reading a code off a screen and typing it.
      at = Time.unix(1_700_000_000)
      counter = Burl::Totp.counter_at(at)

      Burl::Totp.valid?(secret, Burl::Totp.at_counter(secret, counter - 1), at: at).should be_true
      Burl::Totp.valid?(secret, Burl::Totp.at_counter(secret, counter + 1), at: at).should be_true

      Burl::Totp.valid?(secret, Burl::Totp.at_counter(secret, counter - 2), at: at).should be_false
      Burl::Totp.valid?(secret, Burl::Totp.at_counter(secret, counter + 2), at: at).should be_false
    end

    it "refuses another secret's code for the same instant" do
      at = Time.unix(1_700_000_000)
      other = "09876543210987654321".to_slice
      Burl::Totp.valid?(other, Burl::Totp.now(secret, at: at), at: at).should be_false
    end

    it "refuses anything that is not six digits, without raising" do
      at = Time.unix(1_700_000_000)
      ["", "12345", "1234567", "abcdef", "12345 ", " 12345"].each do |bad|
        Burl::Totp.valid?(secret, bad, at: at).should be_false
      end
    end
  end

  describe ".secret" do
    it "is twenty bytes, which is RFC 4226 SS4 R6's length for SHA-1" do
      Burl::Totp.secret.size.should eq(Burl::Totp::SECRET_BYTES)
      Burl::Totp::SECRET_BYTES.should eq(20)
    end

    it "does not repeat" do
      # `Random::Secure`, not `Random` -- a serve session's secret is the
      # only thing between the LAN and the database, and a predictable
      # one would make the code predictable too.
      seen = Array(String).new
      64.times { seen << Burl::Totp.secret.hexstring }
      seen.uniq.size.should eq(64)
    end
  end
end
