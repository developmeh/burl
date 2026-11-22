require "./keymap"
require "./keymap_text"

module Burl
  module Keys
    # Your own keys (plan 1501 slice 3-1): ADR-0057 §2's first layer, read
    # over the default table. A row is ADR-0057 §1's shape, keyed
    # `<mode>:<chord>` with the chord in `ChordText`'s normal form, and its
    # value is an action's name, or empty for "this chord does nothing in
    # this mode". The UI stores them per machine (`Settings#key_overrides`);
    # the notebook's layer (slice 4) reads the same rows.
    module Layer
      # The modes where a plain key types text. A chord bound there must
      # hold Accel or Alt, or be a function key: Shift and a letter types a
      # capital (ADR-0057 §1 and its accel amendment, burl-coordinator's
      # ruling 3 on slice 3). Everywhere's keys fire in all of them. The
      # link picker and the recipe completer are here because typing goes
      # on into the body under them: their chains run first and end the
      # frame, so a plain key bound there would never be typed
      # (burl-support2's break pass on slice 3-1).
      TYPING_MODES = [
        Mode::Everywhere, Mode::Edit, Mode::Field, Mode::Inline, Mode::MergeEditor,
        Mode::Rename, Mode::Find, Mode::Search, Mode::SearchFilter, Mode::Tasks,
        Mode::ViewQuery, Mode::NoteFind, Mode::FileBrowser, Mode::ThemeEditor,
        Mode::Identity, Mode::Serve, Mode::Tracing, Mode::LinkPicker,
        Mode::RecipeComplete, Mode::VerbValues,
        # The shader editor (plan 186 slice 10): its source and a new
        # shader's name field both take typing.
        Mode::ShaderEdit, Mode::KeyBindings,
      ]

      FUNCTION_KEYS = [
        Key::F1, Key::F2, Key::F3, Key::F4, Key::F5, Key::F6,
        Key::F7, Key::F8, Key::F9, Key::F10, Key::F11, Key::F12,
      ]

      # One usable row: `action` empty unbinds `chord` in `mode`.
      record Entry, mode : Mode, chord : Chord, action : String

      # A mode as a row spells it: `tree`, `merge_editor`.
      def self.mode_name(mode : Mode) : String
        mode.to_s.underscore
      end

      def self.parse_mode(name : String) : Mode?
        Mode.values.find { |mode| mode_name(mode) == name }
      end

      # The row key for `chord` in `mode`.
      def self.key(mode : Mode, chord : Chord) : String
        "#{mode_name(mode)}:#{ChordText.format(chord)}"
      end

      # Whether `chord` may be bound in `mode` at all (ADR-0057 §1).
      def self.allowed?(mode : Mode, chord : Chord) : Bool
        return true unless TYPING_MODES.includes?(mode)
        chord.mods.accel? || chord.mods.alt? || FUNCTION_KEYS.includes?(chord.key)
      end

      # The rows of `overrides` that can apply over `default`, in key order.
      # A malformed row -- an unknown mode, a chord not in normal form, an
      # action the mode has no default row for, or a plain key where typing
      # enters text, or a chord Everywhere's row already takes -- is left
      # out, as ADR-0057 §1 keeps and ignores any malformed row. It stays in
      # the file; it just does nothing.
      def self.entries(overrides : Hash(String, String), default : Keymap) : Array(Entry)
        candidates = overrides.keys.sort!.compact_map do |key|
          name, sep, text = key.partition(':')
          next if sep.empty?
          mode = parse_mode(name) || next
          chord = ChordText.parse(text) || next
          action = overrides[key]
          unless action.empty?
            next unless allowed?(mode, chord)
            next unless default.rows.any? { |row| row.mode == mode && row.action == action }
          end
          Entry.new(mode, chord, action)
        end
        everywhere = everywhere_chords(candidates, default)
        candidates.reject do |entry|
          !entry.mode.everywhere? && !entry.action.empty? &&
            everywhere.any? { |(action, chord)| action != entry.action && chord.key == entry.chord.key && chord.matches?(entry.chord.mods) }
        end
      end

      # Everywhere's keys once your Everywhere rows apply, as (action,
      # chord). Everywhere's chain is asked before any mode's
      # (`App#update_after_layout`) and ends the frame, so a chord one of
      # these takes is heard nowhere else, and a row of yours on it in
      # another mode could never fire. Only a hand-edited file can hold
      # such a row; the bindings view refuses it as a clash
      # (burl-support2's note on slice 3-1).
      private def self.everywhere_chords(entries : Array(Entry), default : Keymap) : Array({String, Chord})
        mine = entries.select(&.mode.everywhere?)
        kept = default.rows.select(&.mode.everywhere?).reject do |row|
          mine.any? { |entry| (!entry.action.empty? && entry.action == row.action) || fires_on?(row, entry.chord) }
        end
        kept.map { |row| {row.action, row.chord} } +
          mine.reject(&.action.empty?).map { |entry| {entry.action, Chord.new(entry.chord.key, entry.chord.mods)} }
      end

      # Whether `row`'s chord fires when exactly `chord` is held.
      def self.fires_on?(row : Binding, chord : Chord) : Bool
        row.chord.key == chord.key && row.chord.matches?(chord.mods)
      end
    end

    class Keymap
      # The table `overrides` makes of `default`, in each mode that has a
      # row (burl-coordinator's rulings on slice 3, 2026-11-18):
      # - an action you bind in a mode loses its default keys there, as
      #   KB6 draws a moved key replacing the old one;
      # - a default row that fires on a chord you claimed (bound or
      #   unbound) goes, through its ignore mask;
      # - your row takes the default's chain, arm and trigger, at the
      #   default's place, with an exact chord: a key fires only on what
      #   you pressed (ruling 1). An action with default rows in several
      #   chains of one mode gets one row in each.
      # With no usable rows the default itself is answered.
      def self.effective(default : Keymap, overrides : Hash(String, String)) : Keymap
        entries = Layer.entries(overrides, default)
        return default if entries.empty?
        Keymap.new(effective_rows(default.rows, entries))
      end

      private def self.effective_rows(rows : Array(Binding), entries : Array(Layer::Entry)) : Array(Binding)
        inserts = Hash(Int32, Array(Binding)).new { |hash, key| hash[key] = [] of Binding }
        entries.each do |entry|
          next if entry.action.empty?
          seen = Set(Chain).new
          rows.each_with_index do |row, index|
            next unless row.mode == entry.mode && row.action == entry.action
            next unless seen.add?(row.chain)
            chord = Chord.new(entry.chord.key, entry.chord.mods)
            inserts[index] << Binding.new(row.chain, row.arm, chord, entry.action, row.trigger)
          end
        end
        result = [] of Binding
        rows.each_with_index do |row, index|
          result.concat(inserts[index]) if inserts.has_key?(index)
          result << row unless replaced?(row, entries)
        end
        result
      end

      private def self.replaced?(row : Binding, entries : Array(Layer::Entry)) : Bool
        entries.any? do |entry|
          entry.mode == row.mode &&
            ((!entry.action.empty? && entry.action == row.action) || Layer.fires_on?(row, entry.chord))
        end
      end

      # The row `chord` would collide with if `action` took it, or nil
      # (burl-coordinator's ruling 2 on slice 3): any row of another action
      # that fires on that chord, through its ignore mask, in a mode where
      # `action` has a row. Everywhere's rows fire in every mode, so they
      # are checked from every mode, and an Everywhere action is checked
      # against every mode. A refusal names the row's action and mode.
      def clash(action : String, chord : Chord) : Binding?
        modes = @rows.select { |row| row.action == action }.map(&.mode).uniq!
        everywhere = modes.includes?(Mode::Everywhere)
        @rows.find do |row|
          next false if row.action == action
          next false unless everywhere || row.mode.everywhere? || modes.includes?(row.mode)
          Layer.fires_on?(row, chord)
        end
      end
    end
  end
end
