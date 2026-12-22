require "json"
require "./phone_engine"

module Burl
  # The pin of a home's address, kept while something on this phone uses it.
  class PhoneEngine
    # A notebook on this phone: its directory, and the address it pulls from.
    struct NotebookAt
      include JSON::Serializable

      getter dir : String
      getter address : String

      def initialize(@dir, @address)
      end
    end

    # Drops the pin of the host at `address` unless a pairing this phone still
    # keeps is there, or a notebook that pulls from there is held to its host by
    # the pin alone: one that names no pairing, or whose kept pairing has no
    # computer there. One whose pairing is forgotten holds no pin. Called when a
    # pairing is forgotten and when a notebook is removed, so the last one to
    # leave an address drops its pin.
    def self.release_pin!(store : String, address : String, notebooks : Array(NotebookAt)) : Nil
      host = Serve::KnownHosts.host_of(address) || return
      return if pairings(store).any?(&.hosts.any? { |kept| same_host?(kept.address, host) })
      return if notebooks.any? { |book| same_host?(book.address, host) && !pairing_forgotten?(book.dir, store) }
      Serve::KnownHosts.unpin!(host)
    end

    private def self.pairing_forgotten?(dir : String, store : String) : Bool
      paired(dir, store).nil? && !bound_home(dir).nil?
    end

    private def self.same_host?(address : String, host : String) : Bool
      other = Serve::KnownHosts.host_of(address) || return false
      Discovery::Lister::Recent.key(other) == Discovery::Lister::Recent.key(host)
    end
  end
end
