module Burl
  # One attachment of a note, in whichever of `schema.sql`'s three storage
  # shapes it actually lives in (see `Burl::Attachments` for how one is
  # chosen at add time). This is the row struct `note.cr` is to `notes.cr`
  # -- the same split, for the same reason: the shape callers read is a
  # different concern from the queries that produce it.
  #
  # One struct with a `kind` tag rather than a union of three, because the
  # UI's listing (docs/design/0001-ui-overview.md's CONTEXT column) wants a
  # plain `Array(Attachment)` it can map to display strings, and every
  # caller that has to *route* on storage shape -- `Attachments#open_bytes`,
  # `#remove` -- is already writing a `case` either way.
  struct Attachment
    # Which table the bytes (or the path) actually live in.
    #
    # `Sqlar` and `Chunked` are the two embedded tiers; `Shortcut` is the
    # one shape that stores no bytes at all, only a path into the user's
    # filesystem, and is the reason several fields below are nilable.
    enum Kind
      # Tier 1: one whole-file blob in `sqlar`, extractable by the stock
      # `sqlite3 file.burl -A x` with zero burl code.
      Sqlar
      # Tier 2: `files` + `file_chunks`, content-hash deduped, referenced
      # by a `note_files` row.
      Chunked
      # No blob: a bare external path (`shortcuts`).
      Shortcut

      # The literal `#list`'s UNION and every `RETURNING` clause spell out
      # as this row's kind -- lowercase, matching the SQL text rather than
      # Crystal's capitalisation, so the queries stay readable as SQL.
      def self.from_sql(value : String) : Kind
        case value
        when "sqlar"    then Sqlar
        when "chunked"  then Chunked
        when "shortcut" then Shortcut
        else                 raise ArgumentError.new("unknown attachment kind #{value.inspect}")
        end
      end
    end

    getter kind : Kind
    getter note_id : Int64
    # What to show, and what `sqlite3 -A x` extracts a tier-1 blob to.
    #
    # For `Chunked` this is `files.name_hint`, which is per *file*, not per
    # attachment: content-hash dedup means two notes attaching identical
    # bytes under different names share one `files` row and therefore one
    # name. That is the schema as designed (`note_files` carries only
    # `role`), not an oversight here -- a per-note tier-2 filename would be
    # a schema change, and is out of scope for D5.
    getter filename : String
    getter mime : String?
    # Original (uncompressed) size in bytes, or nil for a `Shortcut`.
    #
    # Nil rather than 0: `shortcuts` stores no size, and burl deliberately
    # does not stat the external path on every list -- the file may be on
    # a slow mount, or gone. A caller that wants a shortcut's size asks the
    # filesystem for it (`File.size?(external_path)`), and one that just
    # wants a label prints "link" instead of "0 B".
    getter size : Int64?
    getter created_at : String
    # `files.id`, for `Chunked` only. Also the dedup identity: two
    # attachments of identical bytes share this.
    getter file_id : Int64?
    # `shortcuts.id`, for `Shortcut` only.
    getter shortcut_id : Int64?
    # The path outside the `.burl` file, for `Shortcut` only. Nothing
    # guarantees it still exists -- that is the tradeoff the tier exists
    # to offer.
    getter external_path : String?

    def initialize(@kind, @note_id, @filename, @mime, @size, @created_at,
                   @file_id = nil, @shortcut_id = nil, @external_path = nil)
    end

    # True when this attachment's bytes are inside the `.burl` file, i.e.
    # when `Attachments#open_bytes` can return them.
    def embedded? : Bool
      kind != Kind::Shortcut
    end

    # A tier-1 blob's `sqlar.name` primary key, derived exactly as
    # schema.sql's own `CHECK (name = 'notes/' || note_id || '/' ||
    # filename)` spells it. Derived rather than carried as a field
    # precisely because that CHECK makes the derivation total: there is no
    # `sqlar` row whose name is anything else, so a stored copy could only
    # ever disagree by being stale.
    def sqlar_name : String
      "notes/#{note_id}/#{filename}"
    end

    # Reads one row in the column order `Attachments`' `#list` UNION and
    # its `RETURNING` clauses both spell out (kind, note_id, filename,
    # mime, size, created_at, file_id, shortcut_id, external_path). All of
    # those move together or none of them do -- the same discipline
    # `Note.from_result_set` keeps against `notes`' physical column order.
    def self.from_result_set(rs : DB::ResultSet) : Attachment
      Attachment.new(
        kind: Kind.from_sql(rs.read(String)),
        note_id: rs.read(Int64),
        filename: rs.read(String),
        mime: rs.read(String?),
        size: rs.read(Int64?),
        created_at: rs.read(String),
        file_id: rs.read(Int64?),
        shortcut_id: rs.read(Int64?),
        external_path: rs.read(String?),
      )
    end
  end
end
