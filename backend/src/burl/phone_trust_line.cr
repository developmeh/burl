require "./identity_trust_changes"
require "./phone_engine"

module Burl
  # Whose trust level a sync changed in a phone's copy (REVIEW 3088). The
  # levels are read as the key of the computer the notebook is paired
  # with, which the phone holds from the pairing: once in the copy the
  # sync found, once in the copy it left. The difference is what
  # `Synced#trust` says, for that sync alone; nothing is kept.
  #
  # It decides nothing: the phone reads no level anywhere else.
  class PhoneEngine
    # The levels `home` reads in `db` now, nil when they cannot be read.
    def self.trust_levels(db : Database, home : String) : Array(Identity::TrustChanges::Kept)?
      db.db.using_connection { |conn| Identity::TrustChanges.standing(conn, home) }
    rescue
      nil
    end

    # Each level `home` reads differently in `db` now than `was` holds, by
    # name. Nil when `was` is nil or the levels cannot be read.
    def self.trust_changes(db : Database, home : String,
                           was : Array(Identity::TrustChanges::Kept)?) : Array(Identity::TrustChanges::Change)?
      held = was || return nil
      db.db.using_connection { |conn| Identity::TrustChanges.since(conn, home, held) }
    rescue
      nil
    end
  end
end
