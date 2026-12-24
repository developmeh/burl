module BurlRecipe
  # The numbers of the `Wait:` and `Limit:` lines of a triggered recipe
  # (plan 430, slice TRIGGERLIMITS, note 2997). The two bounds and the wait's
  # are proposed: Paul has not ruled them. What a recipe gets when it says
  # nothing of its limits is `Burl::Recipe::Trigger`'s, set at build time.
  module Trigger
    # No recipe asks for less than this between two runs.
    LEAST_SPACING_SECONDS = 1

    # No recipe asks for more runs than this in one day.
    MOST_RUNS_A_DAY = 5000

    # How long after the last change a recipe that says nothing runs.
    DEFAULT_WAIT = 200.milliseconds

    # The longest wait a recipe may say.
    LONGEST_WAIT = 1.hour

    # A writer that never pauses puts a run off no longer than this after the
    # first change not yet run for, or one wait when that is longer.
    WAIT_CAP = 5.minutes
  end
end
