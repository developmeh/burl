require "./known_hosts"
require "./known_host_keys"

module Burl
  module Serve
    module Client
      # Where a pairing keeps the new key of the computer at an address, and
      # how it meets one (`PhoneEngine::RecordPins`).
      abstract class Pairing
        # Whether a new key is kept for the computer at `base_url`.
        abstract def met?(base_url : String) : Bool

        # What `identity` does to what is kept for `base_url`: the same
        # rules as `KnownHostKeys.meet!`.
        abstract def meet!(base_url : String, identity : Identity) : KnownHostKeys::Meeting
      end

      # A paired asker at a home that offers no new key, where it has not
      # met one: `SYNC_NEEDS_UPDATE`.
      class HomeNeedsUpdate < Error; end

      # A paired asker whose home's key is ended in its notebook: `KEY_ENDED`.
      class KeyEnded < Error; end

      KEY_ENDED         = "<home>'s key was ended in this notebook. Sync is stopped; pair again with a new key."
      SYNC_NEEDS_UPDATE = "Update burl on <home>, then sync again. Nothing was sent or fetched."
      NEW_KEY_LINE      = "<home> has a new key, kept now."

      def self.key_ended(home : String) : String
        KEY_ENDED.sub("<home>", home)
      end

      def self.sync_needs_update(home : String) : String
        SYNC_NEEDS_UPDATE.sub("<home>", home)
      end

      def self.new_key_line(home : String) : String
        NEW_KEY_LINE.sub("<home>", home)
      end

      # `identity`, which matched its pin, with what meeting its new key did:
      # a `Signed` caller at a home offering none stops (`.require_new_key!`),
      # and the key is met through the credential's `pairing` or, without
      # one, `KnownHostKeys` under `roots`.
      def self.meet_new_key!(base_url : String, identity : Identity, code : Credential, roots : Array(Burl::Identity::Root),
                             known : String, keys : String) : Identity
        require_new_key!(base_url, identity, code, known, keys)
        pairing = code.as?(Signed).try(&.pairing)
        meeting = pairing ? pairing.meet!(base_url, identity) : KnownHostKeys.meet!(base_url, identity, roots, known, keys)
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
