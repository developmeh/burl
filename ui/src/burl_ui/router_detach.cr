require "burl-backend/burl/router/control"
require "./router_state"

module Burl
  module UI
    module RouterWindow
      # The confirmation to detach a notebook (plan 1629, ROUTER-4b-2; frame router-5b): the notebook it is
      # about, and what the service said if it refused. Plain Crystal with no raylib, so what it does is a
      # `crystal spec` and the drawing is a render scenario.
      class DetachDialog
        getter name : String
        getter address : String
        getter path : String
        getter error : String?

        def initialize(@name : String, @address : String, @path : String, @error : String? = nil)
        end

        def self.for(entry : Entry, error : String? = nil) : DetachDialog
          new(entry.name, entry.address, entry.path, error)
        end

        # Sends the detach, and says whether it went. `send` is the control call (it raises
        # `Burl::Router::Refused` with the service's own sentence, or `Down` or `Slow` when none answers);
        # a failure stays in the dialog, in words.
        def submit!(& : String -> _) : Bool
          yield @name
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          @error = ex.message.to_s
          false
        end
      end
    end
  end
end
