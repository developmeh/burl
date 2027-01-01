require "./app"

module Burl
  module UI
    # A settings save that is refused says so in the footer (plan 285
    # SETTINGSATOMIC (4); Paul, 2026-11-22, REVIEW 1604 Q17: *"A footer line
    # naming the file and the reason, for example "settings not saved -
    # <reason>". Cost: one footer sentence and a frame. Buys: the person
    # knows the change will not survive a restart. Fails: a refusal repeated
    # on every setting change repeats the line."*)
    #
    # `Settings#save` has always returned false and written the reason to
    # stderr, and its callers, thirty-six of them, ignore the result. So the
    # refusal is reported from where it is decided, through
    # `Settings#on_refused`, and every caller gets the line without being
    # touched. It is said in the footer's error ink, as a refused write is
    # (`#say_refusal!`), and repeats with each refused save, as ruled.
    @[Part("window")]
    class App
      SETTINGS_REFUSED_PREFIX = "settings not saved - "

      private def wire_settings_refusal! : Nil
        @settings.on_refused = ->(reason : String) { say_refusal!("#{SETTINGS_REFUSED_PREFIX}#{reason}") }
      end

      # "settings-readonly" -- a script step: the settings file becomes
      # read-only, as it is when home-manager links it into the nix store,
      # so the next change a scenario makes is refused for real, by the
      # same check `Settings#save` makes. A step, not an action, so no
      # person can arm it. True when `step` was it, and called from
      # `#run_hook_step?` for `#run_script_step`'s cyclomatic budget.
      private def run_settings_step?(step : String) : Bool
        return false unless step == "settings-readonly"
        path = Settings.default_path
        File.write(path, "{}\n") unless File.exists?(path)
        File.chmod(path, 0o444)
        true
      end
    end
  end
end
