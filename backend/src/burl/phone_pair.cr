require "json"
require "base64"
require "./phone_engine"

module Burl
  # The phone's half of pairing (plan 1507, SLICE DROID-KEY, note 1561;
  # frames k3-k5 on REVIEW 1625). Once, at the desk: today's code, home's
  # root, a request home must Accept on its own screen (REVIEW 1557 item
  # 1). After that every sync signs with the phone's key and types no code.
  #
  # What the phone keeps about its pairing lives in `paired.json` in the
  # app's own directory, not in the copy, because a sync replaces the copy
  # with a fresh fork. The link's halves themselves live in home's file,
  # which is what home checks; the phone needs only what it signs for: the
  # host key it pinned, and whose root accepted it.
  class PhoneEngine
    PAIRED_FILE = "paired.json"

    # This phone's pairing, as `paired.json` holds it.
    struct Paired
      include JSON::Serializable

      getter home_fingerprint : String
      getter home_name : String
      @[JSON::Field(converter: Burl::Identity::Base64Bytes)]
      getter home_public_key : Bytes
      # The host-key fingerprint pinned when the pair was asked, which
      # every signed request covers (`SignedRequest.statement`).
      getter host_fingerprint : String
      getter address : String
      getter since : Time

      def initialize(@home_fingerprint, @home_name, @home_public_key, @host_fingerprint, @address, @since)
      end
    end

    # A pair request on its way: the ticket home gave, and the host key
    # pinned while asking.
    record PairAsking, ticket : Serve::Client::PairTicket, host_fingerprint : String, address : String

    # This phone's pairing, or nil when it has none (or the file is not
    # one this build wrote, which reads as unpaired rather than raising).
    def self.paired(app_dir : String) : Paired?
      path = File.join(app_dir, PAIRED_FILE)
      return nil unless File.exists?(path)
      Paired.from_json(File.read(path))
    rescue JSON::ParseException | JSON::SerializableError
      nil
    end

    # Asks home at `base_url` to pair with `signer`'s root, for today's
    # `code` (k3's Pair). Home is checked and pinned first, as a pull is,
    # then its root is read and this phone's half sent. Nothing is paired
    # until home accepts and `.pair_poll` reads it.
    def self.pair_ask(base_url : String, code : String, signer : Identity::Signs) : PairAsking
      identity, _ = reach(base_url) { Serve::Client.authenticate(base_url, code) }
      home = reach(base_url) { Serve::Client.pair_home(base_url, code) }
      ticket = reach(base_url) { Serve::Client.pair_request(base_url, code, signer, home) }
      PairAsking.new(ticket, identity.fingerprint, base_url)
    end

    # One poll of `asking` (k4): "waiting", "refused" or "accepted". On
    # accepted, home's half has been checked as home's signature for this
    # phone (`Client.pair_poll`), and `paired.json` is written.
    def self.pair_poll(app_dir : String, asking : PairAsking, signer : Identity::Signs) : String
      answer = reach(asking.address) { Serve::Client.pair_poll(asking.address, asking.ticket, signer.root.fingerprint) }
      if answer.status == "accepted"
        home = asking.ticket.home
        paired = Paired.new(home.fingerprint, home.name, home.public_key, asking.host_fingerprint,
          asking.address, Time.utc)
        path = File.join(app_dir, PAIRED_FILE)
        File.write("#{path}.part", paired.to_json)
        File.rename("#{path}.part", path)
      end
      answer.status
    end

    # The credential a paired phone syncs with: `signer`, over the host
    # key it pinned when it paired. No code. Refused when this phone is not
    # paired, so it never signs for a home it has not been accepted by.
    def self.credential(app_dir : String, signer : Identity::Signs) : Serve::Client::Signed
      paired = paired(app_dir) || raise Refused.new("this phone is not paired with home yet")
      Serve::Client::Signed.new(signer, paired.host_fingerprint)
    end
  end
end
