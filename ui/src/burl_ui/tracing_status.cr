require "burl-backend/burl/trace"

module Burl
  module UI
    # The Tracing panel's one status sentence, as a pure function of
    # `Burl::OTel::Health` (#563 S6b, ADR-0044 §7).
    #
    # ## Why this is not in `app_tracing.cr`
    #
    # `find.cr` is find's raylib-free half and `task_list.cr` is the task
    # list's, for a reason this file needs more than either of them: the
    # states this sentence exists to describe are states **no render
    # scenario can reach**, so `State::Working`, `State::Rejecting` and
    # every `FailureKind` but `CaUnreadable` are unreachable from a
    # scripted frame — and `CaUnreadable` only because the panel calls
    # `Transport.tls_context` itself, before any socket exists.
    #
    # **The conclusion above is unchanged and the reason for it is not.**
    # This used to say *"Nothing in burl installs a tracer yet
    # (`Burl::Trace.tracer` is the disabled singleton in every binary as
    # of this commit)"*, which was true when written and stopped being
    # true in the commit that merged #563: `ui.cr` installs one, and so
    # do `mcp.cr` and `backend.cr`.
    #
    # What keeps a *scenario* out of those states now is two facts
    # neither of which is about the binaries. The harness gives each
    # scenario a **fresh, nonexistent** `BURL_UI_SETTINGS`, so tracing
    # starts off; and `ui.cr` resolves tracing **above** the
    # `BURL_UI_SCRIPT` replay, on purpose, so a scripted
    # `tracing-toggle` writes `settings.json` and cannot install a
    # tracer in the process it is running in. That ordering is a
    # correctness rule with its own paragraph in `ui.cr`, and
    # `tracing-enabled` is the scenario that found it — it used to
    # perform a real DNS lookup for `collector.example` from inside a
    # suite whose whole value is being hermetic.
    #
    # So: still unreachable, for a reason that now lives in the harness
    # and in one line's position rather than in the absence of a
    # feature. If either of those moves, this paragraph is what expires
    # next.
    #
    # A golden therefore cannot be the instrument here. A spec can:
    # `Health` is a plain object with `#record_success`,
    # `#record_partial_success` and `#record_failure` on it, so
    # `ui/spec/tracing_status_spec.cr` drives the record through its own
    # verbs and reads the sentence back. That is the whole reason this is
    # a module and not a private method — `app_*.cr` is in no spec's
    # require graph.
    #
    # ## It reports the record and never a second copy of it
    #
    # ADR-0044 §7: *"one record ... with three renderings and no second
    # source of truth"*. Everything below is derived from the `Health`
    # handed in; nothing here counts, times or remembers anything.
    module TracingStatus
      # The sentence the panel draws under its fields.
      #
      # `refusal` wins over everything, and that ordering is ADR-0044
      # §7's rule rather than a convenience: a CA path that will not load
      # is refused **at the moment it is typed**, so there is no export
      # attempt for a `Health` to have an opinion about, and the record
      # is legitimately empty while the panel has something to say.
      #
      # `health.nil?` means no live tracer in this process. It is not
      # "off" — the setting may well be on — and saying "Sending" for it
      # would be exactly the claim §7 forbids.
      #
      # Everything below reads one `Health#snapshot`, never the getters:
      # the export fiber records on another thread, and a getter-by-getter
      # read can render a field no record wrote (#569 S2; `Health`'s class
      # note has the case).
      def self.line(health : Burl::OTel::Health?,
                    enabled : Bool,
                    refusal : String? = nil,
                    now : Time = Time.utc) : String
        return refusal if refusal
        return "Off" unless enabled
        return "On. Takes effect the next time burl starts." if health.nil?

        snapshot = health.snapshot
        case snapshot.state
        in Burl::OTel::State::Unused
          "On. Nothing has been sent yet."
        in Burl::OTel::State::Working
          working(snapshot, now)
        in Burl::OTel::State::Rejecting
          rejecting(snapshot)
        in Burl::OTel::State::Failing
          failing(snapshot)
        end
      end

      # Frame 3 as Paul approved it: `Sending. 1,284 spans, last batch 3s
      # ago.`
      private def self.working(health : Burl::OTel::Health::Snapshot, now : Time) : String
        line = "Sending. #{plural(health.sent, "span")}"
        if at = health.last_success_at
          line += ", last batch #{ago(now - at)}"
        end
        line += ". #{count(health.dropped)} dropped." if health.dropped > 0
        line.ends_with?('.') ? line : line + "."
      end

      # HTTP 200 with `partialSuccess` populated. Its own sentence rather
      # than a failure's, because `State::Rejecting` is its own state for
      # exactly this reason (ADR-0044 §6: it MUST NOT be retried) and a
      # sentence that said "retrying" would describe the one thing the
      # exporter deliberately does not do here.
      private def self.rejecting(health : Burl::OTel::Health::Snapshot) : String
        "Sending, but #{count(health.rejected)} of them were rejected by the collector. " \
        "#{plural(health.sent, "span")} accepted."
      end

      # The diagnosis, then what it cost — and **the second half is
      # omitted rather than emptied when there is nothing to report.**
      # That is what keeps frame 4 exactly as approved: an unreadable CA
      # is refused before an export is ever attempted, so nothing has
      # been dropped and nothing is being retried, and `Nothing is being
      # sent. Retrying.` would contradict itself in one line.
      private def self.failing(health : Burl::OTel::Health::Snapshot) : String
        sentence = ensure_period(failure_sentence(health))
        dropped = dropped_sentence(health)
        dropped.empty? ? sentence : "#{sentence} #{dropped}"
      end

      # One sentence per `FailureKind`, and the `case` is exhaustive on
      # purpose: a member added to that enum is a member with no sentence
      # here, and the compiler is the only thing that can say so — this
      # file is reached from a spec, so unlike `app_*.cr` it does at
      # least get compiled by one.
      #
      # **The wordings are the approved wireframes' own** (#563 frames
      # 4–6), not paraphrases: `CaUnreadable` and `TlsVerifyFailed` are
      # "the pair most often confused for each other" in
      # `FailureKind`'s own words, and the whole value of two sentences
      # is that they name two different repairs.
      private def self.failure_sentence(health : Burl::OTel::Health::Snapshot) : String
        case health.last_failure_kind
        in Burl::OTel::FailureKind::None
          # `State::Failing` with no kind is a record nothing in
          # `burl-otel` can produce — every `#record_failure` takes a
          # kind — so this arm exists to be exhaustive rather than to be
          # reached, and says what it saw rather than inventing a cause.
          "Tracing reported a failure with no stated cause."
        in Burl::OTel::FailureKind::CaUnreadable
          "Cannot read that certificate file. Nothing is being sent."
        in Burl::OTel::FailureKind::TlsVerifyFailed
          "The collector's certificate was not accepted by that CA."
        in Burl::OTel::FailureKind::ConnectionFailed
          "Could not reach the collector."
        in Burl::OTel::FailureKind::HttpError
          http_sentence(health.last_failure_status, health.last_failure_detail)
        in Burl::OTel::FailureKind::Timeout
          "The collector did not answer in time."
        in Burl::OTel::FailureKind::PartialSuccess
          # Unreachable from a snapshot, and only because of the lock.
          # Nothing records this kind as a *failure*: a partial outcome
          # goes to `Health#record_partial_success`, which sets
          # `State::Rejecting` (`Exporter#record`). But read field by
          # field while the export fiber records on another thread, as
          # this module did before `Health#snapshot`, a rejecting record
          # followed by a failing one could read as `Failing` with the
          # older record's kind -- this arm. Kept honest rather than
          # impossible.
          "Part of the batch was rejected by the collector."
        in Burl::OTel::FailureKind::Misconfigured
          # The detail is the refusal `Resolution.protocol_refusal` wrote,
          # which is already a sentence for a person and already clamped
          # to `Health::DETAIL_LIMIT`.
          detail = health.last_failure_detail
          detail.empty? ? "Tracing is configured in a way burl rejects." : detail
        in Burl::OTel::FailureKind::Internal
          "Tracing itself failed: #{health.last_failure_detail}."
        end
      end

      # Frame 6: `The collector answered 400. Check the address scheme is
      # https.`
      #
      # **The status is a field now, and this method used to parse it out
      # of prose.** S6b read it back with an anchored `/\AHTTP (\d{3})/`
      # against the prefix `Transport#http_detail` writes, flagged it as
      # a gap in `Health` rather than a style choice, and said so. It was
      # right: `Transport::Outcome` had carried `status : Int32?` all
      # along and `#record_failure` discarded it, so a fact the record
      # already held was being re-derived by one of its readers — a
      # second *derivation*, which is the shape ADR-0044 §7 forbids in
      # the place it is hardest to see. `Health#last_failure_status`
      # carries it and the regex is gone.
      #
      # **The `nil` arm is not a fallback for a match that failed** —
      # there is no match to fail any more. It is the honest rendering of
      # a failure that had no HTTP status at all, which is most of them:
      # a refused connection, a TLS verification failure, a timeout.
      private def self.http_sentence(status : Int32?, detail : String) : String
        if status
          "The collector answered #{status}. Check the address scheme is https."
        elsif detail.empty?
          "Batch rejected by the collector."
        else
          "Batch rejected by the collector: #{detail}"
        end
      end

      # `512 spans dropped, retrying.`, or nothing at all.
      #
      # **"retrying" carries no interval, and the approved frame's
      # `retrying in 30s` is deliberately not reproduced.** The backoff
      # deadline lives on `Exporter` (`#backoff_remaining`), and nothing
      # the panel can reach hands it one — `Burl::Trace` exposes a
      # `Tracer`, and a `Tracer` holds a sink and a `Health`. Printing a
      # number this side could not have measured would be the second
      # source of truth ADR-0044 §7 exists to forbid, over the one field
      # a person would actually act on.
      private def self.dropped_sentence(health : Burl::OTel::Health::Snapshot) : String
        return "" if health.dropped <= 0
        "#{plural(health.dropped, "span")} dropped, retrying."
      end

      # The footer's one line on the first export failure after tracing is
      # enabled (#563, note 201 option A, Paul 2026-09-26): the panel's own
      # sentence for this failure kind, lower-cased and without its stop,
      # between "tracing:" and where the rest of it is. The panel and the
      # footer are two renderings of `Trace.health` (ADR-0044 section 7), so
      # they must not be two wordings of it: this reuses
      # `#failure_sentence` rather than keeping a second table. For a
      # refused connection it is exactly the approved frame's
      # "tracing: could not reach the collector - see Settings > Tracing".
      #
      # It takes a `Snapshot`, like every rendering here (#569 S2), and
      # its caller `TracingNotice#observe` decides whether to show the
      # line off the same snapshot it hands in.
      def self.footer_notice(health : Burl::OTel::Health::Snapshot) : String
        sentence = failure_sentence(health).rstrip.rchop('.')
        sentence = sentence.sub(/\A./) { |c| c.downcase } unless sentence.empty?
        "tracing: #{sentence} - see Settings > Tracing"
      end

      # A sentence ends in a full stop, whoever wrote it. Three of the
      # arms above forward text this module did not compose — a protocol
      # refusal, an exception class name, a scrubbed HTTP body — and a
      # missing stop there runs the next clause into it.
      private def self.ensure_period(sentence : String) : String
        return sentence if sentence.empty?
        sentence.ends_with?('.') ? sentence : "#{sentence}."
      end

      # `1,284`. The delimiter is the wireframe's own.
      private def self.count(n : Int64) : String
        n.format(delimiter: ',')
      end

      # `1 span`, `2 spans`, `1,284 spans`.
      #
      # **Found by driving the real binary, and findable no other way.**
      # The panel read `Sending. 1 spans, last batch 4s ago.` the first
      # time a live tracer put a real `Health` in front of it — and no
      # example anywhere had used a count of one, because every fixture
      # reached for a plausible 512 or 1,284. One is the boundary nobody
      # picks by accident, and a spec suite written from the wireframes
      # inherits the wireframes' own numbers.
      #
      # Only the noun changes, never the number: `#count`'s thousands
      # delimiter is what makes 1,284 readable and was already right.
      private def self.plural(n : Int64, noun : String) : String
        n == 1 ? "#{count(n)} #{noun}" : "#{count(n)} #{noun}s"
      end

      # `3s ago`, `4m ago`, `2h ago`. Coarse on purpose: this line is
      # read to answer "is it still arriving", and a second's precision
      # on an hour-old batch is noise.
      private def self.ago(span : Time::Span) : String
        seconds = span.total_seconds
        # A clock that went backwards between the record and the read is
        # not worth a branch of its own; it reads as "just now", which is
        # what it is.
        return "0s ago" if seconds < 0
        return "#{seconds.to_i}s ago" if seconds < 60
        return "#{(seconds / 60).to_i}m ago" if seconds < 3600
        "#{(seconds / 3600).to_i}h ago"
      end
    end
  end
end
