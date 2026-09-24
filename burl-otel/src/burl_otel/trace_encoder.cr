# Finished spans, as an OTLP/JSON `ExportTraceServiceRequest` body.
#
# **TRACES ONLY** (ADR-0044 §8) for `TraceEncoder`; `OtlpJson` below is
# signal-agnostic and says so in its own comment.
#
# ## The three traps, and why only this file can catch them
#
# ADR-0044 §6 measured Paul's collector against six requests on
# 2026-09-24. Two of the six are things **the specification forbids and
# that collector takes anyway**:
#
#     sent                                    result
#     fully conformant span                   200
#     traceId/spanId as base64                400, length mismatch
#     kind as the enum NAME string            200 -- accepted
#     timeUnixNano as a JSON number           200 -- accepted
#
# So *"his collector returned 200"* is not evidence of conformance, and
# an acceptance criterion resting on one would have blessed a
# non-conformant encoder indefinitely. The hermetic spec asserts the
# JSON **shapes** -- 32 lowercase hex characters, a JSON integer, a JSON
# string -- against the parsed document rather than against a substring
# of the serialised text, and it is the conformance test. The collector
# proves reachability, TLS and arrival, and nothing else.
#
#     traceId/spanId/parentSpanId   lowercase hex, 32 and 16 characters
#     kind, status.code             JSON integers, never the names
#     *UnixNano                     JSON strings, because int64
#     every field name              lowerCamelCase
#
# ## Structure
#
#     {"resourceSpans":[{
#        "resource":{"attributes":[…]},
#        "scopeSpans":[{"scope":{"name":…,"version":…},"spans":[…]}]}]}
#
# One `resourceSpans` and one `scopeSpans`, because one process has one
# resource and this shard is the only instrumentation scope in it.
require "json"

