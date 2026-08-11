require "json"

module Burl
  module UI
    # App-level preferences -- deliberately outside the `.burl` file
    # (font size isn't document data, and a setting should follow the
    # person, not travel with whichever database they happen to have
    # open) so this lives in its own small XDG-style JSON file instead.
    #
    # A plain mutable class, not a `record`: `App` holds one instance for
    # its whole lifetime and mutates it in place as the settings panel
    # adjusts values, the same shape `Autosaver` already uses for
    # long-lived state that changes under it.
    class Settings
      include JSON::Serializable

      DEFAULT_FONT_SIZE = 18
      # `ROW_HEIGHT` (app.cr) is a fixed 22px; a font past this starts
      # crowding a row's own vertical padding. Not derived from
      # `ROW_HEIGHT` itself to avoid a load-order dependency between two
      # files that reopen different classes -- just kept in sync by eye,
      # same as the "10px/char" comment this whole feature replaces used
      # to be.
      MAX_FONT_SIZE = 20
      MIN_FONT_SIZE = 10

      property font_size : Int32

      def initialize(@font_size : Int32 = DEFAULT_FONT_SIZE)
      end

      # `BURL_UI_SETTINGS` overrides the real path the same way
      # `BURL_UI_SCREENSHOT`/`BURL_UI_MANIFEST`/`BURL_UI_SCRIPT` already
      # do (see `ui.cr`) -- what lets the render harness isolate every
      # scenario from whatever a real developer's own font size happens
      # to be, instead of a golden silently depending on it.
      def self.default_path : String
        ENV["BURL_UI_SETTINGS"]? || File.join(config_dir, "settings.json")
      end

      private def self.config_dir : String
        base = ENV["XDG_CONFIG_HOME"]?.presence || File.join(Path.home.to_s, ".config")
        File.join(base, "burl")
      end

      # Missing file (first run) or a corrupt one (hand-edited, or from a
      # future version with fields this one doesn't understand) both fall
      # back to defaults rather than crash the app over a preferences
      # file -- losing a remembered font size is a minor annoyance, not
      # something worth refusing to start over.
      def self.load(path : String = default_path) : Settings
        return new unless File.exists?(path)
        begin
          from_json(File.read(path))
        rescue JSON::ParseException
          new
        end
      end

      def save(path : String = self.class.default_path) : Nil
        dir = File.dirname(path)
        Dir.mkdir_p(dir) unless Dir.exists?(dir)
        File.write(path, to_json)
      end

      def increase_font! : Nil
        @font_size = {@font_size + 1, MAX_FONT_SIZE}.min
      end

      def decrease_font! : Nil
        @font_size = {@font_size - 1, MIN_FONT_SIZE}.max
      end
    end
  end
end
