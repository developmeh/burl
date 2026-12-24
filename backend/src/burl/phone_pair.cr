require "json"
require "base64"
require "digest/sha256"
require "./phone_engine"
require "./phone_pins"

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

    # What Connect says when the computer that answered is not joined to a
    # pairing for its notebook: its new key carries no statement by the
    # paired home's root.
    NOT_SIGNED = "<computer> is not signed by <home>. Sign its key on <computer>, then connect again."

    # What Connect says when that computer offers no new key at all: an
    # older build, whose key cannot be signed until it is updated.
    UPDATE_TO_JOIN = "Update burl on <computer>, then connect again."

    # What a sync says when the computer offers another new key than the
    # one its pairing record holds, with no statement by home's root that
    # moves it.
    KEY_CHANGED = "<home>'s key changed. Nothing was sent or fetched. If this is not the computer you meant, stop; if it is, pair again."

    def self.not_signed(computer : String, home : String) : String
      NOT_SIGNED.gsub("<computer>", computer).sub("<home>", home)
    end

    def self.update_to_join(computer : String) : String
      UPDATE_TO_JOIN.sub("<computer>", computer)
    end

    def self.key_changed(home : String) : String
      KEY_CHANGED.sub("<home>", home)
    end

    # This phone's pairing with one notebook on one home.
    # One computer a pairing syncs with: the host key it pinned there, its
    # address, and the new key it met there, with the root that signed for
    # it and when, once one was met.
    struct PairedHost
      include JSON::Serializable

      getter host_fingerprint : String
      getter address : String
      getter new_fingerprint : String?
      getter root : String?
      getter made_at : Int64?

      def initialize(@host_fingerprint, @address, @new_fingerprint = nil, @root = nil, @made_at = nil)
      end

      # The new key kept for this computer, or nil.
      def held : Serve::KnownHostKeys::Held?
        new_fingerprint.try { |kept| Serve::KnownHostKeys::Held.new(kept, root, made_at) }
      end

      # Whether `identity` is this computer by a key already kept here, at
      # any address: the new key when one is kept, else the old one. A
      # statement by home's root does not decide it, because each computer
      # under that root has one.
      def keeps?(identity : Serve::Client::Identity) : Bool
        Serve::KnownHostKeys.recognized(identity, host_fingerprint, held, [] of Identity::Root).fingerprint == host_fingerprint
      end
    end

    struct Paired
      include JSON::Serializable

      getter home_fingerprint : String
      getter home_name : String
      @[JSON::Field(converter: Burl::Identity::Base64Bytes)]
      getter home_public_key : Bytes
      getter host_fingerprint : String
      getter address : String
      getter since : Time
      getter notebook : String?
      # Every computer under home's root this pairing syncs with. Absent
      # from a record an older build wrote, which reads as the one computer
      # it names in `host_fingerprint` and `address`, with no new key met.
      @[JSON::Field(key: "hosts")]
      @kept_hosts : Array(PairedHost)?

      def initialize(@home_fingerprint, @home_name, @home_public_key, @host_fingerprint, @address, @since,
                     @notebook = nil, @kept_hosts = nil)
      end

      def hosts : Array(PairedHost)
        @kept_hosts || [PairedHost.new(host_fingerprint, address)]
      end

      # The computer kept at `base_url`, or nil.
      def host_at(base_url : String) : PairedHost?
        hosts.find { |host| Serve::Client.same_address?(host.address, base_url) }
      end

      # This record with `hosts`; the first keeps `host_fingerprint` and
      # `address`, which an older build reads.
      def with_hosts(hosts : Array(PairedHost)) : Paired
        first = hosts.first
        Paired.new(home_fingerprint, home_name, home_public_key, first.host_fingerprint, first.address, since, notebook, hosts)
      end

      # Home's root, as this record names it.
      def home_root : Identity::Root
        Identity::Root.new(home_fingerprint, home_public_key, home_name, "")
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

    # A home met and not yet asked: what `GET /pair` answered, and the
    # host key met there, with the public half `/host` proved, which home's
    # statement is checked against (plan 2622, HK2). The request is sent by
    # `.pair_send`, once a person has typed one of home's words.
    record PairChecking, home : Serve::Client::PairHome, host_fingerprint : String, address : String,
      host_public_key : Bytes? = nil

    # What Connect learned (ONECODE, o1 on REVIEW 1672): home's root and
    # the notebook it serves, and either the pairing this phone already
    # keeps for that notebook (`kept`: no request, no Accept) or the home
    # to check before a request is sent (`checking`). Neither when no
    # signer was given (a phone with no key, k9), when home shows no words
    # to check, or when this home cannot pair: then `home` is nil and
    # `problem` is home's own sentence. With `kept`, `problem` is
    # `NOT_SIGNED` or `UPDATE_TO_JOIN` when the computer that answered is
    # not joined to it (`.join`), and the add pulls unpaired. `stop` is the
    # sentence that ends the add with nothing pinned or pulled, at a
    # computer met for the first time that has not updated (plan 2622,
    # HK6c), and nil otherwise.
    record Connected, home : Identity::Root?, notebook : String?, host_fingerprint : String,
      kept : Paired?, checking : PairChecking?, problem : String?, elsewhere : Elsewhere? = nil,
      stop : String? = nil

    # The notebook a connect named is already on this phone, and came from
    # another home than the one answering: `name` is the home it came from
    # (its fingerprint when the phone no longer keeps that record).
    record Elsewhere, name : String, fingerprint : String

    # `bind!` was asked to point a notebook at a different home than the
    # one it came from. Removing the notebook and pulling it again is the
    # way to mean it.
    class BoundToOther < Refused
      getter was : Elsewhere
      getter now : String

      def initialize(@was : Elsewhere, @now : String)
        super("this notebook came from #{@was.name}, and #{@now} is a different home: " \
              "remove the notebook from this phone and pull it again to move it")
      end
    end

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
      pairings(store).each do |candidate|
        at = candidate.host_at(base_url) || next
        credential = Serve::Client::Signed.new(signer, at.host_fingerprint, candidate.home_name, address: at.address)
        identity = begin
          Serve::Client.identify(base_url, credential)
        rescue Serve::Client::Error
          next
        end
        identity = Serve::KnownHostKeys.recognized(identity, at.host_fingerprint, at.held, [candidate.home_root])
        next unless identity.fingerprint == at.host_fingerprint
        notebook = identity.notebook || next
        found = pairing(store, Key.new(candidate.home_fingerprint, notebook)) || next
        host = found.hosts.find { |kept| kept.host_fingerprint == identity.fingerprint } || next
        return pairing(store, found.key) if same_new_key?(store, found, host, identity)
      end
      nil
    end

    # Whether `identity`, which offered the old key `paired` keeps for `host`,
    # is that computer by its new key too, by the rules a sync meets it with
    # (`RecordPins#meet!`): a record with none takes one only on a statement by
    # home's root, and one with a new key takes that key, or a later one the
    # root signed for, which the record then keeps. False for any other new key,
    # or none, where one is kept (plan 2622, HK7).
    private def self.same_new_key?(store : String, paired : Paired, host : PairedHost,
                                   identity : Serve::Client::Identity) : Bool
      !new_key_meeting(store, paired, host, identity).nil?
    end

    # What `.same_new_key?`'s meeting came to, or nil where it is false.
    private def self.new_key_meeting(store : String, paired : Paired, host : PairedHost,
                                     identity : Serve::Client::Identity) : Serve::KnownHostKeys::Meeting?
      pins = RecordPins.new(store, paired.key, host.address)
      return pins.met?(host.address) ? nil : Serve::KnownHostKeys::Meeting::NoNewKey unless identity.public_key
      pins.meet!(host.address, identity)
    rescue Serve::KnownHosts::Mismatch
      nil
    end

    # The credential an add with the kept pairing `paired` offers and pulls with
    # at `base_url` (o4): `signer`, over the host key the record keeps for the
    # computer there, with the record that keeps its new key, as a sync's
    # `.credential` has. A record that names no computer at that address, because
    # home moved, is asked by its first one's.
    def self.kept_credential(store : String, paired : Paired, signer : Identity::Signs, base_url : String) : Serve::Client::Signed
      host = paired.host_at(base_url) || paired.hosts.first
      Serve::Client::Signed.new(signer, host.host_fingerprint, paired.home_name, address: base_url,
        pairing: RecordPins.new(store, paired.key, host.address))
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
    # unpaired from then on. The pin of each address nothing else on the phone
    # uses goes with it, so home can be paired with there again after its key
    # changed. `notebooks` is every notebook on the phone with the address it
    # pulls from.
    def self.forget!(store : String, key : Key, notebooks : Array(NotebookAt) = [] of NotebookAt) : Nil
      paired = pairing(store, key)
      File.delete?(File.join(store, PAIRINGS_DIR, key.file_name))
      paired.try &.hosts.each { |host| release_pin!(store, host.address, notebooks) }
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

    # The home the notebook in `dir` came from, or nil when it names none
    # yet. A reference that does not read is nil too, as `.paired` reads it.
    def self.bound_home(dir : String, store : String? = nil) : Elsewhere?
      ref = File.join(dir, REF_FILE)
      return nil unless File.exists?(ref)
      key = Key.from_json(File.read(ref))
      name = store.try { |s| pairing(s, key) }.try(&.home_name)
      Elsewhere.new(name || key.home_fingerprint, key.home_fingerprint)
    rescue JSON::ParseException | JSON::SerializableError
      nil
    end

    # Raises `BoundToOther` when the notebook in `dir` came from a home
    # other than `home_fingerprint`. A notebook's home is the one that
    # first approved it; a LAN host that announces the same name and id is
    # a different home and must not take over its next sync.
    def self.check_bindable!(dir : String, home_fingerprint : String, home_name : String, store : String? = nil) : Nil
      was = bound_home(dir, store) || return
      return if was.fingerprint == home_fingerprint
      raise BoundToOther.new(was, home_name)
    end

    # Makes the notebook in `dir` use `paired`, which the store holds.
    # Refused (`BoundToOther`) when `dir` already uses a different home's
    # record.
    def self.bind!(dir : String, paired : Paired, store : String? = nil) : Nil
      check_bindable!(dir, paired.home_fingerprint, paired.home_name, store)
      Dir.mkdir_p(dir)
      Serve::HostKeyFile.replace(File.join(dir, REF_FILE), paired.key.to_json)
    end

    # Connect, for an add (ONECODE): checks home against a host key already
    # pinned, reads its root and notebook with `code`, then reuses the
    # pairing this phone keeps for that notebook, or hands back the home to
    # check (`.pair_send`). Home's host key is pinned here only when there
    # is no word to check; otherwise once the word matches (REVIEW 2611 N1).
    # The pick and the pull follow with the same code; home's token for
    # the request lasts 2 minutes (`PairRequests::LIFETIME`).
    #
    # `dir` is the directory the add pulls into. When it already holds a
    # notebook that came from another home, that is reported in
    # `elsewhere` and no pair request is sent to this one.
    #
    # A computer that does not answer on the channel has not updated: the
    # answer is `stop`, `ADD_NEEDS_UPDATE` with its address, and it was sent
    # nothing (plan 2622, CH7). Behind a web server such a computer is known
    # only by its `/host`. Met for the first time it is answered with `stop`
    # too: `UPDATE_TO_JOIN` when this phone keeps a pairing for the notebook
    # it serves, which GET /pair says, `ADD_NEEDS_UPDATE` otherwise. At one
    # pinned before, a phone with a key asks for no word and the add goes on
    # unpaired, with Pair's sentence as its `problem` (Q3). At a home that
    # has not signed its key it does the same, with
    # `Serve::Client::PAIR_NOT_SIGNED` (plan 2622, CH6).
    def self.connect(base_url : String, code : String, store : String, signer : Identity::Signs?,
                     dir : String? = nil, *, expect : String? = nil, notebook_hint : String? = nil) : Connected
      identity = begin
        reach(base_url) { Serve::Client.authenticate(base_url, code, expect, pin: false, notebook_hint: notebook_hint) }[0]
      rescue ex : Serve::Client::OlderHome
        # Nothing was asked of it, so all that is known is its address.
        return Connected.new(nil, nil, "", nil, nil, nil, stop: older_sentence(ex.computer, ADD_NEEDS_UPDATE))
      end
      older = older_met_first(base_url, identity, code)
      home = begin
        reach(base_url) { Serve::Client.pair_home(base_url, code, met: identity) }
      rescue ex : Serve::Client::Refused
        # A notebook the router serves cannot pair until ROUTER-3 (409), and
        # a home with identity off never can. The add goes on unpaired.
        raise ex unless ex.status == 409
        return add_stopped(nil, identity, older, ADD_NEEDS_UPDATE) if older
        Serve::Client.pin_met!(base_url, identity.fingerprint)
        return Connected.new(nil, nil, identity.fingerprint, nil, nil, ex.detail)
      end
      kept = pairing(store, Key.new(home.fingerprint, home.notebook))
      return add_stopped(home, identity, older, kept ? UPDATE_TO_JOIN : ADD_NEEDS_UPDATE) if older
      if dir && (was = bound_home(dir, store)) && was.fingerprint != home.fingerprint
        Serve::Client.pin_met!(base_url, identity.fingerprint)
        return Connected.new(home.root, home.notebook, identity.fingerprint, nil, nil, nil, was)
      end
      problem = nil
      kept, problem = join(store, kept, base_url, identity) if kept
      checking = if kept || signer.nil? || !home.checks?
                   nil
                 elsif identity.public_key.nil?
                   problem = older_sentence(computer_name(base_url, identity), Serve::Client::PAIR_NEEDS_UPDATE)
                   nil
                 elsif home.statement.nil? # rule:addneedsstatement
                   problem = Serve::Client::HomeNotSigned.new(home.name, Serve::Client::PAIR_NOT_SIGNED).message
                   nil
                 else
                   PairChecking.new(home, identity.fingerprint, base_url, identity.public_key)
                 end
      Serve::Client.pin_met!(base_url, identity.fingerprint) unless checking
      Connected.new(home.root, home.notebook, identity.fingerprint, kept, checking, problem)
    end

    # The computer at `base_url`, by name, when `identity` is a first
    # meeting by `code` with one whose `/host` offers no new key
    # (`Serve::Client.refuse_first_meeting!`); nil otherwise.
    private def self.older_met_first(base_url : String, identity : Serve::Client::Identity, code : String) : String?
      Serve::Client.refuse_first_meeting!(base_url, identity, code, Serve::KnownHosts.path)
      nil
    rescue ex : Serve::Client::OlderHome
      ex.computer
    end

    # An add stopped at `computer`, which has not updated, in `sentence`:
    # nothing kept, checked or pinned.
    private def self.add_stopped(home : Serve::Client::PairHome?, identity : Serve::Client::Identity,
                                 computer : String, sentence : String) : Connected
      Connected.new(home.try(&.root), home.try(&.notebook), identity.fingerprint, nil, nil, nil,
        stop: older_sentence(computer, sentence))
    end

    # `sentence` with `computer`'s name in it, cleaned as other shown
    # names are (`Serve::Client::OlderHome`).
    private def self.older_sentence(computer : String, sentence : String) : String
      Serve::Client::OlderHome.new(computer, sentence).message.to_s
    end

    private def self.computer_name(base_url : String, identity : Serve::Client::Identity) : String
      identity.name || Serve::KnownHosts.host_of(base_url) || base_url
    end

    # `kept`, with the computer that answered at `base_url` added when it is
    # another computer under the same root: its `/host` offered a new key
    # and carried a statement by `kept`'s root for that key. Otherwise
    # `kept` as it was, with `UPDATE_TO_JOIN` when it offered no new key
    # and `NOT_SIGNED` otherwise, and a sync at that address has no
    # credential.
    private def self.join(store : String, kept : Paired, base_url : String,
                          identity : Serve::Client::Identity) : {Paired, String?}
      return {kept, nil.as(String?)} if kept.hosts.any?(&.keeps?(identity))
      computer = identity.name || URI.parse(base_url).host || base_url
      older = {kept, update_to_join(computer).as(String?)}
      public_key = identity.public_key || return older
      not_joined = {kept, not_signed(computer, kept.home_name).as(String?)}
      statement = identity.statement || return not_joined
      root = kept.home_root
      return not_joined unless Serve::HostStatement.verify?(root, public_key, statement)
      joined = kept.with_hosts(kept.hosts + [PairedHost.new(identity.fingerprint, base_url,
        Serve::HostKeyPair.fingerprint_of(public_key), root.fingerprint, statement.made_at)])
      keep!(store, joined)
      {joined, nil.as(String?)}
    end

    # Meets home at `base_url` for today's `code` (k3's Pair, from a sync
    # or This phone): home is checked against a host key already pinned,
    # then its root is read. Its host key is pinned once the word matches
    # (`.pair_send`), or here when it shows no word to check. Nothing is
    # sent to it until `.pair_send`. A computer whose `/host` offers no new
    # key has not updated, so it is asked nothing, pinned or not:
    # `Serve::Client::OlderHome` with Pair's sentence (plan 2622, HK6c,
    # F5b). One that has not signed its key stops before the word is asked
    # for, with nothing pinned (`Serve::Client::HomeNotSigned`).
    def self.pair_meet(base_url : String, code : String, *, expect : String? = nil,
                       notebook_hint : String? = nil) : PairChecking
      identity, _ = reach(base_url) do
        in_phone_words(Serve::Client::PAIR_NEEDS_UPDATE) do
          Serve::Client.authenticate(base_url, code, expect, pin: false, notebook_hint: notebook_hint)
        end
      end
      Serve::Client.require_offered_key!(base_url, identity)
      home = reach(base_url) { Serve::Client.pair_home(base_url, code, met: identity) }
      Serve::Client.require_signed_key!(home) if home.checks?
      Serve::Client.pin_met!(base_url, identity.fingerprint) unless home.checks?
      PairChecking.new(home, identity.fingerprint, base_url, identity.public_key)
    end

    # Asks the home in `checking` to pair with `signer`'s root, once
    # `typed` is the word of home's a person was asked for: home's statement,
    # when it sent one, is checked against the host key `/host` proved (plan
    # 2622, HK2), home's host key is compared with any pin kept for the
    # address, then this phone's half is signed and sent, and home's host key
    # is pinned once the request went. Nil, and nothing pinned, signed or
    # sent, for any other word; `Serve::Client::StatementRefused`, and
    # nothing pinned, signed or sent, for a statement that does not name that
    # key. A request that does not go pins nothing (plan 2622, HK6c, Q2).
    # Nothing is paired until home accepts and `.pair_poll` reads it.
    def self.pair_send(checking : PairChecking, typed : String, signer : Identity::Signs) : PairAsking?
      checked = checking.home.confirm(typed) || return nil
      Serve::Client.check_statement!(checking.home, checking.host_public_key)
      Serve::Client.pin_met!(checking.address, checking.host_fingerprint, pin: false)
      ticket = reach(checking.address) { Serve::Client.pair_request(checking.address, signer, checked, checking.host_public_key) }
      Serve::Client.pin_met!(checking.address, checking.host_fingerprint)
      PairAsking.new(ticket, checking.host_fingerprint, checking.address)
    end

    # What `.pair_poll` answers when home accepted, but the statement in its
    # answer does not name the host key that answered, or is older than the
    # one GET /pair sent (plan 2622, HK6c, F5c).
    POLL_NOT_SIGNED = "not-signed"

    # One poll of `asking` (k4): "waiting", "refused" or "accepted". On
    # accepted, home's half has been checked as home's signature for this
    # phone (`Client.pair_poll`); the record is written to the store under
    # the notebook home named, and the notebook in `dir` uses it.
    # `POLL_NOT_SIGNED` when home's statement does not check, and nothing
    # is written.
    def self.pair_poll(store : String, dir : String, asking : PairAsking, signer : Identity::Signs) : String
      answer = begin
        reach(asking.address) { Serve::Client.pair_poll(asking.address, asking.ticket, signer.root.fingerprint) }
      rescue Serve::Client::StatementRefused
        return POLL_NOT_SIGNED
      end
      if answer.status == "accepted"
        home = asking.ticket.home
        check_bindable!(dir, home.fingerprint, home.name, store)
        paired = Paired.new(home.fingerprint, home.name, home.public_key, asking.host_fingerprint,
          asking.address, Time.utc, asking.ticket.notebook)
        # The accepted poll's statement, checked, names home's new key:
        # the record keeps it under home's root.
        if (key = asking.ticket.host_public_key) && (statement = answer.statement)
          paired = paired.with_hosts([PairedHost.new(asking.host_fingerprint, asking.address,
            Serve::HostKeyPair.fingerprint_of(key), home.fingerprint, statement.made_at)])
        end
        keep!(store, paired)
        bind!(dir, paired, store)
      end
      answer.status
    end

    # REVIEW 1744 (Paul, 2026-11-24): the phone changes a paired notebook's
    # home address. `Same` when the home at the new address is the one this
    # notebook is paired with; `Other` when it is not; `Stopped` when the
    # new address answers that this phone is stopped (REVIEW 2567, Paul,
    # 2026-12-13).
    enum AddressMove
      Same
      Other
      Stopped
    end

    # Asks the home at `new_url` one signed `GET /host`, the request a
    # sync starts with, and reads nothing else, sends nothing and pulls
    # nothing. The same home (the host key this notebook pinned, naming the
    # notebook this pairing is for) keeps the pairing: the record's
    # address, and nothing else in it, is replaced, so the next sync signs
    # for the new address with the same key and needs no Accept. Another
    # home or another notebook, or home answering 401 for this key (which
    # cannot say which of those it is, as banner c7 says), is `Other` and
    # saves nothing. 403 stopped is `Stopped` and saves nothing either: the
    # person starts this phone on home and changes the address again.
    # Home on an older burl, or with a key its owner has not signed, stops
    # a sync, so it stops this too, with the sentence for it and nothing saved.
    # A home that got a new key its root signed for as well as a new address
    # stops with `KEY_CHANGED`: the person pairs again.
    # Nobody answering raises `Serve::Client::Unreachable`
    # and saves nothing. A notebook that is not paired has nothing to sign
    # with, and is refused.
    def self.move_address(dir : String, store : String, new_url : String, signer : Identity::Signs) : AddressMove
      paired = paired(dir, store) || raise Refused.new("this notebook is not paired, so there is nothing to sign with")
      credential = Serve::Client::Signed.new(signer, paired.host_fingerprint, paired.home_name)
      stopped = false
      identity = begin
        reach(new_url) { Serve::Client.identify(new_url, credential) }
      rescue Serve::Client::Stopped
        # 403 stopped: the record keeps the address it has, and the sheet
        # says so (REVIEW 2567). Once home starts this phone again, the
        # same call takes the new address.
        stopped = true
        nil
      rescue Serve::Client::Refused
        return AddressMove::Other
      rescue Serve::Client::HomeNeedsUpdate
        raise Serve::Client::OlderHome.new(paired.home_name, Serve::Client::MOVE_NEEDS_UPDATE)
      end
      return AddressMove::Stopped if stopped
      return AddressMove::Other unless identity && identity.notebook == paired.notebook
      kept = paired.hosts.find { |host| host.host_fingerprint == paired.host_fingerprint } || return AddressMove::Other
      return AddressMove::Other unless kept.keeps?(identity) || signed_by_home?(paired, kept, new_url, identity)
      identity = identity.copy_with(fingerprint: kept.host_fingerprint)
      meeting = new_key_meeting(store, paired, kept, identity) || return AddressMove::Other
      # rule:movefollows -- an address is saved only where the next sync goes on.
      raise Serve::Client::OlderHome.new(paired.home_name, Serve::Client::MOVE_NEEDS_UPDATE) unless identity.public_key
      raise Serve::Client::HomeNotSigned.new(paired.home_name, Serve::Client::MOVE_NOT_SIGNED) unless meeting.new_key?
      # Read again: a later new key home's root signed for is kept by now.
      paired = pairing(store, paired.key) || paired
      keep!(store, paired.with_hosts(paired.hosts.map do |host|
        next host unless host.host_fingerprint == identity.fingerprint
        PairedHost.new(host.host_fingerprint, new_url, host.new_fingerprint, host.root, host.made_at)
      end))
      AddressMove::Same
    end

    # Whether the computer at a new address, which answered under a key the
    # record does not hold, is home on a statement by home's root.
    #
    # Where the record holds a new key, it never is: every computer under
    # that root has such a statement, so it does not say which one this is.
    # That raises, and a person who meant it pairs again. False there when
    # another computer in the record holds the key that answered.
    #
    # Where it holds none, it is, as in a sync at an unchanged address: the
    # record names home by an old key, which no updated computer sends, and
    # has nothing else to know it by. Only for a record of one computer that
    # says which notebook it is for, and not behind a web server, which could
    # write that notebook's id itself. The owner's other computer with the
    # same notebook is then taken for home, at an address a person typed.
    private def self.signed_by_home?(paired : Paired, kept : PairedHost, new_url : String, identity : Serve::Client::Identity) : Bool
      return false if paired.hosts.any? { |host| host != kept && host.keeps?(identity) }
      unmet = kept.held.nil? && !kept.host_fingerprint.starts_with?(Serve::HostKeyPair::FINGERPRINT_PREFIX)
      may_move = paired.hosts.size == 1 && !paired.notebook.nil? && !Serve::Client.https?(new_url)
      if unmet && may_move && identity.key.nil? && identity.statement.nil?
        # Home as it answers until its owner signs, or any other computer
        # that sends no statement: a sentence, not a match.
        raise Serve::Client::HomeNotSigned.new(paired.home_name, Serve::Client::MOVE_NOT_SIGNED) # rule:movednotsigned
      end
      seen = Serve::KnownHostKeys.recognized(identity, kept.host_fingerprint, kept.held, [paired.home_root])
      return false unless seen.fingerprint == kept.host_fingerprint
      raise Serve::KnownHosts::Mismatch.new(key_changed(paired.home_name)) unless unmet # rule:movedkey
      may_move                                                                          # rule:movedunmet
    end

    # The credential a paired notebook syncs with at `base_url`: `signer`,
    # over the host key pinned for the computer at that address, sent to
    # that address only, with the record that keeps its new key. No code.
    # Refused when the notebook in `dir` is not paired, or not with a
    # computer at that address, so it never signs for a home that has not
    # accepted it.
    def self.credential(dir : String, store : String, signer : Identity::Signs, base_url : String) : Serve::Client::Signed
      paired = paired(dir, store) || raise Refused.new("this phone is not paired with home yet")
      host = paired.host_at(base_url) || raise Refused.new("this phone is not paired with home yet")
      Serve::Client::Signed.new(signer, host.host_fingerprint, paired.home_name, address: host.address,
        pairing: RecordPins.new(store, paired.key))
    end

    # Where a pairing record keeps the new key of each computer it syncs
    # with (`Serve::Client::Pairing`). A computer with none kept learns one
    # only on a statement by home's root; one with a key kept moves only on
    # a statement by that root made later, and otherwise stops as a
    # changed key. `kept_address`, when given, is the address the record keeps
    # the computer under, for one asked at another.
    class RecordPins < Serve::Client::Pairing
      def initialize(@store : String, @key : Key, @kept_address : String? = nil)
      end

      def met?(base_url : String) : Bool
        !!kept_fingerprint(base_url)
      end

      def kept_fingerprint(base_url : String) : String?
        PhoneEngine.pairing(@store, @key).try(&.host_at(@kept_address || base_url)).try(&.new_fingerprint)
      end

      def recognized(base_url : String, identity : Serve::Client::Identity) : Serve::Client::Identity
        paired = PhoneEngine.pairing(@store, @key) || return identity
        host = paired.host_at(@kept_address || base_url) || return identity
        Serve::KnownHostKeys.recognized(identity, host.host_fingerprint, host.held, [paired.home_root])
      end

      def meet!(base_url : String, identity : Serve::Client::Identity) : Serve::KnownHostKeys::Meeting
        paired = PhoneEngine.pairing(@store, @key) || return Serve::KnownHostKeys::Meeting::NoNewKey
        host = paired.host_at(@kept_address || base_url) || return Serve::KnownHostKeys::Meeting::NoNewKey
        return Serve::KnownHostKeys::Meeting::NoNewKey unless host.host_fingerprint == identity.fingerprint
        public_key = identity.public_key || return Serve::KnownHostKeys::Meeting::NoNewKey
        offered = Serve::HostKeyPair.fingerprint_of(public_key)
        root = paired.home_root
        statement = identity.statement
        signed = statement && Serve::HostStatement.verify?(root, public_key, statement) ? statement : nil
        kept = host.new_fingerprint
        # Behind a web server nothing is kept, and a kept key that differs stops.
        web_server = Serve::Client.https?(base_url)
        if kept.nil?
          return Serve::KnownHostKeys::Meeting::OldKeyOnly unless signed
          replace!(paired, host, PairedHost.new(host.host_fingerprint, host.address, offered, root.fingerprint, signed.made_at)) unless web_server
          return Serve::KnownHostKeys::Meeting::Learned
        end
        same_root = host.root == root.fingerprint
        if kept == offered
          return Serve::KnownHostKeys::Meeting::OldKeyOnly unless same_root || signed # rule:recordroot
          if signed && !web_server && (!same_root || signed.made_at > (host.made_at || 0_i64))
            replace!(paired, host, PairedHost.new(host.host_fingerprint, host.address, kept, root.fingerprint, signed.made_at))
          end
          return Serve::KnownHostKeys::Meeting::Matched
        end
        if !web_server && same_root && signed && signed.made_at > (host.made_at || 0_i64) # rule:laterrecord
          replace!(paired, host, PairedHost.new(host.host_fingerprint, host.address, offered, host.root, signed.made_at))
          return Serve::KnownHostKeys::Meeting::Moved
        end
        raise Serve::KnownHosts::Mismatch.new(PhoneEngine.key_changed(paired.home_name))
      end

      private def replace!(paired : Paired, was : PairedHost, now : PairedHost) : Nil
        PhoneEngine.keep_record!(@store, paired.with_hosts(paired.hosts.map { |host| host == was ? now : host }))
      end
    end

    # Keeps `paired` in the store, over any record with its key.
    # `before_rename` is `HostKeyFile.replace`'s, for the specs.
    def self.keep_record!(store : String, paired : Paired, before_rename : Proc(Nil)? = nil) : Nil
      keep!(store, paired, before_rename)
    end

    # A record is whole or is the one before it, also when the phone loses
    # power partway: nothing else on the phone says what it is paired with.
    private def self.keep!(store : String, paired : Paired, before_rename : Proc(Nil)? = nil) : Nil
      dir = File.join(store, PAIRINGS_DIR)
      Dir.mkdir_p(dir)
      Serve::HostKeyFile.replace(File.join(dir, paired.key.file_name), paired.to_json, before_rename)
    end

    # A record from before LINK-A: the whole record in the notebook's own
    # directory. It names no notebook, so it is a v1 pairing.
    private def self.adopt_legacy!(dir : String, store : String) : Nil
      legacy = File.join(dir, LEGACY_FILE)
      return unless File.exists?(legacy)
      begin
        paired = Paired.from_json(File.read(legacy))
        keep!(store, paired) unless pairing(store, paired.key)
        bind!(dir, paired, store)
      rescue Refused
        # The notebook already names another home: that reference stands.
      rescue JSON::ParseException | JSON::SerializableError
        # Not a record this app wrote: it reads as unpaired, as it did.
      end
      File.delete(legacy)
    end
  end
end
