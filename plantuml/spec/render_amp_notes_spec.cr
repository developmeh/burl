require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# `&` notes as 1.2026.10 places them (plan 1354, M4; upstream 2c679666,
# read at a00eddaf). A `&` note whose participant and position an earlier
# note in the same run already took is stacked below the run. In a
# top-level run, a note is pushed apart from the other members like a
# message. Each fixture is the picture oracle's own SVG
# (`fixtures/render/oracle/amp-*.svg` beside its `.puml`), recorded
# 2026-11-17 from PlantUML 1.2026.10 (a00eddaf).
module AmpNotesSpec
  def self.dir : Path
    Path[__DIR__, "fixtures", "render", "oracle"]
  end

  def self.shard(name : String) : String
    source = File.read(dir / "amp-#{name}.puml")
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.recorded(name : String) : String
    File.read(dir / "amp-#{name}.svg")
  end
end

describe "& notes, placed as 1.2026.10 places them" do
  {
    # Pushed apart: the member anchored further right starts where the
    # other ends. The first four are plan 1354's backlog fixtures.
    "over-pair"    => "two notes on different participants",
    "note-message" => "a note, then a message",
    "message-note" => "a message, then a note",
    "left-right"   => "a note right of one participant, then one left of another",
    # The earlier edge is a `RealMax`, read once: a note over A and B pushes
    # D -> B by the edge it had before B moved.
    "push-kept" => "a message pushed past a note over several, by that note's first edge",
    # The edge is read where the push sits in the first pass. Here the second
    # run's push moves B after the first run's read; reading the edge any
    # later draws the diagram 12 wider than 1.2026.10 does.
    "push-kept-three-runs" => "a note over several whose edge a later run moves, read before it moves",
    # A message's ends are fixed by column order when its push is registered.
    # For `C -> B`, the edge is B + the arrow's width, even mid-pass when C
    # sits left of B (amp2 note-168, traced on 1.2026.10).
    "msg-reversed" => "a right-to-left message pushing a note",
    # The pushed member is a note over several, or a `/` row.
    "push-several"     => "a note over several pushed by a message",
    "push-row-several" => "a / row pushed by a message",
    # Stacked: a footprint used again in one run.
    "stack-same"  => "a second note over the same participant",
    "stack-chain" => "notes over A and B, then over A and B again",
    # A `note across` takes the first column's footprint, over several.
    "across-stack"         => "a note over A and C after a note across",
    "across-stack-push"    => "a note over A and D after a note across, pushing a note over D",
    "across-after-message" => "a note across after a message, then a note over A and B",
    # Not stacked: a message between forgets the run's footprints, and the
    # two sides of one participant are different footprints, as are a note
    # across and a note over several that starts past the first column.
    "stack-after-message" => "a note over A, a message, a note over A",
    "stack-sides"         => "a note left of A and one right of it",
    "across-not-first"    => "a note over B and C after a note across",
    # Not pushed: inside a group, a run's members are not pushed apart
    # (`PlayingSpace` pushes its own tiles only), so the pair overlaps.
    "group-not-pushed" => "a note and a message in a run inside a group",
  }.each do |name, what|
    it "draws #{what} as the oracle does (amp-#{name})" do
      recorded, svg = AmpNotesSpec.recorded(name), AmpNotesSpec.shard(name)
      frames = name.starts_with?("group")
      SvgGeometry.size_difference(recorded, svg, drop_body_frames: frames).should be_nil
      SvgGeometry.difference(recorded, svg, drop_body_frames: frames).should be_nil
    end
  end
end

# `/` notes and 1.2026.10's deprecation warning (upstream 2c679666): a `/`
# note over, left of or right of one participant warns, merged or not, and
# the banner draws the warning once however many such notes there are. A
# `/` note over several participants does not warn.
describe "the / note deprecation banner, as 1.2026.10 draws it" do
  {
    "push-row"         => {true, "a / row pushed by a message"},
    "slash-unmerged"   => {true, "a / note after a message, merged with nothing"},
    "slash-after-note" => {true, "a / note merged with the note before it, after a message"},
    "slash-block"      => {true, "a / note written as a block"},
    "slash-twice"      => {true, "two / rows, which warn once"},
    "slash-padding"    => {true, "the / warning between two ParticipantPadding warnings, in source order"},
    "slash-group"      => {true, "a / note in a group"},
    "slash-several"    => {false, "a / note over several participants, which does not warn"},
  }.each do |name, (banner, what)|
    it "draws #{what} as the oracle does (amp-#{name})" do
      recorded, svg = AmpNotesSpec.recorded(name), AmpNotesSpec.shard(name)
      # The recording is the case it is named for: it has the banner or not.
      # The jar writes the banner's spaces as U+00A0.
      recorded.gsub(' ', ' ').includes?(PlantUML::Note::SLASH_DEPRECATED.gsub("&", "&amp;")).should eq(banner)
      frames = name == "slash-group"
      SvgGeometry.size_difference(recorded, svg, drop_body_frames: frames).should be_nil
      SvgGeometry.difference(recorded, svg, drop_body_frames: frames).should be_nil
    end
  end
end
