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
    # scenario can reach**. Nothing in burl installs a tracer yet
    # (`Burl::Trace.tracer` is the disabled singleton in every binary as
    # of this commit), so `State::Working`, `State::Rejecting` and every
    # `FailureKind` but `CaUnreadable` are unreachable from a scripted
    # frame — and `CaUnreadable` only because the panel calls
    # `Transport.tls_context` itself, before any socket exists.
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
      def self.line(health : Burl::OTel::Health?,
                    enabled : Bool,
                    refusal : String? = nil,
                    now : Time = Time.utc) : String
        return refusal if refusal
        return "Off" unless enabled
        return "On. Takes effect the next time burl starts." if health.nil?

        case health.state
        in Burl::OTel::State::Unused
          "On. Nothing has been sent yet."
        in Burl::OTel::State::Working
          working(health, now)
        in Burl::OTel::State::Rejecting
          rejecting(health)
        in Burl::OTel::State::Failing
          failing(health)
        end
      end

      # Frame 3 as Paul approved it: `Sending. 1,284 spans, last batch 3s
      # ago.`
      private def self.working(health : Burl::OTel::Health, now : Time) : String
        line = "Sending. #{count(health.sent)} spans"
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
      private def self.rejecting(health : Burl::OTel::Health) : String
        "Sending, but the collector refused #{count(health.rejected)} of them. " \
        "#{count(health.sent)} spans accepted."
      end

      # The diagnosis, then what it cost — and **the second half is
      # omitted rather than emptied when there is nothing to report.**
      # That is what keeps frame 4 exactly as approved: an unreadable CA
      # is refused before an export is ever attempted, so nothing has
      # been dropped and nothing is being retried, and `Nothing is being
      # sent. Retrying.` would contradict itself in one line.
      private def self.failing(health : Burl::OTel::Health) : String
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
      private def self.failure_sentence(health : Burl::OTel::Health) : String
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
          http_sentence(health.last_failure_detail)
        in Burl::OTel::FailureKind::Timeout
          "The collector did not answer in time."
        in Burl::OTel::FailureKind::PartialSuccess
          # Reachable only if something records a partial success as a
          # *failure*, which `Health#record_partial_success` does not do
          # — it sets `State::Rejecting`. Kept honest rather than
          # impossible.
          "The collector refused some of the batch."
        in Burl::OTel::FailureKind::Misconfigured
          # The detail is the refusal `Resolution.protocol_refusal` wrote,
          # which is already a sentence for a person and already clamped
          # to `Health::DETAIL_LIMIT`.
          detail = health.last_failure_detail
          detail.empty? ? "Tracing is configured in a way burl refuses." : detail
        in Burl::OTel::FailureKind::Internal
          "Tracing itself failed: #{health.last_failure_detail}."
        end
      end

      # Frame 6: `The collector answered 400. Check the address scheme is
      # https.`
      #
      # **The status code is read out of the detail string, and that is a
      # gap in `Health` rather than a style choice.** `Transport::Outcome`
      # carries `status : Int32?`; `Health#record_failure` takes a kind
      # and a detail and drops it, so the only place the code survives is
      # the `HTTP nnn` prefix `Transport#http_detail` puts at the front.
      # Matching on prose is what `FailureKind`'s own header warns
      # against, so this does the narrowest possible version of it — an
      # anchored three-digit match — and falls back to the whole detail
      # when it does not match, rather than dropping the one fact a
      # person needs. Giving `Health` a `last_failure_status` would delete
      # this method, and is a decision for whoever owns that record.
      private def self.http_sentence(detail : String) : String
        if match = detail.match(/\AHTTP (\d{3})/)
          "The collector answered #{match[1]}. Check the address scheme is https."
        elsif detail.empty?
          "The collector refused the batch."
        else
          "The collector refused the batch: #{detail}"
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
      private def self.dropped_sentence(health : Burl::OTel::Health) : String
        return "" if health.dropped <= 0
        "#{count(health.dropped)} spans dropped, retrying."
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
