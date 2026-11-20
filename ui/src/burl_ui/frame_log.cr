module Burl
  module UI
    # #569 S0: the frame-time instrument. `BURL_UI_FRAME_LOG=<path>` makes
    # the frame loop write one line per frame:
    #
    #     <frame>\t<wall ms since the epoch>\t<ms since the previous tick>\t<OS thread id>
    #
    # followed, since plan 186's frame ring, by more columns about the
    # same frame (`FrameRing.columns`): drawn, forced, draw ms, composite
    # ms, decoration ms, adopted data_version, handed-off note, and since
    # plan 1509 update, database refresh, database write, yield and jobs
    # ms. A reader that wants the four reads fields 1-4 and ignores the
    # rest.
    #
    # measured start-to-start at the top of the loop, so a frame that
    # stalls anywhere -- in `app.update`, in the draw, at the one
    # `Fiber.yield` while another fiber holds the thread -- shows as one
    # long interval on the line of the frame that FOLLOWS it. The wall
    # clock is on every line so a stall can be matched to something
    # outside the process: a collector's receive time, a keystroke sent
    # by xdotool.
    #
    # #569's acceptance criteria are stated in frame rate held, and
    # before this nothing in the tree measured it: `BURL_UI_FRAME_TIME`
    # (`app.cr`) OVERRIDES the `dt` the app believes, it does not observe
    # one. Unset, `.from_env` answers nil and the loop pays one `try` on a
    # nil per frame.
    #
    # **The instrument is itself file I/O on the frame, which is the
    # class of thing #569 is about.** Each line is flushed as it is
    # written -- one short `write` per frame, against a 16 ms budget --
    # because a buffer would be lost to the SIGTERM a driver script ends
    # a run with, and the stall it exists to catch is usually near the
    # end of a run. A flush that itself stalled would show up in the next
    # interval, so the instrument cannot hide its own cost; it can only
    # add to it.
    #
    # **The thread id is the fourth column because frame time alone lied.**
    # On Crystal 1.21 a blocking call can move the frame's fiber to
    # another OS thread (#569, ADR-0049's 2026-09-26 amendment), and a
    # frame drawn from a thread without the GL context fails FAST: S0's
    # resolver control then read "NO STALL" at 16.7 ms a frame while the
    # app logged 428 "FBO: Framebuffer object can not be created". So each
    # line says which thread drew it, and the driver script fails any run
    # in which a frame was not on the main thread. `gettid()` on Linux,
    # where the main thread's id is the pid; -1 elsewhere, where nothing
    # here has been measured.
    class FrameLog
      ENV_NAME = "BURL_UI_FRAME_LOG"

      def self.from_env : FrameLog?
        path = ENV[ENV_NAME]?.presence
        return nil unless path
        new(File.open(path, "w"))
      end

      @previous : Time::Instant?
      @frame = 0_i64

      def initialize(@io : IO)
      end

      # Called once, at the top of every frame.
      #
      # `extra`, when given, is appended after the four columns, after a
      # tab: the frame's facts from `FrameRing.columns` (plan 186). The
      # four columns are unchanged, byte for byte, because
      # `frame-stall.sh`, plan 1509's `perf/ui.sh` and
      # `perf/pickup-match.pl` parse them. The loop passes the `now` and
      # `wall` it gave `FrameRing#tick`, so the ring and this file hold
      # the same interval rather than two readings a few microseconds
      # apart.
      def tick(wall : Time = Time.utc, now : Time::Instant = Time.instant,
               thread_id : Int64 = FrameLog.os_thread_id, extra : String? = nil) : Nil
        if previous = @previous
          interval = (now - previous).total_milliseconds
          @io << @frame << '\t' << wall.to_unix_ms << '\t' << interval.round(3) << '\t' << thread_id
          @io << '\t' << extra if extra
          @io << '\n'
          @io.flush
        end
        @previous = now
        @frame += 1
      end

      def close : Nil
        @io.close
      end

      def self.os_thread_id : Int64
        {% if flag?(:linux) %}
          LibFrameLog.gettid.to_i64
        {% else %}
          -1_i64
        {% end %}
      end
    end
  end
end

{% if flag?(:linux) %}
  # glibc 2.30+ exports gettid(2); `LibC` does not bind it.
  lib LibFrameLog
    fun gettid : LibC::Int
  end
{% end %}
