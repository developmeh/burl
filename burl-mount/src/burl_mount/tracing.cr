require "burl-backend/burl"

module Burl
  module Mount
    # burl-mount's spans, sent where the machine's `settings.json` says, as
    # burl-mcp's are (ADR-0044). Off unless tracing is on there.
    #
    # A span holds counts and times only: no title, text or path, and nothing
    # from the read log.
    module Tracing
      # TraceExporter is a module that builds one of these.
      @@exporter : OTel::Exporter(OTel::Span)? = nil

      # Sends the spans still held. For a signal that ends the process.
      def self.flush : Nil
        @@exporter.try(&.shutdown)
        @@exporter = nil
      end

      # Runs the block with tracing set up, and sends what it left.
      def self.with(err : IO, &)
        resolved = Trace::Resolution.resolve(Trace::Settings.read)
        if resolved.enabled
          begin
            endpoint = OTel::Transport.endpoint(OTel::Transport::TRACES_SIGNAL_PATH,
              per_signal: resolved.endpoint)
            transport = OTel::Transport.new(endpoint, ca_file: resolved.ca_file,
              timeout: resolved.timeout_seconds.seconds)
            exporter = @@exporter = OTel::TraceExporter.build(transport,
              Trace.resource("burl-mount", Burl::VERSION),
              on_transition: Trace.transition_sink("burl-mount"))
            Trace.tracer = OTel::TraceExporter.tracer(exporter)
          rescue ex : OTel::ConfigurationError
            err.puts Trace.line("burl-mount", :not_enabled, ex.message)
          end
        elsif refusal = resolved.refusal
          err.puts Trace.line("burl-mount", :not_enabled, refusal)
        end
        begin
          yield
        ensure
          flush
        end
      end
    end
  end
end
