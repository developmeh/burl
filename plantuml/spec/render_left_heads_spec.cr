require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A head's lines under `skinparam defaultTextAlignment left` (plan 1354's
# backlog, burl-support's break pass on M3). Both jars put every line at
# the widest line's x; the shard centred each line in that block, with
# exit 0. Every fixture is the picture oracle's own SVG, recorded
# 2026-11-17 from the 1.2026.10 jar; 1.2026.8 draws the same x for every
# line. The centred control has no alignment key, and must not move.
#
# Held by geometry and size only: the shard writes a two-line name's
# `<title>` as `x.nyyyyyy` where both jars write `x` (plan 1354's
# backlog), so `paint_difference` stops at the titles on these pages.
module LeftHeadsSpec
  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", "oracle", "#{name}.svg"])
  end
end

describe "a head's lines under defaultTextAlignment left" do
  {
    "lefthead-two-lines"      => "skinparam defaultTextAlignment left\nparticipant \"x\\nyyyyyy\" as A\nA -> A : m",
    "lefthead-stereo"         => "skinparam defaultTextAlignment left\nparticipant A <<a long stereotype>>\nA -> A : m",
    "lefthead-mcw"            => "skinparam defaultTextAlignment left\nskinparam MinClassWidth 120\nparticipant \"x\\nyyyyyy\" as A\nparticipant B <<a long stereotype>>\nA -> B : m",
    "lefthead-actor"          => "skinparam defaultTextAlignment left\nactor \"x\\nyyyyyy\" as A\nparticipant B\nA -> B : m",
    "lefthead-kinds"          => "skinparam defaultTextAlignment left\ndatabase \"x\\nyyyyyy\" as D\nqueue \"q\\nqqqqqqq\" as Q\ncollections \"c\\ncccccc\" as C\nD -> Q : m\nQ -> C : n",
    "lefthead-centre-control" => "participant \"x\\nyyyyyy\" as A\nparticipant B <<a long stereotype>>\nA -> B : m",
  }.each do |name, body|
    it "draws #{body.inspect} as 1.2026.10 does (#{name})" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml\n")
      d.unsupported.map(&.construct).should be_empty
      pages = PlantUML::Render::Svg.render_pages(d)
      pages.size.should eq(1)
      o = LeftHeadsSpec.fixture(name)
      (SvgGeometry.difference(o, pages[0]) || SvgGeometry.size_difference(o, pages[0])).should be_nil
    end
  end
end
