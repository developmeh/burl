require "digest/sha256"
require "../database"
require "../attachments"

module Burl
  module Serve
    # Answers "do you hold the bytes named by this hash", for a host that
    # is serving a database somebody else stripped a copy of (ticket
    # #337, ADR-0038).
    #
    # ## Why this is a class and not a method
    #
    # Tier 2 is a `UNIQUE` index lookup on `files.content_hash` and needs
    # nothing kept. Tier 1 has **no content hash at all** (#60), and tier
    # 1 is where every attachment the desktop app can make actually lives
    # -- `Attachments#add` sends everything at or under 64 MiB to
    # `sqlar`, and `Settings`' link threshold is capped at exactly 64, so
    # `App#attach_file!`'s own comment is right that "this flow can only
    # ever produce tier 1 or a shortcut". A stripped handle for one of
    # those was **minted** by `Burl::Strip`, which inflated the blob and
    # hashed it on the way out.
    #
    # So the only way to answer a by-hash question about tier 1 is to do
    # the same work the strip did: inflate every `sqlar` row and hash it.
    # That is O(bytes in the archive) per question, and the questions
    # come one per absent attachment -- a re-hydration of forty handles
    # against a database holding forty blobs is 1,600 inflations if
    # nothing is kept.
    #
    # This keeps it, in memory, for the life of the serve session. Two
    # properties make that safe rather than merely fast:
    #
    # - **It is keyed on `sqlar.name`, which is a primary key**, so a
    #   name already hashed is a row already seen and a name that is new
    #   is hashed on the next miss. Attachments added while the server
    #   runs are therefore found -- a cache that answered "no" out of a
    #   list taken at startup would be wrong about the owner's own file,
    #   silently, for as long as the process lived.
    # - **Nothing is written anywhere.** ADR-0034 SS3's rule is that a
    #   fetch writes nothing to the served database, and the tempting fix
    #   for the cost above -- storing the hash next to the row -- is
    #   exactly that rule broken, plus a schema change (ADR-0037 SS2
    #   already refused a `content_hash` column on `sqlar` for its own
    #   reasons). The index lives in the process and dies with it.
    #
    # A row deleted while the server runs leaves a stale entry, which
    # costs one failed lookup: `#bytes?` reads the row back by name and
    # treats a missing one as a miss, dropping the entry on the way past.
    #
    # ## Two requests at once, and why there is no lock here
    #
    # `HTTP::Server` runs a fiber per connection, and `#index!` yields --
    # every `sqlar` read is I/O. So two fibers can be inside it at the
    # same time, and the worst that costs is one blob hashed twice: the
    # `Hash` and `Set` operations themselves run between yield points, so
    # neither can observe the other mid-write, and both write the same
    # answer because the key is a content hash of bytes neither of them
    # chose. A mutex would serialise two requests behind one archive
    # scan to prevent a duplicated hash, which is the more expensive of
    # the two outcomes.
    #
    # That reasoning depends on Crystal's scheduler being cooperative,
    # so it is worth saying out loud rather than leaving to be inferred:
    # **under `-Dpreview_mt` it does not hold** and this wants a lock.
    # Nothing here builds with it, and `ADR-0012`'s single-process rule
    # is why.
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

        # Every original byte, in order, in whatever pieces the storage
        # hands them over in.
        def each_slice(& : Bytes ->) : Nil
          each_slice_from(0) { |slice| yield slice }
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

      # Shared with `Web` (#437) so a note page's attachment links reuse
      # the one `Attachments` this session already opened, rather than a
      # second wrapper over the same `@db`.
      getter attachments : Attachments

      def initialize(@database : Database)
        @attachments = Attachments.new(@database.db)
        # content hash -> `sqlar.name`
        @sqlar = {} of String => String
        # every `sqlar.name` already hashed, so a rescan only reads what
        # arrived since.
        @hashed = Set(String).new
      end

      # What this database holds under `hash`, ready to be read, or nil.
      #
      # Tier 2 first because it is free; then whatever tier 1 has already
      # been indexed; and only then a rescan, which is the expensive
      # branch and the one a *miss* always pays in full.
      def open?(hash : String) : Blob?
        if chunked = @attachments.chunked_blob_for_hash?(hash)
          return Blob.new(@attachments, chunked)
        end

        if name = @sqlar[hash]?
          if row = @attachments.sqlar_row?(name)
            return Blob.new(@attachments, row)
          end
          # The row went away between one request and this one. Forget it
          # and fall through to the rescan rather than reporting a miss
          # off a stale entry.
          @sqlar.delete(hash)
          @hashed.delete(name)
        end

        index!
        if name = @sqlar[hash]?
          if row = @attachments.sqlar_row?(name)
            return Blob.new(@attachments, row)
          end
        end
        nil
      end

      # The original bytes this database holds under `hash`, whole, or
      # nil. Kept for callers with no range to answer and no reason to
      # stream -- it is `#open?` plus a buffer, never a second lookup.
      def bytes?(hash : String) : Bytes?
        blob = open?(hash)
        return nil unless blob
        buffer = IO::Memory.new(blob.size)
        blob.copy_to(buffer, 0_i64, blob.size - 1)
        buffer.to_slice
      end

      # How many tier-1 rows have been hashed so far. For a spec that
      # wants to prove the second question costs nothing the first one
      # did not already pay.
      def indexed : Int32
        @hashed.size
      end

      private def index! : Nil
        @attachments.sqlar_names.each do |name|
          next if @hashed.includes?(name)
          row = @attachments.sqlar_row?(name)
          # Marked as seen either way: a row that vanished mid-scan is
          # not a row to retry on every later miss.
          @hashed << name
          next unless row
          hash_and_cache(name, row)
        end
      end

      # The forward direction of `#open?`'s lookup: one attachment's
      # content hash, by its own `sqlar.name`, computed from that row
      # alone rather than by `#index!`'s rescan of every row this
      # session has not yet seen (#437 -- a note page's attachment link
      # needs exactly one row's hash, and "every row" is the expensive
      # answer to a question that only named one).
      #
      # Populates the same caches `#index!` would have for this row, so
      # a `/file/<hash>` fetch built from the returned hash is already
      # indexed rather than paying `#open?`'s own rescan on the way
      # back in. `nil` when this database holds no such row -- an
      # attachment listed a moment before this call and removed since,
      # the same race `#open?` already tolerates.
      def hash_for_sqlar_name?(name : String) : String?
        row = @attachments.sqlar_row?(name)
        return nil unless row
        hash_and_cache(name, row)
      end

      # Hashed as it inflates rather than after it has: indexing a
      # 64 MiB archive should not need a 64 MiB copy of each row on the
      # way past, and `Digest::SHA256` is happy to be fed.
      private def hash_and_cache(name : String, row : Attachments::SqlarRow) : String
        digest = Digest::SHA256.new
        @attachments.sqlar_read(row) { |slice| digest.update(slice) }
        hex = digest.final.hexstring
        @sqlar[hex] = name
        @hashed << name
        hex
      end
    end
  end
end
