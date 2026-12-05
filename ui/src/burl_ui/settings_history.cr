require "./settings"

module Burl
  module UI
    class Settings
      # The CONTEXT column's two sides (plan 285 HV2, REVIEW 2138 item 1).
      CONTEXT_SIDE_CONTEXT = "context"
      CONTEXT_SIDE_HISTORY = "history"

      # Anything else a hand-edited file says is the CONTEXT side.
      def set_context_side!(side : String) : Nil
        @context_side = side == CONTEXT_SIDE_HISTORY ? CONTEXT_SIDE_HISTORY : CONTEXT_SIDE_CONTEXT
      end
    end
  end
end
