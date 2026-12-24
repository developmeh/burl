require "./schedule_pass"
require "./trigger_limits"
require "./trigger_watch"

module Burl
  module Recipe
    module Trigger
      class RunLog < Schedule::TableRunLog
      end

      def self.accepted!(notes : Notes, seen : Seen, recipe : Note) : Nil
      end

      def self.run_due!(notes : Notes, acceptance : Acceptance, log : RunLog, seen : Seen, now : Time,
                        device : String = DeviceId.current, floor : Int32 = FLOOR_SECONDS,
                        ceiling : Int32 = DAY_CEILING) : Array(Schedule::Done)
        [] of Schedule::Done
      end
    end
  end
end
