require "./keymap"
require "./tasks_feature"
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
        # The dialogs (slice 3-3's wording pass), each by what it is for.
        Keys::Mode::Rename         => "Renaming a note",
        Keys::Mode::Find           => "Go to a note",
        Keys::Mode::Search         => "Search every note",
        Keys::Mode::SearchFilter   => "Search: the filter",
        Keys::Mode::Tasks          => "Tasks",
        Keys::Mode::ViewQuery      => "Tasks: the query",
        Keys::Mode::NoteFind       => "Find in the note (the bar)",
        Keys::Mode::FileMenu       => "The menu",
        Keys::Mode::FileBrowser    => "Choosing a file",
        Keys::Mode::Settings       => "Settings",
        Keys::Mode::ThemeEditor    => "Editing a theme",
        Keys::Mode::IconPicker     => "Choosing an icon",
        Keys::Mode::LinkPicker     => "Inserting a link",
        Keys::Mode::RecipeComplete => "Completing a recipe step",
        Keys::Mode::VerbValues     => "A verb note's values",
        Keys::Mode::Popup          => "A popup list",
        Keys::Mode::ContextMenu    => "The right-click menu",
        Keys::Mode::ViewMenu       => "A view's menu",
        Keys::Mode::SectionMenu    => "A section's menu",
        Keys::Mode::SpellMenu      => "Spelling suggestions",
        Keys::Mode::Bell           => "Updates",
        Keys::Mode::MergePreview   => "Merge preview",
        Keys::Mode::Conflicts      => "Conflicts",
        Keys::Mode::Proposals      => "Proposals",
        Keys::Mode::LineConflict   => "A line conflict",
        Keys::Mode::Dictionary     => "Your dictionary",
        Keys::Mode::ImportPick     => "Picking notes to import",
        Keys::Mode::SvgOffer       => "The SVG offer",
        Keys::Mode::PumlView       => "A diagram at full size",
        Keys::Mode::HeldForks      => "Held forks",
        Keys::Mode::Identity       => "Identity",
        Keys::Mode::Decorate       => "Decorating",
        Keys::Mode::DecoratePanels => "Decorating: the panels list",
        Keys::Mode::DecorateBind   => "Decorating: binding a shader",
        Keys::Mode::ShaderEdit     => "Editing a shader",
        Keys::Mode::Serve          => "Serving",
        Keys::Mode::Tracing        => "Tracing",
        Keys::Mode::Stamp          => "Placing a sticker",
        Keys::Mode::Composition    => "Decoration in this frame",
        Keys::Mode::KeyBindings    => "Key bindings",
      }

      # A row's words, by action. Actions that share a label in one mode
      # share a row (KB2's "Move the selection" is Up and Down). An action
      # with no label here is named from its action name; those are
      # mostly the dialogs', worded later.
      LABELS = {
        "quit"                    => "Quit",
        "up"                      => "Move the selection",
        "down"                    => "Move the selection",
        "reorder-up"              => "Move the note up or down",
        "reorder-down"            => "Move the note up or down",
        "left"                    => "Collapse, expand",
        "right"                   => "Collapse, expand",
        "nav-back"                => "Go back through followed links",
        "recipe-accept-page-up"   => "Page the recipe's read and accept panel",
        "recipe-accept-page-down" => "Page the recipe's read and accept panel",
        "create-sibling"          => "New note below / as a child",
        "create-child"            => "New note below / as a child",
        "delete"                  => "Delete the note",
        "indent"                  => "Indent, outdent",
        "outdent"                 => "Indent, outdent",
        "rename"                  => "Rename",
        "file-menu"               => "Open the menu",
        "edit-body"               => "Edit the note",
        "note-find"               => "Find in the note",
        "find"                    => "Go to a note by title or number",
        "search"                  => "Search every note",
        "tasks"                   => "Tasks",
        "next-action"             => "Next open question or task",
        "prev-action"             => "Previous open question or task",
        "settings"                => "Settings",
        "icon"                    => "Choose the note's icon",
        "note-ids-toggle"         => "Show note numbers",
        "tree-collapse-all"       => "Collapse all",
        "new-database"            => "New notebook",
        "open-database"           => "Open a notebook",
        "copy"                    => "Copy",
        "copy-note-ref-embed"     => "Copy a link that embeds the note",
        "cut"                     => "Cut",
        "paste"                   => "Paste",
        "undo"                    => "Undo",
        "redo"                    => "Redo",
        "save"                    => "Save",
        "escape"                  => "Close, or step back",
        "read-left"               => "Move the caret",
        "read-right"              => "Move the caret",
        "read-up"                 => "Move the caret",
        "read-down"               => "Move the caret",
        "read-home"               => "Start or end of the line",
        "read-end"                => "Start or end of the line",
        "read-word-left"          => "Move by word",
        "read-word-right"         => "Move by word",
        "read-extend-left"        => "Select",
        "read-extend-right"       => "Select",
        "read-extend-up"          => "Select",
        "read-extend-down"        => "Select",
        "read-extend-home"        => "Select to the start or end of the line",
        "read-extend-end"         => "Select to the start or end of the line",
        "read-extend-word-left"   => "Select by word",
        "read-extend-word-right"  => "Select by word",
        "read-edit"               => "Edit at the caret",
        "editor-left"             => "Move the caret",
        "editor-right"            => "Move the caret",
        "editor-up"               => "Move the caret",
        "editor-down"             => "Move the caret",
        "editor-home"             => "Start or end of the line",
        "editor-end"              => "Start or end of the line",
        "editor-extend-left"      => "Select",
        "editor-extend-right"     => "Select",
        "editor-extend-up"        => "Select",
        "editor-extend-down"      => "Select",
        "editor-extend-home"      => "Select to the start or end of the line",
        "editor-extend-end"       => "Select to the start or end of the line",
        "word-left"               => "Move by word",
        "word-right"              => "Move by word",
        "select-word-left"        => "Select by word",
        "select-word-right"       => "Select by word",
        "editor-delete-backward"  => "Delete back, delete forward",
        "editor-delete-forward"   => "Delete back, delete forward",
        "editor-undo"             => "Undo",
        "editor-redo"             => "Redo",
        "editor-select-next"      => "Select the next match too",
        "editor-escape"           => "Stop editing",
        "newline"                 => "New line",
        "indent-lines"            => "Indent, outdent the lines",
        "outdent-lines"           => "Indent, outdent the lines",
        "follow-link"             => "Follow the link",
        "select-all"              => "Select all",
        "remark-commit"           => "Keep the remark",
        "todo-pairs-commit"       => "Keep the field",
        # The dialogs and fields (slice 3-3's wording pass). Each picker's
        # up and down share "Move the selection", as the tree's do.
        "bind-up"                      => "Move the selection",
        "bind-down"                    => "Move the selection",
        "bind-commit"                  => "Bind the selected shader",
        "bind-reach-down"              => "Reach less far",
        "bind-reach-up"                => "Reach further",
        "shader-edit"                  => "Edit the selected shader",
        "shader-escape"                => "Close, or step back",
        "shader-compile"               => "Compile the shader",
        "shader-save"                  => "Save the shader",
        "shader-name-done"             => "Finish the name, go to the source",
        "browse-up"                    => "Move the selection",
        "browse-down"                  => "Move the selection",
        "browse-open"                  => "Open the folder or file",
        "browse-confirm"               => "Choose this file",
        "browse-focus-next"            => "Next field",
        "browse-links-relative"        => "Links: relative or absolute",
        "browse-links-absolute"        => "Links: relative or absolute",
        "direct-browse-to-import-pick" => "Pick notes to import",
        "conflict-prev"                => "Previous or next conflict",
        "conflict-next"                => "Previous or next conflict",
        "conflict-edit"                => "Edit the merge",
        "conflict-keep-mine"           => "Keep mine",
        "conflict-take-theirs"         => "Take theirs",
        "proposal-prev"                => "Previous or next proposal",
        "proposal-next"                => "Previous or next proposal",
        "proposal-enter"               => "Save the sender's name",
        "decorate-climb"               => "Pick the panel's parent",
        "decorate-descend"             => "Pick the panel's child",
        "decorate-panels-up"           => "Move the selection",
        "decorate-panels-down"         => "Move the selection",
        "decorate-panels-choose"       => "Freeze the selected panel",
        "dictionary-up"                => "Move the selection",
        "dictionary-down"              => "Move the selection",
        "dictionary-forget"            => "Forget the selected word",
        "direct-close-context-menu"    => "Close the menu",
        "direct-close-section-menu"    => "Close the menu",
        "direct-close-spell-menu"      => "Close the menu",
        "direct-close-view-menu"       => "Close the menu",
        "direct-close-line-conflict"   => "Close",
        "direct-inline-swallow"        => "Undo and redo do nothing here",
        "direct-rename-commit"         => "Keep the new name",
        "direct-rename-cancel"         => "Keep the old name",
        "field-left"                   => "Move the caret",
        "field-right"                  => "Move the caret",
        "field-home"                   => "Start or end of the field",
        "field-end"                    => "Start or end of the field",
        "field-select-left"            => "Select",
        "field-select-right"           => "Select",
        "field-select-home"            => "Select to the start or end",
        "field-select-end"             => "Select to the start or end",
        "field-select-all"             => "Select all",
        "field-backspace"              => "Delete back, delete forward",
        "field-delete"                 => "Delete back, delete forward",
        "file-menu-up"                 => "Move the selection",
        "file-menu-down"               => "Move the selection",
        "file-menu-enter"              => "Choose the selected row",
        "stamp-cancel"                 => "Close without placing",
        "stamp-place"                  => "Place the sticker",
        "stamp-left"                   => "Choose the sticker",
        "stamp-right"                  => "Choose the sticker",
        "stamp-up"                     => "Choose the sticker",
        "stamp-down"                   => "Choose the sticker",
        "find-up"                      => "Move the selection",
        "find-down"                    => "Move the selection",
        "find-open"                    => "Open the selected note",
        "find-scope-next"              => "Next scope",
        "font-increase"                => "Larger or smaller text",
        "font-decrease"                => "Larger or smaller text",
        "icon-picker-up"               => "Move the selection",
        "icon-picker-down"             => "Move the selection",
        "icon-picker-accept"           => "Use the selected icon",
        "icon-picker-dismiss"          => "Close",
        "identity-choose-prev"         => "Previous or next choice",
        "identity-choose-next"         => "Previous or next choice",
        "identity-next"                => "Next field",
        "import-pick-up"               => "Move the selection",
        "import-pick-down"             => "Move the selection",
        "import-pick-open"             => "Import the selected notes",
        "import-pick-cancel"           => "Close",
        "inline-left"                  => "Move the caret",
        "inline-right"                 => "Move the caret",
        "inline-up"                    => "Move the caret",
        "inline-down"                  => "Move the caret",
        "inline-home"                  => "Start or end of the field",
        "inline-end"                   => "Start or end of the field",
        "inline-extend-left"           => "Select",
        "inline-extend-right"          => "Select",
        "inline-extend-up"             => "Select",
        "inline-extend-down"           => "Select",
        "inline-extend-home"           => "Select to the start or end",
        "inline-extend-end"            => "Select to the start or end",
        "inline-delete-backward"       => "Delete back, delete forward",
        "inline-delete-forward"        => "Delete back, delete forward",
        "inline-paste"                 => "Paste",
        "inline-commit"                => "Keep the edit",
        "inline-cancel"                => "Drop the edit",
        "inline-next"                  => "Next or previous cell",
        "inline-prev"                  => "Next or previous cell",
        "key-bindings-up"              => "Move the selection",
        "key-bindings-down"            => "Move the selection",
        "key-bindings-page-up"         => "Page up or down",
        "key-bindings-page-down"       => "Page up or down",
        "key-bindings-next-chip"       => "Next or previous chip",
        "key-bindings-prev-chip"       => "Next or previous chip",
        "key-bindings-next-key"        => "Pick a key in the row",
        "key-bindings-prev-key"        => "Pick a key in the row",
        "key-bindings-change"          => "Change the selected key",
        "key-bindings-default"         => "Put back the default",
        "line-conflict-take:0"         => "Take a copy's line",
        "line-conflict-take:1"         => "Take a copy's line",
        "line-conflict-take:2"         => "Take a copy's line",
        "line-conflict-take:3"         => "Take a copy's line",
        "line-conflict-take:4"         => "Take a copy's line",
        "line-conflict-take:5"         => "Take a copy's line",
        "line-conflict-take:6"         => "Take a copy's line",
        "line-conflict-take:7"         => "Take a copy's line",
        "line-conflict-take:8"         => "Take a copy's line",
        "link-picker-up"               => "Move the selection",
        "link-picker-down"             => "Move the selection",
        "link-picker-accept"           => "Insert the selected link",
        "link-picker-dismiss"          => "Close",
        "merge-cancel"                 => "Leave without merging",
        "note-find-next"               => "Next or previous match",
        "note-find-prev"               => "Next or previous match",
        "note-find-case"               => "Match case",
        "note-find-everywhere"         => "Search every note",
        "note-find-close"              => "Close",
        "popup-up"                     => "Move the selection",
        "popup-down"                   => "Move the selection",
        "popup-left"                   => "Previous or next column",
        "popup-right"                  => "Previous or next column",
        "popup-enter"                  => "Choose the selected row",
        "pull-check"                   => "Pull, when getting a notebook",
        "pull-focus-next"              => "Next field",
        "recipe-complete-up"           => "Move the selection",
        "recipe-complete-down"         => "Move the selection",
        "recipe-complete-accept"       => "Insert the selected step",
        "recipe-complete-tab"          => "Insert the selected step",
        "recipe-complete-dismiss"      => "Close",
        "recipe-verb-value-commit"     => "Take the value",
        "recipe-verb-value-cancel"     => "Put the value back",
        "recipe-verb-value-next"       => "Next value",
        "recipe-verb-pick-up"          => "Move the selection",
        "recipe-verb-pick-down"        => "Move the selection",
        "search-submit"                => "Search",
        "search-focus-next"            => "Next field",
        "search-drop-last"             => "Drop the last chip",
        "search-filter-up"             => "Move the selection",
        "search-filter-down"           => "Move the selection",
        "search-filter-accept"         => "Add the selected filter",
        "search-filter-cancel"         => "Close the filter",
        "settings-scroll-up"           => "Scroll",
        "settings-scroll-down"         => "Scroll",
        "svg-offer-copy"               => "Copy the SVG",
        "svg-offer-skip"               => "Not now",
        "puml-view-close"              => "Close the diagram",
        "held-forks-escape"            => "Close the question, then the panel",
        "tasks-up"                     => "Move the selection",
        "tasks-down"                   => "Move the selection",
        "tasks-open"                   => "Open the selected task's note",
        "tasks-filter-next"            => "Next or previous filter",
        "tasks-filter-prev"            => "Next or previous filter",
        "theme-slot-prev"              => "Move between the colours",
        "theme-slot-next"              => "Move between the colours",
        "theme-slot-up"                => "Move between the colours",
        "theme-slot-down"              => "Move between the colours",
        "tracing-focus-next"           => "Next field",
        "view-query-commit"            => "Run the query",
        "view-query-cancel"            => "Close the query",
        # RL8 unit 7: last, so it is the last row of its group and no row
        # above it moves in the bindings view.
        "recipe-complete-open" => "Open the step list on this line",
        "recipe-name-card"     => "Show what the name at the caret holds",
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
        actions = default.rows.select { |row| row.mode == mode && !hidden?(row.action) }.map(&.action).uniq!
        rows = actions.group_by { |action| label(action) }.map do |text, members|
          Row.new(mode, text, members, chips_of(mode, members, live), yours?(mode, members, default, entries))
        end
        # In `LABELS`' order, which is the frames' (KB2); unlabelled rows
        # after, in the table's order.
        rows.each_with_index.to_a.sort_by! { |(row, index)| {order_of(row), index} }.map(&.[0])
      end

      LABEL_ORDER = LABELS.keys.each_with_index.to_h

      # An action the table binds and the view leaves out, because nothing
      # answers it in this build: `tasks` while `TasksFeature` is off (plan
      # 2052 S1). Its Ctrl/Cmd+T stays bound and does nothing.
      def self.hidden?(action : String) : Bool
        action == "tasks" && !TasksFeature.on?
      end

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
          # A group whose title matches keeps every row (KB3: "find" shows
          # the find bar's whole group).
          rows = group.title.downcase.includes?(needle) ? group.rows : group.rows.select { |row| matches?(row, needle) }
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

      # What a change of key answers (KB5, KB6): the rows to store when it
      # is accepted, or nil when it is refused, and the line the view shows
      # either way.
      record Outcome, overrides : Hash(String, String)?, message : String do
        def accepted? : Bool
          !overrides.nil?
        end
      end

      # Changing `action`'s key `old` to `new` (plan 1501 slice 3-3,
      # burl-coordinator's rulings on 2026-11-19):
      # - it applies in every mode where the action has `old`, or, for an
      #   unbound action, every mode where it has a default row (ruling 2);
      # - the action's other keys there are kept, written as yours, because
      #   binding an action in a mode drops all its default keys there
      #   (ADR-0057 §2);
      # - it is refused, naming the action and the mode, when the key is in
      #   use where the action works (`Keymap#clash`, KB5), or is a plain
      #   key where typing enters text (ADR-0057 §1);
      # - when accepted, the line says what else stops: a default row that
      #   also fired with more held loses that (ruling 3).
      def self.change(overrides : Hash(String, String), default : Keys::Keymap, action : String,
                      old : Keys::Chord?, new : Keys::Chord) : Outcome
        live = Keys::Keymap.effective(default, overrides)
        modes = change_modes(live, default, action, old)
        new_text = chord_text(new)
        if bad = modes.find { |mode| !Keys::Layer.allowed?(mode, new) }
          return Outcome.new(nil, "#{new_text} types text in #{title(bad)}. Any key with #{ACCEL} or Alt, or a function key.")
        end
        if taken = live.clash(action, new)
          return Outcome.new(nil, "#{new_text} is already '#{label(taken.action)}' in #{title(taken.mode)}. " \
                                  "Choose another key, or change that one first.")
        end
        stored = overrides.dup
        modes.each do |mode|
          keys = live.rows.select { |row| row.mode == mode && row.action == action }.map { |row| plain(row.chord) }.uniq!
          keys.delete(old) if old
          # An old key that was yours is an entry of its own: it goes too, or
          # it would keep answering (burl-support2's F1 on slice 3-3).
          if old
            old_key = Keys::Layer.key(mode, old)
            stored.delete(old_key) if stored[old_key]? == action
          end
          keys << new unless keys.includes?(new)
          keys.each { |chord| stored[Keys::Layer.key(mode, chord)] = action }
        end
        Outcome.new(stored, accepted_line(new_text, modes, also_stops(default, action, modes)))
      end

      private def self.change_modes(live : Keys::Keymap, default : Keys::Keymap, action : String,
                                    old : Keys::Chord?) : Array(Keys::Mode)
        rows = old ? live.rows.select { |row| row.action == action && plain(row.chord) == old } : [] of Keys::Binding
        rows = default.rows.select { |row| row.action == action } if rows.empty?
        rows.map(&.mode).uniq!
      end

      private def self.accepted_line(text : String, modes : Array(Keys::Mode), lost : Array(String)) : String
        line = "#{text} is free in #{modes.map { |mode| title(mode) }.join(" and ")}, so it was accepted."
        line += " Also stops #{lost.join(", ")}, which did the same." unless lost.empty?
        line
      end

      # The chords the action's default rows answered through their ignore
      # mask in `modes`, which an exact key of yours no longer does:
      # tree Up also fired with #{ACCEL} held, so moving it stops Ctrl+Up.
      private def self.also_stops(default : Keys::Keymap, action : String, modes : Array(Keys::Mode)) : Array(String)
        lost = [] of String
        default.rows.each do |row|
          next unless row.action == action && modes.includes?(row.mode)
          {Keys::Mods::Accel, Keys::Mods::Alt, Keys::Mods::Shift}.each do |mod|
            next unless row.chord.ignore.includes?(mod)
            next if row.chord.mods.includes?(mod)
            text = chord_text(Keys::Chord.new(row.chord.key, row.chord.mods | mod))
            lost << text unless lost.includes?(text)
          end
        end
        lost
      end

      # Putting `action`'s keys back (Delete, or the row's default button):
      # every row of yours that binds it goes, and every row of yours that
      # unbound one of its default keys, so its defaults come back
      # everywhere. A key another action of yours took stays taken until
      # that action is put back.
      #
      # An unbinding is per chord, not per action: in the editor two actions
      # share a chord across chains (follow-link and remark-commit on
      # Accel+Enter), so putting one back brings the other back too. Only a
      # hand-edited file holds an unbinding; the view never writes one.
      def self.restore(overrides : Hash(String, String), default : Keys::Keymap, action : String) : Hash(String, String)
        overrides.reject do |key, value|
          next true if value == action
          next false unless value.empty?
          name, _sep, text = key.partition(':')
          mode = Keys::Layer.parse_mode(name)
          chord = Keys::ChordText.parse(text)
          next false unless mode && chord
          default.rows.any? { |row| row.mode == mode && row.action == action && Keys::Layer.fires_on?(row, chord) }
        end
      end
    end
  end
end
