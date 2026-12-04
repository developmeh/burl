module Burl
  module Recipe
    # When a schedule is due is burl-recipe's (plan 430, RL3a): the rule
    # grammar, the latest and next occurrence, and whether one is due or
    # late. These names keep the backend's callers and specs reading as
    # they did; the run records (`RunLog`) stay here.
    module Schedule
      alias Rule = BurlRecipe::Schedule::Rule
      alias Action = BurlRecipe::Schedule::Action
      alias Due = BurlRecipe::Schedule::Due
      LATE_AFTER = BurlRecipe::Schedule::LATE_AFTER

      def self.stamp(time : Time) : String
        BurlRecipe::Schedule.stamp(time)
      end

      def self.parse_now(text : String) : Time?
        BurlRecipe::Schedule.parse_now(text)
      end

      def self.due_occurrence(rule : Rule, skip_if_missed : Bool, now : Time,
                              recorded : String -> Bool, since : Time?) : Due?
        BurlRecipe::Schedule.due_occurrence(rule, skip_if_missed, now, recorded, since)
      end
    end
  end
end
