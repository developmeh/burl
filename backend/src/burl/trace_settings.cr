require "json"
require "./paths"

module Burl
  module Trace
    # What a tracing resolution needs out of the person's `settings.json`
    # (ADR-0044 §4): whether the panel's checkbox is on, where the
    # collector is, and which CA to trust it with. Nothing else in that
    # file is this module's business -- `Burl::UI::Settings` owns
    # `font_size`, `theme` and the rest, and this reader does not parse
    # them.
    record FileConfig,
      enabled : Bool = false,
      endpoint : String = "",
      ca_file : String = ""

    # Reads `settings.json` for the three tracing keys, so `burl-mcp`
    # (which links `backend/` and nothing in `ui/`) follows the same
    # per-machine setting a person turned on in burl-ui's panel --
    # Paul's ruling in ADR-0044 §4: *"follows the burl machine's
    # settings"*.
    #
    # ## Why this cannot simply call `Burl::UI::Settings.load`
    #
    # `ui/shard.yml` depends on `burl-backend`; this shard depends on
    # neither `ui/` nor raylib, and must not (`Burl::Paths`' own header
    # makes the identical argument for the config-directory seam this
    # module forwards to). So the path rule --
    # `ENV["BURL_UI_SETTINGS"]? || File.join(config_dir, "settings.json")`
    # -- and the JSON read are spelled a second time here, on
    # `Burl::UI::Settings::THEME_OPTIONS`'s terms for `Theme::ALL`: this
    # module has no dependency past `json` and `Burl::Paths`, and keeps
    # it that way. `ui/spec/trace_settings_spec.cr` (which CAN see both
    # `Burl::UI::Settings` and this module) asserts the two path rules
    # agree, including under `BURL_UI_SETTINGS`.
    #
    # ## A reader and never a writer
    #
    # There is no method on this module that opens `settings.json` for
    # output -- not "unused", *absent*, so `burl-mcp` cannot rewrite the
    # person's preferences even by a future author's mistake. The same
    # "reach, not authorship" argument ADR-0015's amendment makes for a
    # database connection applies here to a file: the tool surface a
    # binary is given decides what it can do to something it can reach,
    # and this binary is given no way to write this file at all.
    #
    # ## Corrupt costs the setting, not the process
    #
    # The identical stance `Burl::UI::Settings.load` already takes for
    # this same file, restated here because that method lives in a shard
    # this one cannot call into and must not drift from. A missing file,
    # a syntactically broken one, one whose `tracing_endpoint` is a
    # number instead of a string, or one that is not a JSON object at
    # all (an array, a bare string) all answer the all-off default
    # rather than raising -- `burl-mcp` must not fail to start, or fail
    # a request, over a preferences file it does not own.
    module Settings
      # `BURL_UI_SETTINGS` overrides the path exactly as
      # `Burl::UI::Settings.default_path` does -- see that method's own
      # comment for why the override exists (the render harness's
      # isolation from a real `settings.json`, which a test of the MCP
      # reader needs exactly as much).
      def self.default_path : String
        ENV["BURL_UI_SETTINGS"]? || File.join(Paths.config_dir, "settings.json")
      end

      def self.read(path : String = default_path) : FileConfig
        return FileConfig.new unless File.exists?(path)
        json = JSON.parse(File.read(path))
        FileConfig.new(
          enabled: json["tracing_enabled"]?.try(&.as_bool?) || false,
          endpoint: json["tracing_endpoint"]?.try(&.as_s?) || "",
          ca_file: expand_tilde(json["tracing_ca_file"]?.try(&.as_s?) || ""),
        )
      rescue Exception
        FileConfig.new
      end

      # `~` and `~/...` expand against the real home directory, the way
      # `Burl::UI::Settings#record_recent!` expands a database path on
      # the way in -- spelled a second time for `.default_path`'s
      # reason. `File.expand_path` does NOT do this (checked, not
      # assumed: it resolves `.` and `..` and leaves a leading `~`
      # untouched), which is why this exists rather than a call to it.
      def self.expand_tilde(path : String) : String
        return path if path.empty?
        return path unless path == "~" || path.starts_with?("~/")
        home = Path.home.to_s
        path == "~" ? home : File.join(home, path[2..])
      end
    end
  end
end
