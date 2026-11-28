require "./attachments"

module Burl
  # A sticker's picture, found by the content hash it names (plan 1857 STAMPS
  # S1d, ADR-0062): `stamps.image_hash` holds the SHA-256 of the picture's
  # bytes, and this finds those bytes in the file.
  #
  # The hash is the handle and the filename is not: renaming the attachment,
  # moving it to another note, or an import that put it under another name
  # all leave the sticker's picture where it was. Two places can hold it, and
  # they are tried in the order of their cost:
  #
  # 1. `sqlar`, the embedded tier, through `sqlar_content_hash_idx` (v38 made
  #    that lookup an index and not a scan);
  # 2. `files`, the chunked tier, by its UNIQUE `content_hash`, and only when
  #    its chunks are present: a stripped export keeps the `files` row and
  #    drops the chunks, which is a picture that has not arrived yet.
  #
  # A picture in neither place is nil, and the caller draws the sticker
  # without it. Nothing here raises for a missing picture: it is an ordinary
  # state (a sync that has not brought the attachment, a deleted one). A
  # string that is no hash at all simply matches nothing.
  class PictureBytes
    def initialize(@db : DB::Database | DB::Connection)
    end

    # The picture's bytes, or nil.
    def read(hash : String) : Bytes?
      attachments = Attachments.new(@db)
      embedded(attachments, hash) || chunked(attachments, hash)
    end

    # The name the picture is attached under, from the same two places in
    # the same order as `#read`: the embedded row's filename, else the
    # chunked file's name hint. Nil when neither holds the hash.
    def filename(hash : String) : String?
      @db.query_one?("SELECT filename FROM sqlar WHERE content_hash = :hash LIMIT 1", hash, as: String) ||
        @db.query_one?("SELECT name_hint FROM files WHERE content_hash = :hash", hash, as: String)
    end

    private def embedded(attachments : Attachments, hash : String) : Bytes?
      row = @db.query_one?("SELECT sz, data FROM sqlar WHERE content_hash = :hash LIMIT 1", hash,
        as: {Int64, Bytes})
      return unless row
      out = IO::Memory.new(row[0])
      attachments.sqlar_read(Attachments::SqlarRow.new(*row)) { |slice| out.write(slice) }
      out.to_slice
    end

    private def chunked(attachments : Attachments, hash : String) : Bytes?
      blob = attachments.chunked_blob_for_hash?(hash) || return
      out = IO::Memory.new(blob.size)
      attachments.chunked_read(blob) { |slice| out.write(slice) }
      out.to_slice
    end
  end
end
