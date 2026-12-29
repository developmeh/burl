require "./spec_helper"

# Every site that draws the selection band, and every one that kept the
# old fixed SKYBLUE (plan 1857, "Decoration review, item 5d", A: "a spec
# enumerates every site that draws it").
#
# The band was `App::HIGHLIGHT`, a fixed `Raylib::SKYBLUE`, and the router
# window drew `Raylib::SKYBLUE` directly. Since 5d the band is
# `Chrome.selection`, the scheme's base02. What drew the old constant and
# is not a selection is `Chrome.accent`, still SKYBLUE: a primary button,
# the frame round an open form, the reach slider's fill, the bell's
# filled count, a hovered conflict choice, the shader icons' `accent`
# uniform. This spec reads `src/burl_ui` and fails on a file whose counts
# are not the ones below, so a new site has to say which of the two it
# is, and a SKYBLUE drawn anywhere but `chrome.cr` fails outright.

private SELECTION_SRC = File.expand_path("../src/burl_ui", __DIR__)

# Files that draw the selection band, with how many reads of
# `Chrome.selection` each has. The footer's lit chip reads it through the
# kit (`RaylibCompose::Role::Highlight`, mapped in `app_kit.cr`).
private SELECTION_SITES = {
  "app_annotations.cr"          => 1,
  "app_bell_tabs.cr"            => 1,
  "app_bind_starters.cr"        => 4,
  "app_body.cr"                 => 1,
  "app_decorate_panels.cr"      => 1,
  "app_dictionary.cr"           => 1,
  "app_draw.cr"                 => 3,
  "app_empty_recent.cr"         => 1,
  "app_export_links.cr"         => 1,
  "app_file_menu.cr"            => 2,
  "app_find.cr"                 => 2,
  "app_guidance.cr"             => 1,
  "app_icon_paint.cr"           => 1,
  "app_icon_picker.cr"          => 1,
  "app_import_pick.cr"          => 1,
  "app_key_bindings.cr"         => 2,
  "app_kit.cr"                  => 1,
  "app_link_picker.cr"          => 1,
  "app_manifest.cr"             => 2,
  "app_markdown.cr"             => 1,
  "app_note_find.cr"            => 1,
  "app_proposals_draw.cr"       => 1,
  "app_read_caret.cr"           => 1,
  "app_recipe_complete_draw.cr" => 1,
  "app_recipe_verb_preview.cr"  => 1,
  "app_search.cr"               => 5,
  "app_structured_view.cr"      => 1,
  "app_tasks.cr"                => 3,
  "app_updates_convert.cr"      => 2,
  "app_updates_draw.cr"         => 2,
  "app_views_band.cr"           => 1,
  "router_draw.cr"              => 3,
}

# Files that kept SKYBLUE as `Chrome.accent`, each with what it draws.
private ACCENT_SITES = {
  "app_bell.cr"            => {1, "the bell's filled count"},
  "app_bind_reach.cr"      => {1, "the reach slider's fill"},
  "app_conflict_card.cr"   => {1, "a hovered conflict choice"},
  "app_conflict_notice.cr" => {1, "a hovered conflict notice button"},
  "app_icon_paint.cr"      => {1, "the shader icons' accent uniform"},
  "router_draw.cr"         => {5, "the primary button, the open attach form and LAN panel frames"},
  "router_pairs_draw.cr"   => {1, "the pairing panel's primary button"},
}

# A line's code, with a trailing comment cut off. `#{` is interpolation,
# not a comment.
private def selection_code(line : String) : String
  line.sub(/#(?!\{).*$/, "")
end

private def selection_counts(pattern : Regex) : Hash(String, Int32)
  counts = Hash(String, Int32).new(0)
  Dir.glob(File.join(SELECTION_SRC, "**", "*.cr")).each do |path|
    n = File.read_lines(path).sum { |line| selection_code(line).scan(pattern).size }
    counts[Path[path].relative_to(SELECTION_SRC).to_s] = n if n > 0
  end
  counts
end

describe "Selection band sites (plan 1857, item 5d)" do
  it "lists every file that draws the selection band" do
    selection_counts(/\bChrome\.selection\b/).should eq(SELECTION_SITES)
  end

  it "lists every file that kept SKYBLUE as Chrome.accent" do
    listed = ACCENT_SITES.transform_values { |(count, _)| count }
    selection_counts(/\bChrome\.accent\b/).should eq(listed)
  end

  it "draws SKYBLUE only through Chrome.accent" do
    selection_counts(/Raylib::SKYBLUE/).should eq({"chrome.cr" => 1})
  end

  it "has no HIGHLIGHT constant left" do
    selection_counts(/\bHIGHLIGHT\b/).should be_empty
  end
end
