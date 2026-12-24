require "./keymap"

module Burl
  module Keys
    # The dialogs' and pickers' rows (plan 1501 slice 2b): the keys that
    # command a dialog. The keys that edit a dialog's text field stay in
    # the field (`update_text_field_keys`) until slice 2c.
    #
    # Unless a row says otherwise, the dialog's code read no modifier for
    # the key, so every modifier is ignored: Shift+Escape closes Find, and
    # Shift+Tab steps Find's scope as Tab does.
    module DefaultRows
      ANY = Mods::Accel | Mods::Shift | Mods::Alt

      def self.dialogs(rows : Array(Binding)) : Nil
        dialogs_finders(rows)
        dialogs_tasks_and_files(rows)
        dialogs_settings_and_pickers(rows)
        dialogs_menus_and_conflicts(rows)
        dialogs_lists(rows)
      end

      # Rename, Find and Search.
      private def self.dialogs_finders(rows : Array(Binding)) : Nil
        r = Trigger::Repeat

        # update_rename: Enter commits and Escape leaves, both directly,
        # because this method is the input path the actions would call.
        c = Chain::RenameCommit
        row rows, c, 0, Key::Enter, "direct-rename-commit", N, ANY
        row rows, c, 0, Key::KpEnter, "direct-rename-commit", N, ANY
        row rows, c, 0, Key::Escape, "direct-rename-cancel", N, ANY

        # update_find (Accel+G). Accel+F or Accel+G again closes it.
        c = Chain::FindCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        row rows, c, 0, Key::Enter, "find-open", N, ANY
        row rows, c, 0, Key::KpEnter, "find-open", N, ANY
        c = Chain::FindKeys
        row rows, c, 0, Key::Up, "find-up", N, ANY, r
        row rows, c, 1, Key::Down, "find-down", N, ANY, r
        row rows, c, 2, Key::Tab, "find-scope-next", N, ANY
        row rows, c, 3, Key::F, "escape", A, S | L
        row rows, c, 3, Key::G, "escape", A, S | L

        # update_search with its filter picker open.
        c = Chain::SearchFilterCommit
        row rows, c, 0, Key::Escape, "search-filter-cancel", N, ANY
        row rows, c, 0, Key::Enter, "search-filter-accept", N, ANY
        row rows, c, 0, Key::KpEnter, "search-filter-accept", N, ANY
        c = Chain::SearchFilterKeys
        row rows, c, 0, Key::Up, "search-filter-up", N, ANY, r
        row rows, c, 1, Key::Down, "search-filter-down", N, ANY, r

        # update_search (Accel+Shift+F), which the same chord closes. Its
        # Backspace removing a chip is a text-field gesture, left to 2c.
        c = Chain::SearchCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        row rows, c, 0, Key::Enter, "search-submit", N, ANY
        row rows, c, 0, Key::KpEnter, "search-submit", N, ANY
        c = Chain::SearchKeys
        row rows, c, 0, Key::Tab, "search-focus-next", N, ANY
        row rows, c, 1, Key::F, "escape", A | S, L
      end

      private def self.dialogs_tasks_and_files(rows : Array(Binding)) : Nil
        r = Trigger::Repeat
        # update_tasks (Accel+T), which the same chord closes.
        c = Chain::TasksCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        row rows, c, 0, Key::Enter, "tasks-open", N, ANY
        row rows, c, 0, Key::KpEnter, "tasks-open", N, ANY
        c = Chain::TasksKeys
        row rows, c, 0, Key::Up, "tasks-up", N, ANY, r
        row rows, c, 1, Key::Down, "tasks-down", N, ANY, r
        row rows, c, 2, Key::Tab, "tasks-filter-next", N, A | L
        row rows, c, 2, Key::Tab, "tasks-filter-prev", S, A | L
        row rows, c, 3, Key::T, "escape", A, S | L

        # update_view_query_keys: a Tasks view's query field.
        c = Chain::ViewQueryCommit
        row rows, c, 0, Key::Escape, "view-query-cancel", N, ANY
        row rows, c, 0, Key::Enter, "view-query-commit", N, ANY
        row rows, c, 0, Key::KpEnter, "view-query-commit", N, ANY

        # update_note_find (Accel+F): one arm, each key ending the frame.
        # Shift+Enter goes back. Alt+C is the case toggle and is tried
        # before Accel, so Accel+Alt+C toggles case too.
        c = Chain::NoteFindCommit
        row rows, c, 0, Key::Escape, "note-find-close", N, ANY
        row rows, c, 0, Key::Enter, "note-find-next", N, A | L
        row rows, c, 0, Key::Enter, "note-find-prev", S, A | L
        row rows, c, 0, Key::KpEnter, "note-find-next", N, A | L
        row rows, c, 0, Key::KpEnter, "note-find-prev", S, A | L
        row rows, c, 0, Key::C, "note-find-case", L, A | S
        row rows, c, 0, Key::F, "note-find", A, L
        row rows, c, 0, Key::F, "note-find-everywhere", A | S, L

        # update_file_menu (F10). Down is polled before Up.
        c = Chain::FileMenuCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        row rows, c, 0, Key::Enter, "file-menu-enter", N, ANY
        row rows, c, 0, Key::KpEnter, "file-menu-enter", N, ANY
        c = Chain::FileMenuKeys
        row rows, c, 0, Key::Down, "file-menu-down", N, ANY, r
        row rows, c, 1, Key::Up, "file-menu-up", N, ANY, r

        # update_file_browser. Escape closes it, except in a browser
        # opened to choose an import's target, where it goes back to the
        # import picker: there `escape`'s guard declines and the key goes
        # on to the second row. One of the three rows that hand their key
        # on by design.
        c = Chain::FileBrowserCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        row rows, c, 0, Key::Escape, "direct-browse-to-import-pick", N, ANY
        # Accel+Enter confirms a destination being chosen. Choosing
        # anything else, its guard declines and the key goes on to the
        # plain row: Accel+Enter opens, as Enter does. This is one of the
        # three rows that hand their key on by design
        # (`keymap_dispatch_spec.cr` names all three).
        c = Chain::FileBrowserKeys
        row rows, c, 0, Key::Up, "browse-up", N, ANY, r
        row rows, c, 1, Key::Down, "browse-down", N, ANY, r
        row rows, c, 2, Key::Enter, "browse-confirm", A, S | L
        row rows, c, 2, Key::KpEnter, "browse-confirm", A, S | L
        row rows, c, 2, Key::Enter, "browse-open", N, ANY
        row rows, c, 2, Key::KpEnter, "browse-open", N, ANY
      end

      private def self.dialogs_settings_and_pickers(rows : Array(Binding)) : Nil
        r = Trigger::Repeat
        # update_export_links: the links chips under an export's browser.
        # Left and Right act only while the chips have the focus.
        c = Chain::ExportLinksKeys
        row rows, c, 0, Key::Tab, "browse-focus-next", N, ANY
        row rows, c, 1, Key::Left, "browse-links-relative", N, ANY
        row rows, c, 2, Key::Right, "browse-links-absolute", N, ANY

        # update_settings. Escape closes an open dropdown before Settings.
        c = Chain::SettingsCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        c = Chain::SettingsKeys
        row rows, c, 0, Key::Equal, "font-increase", N, ANY
        row rows, c, 1, Key::Minus, "font-decrease", N, ANY
        row rows, c, 2, Key::Down, "settings-scroll-down", N, ANY
        row rows, c, 3, Key::Up, "settings-scroll-up", N, ANY

        # update_theme_editor. The slot keys need Accel, and the hex field
        # answers Accel first (`update_text_field_accel`).
        c = Chain::ThemeEditorCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        c = Chain::ThemeEditorKeys
        row rows, c, 0, Key::Left, "theme-slot-prev", A, S | L
        row rows, c, 1, Key::Right, "theme-slot-next", A, S | L
        row rows, c, 2, Key::Up, "theme-slot-up", A, S | L
        row rows, c, 3, Key::Down, "theme-slot-down", A, S | L

        # The three pickers: one arm each, every key ending the frame, so
        # Down is tried before Up and a frame moves once.
        c = Chain::IconPickerCommit
        row rows, c, 0, Key::Escape, "icon-picker-dismiss", N, ANY
        row rows, c, 0, Key::Enter, "icon-picker-accept", N, ANY
        row rows, c, 0, Key::KpEnter, "icon-picker-accept", N, ANY
        row rows, c, 0, Key::Down, "icon-picker-down", N, ANY, r
        row rows, c, 0, Key::Up, "icon-picker-up", N, ANY, r
        c = Chain::LinkPickerCommit
        row rows, c, 0, Key::Escape, "link-picker-dismiss", N, ANY
        row rows, c, 0, Key::Enter, "link-picker-accept", N, ANY
        row rows, c, 0, Key::KpEnter, "link-picker-accept", N, ANY
        row rows, c, 0, Key::Down, "link-picker-down", N, ANY, r
        row rows, c, 0, Key::Up, "link-picker-up", N, ANY, r
        c = Chain::RecipeCompleteCommit
        row rows, c, 0, Key::Escape, "recipe-complete-dismiss", N, ANY
        row rows, c, 0, Key::Enter, "recipe-complete-accept", N, ANY
        row rows, c, 0, Key::KpEnter, "recipe-complete-accept", N, ANY
        row rows, c, 0, Key::Tab, "recipe-complete-tab", N, ANY
        row rows, c, 0, Key::Down, "recipe-complete-down", N, ANY, r
        row rows, c, 0, Key::Up, "recipe-complete-up", N, ANY, r
        # update_recipe_verb_value: a verb note's VALUES field (plan 430
        # slice 4b). Enter takes the highlighted note under a `[[`, or the
        # value as typed; Escape puts the slot back; Tab is the next slot.
        c = Chain::VerbValuesCommit
        row rows, c, 0, Key::Escape, "recipe-verb-value-cancel", N, ANY
        row rows, c, 0, Key::Enter, "recipe-verb-value-commit", N, ANY
        row rows, c, 0, Key::KpEnter, "recipe-verb-value-commit", N, ANY
        row rows, c, 0, Key::Tab, "recipe-verb-value-next", N, ANY
        row rows, c, 0, Key::Down, "recipe-verb-pick-down", N, ANY, r
        row rows, c, 0, Key::Up, "recipe-verb-pick-up", N, ANY, r
      end

      private def self.dialogs_menus_and_conflicts(rows : Array(Binding)) : Nil
        r = Trigger::Repeat
        # update_popup_keys, shared by the context, view, section and
        # spelling menus.
        c = Chain::PopupCommit
        row rows, c, 0, Key::Enter, "popup-enter", N, ANY
        row rows, c, 0, Key::KpEnter, "popup-enter", N, ANY
        c = Chain::PopupKeys
        row rows, c, 0, Key::Down, "popup-down", N, ANY, r
        row rows, c, 1, Key::Up, "popup-up", N, ANY, r
        row rows, c, 2, Key::Right, "popup-right", N, ANY
        row rows, c, 3, Key::Left, "popup-left", N, ANY

        # Escape in each menu. The context menu's closes an open submenu
        # first: its guard declines with no submenu, and the key goes on
        # to the close row. The third of the rows that hand their key on
        # by design.
        c = Chain::ContextMenuCommit
        row rows, c, 0, Key::Escape, "popup-left", N, ANY
        row rows, c, 0, Key::Escape, "direct-close-context-menu", N, ANY
        row rows, Chain::ViewMenuCommit, 0, Key::Escape, "direct-close-view-menu", N, ANY
        row rows, Chain::SectionMenuCommit, 0, Key::Escape, "direct-close-section-menu", N, ANY
        row rows, Chain::SpellMenuCommit, 0, Key::Escape, "direct-close-spell-menu", N, ANY

        row rows, Chain::BellCommit, 0, Key::Escape, "escape", N, ANY
        row rows, Chain::CompositionCommit, 0, Key::Escape, "escape", N, ANY

        # The key bindings view (plan 1501 slice 3-2, KB2): Escape closes; the
        # arrows and Page keys move the selected row; Tab and Shift+Tab step
        # the All, Reading, Editing and Dialogs chips. Every other key is the
        # filter field's (the field router, `App#update_key_bindings`).
        row rows, Chain::KeyBindingsCommit, 0, Key::Escape, "escape", N, ANY
        c = Chain::KeyBindingsKeys
        row rows, c, 0, Key::Up, "key-bindings-up", N, ANY, Trigger::Repeat
        row rows, c, 1, Key::Down, "key-bindings-down", N, ANY, Trigger::Repeat
        row rows, c, 2, Key::PageUp, "key-bindings-page-up", N, ANY, Trigger::Repeat
        row rows, c, 3, Key::PageDown, "key-bindings-page-down", N, ANY, Trigger::Repeat
        row rows, c, 4, Key::Tab, "key-bindings-next-chip", N, A | L
        row rows, c, 4, Key::Tab, "key-bindings-prev-chip", S, A | L
        # Slice 3-3: Enter changes the selected key (KB4), Delete puts the
        # row's defaults back (it declines while the filter holds text, so
        # the field keeps its Delete), and Alt+Left and Alt+Right pick a key
        # in the row (burl-coordinator's ruling 1).
        row rows, c, 5, Key::Enter, "key-bindings-change", N, S | L
        row rows, c, 6, Key::Delete, "key-bindings-default", N, S | L
        row rows, c, 7, Key::Left, "key-bindings-prev-key", L, S
        row rows, c, 7, Key::Right, "key-bindings-next-key", L, S
        row rows, Chain::MergePreviewCommit, 0, Key::Escape, "escape", N, ANY
        # The merge editor's Escape. Its motions and Accel chain are in
        # keymap_fields.cr (slice 2c3).
        row rows, Chain::MergeEditorCommit, 0, Key::Escape, "merge-cancel", N, ANY

        # update_conflicts. Left or Up, and Right or Down, are one `if`
        # each, so a frame steps once. T and E have guards in code.
        c = Chain::ConflictsCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        c = Chain::ConflictsKeys
        row rows, c, 0, Key::Left, "conflict-prev", N, ANY
        row rows, c, 0, Key::Up, "conflict-prev", N, ANY
        row rows, c, 1, Key::Right, "conflict-next", N, ANY
        row rows, c, 1, Key::Down, "conflict-next", N, ANY
        row rows, c, 2, Key::M, "conflict-keep-mine", N, ANY
        row rows, c, 3, Key::T, "conflict-take-theirs", N, ANY
        row rows, c, 4, Key::E, "conflict-edit", N, ANY

        # update_proposals (MR-PANE, note 1068; burl-coordinator 2026-12-07):
        # Escape closes, Up and Down move through the list. Mine, Theirs
        # and Edit... are clicks only.
        row rows, Chain::ProposalsCommit, 0, Key::Escape, "escape", N, ANY
        # MR-TRUST 2b (REVIEW 2367): Enter saves the name typed after Name...;
        # Escape steps back out of the name box or the sender's settings
        # first (`App#proposal_escape!`).
        row rows, Chain::ProposalsCommit, 0, Key::Enter, "proposal-enter", N, ANY
        row rows, Chain::ProposalsCommit, 0, Key::KpEnter, "proposal-enter", N, ANY
        c = Chain::ProposalsKeys
        row rows, c, 0, Key::Up, "proposal-prev", N, ANY
        row rows, c, 1, Key::Down, "proposal-next", N, ANY

        # update_line_conflict: Escape closes; 0 to 8 take that row, for
        # the rows that exist (`MAX_LINE_CONFLICT_TAKES`, a guard in code).
        row rows, Chain::LineConflictCommit, 0, Key::Escape, "direct-close-line-conflict", N, ANY
        c = Chain::LineConflictKeys
        row rows, c, 0, Key::Zero, "line-conflict-take:0", N, ANY
        row rows, c, 1, Key::One, "line-conflict-take:1", N, ANY
        row rows, c, 2, Key::Two, "line-conflict-take:2", N, ANY
        row rows, c, 3, Key::Three, "line-conflict-take:3", N, ANY
        row rows, c, 4, Key::Four, "line-conflict-take:4", N, ANY
        row rows, c, 5, Key::Five, "line-conflict-take:5", N, ANY
        row rows, c, 6, Key::Six, "line-conflict-take:6", N, ANY
        row rows, c, 7, Key::Seven, "line-conflict-take:7", N, ANY
        row rows, c, 8, Key::Eight, "line-conflict-take:8", N, ANY
      end

      private def self.dialogs_lists(rows : Array(Binding)) : Nil
        r = Trigger::Repeat
        # update_dictionary.
        c = Chain::DictionaryCommit
        row rows, c, 0, Key::Escape, "escape", N, ANY
        row rows, c, 0, Key::Delete, "dictionary-forget", N, ANY
        c = Chain::DictionaryKeys
        row rows, c, 0, Key::Up, "dictionary-up", N, ANY, r
        row rows, c, 1, Key::Down, "dictionary-down", N, ANY, r

        # update_import_pick. Up and Down act before Enter is asked.
        row rows, Chain::ImportPickCommit, 0, Key::Escape, "import-pick-cancel", N, ANY
        c = Chain::ImportPickKeys
        row rows, c, 0, Key::Up, "import-pick-up", N, ANY
        row rows, c, 1, Key::Down, "import-pick-down", N, ANY
        row rows, c, 2, Key::Enter, "import-pick-open", N, ANY
        row rows, c, 2, Key::KpEnter, "import-pick-open", N, ANY

        # update_svg_offer.
        c = Chain::SvgOfferCommit
        row rows, c, 0, Key::Escape, "svg-offer-skip", N, ANY
        row rows, c, 0, Key::Enter, "svg-offer-copy", N, ANY
        row rows, c, 0, Key::KpEnter, "svg-offer-copy", N, ANY

        # update_puml_view (plan 1591): Esc closes the full-size diagram.
        row rows, Chain::PumlViewCommit, 0, Key::Escape, "puml-view-close", N, ANY

        # update_held_forks. Esc closes the question first, then the panel.
        row rows, Chain::HeldForksCommit, 0, Key::Escape, "held-forks-escape", N, ANY

        # update_identity. Its keys need Accel up: with Accel held, the
        # name field answers.
        row rows, Chain::IdentityCommit, 0, Key::Escape, "escape", N, ANY
        c = Chain::IdentityKeys
        row rows, c, 0, Key::Down, "identity-choose-next", N, S | L
        row rows, c, 1, Key::Up, "identity-choose-prev", N, S | L
        row rows, c, 2, Key::Enter, "identity-next", N, S | L

        # update_decorate, and its panels list while that is open.
        row rows, Chain::DecorateCommit, 0, Key::Escape, "escape", N, ANY
        c = Chain::DecoratePanelsKeys
        row rows, c, 0, Key::Down, "decorate-panels-down", N, ANY
        row rows, c, 1, Key::Up, "decorate-panels-up", N, ANY
        row rows, c, 2, Key::Enter, "decorate-panels-choose", N, ANY
        c = Chain::DecorateKeys
        row rows, c, 0, Key::RightBracket, "decorate-climb", N, ANY
        row rows, c, 1, Key::LeftBracket, "decorate-descend", N, ANY

        # update_decorate_bind.
        row rows, Chain::DecorateBindCommit, 0, Key::Escape, "escape", N, ANY
        c = Chain::DecorateBindKeys
        row rows, c, 0, Key::Down, "bind-down", N, ANY
        row rows, c, 1, Key::Up, "bind-up", N, ANY
        row rows, c, 2, Key::Enter, "bind-commit", N, ANY
        # SE1 (plan 186 slice 10): E edits the selected shader. Accel is
        # not ignored, so Ctrl+E stays free.
        row rows, c, 3, Key::E, "shader-edit", N, S | L
        # Plan 1857 G5: Left and Right step the reach slider, and Up and
        # Down keep moving the list (REVIEW 2053 item 3).
        row rows, c, 4, Key::Left, "bind-reach-down", N, ANY
        row rows, c, 5, Key::Right, "bind-reach-up", N, ANY

        # update_shader_editor (plan 186 slice 10), from its polls as they
        # read: Escape with no modifier test; Accel+Enter, Accel+KpEnter and
        # Accel+S off `@accel_down` alone, one `elsif`; and, while a new
        # shader's name field has the keys, Enter or Tab with no test.
        row rows, Chain::ShaderEditCommit, 0, Key::Escape, "shader-escape", N, ANY
        c = Chain::ShaderEditKeys
        row rows, c, 0, Key::Enter, "shader-compile", A, S | L
        row rows, c, 0, Key::KpEnter, "shader-compile", A, S | L
        row rows, c, 0, Key::S, "shader-save", A, S | L
        c = Chain::ShaderEditName
        row rows, c, 0, Key::Enter, "shader-name-done", N, ANY
        row rows, c, 0, Key::Tab, "shader-name-done", N, ANY

        # update_serve and update_tracing. Tab moves between fields, with
        # Accel up: with Accel held, the field answers.
        row rows, Chain::ServeCommit, 0, Key::Escape, "escape", N, ANY
        row rows, Chain::ServeKeys, 0, Key::Tab, "pull-focus-next", N, S | L
        # Enter in the code field, only while "Get notebook..." waits for the
        # code (`App#get_enter?`); the ordinary Pull panel leaves it alone.
        row rows, Chain::ServeKeys, 1, Key::Enter, "pull-check", N, ANY
        row rows, Chain::ServeKeys, 1, Key::KpEnter, "pull-check", N, ANY
        row rows, Chain::TracingCommit, 0, Key::Escape, "escape", N, ANY
        row rows, Chain::TracingKeys, 0, Key::Tab, "tracing-focus-next", N, S | L

        # update_stamp_panel (plan 1857 STAMPS S1b): the docked sticker panel.
        # Escape cancels and Enter places, each ending the frame; the arrows
        # move the choice across the grid, and repeat while held.
        c = Chain::StampKeys
        row rows, c, 0, Key::Escape, "stamp-cancel", N, ANY
        row rows, c, 0, Key::Enter, "stamp-place", N, ANY
        row rows, c, 0, Key::KpEnter, "stamp-place", N, ANY
        row rows, c, 1, Key::Left, "stamp-left", N, ANY, Trigger::Repeat
        row rows, c, 2, Key::Right, "stamp-right", N, ANY, Trigger::Repeat
        row rows, c, 3, Key::Up, "stamp-up", N, ANY, Trigger::Repeat
        row rows, c, 4, Key::Down, "stamp-down", N, ANY, Trigger::Repeat
      end
    end
  end
end
