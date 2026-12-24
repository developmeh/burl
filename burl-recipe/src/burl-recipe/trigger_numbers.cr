module BurlRecipe
  # The numbers of the `Wait:` and `Limit:` lines of a triggered recipe
  # (plan 430, slice TRIGGERLIMITS, note 2997). A recipe's limits have no
  # upper bound (Paul, REVIEW 2998). What one gets when it says nothing of
  # them is `Burl::Recipe::Trigger`'s, set at build time.
  module Trigger
    # A number in either line: at most 9 digits, no sign, no leading zero.
    NUMBER = /\A(0|[1-9][0-9]{0,8})\z/

    # What `Limit: any number of runs a day` says, above any number written.
    ANY_NUMBER = Int32::MAX

    # How long after the last change a recipe that says nothing runs.
    DEFAULT_WAIT = 200.milliseconds

    # The longest wait a recipe may say.
    LONGEST_WAIT = 1.hour

    # A writer that never pauses puts a run off no longer than this after the
    # first change not yet run for, or one wait when that is longer.
    WAIT_CAP = 5.minutes
  end
end
