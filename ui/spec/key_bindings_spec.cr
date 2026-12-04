require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 1501 slice 3-2: what the key bindings view lists, against frames
# KB2, KB3 and KB8 on note 1520. Helpers are prefixed `kbv_`.

alias KbvKeys = Burl::UI::Keys
alias KbvView = Burl::UI::KeyBindings

private def kbv_groups(overrides = {} of String => String) : Array(KbvView::Group)
  default = KbvKeys::Keymap.default
  KbvView.groups(KbvKeys::Keymap.effective(default, overrides), default, overrides)
end

private def kbv_row(groups : Array(KbvView::Group), mode : KbvKeys::Mode, label : String) : KbvView::Row
  groups.find!(&.mode.==(mode)).rows.find! { |row| row.label == label }
end

describe Burl::UI::KeyBindings do
  # KB2: Everywhere, then Reading: the tree, at the top.
  it "groups by mode, Everywhere first, then the tree" do
    groups = kbv_groups
    groups[0, 2].map(&.title).should eq ["Everywhere", "Reading: the tree"]
    kbv_row(groups, KbvKeys::Mode::Everywhere, "Quit").chips.map(&.text).should eq ["#{Burl::UI::ACCEL}+Q"]
  end

  it "puts actions that share a label on one row, with each key a chip" do
    row = kbv_row(kbv_groups, KbvKeys::Mode::Tree, "Move the selection")
    row.chips.map(&.text).should eq ["Up", "Down"]
    row.actions.should eq ["up", "down"]
    kbv_row(kbv_groups, KbvKeys::Mode::Tree, "Search every note").chips.map(&.text)
      .should eq ["#{Burl::UI::ACCEL}+Shift+F"]
  end

  it "lists every action of the table, in some row, except a hidden one" do
    default = KbvKeys::Keymap.default
    listed = kbv_groups.flat_map { |group| group.rows.flat_map(&.actions).map { |action| {group.mode, action} } }
    default.rows.map { |row| {row.mode, row.action} }.uniq.each do |pair|
      next if KbvView.hidden?(pair[1])
      listed.should contain pair
    end
  end

  # Plan 2052 S1: while `TasksFeature` is off, the view has no row for
  # opening the task list, though Ctrl/Cmd+T stays bound to `tasks`.
  it "leaves out the tasks action while the Tasks view is off, and lists it when forced on" do
    default = KbvKeys::Keymap.default
    default.rows.any?(&.action.==("tasks")).should be_true
    kbv_groups.flat_map(&.rows).flat_map(&.actions).should_not contain "tasks"
    Burl::UI::TasksFeature.force!
    begin
      kbv_groups.flat_map(&.rows).flat_map(&.actions).should contain "tasks"
    ensure
      Burl::UI::TasksFeature.unforce!
    end
  end

  it "says default, and yours for a row you changed" do
    kbv_row(kbv_groups, KbvKeys::Mode::Tree, "Next open question or task").from.should eq "default"
    row = kbv_row(kbv_groups({"tree:accel+k" => "next-action"}), KbvKeys::Mode::Tree, "Next open question or task")
    {row.from, row.chips.map(&.text)}.should eq({"yours", ["#{Burl::UI::ACCEL}+K"]})
  end

  # Binding one action onto another's default key takes that key from it
  # (`Keymap.replaced?`); the row that lost it says so (burl-support2's F1).
  it "marks a row whose key another of yours took as yours" do
    row = kbv_row(kbv_groups({"tree:accel+g" => "next-action"}), KbvKeys::Mode::Tree, "Go to a note by title or number")
    {row.from, row.chips}.should eq({"yours", [] of KbvView::Chip})
    # The control: with no keys of yours it is the default.
    kbv_row(kbv_groups, KbvKeys::Mode::Tree, "Go to a note by title or number").from.should eq "default"
  end

  # A key of yours is yours in its own mode only. Unbinding Up in the
  # tree leaves the note's "Move the caret", which also fires on Up,
  # at its default.
  it "marks only the mode your key is in as yours" do
    groups = kbv_groups({"tree:up" => ""})
    kbv_row(groups, KbvKeys::Mode::Tree, "Move the selection").from.should eq "yours"
    others = groups.reject(&.mode.tree?).flat_map(&.rows)
    others.find!(&.actions.includes?("read-up")).from.should eq "default"
    others.map(&.from).uniq.should eq ["default"]
  end

  # A row whose keys you unbound stays listed, with no keys, so it can
  # be bound again.
  it "keeps a row you unbound, with no keys, as yours" do
    row = kbv_row(kbv_groups({"tree:accel+]" => ""}), KbvKeys::Mode::Tree, "Next open question or task")
    {row.from, row.chips}.should eq({"yours", [] of KbvView::Chip})
  end

  # KB3: "find" matches labels across modes; the tree's three come first.
  it "filters by words in the label and the key, across modes" do
    found = KbvView.filter(kbv_groups, "find", KbvView::Category::All)
    found.first.title.should eq "Reading: the tree"
    found.first.rows.map(&.label).should eq ["Find in the note", "Go to a note by title or number", "Search every note"]
    found.map(&.title).should contain "Editing"
    KbvView.filter(kbv_groups, "shift+f", KbvView::Category::All).first.rows.map(&.label).should eq ["Search every note"]
  end

  it "narrows to a category, keeping Everywhere in each" do
    reading = KbvView.filter(kbv_groups, "", KbvView::Category::Reading).map(&.title)
    reading.should eq ["Everywhere", "Reading: the tree", "Reading: the note"]
    KbvView.filter(kbv_groups, "", KbvView::Category::Editing).map(&.title).should_not contain "Reading: the tree"
  end

  # KB8.
  it "answers nothing for a filter that matches nothing" do
    KbvView.filter(kbv_groups, "zzz", KbvView::Category::All).should be_empty
  end

  it "writes a chord with the platform's Accel, then Alt, Shift and the key" do
    chord = KbvKeys::Chord.new(KbvKeys::Key::F, KbvKeys::Mods::Accel | KbvKeys::Mods::Shift)
    KbvView.chord_text(chord).should eq "#{Burl::UI::ACCEL}+Shift+F"
    KbvView.chord_text(KbvKeys::Chord.new(KbvKeys::Key::Up, KbvKeys::Mods::Alt)).should eq "Alt+Up"
    KbvView.chord_text(KbvKeys::Chord.new(KbvKeys::Key::RightBracket, KbvKeys::Mods::Accel)).should eq "#{Burl::UI::ACCEL}+]"
  end
