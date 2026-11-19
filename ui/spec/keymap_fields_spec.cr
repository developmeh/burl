require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 1501 slice 2c2: the text fields' keys, pressed through a scripted
# `KeyInput` into a real `App` with no window.
#
# - The four inline fields that open in the reading view (a table cell, a
#   question's short-answer field, a table's filter, a board's lane name)
#   share one family of actions, `inline-*`. Each row is pressed in every
#   field that answers it, and must fire exactly its action, once.
# - The dialogs' text-field router (`#update_text_field_keys` and
#   `#update_text_field_accel`), through Find's query field.
# - Search's Backspace, which takes the last chip when there is one.
#
# The expected rows are written out by hand from each method as it stood
# at `38381bbc`, before this slice; they are not read from the table.
# Helpers are prefixed `kf_`, since every ui spec shares one binary.

alias KfKeys = Burl::UI::Keys

# A stub that records every key `repeated?` is asked about. A field must
# never be asked about a key it does not poll: `KeyRepeat#repeated?`
# records the key, so asking would move the held-key repeat.
private class KfRecordingInput
  include Burl::UI::Keys::KeyInput
  getter asked = [] of Burl::UI::Keys::Key

  def initialize(@keys : Array(Burl::UI::Keys::Key), @held : Burl::UI::Keys::Mods)
  end

  def pressed?(key : Burl::UI::Keys::Key) : Bool
    @keys.includes?(key)
  end

  def repeated?(key : Burl::UI::Keys::Key) : Bool
    @asked << key
    @keys.includes?(key)
  end

  def mods : Burl::UI::Keys::Mods
    @held
  end
end

class Burl::UI::App
  # A note with a short-answer question and a small table, selected.
  def kf_open! : Nil
    body = "## B {single}\n\n- [ ] ___\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
    note = @notes.create(nil, "Fields", body)
    @tree.replace_items(@notes.all)
    @tree.select_item(note.id)
    sync_body_to_selection!
  end

  # The field opened, the way a click opens it where a windowless App can.
  # A lane name opens only from a held card, which needs a window, so its
  # editor is set directly. Answers which field has the keys.
  def kf_focus!(field : Symbol) : Symbol?
    case field
    when :cell     then focus_table_cell!(0)
    when :question then focus_question_field!(0)
    when :filter   then focus_table_filter!(0)
    when :board    then @board_naming = RaylibWidgets::TextEditor.new("lane")
    end
    inline_field
  end

  # One frame of `input` through the field's own method. The lane name's
  # method first checks for a held card, which a windowless App cannot
  # have, so its frame runs the same three chains in the method's order.
  def kf_frame(field : Symbol, input : Keys::KeyInput) : Array(String)
    @key_input = input
    trace = @key_trace = [] of String
    case field
    when :cell     then update_table_cell_keys
    when :question then update_question_field_keys
    when :filter   then update_table_filter_keys
    when :board
      if input.mods.accel?
        dispatch_inline(Keys::Chain::InlineAccel, :board)
      else
        dispatch_inline(Keys::Chain::InlineCommit, :board) || dispatch_inline(Keys::Chain::InlineMotion, :board)
      end
    end
    @key_input = nil
    @key_trace = nil
    trace
  end

  # The open cell's text, or nil when no cell is open.
  def kf_cell_text : String?
    @table_cell_editor.try &.text
  end

  def kf_mode_tree! : Nil
    @mode = Mode::Tree
  end

  # A dialog over the tree, as an open Settings puts one.
  def kf_leave_tree! : Nil
    @mode = Mode::Settings
  end

  # A named action, the way a script or a rebinding runs one.
  def kf_run(action : String) : Nil
    @actions[action].call
  end

  # The merge editor open on `text`, its caret at the end.
  def kf_merge!(text : String) : Nil
    empty = [] of RaylibWidgets::ThreeWayMerge::Span
    editor = RaylibWidgets::ThreeWayMerge.new("mine", "theirs", text, empty, empty, empty)
    lines = text.split('\n')
    editor.resolution.move_to(RaylibWidgets::TextEditor::Pos.new(lines.size - 1, lines.last.size))
    @merge_editor = editor
    @mode = Mode::MergeEditor
  end

  def kf_merge_wrap? : Bool
    !@merge_wrap.nil?
  end

  def kf_merge_text : String
    @merge_editor.not_nil!.resolution.text
  end

  # One frame of the Resolution pane's keys, at a 600-pixel panel.
  def kf_merge_frame(input : Keys::KeyInput) : Array(String)
    @key_input = input
    trace = @key_trace = [] of String
    merge_editor_keys(@merge_editor.not_nil!, 600)
    @key_input = nil
    @key_trace = nil
    trace
  end

  def kf_find! : Nil
    @actions["find"].call
  end

  def kf_find_frame(input : Keys::KeyInput) : Array(String)
    @key_input = input
    trace = @key_trace = [] of String
    update_find
    @key_input = nil
    @key_trace = nil
    trace
  end

  def kf_search!(chip : Bool) : Nil
    @actions["search"].call
    @search_focus = SEARCH_FOCUS_IN
    set_search_query!(Burl::Search::Query.new(scope: [Burl::Search::Place.new("sid")])) if chip
  end

  def kf_search_scope_size : Int32
    @search_query.scope.size
  end

  def kf_search_frame(input : Keys::KeyInput) : Array(String)
    @key_input = input
    trace = @key_trace = [] of String
    update_search
    @key_input = nil
    @key_trace = nil
    trace
  end
