require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 1501 slice 2a: every key the tree, the reading caret and the editor
# answer, pressed through a scripted `KeyInput` into a real `App` with no
# window, fires exactly its action, once.
#
# The expected rows below are written out by hand from the slice 0
# inventory (`slice0-shortcut-inventory.md`) and the real-display baseline
# (`keys-baseline-b435e100.tsv`), both on plan 1501. They are deliberately
# not read from `Keys::Keymap.default`: a spec that took its expectations
# from the table would pass with two chords swapped in it.
#
# An action that reaches `@actions` is read from `BURL_UI_ACTION_LOG`, the
# log the real-display baseline reads. The `editor-*` rows call the text
# editor directly and log nothing, so for every row the keymap's own trace
# must also name exactly the row's action. Helpers are prefixed `km_`,
# since every ui spec shares one binary.

class Burl::UI::App
  def km_open_note! : Nil
    note = @notes.create(nil, "Keys", "first line of the note\nsecond line\n")
    @tree.replace_items(@notes.all)
    @tree.select_item(note.id)
    sync_body_to_selection!
  end

  # The stored body of the note on screen, read from the notes table.
  def km_stored_body : String?
    @body_note_id.try { |id| @notes.find(id).try(&.body) }
  end

  # The body editor's buffer, whatever the store holds.
  def km_buffer : String
    @body_editor.text
  end

  # A script step, through `#run_script` as a render scenario runs it.
  def km_step(step : String) : Nil
    run_script(step)
  end

  def km_read_focus! : Nil
    read_focus_at!(0)
  end

  def km_edit! : Nil
    @actions["edit-body"].call
  end

  def km_search_open! : Nil
    @search_open = true
  end

  def km_mode : Mode
    @mode
  end

  def km_read_focus? : Bool
    read_focus?
  end

  # A remark box open on the body's first line, from the editor.
  def km_remark! : Nil
    begin_remark_at_row!(0)
  end

  # A todo.txt note in the editor, with its pairs panel open on the line.
  def km_pairs! : Nil
    note = @notes.create(nil, "Tasks", "call the printer\n", format: "todotxt")
    @tree.replace_items(@notes.all)
    @tree.select_item(note.id)
    sync_body_to_selection!
    @actions["edit-body"].call
    toggle_todo_pairs_panel!
  end

  def km_pairs_open? : Bool
    todo_pairs_panel_open?
  end

  # A question result's tint, as opening a question leaves it.
  def km_tint! : Nil
    @asked_tint = {@body_note_id, "line"}
  end

  def km_tinted? : Bool
    !@asked_tint.nil?
  end

  # One frame of `input`, through the methods the mode polls, in the order
  # it polls them, with the rows the keymap ran collected.
  def km_frame(input : Keys::KeyInput) : Array(String)
    @key_input = input
    trace = @key_trace = [] of String
    case @mode
    when .edit_body?
      unless escape_editor?
        if todo_pairs_panel_open?
          update_todo_pairs_keys
        else
          update_editor_motion(true)
          update_editor_chords(true)
        end
      end
    when .edit_remark?
      unless escape_editor? || dispatch_keys(Keys::Chain::RemarkCommit) { |row| fire!(row); true }
        update_editor_motion(false)
        update_editor_chords(false)
      end
    else
      update_tree
    end
    @key_trace = nil
    trace
  end
end

# What one press did: the actions logged, and the rows the keymap took.
private def km_press(mode : String, chord : String, setup : Symbol? = nil) : {Array(String), Array(String)}
  log_was = ENV["BURL_UI_ACTION_LOG"]?
  settings_was = ENV["BURL_UI_SETTINGS"]?
  result = {[] of String, [] of String}
  with_test_dir do |dir|
    log = File.join(dir, "actions.log")
    ENV["BURL_UI_ACTION_LOG"] = log
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.km_open_note!
        case mode
        when "read"
          app.km_read_focus!
          app.km_read_focus?.should be_true
        when "edit"
          if setup == :pairs
            app.km_pairs!
            app.km_pairs_open?.should be_true
          else
            app.km_edit!
            app.km_mode.should eq Burl::UI::App::Mode::EditBody
          end
          if setup == :remark
            app.km_remark!
            app.km_mode.should eq Burl::UI::App::Mode::EditRemark
          end
        end
        app.km_search_open! if setup == :search_open
        app.km_tint!
        File.write(log, "")
        keys, held = km_chord(chord)
        trace = app.km_frame(KmStubInput.new(keys, held))
        # A question result's tint lasts until the next key that does
        # anything (plan 1501 slice 2c1): every key that ran something
        # clears it, and a key that ran nothing leaves it.
        app.km_tinted?.should eq trace.empty?
        result = {File.read(log).lines, trace}
      end
    ensure
      log_was ? (ENV["BURL_UI_ACTION_LOG"] = log_was) : ENV.delete("BURL_UI_ACTION_LOG")
      settings_was ? (ENV["BURL_UI_SETTINGS"] = settings_was) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
  result
