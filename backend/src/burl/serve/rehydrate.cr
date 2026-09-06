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
      def self.apply!(db : Database, base_url : String, code : String,
                      identity : Client::Identity? = nil,
                      handles : Array(Attachments::Handle) = plan(db)) : Report
        attachments = Attachments.new(db.db)
        filled = [] of Attachments::Handle
        unavailable = [] of Attachments::Handle
        already = [] of Attachments::Handle

        handles.each do |handle|
          bytes = Client.blob?(base_url, code, handle.content_hash, identity)
          unless bytes
            unavailable << handle
            next
          end
          if attachments.fill!(handle, bytes)
            filled << handle
          else
            already << handle
          end
        end

        Report.new(filled: filled, unavailable: unavailable, already: already)
      end
    end
  end
end
