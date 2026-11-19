require "./keymap"
require "./version"

module Burl
  module UI
    # What the key bindings view lists (plan 1501 slice 3-2, frames KB2,
    # KB3 and KB8 on note 1520): every key in the live table, grouped by
    # the mode it works in, one row per label, with FROM saying whether
    # the key is the default or yours. Pure, so a spec drives it without
    # a window; `App` draws it (app_key_bindings.cr).
    module KeyBindings
      # One key on a row: what it fires and where.
      record Chip, text : String, mode : Keys::Mode, chord : Keys::Chord, action : String

      # One row: a label, its keys, and whether any is yours. `chips` is
      # empty when you unbound every key the row's actions had.
      record Row, mode : Keys::Mode, label : String, actions : Array(String), chips : Array(Chip), yours : Bool do
        def from : String
          yours ? "yours" : "default"
        end
      end

      record Group, mode : Keys::Mode, title : String, rows : Array(Row)

      # The filter's chips (KB2): All, Reading, Editing, Dialogs.
      enum Category
        All
        Reading
        Editing
        Dialogs
      end

      READING = [Keys::Mode::Tree, Keys::Mode::Read]
      EDITING = [Keys::Mode::Edit, Keys::Mode::Field, Keys::Mode::Inline, Keys::Mode::MergeEditor]

      # The groups' order (KB2): Everywhere, then reading, then editing,
      # then each dialog in the table's own order.
      FIRST = [Keys::Mode::Everywhere] + READING + EDITING

      TITLES = {
        Keys::Mode::Everywhere  => "Everywhere",
        Keys::Mode::Tree        => "Reading: the tree",
        Keys::Mode::Read        => "Reading: the note",
        Keys::Mode::Edit        => "Editing",
        Keys::Mode::Field       => "Editing: text fields",
        Keys::Mode::Inline      => "Editing: fields in the note",
        Keys::Mode::MergeEditor => "Editing: the merge editor",
      }

      # A row's words, by action. Actions that share a label in one mode
      # share a row (KB2's "Move the selection" is Up and Down). An action
      # with no label here is named from its action name; those are
      # mostly the dialogs', worded later.
      LABELS = {
        "quit"                   => "Quit",
        "up"                     => "Move the selection",
        "down"                   => "Move the selection",
        "reorder-up"             => "Move the note up or down",
        "reorder-down"           => "Move the note up or down",
        "left"                   => "Collapse, expand",
        "right"                  => "Collapse, expand",
        "nav-back"               => "Go back through followed links",
        "create-sibling"         => "New note below / as a child",
        "create-child"           => "New note below / as a child",
        "delete"                 => "Delete the note",
        "indent"                 => "Indent, outdent",
        "outdent"                => "Indent, outdent",
        "rename"                 => "Rename",
        "file-menu"              => "Open the menu",
        "edit-body"              => "Edit the note",
        "note-find"              => "Find in the note",
        "find"                   => "Go to a note by title or number",
        "search"                 => "Search every note",
        "tasks"                  => "Tasks",
        "next-action"            => "Next open question or task",
        "prev-action"            => "Previous open question or task",
        "settings"               => "Settings",
        "icon"                   => "Choose the note's icon",
        "note-ids-toggle"        => "Show note numbers",
        "new-database"           => "New notebook",
        "open-database"          => "Open a notebook",
        "copy"                   => "Copy",
        "copy-note-ref-embed"    => "Copy a link that embeds the note",
        "cut"                    => "Cut",
        "paste"                  => "Paste",
        "undo"                   => "Undo",
        "redo"                   => "Redo",
        "save"                   => "Save",
        "escape"                 => "Close, or step back",
        "read-left"              => "Move the caret",
        "read-right"             => "Move the caret",
        "read-up"                => "Move the caret",
        "read-down"              => "Move the caret",
        "read-home"              => "Start or end of the line",
        "read-end"               => "Start or end of the line",
        "read-word-left"         => "Move by word",
        "read-word-right"        => "Move by word",
        "read-extend-left"       => "Select",
        "read-extend-right"      => "Select",
        "read-extend-up"         => "Select",
        "read-extend-down"       => "Select",
        "read-extend-home"       => "Select to the start or end of the line",
        "read-extend-end"        => "Select to the start or end of the line",
        "read-extend-word-left"  => "Select by word",
        "read-extend-word-right" => "Select by word",
        "read-edit"              => "Edit at the caret",
        "editor-left"            => "Move the caret",
        "editor-right"           => "Move the caret",
        "editor-up"              => "Move the caret",
        "editor-down"            => "Move the caret",
        "editor-home"            => "Start or end of the line",
        "editor-end"             => "Start or end of the line",
        "editor-extend-left"     => "Select",
        "editor-extend-right"    => "Select",
        "editor-extend-up"       => "Select",
        "editor-extend-down"     => "Select",
        "editor-extend-home"     => "Select to the start or end of the line",
        "editor-extend-end"      => "Select to the start or end of the line",
        "word-left"              => "Move by word",
        "word-right"             => "Move by word",
        "select-word-left"       => "Select by word",
        "select-word-right"      => "Select by word",
        "editor-delete-backward" => "Delete back, delete forward",
        "editor-delete-forward"  => "Delete back, delete forward",
        "editor-undo"            => "Undo",
        "editor-redo"            => "Redo",
        "editor-select-next"     => "Select the next match too",
        "editor-escape"          => "Stop editing",
        "newline"                => "New line",
        "indent-lines"           => "Indent, outdent the lines",
        "outdent-lines"          => "Indent, outdent the lines",
        "follow-link"            => "Follow the link",
        "select-all"             => "Select all",
      }

      # Words a row also answers to in the filter, beyond its label, its
      # actions and its keys (KB3: "find" finds Search every note).
      KEYWORDS = {
        "search" => "find",
      }

      def self.title(mode : Keys::Mode) : String
        TITLES[mode]? || humanize(mode.to_s.underscore)
      end

      def self.label(action : String) : String
        LABELS[action]? || humanize(action.lchop("direct-"))
      end

      private def self.humanize(name : String) : String
        name.tr("-_", "  ").capitalize
      end

      # A chord as the view writes it: `Ctrl+Shift+F` (Cmd on a Mac),
      # `Alt+Up`, `Shift+Enter`, `Ctrl+]`.
      def self.chord_text(chord : Keys::Chord) : String
        parts = [] of String
        parts << ACCEL if chord.mods.accel?
        parts << "Alt" if chord.mods.alt?
        parts << "Shift" if chord.mods.shift?
        parts << key_text(chord.key)
        parts.join('+')
      end

      private def self.key_text(key : Keys::Key) : String
        text = Keys::ChordText::KEY_NAMES[key]
        return text.upcase if text.size == 1
        case key
        when .kp_enter?  then "Keypad Enter"
        when .page_up?   then "Page Up"
        when .page_down? then "Page Down"
        else
          key.to_s.starts_with?("Kp") ? "Keypad #{key.to_s.lchop("Kp")}" : key.to_s
        end
      end

      def self.category?(mode : Keys::Mode, category : Category) : Bool
        return true if category.all? || mode.everywhere?
        case category
        when .reading? then READING.includes?(mode)
        when .editing? then EDITING.includes?(mode)
        else                !READING.includes?(mode) && !EDITING.includes?(mode)
        end
      end

      # Every group of `live`, the table in use, against `default`, with
      # `overrides` saying which keys are yours.
      def self.groups(live : Keys::Keymap, default : Keys::Keymap, overrides : Hash(String, String)) : Array(Group)
        entries = Keys::Layer.entries(overrides, default)
        modes = default.rows.map(&.mode).uniq!
        ordered = FIRST.select { |mode| modes.includes?(mode) } + (modes - FIRST)
        ordered.compact_map do |mode|
          rows = rows_of(mode, live, default, entries)
          Group.new(mode, title(mode), rows) unless rows.empty?
        end
      end

      private def self.rows_of(mode : Keys::Mode, live : Keys::Keymap, default : Keys::Keymap,
                               entries : Array(Keys::Layer::Entry)) : Array(Row)
        actions = default.rows.select { |row| row.mode == mode }.map(&.action).uniq!
        rows = actions.group_by { |action| label(action) }.map do |text, members|
          Row.new(mode, text, members, chips_of(mode, members, live), yours?(mode, members, default, entries))
        end
        # In `LABELS`' order, which is the frames' (KB2); unlabelled rows
        # after, in the table's order.
        rows.each_with_index.to_a.sort_by! { |(row, index)| {order_of(row), index} }.map(&.[0])
      end

      LABEL_ORDER = LABELS.keys.each_with_index.to_h

      private def self.order_of(row : Row) : Int32
        row.actions.compact_map { |action| LABEL_ORDER[action]? }.min? || LABEL_ORDER.size
      end

      private def self.chips_of(mode : Keys::Mode, members : Array(String), live : Keys::Keymap) : Array(Chip)
        chips = [] of Chip
        live.rows.each do |row|
          next unless row.mode == mode && members.includes?(row.action)
          chord = plain(row.chord)
          next if chips.any? { |chip| chip.chord == chord && chip.action == row.action }
          chips << Chip.new(chord_text(chord), mode, chord, row.action)
        end
        chips
      end

      # Whether one of your rows binds one of `members` in `mode`, or takes
      # one of their default keys there: unbinding it, or binding another
      # action to it, which drops it (`Keymap.replaced?`). A row that lost
      # its key to another of yours reads "yours", so the loss shows where
      # a person looks (burl-support2's F1 on slice 3-2).
      private def self.yours?(mode : Keys::Mode, members : Array(String), default : Keys::Keymap,
                              entries : Array(Keys::Layer::Entry)) : Bool
        entries.any? do |entry|
          next false unless entry.mode == mode
          next true if members.includes?(entry.action)
          default.rows.any? { |row| row.mode == mode && members.includes?(row.action) && Keys::Layer.fires_on?(row, entry.chord) }
        end
      end

      # The chord a row names, without its ignore mask: the view shows
      # what to press.
      private def self.plain(chord : Keys::Chord) : Keys::Chord
        Keys::Chord.new(chord.key, chord.mods)
      end

      # `groups` narrowed to `category` and `query` (KB3): a row matches
      # when its label, one of its actions, or one of its keys contains
      # the query, ignoring case. A group with no matching row is left
      # out, so an empty answer is KB8's empty state.
      def self.filter(groups : Array(Group), query : String, category : Category) : Array(Group)
        needle = query.strip.downcase
        groups.compact_map do |group|
          next unless category?(group.mode, category)
          rows = group.rows.select { |row| matches?(row, needle) }
          Group.new(group.mode, group.title, rows) unless rows.empty?
        end
      end

      private def self.matches?(row : Row, needle : String) : Bool
        return true if needle.empty?
        row.label.downcase.includes?(needle) ||
          row.actions.any? { |action| action.includes?(needle) || KEYWORDS[action]?.try(&.includes?(needle)) } ||
          row.chips.any? { |chip| chip.text.downcase.includes?(needle) }
      end

      # How many keys are yours: `overrides` rows the table can use.
      def self.yours_count(overrides : Hash(String, String), default : Keys::Keymap) : Int32
        Keys::Layer.entries(overrides, default).size
      end
    end
  end
end
