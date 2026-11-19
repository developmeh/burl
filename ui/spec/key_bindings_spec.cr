require "./spec_helper"
require "../src/burl_ui/*"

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

  it "lists every action of the table, in some row" do
    default = KbvKeys::Keymap.default
    listed = kbv_groups.flat_map { |group| group.rows.flat_map(&.actions).map { |action| {group.mode, action} } }
    default.rows.map { |row| {row.mode, row.action} }.uniq.each do |pair|
      listed.should contain pair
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
