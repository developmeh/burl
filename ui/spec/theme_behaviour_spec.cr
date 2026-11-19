require "./spec_helper"
require "../src/burl_ui/theme"
require "../src/burl_ui/settings"

# Plan 285, SLICE TREEBAR (b): the three scrollbar auto-hide fields a theme
# carries (Paul, 2026-11-18: "a field of the theme itself, so each theme
# carries it"). Defaults are his words: tree and CONTEXT hide, notes always.
describe Burl::UI::Theme::Behaviour do
  it "defaults to the nav tree and CONTEXT hiding, the note pane always showing" do
    b = Burl::UI::Theme::Behaviour.default
    {b.autohide_tree, b.autohide_context, b.autohide_notes}.should eq({true, true, false})
  end

  it "is the default on every shipped theme" do
    Burl::UI::Theme::ALL.each { |t| t.behaviour.should eq Burl::UI::Theme::Behaviour.default }
  end

  it "stores only what differs from the base, and nothing when nothing does" do
    base = Burl::UI::Theme::Behaviour.default
    base.stored_against(base).should be_nil
    base.with_field("autohide_notes", true).stored_against(base).should eq({"autohide_notes" => true})
  end

  it "lays a stored hash over the base field by field, ignoring unknown names" do
    base = Burl::UI::Theme::Behaviour.default
    got = Burl::UI::Theme::Behaviour.restore({"autohide_tree" => false, "bogus" => true}, base)
    {got.autohide_tree, got.autohide_context, got.autohide_notes}.should eq({false, true, false})
  end

  it "reaches the restored custom theme, and a colour-only custom theme keeps the parent's" do
    parent = Burl::UI::Theme::ONE_LIGHT
    hexes = parent.slots.map(&.to_hex)
    plain = Burl::UI::Theme.restore(parent.id, hexes, nil)
    plain.behaviour.should eq Burl::UI::Theme::Behaviour.default
    flipped = Burl::UI::Theme.restore(parent.id, hexes, nil, nil, {"autohide_context" => false})
    flipped.behaviour.autohide_context.should be_false
    flipped.behaviour.autohide_tree.should be_true
  end

  it "survives a colour edit: deriving and with_slot keep it" do
    theme = Burl::UI::Theme.derive(Burl::UI::Theme::BURL, behaviour: Burl::UI::Theme::Behaviour.new(false, false, true))
    theme.with_slot(3, Burl::UI::Theme::RGB.hex("#123456")).behaviour.should eq theme.behaviour
  end

  it "round-trips through settings.json" do
    s = Burl::UI::Settings.new
    s.set_custom_theme!(Burl::UI::Theme::BURL.slots.map(&.to_hex), "burl", nil, nil, {"autohide_notes" => true})
    back = Burl::UI::Settings.from_json(s.to_json)
    back.custom_theme_behaviour.should eq({"autohide_notes" => true})
  end
end
