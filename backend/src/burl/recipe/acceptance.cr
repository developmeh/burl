require "digest/sha256"
require "../device_id"
require "../write_transaction"

module Burl
  module Recipe
    # Whether this machine has accepted a recipe's text to run (Paul,
    # 2026-10-11: "Yes, per machine, as guidance is"; an unaccepted
    # recipe "lints and can be read, but it neither runs nor appears in
    # the calendar"). Preview needs no acceptance: it writes nothing.
    #
    # What is accepted is the text with each [[link]] resolved to the
    # note it names, so a rename that only rewrites a recipe's links
    # keeps it accepted (Paul, 2026-10-15: "Stays accepted, for link-only
    # rewrites"), and any other edit does not. Verbs a recipe calls are
    # slice 4's to fold in (transitive acceptance).
    class Acceptance
      def initialize(@db : Merkle::Session, @notes : Notes, @device_id : String = DeviceId.current)
      end

      # The hash `body` is accepted under: SHA-256 over the text with
      # every link written as the stable id of the note it resolves to,
      # or its own text when it resolves to nothing.
      def hash_of(body : String) : String
        resolved = String.build do |io|
          at = 0
          WikiLinks.extract(body).each do |ref|
            io << body[at...ref.start]
            stable = @notes.resolve_ref(ref).try { |id| @notes.find(id).try(&.stable_id) }
            io << (stable ? "[[##{stable}]]" : body[ref.start, ref.size])
            at = ref.start + ref.size
          end
          io << body[at..]
        end
        Digest::SHA256.hexdigest(resolved)
      end

      def accepted?(note_id : Int64) : Bool
        note = @notes.find(note_id) || return false
        stored = @db.query_one?(<<-SQL, note.stable_id, @device_id, as: Bytes)
          SELECT recipe_hash FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?
          SQL
        !stored.nil? && Merkle.hex(stored) == hash_of(note.body)
      end

      # Accepts the note's text as it is now, on this machine.
      def accept!(note_id : Int64) : Nil
        note = @notes.find(note_id) || return
        WriteTransaction.open(@db) do |conn|
          conn.exec(<<-SQL, note.stable_id, @device_id, Merkle.bin(hash_of(note.body)))
            INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash)
            VALUES (?, ?, ?)
            ON CONFLICT(note_stable_id, device)
              DO UPDATE SET recipe_hash = excluded.recipe_hash,
                            accepted_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
            SQL
        end
      end
    end
  end
end
