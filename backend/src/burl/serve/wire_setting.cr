require "json"
require "../paths"

module Burl
  module Serve
    # Plan 247, WIRECOMPRESS (coordinator ruling, 2026-11-24: phone only,
    # by default). Whether a desktop or laptop client asks a host to gzip
    # the snapshot it pulls: the machine's `settings.json` key `wire_gzip`,
    # `false` when the key, the file or the JSON is missing or wrong. The
    # phone engine does not read it -- it always asks, because a phone's
    # link is the slow one (ADR-0034's amendment has the measured
    # crossover, about 55 MB/s of link against a host that compresses at
    # about 60 MB/s). There is no panel row for it: edit the file.
    module WireSetting
      KEY = "wire_gzip"

      def self.default_path : String
        ENV["BURL_UI_SETTINGS"]? || File.join(Paths.config_dir, "settings.json")
      end

      def self.enabled?(path : String = default_path) : Bool
        return false unless File.exists?(path)
        JSON.parse(File.read(path))[KEY]?.try(&.as_bool?) || false
      rescue Exception
        false
      end
    end
  end
end
