require "./spec_helper"
require "../src/burl_ui/host_panel"
require "./recording_canvas"

# `HostPanel` is the kit declaration for every floating panel whose
# drawing is still `App`'s (#571 slice 3). These examples pin what the
# declaration owns -- each panel's name, which is also its overlay label,
# its two regions over the host's bounds, the icon picker's lack of any,
# and that draw and update reach the host -- so a panel whose region and
# label disagree cannot be written without one of them going red.
private class FakeHost
  include Burl::UI::HostPanel::Host

  getter log = [] of String

  def host_panel_bounds(id : Burl::UI::HostPanel::Id) : Tuple(Int32, Int32, Int32, Int32)
    {10 + id.value, 20, 300, 200}
  end

  def host_panel_draw(id : Burl::UI::HostPanel::Id) : Nil
    @log << "draw #{id}"
  end

  def host_panel_update(id : Burl::UI::HostPanel::Id) : Nil
    @log << "update #{id}"
  end
end

private VIEW  = RaylibCompose::Viewport.new(800, 430)
private INPUT = RaylibCompose::Input.new(escape_pressed: true, left_pressed: true, wheel: 1.0_f32, mouse_x: 0, mouse_y: 0)

# The names each panel had in `#layout_regions` and `#modal_overlay`
# before the declaration, which the render corpus's `.rules` assert.
private NAMES = {
  Burl::UI::HostPanel::Id::FileBrowser  => "panel.file_browser",
  Burl::UI::HostPanel::Id::IconPicker   => "icon_picker",
  Burl::UI::HostPanel::Id::Settings     => "panel.settings",
  Burl::UI::HostPanel::Id::ThemeEditor  => "panel.theme_editor",
  Burl::UI::HostPanel::Id::Conflicts    => "panel.conflicts",
  Burl::UI::HostPanel::Id::MergeEditor  => "panel.merge_editor",
  Burl::UI::HostPanel::Id::Proposals    => "panel.proposals",
  Burl::UI::HostPanel::Id::Serve        => "panel.serve",
  Burl::UI::HostPanel::Id::MergePreview => "panel.merge_preview",
  Burl::UI::HostPanel::Id::ImportPick   => "panel.import_pick",
  Burl::UI::HostPanel::Id::SvgOffer     => "panel.svg_offer",
  Burl::UI::HostPanel::Id::PumlView     => "panel.puml_view",
  Burl::UI::HostPanel::Id::HeldForks    => "panel.held_forks",
  Burl::UI::HostPanel::Id::Tracing      => "panel.tracing",
  Burl::UI::HostPanel::Id::Identity     => "panel.identity",
  Burl::UI::HostPanel::Id::FileMenu     => "file_menu",
  Burl::UI::HostPanel::Id::ContextMenu  => "context_menu",
  Burl::UI::HostPanel::Id::ViewMenu     => "view_menu",
  Burl::UI::HostPanel::Id::SectionMenu  => "section_menu",
  Burl::UI::HostPanel::Id::SpellMenu    => "spell_menu",
  Burl::UI::HostPanel::Id::Bind         => "panel.bind",
  Burl::UI::HostPanel::Id::ShaderEditor => "panel.shader_editor",
  Burl::UI::HostPanel::Id::Bell         => "panel.bell",
  Burl::UI::HostPanel::Id::Composition  => "panel.composition",
  Burl::UI::HostPanel::Id::KeyBindings  => "panel.key_bindings",
}

describe Burl::UI::HostPanel do
  it "names every panel as it was named before, and covers every id" do
    NAMES.keys.sort_by(&.value).should eq Burl::UI::HostPanel::Id.values
    NAMES.each { |id, name| Burl::UI::HostPanel.new(FakeHost.new, id).name.should eq name }
  end

  it "is placed at the host's bounds, whatever the viewport" do
    panel = Burl::UI::HostPanel.new(FakeHost.new, Burl::UI::HostPanel::Id::Settings)
    panel.placement(VIEW).should eq RaylibCompose::Rect.new(12, 20, 300, 200)
  end

  it "reports its overlay under its region name, over the bounds themselves" do
    panel = Burl::UI::HostPanel.new(FakeHost.new, Burl::UI::HostPanel::Id::Tracing)
    rect = panel.placement(VIEW)
    panel.overlay(rect).should eq({"panel.tracing", rect})
  end

  it "declares its own region and then `panel`, both grown by one, as #layout_regions did" do
    panel = Burl::UI::HostPanel.new(FakeHost.new, Burl::UI::HostPanel::Id::MergePreview)
    got = [] of {String, {Int32, Int32, Int32, Int32}}
    panel.each_region(panel.placement(VIEW)) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"panel.merge_preview", {16, 19, 302, 202}}, {"panel", {16, 19, 302, 202}}]
  end

  # ADR-0024 §10 left the picker out of the promise list, and `regions.cr`
  # refuses the five popup menus a region: each covers the frame without
  # being a region anybody can bind to. Every other panel has both.
  it "declares no region for the icon picker or a popup menu, which are overlay labels only" do
    label_only = %w[icon_picker file_menu context_menu view_menu section_menu spell_menu]
    Burl::UI::HostPanel::Id.values.each do |id|
      panel = Burl::UI::HostPanel.new(FakeHost.new, id)
      got = [] of String
      panel.each_region(panel.placement(VIEW)) { |n, _| got << n }
      if label_only.includes?(panel.name)
        got.should be_empty
      else
        got.should eq [panel.name, "panel"]
      end
      panel.overlay(panel.placement(VIEW))[0].should eq panel.name
    end
  end

  it "draws by the host's own drawer and touches no canvas" do
    host = FakeHost.new
    canvas = RecordingCanvas.new
    panel = Burl::UI::HostPanel.new(host, Burl::UI::HostPanel::Id::Serve)
    panel.draw(canvas, panel.placement(VIEW))
    host.log.should eq ["draw Serve"]
    canvas.calls.should be_empty
  end

  # The host's update dispatches its own dismissal through `@actions`, so
  # the kit is always told Stay -- even on an input that would dismiss a
  # kit-drawn panel.
  it "updates by the host's own update and never asks the kit to dismiss it" do
    host = FakeHost.new
    panel = Burl::UI::HostPanel.new(host, Burl::UI::HostPanel::Id::Conflicts)
    panel.update(INPUT, panel.placement(VIEW)).stay?.should be_true
    host.log.should eq ["update Conflicts"]
  end

  # Read off each panel's update in `App` on 2026-10-17 (plan 285, BUG
  # STRIPMENU): a panel whose update ever starts or stops closing on a
  # press outside it changes this list on purpose.
  it "says which panels close on a press outside them, and covers every id" do
    stays = [
      Burl::UI::HostPanel::Id::FileBrowser, Burl::UI::HostPanel::Id::Conflicts,
      Burl::UI::HostPanel::Id::MergeEditor, Burl::UI::HostPanel::Id::Proposals, Burl::UI::HostPanel::Id::ImportPick,
      Burl::UI::HostPanel::Id::SvgOffer,
      Burl::UI::HostPanel::Id::HeldForks,
      # Plan 186 slice 10: a press outside the shader editor must not
      # throw away an unsaved edit; Esc and Cancel close it.
      Burl::UI::HostPanel::Id::ShaderEditor,
    ]
    Burl::UI::HostPanel::Id.values.each do |id|
      Burl::UI::HostPanel.new(FakeHost.new, id).clicks_away?.should eq !stays.includes?(id)
    end
  end
end
