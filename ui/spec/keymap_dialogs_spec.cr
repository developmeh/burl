require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 1501 slice 2b: every command key of every dialog and picker, pressed
# through a scripted `KeyInput` into a real `App` with no window, fires
# exactly its action, once.
#
# The expected rows are written out by hand from the slice 0 inventory
# (`slice0-shortcut-inventory.md`, on plan 1501) and from each dialog's
# `update_*` method as it stood at `2780468f`, before this slice. The
# inventory missed `app_recipe_complete.cr`, so its rows come from that
# method alone. They are not read from `Keys::Keymap.default`: a spec that
# took its expectations from the table would pass with two chords swapped.
#
# Each example puts the App in the dialog's state, then runs the one method
# that polls its keys. A named action is read from `BURL_UI_ACTION_LOG`; a
# `direct-*` row calls a method and logs nothing, so the keymap's trace is
# read as well. Helpers are prefixed `kd_`, since every ui spec shares one
# binary.

alias KdMode = Burl::UI::Keys::Mode

class Burl::UI::App
  def kd_open_note! : Nil
    note = @notes.create(nil, "Keys", "first line of the note\nsecond line\n")
    @tree.replace_items(@notes.all)
    @tree.select_item(note.id)
    sync_body_to_selection!
  end

  # A Serve panel part way through "Get notebook...": an empty window, the
  # address filled and the code field holding the keys.
  def kd_getting! : Nil
    spec_step("new-empty-database")
    @actions["serve"].call
    url = "http://127.0.0.1:9"
    @get_into = {url, "research.burl", "burl://note/0de000000000000000000000000000ff"}
    @pull_url_field.set(url)
    @pull_focus = "code"
  end

  # The dialog's state, reached the way a person reaches it where an
  # action opens it, and set directly where nothing short of a second
  # copy or a running server would. Answers a description of the state
  # for the example to check, so a setup that silently did not take is a
  # failure rather than a pass.
  def kd_enter!(mode : Keys::Mode, setup : Symbol?) : String
    kd_open_note!
    case mode
    in .rename? then @actions["rename"].call
    in .find?   then @actions["find"].call
    in .search? then @actions["search"].call
    in .search_filter?
      @actions["search"].call
      @search_filter_open = true
    in .tasks?      then @actions["tasks"].call
    in .view_query? then nil
    in .note_find?  then @actions["note-find"].call
    in .file_menu?  then @actions["file-menu"].call
    in .file_browser?
      # A launcher that drops jobs, so a confirmed export writes nothing
      # (`export_off_frame_spec.cr` runs them by hand).
      @jobs = Burl::UI::Jobs.new(->(_body : Proc(Nil)) { nil })
      purpose = case setup
                when :destination, :links then BrowsePurpose::ExportHtml
                when :import_target       then BrowsePurpose::ImportTarget
                else                           BrowsePurpose::OpenDatabase
                end
      open_file_browser!(purpose)
      @browse_focus = BROWSE_FOCUS_LINKS if setup == :links
    in .settings?     then @actions["settings"].call
    in .theme_editor? then @actions["theme-editor"].call
    in .icon_picker?  then @actions["icon"].call
    in .verb_values?
      # A verb note's VALUES field (plan 430 slice 4b), reached as a
      # person reaches it: the bar's preview, then Tab into the first slot.
      verb = @notes.create(nil, "Archive both", "Verb: Archive both {a: note} and {b: note}\n  Doc: d\n  a: x\n  b: y\n  Archive a\n  Archive b", format: "recipe")
      @tree.replace_items(@notes.all)
      @tree.select_item(verb.id)
      sync_body_to_selection!
      @actions["recipe-verb-preview"].call
      @actions["recipe-verb-value-next"].call
      raise "the VALUES field did not take the keyboard" unless recipe_verb_value_focused?
    in .link_picker?, .recipe_complete?
      @actions["edit-body"].call
    in .popup?, .context_menu?, .view_menu?, .section_menu?, .spell_menu?, .bell?,
       .merge_preview?, .import_pick?, .svg_offer?, .puml_view?, .held_forks?, .identity?, .serve?, .tracing?,
       .decorate_bind?
      kd_getting! if setup == :getting
    in .stamp?
      # The panel open over the note, with nothing to choose: the keys reach it.
      @stamp_panel = Burl::UI::StampPanel.new([] of Burl::UI::StampPanel::Choice)
      nil
    in .composition?  then @actions["composition-view"].call
    in .key_bindings? then @actions["key-bindings"].call
    in .merge_editor?
      empty = [] of RaylibWidgets::ThreeWayMerge::Span
      @merge_editor = RaylibWidgets::ThreeWayMerge.new("mine", "theirs", "mine", empty, empty, empty)
      @mode = Mode::MergeEditor
    in .conflicts?
      if setup == :block
        @conflicts = [Burl::Conflicts::Pending.new(1_i64, "import", "note", "Keys", "block", false, false,
          "base", "mine", "theirs", [] of String, [] of String, "2026-11-18")]
        @conflict_index = 0
      end
    in .proposals? then nil
    in .line_conflict?
      row = Burl::WriteConflicts::Pending.new(1_i64, "note", "Keys", "block", 1, 1, "base", "mine", "theirs",
        Burl::WriteConflicts::Origin::Stored, "2026-11-18")
      @line_conflict_rows = Array.new(setup == :one_row ? 1 : LINE_CONFLICT_MAX_ROWS) { row }
    in .dictionary? then @actions["dictionary"].call
    in .shader_edit?
      # Plan 186 slice 10: the editor open on a real shader, its compiler
      # stubbed (a spec has no GL); `:name` opens a new shader with the
      # name field holding the keys instead.
      Burl::Shaders.new(@db.db).create("grain", "#version 330\n")
      @decorate_picked = "divider"
      @mode = Mode::DecorateBind
      rebuild_bind_rows!
      @shader_compiler = ->(_s : String) { Burl::UI::ShaderCompileLog::Outcome.new(nil, [] of Burl::UI::ShaderCompileLog::Error) }
      if setup == :name
        open_new_shader!
        @shader_name_focused = true
      else
        open_shader_editor!("grain")
      end
    in .decorate?, .decorate_panels?
      @actions["decorate"].call
      @decorate_panels_open = true if mode.decorate_panels?
    in .tree?, .read?, .edit?, .field?, .inline?, .everywhere?
      raise "not a dialog: #{mode}"
    end
    @context_submenu.open_at(0, 0, [RaylibWidgets::PopupMenu::Entry.new("x", "escape")]) if setup == :submenu
    "mode=#{@mode} purpose=#{@browse_purpose} destination=#{@browse_purpose.destination?} links=#{@browse_focus == BROWSE_FOCUS_LINKS} " \
    "conflict=#{current_conflict.try { |c| !c.scalar? && !c.attachment? }} lines=#{@line_conflict_rows.size} " \
    "submenu=#{@context_submenu.open?} panels=#{@decorate_panels_open} filter=#{@search_filter_open} " \
    "shader_name=#{@shader_name_focused}"
  end

  # A question result's tint, as opening a question leaves it.
  def kd_tint! : Nil
    @asked_tint = {@body_note_id, "line"}
  end

  def kd_tinted? : Bool
    !@asked_tint.nil?
  end

  def kd_frame(mode : Keys::Mode, input : Keys::KeyInput) : Array(String)
    @key_input = input
    trace = @key_trace = [] of String
    case mode
    in .rename?                      then update_rename
    in .find?                        then update_find
    in .search?, .search_filter?     then update_search
    in .tasks?                       then update_tasks
    in .view_query?                  then update_view_query_keys
    in .note_find?                   then update_note_find
    in .file_menu?                   then update_file_menu
    in .file_browser?                then update_file_browser
    in .settings?                    then update_settings
    in .theme_editor?                then update_theme_editor
    in .icon_picker?                 then update_icon_picker
    in .link_picker?                 then update_link_picker
    in .recipe_complete?             then update_recipe_complete
    in .verb_values?                 then update_recipe_verb_value
    in .popup?                       then update_popup_keys
    in .context_menu?                then update_context_menu
    in .view_menu?                   then update_view_menu
    in .section_menu?                then update_section_menu
    in .spell_menu?                  then update_spell_menu
    in .bell?                        then update_bell
    in .composition?                 then update_composition
    in .key_bindings?                then update_key_bindings
    in .merge_preview?               then update_merge_preview
    in .merge_editor?                then update_merge_editor
    in .conflicts?                   then update_conflicts
    in .proposals?                   then update_proposals
    in .line_conflict?               then update_line_conflict
    in .dictionary?                  then update_dictionary
    in .import_pick?                 then update_import_pick
    in .svg_offer?                   then update_svg_offer
    in .puml_view?                   then update_puml_view
    in .held_forks?                  then update_held_forks
    in .identity?                    then update_identity
    in .decorate?, .decorate_panels? then update_decorate
    in .decorate_bind?               then update_decorate_bind
    in .shader_edit?                 then update_shader_editor
    in .serve?                       then update_serve
    in .tracing?                     then update_tracing
    in .stamp?                       then update_stamp_keys
    in .tree?, .read?, .edit?, .field?, .inline?, .everywhere?
      raise "not a dialog: #{mode}"
    end
    @key_input = nil
    @key_trace = nil
    trace
  end
