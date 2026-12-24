module Burl
  module Recipe
    # The bounds on recipes a `Trigger:` line starts (security-coordinator,
    # note 2976): anyone who can write under the watched note picks the
    # moment, so these say how often. There is no "off" and no setting. They
    # are read when burl is built, as `BURL_VERSION` is.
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
      limit FLOOR_SECONDS, BURL_TRIGGER_FLOOR_SECONDS, 60

      # Triggered runs of one recipe that wrote, in one day, on this computer.
      limit DAY_CEILING, BURL_TRIGGER_DAY_CEILING, 500
    end
  end
end
