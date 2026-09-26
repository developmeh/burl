require "burl-backend/burl/trace"
require "./tracing_status"

module Burl
  module UI
    # The footer's one line when tracing starts failing (#563; note 201,
    # option A, Paul 2026-09-26): shown ONCE, on the first export failure
    # after tracing is enabled, for `SECONDS`, and never again in this
    # process.
    #
    # "After tracing is enabled" is "in this process": tracing is
    # installed from settings at start (`TraceInstall`), and the panel's
    # own status says a change takes effect the next time burl starts. So
    # a process has one enable, and this remembers one showing.
    #
    # **Seconds, not frames.** The notices beside it in the file-details
    # zone count frames (`SERVE_NOTICE_FRAMES = 150`), which is 2.5 s at
    # 60 fps and 10 s at the 15 fps burl drops to when idle -- and an export
    # failure is exactly what arrives while nobody is typing. The time is
    # `App#@elapsed`, which the harness pins through `BURL_UI_FRAME_TIME`,
    # so it is still reproducible there and is wall time everywhere else.
    #
    # Raylib-free, so `tracing_notice_spec.cr` drives it with a real
    # `Health` and a clock it controls; `App` only feeds it once a frame
    # and draws what it returns.
    class TracingNotice
      SECONDS = 2.5

      @shown_at : Float64? = nil
      @text : String? = nil

      # Look at `health` at time `now`; the line to draw, or nil. `health`
      # is nil when tracing is off, and then nothing is ever shown.
      #
      # **One `Health#snapshot`, and both the test and the line read it**
      # (#569 S2). The export fiber records on another thread, so asking
      # `health.ever_failed?` and then rendering off `health` would be two
      # reads of a record that can change between them, and a getter read
      # of a union field can tear (`Health`'s class note has the case). It
      # is taken only until the line has been shown; after that nothing
      # here reads the record.
      def observe(health : Burl::OTel::Health?, now : Float64) : String?
        if @shown_at.nil? && health
          snapshot = health.snapshot
          unless snapshot.last_failure_at.nil?
            @shown_at = now
            @text = TracingStatus.footer_notice(snapshot)
          end
        end
        at = @shown_at
        return nil unless at
        now - at < SECONDS ? @text : nil
      end
    end
  end
end
