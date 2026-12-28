require "./to_accept"
require "./accept_signature"
require "./write_transaction"

module Burl
  module ToAccept
    # What one row of the list showed a person, by which its text is known
    # again at the press. A guidance text is its hash and the note's highest
    # counter among the signed writes, which is where a press is placed. A
    # recipe is its own hash and the hash of every verb note it reaches.
    record Shown, kind : Kind, note : Int64, hash : String, top : Int64 = 0_i64,
      reach : Hash(String, String) = {} of String => String

    # What a press did: the notes it accepted, and the ones it left because
    # they no longer read as they were shown. Both in the order given.
    record Pressed, accepted : Array(Int64), left : Array(Int64)

    # The list's one press (REVIEW 3101): it accepts each text as the list
    # showed it, on this computer. Nothing here decides what counts as an
    # accept; each row is written by the accept of its own kind
    # (`Guidance#accept!`, `Recipe::Acceptance#accept!`).
    class Press
      def initialize(@db : DB::Database, @notes : Notes, @device_id : String = DeviceId.current)
      end

      # What `row` shows now, or nil when there is nothing a press could
      # accept for it: a row of dated lines, a note that is gone, guidance
      # that cannot be read.
      def shown(row : Row) : Shown?
        note = @notes.find(row.note) || return nil
        case row.kind
        in .guidance?
          hash = Guidance.new(@db, @device_id).hash_for(note.id) || return nil
          Shown.new(Kind::Guidance, note.id, hash, GuidanceWrites.top_counter(@db, note.stable_id))
        in .recipe?
          hash, reach = Recipe::Acceptance.new(@db, @notes, @device_id).fingerprint(note.body)
          Shown.new(Kind::Recipe, note.id, hash, reach: reach)
        in .lines?
          nil
        end
      end

      # Accepts every text of `shown` that still reads as it was shown, and
      # leaves the others. All the rows are written in one write window, so
      # they land together or not at all, and each text is read again inside
      # it, so nothing changes between that read and the write.
      #
      # This computer's key is seen to before the window opens. Raises
      # `AcceptSignature::NoKey`, and accepts nothing, when there is no key
      # and none can be made, or a signature cannot be made part way.
      def accept!(shown : Array(Shown)) : Pressed
        accepted = [] of Int64
        left = [] of Int64
        AcceptSignature.ready!
        WriteTransaction.open(@db) do |conn|
          notes = Notes.new(conn, @device_id)
          guidance = Guidance.new(conn, @device_id)
          recipes = Recipe::Acceptance.new(conn, notes, @device_id)
          shown.each do |one|
            took = case one.kind
                   in .guidance? then guidance.accept!(one.note, {one.hash, one.top}) == one.hash
                   in .recipe?   then recipes.accept!(one.note, {one.hash, one.reach})
                   in .lines?    then false
                   end
            (took ? accepted : left) << one.note
          end
        end
        Pressed.new(accepted, left)
      end
    end
  end
end