end

# Runs `block` on a fresh App with the fields' note open, under a test log,
# and answers the actions logged during it. `setup` runs before the log
# starts, so opening a dialog is not counted as the key's action.
private def kf_with_app(setup : Proc(Burl::UI::App, Nil)? = nil, & : Burl::UI::App -> Array(String)) : {Array(String), Array(String)}
  log_was = ENV["BURL_UI_ACTION_LOG"]?
  settings_was = ENV["BURL_UI_SETTINGS"]?
  home_was = ENV["HOME"]?
  result = {[] of String, [] of String}
  with_test_dir do |dir|
    log = File.join(dir, "actions.log")
    ENV["BURL_UI_ACTION_LOG"] = log
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["HOME"] = dir
    begin
      with_test_db do |db|
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.kf_open!
        setup.try &.call(app)
        File.write(log, "")
        trace = yield app
        result = {File.read(log).lines, trace}
      end
    ensure
      log_was ? (ENV["BURL_UI_ACTION_LOG"] = log_was) : ENV.delete("BURL_UI_ACTION_LOG")
      settings_was ? (ENV["BURL_UI_SETTINGS"] = settings_was) : ENV.delete("BURL_UI_SETTINGS")
      home_was ? (ENV["HOME"] = home_was) : ENV.delete("HOME")
    end
  end
  result
end

private def kf_press(field : Symbol, chord : String) : {Array(String), Array(String)}
  kf_with_app do |app|
    focused = app.kf_focus!(field)
    focused.should eq field
    keys, held = km_chord(chord)
    app.kf_frame(field, KmStubInput.new(keys, held))
  end
end

private INLINE_ALL = [:cell, :question, :filter, :board]

# {chord, action, the fields that answer it}. Every inline row of
# `Keys::Keymap.default` is here.
KF_INLINE = [
  {"accel+V", "inline-paste", INLINE_ALL},
  {"accel+Left", "word-left", [:cell, :question]},
  {"accel+shift+Left", "select-word-left", [:cell, :question]},
  {"accel+Right", "word-right", [:cell, :question]},
  {"accel+shift+Right", "select-word-right", [:cell, :question]},
  {"accel+Z", "direct-inline-swallow", [:question]},
  {"accel+Y", "direct-inline-swallow", [:question]},
  {"Escape", "inline-cancel", INLINE_ALL},
  {"Enter", "inline-commit", INLINE_ALL},
  {"Tab", "inline-next", [:cell]},
  {"shift+Tab", "inline-prev", [:cell]},
  {"Left", "inline-left", INLINE_ALL},
  {"shift+Left", "inline-extend-left", INLINE_ALL},
  {"Right", "inline-right", INLINE_ALL},
  {"shift+Right", "inline-extend-right", INLINE_ALL},
  {"Up", "inline-up", [:question]},
  {"shift+Up", "inline-extend-up", [:question]},
  {"Down", "inline-down", [:question]},
  {"shift+Down", "inline-extend-down", [:question]},
  {"Home", "inline-home", [:cell, :question, :filter]},
  {"shift+Home", "inline-extend-home", [:cell, :question, :filter]},
  {"End", "inline-end", [:cell, :question, :filter]},
  {"shift+End", "inline-extend-end", [:cell, :question, :filter]},
  {"Backspace", "inline-delete-backward", INLINE_ALL},
  {"Delete", "inline-delete-forward", INLINE_ALL},
]

