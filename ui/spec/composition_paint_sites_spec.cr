require "./spec_helper"

# Every draw the composition view lists is one its switch can mute (plan
# 1857, "The composition view's switch does nothing for an edge"; its AC:
# "A spec enumerates every paint site that records a draw and asserts each
# asks `muted?`").
#
# A row in the composition view is a draw recorded with
# `AnimationGate#record!`. Its switch works only if that paint site asks
# `CompositionLog#muted?` before it paints. The edges recorded and never
# asked until EDGEMUTE. This spec reads every `@animation_gate.record!`
# under `src/burl_ui` and fails on a file that is not listed below, so a
# new paint site has to say where it asks. Each listed ask is checked to
# still be in the file named, so deleting one fails here too. The ask can
# live in another file: a tree icon's is in `tree_icon_shader`.

private COMPOSITION_SRC = File.expand_path("../src/burl_ui", __DIR__)

# Each file's number of recorded draws, and the file and text of the ask
# that guards them.
private COMPOSITION_PAINT_SITES = {
  "app_edge_band.cr"          => {1, "app_edge_band.cr", %q[composition.muted?(name, shader_name)]},
  "app_ground.cr"             => {1, "app_ground.cr", %q[composition.muted?(region, shader_name)]},
  "app_stamps.cr"             => {1, "app_stamps.cr", %q[composition.muted?("stamp", name)]},
  "app_icon_paint.cr"         => {1, "app_composition.cr", %q[composition.muted?("tree", name)]},
  "app_stamp_picture_draw.cr" => {1, "app_stamp_picture_draw.cr", %q[composition.muted?("stamp", StampPanel::PICTURE)]},
}

# Records that paint nothing: the `animation-fixture` script step and its
# per-frame repeat pretend a bound shader drew, so a spec can watch the
# repaint gate. There is nothing on screen to mute.
private COMPOSITION_FIXTURE_SITES = {"app_replaced.cr" => 1, "app_frame_view.cr" => 1}

# A paint site that records and does not ask yet, each with what holds it
# open, such as a ruling it waits for. The spec below fails once a listed
# file asks, so an entry cannot outlive its fix. Empty since picture
# stickers asked (plan 1857, muted picture stickers item 1 A).
private COMPOSITION_KNOWN_GAPS = {} of String => {Int32, String}

private def composition_record_counts : Hash(String, Int32)
  counts = Hash(String, Int32).new(0)
  Dir.glob(File.join(COMPOSITION_SRC, "**", "*.cr")).each do |path|
    n = File.read(path).scan(/@animation_gate\.record!\(/).size
    counts[Path[path].relative_to(COMPOSITION_SRC).to_s] = n if n > 0
  end
  counts
end

describe "Composition paint sites (plan 1857)" do
  # Predicted: the record sites are exactly the listed ones, each with the
  # count listed. Measured on a92fb7d93: 6 files, one record each.
  it "lists every file that records a draw" do
    listed = {} of String => Int32
    COMPOSITION_PAINT_SITES.each { |file, (count, _, _)| listed[file] = count }
    COMPOSITION_FIXTURE_SITES.each { |file, count| listed[file] = count }
    COMPOSITION_KNOWN_GAPS.each { |file, (count, _)| listed[file] = count }
    composition_record_counts.should eq(listed)
  end

  # Predicted: each listed ask is in the file named.
  it "finds the muted? ask that guards each paint site" do
    COMPOSITION_PAINT_SITES.each do |file, (_, asking_file, ask)|
      source = File.read(File.join(COMPOSITION_SRC, asking_file))
      {file, source.includes?(ask)}.should eq({file, true})
    end
  end

  # Predicted: a known gap still does not ask. When it does, this fails
  # and the entry moves up into COMPOSITION_PAINT_SITES with its ask.
  it "still finds no ask in each known gap" do
    COMPOSITION_KNOWN_GAPS.each_key do |file|
      source = File.read(File.join(COMPOSITION_SRC, file))
      {file, source.includes?("muted?")}.should eq({file, false})
    end
  end
end
