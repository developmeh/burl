module Burl
  module Recipe
    # How often a recipe a `Trigger:` line starts may run when it says nothing
    # of it (security-coordinator, note 2976): anyone who can write under the
    # watched note picks the moment. A recipe's own `Limit:` lines, part of
    # what is accepted, may say otherwise (Paul, REVIEW 2998). These are read
    # when burl is built, as `BURL_VERSION` is.
    module Trigger
      # A constant named `name`: the whole number above 0 that the variable
      # `variable` holds at build time, or `default` when it is not set.
      macro limit(name, variable, default)
        {% raw = env(variable.id.stringify) %}
        {% if raw == nil %}
          {{ name }} = {{ default }}
        {% elsif raw =~ /\A[1-9][0-9]{0,8}\z/ %}
          {{ name }} = {{ raw.id }}
        {% else %}
          {% raise variable.id.stringify + " must be a whole number above 0, not " + raw.stringify %}
        {% end %}
      end

      # Seconds between two triggered runs of one recipe on this computer.
      limit FLOOR_SECONDS, BURL_TRIGGER_FLOOR_SECONDS, 10

      # Triggered runs of one recipe that wrote, in one day, on this computer.
      limit DAY_CEILING, BURL_TRIGGER_DAY_CEILING, 500

      # Runs of one recipe that failed with none between that did not, after
      # which it is held, whatever its `Limit:` lines (Paul, REVIEW 3028).
      limit FAILURES_HELD, BURL_TRIGGER_FAILURES_HELD, 100
    end
  end
end