end

# What one press did: the actions logged, the rows the keymap ran, and the
# state the setup reached.
private def kd_press(mode : KdMode, chord : String, setup : Symbol? = nil) : {Array(String), Array(String), String}
  log_was = ENV["BURL_UI_ACTION_LOG"]?
  settings_was = ENV["BURL_UI_SETTINGS"]?
  home_was = ENV["HOME"]?
  result = {[] of String, [] of String, ""}
  with_test_dir do |dir|
    log = File.join(dir, "actions.log")
    ENV["BURL_UI_ACTION_LOG"] = log
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    # Identity's Enter moves its setup on, which makes `~/.ssh`
    # (`Burl::Identity`), so HOME is the test dir, as `identity_app_spec.cr`
    # makes it.
    ENV["HOME"] = dir
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        state = app.kd_enter!(mode, setup)
        app.kd_tint!
        File.write(log, "")
        keys, held = km_chord(chord)
        trace = app.kd_frame(mode, KmStubInput.new(keys, held))
        # The tint lasts until the next key that does anything (plan 1501
        # slice 2c1): a dialog key that ran something clears it, a direct
        # row included, and a key that ran nothing leaves it.
        app.kd_tinted?.should eq trace.empty?
        result = {File.read(log).lines, trace, state}
      end
    ensure
      log_was ? (ENV["BURL_UI_ACTION_LOG"] = log_was) : ENV.delete("BURL_UI_ACTION_LOG")
      settings_was ? (ENV["BURL_UI_SETTINGS"] = settings_was) : ENV.delete("BURL_UI_SETTINGS")
      home_was ? (ENV["HOME"] = home_was) : ENV.delete("HOME")
    end
  end
  result
