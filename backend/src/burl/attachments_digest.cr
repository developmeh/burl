require "./attachments"

module Burl
  class Attachments
    # What `#copy_to` would write, named without writing it: the tier-2
    # content hash, or for `sqlar`, which keeps none, the size and a digest
    # of the bytes as stored.
    def stored_digest(attachment : Attachment) : String
      case attachment.kind
      in Attachment::Kind::Sqlar
        row = sqlar_row?(attachment.sqlar_name) || raise DB::Error.new("sqlar has no row named #{attachment.sqlar_name}")
        "#{row.size}:#{Digest::SHA256.hexdigest(row.stored)}"
      in Attachment::Kind::Chunked  then content_hash(attachment).not_nil!
      in Attachment::Kind::Shortcut then raise NotEmbeddedError.new(attachment.filename)
      end
    end
  end
end
