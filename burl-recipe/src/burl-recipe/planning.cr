module BurlRecipe
  class Run
    # How many steps a recipe may come to, with those of each verb it calls
    # counted at each call. Ten verbs that each call the next eight times
    # come to more than a thousand million, which no run would end.
    PLANNED_STEPS = 10_000

    # What a recipe past `PLANNED_STEPS` says, and why it does not run.
    TOO_MANY_STEPS = "This comes to more than #{PLANNED_STEPS.format} steps, with the steps of every verb it calls, so it cannot run."

    # One recipe's planning: the steps planned so far, and each verb note's
    # steps as read, so a verb called often is read once.
    class Planning
      getter steps = 0
      # The note whose recipe is planned, and not a verb note it calls.
      property recipe : Int64? = nil

      def initialize
        @reads = {} of Int64 => Array(StepRead)
      end

      def over? : Bool
        @steps > PLANNED_STEPS
      end

      def count : Nil
        @steps += 1
      end

      def reads(id : Int64, text : String?, vocabulary : Vocabulary) : Array(StepRead)
        @reads[id] ||= text ? Calls.step_reads(text, vocabulary, id) : [] of StepRead
      end
    end
  end
end
