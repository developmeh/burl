require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 1501 slice 3-1: your own keys over the default table (ADR-0057 §2's
# first layer), and burl-coordinator's rulings on slice 3 (2026-11-18):
# 1. a rebound row takes the default's chain, arm and trigger, with an
#    exact chord;
# 2. a clash is checked in every mode where the action has a row, through
#    each row's ignore mask, and names the action and the mode;
# 3. where typing enters text, a chord holds Accel or Alt, or is F1-F12;
# 4. Accel+Q is the table's `Everywhere` row.
# Helpers are prefixed `kl_`, since every ui spec shares one binary.

alias KlKeys = Burl::UI::Keys

private def kl_default : KlKeys::Keymap
  KlKeys::Keymap.default
end

private def kl_chord(text : String) : KlKeys::Chord
  KlKeys::ChordText.parse(text).not_nil!
end

# Every action `keymap` fires in `chain` for exactly `text` held.
private def kl_fires(keymap : KlKeys::Keymap, chain : KlKeys::Chain, text : String) : Array(String)
  keys, held = km_chord(text)
  fired = [] of String
  keymap.dispatch(chain, KmStubInput.new(keys, held)) { |row| fired << row.action; true }
  fired
end

private def kl_rows_of(keymap : KlKeys::Keymap, mode : KlKeys::Mode) : Array(KlKeys::Binding)
  keymap.rows.select { |row| row.mode == mode }
end

describe "plan 1501 slice 3-1, your own keys over the default table" do
  it "with no keys of yours, the table is the default itself" do
    default = kl_default
    KlKeys::Keymap.effective(default, {} of String => String).should be default
  end

  it "a rebound action fires on its new chord, and not on its default one" do
    keymap = KlKeys::Keymap.effective(kl_default, {"tree:accel+k" => "next-action"})
    kl_fires(keymap, KlKeys::Chain::TreeAccel, "accel+K").should eq ["next-action"]
    kl_fires(keymap, KlKeys::Chain::TreeAccel, "accel+RightBracket").should eq [] of String
    # The control: the default fires on the default chord.
    kl_fires(kl_default, KlKeys::Chain::TreeAccel, "accel+RightBracket").should eq ["next-action"]
  end

  # Ruling 1: the default row ignores Shift and Alt; yours does not.
  it "a rebound row fires only on exactly the chord pressed" do
    keymap = KlKeys::Keymap.effective(kl_default, {"tree:accel+k" => "next-action"})
    kl_fires(keymap, KlKeys::Chain::TreeAccel, "accel+shift+K").should eq [] of String
    kl_fires(keymap, KlKeys::Chain::TreeAccel, "accel+alt+K").should eq [] of String
    # The control: the default row it replaced does fire with Shift held.
    kl_fires(kl_default, KlKeys::Chain::TreeAccel, "accel+shift+RightBracket").should eq ["next-action"]
  end

  it "a rebound row takes the default's chain, arm and trigger" do
    default = kl_default
    old = default.rows.find! { |row| row.mode.tree? && row.action == "next-action" }
    keymap = KlKeys::Keymap.effective(default, {"tree:accel+k" => "next-action"})
    mine = keymap.rows.find! { |row| row.mode.tree? && row.action == "next-action" }
    {mine.chain, mine.arm, mine.trigger}.should eq({old.chain, old.arm, old.trigger})
    mine.chord.should eq KlKeys::Chord.new(KlKeys::Key::K, KlKeys::Mods::Accel)
    keymap.rows.index(mine).should eq default.rows.index(old)
  end

  it "rebinding in one mode leaves the action's keys in other modes alone" do
    default = kl_default
    keymap = KlKeys::Keymap.effective(default, {"tree:accel+k" => "next-action"})
    kl_fires(keymap, KlKeys::Chain::EditorChords, "accel+RightBracket").should eq ["next-action"]
    (KlKeys::Mode.values - [KlKeys::Mode::Tree]).each do |mode|
      kl_rows_of(keymap, mode).should eq kl_rows_of(default, mode)
    end
  end

  it "an empty action unbinds the chord in that mode" do
    keymap = KlKeys::Keymap.effective(kl_default, {"tree:accel+]" => ""})
    kl_fires(keymap, KlKeys::Chain::TreeAccel, "accel+RightBracket").should eq [] of String
    keymap.rows.any? { |row| row.mode.tree? && row.action == "next-action" }.should be_false
    kl_fires(keymap, KlKeys::Chain::TreeAccel, "accel+LeftBracket").should eq ["prev-action"]
  end

  # A hand-edited row can claim a chord another action holds: the layer
  # wins over the default (ADR-0057 §2), and the other action loses it.
  it "a chord you bind takes it from the default action that had it" do
    keymap = KlKeys::Keymap.effective(kl_default, {"tree:accel+g" => "next-action"})
    kl_fires(keymap, KlKeys::Chain::TreeAccel, "accel+G").should eq ["next-action"]
    keymap.rows.any? { |row| row.mode.tree? && row.action == "find" }.should be_false
  end

  it "putting the default back is removing the row" do
    default = kl_default
    KlKeys::Keymap.effective(default, {"tree:accel+k" => "next-action"}).rows.should_not eq default.rows
    KlKeys::Keymap.effective(default, {} of String => String).rows.should eq default.rows
  end

  # An action with default rows in more than one chain of a mode gets one
  # row of yours in each, so it still works in every state of the mode.
  it "an action in several chains of one mode is rebound in each" do
    default = kl_default
    groups = default.rows.group_by { |row| {row.mode, row.action} }
    pair, rows = groups.find! { |_key, group| group.map(&.chain).uniq.size > 1 && group.none? { |row| row.action.starts_with?("direct-") } }
    mode, action = pair
    free = KlKeys::ChordText.parse("accel+alt+f12").not_nil!
    keymap = KlKeys::Keymap.effective(default, {KlKeys::Layer.key(mode, free) => action})
    mine = keymap.rows.select { |row| row.mode == mode && row.action == action }
    mine.map(&.chain).sort.should eq rows.map(&.chain).uniq.sort
    mine.all? { |row| row.chord == free }.should be_true
  end

  it "ignores a row it cannot use, and keeps the rest" do
    rows = {
      "nomode:accel+k" => "next-action", # unknown mode
      "tree:ctrl+k"    => "next-action", # not the normal form
      "tree:accel+p"   => "no-such-action",
      "tree:accel+y"   => "editor-undo", # no default row in this mode
      "edit:k"         => "save",        # a plain letter where typing enters text
      "edit:shift+k"   => "save",        # Shift and a letter types a capital
      "tree:accel+k"   => "next-action", # the one usable row
    }
    entries = KlKeys::Layer.entries(rows, kl_default)
    entries.map { |entry| KlKeys::Layer.key(entry.mode, entry.chord) }.should eq ["tree:accel+k"]
  end

  # Ruling 3, ADR-0057 §1.
  it "where typing enters text, a chord holds Accel or Alt, or is a function key" do
    edit = KlKeys::Mode::Edit
    {"k", "shift+k", "enter", "space"}.each do |text|
      KlKeys::Layer.allowed?(edit, kl_chord(text)).should be_false
    end
    {"accel+k", "alt+k", "f5", "shift+f5"}.each do |text|
      KlKeys::Layer.allowed?(edit, kl_chord(text)).should be_true
    end
    # The control: the tree takes no typing, so a plain letter is allowed.
    KlKeys::Layer.allowed?(KlKeys::Mode::Tree, kl_chord("k")).should be_true
  end

  # Typing goes on into the body under the link picker and the recipe
  # completer, and their chains end the frame first, so a plain key bound
  # there would eat the character (burl-support2's F1 on slice 3-1).
  it "counts the link picker, the recipe completer and the shader editor as typing" do
    default = kl_default
    {KlKeys::Mode::LinkPicker, KlKeys::Mode::RecipeComplete, KlKeys::Mode::ShaderEdit}.each do |mode|
      action = default.rows.find! { |row| row.mode == mode }.action
      name = KlKeys::Layer.mode_name(mode)
      KlKeys::Layer.entries({"#{name}:j" => action}, default).should be_empty
      # The control: the same action on Alt+J is used.
      KlKeys::Layer.entries({"#{name}:alt+j" => action}, default).size.should eq 1
    end
  end

  # Everywhere's chain is asked first and ends the frame, so a row of
  # yours on a chord it takes could never fire (burl-support2's note).
  it "ignores a row on a chord Everywhere takes, until you move that key" do
    default = kl_default
    KlKeys::Layer.entries({"tree:accel+q" => "next-action"}, default).should be_empty
    moved = {"tree:accel+q" => "next-action", "everywhere:accel+alt+f12" => "quit"}
    KlKeys::Layer.entries(moved, default).map { |entry| KlKeys::Layer.key(entry.mode, entry.chord) }
      .should eq ["everywhere:accel+alt+f12", "tree:accel+q"]
  end
end

describe "plan 1501 slice 3-1, a clash is refused by name" do
  it "names the action and the mode already using the chord" do
    row = kl_default.clash("next-action", kl_chord("accel+g")).not_nil!
    {row.action, row.mode}.should eq({"find", KlKeys::Mode::Tree})
  end

  # The tree's Up ignores Accel, so Accel+Up is already Up there; the row
  # is the first in table order that fires on the chord.
  it "sees through a row's ignore mask" do
    row = kl_default.clash("next-action", kl_chord("accel+up")).not_nil!
    {row.action, row.mode}.should eq({"up", KlKeys::Mode::Tree})
    row.chord.mods.should eq KlKeys::Mods::None
  end

  it "answers nil for a chord free in every mode the action works in" do
    kl_default.clash("next-action", kl_chord("accel+k")).should be_nil
  end

  it "checks only the modes where the action has a row" do
    # Accel+G is Find in the tree, where next-action works, but the
    # dialogs' Accel+G (`escape`) is in no mode next-action works in.
    kl_default.clash("next-action", kl_chord("accel+g")).not_nil!.mode.tree?.should be_true
    kl_default.clash("prev-action", kl_chord("alt+f12")).should be_nil
  end

  it "checks Everywhere's keys from every mode, and an Everywhere action against every mode" do
    row = kl_default.clash("next-action", kl_chord("accel+q")).not_nil!
    {row.action, row.mode}.should eq({"quit", KlKeys::Mode::Everywhere})
    row = kl_default.clash("quit", kl_chord("accel+g")).not_nil!
    row.action.should_not eq "quit"
  end

  it "does not count the action's own rows as a clash" do
    kl_default.clash("next-action", kl_chord("accel+]")).should be_nil
  end
end

describe "plan 1501 slice 3-1, Accel+Q in the table" do
  it "fires quit on Accel+Q, with Shift or Alt held too, and not on Q alone" do
    chain = KlKeys::Chain::Everywhere
    kl_fires(kl_default, chain, "accel+Q").should eq ["quit"]
    kl_fires(kl_default, chain, "accel+shift+Q").should eq ["quit"]
    kl_fires(kl_default, chain, "accel+alt+Q").should eq ["quit"]
    kl_fires(kl_default, chain, "Q").should eq [] of String
  end
end

class Burl::UI::App
  def kl_quit_requested? : Bool
    @quit_requested
  end

  def kl_everywhere_frame(input : Keys::KeyInput) : Array(String)
    @key_input = input
    trace = @key_trace = [] of String
    update_after_layout
    @key_input = nil
    @key_trace = nil
    trace
  end
end

# An App whose settings.json holds `overrides`, as a person's would.
private def kl_with_app(overrides : Hash(String, String)?, & : Burl::UI::App ->) : Nil
  settings_was = ENV["BURL_UI_SETTINGS"]?
  home_was = ENV["HOME"]?
  with_test_dir do |dir|
    path = File.join(dir, "settings.json")
    File.write(path, overrides ? {"key_overrides" => overrides}.to_json : "{}")
    ENV["BURL_UI_SETTINGS"] = path
    ENV["HOME"] = dir
    begin
      with_test_db do |db|
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
      end
    ensure
      settings_was ? (ENV["BURL_UI_SETTINGS"] = settings_was) : ENV.delete("BURL_UI_SETTINGS")
      home_was ? (ENV["HOME"] = home_was) : ENV.delete("HOME")
    end
  end
end

describe "plan 1501 slice 3-1, the app reads your keys" do
  it "quits on Accel+Q with no keys of yours" do
    kl_with_app(nil) do |app|
      keys, held = km_chord("accel+Q")
      app.kl_everywhere_frame(KmStubInput.new(keys, held)).should eq ["quit"]
      app.kl_quit_requested?.should be_true
    end
  end

  it "quits on the chord your settings.json gives quit, and not on Accel+Q" do
    kl_with_app({"everywhere:accel+alt+f12" => "quit"}) do |app|
      keys, held = km_chord("accel+Q")
      app.kl_everywhere_frame(KmStubInput.new(keys, held)).should eq [] of String
      app.kl_quit_requested?.should be_false
      keys, held = km_chord("accel+alt+F12")
      app.kl_everywhere_frame(KmStubInput.new(keys, held)).should eq ["quit"]
      app.kl_quit_requested?.should be_true
    end
  end
end
