require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Plan 318 slice 6: the heads of every participant kind (A3, §8.2),
# against the picture oracle's own SVG (149874a, recorded 2026-10-05 into
# `fixtures/render/oracle/`). 1.2026.8 is the reference because its footbox
# is the one ruling I picks (T13: the name above the glyph); the head row
# is the same in 1.2026.3.
describe "participant heads by kind" do
  {"actor", "boundary", "control", "entity", "database", "collections", "queue"}.each do |kind|
    {"narrow" => "X", "wide" => "A rather wide name"}.each do |width, name|
      it "draws a #{kind} head and footbox as the oracle does (#{width} name)" do
        src = "@startuml\n!pragma teoz true\n#{kind} \"#{name}\" as P\nparticipant B\nP -> B : hi\n@enduml\n"
        svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
        recorded = File.read(Path[__DIR__, "fixtures", "render", "oracle", "head-#{kind}-#{width}.svg"])
        SvgGeometry.difference(recorded, svg).should be_nil
      end
    end
  end

  # The comparison itself, on a known difference: a footbox in 1.2026.3's
  # order (name under the glyph) is not 1.2026.8's.
  it "tells a head drawn another way from 1.2026.8's" do
    recorded = File.read(Path[__DIR__, "fixtures", "render", "oracle", "head-actor-narrow.svg"])
    moved = recorded.sub(%(cx="23.5" cy="166.342"), %(cx="23.5" cy="167.342"))
    moved.should_not eq(recorded)
    SvgGeometry.difference(recorded, moved).should_not be_nil
  end
end

# A visible stereotype: an italic `«label»` line per part over the name,
# the head one line taller per part (measured 2026-10-11 for every kind;
# 1.2026.3 and 1.2026.8 agree but for a glyph kind's footbox, where
# ruling I takes 1.2026.8's, the block over the glyph). Against each
# version's own SVG: 1.2026.3's (`stereotype*.svg`) for the box kinds,
# the picture oracle's (`oracle/head-<kind>-stereo.svg`) for the glyph kinds. These
# land a 4th decimal off (121.8135 for 121.8136), so geometry to 0.001,
# not bytes. `SvgGeometry` compares neither the italic nor
# `textLength`, so each text's style is compared here too, and its
# `textLength` wherever the oracle prints one (1.2026.8 leaves it off a
# short upright name).
describe "stereotyped heads" do
  glyphs = ["actor", "boundary", "control", "entity", "database"].map do |kind|
    {"oracle/head-#{kind}-stereo.svg", "#{kind} P <<X>>\n#{kind} W <<a wide stereotype>>\nparticipant B\nP -> W : hi\nW -> B : yo", 4}
  end
  boxes = [
    {"stereotype.svg", "participant Alice <<X>>\nAlice -> Bob : hello", 2},
    {"stereotype-parts.svg", "participant Foo <<A>> <<B>>\nparticipant Bar << Svc >>\nparticipant Baz <<a wide stereotype>>\nFoo -> Baz : hi", 8},
    {"stereotype-collections-queue.svg", "collections C <<X>>\nqueue Q <<a wide stereotype>>\nparticipant P\nC -> Q : hi\nQ -> P : yo", 4},
    # Characters a name refuses as creole, drawn as written in a stereotype
    # (`Heads.creole?`).
    {"stereotype-characters.svg", "participant A1 <<a_b>>\nparticipant A2 <<a\"b|c#d>>\nparticipant A3 <<a\\nb\\\\c>>\nparticipant A4 <<a>b<c>>\nparticipant A5 <<a&b%c$d>>\nparticipant A6 <<a**b--c>>\nparticipant A7 <<a~~b~c>>\nparticipant A8 <<[x]^y*z>>\nA1 -> A8 : hi", 16},
  ]
  (boxes + glyphs).each do |file, body, italics|
    it "draws #{body.lines.first} and the rest as the oracle did (#{file})" do
      src = "@startuml\n!pragma teoz true\n#{body}\n@enduml\n"
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
      recorded = File.read(Path[__DIR__, "fixtures", "render", file])
      SvgGeometry.difference(recorded, svg).should be_nil
      ours, theirs = {svg, recorded}.map { |s| SvgGeometry.elements(s).select(&.name.==("text")) }
      ours.map(&.["font-style"]?).should eq(theirs.map(&.["font-style"]?))
      theirs.map(&.["font-style"]?).count("italic").should eq(italics)
      ours.zip(theirs).each do |o, t|
        t["textLength"]?.try { |w| o.f("textLength").should be_close(w.to_f, 0.001) }
      end
    end
  end

  # The controls: the stereotype refused, and drawn upright, are each told
  # apart from the recorded picture.
  it "tells an upright or a missing stereotype line from the oracle's" do
    recorded = File.read(Path[__DIR__, "fixtures", "render", "stereotype.svg"])
    upright = recorded.gsub(%( font-style="italic"), "")
    ours, theirs = {upright, recorded}.map { |s| SvgGeometry.elements(s).select(&.name.==("text")) }
    ours.map(&.["font-style"]?).should_not eq(theirs.map(&.["font-style"]?))
    hidden = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(
      "@startuml\n!pragma teoz true\nhide stereotype\nparticipant Alice <<X>>\nAlice -> Bob : hello\n@enduml\n")))
    SvgGeometry.difference(recorded, hidden).should_not be_nil
  end
end

