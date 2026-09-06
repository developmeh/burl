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
      def initialize(@database : Database)
        @attachments = Attachments.new(@database.db)
        # content hash -> `sqlar.name`
        @sqlar = {} of String => String
        # every `sqlar.name` already hashed, so a rescan only reads what
        # arrived since.
        @hashed = Set(String).new
      end

      # The original bytes this database holds under `hash`, or nil.
      #
      # Tier 2 first because it is free; then whatever tier 1 has already
      # been indexed; and only then a rescan, which is the expensive
      # branch and the one a *miss* always pays in full.
      def bytes?(hash : String) : Bytes?
        if bytes = @attachments.chunked_bytes_for_hash?(hash)
          return bytes
        end

        if name = @sqlar[hash]?
          if bytes = @attachments.sqlar_bytes?(name)
            return bytes
          end
          # The row went away between one request and this one. Forget it
          # and fall through to the rescan rather than reporting a miss
          # off a stale entry.
          @sqlar.delete(hash)
          @hashed.delete(name)
        end

        index!
        if name = @sqlar[hash]?
          return @attachments.sqlar_bytes?(name)
        end
        nil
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
          bytes = @attachments.sqlar_bytes?(name)
          # Marked as seen either way: a row that vanished mid-scan is
          # not a row to retry on every later miss.
          @hashed << name
          next unless bytes
          @sqlar[Digest::SHA256.hexdigest(bytes)] = name
        end
      end
    end
  end
end