# The text-field router's rows, pressed in Find's query field.
KF_TEXT_FIELD = [
  {"Left", "field-left"}, {"shift+Left", "field-select-left"},
  {"Right", "field-right"}, {"shift+Right", "field-select-right"},
  {"Home", "field-home"}, {"shift+Home", "field-select-home"},
  {"End", "field-end"}, {"shift+End", "field-select-end"},
  {"Backspace", "field-backspace"}, {"Delete", "field-delete"},
  {"accel+Left", "word-left"}, {"accel+shift+Left", "select-word-left"},
  {"accel+Right", "word-right"}, {"accel+shift+Right", "select-word-right"},
  {"accel+A", "field-select-all"}, {"accel+C", "copy"},
  {"accel+X", "cut"}, {"accel+V", "paste"},
]

private def kf_logged(action : String) : Array(String)
  action.starts_with?("direct-") ? [] of String : [action]
end

describe "plan 1501 slice 2c2, the inline fields' keys" do
  KF_INLINE.each do |(chord, action, fields)|
    fields.each do |field|
      it "in the #{field} field, #{chord} fires #{action} once and nothing else" do
        logged, trace = kf_press(field, chord)
        trace.should eq(action.starts_with?("direct-") ? [] of String : [action])
        logged.should eq kf_logged(action)
      end
    end
    (INLINE_ALL - fields).each do |field|
      it "in the #{field} field, #{chord} does not reach #{action}" do
        _logged, trace = kf_press(field, chord)
        trace.should_not contain action
      end
    end
  end

  # The verbs act only in the tree mode, the only mode that reads these
  # chains. A cell left open behind a dialog keeps its text when a script
  # runs `inline-delete-backward`; in the tree the same action deletes.
  it "an inline verb does nothing outside the tree mode, and acts in it" do
    kf_with_app do |app|
      app.kf_focus!(:cell)
      before = app.kf_cell_text.not_nil!
      before.should_not be_empty
      app.kf_run("inline-end")
      app.kf_leave_tree!
      app.kf_run("inline-delete-backward")
      app.kf_cell_text.should eq before
      app.kf_mode_tree!
      app.kf_run("inline-delete-backward")
      app.kf_cell_text.should eq before[0...-1]
      [] of String
    end
  end

  # A row a field does not answer is dropped before its key is read, so
  # the field never asks `KeyRepeat` about a key it never polled.
  it "never asks the key repeat about a key the lane name does not poll" do
    kf_with_app do |app|
      app.kf_focus!(:board)
      input = KfRecordingInput.new([KfKeys::Key::Up, KfKeys::Key::Home], KfKeys::Mods::None)
      trace = app.kf_frame(:board, input)
      input.asked.should_not contain KfKeys::Key::Up
      input.asked.should contain KfKeys::Key::Left
      trace
    end
  end

  # A question's Accel+Z is taken, so the note's own undo does not run.
  it "takes a question's accel+Z, so nothing else runs" do
    logged, trace = kf_press(:question, "accel+Z")
    {logged, trace}.should eq({[] of String, [] of String})
  end
end

