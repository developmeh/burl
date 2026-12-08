require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent: `App` is
# reopened by sixty files.
require "../src/burl_ui/*"

# Every kit panel `App#open_kit_panel` can answer with, checked against
# the promise list (#571, the support seat on d6f5be84).
#
# region-drawn-check's rule 5 finds a covering panel in a frame as a
# `panel.<name>` region drawn with its `panel.<name>.border` ring, so a
# panel that declared a region and drew no ring would be invisible to it
# -- and the refusal of a corpus with NO panel cannot catch ONE slipping
# out. The ring is recorded by each panel's own drawer, which needs a
# window, so this asserts the promise instead: every panel that declares
# a region promises its ring, and region-drawn-check's rule 2 fails a
# promised name no frame draws. Between the two, a region-declaring
# panel whose ring is not drawn fails somewhere.
#
# Label-only panels (the icon picker, the five popup menus) promise
# nothing, which is `regions.cr`'s refusal of the menus, asserted.
class Burl::UI::App
  def spec_kit_panel_for(mode : Mode) : RaylibCompose::Panel?
    @mode = mode
    open_kit_panel
  end
end

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def kit_panels_by_mode : Hash(Burl::UI::App::Mode, RaylibCompose::Panel)
  found = {} of Burl::UI::App::Mode => RaylibCompose::Panel
  with_app do |app|
    Burl::UI::App::Mode.values.each do |mode|
      if panel = app.spec_kit_panel_for(mode)
        found[mode] = panel
      end
    end
  end
  found
end

describe "the kit's panel declarations (#571)" do
  panels = kit_panels_by_mode
  promised = Burl::UI::Regions::PROMISED

  it "answers for exactly the modes with an overlay" do
    panels.keys.map(&.to_s).sort.should eq %w[
      Bell Composition Conflicts ContextMenu DecorateBind FileBrowser FileMenu HeldForks Help IconPicker Identity ImportPick
      KeyBindings MergeEditor MergePreview Notices Proposals PumlView SectionMenu Serve Settings
      ShaderEdit SpellMenu SvgOffer ThemeEditor Tracing ViewMenu
    ]
  end

  it "has every region-declaring panel promise its name, in the panel namespace, and its ring" do
    declaring = panels.values.select(&.region?)
    declaring.map(&.name).sort.should eq %w[
      panel.bell panel.bind panel.composition panel.conflicts panel.file_browser panel.held_forks panel.help panel.identity panel.import_pick
      panel.key_bindings panel.merge_editor panel.merge_preview panel.notices panel.proposals panel.puml_view panel.serve
      panel.settings panel.shader_editor panel.svg_offer panel.theme_editor panel.tracing
    ]
    declaring.each do |panel|
      panel.name.should start_with "panel."
      promised.should contain panel.name
      promised.should contain "#{panel.name}.border"
    end
  end

  it "has every label-only panel promise nothing, outside the panel namespace" do
    labels = panels.values.reject(&.region?)
    labels.map(&.name).sort.should eq %w[context_menu file_menu icon_picker section_menu spell_menu view_menu]
    labels.each do |panel|
      panel.name.should_not start_with "panel."
      promised.should_not contain panel.name
      promised.should_not contain "#{panel.name}.border"
    end
  end
end

class Burl::UI::App
  def spec_mode_answer_for(mode : Mode) : RaylibCompose::Panel | Burl::UI::HostMode
    @mode = mode
    mode_answer
  end
end

# The one registry (#571 slice 5): every mode answers exactly one of a
# kit panel or a `HostMode`, and the panels are exactly the modes
# `#open_kit_panel` projects out. The compiler refuses a mode with no arm
# at all; this pins which side each is on.
describe "App#mode_answer (#571 slice 5)" do
  # Nine since plan 185 S2d's `EditRemark`: a remark is typed inline in
  # its card, inside the body's edit view, and covers nothing. Eleven
  # since plan 2052 S2's `LineConflict`: the conflict card is drawn
  # inline in the body and covers nothing either.
  it "answers every mode, and the modes without a panel are exactly the eleven that only update" do
    host_modes = [] of String
    panel_modes = [] of String
    with_app do |app|
      Burl::UI::App::Mode.values.each do |mode|
        case app.spec_mode_answer_for(mode)
        in RaylibCompose::Panel then panel_modes << mode.to_s
        in Burl::UI::HostMode   then host_modes << mode.to_s
        end
      end
    end
    host_modes.sort.should eq %w[Decorate Dictionary EditBody EditGuidance EditRemark Find LineConflict Rename Search Tasks Tree]
    panel_modes.size.should eq Burl::UI::App::Mode.values.size - 11
    (host_modes + panel_modes).sort.should eq Burl::UI::App::Mode.values.map(&.to_s).sort
  end
end
