require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"
require "./svg_geometry"

# `skinparam actorStyle` (07, T60-T62; plan 318, lane-puml-geom6), against
# the oracle's own SVG under teoz, recorded 2026-10-11. 1.2026.8
# (`oracle/actor-*.svg`) is the reference, since an actor's footbox is
# ruling I's; with `hide footbox` the two versions draw the same, and
# those are 1.2026.3's (`o3/actor-*.svg`), read for paint as well: each
# shape takes the actor's fill, stroke and dash.
module ActorStyleSpec
  def self.shard(body : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")))
  end
end

describe "skinparam actorStyle" do
  {
    {"oracle", "actor-awesome-short"}  => "skinparam actorStyle awesome\nparticipant P\nactor \"X\" as A\nP -> A : m",
    {"oracle", "actor-awesome-long"}   => "skinparam actorStyle awesome\nparticipant P\nactor \"LongActorNameHere\" as A\nP -> A : m",
    {"oracle", "actor-hollow-short"}   => "skinparam actorStyle hollow\nparticipant P\nactor \"X\" as A\nP -> A : m",
    {"oracle", "actor-hollow-long"}    => "skinparam actorStyle hollow\nparticipant P\nactor \"LongActorNameHere\" as A\nP -> A : m",
    {"oracle", "actor-awesome-stereo"} => "skinparam actorStyle awesome\nactor A <<S>>\nparticipant P\nA -> P : m",
    {"oracle", "actor-hollow-stereo"}  => "skinparam actorStyle hollow\nactor A <<S>>\nparticipant P\nA -> P : m",
    {"o3", "actor-awesome-colour"}     => "skinparam actorStyle awesome\nskinparam actorBackgroundColor #FF0000\nskinparam actorBorderColor #00FF00\nhide footbox\nactor A\nparticipant P\nA -> P : m",
    {"o3", "actor-hollow-colour"}      => "skinparam actorStyle hollow\nskinparam actorBackgroundColor #FF0000\nskinparam actorBorderColor #00FF00\nhide footbox\nactor A\nparticipant P\nA -> P : m",
    {"o3", "actor-awesome-dashed"}     => "skinparam actorStyle awesome\nskinparam actorBorderStyle dashed\nhide footbox\nactor A\nparticipant P\nA -> P : m",
    {"o3", "actor-hollow-reverse"}     => "skinparam actorStyle hollow\nskinparam monochrome reverse\nhide footbox\nactor A\nparticipant P\nA -> P : m",
    {"o3", "actor-awesome-nofoot"}     => "skinparam actorStyle awesome\nhide footbox\nactor A\nparticipant P\nA -> P : m",
    {"o3", "actor-hollow-nofoot"}      => "skinparam actorStyle hollow\nhide footbox\nactor A\nparticipant P\nA -> P : m",
  }.each do |(dir, file), body|
    it "draws #{body.lines.first(3).join(" / ")} as the oracle does (#{file})" do
      recorded = File.read(Path[__DIR__, "fixtures", "render", dir, "#{file}.svg"])
      svg = RenderProvenanceSpec.beside(Path[__DIR__, "fixtures", "render", dir, "#{file}.svg"], ActorStyleSpec.shard(body))
      SvgGeometry.difference(recorded, svg).should be_nil
      # Paint is read off 1.2026.3, whose SVG writer the shard's follows
      # (1.2026.8's prints `#F00` and `0`, which `paint_difference`
      # compares as written).
      SvgGeometry.paint_difference(recorded, svg).should be_nil if dir == "o3"
    end
  end

  # Measured on 1.2026.3, 2026-10-11: `foo` draws the stick figure, the
  # value is read in any case, and the last one written wins.
  it "reads the value as the oracle does" do
    plain = ActorStyleSpec.shard("actor A\nparticipant P\nA -> P : m")
    awesome = ActorStyleSpec.shard("skinparam actorStyle awesome\nactor A\nparticipant P\nA -> P : m")
    awesome.should_not eq(plain)
    ActorStyleSpec.shard("skinparam actorStyle foo\nactor A\nparticipant P\nA -> P : m").should eq(plain)
    ActorStyleSpec.shard("skinparam actorStyle stickman\nactor A\nparticipant P\nA -> P : m").should eq(plain)
    ActorStyleSpec.shard("skinparam actorStyle AWESOME\nactor A\nparticipant P\nA -> P : m").should eq(awesome)
    ActorStyleSpec.shard("skinparam actorStyle awesome\nskinparam actorStyle stickman\nactor A\nparticipant P\nA -> P : m").should eq(plain)
  end

  it "changes nothing where no actor is drawn" do
    ActorStyleSpec.shard("skinparam actorStyle hollow\nparticipant P\nboundary B\nP -> B : m").should eq(ActorStyleSpec.shard("participant P\nboundary B\nP -> B : m"))
  end
end

# `maxAsciiMessageLength` is the text art's (07, T74): under teoz the SVG
# is the same with it, on both versions (measured 2026-10-11 for 3, 0,
# -1, 1000 and `abc` on tools/cosmetic-diff's two corpora and an actor
# diagram). The text art still refuses it, with any skinparam.
describe "skinparam maxAsciiMessageLength" do
  it "is accepted, and changes no SVG" do
    body = "participant Alice\nactor Bob\nAlice -> Bob : hello world\nnote right of Bob : a note\nBob --> Alice : ok"
    {"3", "0", "-1", "1000", "abc"}.each do |v|
      ActorStyleSpec.shard("skinparam maxAsciiMessageLength #{v}\n#{body}").should eq(ActorStyleSpec.shard(body))
    end
  end
end
