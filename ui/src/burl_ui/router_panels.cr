require "./router_form"
require "./router_start"
require "./router_detach"
require "./router_lan"

module Burl
  module UI
    module RouterWindow
      # What is open over the notebook list at this moment (plan 1629, ROUTER-4b): the attach form, the
      # row a person has selected, the detach confirmation, and how a start of the service is going. One
      # object so the window's loop holds one thing and `Draw.frame` is given one thing; a render scenario
      # states it in its fixture and a person changes it with the mouse and keys (`router.cr`).
      class Panels
        property form : AttachForm?
        property dialog : DetachDialog?
        property selected : String?
        property attempt : StartAttempt?
        # A restart of the service in progress (to apply the LAN choice), and what the service said when it refused one.
        property restart : RestartAttempt?
        property lan_error : String?

        def initialize(@form : AttachForm? = nil, @dialog : DetachDialog? = nil,
                       @selected : String? = nil, @attempt : StartAttempt? = nil,
                       @restart : RestartAttempt? = nil, @lan_error : String? = nil)
        end

        # Whether Escape, pressed now, quits the window: nothing is open that it would close first, in the
        # order a person reads them (the confirmation, the form, the selected row).
        def escape_quits? : Bool
          @dialog.nil? && @form.nil? && @selected.nil?
        end

        # One Escape closes one thing.
        def escape! : Nil
          if @dialog
            @dialog = nil
          elsif @form
            @form = nil
          else
            @selected = nil
          end
        end
      end
    end
  end
end
