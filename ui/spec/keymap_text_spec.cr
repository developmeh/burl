require "./spec_helper"
require "../src/burl_ui/keymap"

# The chord a notebook's key row spells (ADR-0057 §1 and its 2026-11-18
# amendment): one normal form, `accel`, `alt`, `shift`, then the key, all
# lower case. Anything else is refused, so the row is kept and ignored.
alias KtKeys = Burl::UI::Keys

describe KtKeys::ChordText do
  it "writes and reads back every key the table names, under every modifier set" do
    seen = 0
    KtKeys::Key.each do |key|
      (0..7).each do |bits|
        chord = KtKeys::Chord.new(key, KtKeys::Mods.new(bits))
        text = KtKeys::ChordText.format(chord)
        KtKeys::ChordText.parse(text).should eq chord
        seen += 1
      end
    end
    # The fixture fired: every key, eight modifier sets each.
    seen.should eq KtKeys::Key.values.size * 8
  end

  it "spells the modifiers accel, alt, shift, in that order, then the key" do
    chord = KtKeys::Chord.new(KtKeys::Key::RightBracket, KtKeys::Mods::Accel | KtKeys::Mods::Alt | KtKeys::Mods::Shift)
    KtKeys::ChordText.format(chord).should eq "accel+alt+shift+]"
    KtKeys::ChordText.format(KtKeys::Chord.new(KtKeys::Key::J, KtKeys::Mods::Accel)).should eq "accel+j"
    KtKeys::ChordText.format(KtKeys::Chord.new(KtKeys::Key::Enter)).should eq "enter"
  end

  # `ctrl` is refused, not read as `accel`: on macOS Accel is Cmd, so the
  # same row would be two chords on two machines.
  it "refuses ctrl, cmd and super" do
    {"ctrl+j", "cmd+j", "super+j", "accel+ctrl+j"}.each do |text|
      KtKeys::ChordText.parse(text).should be_nil
    end
    # The control: the same chord in the normal form is read.
    KtKeys::ChordText.parse("accel+j").should eq KtKeys::Chord.new(KtKeys::Key::J, KtKeys::Mods::Accel)
  end

  it "refuses modifiers out of order or repeated, so one chord is one row" do
    {"shift+accel+j", "alt+accel+j", "shift+alt+j", "accel+accel+j"}.each do |text|
      KtKeys::ChordText.parse(text).should be_nil
    end
    KtKeys::ChordText.parse("accel+alt+shift+j").should_not be_nil
  end

  it "refuses upper case, empty parts and keys the table cannot name" do
    {"Accel+j", "accel+J", "ACCEL+J", "", "+", "accel+", "accel++j", "accel+notakey"}.each do |text|
      KtKeys::ChordText.parse(text).should be_nil
    end
  end

  # The UI's `Keys` is the backend's table, not a copy: every key spec that
  # names `Burl::UI::Keys` is testing `Burl::Keys`, which every program that
  # drains loads (plan 1501 slice 2m).
  it "is read by the UI under Burl::UI::Keys, which is the backend's Burl::Keys" do
    Burl::UI::Keys.should eq Burl::Keys
    Burl::UI::Keys::Keymap.default.rows.size.should eq Burl::Keys::Keymap.default.rows.size
  end
end
