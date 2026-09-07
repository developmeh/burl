require "json"
require "../database"
require "../attachments"
require "./client"

module Burl
  module Serve
    # The way back from a stripped export: ask a host that still has the
    # bytes for one content hash at a time, and keep only what hashes to
    # the handle already in this file (ticket #337, ADR-0038).
    #
    # ADR-0037 built the export and deliberately did not build this,
    # leaving the door open with three properties: one absent shape
    # rather than two, a state that is named rather than inferred, and an
    # agreed word for what a re-hydration produces. All three are what
    # this module is short.
    #
    # ## Why this can apply where `pull` cannot
    #
    # #149 made reintegration read-only over MCP, ADR-0034 SS5 held the
    # same line over the route table, and `burl-backend pull` fetches a
    # whole database and stops short of draining it -- three places, one
    # rule, and the rule's reason is that "both answers to a conflict
    # discard something somebody wrote". **Re-hydration has no two
    # answers.** A byte string either hashes to the handle or it does
    # not; there is nothing for a person to choose between, nothing is
    # overwritten, and the only transition it can make is `Absent` to
    # `Present` -- ADR-0037's own vocabulary in the one direction it
    # goes. So this applies, and it is not an exception to the rule
    # above: the rule is about discarding somebody's work, and there is
    # none here to discard.
    #
    # ## Relatedness is deliberately not required
    #
    # `related` and `pull` ask `/roots` first, because ADR-0034 SS2 makes
    # reintegrability a question about shared merkle roots and a fetch
    # that could never be drained is tens of megabytes nobody needed.
    # This asks nothing of the kind, and that is a decision rather than
    # an omission.
    #
    # Relatedness answers "may these two files be merged", which is a
    # question about **history**. A re-hydration touches no history: it
    # writes no root, no `imports` row, no conflict, and -- because
    # `Merkle#serialize_note` reads no attachment table (ADR-0037's
    # "stripping is invisible to the merkle store") -- it does not move a
    # single hash. Requiring a shared root would refuse a host that
    # holds the bytes but parted before `prune_checkpoints!` got to the
    # tree they parted at, and buy nothing: a *related* host can no more
    # forge a SHA-256 preimage than an unrelated one. The hash is the
    # whole of the authorisation, which is the entire point of a
    # content-addressed handle.
    #
    # What is still required is #323's trust model, unchanged: the host
    # is pinned in `known_hosts` and proves possession of its key on
    # every answer. That bounds *who* is being asked; the digest bounds
    # what may be believed.
    module Rehydrate
      # What one re-hydration did, per handle rather than in total,
      # because "3 of 5" is the sentence a person acts on and a count
      # alone cannot say which two are still absent.
      record Report,
        filled : Array(Attachments::Handle),
        unavailable : Array(Attachments::Handle),
        already : Array(Attachments::Handle) do
        def bytes : Int64
          filled.sum(&.size_raw)
        end

        def to_json(json : JSON::Builder) : Nil
          json.object do
            json.field "filled", filled.size
            json.field "unavailable", unavailable.size
            json.field "already_present", already.size
            json.field "bytes", bytes
          end
        end
      end

      # Every handle in `db` whose bytes are absent -- what a
      # re-hydration would ask for, answered without a network.
      def self.plan(db : Database) : Array(Attachments::Handle)
        Attachments.new(db.db).absent_handles
      end

      # Where a partly-fetched attachment waits between attempts (#345).
      #
      # ## The place a blob's partial had to be invented
      #
      # A snapshot fetch parks `.<name>.part` beside its destination,
      # because its destination is a file. A blob's destination is a row
      # in a database, so there is nowhere obvious -- and the answer has
      # to satisfy three things at once: a second attempt must be able to
      # *find* it, so not a temporary name only the process that made it
      # knows; it must not sit somewhere a cleaner empties between
      # attempts, so not `Dir.tempdir`; and it must not put unverified
      # bytes anywhere the digest gate does not cover (ADR-0038 SS4).
      #
      # `.<name>.parts/` beside the database being fetched *into*
      # answers all three. It is a directory the person named when they
      # typed the verb, it is hidden and named after its database so it
      # reads as burl's rather than as theirs, and what lands in it is
      # nothing but bytes on their way through `Attachments#fill!` --
      # which still hashes every one of them before a write window opens.
      # It is removed once the last partial in it is used up, so a
      # re-hydration that finishes leaves the directory it found.
      #
      # Files inside are named by content hash, so one blob attached to
      # two notes, or two databases sharing a spool, is one transfer.
      def self.spool_for(db : Database) : String
        File.join(File.dirname(db.path), ".#{File.basename(db.path)}.parts")
      end

      # Throw away every partial parked for `db`, and the directory if
      # that emptied it. The verb behind `rehydrate --resume=false`.
      def self.discard_partials(db : Database) : Int32
        spool = spool_for(db)
        return 0 unless Dir.exists?(spool)
        discarded = 0
        Dir.each_child(spool) do |name|
          next unless name.ends_with?(".part")
          File.delete(File.join(spool, name))
          discarded += 1
        end
        tidy(spool)
        discarded
      end

      # How much of each absent handle is already parked, by content
      # hash. Empty when nothing is.
      def self.parked(db : Database) : Hash(String, Int64)
        spool = spool_for(db)
        parked = {} of String => Int64
        return parked unless Dir.exists?(spool)
        plan(db).each do |handle|
          have = Client.blob_parked(spool, handle.content_hash)
          parked[handle.content_hash] = have if have
        end
        parked
      end

      # Remove the spool if this re-hydration emptied it, and leave it
      # alone if it did not: a partial left behind is the point.
      private def self.tidy(spool : String) : Nil
        Dir.delete(spool) if Dir.exists?(spool) && Dir.empty?(spool)
      rescue File::Error
        # A spool another process is also writing into is not this one's
        # to insist on.
      end

      # Fetch what `host` has for each absent handle and write it under
      # the handle it belongs to.
      #
      # **The caller's database is the only thing written**, and the host
      # is only ever asked `GET /file/<hash>`, which publishes nothing,
      # mints no lineage and leaves no pin (ADR-0034 SS3). Nothing here
      # deletes anything from either side: a handle whose bytes the host
      # does not have is reported and left exactly as absent as it was.
      #
      # `Attachments::DigestMismatch` is **not** caught. A host answering
      # with bytes that are not the bytes is the failure this whole
      # design exists to notice, and continuing to ask it for the next
      # handle would be treating that as a hiccup. Handles filled before
      # it stay filled, because each one was verified on its own terms
      # and a verified attachment does not become doubtful because a
      # later answer was wrong.
      #
      # ## What resumption adds, and what it deliberately does not (#345)
      #
      # Each handle is fetched into `spool_for(db)` and continues from
      # whatever is parked there, so an interrupted re-hydration of a
      # 64 MiB attachment costs the megabytes it did not get rather than
      # all of them. `Client::Incomplete` propagates for
      # `DigestMismatch`'s reason one door along: the handles filled
      # before it are filled, and the one that stopped is parked and
      # named in the message.
      #
      # **The digest gate does not move, and this is the join ADR-0038
      # SS4 has to keep holding across.** Nothing decides anything from a
      # hash before `#fill!` does; a partial is thrown away *because*
      # `#fill!` refused it, which is a consequence of the gate rather
      # than a second one. Getting that backwards -- checking here so the
      # partial could be discarded earlier -- would put a digest test in
      # the caller, which is the thing ADR-0038 rejected by name.
      #
      # A partial is also removed on success, including the `already`
      # case: those bytes were hashed and matched, and the row simply
      # turned out to be filled already.
      def self.apply!(db : Database, base_url : String, code : String,
                      identity : Client::Identity? = nil,
                      handles : Array(Attachments::Handle) = plan(db),
                      resume : Bool = true) : Report
        attachments = Attachments.new(db.db)
        filled = [] of Attachments::Handle
        unavailable = [] of Attachments::Handle
        already = [] of Attachments::Handle

        spool = spool_for(db)
        discard_partials(db) unless resume

        begin
          handles.each do |handle|
            bytes = Client.blob?(base_url, code, handle.content_hash, identity,
              spool: spool, expected_size: handle.size_raw)
            unless bytes
              unavailable << handle
              next
            end
            begin
              if attachments.fill!(handle, bytes)
                filled << handle
              else
                already << handle
              end
            rescue ex : Attachments::DigestMismatch
              # Bytes that cannot hash correctly can never be resumed
              # into a right answer, so keeping them would make every
              # later attempt fail identically while looking like a
              # network problem -- `Client.fetch`'s rule for a corrupt
              # partial, reached here through the gate rather than
              # through a check of our own.
              Client.discard_blob_partial(spool, handle.content_hash)
              raise ex
            end
            Client.discard_blob_partial(spool, handle.content_hash)
          end
        ensure
          tidy(spool)
        end

        Report.new(filled: filled, unavailable: unavailable, already: already)
      end
    end
  end
end