end

# {mode, chord, action}. Every row of `Keys::Keymap.default` is here, and
# nothing else is: the last example holds the two lists to each other.
KM_INVENTORY = [
  # The tree's arrows (app.cr, `#update_tree`).
  {"tree", "Up", "up"}, {"tree", "alt+Up", "reorder-up"},
  {"tree", "Down", "down"}, {"tree", "alt+Down", "reorder-down"},
  {"tree", "Left", "left"}, {"tree", "alt+Left", "nav-back"},
  {"tree", "Right", "right"},
  # PgUp and PgDn, which page the RUN bar's accept panel while it is open.
  {"tree", "PageUp", "recipe-accept-page-up"}, {"tree", "PageDown", "recipe-accept-page-down"},
  # Escape, while one of the states it leaves is up (here the search drawer).
  {"tree", "Escape", "escape"},
  # The tree's Accel chain.
  {"tree", "accel+Z", "undo"}, {"tree", "accel+shift+Z", "redo"}, {"tree", "accel+Y", "redo"},
  {"tree", "accel+E", "edit-body"},
  {"tree", "accel+C", "copy"}, {"tree", "accel+shift+C", "copy-note-ref-embed"},
  {"tree", "accel+Comma", "settings"}, {"tree", "accel+I", "icon"},
  {"tree", "accel+F", "note-find"}, {"tree", "accel+shift+F", "search"},
  {"tree", "accel+G", "find"}, {"tree", "accel+T", "tasks"}, {"tree", "accel+J", "note-ids-toggle"},
  {"tree", "accel+shift+M", "tree-collapse-all"},
  {"tree", "accel+S", "save"}, {"tree", "accel+O", "open-database"}, {"tree", "accel+N", "new-database"},
  {"tree", "accel+RightBracket", "next-action"}, {"tree", "accel+LeftBracket", "prev-action"},
  # The tree's plain chain.
  {"tree", "Enter", "create-sibling"}, {"tree", "shift+Enter", "create-child"},
  {"tree", "Delete", "delete"}, {"tree", "Backspace", "delete"},
  {"tree", "Tab", "indent"}, {"tree", "shift+Tab", "outdent"},
  {"tree", "F2", "rename"}, {"tree", "F10", "file-menu"},
  # The reading caret (app_read_caret.cr, `#update_read_keys`).
  {"read", "Escape", "escape"}, {"read", "Enter", "read-edit"}, {"read", "KpEnter", "read-edit"},
  {"read", "Left", "read-left"}, {"read", "accel+Left", "read-word-left"},
  {"read", "shift+Left", "read-extend-left"}, {"read", "accel+shift+Left", "read-extend-word-left"},
  {"read", "Right", "read-right"}, {"read", "accel+Right", "read-word-right"},
  {"read", "shift+Right", "read-extend-right"}, {"read", "accel+shift+Right", "read-extend-word-right"},
  {"read", "Up", "read-up"}, {"read", "shift+Up", "read-extend-up"},
  {"read", "Down", "read-down"}, {"read", "shift+Down", "read-extend-down"},
  {"read", "Home", "read-home"}, {"read", "shift+Home", "read-extend-home"},
  {"read", "End", "read-end"}, {"read", "shift+End", "read-extend-end"},
  {"read", "PageUp", "recipe-accept-page-up"}, {"read", "PageDown", "recipe-accept-page-down"},
  # The editor's motions (app_body.cr, `#update_editor_motion`).
  {"edit", "alt+Left", "nav-back"},
  {"edit", "Left", "editor-left"}, {"edit", "shift+Left", "editor-extend-left"},
  {"edit", "accel+Left", "word-left"}, {"edit", "accel+shift+Left", "select-word-left"},
  {"edit", "Right", "editor-right"}, {"edit", "shift+Right", "editor-extend-right"},
  {"edit", "accel+Right", "word-right"}, {"edit", "accel+shift+Right", "select-word-right"},
  {"edit", "Up", "editor-up"}, {"edit", "shift+Up", "editor-extend-up"},
  {"edit", "Down", "editor-down"}, {"edit", "shift+Down", "editor-extend-down"},
  {"edit", "Home", "editor-home"}, {"edit", "shift+Home", "editor-extend-home"},
  {"edit", "End", "editor-end"}, {"edit", "shift+End", "editor-extend-end"},
  {"edit", "Enter", "newline"}, {"edit", "Tab", "indent-lines"}, {"edit", "shift+Tab", "outdent-lines"},
  {"edit", "Backspace", "editor-delete-backward"}, {"edit", "Delete", "editor-delete-forward"},
  {"edit", "PageUp", "recipe-accept-page-up"}, {"edit", "PageDown", "recipe-accept-page-down"},
  # The editor's Accel chain (app_body.cr, `#update_editor_chords`).
  {"edit", "accel+Z", "editor-undo"}, {"edit", "accel+shift+Z", "editor-redo"},
  {"edit", "accel+F", "note-find"}, {"edit", "accel+Y", "editor-redo"},
  {"edit", "accel+A", "select-all"}, {"edit", "accel+C", "copy"},
  {"edit", "accel+X", "cut"}, {"edit", "accel+V", "paste"},
  {"edit", "accel+Enter", "follow-link"}, {"edit", "accel+D", "editor-select-next"},
  {"edit", "accel+S", "save"},
  {"edit", "accel+RightBracket", "next-action"}, {"edit", "accel+LeftBracket", "prev-action"},
  # RL8 unit 7 (Paul, REVIEW 2793 Q1, "Ctrl+Space"): the step list reopened.
  {"edit", "accel+Space", "recipe-complete-open"},
  # Slice NAMES (burl-coordinator, 2026-12-21): the card for the name at the caret.
  {"edit", "accel+I", "recipe-name-card"},
]