# A created head is drawn at its row (slice 3), every kind's glyph or stack as
# at the top, 5 left with `++` on the creating message (T68), against the
# picture oracle's SVG (recorded 2026-10-11 into `fixtures/render/oracle/`;
# 1.2026.3 differs only in glyph footboxes, T13).
describe "a created head" do
  {"actor", "boundary", "control", "entity", "database", "collections", "queue"}.each do |kind|
    {"plain" => "", "pp" => " ++"}.each do |variant, pp|
      it "draws a created #{kind} head as the oracle does (#{variant})" do
        src = "@startuml\n!pragma teoz true\nparticipant A\ncreate #{kind} C\nA -> C#{pp} : new\nC -> A : back\n@enduml\n"
        svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
        recorded = File.read(Path[__DIR__, "fixtures", "render", "oracle", "created-#{kind}-#{variant}.svg"])
        SvgGeometry.difference(recorded, svg).should be_nil
      end
    end
  end

  # The control: a created participant still draws, at its row.
  it "draws a created participant" do
    l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\ncreate participant C\nA -> C : new\n@enduml\n"))
    l.columns.find!(&.participant.id.==("C")).created_at.should_not be_nil
  end
end

# A create on a participant already holding bars (08 T157, T158): the head
# is drawn at the arrow's end, 5(d - 2) right of its place rightward and
# 5d leftward at depth d, and bars opened by `++` before the create start
# at the creating row. Against the picture oracle's SVG (recorded 2026-10-15
# into `fixtures/render/oracle/`; lane-puml-createbars). The control is T68's
# one bar, in "a created head" above, which this rule leaves where it was.
describe "a create on a participant holding bars" do
  {
    "lr2" => "participant C\nparticipant A\nactivate A\nactivate A\nC -> A ** : x",
    "lr3" => "participant C\nparticipant A\nactivate A\nactivate A\nactivate A\nC -> A ** : x",
    "lr4" => "participant C\nparticipant A\nactivate A\nactivate A\nactivate A\nactivate A\nC -> A ** : x",
    "rl2" => "participant A\nparticipant C\nactivate A\nactivate A\nC -> A ** : x",
    "rl3" => "participant A\nparticipant C\nactivate A\nactivate A\nactivate A\nC -> A ** : x",
    "kw2" => "participant C\nparticipant A\nactivate A\nactivate A\ncreate A\nC -> A : x",
  }.each do |name, body|
    it "draws #{body.gsub("\n", " / ")} as the oracle does (created-bars-#{name})" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n")))
      SvgGeometry.difference(File.read(Path[__DIR__, "fixtures", "render", "oracle", "created-bars-#{name}.svg"]), svg).should be_nil
    end
  end

  # Bars opened by `++` before the create (T158), compared order-free: the
  # shard paints every created head before the messages, where 1.2026.8
  # paints it at its creating message, so with messages before the create
  # the same elements come in another order (318 backlog, note 453: the
  # created head's paint order). Each element's name, text and geometry,
  # to 0.01, sorted.
  {
    "pp2"   => "participant C\nparticipant A\nC -> A ++ : a\nC -> A ++ : b\nC -> A ** : x",
    "rlpp3" => "participant A\nparticipant C\nC -> A ++ : a\nC -> A ++ : b\nC -> A ++ : c\nC -> A ** : x",
  }.each do |name, body|
    it "draws #{body.gsub("\n", " / ")} with 1.2026.8's elements (created-bars-#{name})" do
      sig = ->(svg : String) {
        SvgGeometry.elements(svg).map { |n|
          ([n.name, n.text] + SvgGeometry::GEOMETRIC.map { |k| n[k]?.try { |v| v.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f.round(2)).join(",") } || "" }).join("|")
        }.sort
      }
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n")))
      sig.call(svg).should eq(sig.call(File.read(Path[__DIR__, "fixtures", "render", "oracle", "created-bars-#{name}.svg"])))
    end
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
    it "draws #{body.inspect} as the oracle does (#{file})" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")))
      SvgGeometry.difference(File.read(Path[__DIR__, "fixtures", "render", "oracle", "#{file}.svg"]), svg).should be_nil
    end
  end
end

# Which stereotype parts are creole, as the 52 probes of 2026-10-11 and
# the two fixture drafts (`a>b<c`, `a<b>c`) measured it on 1.2026.3 and
# 1.2026.8, which agree (`Heads.creole?`): a
# plain one is one italic run as wide as the table says, a creole one is
# drawn in several runs, styled, transformed or not at all.
describe "a stereotype part read as creole" do
  plain = ["a_b", "a*b", "a~b", "a\"b", "a\\b", "a#b", "a|b", "a^b", "a[b]", "a]b", "a[b",
           "a\\nb", "\\\\", "#red", "a<b", "a>b", "a//b", "a--b", "a__b", "a**b", "a~~b", "a\"\"b",
           "a[[b", "^^x^^", ",,x,,", "a,,b", "a&b", "a&amp;b", "a\\rb", "a\\lb", "a\\\\nb", "a~b~c",
           "a\\b\\c", "a b  c", "a%b", "a$b", "a<i", "a>b<c"]
  creole = ["**b**", "__u__", "~~s~~", "\"\"m\"\"", "--x--", "//i//", "a\\tb", "[[url]]", "&#65;",
            "~*x*", "a<b>c", "<color:red>x", "<&star>", "<U+0041>", "<$foo>"]
  plain.each do |s|
    it "draws <<#{s}>> as written" do
      PlantUML::Render::Heads.creole?(s).should be_false
    end
  end
  creole.each do |s|
    it "refuses <<#{s}>> as creole" do
      PlantUML::Render::Heads.creole?(s).should be_true
    end
  end
end