describe "plan 1501 slice 2c2, the text-field router" do
  KF_TEXT_FIELD.each do |(chord, action)|
    it "in Find's query field, #{chord} fires #{action} once and nothing else" do
      logged, trace = kf_with_app(->(app : Burl::UI::App) { app.kf_find! }) do |app|
        keys, held = km_chord(chord)
        app.kf_find_frame(KmStubInput.new(keys, held))
      end
      trace.should eq [action]
      logged.should eq [action]
    end
  end
end

describe "plan 1501 slice 2c2, Search's Backspace" do
  it "takes the last chip when the in: field is empty and there is one" do
    logged, trace = kf_with_app(->(app : Burl::UI::App) { app.kf_search!(chip: true) }) do |app|
      app.kf_search_scope_size.should eq 1
      keys, held = km_chord("Backspace")
      ran = app.kf_search_frame(KmStubInput.new(keys, held))
      app.kf_search_scope_size.should eq 0
      ran
    end
    {logged, trace}.should eq({["search-drop-last"], ["search-drop-last"]})
  end

  it "is the field's own Backspace when there is no chip to take" do
    logged, trace = kf_with_app(->(app : Burl::UI::App) { app.kf_search!(chip: false) }) do |app|
      keys, held = km_chord("Backspace")
      app.kf_search_frame(KmStubInput.new(keys, held))
    end
    {logged, trace}.should eq({["field-backspace"], ["field-backspace"]})
  end
end

describe "plan 1501 slice 2c2, the table" do
  it "the keymap's field rows are exactly the inventory's" do
    table = KfKeys::Keymap.default.rows.select { |row| row.mode.field? || row.mode.inline? || row.chain.search_chip? }.map do |row|
      {row.chord.to_s, row.action}
    end
    listed = KF_INLINE.map { |(chord, action, _fields)| {chord, action} } +
             KF_TEXT_FIELD + [{"Backspace", "search-drop-last"}]
    expected = listed.map do |(chord, action)|
      keys, held = km_chord(chord)
      {KfKeys::Chord.new(keys.first, held).to_s, action}
    end
    table.sort.should eq expected.sort
  end
end

# The merge editor's Resolution pane (slice 2c3), written out by hand from
# `App#merge_editor_keys` at 7b5ddced: the motions polled every frame
# whatever is held (Alt ignored, Accel turning Left and Right word-wise),
# then the Accel chain.
KF_MERGE = [
  {"Left", "editor-left"}, {"shift+Left", "editor-extend-left"}, {"alt+Left", "editor-left"},
  {"accel+Left", "word-left"}, {"accel+shift+Left", "select-word-left"},
  {"Right", "editor-right"}, {"shift+Right", "editor-extend-right"}, {"alt+Right", "editor-right"},
  {"accel+Right", "word-right"}, {"accel+shift+Right", "select-word-right"},
  {"Up", "editor-up"}, {"shift+Up", "editor-extend-up"}, {"accel+Up", "editor-up"},
  {"Down", "editor-down"}, {"shift+Down", "editor-extend-down"}, {"accel+Down", "editor-down"},
  {"Home", "editor-home"}, {"shift+Home", "editor-extend-home"},
  {"End", "editor-end"}, {"shift+End", "editor-extend-end"},
  {"Enter", "newline"}, {"shift+Enter", "newline"}, {"accel+Enter", "newline"},
  {"Backspace", "editor-delete-backward"}, {"accel+Backspace", "editor-delete-backward"},
  {"Delete", "editor-delete-forward"},
  {"accel+Z", "editor-undo"}, {"accel+shift+Z", "editor-redo"},
  {"accel+Y", "editor-redo"}, {"accel+shift+Y", "editor-redo"},
  {"accel+A", "select-all"}, {"accel+shift+A", "select-all"},
  {"accel+C", "copy"}, {"accel+X", "cut"}, {"accel+V", "paste"},
]

# The rows of `Keys::Keymap.default` for the pane: the list above without
# the chords that reach a row through an ignored modifier.
KF_MERGE_ROWS = KF_MERGE.reject do |(chord, _action)|
  chord.in?("alt+Left", "alt+Right", "accel+Up", "accel+Down", "shift+Enter", "accel+Enter",
    "accel+Backspace", "accel+shift+Y", "accel+shift+A")
