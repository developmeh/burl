require "./trace"
require "./trace_settings"
require "./trace_resolution"

module Burl
  module Trace
    # Installs `burl-backend`'s tracer, once, at process start (ADR-0044
    # §1, #563). `backend.cr` calls it; so does
    # `spec/support/serve_stop_probe.cr`, which is why it is here and not
    # inline in that file.
    #
    # ADR-0044 §4: the machine's `settings.json`, through the identical
    # `BURL_TRACE*`/`OTEL_*`/file precedence chain `burl-mcp` and `burl-ui`
    # resolve. A refusal is a stderr line and tracing stays off -- §7's *a
    # silent non-export is the failure nobody sees* -- and it is never
    # fatal: `burl-backend merge` is not a command that should stop
    # working because a collector address has a typo in it.
    #
    # **The flush is an `at_exit` handler** (plan 411 SERVESTOP-SPANS).
    # `Exporter#shutdown` is flush-then-stop, and it is the whole reason
    # `#flush` exists: a verb that emits three spans and exits is otherwise
    # invisible, because three spans is neither a full batch nor five
    # seconds of waiting. It used to run after `CLI.run` returned, and
    # `serve`'s Ctrl-C trap ends the process with `exit 0` without
    # returning, so every span of a serve's last batch window was dropped
    # (measured 2026-12-06: six sign-in spans, stopped 1 s after, none
    # exported). Crystal runs `at_exit` handlers on every `exit`, from a
    # trap or from the end of `backend.cr`, so no stop path can skip it.
    # Bounded by its own timeout, on the export fiber, so a dead collector
    # delays the exit rather than hanging it. It does not touch the exit
    # status: a telemetry flush that went wrong must not change what a
    # script reads out of `$?` (ADR-0044's fourth property).
    def self.start_cli(program : String, version : String) : Nil
      resolved = Resolution.resolve(Settings.read)
      unless resolved.enabled
        resolved.refusal.try { |refusal| Burl::TerminalText::ERROR.puts line(program, :not_enabled, refusal) }
        return
      end
      exporter = Burl::OTel::TraceExporter.build(
        Burl::OTel::Transport.new(
          Burl::OTel::Transport.endpoint(
            Burl::OTel::Transport::TRACES_SIGNAL_PATH,
            per_signal: resolved.endpoint,
          ),
          ca_file: resolved.ca_file,
          timeout: resolved.timeout_seconds.seconds,
        ),
        resource(program, version),
        # ADR-0044 §7's third rendering (#563 S7). The CLI has no panel and
        # no footer either, and a scripted `for f in *.burl` loop has
        # nobody watching at all — so one line on each edge, on stderr,
        # which this surface already reserves for everything that is not
        # the answer (`cli.cr`'s "stdout is the answer" rule). A line per
        # failed export would land in the middle of a pipeline's diagnostics
        # every few seconds for as long as a collector stayed down.
        on_transition: transition_sink(program),
      )
      self.tracer = Burl::OTel::TraceExporter.tracer(exporter)
      at_exit do # rule:flushatexit
        begin
          exporter.shutdown
        rescue exception
          Burl::TerminalText::ERROR.puts line(program, :not_flushed, "#{exception.class}")
        end
      end
    rescue exception : Burl::OTel::ConfigurationError
      Burl::TerminalText::ERROR.puts line(program, :not_enabled, exception.message)
    end
  end
end