end

class Burl::UI::App
  def kbv_state : {Burl::UI::App::Mode, String, Burl::UI::KeyBindings::Category, Int32}
    {@mode, @kb_filter.text, @kb_category, @kb_selected}
  end

  def kbv_run(action : String) : Nil
    @actions[action].call
  end

  def kbv_type(text : String) : Nil
    text.each_char { |c| type_char(c) }
  end
end

private def kbv_with_app(& : Burl::UI::App ->) : Nil
  settings_was = ENV["BURL_UI_SETTINGS"]?
  home_was = ENV["HOME"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["HOME"] = dir
    begin
      with_test_db { |db| yield Burl::UI::App.new(Burl::Notes.new(db.db), db) }
    ensure
      settings_was ? (ENV["BURL_UI_SETTINGS"] = settings_was) : ENV.delete("BURL_UI_SETTINGS")
      home_was ? (ENV["HOME"] = home_was) : ENV.delete("HOME")
    end
  end
end

describe "plan 1501 slice 3-2, the key bindings view in the app" do
  it "opens from Settings, empty, on the first row and All" do
    kbv_with_app do |app|
      app.kbv_run("settings")
      app.kbv_run("key-bindings")
      app.kbv_state.should eq({Burl::UI::App::Mode::KeyBindings, "", KbvView::Category::All, 0})
    end
  end

  it "moves the selection by rows, and stops at the first" do
    kbv_with_app do |app|
      app.kbv_run("key-bindings")
      2.times { app.kbv_run("key-bindings-down") }
      app.kbv_state[3].should eq 2
      5.times { app.kbv_run("key-bindings-up") }
      app.kbv_state[3].should eq 0
    end
  end

  it "filters as you type, and Tab steps the chips round" do
    kbv_with_app do |app|
      app.kbv_run("key-bindings")
      app.kbv_run("key-bindings-down")
      app.kbv_type("find")
      # Typing starts the list over, at its first match.
      {app.kbv_state[1], app.kbv_state[3]}.should eq({"find", 0})
      app.kbv_run("key-bindings-next-chip")
      app.kbv_state[2].should eq KbvView::Category::Reading
      app.kbv_run("key-bindings-prev-chip")
      app.kbv_run("key-bindings-prev-chip")
      app.kbv_state[2].should eq KbvView::Category::Dialogs
    end
  end

  it "closes on escape" do
    kbv_with_app do |app|
      app.kbv_run("key-bindings")
      app.kbv_run("escape")
      app.kbv_state[0].should eq Burl::UI::App::Mode::Tree
    end
  end
end

# Plan 1501 slice 3-3, changing a key (KB4 to KB6), under burl-coordinator's
# rulings of 2026-11-19: a change applies in every mode where the action
# has the old key and keeps its other keys; Delete puts every key of yours
# for the action back; accepting says what else stops.
private def kbv_chord(text : String) : KbvKeys::Chord
  KbvKeys::ChordText.parse(text).not_nil!
end

private def kbv_fires(overrides : Hash(String, String), chain : KbvKeys::Chain, text : String) : Array(String)
  keymap = KbvKeys::Keymap.effective(KbvKeys::Keymap.default, overrides)
  keys, held = km_chord(text)
  fired = [] of String
  keymap.dispatch(chain, KmStubInput.new(keys, held)) { |row| fired << row.action; true }
  fired
end

describe "plan 1501 slice 3-3, changing a key" do
  # The wording pass: no row falls back to a name made from its action,
  # and no group to one made from its mode. A new row needs a label here.
  it "labels every action in the table, and titles every mode" do
    table = KbvKeys::Keymap.default
    (table.rows.map(&.action).uniq - KbvView::LABELS.keys).should eq [] of String
    (table.rows.map(&.mode).uniq - KbvView::TITLES.keys).should eq [] of KbvKeys::Mode
  end

  default = KbvKeys::Keymap.default
  none = {} of String => String

  it "moves a key in every mode where the action has it, and says where" do
    out = KbvView.change(none, default, "next-action", kbv_chord("accel+]"), kbv_chord("accel+k"))
    stored = out.overrides.not_nil!
    stored.should eq({"tree:accel+k" => "next-action", "edit:accel+k" => "next-action"})
    out.message.should start_with "#{Burl::UI::ACCEL}+K is free in Reading: the tree and Editing, so it was accepted."
    kbv_fires(stored, KbvKeys::Chain::TreeAccel, "accel+K").should eq ["next-action"]
    kbv_fires(stored, KbvKeys::Chain::EditorChords, "accel+K").should eq ["next-action"]
    kbv_fires(stored, KbvKeys::Chain::TreeAccel, "accel+RightBracket").should eq [] of String
  end

  # KB5.
  it "refuses a key in use where the action works, naming the action and the mode" do
    out = KbvView.change(none, default, "next-action", kbv_chord("accel+]"), kbv_chord("accel+g"))
    out.accepted?.should be_false
    out.message.should eq "#{Burl::UI::ACCEL}+G is already 'Go to a note by title or number' in Reading: the tree. " \
                          "Choose another key, or change that one first."
  end

  # ADR-0057 §1: next-action works in the editor, where K types a k.
  it "refuses a plain key where typing enters text" do
    out = KbvView.change(none, default, "next-action", kbv_chord("accel+]"), kbv_chord("k"))
    {out.accepted?, out.message}.should eq({false, "K types text in Editing. Any key with #{Burl::UI::ACCEL} or Alt, or a function key."})
  end

  it "keeps the action's other keys, written as yours" do
    out = KbvView.change(none, default, "delete", kbv_chord("backspace"), kbv_chord("alt+d"))
    stored = out.overrides.not_nil!
    stored.should eq({"tree:delete" => "delete", "tree:alt+d" => "delete"})
    kbv_fires(stored, KbvKeys::Chain::TreePlain, "Delete").should eq ["delete"]
    kbv_fires(stored, KbvKeys::Chain::TreePlain, "alt+D").should eq ["delete"]
    kbv_fires(stored, KbvKeys::Chain::TreePlain, "Backspace").should eq [] of String
  end

  # Ruling 3: the tree's Up also moved with Accel or Shift held.
  it "says what else stops when the old key fired with more held" do
    row = default.rows.find! { |r| r.mode.tree? && r.action == "up" }
    row.chord.ignore.should_not eq KbvKeys::Mods::None
    out = KbvView.change(none, default, "up", kbv_chord("up"), kbv_chord("alt+k"))
    out.message.should end_with "Also stops #{Burl::UI::ACCEL}+Up, Shift+Up, which did the same."
  end

  # Changing a key that is already yours replaces it (burl-support2's F1).
  it "replaces a key of yours, rather than adding beside it" do
    first = KbvView.change(none, default, "next-action", kbv_chord("accel+]"), kbv_chord("accel+k")).overrides.not_nil!
    second = KbvView.change(first, default, "next-action", kbv_chord("accel+k"), kbv_chord("accel+alt+f12")).overrides.not_nil!
    second.should eq({"tree:accel+alt+f12" => "next-action", "edit:accel+alt+f12" => "next-action"})
    kbv_fires(second, KbvKeys::Chain::TreeAccel, "accel+K").should eq [] of String
  end

  it "puts every key of yours for the action back" do
    moved = KbvView.change(none, default, "next-action", kbv_chord("accel+]"), kbv_chord("accel+k")).overrides.not_nil!
    KbvView.restore(moved, default, "next-action").should eq none
    unbound = {"tree:accel+]" => ""}
    KbvView.restore(unbound, default, "next-action").should eq none
  end

  # A key another action of yours took stays taken until that one is put back.
  it "leaves a key another action took" do
    took = {"tree:accel+g" => "next-action"}
    KbvView.restore(took, default, "find").should eq took
    KbvView.restore(took, default, "next-action").should eq none
  end
end

class Burl::UI::App
  def kbv_change_state : {Bool, String?, Hash(String, String)?}
    {!@kb_capture.nil?, @kb_message, @settings.key_overrides}
  end

  def kbv_fires(chain : Keys::Chain, text : String) : Array(String)
    keys, held = km_chord(text)
    fired = [] of String
    @keymap.dispatch(chain, KmStubInput.new(keys, held)) { |row| fired << row.action; true }
    fired
  end

  def kbv_frame(text : String) : Nil
    keys, held = km_chord(text)
    @key_input = KmStubInput.new(keys, held)
    update_key_bindings
    @key_input = nil
  end

  def kbv_settings_on_disk : String
    File.read(ENV["BURL_UI_SETTINGS"])
  end
end

describe "plan 1501 slice 3-3, changing a key in the app" do
  it "waits for a press, refuses a key in use, and keeps waiting" do
    kbv_with_app do |app|
      app.kbv_run("key-bindings")
      app.kbv_type("next open")
      app.kbv_run("key-bindings-change")
      app.kbv_change_state[0].should be_true
      app.kb_scripted_press("accel+g")
      waiting, message, stored = app.kbv_change_state
      {waiting, stored}.should eq({true, nil})
      message.not_nil!.should contain "is already 'Go to a note by title or number' in Reading: the tree"
    end
  end

  it "stores an accepted key as yours, on disk, and the keys answer to it" do
    kbv_with_app do |app|
      app.kbv_run("key-bindings")
      app.kbv_type("next open")
      app.kbv_run("key-bindings-change")
      app.kb_scripted_press("accel+k")
      waiting, message, stored = app.kbv_change_state
      {waiting, stored}.should eq({false, {"tree:accel+k" => "next-action", "edit:accel+k" => "next-action"}})
      message.not_nil!.should contain "so it was accepted"
      app.kbv_settings_on_disk.should contain %("tree:accel+k":"next-action")
      app.kbv_fires(Burl::UI::Keys::Chain::TreeAccel, "accel+K").should eq ["next-action"]
      app.kbv_fires(Burl::UI::Keys::Chain::TreeAccel, "accel+RightBracket").should eq [] of String
      # Delete puts the defaults back, on disk and in the keys.
      app.kbv_run("key-bindings-default")
      app.kbv_change_state[2].should be_nil
      app.kbv_fires(Burl::UI::Keys::Chain::TreeAccel, "accel+RightBracket").should eq ["next-action"]
    end
  end

  # Escape while a key waits cancels the wait, not the view.
  it "cancels a waiting key on Escape and stays open" do
    kbv_with_app do |app|
      app.kbv_run("key-bindings")
      app.kbv_run("key-bindings-change")
      app.kbv_frame("Escape")
      app.kbv_change_state[0].should be_false
      app.kbv_state[0].should eq Burl::UI::App::Mode::KeyBindings
    end
  end

  # Delete is the filter's own while it holds text.
  it "leaves Delete to the filter while it holds text" do
    kbv_with_app do |app|
      app.kbv_run("key-bindings")
      app.kbv_type("ab")
      app.kbv_frame("Home")
      app.kbv_frame("Delete")
      app.kbv_state[1].should eq "b"
    end
  end
end

class Burl::UI::App
  def kbv_set_overrides(overrides : Hash(String, String)) : Nil
    @settings.key_overrides = overrides
    rebuild_keymap!
  end
end

describe "plan 1501 slice 3-3, a keyless row of several actions" do
  # Nothing says which of up and down a new key would be for.
  it "refuses to change it, and says how to get its keys back" do
    kbv_with_app do |app|
      app.kbv_set_overrides({"tree:up" => "", "tree:down" => ""})
      app.kbv_run("key-bindings")
      app.kbv_run("key-bindings-down")
      app.kbv_run("key-bindings-change")
      waiting, message, _stored = app.kbv_change_state
      waiting.should be_false
      message.should eq "Move the selection has no keys to pick from. Put its defaults back (Delete) first."
    end
  end
end
