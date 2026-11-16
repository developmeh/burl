require "./spec_helper"

# **This suite is the conformance test, and Paul's collector is not.**
#
# ADR-0044 §6 measured six requests against it on 2026-09-24 and **two
# of the six were things the specification forbids and that collector
# took anyway**: `kind` as the enum name string came back 200, and a
# `timeUnixNano` sent as a JSON number came back 200. So an acceptance
# criterion resting on a 200 from lenovo-server would have blessed a
# non-conformant encoder indefinitely.
#
# Which decides how every example below is written: they assert on the
# **parsed** document's types -- `JSON::Any#raw` being an `Int64` or a
# `String` -- and never on a substring of the serialised text. A
# `body.should contain(%("kind":1))` would pass for
# `{"kind":1}` and for `{"kind":"1"}` with equal enthusiasm once
# somebody reformats, and it would say nothing at all about the type a
# receiver parses out.
private def fixed_span(
  name : String = "burl.db.save",
  kind : Burl::OTel::SpanKind = Burl::OTel::SpanKind::Internal,
  parent : Bytes? = nil,
  attributes : Burl::OTel::Attributes? = nil,
  elapsed : Time::Span = 5.milliseconds,
) : Burl::OTel::Span
  started = Time.instant
  span = Burl::OTel::Span.new(
    name,
    kind: kind,
    attributes: attributes,
    trace_id: Bytes[0x4b, 0xf9, 0x2f, 0x35, 0x77, 0xb3, 0x4d, 0xa6,
      0xa3, 0xce, 0x92, 0x9d, 0x0e, 0x0e, 0x47, 0x36],
    span_id: Bytes[0x00, 0xf0, 0x67, 0xaa, 0x0b, 0xa9, 0x02, 0xb7],
    parent_span_id: parent,
    start_at: Time.utc(2026, 9, 24, 12, 0, 0),
    start_monotonic: started,
  )
  span.finish(started + elapsed)
  span
end

