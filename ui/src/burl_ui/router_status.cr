require "json"

module Burl
  module UI
    module RouterWindow
      # The service's `status` answer (plan 1629, ROUTER-4b-4a): where it listens, who can reach it, how long
      # it has run. Defined here and not taken from the service's side, which this program must not require
      # (ADR-0058); the fields are the control command's. A service older than the command refuses it, and the
      # window then shows what it did before (`State#status` is nil).
      struct ServiceStatus
        include JSON::Serializable

        getter host : String
        getter bind : String
        getter port : Int32
        getter all_interfaces : Bool
        getter up_seconds : Int32
        getter notebooks : Int32
        getter serving : Int32
        # The router's saved choice, which a running service only takes up when it restarts.
        getter lan_saved : Bool

        # What the header names the service by: the machine's name when it listens everywhere (what another
        # machine types), the loopback address when it does not.
        def address_text : String
          "#{@all_interfaces ? @host : @bind}:#{@port}"
        end

        def scope_text : String
          @all_interfaces ? "all interfaces" : "this machine only"
        end

        def uptime_text : String
          seconds = @up_seconds
          return "up #{seconds} s" if seconds < 60
          minutes = seconds // 60
          return "up #{minutes} min" if minutes < 60
          hours = minutes // 60
          return "up #{hours} h #{minutes % 60} min" if hours < 24
          "up #{hours // 24} d #{hours % 24} h"
        end

        # The address someone types to reach `path` (`/n/<name>/`): from this machine when the service listens
        # on loopback, by the machine's name when it listens on every interface.
        def url_for(path : String) : String
          "http://#{address_text}#{path}"
        end

        # The status bar's line (frames router-2 and router-8): where it listens, and who can reach it when it
        # is only this machine.
        def bar_text(notebooks : Int32) : String
          scope = @all_interfaces ? "" : " (#{scope_text})"
          "service running on #{@bind}:#{@port}#{scope} - #{notebooks} notebook#{notebooks == 1 ? "" : "s"}"
        end
      end
    end
  end
end
