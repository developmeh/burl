require "./to_accept"
require "./guidance_writes"

module Burl
  module ToAccept
    # What a closed row says about its text: how many lines it has, who
    # wrote it as far as this computer can tell, and whether this computer
    # knows that writer.
    record About, lines : Int32, words : String, known : Bool

    # Who wrote each text of the list, as this computer reads it (REVIEW
    # 3101). It decides nothing about what is accepted, and writes nothing.
    #
    # A writer is known only by a signature over the exact text that
    # verifies and whose key counts here now: this computer's, a linked
    # computer's, a person trusted here, or an assistant ticked here
    # (`GuidanceWrites.signer`). A name alone is the key holder's own
    # choice, so a signature by any other key is named as a signature and
    # never as a writer, and an unsigned text names nobody. A recipe carries
    # no signature of its writer, so it is always not signed.
    class Writers
      NOT_SIGNED = "not signed"

      def initialize(@db : DB::Database, @notes : Notes, @device_id : String = DeviceId.current)
      end

      # What `row` says now, or nil when there is no text to speak of: a row
      # of dated lines, a note that is gone, guidance that cannot be read.
      def about(row : Row) : About?
        note = @notes.find(row.note) || return nil
        case row.kind
        in .guidance?
          text = Guidance.new(@db, @device_id).text_for(note.id) || return nil
          lines = text.lines || return nil
          words, known = guidance_words(note.stable_id, text.hash)
          About.new(lines.size, words, known)
        in .recipe?
          About.new(note.body.lines.size, NOT_SIGNED, false)
        in .lines?
          nil
        end
      end

      # How many of `rows` are texts whose writer this computer does not
      # know. A text that cannot be read counts; a row of dated lines is not
      # a text.
      def unknown(rows : Array(Row)) : Int32
        rows.count do |row|
          next false if row.kind.lines?
          found = about(row)
          found.nil? || !found.known
        end
      end

      private def guidance_words(stable_id : String, hash : String) : {String, Bool}
        if signer = GuidanceWrites.signer(@db, stable_id, hash)
          name = Identity::Link.display_name(signer.name)
          yours = signer.how == "yours" || signer.how == "linked"
          return {yours ? "written by you, on #{name}" : "written by #{name}", true}
        end
        writer = GuidanceWrites.writer(@db, stable_id, hash)
        if writer && writer.signed
          {"signed as #{writer.name}, not somebody you trust", false}
        else
          {NOT_SIGNED, false}
        end
      end
    end
  end
end
