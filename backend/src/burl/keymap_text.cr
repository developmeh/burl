require "./keymap"

module Burl
  module Keys
    # A chord as a notebook's key row spells it: `key:<mode>:<chord>`
    # (ADR-0057 §1, and its 2026-11-18 amendment). One normal form, so
    # one chord is only ever one row: the modifiers in the order
    # `accel`, `alt`, `shift`, each at most once, then the key, all lower
    # case, joined by `+`.
    #
    # `ctrl` is refused, not read as `accel`. Accel is Cmd on macOS, so a
    # row reading `ctrl+l` means two different chords on two machines; and
    # if it were normalized, `ctrl+l` and `accel+l` would be two rows for
    # one chord. A refused chord is a malformed row: kept, as every
    # unknown row is, and ignored (§1).
    module ChordText
      MOD_NAMES = {Mods::Accel => "accel", Mods::Alt => "alt", Mods::Shift => "shift"}

      # The key's name in a row: its character where it has one,
      # otherwise a lower-case word. A key the table cannot name yet is
      # refused. Space is written as a word: a row cannot end in a space.
      KEY_NAMES = begin
        names = {} of Key => String
        Key.each do |key|
          names[key] = case key
                       when .comma?         then ","
                       when .minus?         then "-"
                       when .equal?         then "="
                       when .left_bracket?  then "["
                       when .right_bracket? then "]"
                       when .zero?          then "0"
                       when .one?           then "1"
                       when .two?           then "2"
                       when .three?         then "3"
                       when .four?          then "4"
                       when .five?          then "5"
                       when .six?           then "6"
                       when .seven?         then "7"
                       when .eight?         then "8"
                       when .nine?          then "9"
                       when .apostrophe?    then "'"
                       when .period?        then "."
                       when .slash?         then "/"
                       when .semicolon?     then ";"
                       when .backslash?     then "\\"
                       when .grave?         then "`"
                       else                      key.to_s.downcase
                       end
        end
        names
      end

      KEYS_BY_NAME = KEY_NAMES.invert

      # The row text for `chord`, from its required modifiers. A row
      # names what to press, so `ignore` has no spelling here.
      def self.format(chord : Chord) : String
        parts = MOD_NAMES.compact_map { |mod, name| name if chord.mods.includes?(mod) }
        parts << KEY_NAMES[chord.key]
        parts.join('+')
      end

      # The chord a row's text names, or nil when the text is not in the
      # normal form `format` writes.
      def self.parse(text : String) : Chord?
        return nil if text.empty?
        parts = text.split('+')
        # A `+` key would split into an empty last part; it has no row.
        return nil if parts.any?(&.empty?)
        key = KEYS_BY_NAME[parts.pop]? || return nil
        mods = Mods::None
        order = MOD_NAMES.values
        last = -1
        parts.each do |part|
          index = order.index(part) || return nil
          return nil if index <= last
          last = index
          mods |= MOD_NAMES.key_for(part)
        end
        Chord.new(key, mods)
      end
    end
  end
end
