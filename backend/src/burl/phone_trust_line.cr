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

    # Each level `home`'s key reads differently in `db` now than `was`
    # holds, by name. Where a level fell because `home`'s own key is ended
    # in `db`, the row names that computer, as the pairing does: `removed,
    # lenovo's key ended`. Nil when `was` is nil or the levels cannot be
    # read.
    def self.trust_changes(db : Database, home : Identity::Root,
                           was : Array(Identity::TrustChanges::Kept)?) : Array(Identity::TrustChanges::Change)?
      held = was || return nil
      db.db.using_connection do |conn|
        changes = Identity::TrustChanges.since(conn, home.fingerprint, held)
        next changes unless Identity::Link.revoked?(conn, home.fingerprint)
        whose = "#{Identity::Link.display_name(home.name)}'s"
        changes.map do |change|
          change.ended && !Identity::Link.revoked?(conn, change.subject) ? change.copy_with(ended: whose) : change
        end
      end
    rescue
      nil
    end
  end
end
