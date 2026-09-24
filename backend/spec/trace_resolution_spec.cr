require "./spec_helper"

# ADR-0044 §4 and §6: the precedence chain and the OTel SDK
# environment-variable rules, resolved by `Burl::Trace::Resolution`.
#
# Every example here moves the process's environment, and every one
# restores it through `with_env` -- an env leak here would not just fail
# this suite, it would make some *later* example pass or fail for the
# wrong reason, since every rule under test is "which of these variables
# wins" (#563's own brief names this trap explicitly). "unset baseline"
# below is what proves the trap did not fire: it touches nothing and
# checks that nothing is set.
private def with_env(**pairs, &)
  saved = pairs.keys.map { |k| {k.to_s, ENV[k.to_s]?} }
  pairs.each { |k, v| v ? (ENV[k.to_s] = v) : ENV.delete(k.to_s) }
  begin
    yield
  ensure
    saved.each { |(name, value)| value ? (ENV[name] = value) : ENV.delete(name) }
  end
end

private def resolve(enabled = false, endpoint = "", ca_file = "")
  Burl::Trace::Resolution.resolve(Burl::Trace::FileConfig.new(enabled: enabled, endpoint: endpoint, ca_file: ca_file))
end

describe Burl::Trace::Resolution do
  # The trap the brief names by name: an example that asserts nothing is
  # set is the only thing that can catch a leak from a neighbour, because
  # a leaked env var can make almost any *other* example pass for the
  # wrong reason too.
  it "the unset baseline: off, no endpoint, no CA, no refusal, default timeout" do
    resolved = resolve
    resolved.enabled.should be_false
    resolved.endpoint.should be_nil
    resolved.ca_file.should be_nil
    resolved.refusal.should be_nil
    resolved.timeout_seconds.should eq(10)
  end

  describe "the enabled gate" do
    it "settings.json's tracing_enabled governs when BURL_TRACE is unset" do
      resolve(enabled: true, endpoint: "http://host:4318").enabled.should be_true
      resolve(enabled: false, endpoint: "http://host:4318").enabled.should be_false
    end

    it "BURL_TRACE overrides settings.json's tracing_enabled" do
      with_env(BURL_TRACE: "1") do
        resolve(enabled: false, endpoint: "http://host:4318").enabled.should be_true
      end
      with_env(BURL_TRACE: "0") do
        resolve(enabled: true, endpoint: "http://host:4318").enabled.should be_false
      end
      with_env(BURL_TRACE: "false") do
        resolve(enabled: true, endpoint: "http://host:4318").enabled.should be_false
      end
    end

    it "enabled with a blank endpoint is a no-op, not an error" do
      resolved = resolve(enabled: true, endpoint: "")
      resolved.enabled.should be_false
      resolved.refusal.should be_nil
    end
  end

  describe "endpoint construction (the base-vs-per-signal rule)" do
    # Mutated by swapping the two behaviours in `#resolve_endpoint`: if
    # either example does not go red under that swap, the two cases are
    # not actually distinguished by the suite.
    it "OTEL_EXPORTER_OTLP_ENDPOINT is a base and gets /v1/traces appended" do
      with_env(OTEL_EXPORTER_OTLP_ENDPOINT: "http://collector:4318") do
        resolve(enabled: true).endpoint.should eq("http://collector:4318/v1/traces")
      end
    end

    it "a trailing slash on the base does not produce a double slash" do
      with_env(OTEL_EXPORTER_OTLP_ENDPOINT: "http://collector:4318/") do
        resolve(enabled: true).endpoint.should eq("http://collector:4318/v1/traces")
      end
    end

    it "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT is used as-is, with nothing appended" do
      with_env(OTEL_EXPORTER_OTLP_TRACES_ENDPOINT: "http://collector:4318/v1/traces-custom") do
        resolve(enabled: true).endpoint.should eq("http://collector:4318/v1/traces-custom")
      end
    end
  end

  describe "precedence: BURL_TRACE_ENDPOINT > OTEL_EXPORTER_OTLP_ENDPOINT > settings.json" do
    # The panel's field is captioned "Collector address" and hinted
    # `https://host:4318`, so what a person types is a BASE and burl
    # appends the path. Asserting the appended form is what makes Paul's
    # own configuration -- `https://192.168.1.180:4318` typed into that
    # field -- reach `/v1/traces` rather than the collector's root.
    it "settings.json's tracing_endpoint is a base and gets /v1/traces appended" do
      resolve(enabled: true, endpoint: "http://from-file:4318").endpoint.should eq("http://from-file:4318/v1/traces")
    end

    it "OTEL_EXPORTER_OTLP_ENDPOINT overrides settings.json, and is a base too" do
      with_env(OTEL_EXPORTER_OTLP_ENDPOINT: "http://from-env:4318") do
        resolve(enabled: true, endpoint: "http://from-file:4318").endpoint.should eq("http://from-env:4318/v1/traces")
      end
    end

    # `BURL_TRACE_ENDPOINT` exists to override the panel's field, so it
    # takes the panel's treatment rather than the spec's per-signal one
    # -- `resolve_endpoint`'s comment records why the names argue the
    # other way and lose.
    it "BURL_TRACE_ENDPOINT overrides OTEL_EXPORTER_OTLP_ENDPOINT, and is a base too" do
      with_env(BURL_TRACE_ENDPOINT: "http://from-burl-env:4318",
        OTEL_EXPORTER_OTLP_ENDPOINT: "http://from-otel-env:4318") do
        resolve(enabled: true, endpoint: "http://from-file:4318").endpoint.should eq("http://from-burl-env:4318/v1/traces")
      end
    end

    # The failure the base/per-signal split exists to prevent, in the
    # direction nobody tests for. A rule that appended EVERYWHERE would
    # satisfy all three examples above and produce `/v1/traces/v1/traces`
    # here; the spec's per-signal variable is the one value that must
    # come through untouched.
    it "does NOT append to the per-signal variable, so a full path is not doubled" do
      with_env(OTEL_EXPORTER_OTLP_TRACES_ENDPOINT: "http://per-signal:4318/v1/traces") do
        resolve(enabled: true, endpoint: "http://from-file:4318").endpoint.should eq("http://per-signal:4318/v1/traces")
      end
    end

    # And the same hazard from burl's own side: somebody who pastes a
    # full URL into the panel rather than an address. `#chomp('/')` makes
    # a trailing slash harmless; a path is not a slash. This case stays
    # wrong, and asserting it makes that a recorded decision rather than
    # a surprise -- the panel hint is the mitigation, and if it turns out
    # not to be enough the fix belongs in the field's validation rather
    # than in guessing here about what somebody meant.
    it "appends to a panel value that already carries the path, which is the accepted cost" do
      resolve(enabled: true, endpoint: "http://pasted:4318/v1/traces")
        .endpoint.should eq("http://pasted:4318/v1/traces/v1/traces")
    end
  end

  describe "precedence: BURL_TRACE_CA_FILE > OTEL_EXPORTER_OTLP_CERTIFICATE > settings.json" do
    it "settings.json's tracing_ca_file is used when nothing else is set" do
      resolve(enabled: true, endpoint: "http://h:4318", ca_file: "/from/file.pem").ca_file.should eq("/from/file.pem")
    end

    it "OTEL_EXPORTER_OTLP_CERTIFICATE overrides settings.json" do
      with_env(OTEL_EXPORTER_OTLP_CERTIFICATE: "/from/env.pem") do
        resolve(enabled: true, endpoint: "http://h:4318", ca_file: "/from/file.pem").ca_file.should eq("/from/env.pem")
      end
    end

    it "BURL_TRACE_CA_FILE overrides OTEL_EXPORTER_OTLP_CERTIFICATE" do
      with_env(BURL_TRACE_CA_FILE: "/from/burl-env.pem", OTEL_EXPORTER_OTLP_CERTIFICATE: "/from/env.pem") do
        resolve(enabled: true, endpoint: "http://h:4318", ca_file: "/from/file.pem").ca_file.should eq("/from/burl-env.pem")
      end
    end
  end

  describe "OTEL_SDK_DISABLED" do
    it "the case-insensitive string true disables, even when everything else says on" do
      with_env(OTEL_SDK_DISABLED: "TRUE") do
        resolve(enabled: true, endpoint: "http://h:4318").enabled.should be_false
      end
      with_env(OTEL_SDK_DISABLED: "true") do
        resolve(enabled: true, endpoint: "http://h:4318").enabled.should be_false
      end
    end

    it "any other value, including 1, leaves the SDK enabled" do
      with_env(OTEL_SDK_DISABLED: "1") do
        resolve(enabled: true, endpoint: "http://h:4318").enabled.should be_true
      end
      with_env(OTEL_SDK_DISABLED: "yes") do
        resolve(enabled: true, endpoint: "http://h:4318").enabled.should be_true
      end
    end

    it "absence leaves the SDK enabled" do
      resolve(enabled: true, endpoint: "http://h:4318").enabled.should be_true
    end
  end

  describe "OTEL_EXPORTER_OTLP_PROTOCOL" do
    it "refuses a configured grpc with a stated reason, rather than downgrading it" do
      with_env(OTEL_EXPORTER_OTLP_PROTOCOL: "grpc") do
        resolved = resolve(enabled: true, endpoint: "http://h:4318")
        resolved.enabled.should be_false
        resolved.refusal.should_not be_nil
        resolved.refusal.not_nil!.should contain("grpc")
      end
    end

    it "refuses a configured http/protobuf with a stated reason, rather than downgrading it" do
      with_env(OTEL_EXPORTER_OTLP_PROTOCOL: "http/protobuf") do
        resolved = resolve(enabled: true, endpoint: "http://h:4318")
        resolved.enabled.should be_false
        resolved.refusal.should_not be_nil
        resolved.refusal.not_nil!.should contain("http/protobuf")
      end
    end

    it "does not refuse when explicitly set to http/json" do
      with_env(OTEL_EXPORTER_OTLP_PROTOCOL: "http/json") do
        resolved = resolve(enabled: true, endpoint: "http://h:4318")
        resolved.enabled.should be_true
        resolved.refusal.should be_nil
      end
    end

    it "does not refuse when unset -- the spec's http/protobuf default is not a configured value" do
      resolved = resolve(enabled: true, endpoint: "http://h:4318")
      resolved.enabled.should be_true
      resolved.refusal.should be_nil
    end
  end

  describe "OTEL_EXPORTER_OTLP_TIMEOUT" do
    it "defaults to 10 seconds when unset" do
      resolve.timeout_seconds.should eq(10)
    end

    it "converts a millisecond value to seconds" do
      with_env(OTEL_EXPORTER_OTLP_TIMEOUT: "5000") do
        resolve.timeout_seconds.should eq(5)
      end
    end

    it "falls back to the default for an unparseable value" do
      with_env(OTEL_EXPORTER_OTLP_TIMEOUT: "not-a-number") do
        resolve.timeout_seconds.should eq(10)
      end
    end
  end
end
