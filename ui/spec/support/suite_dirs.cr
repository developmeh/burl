# The UI suite's own directory, and its own home inside it (plan 285,
# LEAKGUARD-CONFIGBLIND). Required by spec_helper.cr before anything that
# makes a file, so every file the suite makes lands where the leak guard
# looks.
#
# Measured on the box before this (a throwaway probe spec at 62668a62):
#
#     HOME="/build" XDG_CONFIG_HOME=nil XDG_CACHE_HOME="/build/<...>uc"
#     tempdir=/build/burl-ui-spec-224-e9e2b6b2  config_dir=/build/.config/burl
#     wrote /build/.config/burl/probe-left-behind
#     guard sees: []   -> "0 new in /build/burl-ui-spec-...", green
#
# The guard scanned the suite's temp dir (FLAKY TMPGUARD), and HOME was not
# in it, so nothing a spec left under ~ was seen, `.config` included. The
# run's spec cache and account home (`uc`, `uh`, plan 284) were made before
# that dir existed, outside it, and nothing removed them. And on a local
# run, anything following HOME wrote into the person's own ~/.config.
#
# Made once, by the process the run started. A child the suite starts
# re-runs this binary and inherits all of it through the environment, so
# it makes nothing of its own here.
module SuiteDirs
  def self.setup!(outer : String = Dir.tempdir) : String
    if dir = ENV["BURL_SPEC_SUITE_DIR"]?
      return dir
    end
    dir = File.join(outer, "burl-ui-spec-#{Process.pid}-#{Random::Secure.hex(4)}")
    Dir.mkdir(dir, 0o700)
    home = File.join(dir, "home")
    Dir.mkdir(home, 0o700)
    ENV["BURL_SPEC_SUITE_DIR"] = dir
    # FLAKY TMPGUARD (plan 281): a dir nobody else writes to, so an entry
    # in it is the suite's.
    ENV["TMPDIR"] = dir
    ENV["HOME"] = home
    ENV["XDG_CONFIG_HOME"] = File.join(home, ".config")
    ENV["XDG_DATA_HOME"] = File.join(home, ".local", "share")
    ENV["XDG_STATE_HOME"] = File.join(home, ".local", "state")
    dir
  end
end

SUITE_DIR = SuiteDirs.setup!

# Every example gets its own settings file (plan 285, LEAKGUARD-CONFIGBLIND,
# burl-coordinator's option A). A spec that builds an `App` with no
# `BURL_UI_SETTINGS` saves settings to the default path: before this lane,
# on a laptop, the person's own ~/.config/burl/settings.json; with the
# suite's own HOME, one settings.json every such example shared, so one
# example's saved settings could change what a later one read. Measured by
# an around_each probe once the guard could see ~: drain_footer_spec:188,
# every example of recipe_verb_app_spec, two of send_panel_spec, and
# svg_child_spec:87, at least.
#
# So each example starts pointed at a fresh file in a dir of its own, which
# goes when it ends. An example that sets `BURL_UI_SETTINGS` itself keeps
# it: its assignment is made inside the run, over this one.
Spec.around_each do |example|
  previous = ENV["BURL_UI_SETTINGS"]?
  dir = File.tempname("us")
  Dir.mkdir(dir)
  ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
  begin
    example.run
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    FileUtils.rm_rf(dir)
  end
end
