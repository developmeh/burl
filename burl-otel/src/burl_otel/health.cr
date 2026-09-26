# Whether tracing is actually working, as one mutable record.
#
# **SIGNAL-AGNOSTIC** (ADR-0044 §8). A metrics exporter records into the
# same object, because the question a person asks is "is my telemetry
# arriving", not "is my trace telemetry arriving".
module Burl
  module OTel
    # Why an export failed, as an enum rather than a string.
    #
    # ADR-0044 §7 gives this record three renderings -- the Tracing
    # panel, one footer line, and a stderr line for `burl-mcp` and the
    # CLI, which have no panel -- and a string would mean three places
    # deciding what "TLS" means by matching on prose. The detail string
    # beside it is for a person; this is what code branches on.
    enum FailureKind
      # No failure has been recorded. Distinct from a failure whose kind
      # we could not work out -- there is no such member, on purpose: a
      # transport that cannot classify its own error should get a member
      # added rather than reach for a catch-all that tells the panel
      # nothing.
      None

      # The CA file is missing, unreadable, or not a certificate.
      # ADR-0044 §7 makes this one refuse at the moment the setting is
      # made rather than at export time, so in a correctly wired burl a
      # person should never see it -- it is here for the paths that have
      # no panel to refuse in.
      CaUnreadable

      # The server presented a certificate this machine will not verify.
      # Kept separate from `CaUnreadable` because the two have opposite
      # repairs -- one is a path to fix, the other is a certificate --
      # and they are the pair most often confused for each other.
      TlsVerifyFailed

      # Refused, unreachable, DNS, reset: the collector was not there.
      ConnectionFailed

      # A 4xx or 5xx. The status code goes in the detail string.
      #
      # ADR-0044 §6: the *body* of one of these is a protobuf `Status`
      # message even for a JSON request, so the detail is built from the
      # status line and never from a parse of the body. A parse failure
      # reported as the reason the export failed is the trap that rule
      # exists to stop.
      HttpError

      # The request exceeded `OTEL_EXPORTER_OTLP_TIMEOUT`.
      Timeout

      # HTTP 200 with `partialSuccess` populated: the collector took
      # some spans and rejected others. ADR-0044 §6 -- this MUST NOT be
      # retried, and `State::Rejecting` is what keeps it distinguishable
      # from a failure at every point that reads this record.
      PartialSuccess

      # A configuration this exporter refuses rather than silently
      # downgrades -- `OTEL_EXPORTER_OTLP_PROTOCOL` of `grpc` or
      # `http/protobuf`, which ADR-0044 §6 lists as a stated
      # non-conformance and requires be refused loudly with the reason.
      Misconfigured

      # The SDK itself raised where it had no business raising: a
      # caller-supplied sink or redactor that threw. It is recorded
      # rather than logged because there is no logging in this shard at
      # all, and swallowed rather than propagated because a telemetry
      # failure must not replace the application's own exception.
      Internal
    end

    # What a rendering should say, in one word.
    #
    # Derived state would be cheaper to store and worse to read: the
    # rule "failing if the last failure is later than the last success"
    # is right until a partial success arrives, which sets both. So the
    # state is written by whichever `#record_*` ran last, and the
    # timestamps stay what their names say they are.
    enum State
      # Nothing has been exported and nothing has failed. The honest
      # rendering of a burl that was started with tracing on and has not
      # yet had anything to send.
      Unused

      # The last export attempt was accepted in full.
      Working

      # The last export was accepted in part. Not a failure -- retrying
      # it would be a storm against a collector that is working -- and
      # not health either.
      Rejecting

      # The last export attempt failed.
      Failing
    end

    # Told that `Health#state` has just CHANGED, and handed the record
    # that changed.
    #
    # **ADR-0044 §7's third rendering, and the only one of the three with
    # nowhere to draw.** The panel and the footer are read off `Health`
    # whenever somebody looks; `burl-mcp` and the CLI have no panel and
    # no footer, so the only moment either of them can say anything is
    # the moment the answer changes. Hence an edge and not a poll.
    #
    # **It is an EDGE, and that is the property most easily got wrong.**
    # A collector that is down stays down: a hook called per failed
    # export would print a line every few seconds for as long as the
    # outage lasted, which is a log rather than a signal. The edge is
    # `#transition`'s own comparison and nothing else -- this record is
    # the single source of truth ADR-0044 §7 forbids a second of, and
    # nothing keeps a parallel copy of the last state to compare
    # against.
    #
    # It is handed the whole `Health` rather than a state, a kind and a
    # detail, for the same reason: three arguments assembled at the call
    # site would be a second, lossier copy of a record the callee can
    # already read.
    #
    # It runs on whichever fiber recorded -- the export fiber for an
    # export, the caller's own fiber for a `Tracer#guard` failure. A
    # sink that blocks stalls that fiber and nothing else; a sink that
    # raises is caught, in `#transition`.
    alias TransitionSink = Proc(Health, Nil)

    # Sent, dropped, rejected, when it last worked, when it last did
    # not, and why.
    #
    # **There is one of these per process and ADR-0044 §7 forbids a
    # second.** Tracing that has quietly stopped is worse than tracing
    # that is off, and the way that happens is two records disagreeing
    # about whether it is working while each is internally consistent.
    #
    # ## Writers are serialised, and so is every rendering
    #
    # There are two writers, and since #569 S2 they can be on two OS
    # threads: the export fiber (in burl-ui, in the `burl-network`
    # context) and `Tracer#guard` on whichever fiber traced (the frame).
    # Every `#record_*` updates several fields and `#transition` compares
    # and then assigns, so two writers interleaving would lose a count or
    # an edge. One `Mutex` makes each record a single step.
    #
    # **A reader that renders takes `#snapshot`, which copies every field
    # under the same lock.** Reading the getters one at a time from
    # another thread is not merely a frame of mixed records: it can read
    # a field no record ever wrote. `last_success_at`, `last_failure_at`
    # and `last_failure_status` are unions, and a Crystal union is two
    # stores, the type id and then the payload -- and storing `nil`
    # writes only the type id, leaving the old payload in place (the
    # compiler's `codegen/unions.cr`). So an HTTP 502, then a refused
    # connection (`nil`), then a 503 caught between its two stores, reads
    # as "The collector answered 502": a status from two failures back.
    # `TracingStatus.line` (the Tracing panel, and the manifest's
    # `status`, which is the sentence as drawn) and
    # `Burl::Trace.transition_line` (the stderr line) each render from
    # one snapshot.
    #
    # The getters stay, for specs and for a lone field read on its own:
    # the manifest's `state` reads `#state`, an enum held in one plain
    # word that it pairs with nothing.
    #
    # **The sink runs after the lock is released**, so a sink that reads
    # this record, or even records into it, cannot deadlock on it. The
    # cost is that two writers on two threads can deliver their edges in
    # either order. Each sink call reads `#state` when it runs, so it
    # reports the state as it is then.
    class Health
      @lock = Mutex.new

      # Spans (or points) the collector accepted.
      getter sent : Int64 = 0_i64

      # Items the queue threw away for want of room, accumulated across
      # the life of the process. `Queue#take_dropped` zeroes its own
      # counter when this one is incremented, so the two do not
      # double-count: the queue's is "since the last successful export",
      # this one is "ever".
      getter dropped : Int64 = 0_i64

      # Items the collector itself refused, from `partialSuccess`.
      getter rejected : Int64 = 0_i64

      # Items that left the queue, were encoded, were POSTed, and did
      # not arrive -- because the POST failed after `Transport` had
      # exhausted its own retries.
      #
      # **It is a third loss, and the other two could not carry it.**
      # `#dropped` is what the *queue* discarded for want of room, which
      # is a loss that happens before anything is sent; `#rejected` is
      # what a *working* collector refused out of a batch it accepted.
      # A batch drained and then lost to a refused connection is neither,
      # and before this it showed only as `State::Failing` plus a
      # `last_failure` -- so "tracing stopped working" was reportable
      # and "and took 4,096 spans with it" was not.
      #
      # That gap is ADR-0044 §7's own subject one layer in. §7 is about
      # the record not lying about whether telemetry gets through, and a
      # record that can say *failing* but not *how much was lost while
      # failing* understates every outage by exactly the amount that
      # matters.
      #
      # Counted once per batch, on the failure arm of `Exporter#record`
      # only. The items are gone at that point: `Queue#drain` removed
      # them and nothing puts them back, so there is no later arm that
      # could count the same span twice.
      getter lost : Int64 = 0_i64

      getter last_success_at : Time? = nil
      getter last_failure_at : Time? = nil
      getter last_failure_kind : FailureKind = FailureKind::None

      # One short line for a person, and **never content** (ADR-0044
      # §3). A status line, an exception class name, a path the person
      # typed into the settings panel themselves: yes. Anything that
      # came out of their notebook: no. The callers own that -- this
      # field cannot enforce it -- and it is capped only so that a panel
      # row stays a row.
      getter last_failure_detail : String = ""

      # The HTTP status of the last failure, when it had one.
      #
      # **This field exists because its absence forced a reader to parse
      # prose.** `Transport::Outcome` has carried `status : Int32?` all
      # along; `#record_failure` took a kind and a detail and dropped it,
      # so the only surviving copy of the code was the `HTTP nnn` prefix
      # `Transport#http_detail` writes at the front of the detail string
      # -- and the Tracing panel was reading it back out with an anchored
      # regex in order to say *"the collector answered 400"*.
      #
      # That is the shape ADR-0044 §7 forbids, in the place it is hardest
      # to see: not a second record, but a second **derivation** of a
      # fact this record already had and discarded. A detail string is
      # for a person to read; a number a UI branches on is a field.
      #
      # `nil` for every failure that is not an HTTP response -- a refused
      # connection, a TLS verification failure, a timeout, an internal
      # error -- which is most of them, and is why it is nilable rather
      # than zero. A zero would have to mean "no status" while sorting
      # and comparing as one.
      getter last_failure_status : Int32? = nil

      getter state : State = State::Unused

      # Called once on each change of `#state`, with this record.
      #
      # **It lives here rather than on `Exporter`, and moving it was a
      # bug fix rather than tidying.** `Exporter` used to own the sink
      # and fire it from `#record`, which is right for every transition
      # an *export* causes and reaches none of the others -- and there
      # is a second writer. `Tracer#guard` records a
      # `FailureKind::Internal` against this same record when a redactor
      # or a span sink throws, through `TraceExporter.tracer`, which
      # hands the tracer `exporter.health` precisely so there is one
      # record. So a broken redactor moved `#state` to `Failing` with no
      # stderr line and no panel transition: the record knew, and the
      # only thing that tells anybody was wired to the other writer.
      #
      # Hanging it on the record makes *every transition is reported* a
      # property of `#transition` rather than of five call sites
      # remembering to write `report_transition if`. The next writer
      # gets it without knowing it exists -- which is the point, since
      # `Tracer` was the second writer and arrived in the same lane as
      # the first.
      #
      # It is a `property` as well as a constructor argument because
      # `Exporter` is routinely handed a `Health` somebody else built
      # (`TraceExporter.build` takes one) while the sink is supplied to
      # the *exporter*. `Exporter#initialize` installs it before
      # anything that can record, so the constructor's own
      # unresolvable-name transition is still reported.
      property on_transition : TransitionSink? = nil

      def initialize(@on_transition : TransitionSink? = nil)
      end

      # Every field of this record, copied in one step under `@lock`.
      # See the class note for why a rendering must read this rather than
      # the getters.
      record Snapshot,
        sent : Int64,
        dropped : Int64,
        rejected : Int64,
        lost : Int64,
        last_success_at : Time?,
        last_failure_at : Time?,
        last_failure_kind : FailureKind,
        last_failure_detail : String,
        last_failure_status : Int32?,
        state : State

      def snapshot : Snapshot
        @lock.synchronize do
          Snapshot.new(
            sent: @sent,
            dropped: @dropped,
            rejected: @rejected,
            lost: @lost,
            last_success_at: @last_success_at,
            last_failure_at: @last_failure_at,
            last_failure_kind: @last_failure_kind,
            last_failure_detail: @last_failure_detail,
            last_failure_status: @last_failure_status,
            state: @state)
        end
      end

      # The longest a detail string may be. A failure detail is read in
      # a footer line and a panel row, both of which are one line.
      DETAIL_LIMIT = 200

      # Every `#record_*` returns whether it changed `#state`, because
      # ADR-0044 §7 wants a stderr line *on each working/failing
      # transition* and a footer line on the *first* failure -- both of
      # which are edges, and an edge cannot be derived from the record
      # after the fact without a second copy of it, which §7 forbids.
      def record_success(sent : Int, dropped : Int = 0) : Bool
        changed = @lock.synchronize do
          @sent += sent.to_i64
          @dropped += dropped.to_i64
          @last_success_at = Time.utc
          transition(State::Working)
        end
        report(changed)
      end

      # HTTP 200 with spans refused. `sent` is what was accepted, so the
      # caller subtracts rather than this method guessing which of the
      # two numbers it was handed.
      def record_partial_success(sent : Int, rejected : Int, detail : String = "", dropped : Int = 0) : Bool
        changed = @lock.synchronize do
          @sent += sent.to_i64
          @rejected += rejected.to_i64
          @dropped += dropped.to_i64
          @last_success_at = Time.utc
          @last_failure_at = Time.utc
          @last_failure_kind = FailureKind::PartialSuccess
          @last_failure_detail = Health.clamp(detail)
          transition(State::Rejecting)
        end
        report(changed)
      end

      # `lost` is how many items this failure took with it -- a batch
      # already drained, encoded and POSTed. **It is a parameter here
      # rather than a `#record_lost` beside `#record_dropped`, and that
      # is deliberate**: a separate call makes it possible to record the
      # failure and forget the loss, which is precisely the shape of the
      # gap this field closes. Every failure that lost nothing says so
      # by leaving it at its default, and there is no arm that can
      # silently mean 0 without having written it.
      def record_failure(kind : FailureKind, detail : String = "",
                         status : Int32? = nil, lost : Int = 0) : Bool
        changed = @lock.synchronize do
          @last_failure_at = Time.utc
          @last_failure_kind = kind
          @last_failure_detail = Health.clamp(detail)
          # Assigned unconditionally, INCLUDING the nil. A status left over
          # from an earlier HTTP failure, sitting beside a fresh
          # connection-refused, would be a field describing one failure and
          # a kind describing another -- and a panel would render the pair.
          @last_failure_status = status
          @lost += lost.to_i64
          transition(State::Failing)
        end
        report(changed)
      end

      # Drops recorded without an export having succeeded.
      #
      # `#record_success`'s ride-along is the ordinary path and ADR-0044
      # §3's stated one. It is not sufficient on its own: during an
      # outage no export succeeds, so a queue overflowing for a
      # fortnight would report `dropped == 0` here the whole time, and
      # "it stopped working and lost nothing" is exactly the reading
      # ADR-0044 §7 exists to prevent.
      #
      # **Double counting is prevented by `Queue#take_dropped` zeroing
      # its own counter, not by these two methods knowing about each
      # other.** Whoever is reporting takes the count once and passes it
      # to exactly one of them; the exporter is the only thing that ever
      # calls either.
      def record_dropped(count : Int) : Nil
        @lock.synchronize { @dropped += count.to_i64 }
        nil
      end

      def ever_succeeded? : Bool
        !@last_success_at.nil?
      end

      def ever_failed? : Bool
        !@last_failure_at.nil?
      end

      def self.clamp(detail : String) : String
        return detail if detail.size <= DETAIL_LIMIT
        detail[0, DETAIL_LIMIT]
      end

      # The one edge in the shard. Every `#record_*` that can change
      # `#state` goes through here, under the lock, which is what makes
      # "exactly once per change" a property of this method rather than
      # of every caller's care. It says whether the state changed, and
      # `#report` fires the sink on that answer once the lock is released.
      private def transition(to : State) : Bool
        changed = @state != to
        @state = to
        changed
      end

      # The one place `on_transition` fires, and never under `@lock` (see
      # the class note).
      #
      # **A sink that raises is swallowed, and the two alternatives were
      # both worse.** Letting it out would make a *reporter's* failure
      # into a fact about the thing it reports -- on the export path it
      # would kill the export fiber, and on `Tracer#guard`'s path it
      # would escape into somebody's traced block, replacing their
      # exception with the telemetry's. Recording a
      # `FailureKind::Internal` instead would make this record say
      # tracing is failing when exports are arriving perfectly well,
      # and §7's whole subject is that record not lying about whether
      # telemetry gets through. There is nowhere else for it to go:
      # there is no logging in this shard, on purpose (`burl-mcp`'s
      # stdout is a protocol).
      #
      # The sinks this is written for are one `IO#puts` each.
      #
      # `@state` is assigned before the sink runs, so a sink reading
      # `health.state` sees the state it is being told about, and a sink
      # that raises still leaves the record correct.
      private def report(changed : Bool) : Bool
        if changed && (sink = @on_transition)
          begin
            sink.call(self)
          rescue
            # Deliberately empty -- see above.
          end
        end

        changed
      end
    end
  end
end
