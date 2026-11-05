require "digest/sha256"
require "random/secure"
require "./trace"

module Burl
  module Trace
    # The database seams' half of #563: what a `burl.db.*` span is
    # allowed to say, and the one wrapper the call sites use to say it.
    #
    # ## It is not a second way to reach a tracer
    #
    # `Burl::Trace.tracer` is still the only accessor, and `.span` below
    # forwards to it. What this module owns is the two things every
    # database seam would otherwise have re-invented: **which** fields
    # of a `ConnectionState` may leave the machine, and **when** they
    # are worth reading.
    #
    # ## When the state is attached, which is the instrument-changes-what-
    # it-measures rule
    #
    # ADR-0044 §2: the connection fields attach to `burl.db.open`,
    # `burl.db.close`, and to any span that ends in an error. **Not to
    # every span** -- `ConnectionState.of` is eight PRAGMAs plus two
    # queries over `objects`, and paying that on every `#save` would be
    # an instrument that changed what it measured. `.span` is what makes
    # the error half of that rule one call rather than a `rescue` copied
    # into six methods, and the fifth of those copies being the one that
    # re-raised the wrong object.
    #
    # Every read is gated on `Span#recording?`, which is exactly the
    # question that predicate exists for (see its comment): not *is
    # tracing on* at a call site -- ADR-0044's consequences forbid that
    # -- but *is this value worth computing at all*.
    #
    # ## The path is the one hard case, and §3 splits it
    #
    # `ConnectionState#path` is the absolute path of somebody's
    # notebook, and its own header says so: *"anything exporting this
    # must decide about `#path` for itself."* This is that decision.
    #
    # By default a span carries `burl.db.path_hash` -- a stable digest of
    # the absolute path -- plus `burl.trace.session_id`, a per-process
    # random. Together they answer "the same notebook" and "the same
    # run" without saying what the notebook is called or where it lives.
    # `BURL_TRACE_PATHS=1` adds the real path, which is Paul's chosen
    # door for the times he wants to know *which* notebook.
    #
    # ## What is deliberately absent
    #
    # No note text, no titles, no `stable_id`s, no merkle root hashes, no
    # copy or import ids, no conflict text. ADR-0044 §3's permitted list
    # is counts, byte sizes, page counts, durations, version numbers,
    # pragma values, booleans, error classes and the device id, and
    # nothing here is outside it. A root hash is not *content*, but it
    # is not on the permitted list either, and the list is an allowlist
    # for the reason §3 gives: the failure direction has to be "too
    # little detail", because the other one cannot be walked back.
    module Db
      # Correlates every span from one burl process without naming the
      # process, the machine or the file. Random rather than the pid,
      # because a pid is reused and is a fact about the host.
      SESSION_ID = Random::Secure.hex(8)

      # ADR-0044 §3's door. `"1"` exactly, rather than a truthiness
      # parse, because this is the one switch that makes a span carry a
      # filesystem path and a switch like that should be hard to set by
      # accident.
      PATHS_ENV = "BURL_TRACE_PATHS"

      def self.paths_permitted? : Bool
        ENV[PATHS_ENV]? == "1"
      end

      # A stable digest of the absolute path, truncated.
      #
      # Stable across runs on purpose -- a span from tomorrow has to be
      # joinable to one from today -- which is why the per-session
      # random is a *separate* attribute rather than mixed into this.
      # Sixteen hex characters is 64 bits, which is far more than enough
      # to separate the handful of `.burl` files one person has open and
      # is not a claim of anything cryptographic.
      def self.path_hash(path : String) : String
        Digest::SHA256.hexdigest(Database.expand_path(path))[0, 16]
      end

      # The method-boundary wrapper for a seam that holds a `Database`.
      #
      # Three things, and each of them is a rule somebody would
      # otherwise have to remember at six call sites: the span comes
      # from `Trace.tracer` and nowhere else; the connection state is
      # attached **only** when the body raises; and the caller's
      # exception is re-raised unchanged, so the program a span is
      # measuring is the program that runs without one.
      #
      # `Tracer#span` already re-raises and already records the
      # exception event through the redactor. This adds the §2 half --
      # the state -- and nothing else.
      def self.span(name : String, database : Database,
                    attributes : Burl::OTel::Attributes? = nil, &)
        Trace.tracer.span(name, attributes) do |span|
          identify(span, database.path, database.in_memory?)
          begin
            yield span
          rescue exception
            attach(span, database)
            raise exception
          end
        end
      end

      # Read `database`'s connection state onto `span`.
      #
      # Cheap and total when there is nothing to do: `ConnectionState.of`
      # is never called for a span that is not recording, and never
      # raises when it is (that struct's whole contract).
      def self.attach(span : Burl::OTel::Span, database : Database) : Nil
        return unless span.recording?
        write(span.attributes, ConnectionState.of(database))
      end

      # Just the identity half, for a span that wants to name the file
      # without paying for its state.
      def self.identify(span : Burl::OTel::Span, path : String, in_memory : Bool) : Nil
        return unless span.recording?
        write_identity(span.attributes, path, in_memory)
      end

      # The mapping, as a free function over a state rather than over a
      # `Database`, so a spec can assert what a given state produces
      # without owning a connection.
      def self.write(attributes : Burl::OTel::Attributes, state : ConnectionState) : Nil
        write_identity(attributes, state.path, state.in_memory)

        attributes["burl.db.open_for_ms"] = state.open_for.total_milliseconds.to_i64
        attributes["burl.db.external_changes_seen"] = state.external_changes_seen
        attributes["burl.db.saves_issued"] = state.saves_issued
        attributes["burl.db.compactions_issued"] = state.compactions_issued
        attributes["burl.db.migrated_at_open"] = state.migrated_at_open

        # Inodes are integers about the filesystem, not about what is in
        # the file, and the #563 specimen's signature is exactly a
        # `present: false` sidecar beside an inode that still matches.
        # `to_i64!` rather than `to_i64` because a conversion that
        # raised would take out the one span the crash was going to be
        # named by, for a value no Linux filesystem produces.
        put(attributes, "burl.db.opened_inode", state.opened_inode.try(&.to_i64!))
        put(attributes, "burl.db.current_inode", state.current_inode.try(&.to_i64!))
        put(attributes, "burl.db.inode_replaced", state.inode_replaced?)

        put(attributes, "burl.db.data_version", state.data_version)
        put(attributes, "burl.db.page_size", state.page_size)
        put(attributes, "burl.db.page_count", state.page_count)
        put(attributes, "burl.db.freelist_count", state.freelist_count)
        put(attributes, "burl.db.schema_cookie", state.schema_cookie)
        put(attributes, "burl.db.user_version", state.user_version)
        put(attributes, "burl.db.file_bytes", state.file_bytes)

        attributes["burl.db.wal_present"] = state.wal.present
        put(attributes, "burl.db.wal_bytes", state.wal.bytes)
        attributes["burl.db.shm_present"] = state.shm.present
        put(attributes, "burl.db.shm_bytes", state.shm.bytes)

        put(attributes, "burl.db.freelist_bytes", state.freelist_bytes)
        put(attributes, "burl.db.garbage_bytes", state.garbage_bytes)
        put(attributes, "burl.db.reclaimable_bytes", state.reclaimable_bytes)
        put(attributes, "burl.db.needs_compaction", state.needs_compaction)

        # Field *names*, which are burl's own identifiers and not
        # anybody's data. Emitted only when non-empty, because the
        # whole value of the list is that a reader notices it.
        unless state.unreadable.empty?
          attributes["burl.db.unreadable"] = state.unreadable.map(&.as(Burl::OTel::AttributeValue))
        end
      end

      private def self.write_identity(attributes : Burl::OTel::Attributes,
                                      path : String, in_memory : Bool) : Nil
        attributes["burl.trace.session_id"] = SESSION_ID
        attributes["burl.db.in_memory"] = in_memory
        attributes["burl.db.path_hash"] = path_hash(path)
        attributes["burl.db.path"] = path if paths_permitted?
      end

      # A nil field is *absent* rather than zero or empty. A
      # `ConnectionState` nil means either "this database has none of
      # that" or "the read raised" -- `#unreadable` is what tells them
      # apart -- and both of those are different facts from a zero.
      private def self.put(attributes : Burl::OTel::Attributes, key : String,
                           value : Int64?) : Nil
        attributes[key] = value unless value.nil?
      end

      private def self.put(attributes : Burl::OTel::Attributes, key : String,
                           value : Bool?) : Nil
        attributes[key] = value unless value.nil?
      end
    end
  end
end
