require "./trace_settings"

module Burl
  module Trace
    # What a hypothetical exporter would need in order to run against
    # this environment, or the stated reason it will not -- ADR-0044
    # §4's precedence chain and §6's environment-variable rules, folded
    # into one value.
    #
    # **This is the configuration, never the client.** `burl-otel/` is a
    # separate slice building the thing that would read `enabled` and
    # `endpoint` and actually open a connection; this module produces
    # what it would read and nothing more. Nothing here requires
    # `burl-otel/`, and nothing here should ever need to.
    record Resolved,
      enabled : Bool,
      endpoint : String?,
      ca_file : String?,
      timeout_seconds : Int32,
      refusal : String?

    # Resolves burl's own settings against the OpenTelemetry SDK
    # environment-variable specification, exactly as ADR-0044 §4 and §6
    # state it -- read off those documents while this was written, not
    # recalled, per the ADR's own claim.
    #
    # ## Three independent chains, not one
    #
    # ADR-0044 §4 prints the precedence as one three-row table, but it
    # is three separate answers -- the *enabled* gate, the *endpoint*,
    # and the *CA file* -- and a value can come from a different tier
    # for each. `BURL_TRACE_ENDPOINT` set with `BURL_TRACE` unset still
    # answers a real endpoint against `settings.json`'s own
    # `tracing_enabled`, because nothing says the tiers must move
    # together.
    #
    # ## What "enabled" means
    #
    # The gate is `BURL_TRACE`, parsed as a boolean, when the variable
    # is present at all; `settings.json`'s `tracing_enabled` otherwise.
    # Deliberately **not** "an OTel endpoint variable is set" -- several
    # of those are commonly exported for a whole machine or a whole
    # container by something that is not burl (a service mesh, a
    # cluster-wide sidecar convention), and turning burl's own tracing on
    # because an ambient variable happens to exist would be exactly the
    # kind of thing ADR-0044 §3 spends a whole section refusing to do
    # quietly. `BURL_TRACE` is what "the env layer is what makes
    # `burl-mcp` configurable at all" (ADR-0044 §4) means: an explicit
    # burl-specific switch, not an inference from somebody else's
    # convention.
    #
    # **Enabled means enabled AND an endpoint.** A gate of `true` with no
    # endpoint resolved from any tier is a no-op, not an error --
    # `#resolve` reports `enabled: false` for it with no `refusal`,
    # because nothing was configured wrong, nothing was configured at
    # all.
    #
    # `OTEL_SDK_DISABLED=true` and an unsupported
    # `OTEL_EXPORTER_OTLP_PROTOCOL` both force `enabled: false`
    # regardless of the gate -- the first is the spec's own kill switch,
    # sitting outside burl's `BURL_TRACE*` convenience layer entirely;
    # the second is the stated non-conformance below.
    module Resolution
      # OTEL_EXPORTER_OTLP_TIMEOUT's default (ADR-0044 §6).
      DEFAULT_TIMEOUT_SECONDS = 10

      # burl speaks OTLP/JSON only (ADR-0044 §5-6); this is the one
      # value `OTEL_EXPORTER_OTLP_PROTOCOL` may hold without being
      # refused.
      SUPPORTED_PROTOCOL = "http/json"

      def self.resolve(file : FileConfig) : Resolved
        refusal = protocol_refusal(ENV["OTEL_EXPORTER_OTLP_PROTOCOL"]?)
        sdk_disabled = sdk_disabled?(ENV["OTEL_SDK_DISABLED"]?)
        endpoint = resolve_endpoint(file.endpoint)
        ca_file = resolve_ca_file(file.ca_file)

        gate = env_bool?(ENV["BURL_TRACE"]?)
        effective_gate = gate.nil? ? file.enabled : gate

        enabled = effective_gate && !sdk_disabled && refusal.nil? && !endpoint.nil?

        Resolved.new(
          enabled: enabled,
          endpoint: endpoint,
          ca_file: ca_file,
          timeout_seconds: resolve_timeout_seconds,
          refusal: refusal,
        )
      end

      # **Two vocabularies meet here, and which one a value belongs to
      # is decided by who wrote it rather than by what it is called.**
      #
      # The two `OTEL_*` variables follow the OpenTelemetry spec exactly,
      # because somebody exporting them is speaking that spec and expects
      # its rules: `OTEL_EXPORTER_OTLP_ENDPOINT` is a **base** and
      # `/v1/traces` is appended to it, while
      # `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` is **per-signal** and is
      # used as-is. Getting those two backwards is, in ADR-0044 §6's own
      # words, the most likely thing to get wrong, and the spec holds
      # both directions.
      #
      # **burl's own two are bases**, and that is a decision about the
      # panel rather than about the names. The approved wireframe's
      # field is captioned *"Collector address"* and hinted
      # `https://host:4318` -- a person types where the collector lives,
      # not a URL path. So `settings.json`'s `tracing_endpoint`, and
      # `BURL_TRACE_ENDPOINT` which exists to override it, get the
      # treatment the person typing them expects.
      #
      # **This reverses S6a's own reading and the reversal is recorded
      # rather than quietly applied**, because the names really do point
      # the other way: that slice inferred from "a *trace* endpoint"
      # that these must be per-signal, which is sound about the names
      # and wrong about the product. The next person to read this will
      # have the identical thought.
      #
      # **What none of it may do is flatten the distinction.**
      # `Transport.endpoint` takes `generic:` and `per_signal:` and
      # decides for itself, so a resolver handing back a bare string
      # would leave the append happening in one of two layers depending
      # on which keyword its caller happened to pick -- one rule, half
      # implemented in each of two places, which is the drift shape this
      # repo keeps paying for. Everything below returns a **finished
      # URL**, and the wiring hands it to `Transport` as `per_signal:`
      # precisely because the decision is already made. One place
      # appends, and both sides say so.
      #
      # A blank string at any tier does not stop the search -- an empty
      # `BURL_TRACE_ENDPOINT=""` is indistinguishable from an unset one
      # to every other reader of this environment, and falling through
      # to the next tier is what `String#presence` gives for free.
      private def self.resolve_endpoint(file_endpoint : String) : String?
        ENV["BURL_TRACE_ENDPOINT"]?.presence.try { |base| append_traces_path(base) } ||
          ENV["OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"]?.presence ||
          ENV["OTEL_EXPORTER_OTLP_ENDPOINT"]?.presence.try { |base| append_traces_path(base) } ||
          file_endpoint.presence.try { |base| append_traces_path(base) }
      end

      private def self.append_traces_path(base : String) : String
        "#{base.chomp('/')}/v1/traces"
      end

      # `BURL_TRACE_CA_FILE` beats `OTEL_EXPORTER_OTLP_CERTIFICATE` beats
      # `settings.json`'s `tracing_ca_file`, which the reader in
      # `trace_settings.cr` has already expanded (`~` on the way in) --
      # this method does not re-expand it, and does not expand a `~` in
      # either environment variable: a shell expands its own arguments,
      # and a value set programmatically (a spec, a service unit) is
      # exactly as likely to want a literal relative path as a `~` one.
      private def self.resolve_ca_file(file_ca_file : String) : String?
        ENV["BURL_TRACE_CA_FILE"]?.presence ||
          ENV["OTEL_EXPORTER_OTLP_CERTIFICATE"]?.presence ||
          file_ca_file.presence
      end

      # OTLP protocol names are spec-fixed lowercase strings: `grpc`,
      # `http/protobuf` (the spec's own default), `http/json`. burl
      # supports the last one only (ADR-0044 §5-6) and refuses either of
      # the other two **loudly, with the reason**, rather than silently
      # sending JSON to a receiver that was told to expect protobuf --
      # "a silent downgrade is how somebody spends an afternoon
      # wondering why their receiver is quiet" (ADR-0044 §6).
      #
      # Absence is not a configured value: the spec's own default is
      # `http/protobuf`, and refusing whenever the variable is merely
      # unset would mean nobody could turn tracing on from
      # `settings.json` alone, ever, without also learning an
      # OpenTelemetry environment variable burl invented no UI for. The
      # refusal is for a person who told burl which protocol to speak
      # and burl not doing it, not for the ambient default nobody typed.
      private def self.protocol_refusal(configured : String?) : String?
        value = configured.presence
        return nil if value.nil?
        return nil if value == SUPPORTED_PROTOCOL
        "OTEL_EXPORTER_OTLP_PROTOCOL=#{value} is configured, and burl-otel speaks " \
        "#{SUPPORTED_PROTOCOL} only (ADR-0044 §5-6) -- refused rather than silently " \
        "sent as #{SUPPORTED_PROTOCOL}, which a receiver expecting #{value} would treat " \
        "as no traffic at all"
      end

      # Only the case-insensitive string `"true"` turns the SDK off
      # (ADR-0044 §6, restating the spec exactly): `OTEL_SDK_DISABLED=1`
      # leaves it enabled, which reads backwards from every other
      # boolean-shaped variable in this file and is exactly why the ADR
      # calls it out by name.
      private def self.sdk_disabled?(value : String?) : Bool
        !value.nil? && value.downcase == "true"
      end

      # `BURL_TRACE` is burl's own convenience switch and is read more
      # leniently than `OTEL_SDK_DISABLED` on purpose -- it is not part
      # of the OTel specification and owes it no particular string.
      # `nil` (the variable is entirely absent) is distinguished from
      # every other value, because absence is what lets `settings.json`
      # govern instead.
      private def self.env_bool?(value : String?) : Bool?
        return nil if value.nil?
        !{"", "0", "false"}.includes?(value.downcase)
      end

      # `OTEL_EXPORTER_OTLP_TIMEOUT` is specified in milliseconds,
      # default 10000 -- ADR-0044 §6 states the result as "10 seconds",
      # which is that default converted, not a different number.
      # Unparseable or absent both take the default; a millisecond
      # value under 1000 truncates to 0 seconds rather than refusing,
      # on the same "a hand-edited value costs the setting, not the
      # process" tolerance the rest of this chain extends everywhere
      # else.
      private def self.resolve_timeout_seconds : Int32
        raw = ENV["OTEL_EXPORTER_OTLP_TIMEOUT"]?
        return DEFAULT_TIMEOUT_SECONDS if raw.nil?
        ms = raw.to_i?
        return DEFAULT_TIMEOUT_SECONDS if ms.nil?
        ms // 1000
      end
    end
  end
end
