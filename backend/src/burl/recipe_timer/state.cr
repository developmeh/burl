module Burl
  module RecipeTimer
    # What one check did with one notebook.
    #
    # `outcome` is `ran` (something was due and the notebook was written),
    # `nothing` (nothing due, nothing written), `skipped` (burl has it
    # open, and burl runs it) or `not_run` (the timer must not write it;
    # `reason` says why). `due` is how many occurrences were due, when the
    # check could read that far: an older, newer, missing or damaged
    # notebook is refused before it is read.
    record Result,
      outcome : String,
      reason : String? = nil,
      due : Int32? = nil,
      done : Array(Recipe::Schedule::Done) = [] of Recipe::Schedule::Done,
      detail : String? = nil do
      def failed : Array(Recipe::Schedule::Done)
        done.select { |d| d.outcome == "failed" }
      end
    end

    # The reasons a notebook is not run. Each is a string in the status
    # file, so the words in `Notice` and in burl-ui key off the same names.
    module Reason
      OPEN          = "open"
      UNADDRESSABLE = "unaddressable"
      MISSING       = "missing"
      OLDER         = "older"
      NEWER         = "newer"
      BUSY          = "busy"
      DAMAGED       = "damaged"
      ERROR         = "error"
    end
  end
end
