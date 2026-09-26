require "burl-backend/burl"
require "./settings"
require "./version"
require "./network"

module Burl
  module UI
    # Turning #563's tracing on for this process, from the settings file
    # and the environment (ADR-0044), or saying on stderr why it stays off.
    #
    # Its own function rather than inline in `ui.cr` because a process
    # that exits before the app exists has to be able to do it too: a
    # `burl://note/` link refused because its holder did not answer is
    # traced from the short-lived process that refused it (#520, Paul:
    # "trace and log"), and that process has no `App`.
    #
    # Returns the exporter, which the caller must `#shutdown` before
    # exiting -- that is what flushes. `nil` when tracing is off.
    module TraceInstall
      def self.install(settings : Settings) : Burl::OTel::Exporter(Burl::OTel::Span)?
        # A refusal is a stderr line and tracing stays off (ADR-0044 §7's
        # *a silent non-export is the failure nobody sees*). It is never
        # fatal: burl opening somebody's notes does not depend on a
        # collector, and a `ConfigurationError` here -- a CA file that will
        # not load, an `http://` endpoint with a CA supplied -- is a
        # setting that is wrong, not a database that is.
        config = Burl::Trace::FileConfig.new(
          enabled: settings.tracing_enabled,
          endpoint: settings.tracing_endpoint,
          ca_file: settings.tracing_ca_file,
        )
        resolved = Burl::Trace::Resolution.resolve(config)
        STDERR.puts "burl: tracing is off -- #{resolved.refusal}" if resolved.refusal
        return nil unless resolved.enabled && (endpoint = resolved.endpoint)
        transport = Burl::OTel::Transport.new(
          Burl::OTel::Transport.endpoint(
            Burl::OTel::Transport::TRACES_SIGNAL_PATH,
            per_signal: endpoint,
          ),
          ca_file: resolved.ca_file,
          timeout: resolved.timeout_seconds.seconds,
        )
        exporter = Burl::OTel::TraceExporter.build(
          transport,
          Burl::OTel::Resource.new(
            service_name: "burl-ui",
            service_version: Burl::UI::VERSION,
          ),
          # ADR-0044 §3's redaction boundary, supplied rather than
          # defaulted: `Tracer::DEFAULT_REDACTOR` withholds every message,
          # and `Redact.redactor`'s allowlist is what widens it to the
          # classes #563 cares about -- all of them class-and-shape rather
          # than content.
          #
          # #569 S2: the export fiber, its resolve and every reconnect's
          # `getaddrinfo` run in the `burl-network` context, never on the
          # frame's thread.
          launch: Network.launcher("burl-otel-export"),
        )
        Burl::Trace.tracer = Burl::OTel::TraceExporter.tracer(
          exporter,
          Burl::OTel::Redact.redactor,
        )
        exporter
      rescue error : Burl::OTel::ConfigurationError
        STDERR.puts "burl: tracing is off -- #{error.message}"
        nil
      end
    end
  end
end
