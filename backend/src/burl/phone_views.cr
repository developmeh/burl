require "./phone_engine"

module Burl
  # What the Android app's own screens read from the copy (plan 1507,
  # SLICE DROID-SCREENS): the chip's age, the tree drawer, and resolving a
  # burl link. Read-only. Kept apart from `phone_engine.cr`, whose sync and
  # pull belong to DROID-QUEUE, so the two slices' changes do not meet.
  class PhoneEngine
    # The fork this copy is, and when home made it.
    record Held, copy_id : String, pulled_at : Time

    # When home made the fork this copy is, read off the copy's own
    # `published_copies` row (`Fork` stamps it in the fork, `is_copy = 1`,
    # at home's clock). It is the copy's age because a sync replaces the
    # whole file with a fresh fork, which carries a fresh row. Nil when the
    # copy is not a fork: one put on the phone by hand.
    def held : Held?
      row = @db.db.query_one?(
        "SELECT copy_id, created_at FROM published_copies WHERE is_copy = 1 LIMIT 1",
        as: {String, String})
      return nil unless row
      Held.new(row[0], Time.parse_rfc3339(row[1]))
    end
  end
end
