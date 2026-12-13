require "./spec_helper"
require "../src/burl/serve"

# Adding a person by code: what the shown code is worth beyond the pairing
# it was shown for. Each example has a control beside it for what must
# keep working. Real `Serve::Host` on loopback, raw Ed25519 keys, no agent.

private class SecPPKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  @seed : Bytes

  def initialize(name : String)
    key = OpenSSL::PKey::Ed25519.generate
    @seed = key.raw_private_key
    public_key = key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

# One notebook served on loopback as `home`'s machine, with Show a code
# open when `showing`.
private def secpp_serve(home : SecPPKey, showing : Bool = true, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, home.root) }
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, log: nil, home_root: -> { home.root.as(Burl::Identity::Root?) })
      host.bind("127.0.0.1", 0)
      host.person_pairing = showing
      spawn { host.listen }
      Fiber.yield
      begin
        yield host, gate, db
      ensure
        host.close
      end
    ensure
      db.close
    end
  end
end

private def secpp_get(host : Burl::Serve::Host, route : String, headers : HTTP::Headers) : HTTP::Client::Response
  HTTP::Client.get("#{host.base_url}#{route}", headers: headers)
end

private def secpp_code(gate : Burl::Serve::Gate) : HTTP::Headers
  HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
end

# A sign-in cookie bought with today's code at POST /session.
private def secpp_session(host : Burl::Serve::Host, gate : Burl::Serve::Gate) : String
  posted = HTTP::Client.post("#{host.base_url}/session",
    headers: HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, body: "code=#{gate.code}")
  posted.status_code.should eq(303)
  posted.headers["Set-Cookie"].split(';').first
end

describe "Adding a person by code: what the shown code reaches" do
  # A sign-in bought with the code while Show a code is open ends when it
  # closes, even when Serve stays running.
  it "ends a sign-in made while Show a code was open once it closes" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo) do |host, gate, _db|
      cookie = secpp_session(host, gate)
      host.person_pairing = false
      secpp_get(host, "/burl", HTTP::Headers{"Cookie" => cookie}).status_code.should eq(401)
    end
  end

  it "control: a sign-in made with Show a code closed keeps working" do
    lenovo = SecPPKey.new("lenovo")
    secpp_serve(lenovo, showing: false) do |host, gate, _db|
      cookie = secpp_session(host, gate)
      host.person_pairing = true
      host.person_pairing = false
      secpp_get(host, "/burl", HTTP::Headers{"Cookie" => cookie}).status_code.should eq(200)
    end
  end
end
