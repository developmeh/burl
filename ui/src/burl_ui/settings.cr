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

      # How long continuous editing may go before `Database#save` runs
      # anyway -- `Autosaver`'s `max_interval_seconds`, which used to be a
      # hardcoded constructor default with no way to reach it (see
      # `autosaver.cr`). 30s is the number the settings-expansion plan
      # specifies for this row (the mockup revision it cites for the
      # Settings panel is not the one committed here -- committed
      # `docs/design/mockups.html` predates that section entirely, so the
      # plan is the only source for it). It deliberately replaces the 60s
      # the tail autosaver was built with: a default nobody could see was
      # never a policy anyone had chosen.
      #
      # The floor is not cosmetic: `Database#save` is O(every note) (it
      # rebuilds the lean ZIP tail, ADR-0011), so a 1s interval on a large
      # database would spend the session saving. The ceiling is ten
      # minutes, past which "autosave" stops being a claim worth making.
      DEFAULT_AUTOSAVE_INTERVAL_SECONDS = 30
      MIN_AUTOSAVE_INTERVAL_SECONDS     =  5
      MAX_AUTOSAVE_INTERVAL_SECONDS     = 600

      # Whether quitting runs `Database#save` (WAL checkpoint + lean-tail
      # rebuild) for a database with unsaved changes.
      #
      # What it does *not* gate is `App#flush_body!` -- the in-memory
      # editor buffer still lands in SQLite on the way out either way.
      # That write is a single cheap `UPDATE`, WAL makes it durable the
      # instant it runs, and dropping it would be data loss the user did
      # not ask for. Turning this off costs the *derived* tail its
      # freshness (it is rebuilt on the next save), not any note's text.
      DEFAULT_SAVE_ON_CLOSE = true

      # Where the body pane wraps: `"window"` (the pane's own width,
      # which is what burl has always done) or a fixed column count as a
      # decimal string.
      #
      # A string rather than an `Int32?` because that is what rides the
      # JSON file most legibly ("window" says what it means where a
      # `null` would not), and because the panel's dropdown is a list of
      # these exact values. `#wrap_columns` below is the one place the
      # string is turned back into the number `App#update` needs, so a
      # hand-edited or future-version value degrades to "window" rather
      # than crashing.
      DEFAULT_WRAP_AT = "window"
      WRAP_AT_OPTIONS = ["window", "60", "80", "100"]
      # The same list as raygui wants it: `GuiDropdownBox` takes one
      # `;`-separated string plus an index into it, not an array (checked
      # against raygui.h's `GuiTextSplit(text, ';', ...)`, not assumed).
      # Kept next to `WRAP_AT_OPTIONS` because the two must stay the same
      # length and the same order; a spec asserts exactly that.
      WRAP_AT_LABELS = "window;60 columns;80 columns;100 columns"

      # Defaults live on the declarations, not only in `#initialize`, and
      # that is load-bearing for more than brevity: `JSON::Serializable`
      # falls back to an instance variable's default when the key is
      # missing, and raises when there is none. Without these, the first
      # run after this change would fail to parse every settings.json
      # ever written by the previous version (which holds `font_size`
      # alone) instead of picking these up. Covered by a spec that loads
      # exactly that older file.
      property font_size : Int32 = DEFAULT_FONT_SIZE
      property autosave_interval_seconds : Int32 = DEFAULT_AUTOSAVE_INTERVAL_SECONDS
      property save_on_close : Bool = DEFAULT_SAVE_ON_CLOSE
      property wrap_at : String = DEFAULT_WRAP_AT

      def initialize(@font_size : Int32 = DEFAULT_FONT_SIZE,
                     @autosave_interval_seconds : Int32 = DEFAULT_AUTOSAVE_INTERVAL_SECONDS,
                     @save_on_close : Bool = DEFAULT_SAVE_ON_CLOSE,
                     @wrap_at : String = DEFAULT_WRAP_AT)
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

      # Every write to `font_size` goes through here, clamped once.
      #
      # It used to be enough for the two stepping methods below to clamp
      # themselves, because they were the only writers. The settings
      # panel's font row is a `Raygui.spinner` now, and a spinner hands
      # back whatever the user typed or clicked to -- so "the value is in
      # range" has to be a property of the setter, not of the two callers
      # that happened to exist first.
      def set_font_size!(size : Int32) : Nil
        @font_size = size.clamp(MIN_FONT_SIZE, MAX_FONT_SIZE)
      end

      def increase_font! : Nil
        set_font_size!(@font_size + 1)
      end

      def decrease_font! : Nil
        set_font_size!(@font_size - 1)
      end

      def set_autosave_interval!(seconds : Int32) : Nil
        @autosave_interval_seconds = seconds.clamp(MIN_AUTOSAVE_INTERVAL_SECONDS, MAX_AUTOSAVE_INTERVAL_SECONDS)
      end

      # The fixed column count the body pane should wrap at, or `nil` for
      # "as wide as the pane is" -- the behaviour burl has always had and
      # still the default.
      #
      # Anything unrecognised reads as `nil` rather than raising: this
      # value comes off a JSON file a person can edit, and a typo there
      # should cost the setting, not the app. Same tolerance
      # `Settings.load` already extends to a corrupt file as a whole.
      def wrap_columns : Int32?
        return nil if @wrap_at == DEFAULT_WRAP_AT
        columns = @wrap_at.to_i?
        return nil unless columns && columns > 0
        columns
      end

      # Which entry of `WRAP_AT_OPTIONS` the current value is -- what
      # `Raygui.dropdown_box` takes and returns. An unknown value shows as
      # "window", matching what `#wrap_columns` does with it.
      def wrap_at_index : Int32
        WRAP_AT_OPTIONS.index(@wrap_at) || 0
      end

      # Cycles rather than clamps: this is what the panel's keyboard/
      # scripted path steps through, and a two-ended list of four with no
      # way back round would need two verbs to do one thing.
      def set_wrap_at_index!(index : Int32) : Nil
        @wrap_at = WRAP_AT_OPTIONS[index % WRAP_AT_OPTIONS.size]
      end
    end
  end
end