module Burl
  module OTel
    # The pieces of the Protobuf JSON Mapping that are not about traces.
    #
    # **This is SIGNAL-AGNOSTIC and it is housed in a TRACES ONLY file**,
    # which is a compromise recorded rather than hidden. ADR-0044 §8's
    # split puts the attribute vocabulary in `attributes.cr` and
    # deliberately keeps JSON out of it -- *"this file is the
    # vocabulary; the wire format is somebody else's"* -- and the wire
    # format for an `AnyValue` is the same for metrics and logs as it is
    # for spans. The honest home is a `json_encoding.cr` beside
    # `transport.cr`, and the day a second encoder exists this module
    # should move there rather than being copied. Until then a fourth
    # file would be a file with one reader.
    module OtlpJson
      # `{"key": k, "value": {<type>: v}}`, which is OTLP's `KeyValue`.
      def self.attributes(json : JSON::Builder, attributes : Attributes) : Nil
        json.array do
          attributes.each do |key, value|
            json.object do
              json.field("key", key)
              json.field("value") { self.value(json, value) }
            end
          end
        end
      end

      # OTLP's `AnyValue`: a one-key object naming the type.
      #
      # **`intValue` is itself a JSON string**, which is the int64 rule
      # applied one level deeper than anybody expects -- the field is
      # inside a value object rather than on the message, and it is the
      # same rule.
      def self.value(json : JSON::Builder, value : AttributeValue) : Nil
        json.object do
          case value
          when String
            json.field("stringValue", value)
          when Bool
            json.field("boolValue", value)
          when Int64
            json.field("intValue", int64(value))
          when Float64
            json.field("doubleValue", value)
          when Array(AttributeValue)
            json.field("arrayValue") do
              json.object do
                json.field("values") do
                  json.array { value.each { |element| self.value(json, element) } }
                end
              end
            end
          end
        end
      end

      # An int64 field, as the string the mapping requires.
      #
      # It is one line and it is a named method so that every 64-bit
      # field in this shard goes through one place. The failure mode it
      # exists to stop is silent: a bare `json.field("x", n)` emits a
      # JSON number, Paul's collector accepts it, and nothing anywhere
      # says otherwise.
      def self.int64(value : Int64) : String
        value.to_s
      end

      # A span or trace id, as the lowercase hex OTLP wants rather than
      # the base64 the standard mapping would give.
      #
      # `Bytes#hexstring` is lowercase and fixed width, so a 16-byte
      # trace id is 32 characters and an 8-byte span id is 16. Nothing
      # pads or validates here: the widths are `Span::TRACE_ID_BYTES`
      # and `Span::SPAN_ID_BYTES` at construction, and a check that
      # cannot fail is one this repo would rather not write.
      def self.id(bytes : Bytes) : String
        bytes.hexstring
      end
    end

    # Spans to a request body.
    module TraceEncoder
      # The instrumentation scope: this shard, at this shard's version.
      # `Resource`'s `telemetry.sdk.*` says the same thing for the
      # process; the scope says it for the spans in this one message,
      # which is what a viewer groups by.
      SCOPE_NAME = "burl-otel"

      # A body, and what went into it.
      #
      # `span_count` is here because the caller has to tell `Health` how
      # many were accepted and cannot get that from the array it handed
      # in -- `skipped` may have removed some. Two numbers that must
      # agree, returned together, rather than a count the caller
      # recomputes with the encoder's own rule.
      struct Payload
        getter body : String
        getter span_count : Int32
        getter skipped : Int32

        def initialize(@body : String, @span_count : Int32, @skipped : Int32)
        end

        def empty? : Bool
          @span_count.zero?
        end
      end

      # An unfinished span is **skipped, not encoded and not raised on**.
      #
      # `Span#end_unix_nano` is `nil` until `#finish`, and `Span`'s own
      # comment says the encoder must not be handed one and that this is
      # how it can tell. Raising would lose the whole batch to one bad
      # member on a path whose fourth property is that it cannot crash
      # the application; encoding it would mean inventing an end
      # timestamp, which is worse than dropping the span because the
      # duration would then be a plausible lie. The count comes back in
      # `Payload#skipped` so the caller can record it as a drop.
      def self.encode(
        spans : Array(Span),
        resource : Resource,
        scope_name : String = SCOPE_NAME,
        scope_version : String = VERSION,
      ) : Payload
        encodable = spans.select(&.ended?)
        skipped = spans.size - encodable.size

        body = JSON.build do |json|
          json.object do
            json.field("resourceSpans") do
              json.array do
                json.object do
                  json.field("resource") do
                    json.object do
                      json.field("attributes") { OtlpJson.attributes(json, resource.attributes) }
                    end
                  end

                  json.field("scopeSpans") do
                    json.array do
                      json.object do
                        json.field("scope") do
                          json.object do
                            json.field("name", scope_name)
                            json.field("version", scope_version)
                          end
                        end

                        json.field("spans") do
                          json.array { encodable.each { |span| self.span(json, span) } }
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end

        Payload.new(body, encodable.size, skipped)
      end

      # One OTLP `Span`.
      #
      # Optional fields are **omitted** rather than emitted at their
      # protobuf defaults: `parentSpanId` when there is no parent,
      # `events` when there are none, `status` when it is `Unset`. The
      # mapping permits both, and omitting keeps a body a person reads
      # in a terminal short enough to read.
      private def self.span(json : JSON::Builder, span : Span) : Nil
        json.object do
          json.field("traceId", OtlpJson.id(span.trace_id))
          json.field("spanId", OtlpJson.id(span.span_id))

          if parent = span.parent_span_id
            json.field("parentSpanId", OtlpJson.id(parent))
          end

          json.field("name", span.name)

          # An INTEGER. `SpanKind`'s members carry OTLP's own wire
          # numbers, so this reads `#value` and cannot drift from them;
          # a `#to_s` here would emit `"Internal"`, which is not even
          # the name string the standard mapping would have permitted.
          json.field("kind", span.kind.value)

          # STRINGS, both of them: `startTimeUnixNano` and
          # `endTimeUnixNano` are `fixed64`.
          json.field("startTimeUnixNano", OtlpJson.int64(span.start_unix_nano))
          json.field("endTimeUnixNano", OtlpJson.int64(span.end_unix_nano || span.start_unix_nano))

          json.field("attributes") { OtlpJson.attributes(json, span.attributes) }

          unless span.events.empty?
            json.field("events") do
              json.array do
                span.events.each do |event|
                  json.object do
                    json.field("timeUnixNano", OtlpJson.int64(event.time_unix_nano))
                    json.field("name", event.name)
                    json.field("attributes") { OtlpJson.attributes(json, event.attributes) }
                  end
                end
              end
            end
          end

          unless span.status_code.unset?
            json.field("status") do
              json.object do
                json.field("message", span.status_description) unless span.status_description.empty?
                # An INTEGER, same rule as `kind`.
                json.field("code", span.status_code.value)
              end
            end
          end
        end
      end
    end
  end
end