# The editors' other keys (plan 1501 slice 2c1), each in the state that
# reads it: {mode, chord, action, setup}. Escape is one row, read by the
# body editor and the remark box alike.
KM_EDITOR_KEYS = [
  {"edit", "Escape", "editor-escape", nil},
  {"edit", "Escape", "editor-escape", :remark},
  {"edit", "accel+Enter", "remark-commit", :remark},
  {"edit", "Enter", "todo-pairs-commit", :pairs},
]

# Chords whose extra modifier is ignored today, each measured on a real
# display (keys-baseline-b435e100.tsv), plus the ones the design notes name.
KM_IGNORED = [
  {"tree", "accel+shift+E", "edit-body"}, {"tree", "accel+shift+O", "open-database"},
  {"tree", "accel+shift+I", "icon"}, {"tree", "accel+shift+G", "find"},
  {"tree", "accel+Up", "up"}, {"tree", "accel+Down", "down"},
  {"tree", "accel+shift+RightBracket", "next-action"},
  {"tree", "alt+Enter", "create-sibling"}, {"tree", "alt+Right", "right"},
  {"read", "alt+Right", "read-right"}, {"read", "accel+Up", "read-up"},
  {"edit", "accel+Up", "editor-up"}, {"edit", "accel+Tab", "indent-lines"},
  {"edit", "accel+shift+C", "copy"},
]

# Every row in these modes is an action since slice 2c1, so each logs its
# own name.
private def km_logged(action : String) : Array(String)
  [action]
end

# The `editor-*` verbs are names any scenario step can run (`app_script.cr`),
# so they must act only in an editor, as `"newline"` and `"indent-lines"`
# do. Outside one, the body editor is the note on screen in reading mode,
# and editing it would skip the guards that refuse an edit there (an
# archived note, a file held elsewhere). burl-support2's break pass on 2c1.
describe "the editor-* verbs outside an editor" do
  it "leave the stored body alone when run in the tree, even after the editor opens and saves" do
    with_test_dir do |dir|
      settings_was = ENV["BURL_UI_SETTINGS"]?
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          app.km_open_note!
          before = app.km_stored_body
          buffer = app.km_buffer
          before.should eq "first line of the note\nsecond line\n"
          {"editor-delete-backward", "editor-delete-forward", "editor-select-next",
           "editor-undo", "editor-redo"}.each { |step| app.km_step(step) }
          app.km_mode.should eq Burl::UI::App::Mode::Tree
          app.km_buffer.should eq buffer
          app.km_step("edit-body")
          app.km_step("save")
          app.km_stored_body.should eq before
        end
      ensure
        settings_was ? (ENV["BURL_UI_SETTINGS"] = settings_was) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end

  # The control: in the editor, the same verb does edit and save.
  it "edit the body when run in the editor" do
    with_test_dir do |dir|
      settings_was = ENV["BURL_UI_SETTINGS"]?
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          app.km_open_note!
          app.km_step("edit-body")
          app.km_step("editor-delete-forward")
          app.km_step("save")
          app.km_stored_body.should_not eq "first line of the note\nsecond line\n"
        end
      ensure
        settings_was ? (ENV["BURL_UI_SETTINGS"] = settings_was) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

