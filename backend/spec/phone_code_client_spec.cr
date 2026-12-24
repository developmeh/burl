require "./spec_helper"
require "../src/burl/serve"

# SLICE PHONECODE, the phone's half: `Client.show_code` asks home for a code
# and `Client.read_code` reads it again. A phone draws digits only from a
# reply that home's own key signed for this very request, and it asks nothing
# of a computer that is not the one it paired with, or whose key home never
# signed. A stand-in plays home here, because the real one signs every reply
# correctly. `phone_code_spec.cr` holds what the real one answers.

private PHONE_CODE_DIGITS = "314159"

private class PhoneCodeStandIn
  getter pair : Burl::Serve::HostKeyPair = Burl::Serve::HostKeyPair.generate
  getter home : Burl::Identity::DeviceSigner = phone_code_client_key("nixos")
  getter phone : Burl::Identity::DeviceSigner = phone_code_client_key("pixel")
  # Each `METHOD /code` that arrived.
  getter asked = [] of String
  # What it signs its reply with, and for which number: its own key and the
  # request's own number unless an example says otherwise.
  property signer : Burl::Serve::HostKeyPair?
  property signed_nonce : String? = nil
  property signed_method : String? = nil
  property status = 200
  # Printed in place of what was signed.
  property sent : String? = nil

  def initialize
    @signer = @pair
  end

  def answer(context : HTTP::Server::Context) : Nil
    return context.response.print(Random::Secure.hex(16)) if context.request.path == Burl::Serve::Host::SIGNED_NONCE_ROUTE
    asked << "#{context.request.method} #{context.request.path}"
    signed = PhoneCodeStandIn.body(PHONE_CODE_DIGITS)
    headers = context.response.headers
    headers[Burl::Serve::Host::DIGEST_HEADER] = digest = Digest::SHA256.hexdigest(signed)
    nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]? || ""
    @signer.try do |key|
      headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = key.sign_reply(@signed_method || context.request.method,
        context.request.resource, @status, @signed_nonce || nonce, digest)
    end
    context.response.status_code = @status
    context.response.content_type = "application/json"
    context.response.print(@sent || signed)
  end

  def self.body(digits : String) : String
    {code: digits, changes_in: 12, shows_for: 290, browser_waits: true, pairing: true, ended: nil}.to_json
  end

  # The phone's credential for this home.
  def credential(address : String) : Burl::Serve::Client::Signed
    Burl::Serve::Client::Signed.new(@phone, @pair.fingerprint, home_name: "nixos", address: address)
  end

  # What the phone holds of home from the day they paired.
  def met(pair : Burl::Serve::HostKeyPair = @pair, signed : Bool = true) : Burl::Serve::Client::Identity
    statement = Burl::Serve::HostStatement.make(@home, pair, Time.utc.to_unix) if signed
    Burl::Serve::Client::Identity.new(nil, pair.fingerprint, name: "nixos", public_key: pair.public_key, statement: statement)
  end
end

private def phone_code_client_key(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def with_phone_code_stand_in(& : PhoneCodeStandIn, String ->) : Nil
  home = PhoneCodeStandIn.new
  server = StandIn.on_channel(home.pair) { |context| home.answer(context) }
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield home, "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

# Both requests, by name.
private PHONE_CODE_CALLS = {
  "POST" => ->(url : String, home : PhoneCodeStandIn, met : Burl::Serve::Client::Identity) {
    Burl::Serve::Client.show_code(url, home.credential(url), met).code
  },
  "GET" => ->(url : String, home : PhoneCodeStandIn, met : Burl::Serve::Client::Identity) {
    Burl::Serve::Client.read_code(url, home.credential(url), met).code
  },
}

describe "a phone shows digits only from home's own signed reply (PHONECODE)" do
  PHONE_CODE_CALLS.each do |method, call|
    it "#{method}: draws the digits home signed" do
      with_phone_code_stand_in do |home, url|
        call.call(url, home, home.met).should eq(PHONE_CODE_DIGITS)
        home.asked.should eq(["#{method} /code"])
      end
    end

    it "#{method}: draws none from a reply that was changed, or signed by another key, for another number, for the other method, or not at all" do
      with_phone_code_stand_in do |home, url|
        changes = {
          "changed"          => -> { home.sent = PhoneCodeStandIn.body("271828") },
          "another key"      => -> { home.signer = Burl::Serve::HostKeyPair.generate },
          "an old reply"     => -> { home.signed_nonce = "0" * 32 },
          "the other method" => -> { home.signed_method = method == "GET" ? "POST" : "GET" },
          "not signed"       => -> { home.signer = nil },
        }
        changes.each do |what, change|
          home.sent = home.signed_nonce = home.signed_method = nil
          home.signer = home.pair
          call.call(url, home, home.met).should eq(PHONE_CODE_DIGITS) # the control, each time
          change.call
          drawn = begin
            call.call(url, home, home.met)
          rescue ex : Burl::Serve::Client::ReplyNotProved
            ex.message.to_s.should_not match(/\d{6}/)
            nil
          end
          {what, drawn}.should eq({what, nil})
        end
      end
    end

    it "#{method}: asks nothing of a computer that is not the one it paired with" do
      with_phone_code_stand_in do |home, url|
        expect_raises(Burl::Serve::Client::Error) { call.call(url, home, home.met(Burl::Serve::HostKeyPair.generate)) }
        home.asked.should be_empty
        call.call(url, home, home.met).should eq(PHONE_CODE_DIGITS)
      end
    end

    it "#{method}: asks nothing of a home whose key is not signed" do
      with_phone_code_stand_in do |home, url|
        expect_raises(Burl::Serve::Client::Error) { call.call(url, home, home.met(signed: false)) }
        home.asked.should be_empty
        call.call(url, home, home.met).should eq(PHONE_CODE_DIGITS)
      end
    end

    # A home from before this slice has no such route.
    it "#{method}: tells an older home from one that says no" do
      with_phone_code_stand_in do |home, url|
        {404, 401}.each do |status|
          home.status = status
          expect_raises(Burl::Serve::Client::Refused) { call.call(url, home, home.met) }.status.should eq(status)
        end
      end
    end
  end
end
