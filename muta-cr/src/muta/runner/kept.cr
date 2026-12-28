require "./outcome"

module Muta
  module Runner
    module Kept
      # One root's baseline as the rows name it. `reused` is whether an
      # earlier start of the run took it.
      record Baseline, id : String, taken : Time, reused : Bool do
        def age(now : Time) : Int64
          (now - taken).total_seconds.to_i64
        end
      end

      def self.fresh(root : String, taken : Time) : Baseline
        Baseline.new("#{root}-#{taken.to_utc.to_s("%Y%m%dT%H%M%SZ")}", taken, false)
      end

      # What must be equal for a baseline to be used again.
      def self.conditions(key : String, commit : String, compiler : String, root : Root,
                          env : Hash(String, String), limits : Limits) : Hash(String, String)
        {} of String => String
      end
    end
  end
end
