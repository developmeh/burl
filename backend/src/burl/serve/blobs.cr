require "../database"
require "../attachments"

module Burl
  module Serve
    # Answers "do you hold the bytes named by this hash", for a host that
    # is serving a database somebody else stripped a copy of (ticket
    # #337, ADR-0038), and for a pull by diff asking for an attachment
    # it lacks.
    #
    # ## Both tiers are one index lookup, and nothing is kept
    #
    # Tier 2 looks up `files.content_hash`; tier 1 looks up
    # `sqlar.content_hash`, which every row has carried since v20
    # (ADR-0042), written from the bytes at insert. Each request reads
    # the file as it is now.
    #
    # Until PULLATTACH (plan 281, note 2202) this class kept its own
    # index of tier 1 in the process, keyed on `sqlar.name`, because
    # tier 1 once had no hash to look up. A replace keeps the name and
    # changes the bytes (`Attachments#replace` deletes and reinserts under
    # the same name), so that index never hashed the new bytes: every
    # request for them was a miss until the host restarted, and a pull
    # planned against them failed with "no longer holds attachment". The
    # old hash still pointed at the name, so it would have been answered
    # with the new bytes.
    #
    # ## What this deliberately does not do
    #
    # It does not look in `shortcuts`. A shortcut's bytes were never in
    # any `.burl` -- it is a path into somebody's filesystem -- so
    # answering from one would turn an authenticated read of a database
    # into an authenticated read of the host's disk, which is a much
    # larger claim than the code on the screen was offered for.
    class Blobs
      # One blob this host is able to answer for: its length, known
      # before a byte of it is read, and enough to read it a piece at a
      # time (#345).
      #
      # ## Why this exists at all, rather than a `Bytes`
      #
      # A `.burl` fetch answers a `Range` off a spooled file and a
      # `seek(2)`. A by-hash fetch has no file: the bytes are a `sqlar`
      # row or a run of `file_chunks`, and the shape that used to answer
      # for them -- `#bytes?` -- had to inflate all of it before the
      # first byte reached the socket. For the 64 MiB `sqlar` ceiling
      # that is 64 MiB of host memory per concurrent request, and a
      # resuming client asking for the last megabyte paid the same as one
      # asking for the file.
      #
      # `size` comes out of the row (`sqlar.sz`, `files.size_raw`), so
      # `Content-Length` and `Content-Range` are answerable off an index
      # lookup -- a luxury `/burl` does not have, where the length is a
      # property of a snapshot that must be published first.
      #
      # ## Nothing here holds a statement across a socket write
      #
      # `Attachments#read_chunks` argues it where it is enforced. The
      # short version is #320: a read statement held open for the length
      # of a slow transfer is a long-lived reader, and a long-lived
      # reader turns the owner's own `#save` into
      # `Database::CheckpointBusy` for as long as the download runs. So a
      # tier-2 blob is read a chunk per statement, and a tier-1 row is
      # read once and then inflated out of memory.
      #
      # ## What this does not fix, said plainly
      #
      # **A tier-1 row is still materialised whole**, because `sqlar`
      # stores one BLOB per attachment and the SQLite driver hands a BLOB
      # column back in one piece -- there is no chunk to ask for and no
      # incremental blob API exposed by the shard. What went away is the
      # *second* copy: a deflated row is inflated straight onto the
      # socket rather than into another 64 MiB slice first. For an
      # attachment that does not compress, peak memory is what it always
      # was. Tier 2 is the tier that got bounded.
      struct Blob
        # A `SqlarRow` carries its stored bytes because that is the only
        # way its length and its content are read atomically; a
        # `ChunkedBlob` carries only ids, because its content is still in
        # rows nobody has asked for yet.
        alias Source = Attachments::SqlarRow | Attachments::ChunkedBlob

        def initialize(@attachments : Attachments, @source : Source)
        end

        def size : Int64
          @source.size
        end

        # `first`..`last` inclusive, written to `io` and nowhere else.
        #
        # The placement arithmetic is here rather than at the two call
        # sites for the reason this ticket exists: one range rule, one
        # copy of it. A `last` below `first` writes nothing, which is
        # what an empty blob's `0..-1` means.
        #
        # ## Where the range starts is asked of the storage (#398)
        #
        # `#start_at` returns the chunk that holds `first` and that
        # chunk's own first byte, or `{0, 0}` when this file cannot say
        # -- so the loop below is unchanged in shape and simply begins
        # somewhere else. Chunks before the range are then never
        # fetched, never inflated and never handed to it. `offset`
        # starting at something other than 0 is the whole of the change.
        #
        # A tier-1 row has no chunks and no seek: `sqlar` stores one BLOB
        # and the driver hands it back whole, so a range is placed out of
        # a slice that already exists. That is this struct's standing
        # "what this does not fix", and #398 did not move it.
        def copy_to(io : IO, first : Int64, last : Int64) : Nil
          seq, offset = start_at(first)
          each_slice_from(seq) do |slice|
            break if offset > last
            stop = offset + slice.size - 1
            if stop >= first
              from = first > offset ? (first - offset).to_i32 : 0
              to = last < stop ? (last - offset).to_i32 : slice.size - 1
              io.write(slice[from, to - from + 1])
            end
            offset = stop + 1
          end
        end

        # `{first chunk to read, the original offset of its first byte}`.
        # `{0, 0}` for a tier-1 row, and for a tier-2 file whose chunks
        # do not record what they inflate to -- see
        # `Attachments#chunk_start?`, which owns both the arithmetic and
        # the decision not to guess.
        private def start_at(first : Int64) : {Int32, Int64}
          source = @source
          return {0, 0_i64} unless source.is_a?(Attachments::ChunkedBlob)
          @attachments.chunk_start?(source, first) || {0, 0_i64}
        end

        private def each_slice_from(seq : Int32, & : Bytes ->) : Nil
          case source = @source
          when Attachments::SqlarRow then @attachments.sqlar_read(source) { |slice| yield slice }
          when Attachments::ChunkedBlob
            @attachments.chunked_read(source, from_seq: seq) { |slice| yield slice }
          end
        end
      end

      def initialize(@database : Database)
        @attachments = Attachments.new(@database.db)
      end

      # What this database holds under `hash`, ready to be read, or nil.
      def open?(hash : String) : Blob?
        if chunked = @attachments.chunked_blob_for_hash?(hash)
          return Blob.new(@attachments, chunked)
        end
        if row = sqlar_row_for_hash?(hash)
          return Blob.new(@attachments, row)
        end
        nil
      end

      # A tier-1 row whose bytes hash to `hash`, or nil: one lookup on
      # `sqlar_content_hash_idx` (ADR-0042). Read from the file as it is
      # now, so a row replaced under the same name answers for its new
      # bytes and no longer for its old ones.
      private def sqlar_row_for_hash?(hash : String) : Attachments::SqlarRow?
        row = @database.db.query_one?("SELECT sz, data FROM sqlar WHERE content_hash = ? LIMIT 1", hash,
          as: {Int64, Bytes})
        return nil unless row
        size, data = row
        Attachments::SqlarRow.new(size, data)
      end
    end
  end
end