end

# {mode, chord, action, setup}. Every dialog row of `Keys::Keymap.default`
# is here, and nothing else is: the last example holds the two lists to
# each other.
KD_INVENTORY = [
  {KdMode::Rename, "Enter", "direct-rename-commit", nil}, {KdMode::Rename, "KpEnter", "direct-rename-commit", nil},
  {KdMode::Rename, "Escape", "direct-rename-cancel", nil},

  {KdMode::Find, "Escape", "escape", nil}, {KdMode::Find, "Enter", "find-open", nil},
  {KdMode::Find, "KpEnter", "find-open", nil}, {KdMode::Find, "Up", "find-up", nil},
  {KdMode::Find, "Down", "find-down", nil}, {KdMode::Find, "Tab", "find-scope-next", nil},
  {KdMode::Find, "accel+F", "escape", nil}, {KdMode::Find, "accel+G", "escape", nil},

  {KdMode::SearchFilter, "Escape", "search-filter-cancel", nil},
  {KdMode::SearchFilter, "Enter", "search-filter-accept", nil},
  {KdMode::SearchFilter, "KpEnter", "search-filter-accept", nil},
  {KdMode::SearchFilter, "Up", "search-filter-up", nil}, {KdMode::SearchFilter, "Down", "search-filter-down", nil},

  {KdMode::Search, "Escape", "escape", nil}, {KdMode::Search, "Enter", "search-submit", nil},
  {KdMode::Search, "KpEnter", "search-submit", nil}, {KdMode::Search, "Tab", "search-focus-next", nil},
  {KdMode::Search, "accel+shift+F", "escape", nil},

  {KdMode::Tasks, "Escape", "escape", nil}, {KdMode::Tasks, "Enter", "tasks-open", nil},
  {KdMode::Tasks, "KpEnter", "tasks-open", nil}, {KdMode::Tasks, "Up", "tasks-up", nil},
  {KdMode::Tasks, "Down", "tasks-down", nil}, {KdMode::Tasks, "Tab", "tasks-filter-next", nil},
  {KdMode::Tasks, "shift+Tab", "tasks-filter-prev", nil}, {KdMode::Tasks, "accel+T", "escape", nil},

  {KdMode::ViewQuery, "Escape", "view-query-cancel", nil}, {KdMode::ViewQuery, "Enter", "view-query-commit", nil},
  {KdMode::ViewQuery, "KpEnter", "view-query-commit", nil},

  {KdMode::NoteFind, "Escape", "note-find-close", nil}, {KdMode::NoteFind, "Enter", "note-find-next", nil},
  {KdMode::NoteFind, "shift+Enter", "note-find-prev", nil}, {KdMode::NoteFind, "KpEnter", "note-find-next", nil},
  {KdMode::NoteFind, "shift+KpEnter", "note-find-prev", nil}, {KdMode::NoteFind, "alt+C", "note-find-case", nil},
  {KdMode::NoteFind, "accel+F", "note-find", nil}, {KdMode::NoteFind, "accel+shift+F", "note-find-everywhere", nil},

  {KdMode::FileMenu, "Escape", "escape", nil}, {KdMode::FileMenu, "Enter", "file-menu-enter", nil},
  {KdMode::FileMenu, "KpEnter", "file-menu-enter", nil}, {KdMode::FileMenu, "Down", "file-menu-down", nil},
  {KdMode::FileMenu, "Up", "file-menu-up", nil},

  {KdMode::FileBrowser, "Escape", "escape", nil},
  {KdMode::FileBrowser, "Escape", "direct-browse-to-import-pick", :import_target},
  {KdMode::FileBrowser, "Up", "browse-up", nil}, {KdMode::FileBrowser, "Down", "browse-down", nil},
  {KdMode::FileBrowser, "accel+Enter", "browse-confirm", :destination},
  {KdMode::FileBrowser, "accel+KpEnter", "browse-confirm", :destination},
  {KdMode::FileBrowser, "Enter", "browse-open", nil}, {KdMode::FileBrowser, "KpEnter", "browse-open", nil},
  {KdMode::FileBrowser, "Tab", "browse-focus-next", :links},
  {KdMode::FileBrowser, "Left", "browse-links-relative", :links},
  {KdMode::FileBrowser, "Right", "browse-links-absolute", :links},

  {KdMode::Settings, "Escape", "escape", nil}, {KdMode::Settings, "Equal", "font-increase", nil},
  {KdMode::Settings, "Minus", "font-decrease", nil}, {KdMode::Settings, "Down", "settings-scroll-down", nil},
  {KdMode::Settings, "Up", "settings-scroll-up", nil},

  {KdMode::ThemeEditor, "Escape", "escape", nil}, {KdMode::ThemeEditor, "accel+Left", "theme-slot-prev", nil},
  {KdMode::ThemeEditor, "accel+Right", "theme-slot-next", nil}, {KdMode::ThemeEditor, "accel+Up", "theme-slot-up", nil},
  {KdMode::ThemeEditor, "accel+Down", "theme-slot-down", nil},

  {KdMode::IconPicker, "Escape", "icon-picker-dismiss", nil}, {KdMode::IconPicker, "Enter", "icon-picker-accept", nil},
  {KdMode::IconPicker, "KpEnter", "icon-picker-accept", nil}, {KdMode::IconPicker, "Down", "icon-picker-down", nil},
  {KdMode::IconPicker, "Up", "icon-picker-up", nil},

  {KdMode::LinkPicker, "Escape", "link-picker-dismiss", nil}, {KdMode::LinkPicker, "Enter", "link-picker-accept", nil},
  {KdMode::LinkPicker, "KpEnter", "link-picker-accept", nil}, {KdMode::LinkPicker, "Down", "link-picker-down", nil},
  {KdMode::LinkPicker, "Up", "link-picker-up", nil},

  {KdMode::RecipeComplete, "Escape", "recipe-complete-dismiss", nil},
  {KdMode::RecipeComplete, "Enter", "recipe-complete-accept", nil},
  {KdMode::RecipeComplete, "KpEnter", "recipe-complete-accept", nil},
  {KdMode::RecipeComplete, "Tab", "recipe-complete-tab", nil},
  {KdMode::RecipeComplete, "Down", "recipe-complete-down", nil}, {KdMode::RecipeComplete, "Up", "recipe-complete-up", nil},

  # Plan 430 slice 4b: a verb note's VALUES field.
  {KdMode::VerbValues, "Escape", "recipe-verb-value-cancel", nil},
  {KdMode::VerbValues, "Enter", "recipe-verb-value-commit", nil},
  {KdMode::VerbValues, "KpEnter", "recipe-verb-value-commit", nil},
  {KdMode::VerbValues, "Tab", "recipe-verb-value-next", nil},
  {KdMode::VerbValues, "Down", "recipe-verb-pick-down", nil}, {KdMode::VerbValues, "Up", "recipe-verb-pick-up", nil},

  {KdMode::Popup, "Enter", "popup-enter", nil}, {KdMode::Popup, "KpEnter", "popup-enter", nil},
  {KdMode::Popup, "Down", "popup-down", nil}, {KdMode::Popup, "Up", "popup-up", nil},
  {KdMode::Popup, "Right", "popup-right", nil}, {KdMode::Popup, "Left", "popup-left", nil},

  {KdMode::ContextMenu, "Escape", "popup-left", :submenu},
  {KdMode::ContextMenu, "Escape", "direct-close-context-menu", nil},
  {KdMode::ViewMenu, "Escape", "direct-close-view-menu", nil},
  {KdMode::SectionMenu, "Escape", "direct-close-section-menu", nil},
  {KdMode::SpellMenu, "Escape", "direct-close-spell-menu", nil},
  {KdMode::Bell, "Escape", "escape", nil},
  # Plan 186, REVIEW 1532 RV4: the composition view, a floating panel like the bell.
  {KdMode::Composition, "Escape", "escape", nil},
  # Plan 1501 slice 3-2: the key bindings view.
  {KdMode::KeyBindings, "Escape", "escape", nil},
  {KdMode::KeyBindings, "Up", "key-bindings-up", nil}, {KdMode::KeyBindings, "Down", "key-bindings-down", nil},
  {KdMode::KeyBindings, "PageUp", "key-bindings-page-up", nil}, {KdMode::KeyBindings, "PageDown", "key-bindings-page-down", nil},
  {KdMode::KeyBindings, "Tab", "key-bindings-next-chip", nil}, {KdMode::KeyBindings, "shift+Tab", "key-bindings-prev-chip", nil},
  # Plan 1501 slice 3-3: change a key, put the defaults back, pick a key.
  {KdMode::KeyBindings, "Enter", "key-bindings-change", nil}, {KdMode::KeyBindings, "Delete", "key-bindings-default", nil},
  {KdMode::KeyBindings, "alt+Left", "key-bindings-prev-key", nil}, {KdMode::KeyBindings, "alt+Right", "key-bindings-next-key", nil},
  {KdMode::MergePreview, "Escape", "escape", nil},
  {KdMode::MergeEditor, "Escape", "merge-cancel", nil},

  {KdMode::Conflicts, "Escape", "escape", nil},
  {KdMode::Conflicts, "Left", "conflict-prev", nil}, {KdMode::Conflicts, "Up", "conflict-prev", nil},
  {KdMode::Conflicts, "Right", "conflict-next", nil}, {KdMode::Conflicts, "Down", "conflict-next", nil},
  {KdMode::Conflicts, "M", "conflict-keep-mine", nil}, {KdMode::Conflicts, "T", "conflict-take-theirs", nil},
  {KdMode::Conflicts, "E", "conflict-edit", :block},
  {KdMode::Proposals, "Escape", "escape", nil},
  {KdMode::Proposals, "Enter", "proposal-enter", nil}, {KdMode::Proposals, "KpEnter", "proposal-enter", nil},
  {KdMode::Proposals, "Up", "proposal-prev", nil}, {KdMode::Proposals, "Down", "proposal-next", nil},

  {KdMode::LineConflict, "Escape", "direct-close-line-conflict", nil},
  {KdMode::LineConflict, "Zero", "line-conflict-take:0", nil}, {KdMode::LineConflict, "One", "line-conflict-take:1", nil},
  {KdMode::LineConflict, "Two", "line-conflict-take:2", nil}, {KdMode::LineConflict, "Three", "line-conflict-take:3", nil},
  {KdMode::LineConflict, "Four", "line-conflict-take:4", nil}, {KdMode::LineConflict, "Five", "line-conflict-take:5", nil},
  {KdMode::LineConflict, "Six", "line-conflict-take:6", nil}, {KdMode::LineConflict, "Seven", "line-conflict-take:7", nil},
  {KdMode::LineConflict, "Eight", "line-conflict-take:8", nil},

  {KdMode::Dictionary, "Escape", "escape", nil}, {KdMode::Dictionary, "Delete", "dictionary-forget", nil},
  {KdMode::Dictionary, "Up", "dictionary-up", nil}, {KdMode::Dictionary, "Down", "dictionary-down", nil},

  {KdMode::ImportPick, "Escape", "import-pick-cancel", nil}, {KdMode::ImportPick, "Up", "import-pick-up", nil},
  {KdMode::ImportPick, "Down", "import-pick-down", nil}, {KdMode::ImportPick, "Enter", "import-pick-open", nil},
  {KdMode::ImportPick, "KpEnter", "import-pick-open", nil},

  {KdMode::SvgOffer, "Escape", "svg-offer-skip", nil}, {KdMode::SvgOffer, "Enter", "svg-offer-copy", nil},
  {KdMode::SvgOffer, "KpEnter", "svg-offer-copy", nil},

  {KdMode::PumlView, "Escape", "puml-view-close", nil},

  {KdMode::HeldForks, "Escape", "held-forks-escape", nil},

  {KdMode::Identity, "Escape", "escape", nil}, {KdMode::Identity, "Down", "identity-choose-next", nil},
  {KdMode::Identity, "Up", "identity-choose-prev", nil}, {KdMode::Identity, "Enter", "identity-next", nil},

  {KdMode::Decorate, "Escape", "escape", nil}, {KdMode::Decorate, "RightBracket", "decorate-climb", nil},
  {KdMode::Decorate, "LeftBracket", "decorate-descend", nil},
  {KdMode::DecoratePanels, "Down", "decorate-panels-down", nil},
  {KdMode::DecoratePanels, "Up", "decorate-panels-up", nil},
  {KdMode::DecoratePanels, "Enter", "decorate-panels-choose", nil},

  {KdMode::DecorateBind, "Escape", "escape", nil}, {KdMode::DecorateBind, "Down", "bind-down", nil},
  {KdMode::DecorateBind, "Up", "bind-up", nil}, {KdMode::DecorateBind, "Enter", "bind-commit", nil},
  # Plan 1857 G5: Left and Right step the reach slider; Up and Down keep the list.
  {KdMode::DecorateBind, "Left", "bind-reach-down", nil}, {KdMode::DecorateBind, "Right", "bind-reach-up", nil},
  # Plan 186 slice 10, SE1: E opens the selected shader in the editor.
  {KdMode::DecorateBind, "E", "shader-edit", nil},

  # Plan 186 slice 10: the shader editor's command keys.
  {KdMode::ShaderEdit, "Escape", "shader-escape", nil},
  {KdMode::ShaderEdit, "accel+Enter", "shader-compile", nil}, {KdMode::ShaderEdit, "accel+KpEnter", "shader-compile", nil},
  {KdMode::ShaderEdit, "accel+S", "shader-save", nil},
  {KdMode::ShaderEdit, "Enter", "shader-name-done", :name}, {KdMode::ShaderEdit, "Tab", "shader-name-done", :name},

  {KdMode::Serve, "Escape", "escape", nil}, {KdMode::Serve, "Tab", "pull-focus-next", nil},
  {KdMode::Serve, "Enter", "pull-check", :getting}, {KdMode::Serve, "KpEnter", "pull-check", :getting},
  {KdMode::Tracing, "Escape", "escape", nil}, {KdMode::Tracing, "Tab", "tracing-focus-next", nil},

  {KdMode::Stamp, "Escape", "stamp-cancel", nil}, {KdMode::Stamp, "Enter", "stamp-place", nil},
  {KdMode::Stamp, "KpEnter", "stamp-place", nil}, {KdMode::Stamp, "Left", "stamp-left", nil},
  {KdMode::Stamp, "Right", "stamp-right", nil}, {KdMode::Stamp, "Up", "stamp-up", nil},
  {KdMode::Stamp, "Down", "stamp-down", nil},
]

