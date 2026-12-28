require "./known_hosts"
require "./known_host_keys"

module Burl
  module Serve
    module Client
      struct Identity
        # The fingerprint of the new key `/host` offered, or nil when it
        # offered none.
        def new_fingerprint : String?
          public_key.try { |offered| HostKeyPair.fingerprint_of(offered) }
        end

        # The fingerprint to show for this host: its new key's when it
        # offered one, else its old key's (plan 2622, HK6d). The pin and a
        # paired credential still compare `fingerprint`.
        def shown_fingerprint : String
          new_fingerprint || fingerprint
        end
      end

      # Where a pairing keeps the new key of the computer at an address, and
      # how it meets one (`PhoneEngine::RecordPins`).
      abstract class Pairing
        # Whether a new key is kept for the computer at `base_url`.
        abstract def met?(base_url : String) : Bool

        # The fingerprint of that new key, or nil.
        abstract def kept_fingerprint(base_url : String) : String?

        # What `identity` does to what is kept for `base_url`: the same
        # rules as `KnownHostKeys.meet!`.
        abstract def meet!(base_url : String, identity : Identity) : KnownHostKeys::Meeting

        # `KnownHostKeys.recognized` for what is kept for `base_url`.
        abstract def recognized(base_url : String, identity : Identity) : Identity
      end

      # `identity` under the fingerprint this side pinned the computer at
      # `base_url` by, when it is that computer: by the credential's
      # `pairing`, or without one by the lines in `known` and `keys`.
      private def self.recognized(base_url : String, identity : Identity, code : Credential,
                                  roots : Array(Burl::Identity::Root), known : String, keys : String) : Identity
        pairing = code.as?(Signed).try(&.pairing)
        return pairing.recognized(base_url, identity) if pairing
        KnownHostKeys.recognized_at(base_url, identity, roots, known, keys)
      end

      # A paired asker at a home that offers no new key, where it has not
      # met one: `SYNC_NEEDS_UPDATE`.
      class HomeNeedsUpdate < Error; end

      # A home that has not signed its new key, met by a paired asker
      # (`.meet_new_key!`) or by Pair (`.require_signed_key!`). Nothing was
      # sent beyond `/host` and `/pair`, and nothing was fetched or kept.
      class HomeNotSigned < Error
        getter home : String

        def initialize(@home : String, sentence : String = SYNC_NOT_SIGNED)
          super(sentence.gsub("<home>", Burl::Identity::Link.display_name(@home)))
        end
      end

      # A paired asker whose home's key is ended in its notebook: `KEY_ENDED`.
      class KeyEnded < Error; end

      KEY_ENDED         = "<home>'s key was ended in this notebook. Sync is stopped; pair again with a new key."
      SYNC_NEEDS_UPDATE = "Update burl on <home>, then sync again. Nothing was sent or fetched."
      NEW_KEY_LINE      = "<home> has a new key, kept now."

      # Paul's sentence for a home that has not signed its key (plan 2622,
      # CH6; REVIEW 2851, question 2), and the same one for a pairing.
      SYNC_NOT_SIGNED = "<home> has not signed its key. Sign its key on <home>, then sync again. Nothing was sent or fetched."
      PAIR_NOT_SIGNED = "<home> has not signed its key. Sign its key on <home>, then pair again."
      MOVE_NOT_SIGNED = "<home> has not signed its key. Sign its key on <home>, then change the address again."

      def self.key_ended(home : String) : String
        KEY_ENDED.sub("<home>", home)
      end

      def self.sync_needs_update(home : String) : String
        SYNC_NEEDS_UPDATE.sub("<home>", home)
      end

      def self.new_key_line(home : String) : String
        NEW_KEY_LINE.sub("<home>", home)
      end

      # Paul's sentences for a computer whose `/host` offers no new key
      # (plan 2622, HK6a: question 2 for a pull, question 4 for a send and
      # a pairing).
      PULL_NEEDS_UPDATE = "Update burl on <computer>, then pull again."
      SEND_NEEDS_UPDATE = "Update burl on <computer>, then send again."
      PAIR_NEEDS_UPDATE = "Update burl on <home>, then pair again."
      MOVE_NEEDS_UPDATE = "Update burl on <home>, then change the address again."
      # A send of a copy with files by name alone, to a host that does not
      # say `Host::KEEPS_FILES_HEADER`.
      SEND_OLDER_RECEIVER = "The other computer runs an older burl and could lose files " \
                            "moved or renamed in this copy. Update it first."

      # A computer that offers no new key, met where it may not be: by a
      # code or a link for the first time (`.refuse_first_meeting!`), or by
      # Pair (`.require_offered_key!`). `computer` is its name, or its
      # address when it gives none. Nothing was pinned or sent.
      class OlderHome < Error
        getter computer : String

        def initialize(@computer : String, sentence : String = PULL_NEEDS_UPDATE)
          shown = Burl::Identity::Link.display_name(@computer)
          super(sentence.sub(/<computer>|<home>/) { shown })
        end
      end

      # A caller with a code or a link, meeting for the first time a
      # computer whose `/host` offers no new key, stops before anything is
      # pinned (Paul, question 2). One that pinned that address before goes
      # on as before, until the old key ends (R1). A `Signed` caller is
      # `.require_new_key!`'s.
      def self.refuse_first_meeting!(base_url : String, identity : Identity, code : Credential, known : String) : Nil
        return if code.is_a?(Signed) || identity.public_key
        host = KnownHosts.host_of(base_url)
        return if host && KnownHosts.fingerprint_for(host, known)
        raise OlderHome.new(computer_name(base_url, identity))
      end

      # The pin check `.authenticate` makes, once a first meeting that must
      # stop has stopped (`.refuse_first_meeting!`). With `pin` false
      # nothing is pinned here, and the caller decides. A pairing's record
      # may name its host by an old key while the pin at the address is the
      # new one: a pin that is the key the handshake proved matches.
      private def self.check_pin!(base_url : String, identity : Identity, code : Credential, known : String,
                                  keys : String, pin : Bool) : KnownHosts::Verdict
        refuse_first_meeting!(base_url, identity, code, known) if pin
        shown = changed_new_keys(base_url, identity, known, keys)
        unless code.is_a?(Signed) # rule:signedstops
          return pin_met!(base_url, identity.fingerprint, pin: pin, known: known, keys: keys, shown: shown)
        end
        return KnownHosts::Verdict::Matched if pinned_as_proved?(base_url, identity, known) # rule:pinproved
        KnownHosts.check!(base_url, identity.fingerprint, known, pin: pin && !https?(base_url), shown: shown)
      end

      # Whether the pin at `base_url` is the new key the handshake proved.
      # Behind a web server no handshake proves one.
      private def self.pinned_as_proved?(base_url : String, identity : Identity, known : String) : Bool
        return false if https?(base_url)
        host = KnownHosts.host_of(base_url) || return false
        pinned = KnownHosts.fingerprint_for(host, known) || return false
        pinned == identity.new_fingerprint
      end

      # Pins the host a person typed a code for, or opened an import link of,
      # by `fingerprint`, or compares it with its pin, as `KnownHosts.check!`
      # does. With only an old key pinned there, a host that sends none is
      # met again as at first (Paul, question 5): its new key replaces the
      # pin and the answer is `Matched`, so what a person reads is
      # `.new_key_line`. A host that sends an old key is compared by it, and
      # stops when it differs. The old pin is removed first, so if the new
      # one cannot be written the next meeting is a first one. Behind a web
      # server nothing is pinned, and a
      # host with only an old key pinned goes on.
      def self.pin_met!(base_url : String, fingerprint : String, *, pin : Bool = true, known : String = KnownHosts.path,
                        keys : String = KnownHostKeys.path, shown : {String, String}? = nil) : KnownHosts::Verdict
        pin &&= !https?(base_url)
        host = KnownHosts.host_of(base_url)
        unless host && met_again?(host, fingerprint, known, keys)
          return KnownHosts.check!(base_url, fingerprint, known, pin: pin, shown: shown)
        end
        return KnownHosts::Verdict::Unpinned unless pin
        KnownHosts.unpin!(host, known)
        KnownHosts.check!(base_url, fingerprint, known)
        KnownHosts::Verdict::Matched
      end

      # Whether only an old key is pinned for `host`, with no new one kept
      # beside it, and `fingerprint` is a new key's.
      private def self.met_again?(host : String, fingerprint : String, known : String, keys : String) : Bool
        return false unless fingerprint.starts_with?(HostKeyPair::FINGERPRINT_PREFIX)
        pinned = KnownHosts.fingerprint_for(host, known) || return false
        !pinned.starts_with?(HostKeyPair::FINGERPRINT_PREFIX) && KnownHostKeys.entry_for(host, known, keys).nil? # rule:oldpinonly
      end

      # The new key kept for the host at `base_url` and the other one
      # `identity` offers, as `{kept, offered}`: what a changed old key's
      # sentence names, because those are the fingerprints both screens
      # show (Paul, 2026-12-20). Nil when either side has no new key, or
      # when the two are the same key.
      private def self.changed_new_keys(base_url : String, identity : Identity, known : String,
                                        keys : String) : {String, String}?
        offered = identity.new_fingerprint || return nil
        host = KnownHosts.host_of(base_url) || return nil
        kept = KnownHostKeys.entry_for(host, known, keys).try(&.fingerprint) || return nil
        kept == offered ? nil : {kept, offered}
      end

      # Pair's stop: a computer whose `/host` offers no new key has not
      # updated, so nothing is asked of it, pinned or not (question 4).
      def self.require_offered_key!(base_url : String, identity : Identity) : Nil
        return if identity.public_key
        raise OlderHome.new(computer_name(base_url, identity), PAIR_NEEDS_UPDATE)
      end

      # Pair's stop at a home that sent no statement for its key: its
      # owner signs it there first (plan 2622, CH6). One that does not name
      # the key is `.check_statement!`'s.
      def self.require_signed_key!(home : PairHome) : Nil
        raise HomeNotSigned.new(home.name, PAIR_NOT_SIGNED) unless home.statement # rule:pairneedsstatement
      end

      private def self.computer_name(base_url : String, identity : Identity) : String
        identity.name || KnownHosts.host_of(base_url) || base_url
      end

      # `identity`, which matched its pin, with what meeting its new key did:
      # a `Signed` caller at a home offering none stops (`.require_new_key!`),
      # and the key is met through the credential's `pairing` or, without
      # one, `KnownHostKeys` under `roots`. A `Signed` caller also stops,
      # with nothing kept, at a home whose new key no trusted root signed for,
      # now or when it was kept (`HomeNotSigned`; plan 2622, CH6).
      def self.meet_new_key!(base_url : String, identity : Identity, code : Credential, roots : Array(Burl::Identity::Root),
                             known : String, keys : String) : Identity
        require_new_key!(base_url, identity, code, known, keys)
        pairing = code.as?(Signed).try(&.pairing)
        meeting = if pairing
                    pairing.meet!(base_url, identity)
                  else
                    KnownHostKeys.meet!(base_url, identity, roots, known, keys, signed_only: code.is_a?(Signed),
                      keep: !https?(base_url))
                  end
        if code.is_a?(Signed) && !meeting.new_key? # rule:syncneedsstatement
          raise HomeNotSigned.new(code.home_name || computer_name(base_url, identity))
        end
        identity.copy_with(meeting: meeting)
      end

      # A `Signed` caller at a home whose `/host` offers no new key: a
      # changed key when a new key was met at that address before, and
      # otherwise `HomeNeedsUpdate`. A code, or a home with a new key,
      # passes.
      def self.require_new_key!(base_url : String, identity : Identity, code : Credential,
                                known : String = KnownHosts.path, keys : String = KnownHostKeys.path) : Nil
        return unless code.is_a?(Signed)
        return if identity.public_key
        host = KnownHosts.host_of(base_url)
        met = if pairing = code.pairing
                pairing.met?(base_url)
              else
                !!(host && KnownHostKeys.entry_for(host, known, keys))
              end
        if met
          raise KnownHosts::Mismatch.new(
            "the host key for #{host || base_url} changed: a new key was kept, and none was offered. " \
            "Nothing was fetched. If this is not the machine you meant, stop; if it is, " \
            "remove the #{host || base_url} line from #{keys}")
        end
        raise HomeNeedsUpdate.new(sync_needs_update(code.home_name || identity.name || host || base_url))
      end
    end
  end
end
