require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Plan 318 slice 6: the heads of every participant kind (A3, §8.2),
# against the 1.2026.8 jar's own SVG (149874a, recorded 2026-10-05 into
# `fixtures/render/o8/`). 1.2026.8 is the reference because its footbox
# is the one ruling I picks (T13: the name above the glyph); the head row
# is the same in 1.2026.3.
describe "participant heads by kind" do
  {"actor", "boundary", "control", "entity", "database", "collections", "queue"}.each do |kind|
    {"narrow" => "X", "wide" => "A rather wide name"}.each do |width, name|
      it "draws a #{kind} head and footbox as 1.2026.8 does (#{width} name)" do
        src = "@startuml\n!pragma teoz true\n#{kind} \"#{name}\" as P\nparticipant B\nP -> B : hi\n@enduml\n"
        svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
        recorded = File.read(Path[__DIR__, "fixtures", "render", "o8", "head-#{kind}-#{width}.svg"])
        SvgGeometry.difference(recorded, svg).should be_nil
      end
    end
  end

  # The comparison itself, on a known difference: a footbox in 1.2026.3's
  # order (name under the glyph) is not 1.2026.8's.
  it "tells a head drawn another way from 1.2026.8's" do
    recorded = File.read(Path[__DIR__, "fixtures", "render", "o8", "head-actor-narrow.svg"])
    moved = recorded.sub(%(cx="23.5" cy="166.342"), %(cx="23.5" cy="167.342"))
    moved.should_not eq(recorded)
    SvgGeometry.difference(recorded, moved).should_not be_nil
  end
end

# A created head is drawn at its row, and only a plain participant's is
# measured there (slice 3); every other kind is refused by name.
describe "a created head" do
  {"actor", "boundary", "control", "entity", "database", "collections", "queue"}.each do |kind|
    it "refuses a created #{kind} participant" do
      expect_raises(PlantUML::Render::Refused, "a created #{kind} participant") do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\ncreate #{kind} C\nA -> C : new\n@enduml\n"))
      end
    end
  end

  # The control: a created participant still draws, at its row.
  it "draws a created participant" do
    l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\ncreate participant C\nA -> C : new\n@enduml\n"))
    l.columns.find!(&.participant.id.==("C")).created_at.should_not be_nil
  end
end

# A head's name is sized by its own kind's key (`actorFontSize`,
# `databaseFontSize`, ...), not `participantFontSize`, or by
# `defaultFontSize` (burl-ff's s260; 1.2026.8, 2026-10-05).
describe "glyph heads under font-size skinparams" do
  {
    "font-participant-glyphs" => "skinparam participantFontSize 30\nactor U\ndatabase D\nU -> D : query words here\nD --> U : rows",
    "font-kind-glyphs"        => "skinparam actorFontSize 20\nskinparam databaseFontSize 9\nskinparam queueFontSize 18\nactor U\ndatabase D\nqueue Q\nU -> D : query\nD -> Q : q",
    "font-default-glyphs"     => "skinparam defaultFontSize 20\nactor U\nboundary B\ncollections C\nU -> B : x\nB -> C : y",
  }.each do |file, body|
    it "draws #{body.inspect} as 1.2026.8 does (#{file})" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")))
      SvgGeometry.difference(File.read(Path[__DIR__, "fixtures", "render", "o8", "#{file}.svg"]), svg).should be_nil
    end
  end
end
