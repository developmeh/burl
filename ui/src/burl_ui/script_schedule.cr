require "./script_steps"

module Burl
  module UI
    # A step `frame:<n>` in `BURL_UI_SCRIPT` defers the rest of the script
    # to frame n. The steps before it run before frame 1, as a whole script
    # otherwise does: `file-menu,serve,frame:2,serve-stop` opens the Serve
    # panel and stops it after two frames have drawn. A state that exists
    # only after a draw needs this. Opening and Tab ask the next draw to
    # reveal the focused field, and that pending reveal masks any later
    # step run before frame 1 (plan 285, serve-small-window-stop-carries).
    #
    # A segment runs in `ui.cr`'s loop before `app.update` and after
    # `ExternalWrite`, so a write and a segment named for one frame run in
    # that order. A malformed, out-of-order or never-reached `frame:` step
    # raises: a segment that ran early or never would photograph the state
    # before its step under a scenario named for the state after it.
    class ScriptSchedule
      getter head : String

      def self.parse(script : String) : ScriptSchedule
        head = [] of String
        later = [] of {Int32, Array(String)}
        ScriptSteps.split(script).each do |raw|
          step = raw.strip
          if step.starts_with?("frame:")
            at = step[6..].to_i?
            raise ArgumentError.new("BURL_UI_SCRIPT step #{step.inspect}: expected frame:<n>, n at least 1") unless at && at >= 1
            if (last = later.last?) && at <= last[0]
              raise ArgumentError.new("BURL_UI_SCRIPT step #{step.inspect}: frames must increase, and frame:#{last[0]} came first")
            end
            later << {at, [] of String}
          elsif last = later.last?
            last[1] << raw
          else
            head << raw
          end
        end
        new(head.join(','), later.map { |(at, steps)| {at, steps.join(',')} })
      end

      def initialize(@head : String, @later : Array({Int32, String}))
      end

      # Refuses a segment the photograph would be taken before (burl-ff's
      # break pass). Segment n runs before frame n + 1's update, and a
      # screenshot run stops after drawing frame `frames`, so a segment
      # at `frames` or later never runs at all, and the frame shows the
      # state before it under a scenario named for the state after.
      def check_photographed!(frames : Int32) : Nil
        return unless (last = @later.last?) && last[0] >= frames
        raise ArgumentError.new("BURL_UI_SCRIPT step frame:#{last[0]} would never run: " \
                                "the screenshot is taken after frame #{frames}, so the last frame step can be at most frame:#{frames - 1}")
      end

      # The segment due once `frame` frames have run, removed so it runs
      # once; `nil` when none is. One a call: two segments due together
      # would need a frame between them, which is what each is waiting
      # for.
      def take_due(frame : Int32) : String?
        return nil unless (first = @later.first?) && frame >= first[0]
        @later.shift[1]
      end
    end
  end
end