# Chords whose extra modifier the dialog never read.
KD_IGNORED = [
  {KdMode::Find, "shift+Escape", "escape"}, {KdMode::Find, "shift+Tab", "find-scope-next"},
  {KdMode::Find, "accel+shift+G", "escape"}, {KdMode::Tasks, "accel+Up", "tasks-up"},
  {KdMode::FileMenu, "accel+Down", "file-menu-down"}, {KdMode::Settings, "shift+Equal", "font-increase"},
  {KdMode::Conflicts, "shift+M", "conflict-keep-mine"}, {KdMode::IconPicker, "alt+Enter", "icon-picker-accept"},
  {KdMode::ThemeEditor, "accel+shift+Left", "theme-slot-prev"}, {KdMode::NoteFind, "accel+alt+C", "note-find-case"},
  {KdMode::Identity, "shift+Down", "identity-choose-next"},
  {KdMode::ShaderEdit, "shift+Escape", "shader-escape"}, {KdMode::ShaderEdit, "accel+shift+S", "shader-save"},
]

private def kd_logged(action : String) : Array(String)
  action.starts_with?("direct-") ? [] of String : [action]
end

describe "plan 1501 slice 2b, the dialogs' keys" do
  KD_INVENTORY.each do |(mode, chord, action, setup)|
    it "in #{mode}, #{chord} fires #{action} once and nothing else" do
      logged, trace, state = kd_press(mode, chord, setup)
      trace.should eq [action]
      logged.should eq kd_logged(action)
      state.should contain "destination=true" if setup == :destination
      state.should contain "links=true" if setup == :links
      state.should contain "conflict=true" if setup == :block
      state.should contain "submenu=true" if setup == :submenu
      state.should contain "purpose=ImportTarget" if setup == :import_target
      state.should contain "shader_name=true" if setup == :name
    end
  end

  KD_IGNORED.each do |(mode, chord, action)|
    it "in #{mode}, #{chord} still fires #{action}: the extra modifier is ignored" do
      logged, trace, _state = kd_press(mode, chord)
      trace.should eq [action]
      logged.should eq kd_logged(action)
    end
  end

  # The guards in code, both ways: each declines on the state its example
  # above does not have.
  it "in FileBrowser, Accel+Enter opens when no destination is being chosen" do
    logged, trace, state = kd_press(KdMode::FileBrowser, "accel+Enter")
    state.should contain "destination=false"
    {logged, trace}.should eq({["browse-open"], ["browse-open"]})
  end

  # Without the chips' focus, Left belongs to the filename field, so it
  # moves the field's caret. Since slice 2c2 the field router reads the
  # keymap too, so the spec sees where the key goes as well as where it
  # does not.
  it "in FileBrowser, Left reaches the links chips only when they have the focus" do
    logged, trace, state = kd_press(KdMode::FileBrowser, "Left", :destination)
    state.should contain "links=false"
    trace.should_not contain "browse-links-relative"
    {logged, trace}.should eq({["field-left"], ["field-left"]})
  end

  # The ordinary Pull panel takes no Enter.
  it "in Serve, Enter does nothing unless a notebook is being got" do
    {"Enter", "KpEnter"}.each do |chord|
      kd_press(KdMode::Serve, chord)[0..1].should eq({[] of String, [] of String})
    end
  end

  it "in Conflicts, E does nothing without a block conflict" do
    logged, trace, state = kd_press(KdMode::Conflicts, "E")
    state.should contain "conflict="
    state.should_not contain "conflict=true"
    {logged, trace}.should eq({[] of String, [] of String})
  end

  it "in LineConflict, a digit past the rows does nothing" do
    logged, trace, state = kd_press(KdMode::LineConflict, "Three", :one_row)
    state.should contain "lines=1"
    {logged, trace}.should eq({[] of String, [] of String})
  end

  it "in Identity, Down with Accel held is the field's, not the list's" do
    kd_press(KdMode::Identity, "accel+Down")[0..1].should eq({[] of String, [] of String})
  end

  # Order: an arm that ends the frame takes its first key; separate arms
  # all act.
  it "in IconPicker, Down is taken before Up in one frame" do
    kd_press(KdMode::IconPicker, "Up+Down")[0..1].should eq({["icon-picker-down"], ["icon-picker-down"]})
  end

  it "in Conflicts, Left and Up together step back once" do
    kd_press(KdMode::Conflicts, "Left+Up")[0..1].should eq({["conflict-prev"], ["conflict-prev"]})
  end

  it "in FileMenu, Down and Up in one frame both act, Down first" do
    kd_press(KdMode::FileMenu, "Up+Down")[0..1].should eq({["file-menu-down", "file-menu-up"], ["file-menu-down", "file-menu-up"]})
  end

  it "in Find, Escape ends the frame before the list moves" do
    kd_press(KdMode::Find, "Down+Escape")[0..1].should eq({["escape"], ["escape"]})
  end

  # The digit rows are written out, 0 to 8, and the line-conflict dialog
  # takes `MAX_LINE_CONFLICT_TAKES` of them. Nothing else ties the two:
  # raise `LINE_CONFLICT_MAX_ROWS` and the next digit's row would simply
  # not exist (burl-support's break pass on 2b).
  it "has one digit row per line-conflict take, digit i taking row i" do
    rows = Burl::UI::Keys::Keymap.default.rows.select(&.chain.line_conflict_keys?)
    rows.size.should eq Burl::UI::App::MAX_LINE_CONFLICT_TAKES
    rows.each_with_index do |row, i|
      row.chord.key.value.should eq Burl::UI::Keys::Key::Zero.value + i
      row.action.should eq Burl::UI::App.line_conflict_take_action(i)
    end
  end

  it "the keymap's dialog rows are exactly the inventory's" do
    # The fields' rows (Field, Inline, Search's chip and the merge editor's
    # pane) are held by keymap_fields_spec.cr.
    table = Burl::UI::Keys::Keymap.default.rows.reject { |row| row.mode.tree? || row.mode.read? || row.mode.edit? || row.mode.field? || row.mode.inline? || row.mode.everywhere? || row.chain.search_chip? || row.chain.merge_editor_motion? || row.chain.merge_editor_chords? }.map do |row|
      {row.mode, row.chord.to_s, row.action}
    end
    expected = KD_INVENTORY.map do |(mode, chord, action, _setup)|
      keys, held = km_chord(chord)
      {mode, Burl::UI::Keys::Chord.new(keys.first, held).to_s, action}
    end
    table.sort_by(&.to_s).should eq expected.sort_by(&.to_s)
  end
end
