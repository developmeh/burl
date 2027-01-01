require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # The holds a script opens with, set before anything is asked for on
      # the script's behalf, so a scenario can draw the window while the
      # read a notebook's first frame asks for is still out.
      def script_opening_holds!(script : String) : Nil
        ScriptSteps.split(script).each do |step|
          step = ScriptSteps.unescape(step.strip)
          next if step.empty?
          break unless step.starts_with?("hold:")
          @jobs.hold(step[5..])
        end
      end
    end
  end
end