describe "plan 1501 slice 2a, the keymap's dispatch" do
  KM_INVENTORY.each do |(mode, chord, action)|
    it "in #{mode}, #{chord} fires #{action} once and nothing else" do
      logged, trace = km_press(mode, chord, action == "escape" && mode == "tree" ? :search_open : nil)
      trace.should eq [action]
      logged.should eq km_logged(action)
    end
  end

  KM_IGNORED.each do |(mode, chord, action)|
    it "in #{mode}, #{chord} still fires #{action}: the extra modifier is ignored" do
      logged, trace = km_press(mode, chord)
      trace.should eq [action]
      logged.should eq km_logged(action)
    end
  end

  # Absence controls. Accel+D, which the tree leaves unbound (the editor
  # binds it), standing in for the baseline's Ctrl+B; and
  # the tree's Escape with nothing up, which its guard keeps a no-op.
  it "in tree, accel+D fires nothing" do
    km_press("tree", "accel+D").should eq({[] of String, [] of String})
  end

  # Collapse all is Accel+Shift+M. K stays free, with and without Shift:
  # the keymap-layer specs rebind something to Accel+K, and a default row
  # there would make them about this row (keymap.cr says so beside it).
  it "in tree, accel+K and accel+shift+K fire nothing" do
    km_press("tree", "accel+K").should eq({[] of String, [] of String})
    km_press("tree", "accel+shift+K").should eq({[] of String, [] of String})
  end

  it "in tree, Escape with no state up fires nothing" do
    km_press("tree", "Escape").should eq({[] of String, [] of String})
  end

  # The reading caret has the keys: Delete and Tab do nothing, and the
  # tree's plain chain takes the row so nothing after it fires.
  it "in read, Delete, Backspace, Tab and shift+Tab reach no action" do
    {"Delete", "Backspace", "Tab", "shift+Tab"}.each do |chord|
      km_press("read", chord).should eq({[] of String, [] of String})
    end
  end

  # Accel+Shift+F in the editor matches no row, and in the tree is search.
  it "in edit, accel+shift+F fires nothing" do
    km_press("edit", "accel+shift+F").should eq({[] of String, [] of String})
  end

  # Order. An `elsif` chain fires one action a frame, its first; separate
  # `if`s fire every key that went down, in the order they are polled.
  it "in tree, the Accel chain fires only its first match (Z before Y)" do
    km_press("tree", "accel+Y+Z").should eq({["undo"], ["undo"]})
  end

  it "in tree, two arrows in one frame both act, Up before Down" do
    km_press("tree", "Down+Up").should eq({["up", "down"], ["up", "down"]})
  end

  it "in tree, the plain chain fires only its first match (Enter before F2)" do
    km_press("tree", "F2+Enter").should eq({["create-sibling"], ["create-sibling"]})
  end

  it "in edit, Alt+Left going down is nav-back and not also a caret move" do
    km_press("edit", "alt+Left").should eq({["nav-back"], ["nav-back"]})
  end

  it "in edit, the motions are independent: Left and Tab in one frame both act" do
    km_press("edit", "Tab+Left").should eq({["editor-left", "indent-lines"], ["editor-left", "indent-lines"]})
  end

  KM_EDITOR_KEYS.each do |(mode, chord, action, setup)|
    it "in #{mode}#{setup ? " (#{setup})" : ""}, #{chord} fires #{action} once and nothing else" do
      logged, trace = km_press(mode, chord, setup)
      trace.should eq [action]
      logged.should eq km_logged(action)
    end
  end

  # The visible change slice 2c1 makes, named: a question result's tint
  # lasts until the next key, and an arrow in the editor is a key now that
  # it is an action. `km_press` asserts the rule for every example; this
  # one names the case Paul will see.
  it "in edit, an arrow clears a question result's tint" do
    logged, trace = km_press("edit", "Down")
    {logged, trace}.should eq({["editor-down"], ["editor-down"]})
  end

  it "in read, Escape is taken before Enter, and nothing reaches the tree" do
    km_press("read", "Enter+Escape").should eq({["escape"], ["escape"]})
  end

  # The tree, reading and editing rows; `keymap_dialogs_spec.cr` holds the
  # dialogs' rows the same way, so between them every row is held.
  it "the keymap's tree, read and edit rows are exactly the inventory's" do
    table = Burl::UI::Keys::Keymap.default.rows.select { |row| row.mode.tree? || row.mode.read? || row.mode.edit? }.map do |row|
      {row.mode.to_s.downcase, row.chord.to_s, row.action}
    end
    listed = KM_INVENTORY + KM_EDITOR_KEYS.map { |(mode, chord, action, _setup)| {mode, chord, action} }.uniq
    expected = listed.map do |(mode, chord, action)|
      keys, held = km_chord(chord)
      {mode, Burl::UI::Keys::Chord.new(keys.first, held).to_s, action}
    end
    table.sort.should eq expected.sort
  end
end

# `Keymap#dispatch`'s block answer, on a two-row table with no App. `false`
# means "not taken": the arm goes on to the next row, even one on the same
# key, which an old `elsif` never did (burl-support's break pass on 2a).
alias KmKeys = Burl::UI::Keys

describe "Keys::Keymap#dispatch, a block answering false" do
  rows = [
    KmKeys::Binding.new(KmKeys::Chain::TreeAccel, 0, KmKeys::Chord.new(KmKeys::Key::G, KmKeys::Mods::Accel), "first"),
    KmKeys::Binding.new(KmKeys::Chain::TreeAccel, 0, KmKeys::Chord.new(KmKeys::Key::G, KmKeys::Mods::Accel), "second"),
  ]
  input = KmStubInput.new([KmKeys::Key::G], KmKeys::Mods::Accel)

  it "lets a later row on the same key fire" do
    fired = [] of String
    KmKeys::Keymap.new(rows).dispatch(KmKeys::Chain::TreeAccel, input) { |row| fired << row.action; row.action == "second" }
    fired.should eq ["first", "second"]
  end

  it "answering true ends the arm" do
    fired = [] of String
    KmKeys::Keymap.new(rows).dispatch(KmKeys::Chain::TreeAccel, input) { |row| fired << row.action; true }
    fired.should eq ["first"]
  end

  # The rows whose guard answers false in the app. Each either shares its
  # key with no later row in its arm, or is one of the two that hand the
  # key on by design, to exactly the row named here (slice 2b): three rows.
  it "a shipped row that can answer false hands its key on only by design" do
    may_decline = {
      {KmKeys::Chain::TreeEscape, "escape"},
      {KmKeys::Chain::EditorChords, "note-find"},
      {KmKeys::Chain::EditorChords, "next-action"},
      {KmKeys::Chain::EditorChords, "prev-action"},
      {KmKeys::Chain::ExportLinksKeys, "browse-links-relative"},
      {KmKeys::Chain::ExportLinksKeys, "browse-links-absolute"},
      {KmKeys::Chain::ConflictsKeys, "conflict-take-theirs"},
      {KmKeys::Chain::ConflictsKeys, "conflict-edit"},
    }
    by_design = {
      {KmKeys::Chain::FileBrowserKeys, "browse-confirm"} => "browse-open",
      {KmKeys::Chain::ContextMenuCommit, "popup-left"}   => "direct-close-context-menu",
      {KmKeys::Chain::FileBrowserCommit, "escape"}       => "direct-browse-to-import-pick",
    }
    table = KmKeys::Keymap.default.rows
    seen = [] of {KmKeys::Chain, String}
    table.each_with_index do |row, i|
      key = {row.chain, row.action}
      declines = may_decline.includes?(key) || by_design.has_key?(key) || row.chain.line_conflict_keys?
      next unless declines
      seen << key
      later = table[(i + 1)..].select { |r| r.chain == row.chain && r.arm == row.arm && r.chord.key == row.chord.key }
      later.map(&.action).uniq.should eq(by_design[key]?.try { |a| [a] } || [] of String)
    end
    # The fixture fired: every named row is in the table.
    (may_decline.to_a + by_design.keys).each { |key| seen.should contain key }
  end
end
