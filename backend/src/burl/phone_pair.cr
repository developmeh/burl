require "json"
require "base64"
require "digest/sha256"
require "./phone_engine"

module Burl
  # The phone's half of pairing (plan 1507, SLICE DROID-KEY, note 1561;
  # frames k3-k5 on REVIEW 1625). Once, at the desk: today's code, home's
  # root, a request home must Accept on its own screen (REVIEW 1557 item
  # 1). After that every sync signs with the phone's key and types no code.
  #
  # A pairing belongs to one notebook on one home (ADR-0059 §7, LINK-A on
  # REVIEW 1672). The phone keeps one record per (home's root, notebook id)
  # in a store of its own, `<store>/pairings/`, beside the notebooks and
  # not inside any of them: removing a notebook keeps its pairing (Paul's
  # F2 = A on 1639), and adding that notebook again finds it. A notebook's
  # directory holds only which record it uses (`REF_FILE`). The link's
  # halves themselves live in home's file, which is what home checks; the
  # phone needs only what it signs for: the host key it pinned, and whose
  # root accepted it.
  class PhoneEngine
    PAIRINGS_DIR = "pairings"

    # In a notebook's directory: the (home, notebook id) of the record it
    # uses, as `Key` writes it.
    REF_FILE = "pairing.json"

    # Before LINK-A, the whole record lived in the notebook's directory
    # under this name. `.paired` moves it into the store the first time it
    # reads it.
    LEGACY_FILE = "paired.json"

    # This phone's pairing with one notebook on one home.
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
      # The notebook home named in `GET /pair` when this pairing was made,
      # and which its half was signed for. nil is a v1 pairing, made
      # before links named a notebook: home refuses it now, and the phone
      # says "pair once more" (o6 on REVIEW 1672).
      getter notebook : String?

      def initialize(@home_fingerprint, @home_name, @home_public_key, @host_fingerprint, @address, @since,
                     @notebook = nil)
      end

      def key : Key
        Key.new(home_fingerprint, notebook)
      end

      # Made before links named a notebook (ADR-0059 §4).
      def v1? : Bool
        notebook.nil?
      end
    end

    # What a record is found by: home's root and the notebook id. Never
    # the address, which two notebooks behind one router share.
    record Key, home_fingerprint : String, notebook : String? do
      include JSON::Serializable

      # The record's file name: a hash of the fingerprint (it holds "/"
      # and "+"), then the id, or "v1".
      def file_name : String
        "#{Digest::SHA256.hexdigest(home_fingerprint)[0, 32]}-#{notebook || "v1"}.json"
      end
    end

    # A pair request on its way: the ticket home gave, and the host key
    # pinned while asking.
    record PairAsking, ticket : Serve::Client::PairTicket, host_fingerprint : String, address : String

    # What Connect learned (ONECODE, o1 on REVIEW 1672): home's root and
    # the notebook it serves, and either the pairing this phone already
    # keeps for that notebook (`kept`: no request, no Accept) or the
    # request it just sent with the same code (`asking`). Neither when no
    # signer was given (a phone with no key, k9), or when this home cannot
    # pair: then `home` is nil and `problem` is home's own sentence.
    record Connected, home : Identity::Root?, notebook : String?, host_fingerprint : String,
      kept : Paired?, asking : PairAsking?, problem : String?

    # The record for exactly this (home, notebook id), or nil. A record
    # for another notebook on the same home, or at the same address, is
    # never returned: that is the leak LINK-2 closed on home's side
    # (burl-coordinator, 2026-11-22).
    def self.pairing(store : String, key : Key) : Paired?
      path = File.join(store, PAIRINGS_DIR, key.file_name)
      return nil unless File.exists?(path)
      paired = Paired.from_json(File.read(path))
      # rule:exactkey -- a record filed under another key's name is not it.
      paired.key == key ? paired : nil
    rescue JSON::ParseException | JSON::SerializableError
      nil
    end

    # o4 (REVIEW 1672, F9): the pairing this phone keeps for whatever
    # notebook home at `base_url` serves now, found with no code. A signed
    # `GET /host` (LINK-2c) names home's notebook to a key linked for it,
    # and answers 401 unlinked to any other; the record returned is exactly
    # the one for (that home, that notebook id), never one for another
    # notebook at the same address. nil when this phone keeps no pairing at
    # that address, when home refuses the signature or names no notebook
    # (an older home: the add asks for a code), or when nothing answers.
    def self.kept_at(base_url : String, store : String, signer : Identity::Signs) : Paired?
      pairings(store).select { |p| p.address == base_url }.each do |candidate|
        credential = Serve::Client::Signed.new(signer, candidate.host_fingerprint)
        identity = begin
          Serve::Client.identify(base_url, credential)
        rescue Serve::Client::Error
          next
        end
        next unless identity.fingerprint == candidate.host_fingerprint
        notebook = identity.notebook || next
        found = pairing(store, Key.new(candidate.home_fingerprint, notebook))
        return found if found
      end
      nil
    end

    # Every record this phone keeps, oldest first (o7's list).
    def self.pairings(store : String) : Array(Paired)
      dir = File.join(store, PAIRINGS_DIR)
      return [] of Paired unless Dir.exists?(dir)
      found = Dir.children(dir).select(&.ends_with?(".json")).compact_map do |name|
        Paired.from_json(File.read(File.join(dir, name)))
      rescue JSON::ParseException | JSON::SerializableError
        nil
      end
      found.sort_by!(&.since)
    end

    # Forgets one record (o7's Forget). A notebook that named it reads as
    # unpaired from then on.
    def self.forget!(store : String, key : Key) : Nil
      File.delete?(File.join(store, PAIRINGS_DIR, key.file_name))
    end

    # The pairing the notebook in `dir` uses, or nil when it has none, or
    # names a record the store no longer holds. A record written there
    # before LINK-A is moved into the store first.
    def self.paired(dir : String, store : String) : Paired?
      adopt_legacy!(dir, store)
      ref = File.join(dir, REF_FILE)
      return nil unless File.exists?(ref)
      pairing(store, Key.from_json(File.read(ref)))
    rescue JSON::ParseException | JSON::SerializableError
      nil
    end

    # Makes the notebook in `dir` use `paired`, which the store holds.
    def self.bind!(dir : String, paired : Paired) : Nil
      Dir.mkdir_p(dir)
      write_atomic(File.join(dir, REF_FILE), paired.key.to_json)
    end

    # Connect, for an add (ONECODE): checks and pins home, reads its root
    # and notebook with `code`, then reuses the pairing this phone keeps
    # for that notebook, or sends the pair request now, while the code is
    # good. The pick and the pull follow with the same code; home's
    # request waits 2 minutes for Accept (`PairRequests::LIFETIME`).
    def self.connect(base_url : String, code : String, store : String, signer : Identity::Signs?) : Connected
      identity, _ = reach(base_url) { Serve::Client.authenticate(base_url, code) }
      home = begin
        reach(base_url) { Serve::Client.pair_home(base_url, code) }
      rescue ex : Serve::Client::Refused
        # A notebook the router serves cannot pair until ROUTER-3 (409), and
        # a home with identity off never can. The add goes on unpaired.
        raise ex unless ex.status == 409
        return Connected.new(nil, nil, identity.fingerprint, nil, nil, ex.detail)
      end
      kept = pairing(store, Key.new(home.fingerprint, home.notebook))
      asking = if kept || signer.nil?
                 nil
               else
                 ticket = reach(base_url) { Serve::Client.pair_request(base_url, code, signer, home) }
                 PairAsking.new(ticket, identity.fingerprint, base_url)
               end
      Connected.new(home.root, home.notebook, identity.fingerprint, kept, asking, nil)
    end

    # Asks home at `base_url` to pair with `signer`'s root, for today's
    # `code` (k3's Pair, from a sync or This phone). Home is checked and
    # pinned first, as a pull is, then its root is read and this phone's
    # half sent. Nothing is paired until home accepts and `.pair_poll`
    # reads it.
    def self.pair_ask(base_url : String, code : String, signer : Identity::Signs) : PairAsking
      identity, _ = reach(base_url) { Serve::Client.authenticate(base_url, code) }
      home = reach(base_url) { Serve::Client.pair_home(base_url, code) }
      ticket = reach(base_url) { Serve::Client.pair_request(base_url, code, signer, home) }
      PairAsking.new(ticket, identity.fingerprint, base_url)
    end

    # One poll of `asking` (k4): "waiting", "refused" or "accepted". On
    # accepted, home's half has been checked as home's signature for this
    # phone (`Client.pair_poll`); the record is written to the store under
    # the notebook home named, and the notebook in `dir` uses it.
    def self.pair_poll(store : String, dir : String, asking : PairAsking, signer : Identity::Signs) : String
      answer = reach(asking.address) { Serve::Client.pair_poll(asking.address, asking.ticket, signer.root.fingerprint) }
      if answer.status == "accepted"
        home = asking.ticket.home
        paired = Paired.new(home.fingerprint, home.name, home.public_key, asking.host_fingerprint,
          asking.address, Time.utc, asking.ticket.notebook)
        keep!(store, paired)
        bind!(dir, paired)
      end
      answer.status
    end

    # The credential a paired notebook syncs with: `signer`, over the host
    # key pinned when it paired. No code. Refused when the notebook in
    # `dir` is not paired, so it never signs for a home that has not
    # accepted it.
    def self.credential(dir : String, store : String, signer : Identity::Signs) : Serve::Client::Signed
      paired = paired(dir, store) || raise Refused.new("this phone is not paired with home yet")
      Serve::Client::Signed.new(signer, paired.host_fingerprint)
    end

    private def self.keep!(store : String, paired : Paired) : Nil
      dir = File.join(store, PAIRINGS_DIR)
      Dir.mkdir_p(dir)
      write_atomic(File.join(dir, paired.key.file_name), paired.to_json)
    end

    # A record from before LINK-A: the whole record in the notebook's own
    # directory. It names no notebook, so it is a v1 pairing.
    private def self.adopt_legacy!(dir : String, store : String) : Nil
      legacy = File.join(dir, LEGACY_FILE)
      return unless File.exists?(legacy)
      begin
        paired = Paired.from_json(File.read(legacy))
        keep!(store, paired) unless pairing(store, paired.key)
        bind!(dir, paired)
      rescue JSON::ParseException | JSON::SerializableError
        # Not a record this app wrote: it reads as unpaired, as it did.
      end
      File.delete(legacy)
    end

    private def self.write_atomic(path : String, text : String) : Nil
      File.write("#{path}.part", text)
      File.rename("#{path}.part", path)
    end
  end
end
