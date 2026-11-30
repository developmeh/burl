require "./attachments"

module Burl
  # What `Notes#restore` needs to put an attachment back after an undo of
  # a delete, and the read that captures it. Moved out of attachments.cr,
  # which is at the shape rule's line limit.
  class Attachments
    # One attachment of a note, held with what `Notes#restore` needs to put
    # it back: the bytes of an embedded one, or the path and origin of a
    # shortcut. It sits in memory on the undo stack until the edit is
    # dropped, the accepted cost of an undo that returns attachments
    # (incident 2026-11-30: one subtree held 124 MB).
    record Kept, filename : String, mime : String?, bytes : Bytes?,
      external_path : String?, origin : String?

    # `#list` for `note_id`, read into `Kept`s for an undo to re-insert. An
    # embedded attachment whose bytes a strip left behind is left out:
    # there is nothing to put back.
    def keep(note_id : Int64) : Array(Kept)
      list(note_id).compact_map do |a|
        case a.kind
        in Attachment::Kind::Shortcut
          origin = @db.query_one("SELECT origin FROM shortcuts WHERE id = :id", a.shortcut_id.not_nil!) { |rs| rs.read(String?) }
          Kept.new(a.filename, nil, nil, a.external_path, origin)
        in Attachment::Kind::Sqlar, Attachment::Kind::Chunked
          next if a.absent?
          Kept.new(a.filename, a.mime, open_bytes(a), nil, nil)
        end
      end
    end
  end
end
