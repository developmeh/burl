module Burl
  module UI
    # How `BURL_UI_SCRIPT` is cut into steps: at each comma, except one
    # written `\,`, which is part of its step (plan 430 backlog (b)). A
    # `verb:` step's value can then hold a comma:
    #
    #     verb:note.retitle:id=12;title=Plans\, notes;
    #
    # `.split` keeps the backslash, so a step can be cut again and joined
    # back unchanged (`ScriptSchedule` does both); `.unescape` takes it out
    # once, where a step is run.
    module ScriptSteps
      # The steps of `script`, each as written, `\,` included.
      def self.split(script : String) : Array(String)
        steps = [] of String
        step = String::Builder.new
        escaped = false
        script.each_char do |c|
          if escaped
            step << '\\' << c
            escaped = false
          elsif c == '\\'
            escaped = true
          elsif c == ','
            steps << step.to_s
            step = String::Builder.new
          else
            step << c
          end
        end
        step << '\\' if escaped
        steps << step.to_s
        steps
      end

      # A step's `\,` as the comma it stands for.
      def self.unescape(step : String) : String
        step.gsub("\\,", ",")
      end
    end
  end
end