end

private def kf_merge_press(chord : String, text = "ab\ncd") : {Array(String), Array(String), String}
  after = ""
  logged, trace = kf_with_app do |app|
    app.kf_merge!(text)
    keys, held = km_chord(chord)
    ran = app.kf_merge_frame(KmStubInput.new(keys, held))
    after = app.kf_merge_text
    ran
  end
  {logged, trace, after}
end

describe "plan 1501 slice 2c3, the merge editor's keys" do
  KF_MERGE.each do |(chord, action)|
    it "#{chord} fires #{action} once and nothing else" do
      logged, trace, _after = kf_merge_press(chord)
      trace.should eq [action]
      logged.should eq [action]
    end
  end

  # The actions act on the pane, not the body behind it.
  it "Enter splits the resolution, Accel+Enter too" do
    kf_merge_press("Enter")[2].should eq "ab\ncd\n"
    kf_merge_press("accel+Enter")[2].should eq "ab\ncd\n"
  end

  it "Backspace and Delete edit the resolution" do
    kf_merge_press("Backspace")[2].should eq "ab\nc"
    kf_merge_press("Delete", "")[2].should eq ""
  end

  it "Accel+Z undoes a typed edit in the resolution" do
    logged, trace = kf_with_app do |app|
      app.kf_merge!("ab")
      app.kf_merge_frame(KmStubInput.new([KfKeys::Key::Backspace], KfKeys::Mods::None))
      app.kf_merge_text.should eq "a"
      ran = app.kf_merge_frame(KmStubInput.new([KfKeys::Key::Z], KfKeys::Mods::Accel))
      app.kf_merge_text.should eq "ab"
      ran
    end
    {logged, trace}.should eq({["editor-delete-backward", "editor-undo"], ["editor-undo"]})
  end

  # Left then Home: a motion moves the pane's caret, so the Backspace after
  # it deletes nothing at the start of the line.
  it "Home moves the resolution's caret" do
    kf_with_app do |app|
      app.kf_merge!("ab")
      app.kf_merge_frame(KmStubInput.new([KfKeys::Key::Home], KfKeys::Mods::None))
      app.kf_merge_frame(KmStubInput.new([KfKeys::Key::Backspace], KfKeys::Mods::None))
      app.kf_merge_text.should eq "ab"
      [] of String
    end
  end

  # Every motion is its own arm: one frame with Left and Right held runs
  # both, as the old independent `if`s did.
  it "Left and Right together each fire" do
    _logged, trace = kf_with_app do |app|
      app.kf_merge!("ab")
      app.kf_merge_frame(KmStubInput.new([KfKeys::Key::Left, KfKeys::Key::Right], KfKeys::Mods::None))
    end
    trace.should eq ["editor-left", "editor-right"]
  end

  # A frame keeps the pane's wrap width, and closing the editor forgets
  # it, so the next editor's scripted motion never runs over this one's
  # rows (burl-support2's break pass on 2c3).
  it "closing the merge editor forgets its wrap width" do
    kf_with_app do |app|
      app.kf_merge!("ab")
      app.kf_merge_wrap?.should be_false
      app.kf_merge_frame(KmStubInput.new(([] of KfKeys::Key), KfKeys::Mods::None))
      app.kf_merge_wrap?.should be_true
      app.merge_editor_cancel!
      app.kf_merge_wrap?.should be_false
      [] of String
    end
  end
  it "the keymap's merge editor rows are exactly the inventory's" do
    table = KfKeys::Keymap.default.rows.select { |row| row.chain.merge_editor_motion? || row.chain.merge_editor_chords? }.map do |row|
      {row.chord.to_s, row.action}
    end
    expected = KF_MERGE_ROWS.map do |(chord, action)|
      keys, held = km_chord(chord)
      {KfKeys::Chord.new(keys.first, held).to_s, action}
    end
    table.sort.should eq expected.sort
  end
end
