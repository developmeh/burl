require "../trace"
require "./gate"

module Burl
  module Serve
    # Reports how a router notebook's showing code was used, so the 5
    # minutes it shows for (`Gate::SHOW_FOR`, a hand-set number) can be
    # checked against what happened (Work guidance, "A tool that decides
    # reports its decisions").
    #
    # Two spans. `burl.code.show_ended`: how a showing ended (hidden,
    # expired or shown again), how long it ran, and how many requests its
    # code admitted. `burl.code.not_showing`: a code that arrived while
    # none showed, with the seconds since the last showing ended. Many of
    # those a little after an expiry would mean 5 minutes is too short.
    #
    # Counts and times only: no code, no notebook and no address
    # (ADR-0044 §3).
    module CodeShowTrace
      def self.ended(event : Gate::ShowEnded, show_for : Time::Span) : Nil
        attributes = Burl::OTel::Attributes{
          "burl.code.show_for_s" => show_for.total_seconds.to_i,
          "burl.code.ended_by"   => event.ended_by,
          "burl.code.shown_s"    => event.shown_seconds,
          "burl.code.admitted"   => event.admitted,
        }
        Trace.tracer.span("burl.code.show_ended", attributes) { }
      end

      def self.not_showing(since_end : Int32?, show_for : Time::Span) : Nil
        attributes = Burl::OTel::Attributes{
          "burl.code.show_for_s" => show_for.total_seconds.to_i,
          "burl.code.ever_shown" => !since_end.nil?,
        }
        since_end.try { |seconds| attributes["burl.code.since_end_s"] = seconds }
        Trace.tracer.span("burl.code.not_showing", attributes) { }
      end

      # Hangs both reports on `gate`.
      def self.watch(gate : Gate) : Nil
        show_for = gate.show_for
        gate.on_show_ended = ->(event : Gate::ShowEnded) { ended(event, show_for); nil }
        gate.on_not_showing = ->(since : Int32?) { not_showing(since, show_for); nil }
      end
    end
  end
end