private def encode_one(span : Burl::OTel::Span) : JSON::Any
  resource = Burl::OTel::Resource.new("burl-ui", "1.45.2", "fixed-instance", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
  JSON.parse(Burl::OTel::TraceEncoder.encode([span], resource).body)
end

private def first_span(document : JSON::Any) : JSON::Any
  document["resourceSpans"][0]["scopeSpans"][0]["spans"][0]
end

describe Burl::OTel::TraceEncoder do
  describe "the envelope" do
    it "nests resourceSpans -> scopeSpans -> spans, one of each" do
      document = encode_one(fixed_span)

      document["resourceSpans"].as_a.size.should eq(1)
      document["resourceSpans"][0]["scopeSpans"].as_a.size.should eq(1)
      first_span(document)["name"].as_s.should eq("burl.db.save")
    end

    it "names the instrumentation scope as this shard at this shard's version" do
      scope = encode_one(fixed_span)["resourceSpans"][0]["scopeSpans"][0]["scope"]

      scope["name"].as_s.should eq("burl-otel")
      scope["version"].as_s.should eq(Burl::OTel::VERSION)
    end

    it "carries the resource's attributes as OTLP KeyValues" do
      attributes = encode_one(fixed_span)["resourceSpans"][0]["resource"]["attributes"].as_a
      keys = attributes.map { |entry| entry["key"].as_s }

      keys.should contain("service.name")
      keys.should contain("telemetry.sdk.name")

      sdk = attributes.find { |entry| entry["key"].as_s == "telemetry.sdk.name" }.not_nil!
      sdk["value"]["stringValue"].as_s.should eq("burl-otel")
    end
  end

  describe "ids" do
    # MUTATION TARGET. ADR-0044 §6: base64 is what a generic
    # proto-to-JSON step gives and it is the one trap the collector
    # actually catches -- 400, `ID.UnmarshalJSONIter: length mismatch`.
    # It is asserted here anyway, because a rule enforced only by
    # somebody's LAN is a rule that moves when his LAN does.
    it "emits traceId and spanId as lowercase hex of exactly 32 and 16 characters" do
      span = first_span(encode_one(fixed_span))

      trace_id = span["traceId"].as_s
      span_id = span["spanId"].as_s

      trace_id.should match(/\A[0-9a-f]{32}\z/)
      span_id.should match(/\A[0-9a-f]{16}\z/)
      trace_id.should eq("4bf92f3577b34da6a3ce929d0e0e4736")
      span_id.should eq("00f067aa0ba902b7")
    end

    it "keeps a leading zero byte rather than trimming it" do
      # `00f067aa0ba902b7` begins with a zero byte on purpose. An
      # encoder that went through an integer somewhere would render 15
      # characters here, which is a length the collector rejects and a
      # difference no eye catches in a body.
      first_span(encode_one(fixed_span))["spanId"].as_s.size.should eq(16)
    end

    it "omits parentSpanId on a root and emits hex on a child" do
      root = first_span(encode_one(fixed_span))
      root["parentSpanId"]?.should be_nil

      child = first_span(encode_one(fixed_span(parent: Bytes[0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77])))
      child["parentSpanId"].as_s.should eq("0011223344556677")
    end
  end

  describe "enums" do
    # MUTATION TARGET, AND THE ONE THAT MATTERS MOST. Paul's collector
    # returns **200** for `"kind": "SPAN_KIND_INTERNAL"`, so this
    # example is the only thing in the project that can catch it. The
    # assertion is on `#raw` being an `Int64` rather than on `as_i`,
    # because `as_i` on a JSON string raises -- which would still fail,
    # but with "expected Int64, not String" from inside the parser
    # rather than a sentence naming the rule.
    it "emits kind as a JSON integer and never the enum name string" do
      kind = first_span(encode_one(fixed_span(kind: Burl::OTel::SpanKind::Client)))["kind"]

      kind.raw.should be_a(Int64)
      kind.as_i.should eq(3)
    end

    it "emits status.code as a JSON integer" do
      span = fixed_span
      span.set_status(Burl::OTel::StatusCode::Error, "Burl::Migrate::Error")
      status = first_span(encode_one(span))["status"]

      status["code"].raw.should be_a(Int64)
      status["code"].as_i.should eq(2)
      status["message"].as_s.should eq("Burl::Migrate::Error")
    end

    it "omits status entirely when it is Unset" do
      first_span(encode_one(fixed_span))["status"]?.should be_nil
    end
  end

  describe "64-bit integers" do
    # MUTATION TARGET. Paul's collector returns **200** for a bare
    # number here too.
    it "emits startTimeUnixNano and endTimeUnixNano as JSON strings" do
      span = first_span(encode_one(fixed_span))

      span["startTimeUnixNano"].raw.should be_a(String)
      span["endTimeUnixNano"].raw.should be_a(String)

      # And they are still the right numbers: a rule satisfied by
      # quoting the wrong value is not the rule.
      start_nanos = span["startTimeUnixNano"].as_s.to_i64
      end_nanos = span["endTimeUnixNano"].as_s.to_i64
      start_nanos.should eq(Time.utc(2026, 9, 24, 12, 0, 0).to_unix_ns.to_i64)
      (end_nanos - start_nanos).should eq(5_000_000_i64)
    end

    it "emits an event's timeUnixNano as a JSON string" do
      span = fixed_span
      span.add_event("exception")
      event = first_span(encode_one(span))["events"][0]

      event["timeUnixNano"].raw.should be_a(String)
      event["name"].as_s.should eq("exception")
    end

    it "emits an integer attribute's intValue as a JSON string, one level deeper than anyone expects" do
      attributes = Burl::OTel::Attributes.new
      attributes["burl.db.page_count"] = 512

      value = first_span(encode_one(fixed_span(attributes: attributes)))["attributes"][0]["value"]

      value["intValue"].raw.should be_a(String)
      value["intValue"].as_s.should eq("512")
    end
  end

  describe "attribute values" do
    it "picks the right one-key value object for every member of the vocabulary" do
      attributes = Burl::OTel::Attributes.new
      attributes["s"] = "text"
      attributes["b"] = true
      attributes["i"] = 7
      attributes["d"] = 1.5
      attributes["a"] = ["one", 2_i64] of Burl::OTel::AttributeValue

      encoded = first_span(encode_one(fixed_span(attributes: attributes)))["attributes"].as_a
      by_key = encoded.to_h { |entry| {entry["key"].as_s, entry["value"]} }

      by_key["s"]["stringValue"].as_s.should eq("text")
      by_key["b"]["boolValue"].as_bool.should be_true
      by_key["i"]["intValue"].as_s.should eq("7")
      by_key["d"]["doubleValue"].as_f.should eq(1.5)

      values = by_key["a"]["arrayValue"]["values"].as_a
      values[0]["stringValue"].as_s.should eq("one")
      values[1]["intValue"].as_s.should eq("2")
    end

    it "keeps insertion order, so a body is diffable against itself" do
      attributes = Burl::OTel::Attributes.new
      attributes["z"] = 1
      attributes["a"] = 2
      attributes["m"] = 3

      keys = first_span(encode_one(fixed_span(attributes: attributes)))["attributes"].as_a.map { |e| e["key"].as_s }
      keys.should eq(["z", "a", "m"])
    end

    it "emits an empty attributes array rather than omitting the field" do
      first_span(encode_one(fixed_span))["attributes"].as_a.should be_empty
    end
  end

  describe "field names" do
    it "are lowerCamelCase throughout, with no snake_case anywhere in the body" do
      span = fixed_span(parent: Bytes[1, 2, 3, 4, 5, 6, 7, 8])
      span.set_status(Burl::OTel::StatusCode::Error, "boom")
      span.add_event("exception")

      resource = Burl::OTel::Resource.new("burl-ui", "1.45.2", "i", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
      body = Burl::OTel::TraceEncoder.encode([span], resource).body

      # Every KEY in the document, gathered recursively. Asserting on
      # the keys rather than on the raw text is what keeps the
      # `service.name` and `telemetry.sdk.language` attribute *values*
      # -- which legitimately contain dots and would defeat a grep for
      # an underscore over the whole body -- out of the population.
      keys = [] of String
      collect = uninitialized JSON::Any -> Nil
      collect = ->(node : JSON::Any) do
        if hash = node.as_h?
          hash.each do |key, value|
            keys << key
            collect.call(value)
          end
        elsif array = node.as_a?
          array.each { |element| collect.call(element) }
        end
        nil
      end
      collect.call(JSON.parse(body))

      keys.should_not be_empty
      keys.select(&.includes?('_')).should be_empty
      keys.select { |key| key[0].uppercase? }.should be_empty
    end
  end

  describe "an unfinished span" do
    # `Span#end_unix_nano` is nil until `#finish`. Raising here would
    # lose the whole batch to one member on the path whose fourth
    # property is that it cannot crash the application; encoding it
    # would mean inventing an end timestamp, and a duration that is a
    # plausible lie is worse than a span that is missing.
    it "is skipped, counted, and does not take the batch with it" do
      finished = fixed_span
      open = Burl::OTel::Span.new("burl.db.open")

      resource = Burl::OTel::Resource.new("burl-ui", "1.45.2", "i", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
      payload = Burl::OTel::TraceEncoder.encode([finished, open], resource)

      payload.span_count.should eq(1)
      payload.skipped.should eq(1)
      payload.empty?.should be_false

      spans = JSON.parse(payload.body)["resourceSpans"][0]["scopeSpans"][0]["spans"].as_a
      spans.size.should eq(1)
      spans[0]["name"].as_s.should eq("burl.db.save")
    end

    it "leaves an empty payload when it is the only span" do
      resource = Burl::OTel::Resource.new("burl-ui", "1.45.2", "i", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
      payload = Burl::OTel::TraceEncoder.encode([Burl::OTel::Span.new("burl.db.open")], resource)

      payload.span_count.should eq(0)
      payload.skipped.should eq(1)
      payload.empty?.should be_true
    end
  end

  it "encodes a whole batch into one resourceSpans" do
    resource = Burl::OTel::Resource.new("burl-ui", "1.45.2", "i", env: {} of String => String, host_name: "spec-host", host_id: "spec-device")
    payload = Burl::OTel::TraceEncoder.encode([fixed_span, fixed_span("burl.db.open")], resource)

    payload.span_count.should eq(2)
    document = JSON.parse(payload.body)
    document["resourceSpans"].as_a.size.should eq(1)
    document["resourceSpans"][0]["scopeSpans"][0]["spans"].as_a.size.should eq(2)
  end
end
