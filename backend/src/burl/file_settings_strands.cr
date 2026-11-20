require "./file_settings"
require "./keymap"

module Burl
  class FileSettings
    # ADR-0057 §3, as amended 2026-11-18: after a drain's per-key merge, an
    # action that had a notebook key (a `key:<mode>:<chord>` row naming it)
    # in the base or on either side, and has none now, is *stranded*. The
    # repair only deletes rows, reads the three versions and the build's own
    # key table, and never a clock, so every copy that merges the same
    # versions with the same table repairs them alike.
    #
    # Readings, accepted by burl-coordinator on 2026-11-20 and recorded in
    # the ADR: an action is a (mode, action) pair; "its default chord" is
    # each of its own chords in that mode; "has another key" counts a row in
    # the same mode naming it, or an own chord of it with no row on that
    # chord; and §3's step 1 deletes nothing, since a stranded action has no
    # row naming it.
    module Strands
      PREFIX = "key:"

      # A row that names `action` in `mode`, as the key layer reads it: a
      # known mode, a chord that parses, a chord the mode allows, and an
      # action the build's table has in that mode. Any other row is left
      # exactly as it is.
      record KeyRow, mode : Keys::Mode, chord : Keys::Chord, action : String

      def self.parse(key : String, value : String, own : Keys::Keymap) : KeyRow?
        return nil unless key.starts_with?(PREFIX)
        name, sep, text = key.lchop(PREFIX).partition(':')
        return nil if sep.empty?
        mode = Keys::Layer.parse_mode(name) || return nil
        chord = Keys::ChordText.parse(text) || return nil
        return nil unless Keys::Layer.allowed?(mode, chord)
        unless value.empty?
          return nil unless own.rows.any? { |row| row.mode == mode && row.action == value }
        end
        KeyRow.new(mode, chord, value)
      end

      def self.row_key(mode : Keys::Mode, chord : Keys::Chord) : String
        "#{PREFIX}#{Keys::Layer.key(mode, chord)}"
      end

      def self.repair(base : Hash(String, String), mine : Hash(String, Pin), theirs : Hash(String, Pin),
                      merged : Merged, own : Keys::Keymap) : Merged
        rows = merged.rows.dup
        stranded = [] of {Keys::Mode, String}
        named = named_actions(base, own) + named_actions(mine.transform_values(&.value), own) +
                named_actions(theirs.transform_values(&.value), own)
        named.uniq.each { |pair| stranded << pair unless keyed?(rows, own, pair) }
        return merged if stranded.empty?
        queue = stranded.dup
        while pair = queue.shift?
          mode, action = pair
          # Step 1 would drop the action's own rows; a stranded action has
          # none, so there is nothing for it to drop.
          own_keys(own, mode, action).each do |key|
            row = rows[key]? || next # rule:strandownfree
            # A row the key layer does not read is never touched (reading 1),
            # such as one naming an action a newer build has and this one
            # does not (burl-support2's M1). An empty value still parses.
            next unless parse(key, row.value, own)    # rule:strandunknown
            next if changed?(key, base, mine, theirs) # rule:strandkeepchanged
            other = row.value
            if other.empty? || other_key?(rows, own, {mode, other}, except: key)
              rows.delete(key) # rule:strandstep2
            else
              rows.delete(key) # rule:strandstep3
              queue << {mode, other}
            end
          end
        end
        Merged.new(rows, carried(rows, mine))
      end

      # Every (mode, action) a valid, non-empty key row names in `values`.
      private def self.named_actions(values : Hash(String, String), own : Keys::Keymap) : Array({Keys::Mode, String})
        values.compact_map do |key, value|
          next if value.empty?
          parse(key, value, own).try { |row| {row.mode, row.action} }
        end
      end

      private def self.keyed?(rows : Hash(String, Pin), own : Keys::Keymap, pair : {Keys::Mode, String}) : Bool
        rows.any? { |key, pin| names?(key, pin.value, own, pair) }
      end

      private def self.names?(key : String, value : String, own : Keys::Keymap, pair : {Keys::Mode, String}) : Bool
        return false unless value == pair[1]
        parse(key, value, own).try(&.mode) == pair[0]
      end

      # The action's own chords in `mode`, as row keys, once each.
      private def self.own_keys(own : Keys::Keymap, mode : Keys::Mode, action : String) : Array(String)
        own.rows.select { |row| row.mode == mode && row.action == action }.map { |row| row_key(mode, row.chord) }.uniq!
      end

      # Whether `pair` still has a key with the row at `except` gone: a row
      # naming it, or an own chord of it that no row covers.
      private def self.other_key?(rows : Hash(String, Pin), own : Keys::Keymap, pair : {Keys::Mode, String},
                                  except : String) : Bool
        return true if rows.any? { |key, pin| key != except && names?(key, pin.value, own, pair) }
        own_keys(own, pair[0], pair[1]).any? { |key| key != except && !rows.has_key?(key) }
      end

      # The amendment's exception: a row either copy added or changed since
      # the base is a person's choice, and the repair never deletes it.
      private def self.changed?(key : String, base : Hash(String, String), mine : Hash(String, Pin),
                                theirs : Hash(String, Pin)) : Bool
        was = base[key]?
        {mine[key]?, theirs[key]?}.any? { |side| side && side.value != was }
      end

      # The keys whose value or presence the repaired rows leave different
      # from mine's, as `FileSettings.merge` counts them.
      private def self.carried(rows : Hash(String, Pin), mine : Hash(String, Pin)) : Array(String)
        (rows.keys + mine.keys).uniq.sort!.reject { |key| rows[key]?.try(&.value) == mine[key]?.try(&.value) }
      end
    end
  end
end
