# The exception allowlist: which exception classes may have their
# `message` emitted verbatim, and what everything else gets instead.
#
# **SIGNAL-AGNOSTIC** (ADR-0044 §8). Nothing here knows the word "span";
# a logs exporter recording an exception would use this object
# unchanged. It produces an `Attributes`, and `Tracer` is what attaches
# one to an `exception` event.
#
# ## This file widens a default that is deliberately the private one
#
# `Tracer::DEFAULT_REDACTOR` emits `exception.type` and
# `burl.exception.message_withheld = true`, and no message at all. That
# is what runs when this file is not wired up, when it is misconfigured,
# and when a class is not on the list -- so **the failure direction is
# always "too little detail"**, never somebody's note text leaving the
# machine. ADR-0044 §3 states the asymmetry: an allowlist that is too
# narrow costs somebody an afternoon, and a default that is too wide
# cannot be walked back once the bytes have left.
#
# ## Matching is by exact class NAME, and both halves of that are choices
#
# **By name**, because this shard has zero dependencies (ADR-0044 §5)
# and `Burl::Migrate::Error` is a type in `backend/`, which is not on
# this shard's require path and must not become one. A `String` costs
# the compiler nothing and keeps the seam where the ADR put it.
#
# **Exact**, rather than walking `#ancestors`: a subclass added next
# year inherits its parent's place on the list without anybody reading
# its message. `Burl::Database::CheckpointBusy < SQLite3::Exception` is
# that hazard as a real specimen rather than a hypothetical, and see
# `REFUSED` below for what it does to a blanket entry.
#
# ## Every entry was earned by reading every construction site
#
# An allowlist entry is a claim about *all* the messages a class can
# carry, which is a universal claim about a population that lives in
# another shard and can grow. So the bar for an entry here is: open
# every `raise` of that class in `backend/src` and read the string. The
# three below were admitted that way on 2026-09-24 and the reads are
# recorded next to them, because "I checked" is not re-checkable and a
# line number is.
module Burl
  module OTel
    module Redact
      # Longer than `Health::DETAIL_LIMIT`, and for a different reason:
      # that one is a panel row and this is an attribute in a trace
      # viewer, which wraps. It is still bounded, because an exception
      # message is not a place to discover you have no size limit.
      MESSAGE_LIMIT = 512

      # Set when `MESSAGE_LIMIT` actually cut something, so a reader can
      # tell a message that ends mid-sentence from one that did.
      #
      # A marker appended to the string itself would have been cheaper
      # and is wrong: it makes the attribute's value differ from the
      # exception's message by content that burl invented, which is
      # exactly the kind of quiet edit that gets debugged as a bug in
      # whatever raised.
      TRUNCATED_KEY = "burl.exception.message_truncated"

      # §3's fixed withholding notice, spelled the same way
      # `Tracer::DEFAULT_REDACTOR` spells it. The two must agree: a
      # reader looking at a trace cannot tell which redactor produced an
      # event, so a second spelling would read as a second meaning.
      WITHHELD_KEY = "burl.exception.message_withheld"

      # Classes whose `message` may be emitted verbatim.
      #
      # **`Burl::Migrate::Error` is the entry #563 asked for**, and it
      # is the whole of ADR-0044 §1's `burl.db.migrate` row: *"#542's
      # skew was invisible; this makes it a trace"*. #542's skew is a
      # type mismatch on `objects(hash)`, and the way a migration
      # reports one is `Migrate.check_foreign_keys` raising this. Read
      # 2026-09-24: `backend/src/burl/migrate.cr:942` is the class's
      # **only** construction site, and its message is
      # `"migration left dangling references: "` plus, per violation, a
      # table name, a rowid, a referenced table and a foreign-key index
      # -- burl's own schema and integers. No column values.
      #
      # `Burl::Notes::TooManyNotesError` (`notes.cr:200`, raised at
      # `:503` and `:1311`) and `Burl::ZipWriter::TooManyEntriesError`
      # (`zip_writer.cr:47`, raised at `:58`) are the two limit errors
      # whose entire message is fixed prose plus a count of rows. They
      # are here because a `.burl` hitting the lean-tail ZIP ceiling is
      # a shape a trace should be able to name, and because each has one
      # construction site and one number in it.
      #
      # **`Burl::Database::CheckpointBusy` is NOT here, and that is a
      # departure from what #563 listed.** Read
      # `backend/src/burl/database.cr:99`: its message is built as
      # `"#{@path}: the WAL could not be checkpointed - ..."`, so it
      # carries the **absolute path of the person's notebook**. ADR-0044
      # §3 makes the database path the one hard case and splits it --
      # a stable hash by default, the real path only under
      # `BURL_TRACE_PATHS=1` -- and an allowlisted message is a channel
      # with no such gate on it. `exception.type` already carries the
      # entire diagnostic value of that class (it *is* the finding: the
      # WAL could not be checkpointed), so the message adds the one
      # thing §3 governs and nothing the ticket wanted.
      DEFAULT_ALLOWLIST = [
        "Burl::Migrate::Error",
        "Burl::Notes::TooManyNotesError",
        "Burl::ZipWriter::TooManyEntriesError",
      ]

      # Names that may never be allowlisted, refused at construction.
      #
      # Both are reachable and neither is hypothetical. `Exception` is
      # what Crystal's `raise "some string"` produces, so allowing it
      # allows every free-form message anybody writes.
      # `SQLite3::Exception` is the concrete class sqlite3 raises for
      # **every** engine error, constraint failures included -- and a
      # constraint failure is precisely where SQLite quotes a bound
      # value, which ADR-0044 §3 names as the reason the whole rule
      # exists.
      #
      # This refuses rather than filtering silently, because a name
      # dropped from a list without a word is a configuration somebody
      # believes is in force. It is a short list on purpose and it is
      # not a substitute for reading a class's construction sites; it
      # catches the two mistakes whose blast radius is unbounded.
      REFUSED = [
        "Exception",
        "SQLite3::Exception",
      ]

      # A `Redactor` over `allowlist`.
      #
      # The default is `DEFAULT_ALLOWLIST`; a caller passing its own is
      # how a spec, or a later binary with different needs, narrows or
      # widens it. Widening still goes through `REFUSED`.
      def self.redactor(allowlist : Enumerable(String) = DEFAULT_ALLOWLIST) : Redactor
        allowed = validate(allowlist)

        ->(exception : Exception) {
          attributes = Attributes.new
          attributes["exception.type"] = exception.class.name
          emit_message(attributes, exception, allowed)
          attributes
        }
      end

      # The allowlist as a `Set`, with `REFUSED` applied.
      #
      # Separate from `#redactor` so a caller can be told its
      # configuration is wrong before it builds a `Tracer` around it --
      # ADR-0044 §7's *"a configuration error refuses at the moment it
      # is made"*, applied to this setting rather than to the CA file.
      def self.validate(allowlist : Enumerable(String)) : Set(String)
        allowed = Set(String).new

        allowlist.each do |name|
          if REFUSED.includes?(name)
            raise ArgumentError.new(
              "#{name} may not be allowlisted for exception.message: it is a " \
              "root whose subtree includes messages that quote a bound value " \
              "(ADR-0044 §3). Allowlist the specific class instead."
            )
          end

          allowed << name
        end

        allowed
      end

      private def self.emit_message(attributes : Attributes, exception : Exception, allowed : Set(String)) : Nil
        unless allowed.includes?(exception.class.name)
          attributes[WITHHELD_KEY] = true
          return
        end

        message = exception.message

        # Allowed, and there is genuinely nothing to say. Neither
        # attribute is emitted: `exception.message` is optional in the
        # semantic convention (ADR-0044 §6), and a withholding notice
        # here would claim a redaction that did not happen.
        return if message.nil? || message.empty?

        if message.size > MESSAGE_LIMIT
          attributes["exception.message"] = message[0, MESSAGE_LIMIT]
          attributes[TRUNCATED_KEY] = true
        else
          attributes["exception.message"] = message
        end
      end
    end
  end
end
