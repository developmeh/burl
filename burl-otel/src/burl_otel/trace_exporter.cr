# The traces-shaped binding of the generic export runtime.
#
# **TRACES ONLY** (ADR-0044 §8), and it is deliberately the only file in
# which the export path knows what a span is. `exporter.cr` takes its
# encoder as a callable precisely so this file can be three methods and
# a `metrics_exporter.cr` can be three more beside it, rather than the
# runtime growing a signal switch.
#
# It is thin on purpose. Everything that could live in `Exporter` does;
# what is left here is the encoder closure, the signal path, and the
# sink that joins a `Tracer` to a `Queue`.
module Burl
  module OTel
    module TraceExporter
      # An `Exporter(Span)` posting OTLP/JSON to `/v1/traces`.
      #
      # The `resource` is captured by the encoder closure rather than
      # held by the exporter, because the resource is a property of the
      # *encoding* -- a metrics exporter uses the same `Resource` object
      # in a different message shape -- and putting it on the runtime
      # would be the runtime knowing something about the wire.
      def self.build(
        transport : Transport,
        resource : Resource,
        queue : Queue(Span) = Queue(Span).new,
        health : Health = Health.new,
        tick : Time::Span = Exporter::DEFAULT_TICK,
        random : Random = Random.new,
        on_transition : TransitionSink? = nil,
        launch : Proc(Proc(Nil), Nil)? = nil,
      ) : Exporter(Span)
        Exporter(Span).new(
          transport,
          encoder(resource),
          queue: queue,
          health: health,
          tick: tick,
          random: random,
          on_transition: on_transition,
          launch: launch,
        )
      end

      # Spans -> a body and its two counts.
      #
      # `TraceEncoder::Payload#skipped` becomes `EncodedBatch#skipped`,
      # which is the whole of the adaptation and is the reason these two
      # structs are allowed to coexist -- see `EncodedBatch`'s own note
      # on which of them should survive.
      def self.encoder(resource : Resource) : Proc(Array(Span), EncodedBatch)
        ->(spans : Array(Span)) do
          payload = TraceEncoder.encode(spans, resource)
          EncodedBatch.new(payload.body, payload.span_count, payload.skipped)
        end
      end

      # A `Tracer` whose sink is this exporter's queue.
      #
      # The sink is a bare `#export` and nothing else. `Tracer#span`
      # calls it inside `#guard`, so an exception here is already
      # recorded as `FailureKind::Internal` against the same `Health`
      # the exporter writes -- which is why the tracer is handed
      # `exporter.health` rather than a second record. ADR-0044 §7
      # forbids the second one, and this is the line that would
      # otherwise create it.
      def self.tracer(
        exporter : Exporter(Span),
        redactor : Redactor = Tracer::DEFAULT_REDACTOR,
      ) : Tracer
        Tracer.new(->(span : Span) { exporter.export(span) }, redactor, exporter.health)
      end
    end
  end
end
