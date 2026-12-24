module Burl
  # An id from outside is 32 hex characters.
  #
  # burl makes every id a note, a line or a remark has: 32 lowercase hex
  # characters (`Notes.new_stable_id`, `Blocks.new_stable_id`,
  # `Annotations.new_stable_id`). What another file or computer sends is held
  # to that shape before any of it becomes a row here: a merged or uploaded
  # file (`Import.refuse_outside_ids!`), a tree sent as objects
  # (`Import.source_from_tree`), a pull and a phone's sync
  # (`SyncExchange.rebuild!`, `.switch!`), a fetched file (`Client.unaccept!`,
  # `Client.fork`), and `burl_note_restore`'s payload.
  #
  # A write conflict a sync carries is left out when it names a note or a
  # line by an id of another shape.
  #
  # Not asked: older versions in the history that arrives, the write
  # conflicts a file brings in its own table, and the note and line ids in
  # the identity rows (`Identity::Rows.union!`).
  #
  # Only what arrives is asked. A notebook that already holds an id of
  # another shape opens and reads as before.
  module OutsideIds
    LENGTH = 32

    # How much of a note's title the sentence quotes.
    TITLE_LIMIT = 60

    def self.valid?(id : String) : Bool
      id.bytesize == LENGTH && id.each_byte.all? { |b| '0'.ord <= b <= '9'.ord || 'a'.ord <= b <= 'f'.ord }
    end

    # What the owner reads: which note, and what to do. The id itself is
    # never quoted.
    def self.sentence(title : String) : String
      shown = title.scrub
      shown = "#{shown[0, TITLE_LIMIT]}..." if shown.size > TITLE_LIMIT
      "The note #{shown.inspect} has an id that burl did not make, so nothing was brought in. " \
      "On the computer it came from: copy its text to a new note, delete the old one, empty Deleted, and try again."
    end
  end
end
