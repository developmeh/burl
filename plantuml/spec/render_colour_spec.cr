require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"
require "./gherkin/oracle_geometry"
require "./gherkin/layout_geometry"
require "./svg_geometry"
require "../src/plantuml/pdf"

# Plan 318 slice 8: 07's cosmetic skinparams. The colours a skinparam
# names, the paint each role resolves to, and the instrument that reads
# paint back off an SVG -- each against the oracle's own SVG (1.2026.3,
# teoz, recorded 2026-10-11 into `fixtures/render/o3/colour-*.svg`; the
# six in `TARGET_PAGES` re-recorded from 1.2026.10 on 2026-11-17, plan
# 1354).
module ColourSpec
  def self.source(body : String) : String
    "@startuml\n!pragma teoz true\n#{body}\n@enduml\n"
  end

  # The fixture's oracle SVG read with the diagram's own skin, or with
  # `skin_of`'s (the absence control hands in a plain diagram's).
  def self.oracle(file : String, body : String, skin_of : String? = nil) : OracleGeometry
    svg = OracleSvg.parse(File.read(fixture(file)))
    skin = skin_of.try { |b| PlantUML::Render::Skin.for(PlantUML.parse(source(b))) }
    OracleGeometry.new(svg, PlantUML.parse(source(body)), skin)
  end

  # An oracle fixture: at the top of `fixtures/render` when the shard
  # draws it byte for byte, in `o3/` when its geometry follows another
  # version somewhere (a destroy cut, an else; ruling I).
  def self.fixture(file : String) : Path
    top = Path[__DIR__, "fixtures", "render", "#{file}.svg"]
    File.exists?(top) ? top : Path[__DIR__, "fixtures", "render", "o3", "#{file}.svg"]
  end

  def self.shard(body : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source(body))))
  end

  def self.step(g : GeometrySteps::Geometry, text : String) : Nil
    found = GeometrySteps.matching(text)
    raise "#{found.size} geometry steps match #{text.inspect}" unless found.size == 1
    d, m = found.first
    d.body.call(g, m)
  end

  PLAIN = "Alice -> Bob : hi"

  ARROW       = "skinparam ArrowColor red\nskinparam ArrowThickness 3\nskinparam ArrowFontColor blue\nAlice -> Bob : hi\nBob --> Alice : ok\nAlice -> Alice : self"
  ARROW_STYLE = "skinparam ArrowStyle dashed\nAlice -> Bob : hi\nBob --> Alice : ok\nAlice -> Alice : self"
  NOTES       = "skinparam noteBackgroundColor #AABBCC\nskinparam hnoteBackgroundColor lightblue\nskinparam rnoteBorderColor green\nskinparam noteBorderThickness 2\nAlice -> Bob : hi\nnote left of Alice : n\nhnote over Bob : h\nrnote right of Bob : r"
  LIFELINE    = "skinparam sequenceLifeLineBorderColor red\nskinparam sequenceLifeLineBackgroundColor yellow\nAlice -> Bob : bye\ndestroy Bob\nAlice -> Carol ++ : hi\n...\nCarol --> Alice -- : ok"
  GROUP       = "skinparam sequenceGroupBodyBackgroundColor #FFEEEE\nskinparam sequenceGroupBorderThickness 4\nskinparam SequenceGroupBorderColor blue\ngroup g\nAlice -> Bob : hi\nend"
  HEADS       = "skinparam participantBackgroundColor<<X>> red\nskinparam participantBorderColor blue\nskinparam participantFontColor green\nskinparam RoundCorner 20\nskinparam participantBorderThickness 4\nskinparam sequenceParticipant underline\nhide stereotype\nparticipant Alice <<X>>\nAlice -> Bob : hi"
  HEADS_OTHER = "skinparam participantBackgroundColor<<X>> red\nhide stereotype\nparticipant Alice <<Y>>\nAlice -> Bob : hi"
  MONO        = "skinparam monochrome true\nskinparam ArrowColor red\nAlice -> Bob : hi\nnote left of Alice : n\nAlice -> Bob : bye\ndestroy Bob"
  REVERSE     = "skinparam monochrome reverse\nAlice -> Bob ++ : hi\nnote left of Alice : n\ngroup g\nAlice -> Bob : in\nend\nAlice -> Bob : bye\ndestroy Bob"
  BACKGROUND  = "skinparam BackgroundColor #EEFFEE\nAlice -> Bob : hi"
  TRANSPARENT = "skinparam BackgroundColor transparent\nAlice -> Bob : hi"
  DIVIDER_REF = "skinparam sequenceDividerBackgroundColor lightgreen\nskinparam sequenceDividerBorderColor red\nskinparam sequenceDividerBorderThickness 4\nskinparam sequenceDividerFontColor blue\nskinparam SequenceReferenceBorderColor green\nskinparam SequenceReferenceBackgroundColor #FFFFEE\nskinparam sequenceReferenceHeaderBackgroundColor orange\nskinparam sequenceReferenceFontColor maroon\nskinparam sequenceDelayBorderColor red\nskinparam sequenceDelayFontColor blue\nAlice -> Bob : hi\n== the divider ==\nBob -> Alice : back\n... a delay ...\nref over Alice, Bob : a ref\nAlice -> Bob : end"
  BOX_LEGEND  = "skinparam SequenceBoxBackgroundColor #EEDDFF\nskinparam SequenceBoxBorderColor purple\nskinparam SequenceBoxFontColor red\nskinparam legendBackgroundColor lightyellow\nskinparam legendBorderColor red\nskinparam legendBorderThickness 2\nskinparam legendFontColor blue\nskinparam RoundCorner 12\nbox \"a box\"\nparticipant Alice\nend box\nAlice -> Bob : hi\nrnote over Bob : r\n== d ==\nlegend right\nthe legend\nendlegend"
  FONTS       = "skinparam participantFontColor blue\nskinparam defaultFontColor red\nskinparam arrowFontColor green\nskinparam noteFontColor purple\nAlice -> Bob : hi\nnote left of Alice : n"
  KINDS       = "skinparam actorBackgroundColor #FFDDDD\nskinparam actorBorderColor red\nskinparam actorFontColor blue\nskinparam boundaryBorderThickness 2\nskinparam boundaryBorderStyle dashed\nskinparam controlBorderColor green\nskinparam controlBorderThickness 3\nskinparam entityBackgroundColor yellow\nskinparam entityBorderStyle dotted\nskinparam databaseBorderColor navy\nskinparam databaseBorderThickness 2\nskinparam collectionsBackgroundColor #ABC\nskinparam collectionsRoundCorner 8\nskinparam queueBorderColor purple\nskinparam queueFontColor teal\nactor Ac\nboundary Bo\ncontrol Co\nentity En\ndatabase Da\ncollections Cl\nqueue Qu\nAc -> Bo : a\nCo -> En : b\nDa -> Cl : c\nCl -> Qu : d"
  REVERSE_ALL = "skinparam monochrome reverse\nbox \"b\"\nparticipant Alice\nend box\nactor Ac\ndatabase Da\nAlice -> Ac ++ : hi\nAc -> Da : x\nAc --> Alice -- : ok\nnote left of Alice : n\nhnote over Ac : h\nrnote over Da : r\n== d ==\n...\nref over Alice, Ac : r\nAlice -> Alice : self\nlegend\nL\nendlegend"
  MONO_KINDS  = "skinparam monochrome true\nskinparam participantBackgroundColor red\nskinparam ArrowColor blue\nactor Ac\nparticipant P\ncollections Cl\nAc -> P : x\nP -> Cl : y\nnote over Cl : n\ngroup g\nP -> Ac : z\nend"
  GROUP_ELSE  = "skinparam SequenceGroupBorderColor red\nskinparam SequenceGroupBackgroundColor yellow\nskinparam SequenceGroupBodyBackgroundColor #EEFFEE\nskinparam SequenceGroupFontColor blue\nskinparam SequenceGroupHeaderFontColor green\ngroup g [lbl]\nAlice -> Bob : in\nelse e2\nBob -> Alice : back\nend"
  UNDERLINE   = "skinparam sequenceParticipant underline\nparticipant \"A rather long participant name\" as A\nparticipant \"Another long underlined name\" as B\nA -> B : hi"
  # A visible stereotype's colours (plan 318, lane-puml-stereo): its own
  # font keys, a kind's and the participant one, the underline the name
  # alone, and a qualified fill matched part by part, first part first.
  STEREOTYPE = "skinparam participantStereotypeFontColor blue\nskinparam sequenceParticipant underline\nskinparam participantBackgroundColor<<B>> #AABBCC\nskinparam participantBackgroundColor<<A>> red\nskinparam collectionsStereotypeFontColor green\nparticipant P <<A>> <<B>>\nparticipant Q <<C>> <<B>>\ncollections R <<X>>\nparticipant S <<H>>\nP -> Q : hi\nQ -> R\nR -> S"
  # Inline note colours (plan 318, lane-puml-stereo): each shape, a name,
  # 3 and 6 digits in either case, `transparent`, a block note, all over a
  # `noteBackgroundColor` that still fills the plain note.
  NOTE_INLINE = "skinparam noteBackgroundColor blue\nA -> B : x\nnote over A #red : n\nhnote over B #F80 : h\nrnote right of B #LightBlue : r\n" \
                "note left of A #transparent : t\nnote over A, B #ff8800\ntwo\nlines\nend note\nnote right of B : plain"

  # The pages in `o3/` recorded from 1.2026.10, the target, by
  # `-tsvg -pipe` on 2026-11-17 (plan 1354), with the body each draws.
  TARGET_PAGES = {
    "colour-mono" => MONO, "colour-reverse" => REVERSE, "colour-kinds" => KINDS,
    "colour-reverse-all" => REVERSE_ALL, "colour-mono-kinds" => MONO_KINDS, "colour-group-else" => GROUP_ELSE,
  }
end

describe PlantUML::Render::Colour do
  it "reads a colour as the oracle writes it (ArrowColor, measured 2026-10-11)" do
    {
      "red" => "#FF0000", "#red" => "#FF0000", "Red" => "#FF0000", "#F00" => "#FF0000", "#f00" => "#FF0000",
      "#ff0000" => "#FF0000", "ff0000" => "#FF0000", "#ABC" => "#AABBCC", "ABC" => "#AABBCC", "Navy" => "#000080",
      "darkgrey" => "#A9A9A9", "DarkGray" => "#A9A9A9", "APPLICATION" => "#C2F0FF", "#FFF" => "#FFFFFF",
      "red " => "#FF0000", "transparent" => "none", "#transparent" => "none", "background" => "none", "none" => "none",
    }.each do |value, hex|
      PlantUML::Render::Colour.parse?(value).should eq(hex)
    end
  end

  it "refuses what draws no colour a person meant" do
    {"#FF000080", "#80FF0000", "automatic", "red-blue", "#red/blue", "red;line.dashed", "text:blue", "\"red\"", "foo", "#12345"}.each do |value|
      PlantUML::Render::Colour.parse?(value).should be_nil
      expect_raises(PlantUML::Render::Refused, "skinparam ArrowColor #{value}") do
        PlantUML::Render::Colour.parse(value, "skinparam ArrowColor")
      end
    end
  end

  it "knows exactly the parser's names, less the three that are no colour" do
    (PlantUML::Parser::COLOR_NAMES.to_a - %w(transparent background automatic)).sort.should eq(PlantUML::Render::Colour::NAMES.keys.sort)
  end

  it "greys as the oracle's monochrome does" do
    {"#E2E2F0" => {"#E3E3E3", "#1C1C1C"}, "#FEFFDD" => {"#FAFAFA", "#050505"}, "#A80036" => {"#383838", "#C7C7C7"},
     "#FF0000" => {"#4C4C4C", "#B3B3B3"}, "#181818" => {"#181818", "#E7E7E7"}, "#FFFFFF" => {"#FFFFFF", "#000000"}}.each do |hex, (grey, reverse)|
      PlantUML::Render::Colour.mono(hex, false).should eq(grey)
      PlantUML::Render::Colour.mono(hex, true).should eq(reverse)
    end
  end
end

describe PlantUML::Render::Skin do
  skin = ->(body : String) { PlantUML::Render::Skin.for(PlantUML.parse(ColourSpec.source(body))) }

  it "takes the last key written that reaches a role, wherever in the tree (measured both orders, 2026-10-11)" do
    a = skin.call("skinparam defaultFontColor red\nskinparam participantFontColor blue\nA -> B")
    {a.colour!("participant", :font), a.colour!("arrow", :font)}.should eq({"#0000FF", "#FF0000"})
    b = skin.call("skinparam participantFontColor blue\nskinparam defaultFontColor red\nA -> B")
    {b.colour!("participant", :font), b.colour!("arrow", :font)}.should eq({"#FF0000", "#FF0000"})
    skin.call("skinparam roundCorner 20\nskinparam participantRoundCorner 4\nA -> B").number("participant", :round).should eq(4.0)
    skin.call("skinparam participantRoundCorner 4\nskinparam roundCorner 20\nA -> B").number("participant", :round).should eq(20.0)
    skin.call("skinparam noteBackgroundColor red\nskinparam hnoteBackgroundColor blue\nA -> B").colour!("hnote", :fill).should eq("#0000FF")
    skin.call("skinparam hnoteBackgroundColor blue\nskinparam noteBackgroundColor red\nA -> B").colour!("hnote", :fill).should eq("#FF0000")
    skin.call("skinparam sequenceDelayBorderColor red\nskinparam sequenceLifeLineBorderColor blue\nA -> B").colour!("delay", :line).should eq("#0000FF")
    skin.call("skinparam sequenceLifeLineBorderColor blue\nskinparam sequenceDelayBorderColor red\nA -> B").colour!("delay", :line).should eq("#FF0000")
  end

  it "prefers a stereotype-qualified key in either order, case-insensitively" do
    {"skinparam participantBackgroundColor<<x>> red\nskinparam participantBackgroundColor blue\nA -> B",
     "skinparam participantBackgroundColor blue\nskinparam participantBackgroundColor<<X>> red\nA -> B"}.each do |body|
      s = skin.call(body)
      {s.colour!("participant", :fill, "X"), s.colour!("participant", :fill)}.should eq({"#FF0000", "#0000FF"})
    end
  end

  it "draws every colour through monochrome, a user's colours included" do
    s = skin.call("skinparam monochrome true\nskinparam ArrowColor red\nskinparam participantBackgroundColor blue\nA -> B")
    {s.colour!("arrow", :line), s.colour!("participant", :fill), s.colour!("note", :fill)}.should eq({"#4C4C4C", "#1D1D1D", "#FAFAFA"})
  end

  it "refuses a value no role can draw, naming the key" do
    expect_raises(PlantUML::Render::Refused, "skinparam ArrowColor red-blue") { skin.call("skinparam ArrowColor red-blue\nA -> B").colour("arrow", :line) }
    expect_raises(PlantUML::Render::Refused, "skinparam ArrowThickness thick") { skin.call("skinparam ArrowThickness thick\nA -> B").number("arrow", :thickness) }
    expect_raises(PlantUML::Render::Refused, "skinparam participantBorderStyle 5;2") { skin.call("skinparam participantBorderStyle 5;2\nA -> B").dash("participant") }
    expect_raises(PlantUML::Render::Refused, "skinparam monochrome maybe") { skin.call("skinparam monochrome maybe\nA -> B").monochrome }
  end
end

# The instrument. `OracleGeometry` recognises shapes by paint -- a message
# by the arrow colour, a note by its fill, a cross by its stroke, a frame
# by its width -- so each rule is shown, on the oracle's own SVG, to see
# the shape under a non-default paint (presence), and to fail loudly, not
# read "nothing there", when handed the default paint instead (absence
# control: a reader that has stopped matching cannot pass as no change).
describe "OracleGeometry under 07's cosmetic skinparams" do
  it "reads messages drawn in ArrowColor at ArrowThickness, and goes blind on them without" do
    g = ColourSpec.oracle("colour-arrow", ColourSpec::ARROW)
    g.arrow(1).x!.size.round(3).should be > 0
    g.arrow(2).y!.lo.should be > g.arrow(1).y!.lo
    g.self_loop(3).x!.size.should be > 0
    blind = ColourSpec.oracle("colour-arrow", ColourSpec::ARROW, skin_of: ColourSpec::PLAIN)
    expect_raises(GeometrySteps::Failure, "groups the SVG's arrow shapes into 0 and the parser has 3") { blind.arrow(1) }
  end

  it "reads notes filled in every note colour, and goes blind on them without" do
    g = ColourSpec.oracle("colour-notes", ColourSpec::NOTES)
    [7, 8, 9].map { |n| g.note(n).x!.size > 0 }.should eq([true, true, true])
    blind = ColourSpec.oracle("colour-notes", ColourSpec::NOTES, skin_of: ColourSpec::PLAIN)
    expect_raises(GeometrySteps::Failure, "draws 0 note outlines and the parser has 3") { blind.note(7) }
  end

  it "reads a cross in sequenceLifeLineBorderColor, and fails rather than reading no cross without" do
    g = ColourSpec.oracle("colour-lifeline", ColourSpec::LIFELINE)
    g.cross("Bob").not_nil!.x!.size.round(3).should eq(18.0)
    g.cross("Carol").should be_nil
    blind = ColourSpec.oracle("colour-lifeline", ColourSpec::LIFELINE, skin_of: ColourSpec::PLAIN)
    expect_raises(GeometrySteps::Failure, "a cross stroke is drawn in \"#FF0000\", where this diagram's skin predicts #A80036") { blind.cross("Bob") }
  end

  it "reads a frame at sequenceGroupBorderThickness, and goes blind on it without" do
    g = ColourSpec.oracle("colour-group", ColourSpec::GROUP)
    g.frame(5).x!.size.should be > 0
    blind = ColourSpec.oracle("colour-group", ColourSpec::GROUP, skin_of: ColourSpec::PLAIN)
    expect_raises(GeometrySteps::Failure, "the SVG draws 0 frames and the parser has 1 groups") { blind.frame(5) }
  end

  it "reads everything under monochrome reverse, and goes blind without" do
    g = ColourSpec.oracle("colour-reverse", ColourSpec::REVERSE)
    {g.arrow(1).y!.lo > 0, g.note(4).x!.size > 0, g.frame(5).x!.size > 0, !g.cross("Bob").nil?}.should eq({true, true, true, true})
    blind = ColourSpec.oracle("colour-reverse", ColourSpec::REVERSE, skin_of: ColourSpec::PLAIN)
    expect_raises(GeometrySteps::Failure) { blind.arrow(1) }
    expect_raises(GeometrySteps::Failure) { blind.note(4) }
    expect_raises(GeometrySteps::Failure) { blind.cross("Bob") }
  end
end

# The paint steps (README.md, *Then, for the renderer*), each on the
# oracle's SVG, with the value the oracle drew. A step that asserts a
# colour is shown failing on the wrong one, so it cannot pass vacuously.
describe "the paint steps on the oracle's SVG" do
  it "reads ArrowColor, ArrowThickness and ArrowFontColor off the arrow, the dotted reply and the self-loop" do
    g = ColourSpec.oracle("colour-arrow", ColourSpec::ARROW)
    ["message 1's arrow is stroked \"#FF0000\"", "message 1's arrow is filled \"#FF0000\"",
     "message 1's arrow is stroked 3 wide", "message 1's arrow is stroked solid", "message 2's arrow is stroked dashed 2,2",
     "the self-loop of message 3 is stroked \"#FF0000\"", "the self-loop of message 3 is stroked 3 wide",
     "the text of message 1's label is filled \"#0000FF\"", "the lifeline of \"Alice\" is stroked \"#181818\""].each { |s| ColourSpec.step(g, s) }
    expect_raises(GeometrySteps::Failure, "is stroked #FF0000, not #181818") { ColourSpec.step(g, "message 1's arrow is stroked \"#181818\"") }
  end

  it "reads ArrowStyle dashed off every shaft, and not off a self-loop's legs" do
    g = ColourSpec.oracle("colour-arrow-style", ColourSpec::ARROW_STYLE)
    ["message 1's arrow is stroked dashed 7,7", "message 2's arrow is stroked dashed 7,7", "the self-loop of message 3 is stroked solid"].each { |s| ColourSpec.step(g, s) }
  end

  it "reads each note shape's own colours" do
    g = ColourSpec.oracle("colour-notes", ColourSpec::NOTES)
    ["the note at element 7 is filled \"#AABBCC\"", "the note at element 8 is filled \"#ADD8E6\"", "the note at element 9 is filled \"#AABBCC\"",
     "the note at element 9 is stroked \"#008000\"", "the note at element 7 is stroked \"#181818\"",
     "the note at element 7 is stroked 2 wide", "the note at element 8 is stroked 2 wide"].each { |s| ColourSpec.step(g, s) }
  end

  it "reads the lifeline, a delay's row, a bar and a cross in the lifeline's colours" do
    g = ColourSpec.oracle("colour-lifeline", ColourSpec::LIFELINE)
    ["the lifeline of \"Alice\" is stroked \"#FF0000\"", "the lifeline of \"Alice\" is stroked dashed 5,5",
     "the row of element 7 is stroked \"#FF0000\"", "the destroy cross of \"Bob\" is stroked \"#FF0000\"",
     "the activation bar of \"Carol\" at message 2 is filled \"#FFFF00\""].each { |s| ColourSpec.step(g, s) }
  end

  it "reads the group's body as the frame's fill, and none without one" do
    g = ColourSpec.oracle("colour-group", ColourSpec::GROUP)
    ["the frame of the group at element 5 is filled \"#FFEEEE\"", "the frame of the group at element 5 is stroked \"#0000FF\"",
     "the frame of the group at element 5 is stroked 4 wide"].each { |s| ColourSpec.step(g, s) }
    plain = ColourSpec.oracle("colour-reverse", ColourSpec::REVERSE)
    ColourSpec.step(plain, "the frame of the group at element 5 is filled \"none\"")
  end

  # T124 as written draws its stereotype, which the shard refuses; under
  # `hide stereotype` the qualified key still fills the head (coordinator,
  # 2026-10-11), and the control below is the same key on another
  # stereotype, which must leave the head alone.
  it "reads a stereotype-qualified fill, the border, its width, the corner, and the name's colour and underline" do
    g = ColourSpec.oracle("colour-heads", ColourSpec::HEADS)
    ["the head of \"Alice\" is filled \"#FF0000\"", "the head of \"Bob\" is filled \"#E2E2F0\"",
     "the head of \"Alice\" is stroked \"#0000FF\"", "the head of \"Alice\" is stroked 4 wide",
     "the head of \"Alice\" has corners of radius 10", "the footbox of \"Bob\" has corners of radius 10",
     "the text of the head of \"Alice\" is filled \"#008000\"", "the text of the head of \"Alice\" is underlined",
     "the text of the footbox of \"Bob\" is underlined", "the text of message 1's label is filled \"#000000\""].each { |s| ColourSpec.step(g, s) }
    other = ColourSpec.oracle("colour-heads-control", ColourSpec::HEADS_OTHER)
    ["the head of \"Alice\" is filled \"#E2E2F0\"", "the head of \"Alice\" has corners of radius 2.5",
     "the text of the head of \"Alice\" is not underlined"].each { |s| ColourSpec.step(other, s) }
  end

  it "reads monochrome's greys off the oracle's own colours and the user's" do
    g = ColourSpec.oracle("colour-mono", ColourSpec::MONO)
    ["the head of \"Alice\" is filled \"#E3E3E3\"", "message 1's arrow is stroked \"#4C4C4C\"",
     "the note at element 5 is filled \"#FAFAFA\"", "the destroy cross of \"Bob\" is stroked \"#383838\""].each { |s| ColourSpec.step(g, s) }
    ColourSpec.step(g, "the diagram's background is \"#FFFFFF\"")
  end

  it "reads monochrome reverse's inverted greys and its black background" do
    g = ColourSpec.oracle("colour-reverse", ColourSpec::REVERSE)
    ["the head of \"Alice\" is filled \"#1C1C1C\"", "the head of \"Alice\" is stroked \"#E7E7E7\"",
     "the text of the head of \"Alice\" is filled \"#FFFFFF\"", "message 1's arrow is stroked \"#E7E7E7\"",
     "the note at element 4 is filled \"#050505\"", "the destroy cross of \"Bob\" is stroked \"#C7C7C7\"",
     "the activation bar of \"Bob\" at message 1 is filled \"#000000\"", "the diagram's background is \"#000000\""].each { |s| ColourSpec.step(g, s) }
  end

  it "reads the background, and its absence under transparent" do
    ColourSpec.step(ColourSpec.oracle("colour-background", ColourSpec::BACKGROUND), "the diagram's background is \"#EEFFEE\"")
    ColourSpec.step(ColourSpec.oracle("colour-transparent", ColourSpec::TRANSPARENT), "the diagram has no background")
    expect_raises(GeometrySteps::Failure, "the diagram's background is absent, not #FFFFFF") do
      ColourSpec.step(ColourSpec.oracle("colour-transparent", ColourSpec::TRANSPARENT), "the diagram's background is \"#FFFFFF\"")
    end
  end
end

# F2: the same steps on the layout's side read the shard's resolved paint
# (`layout_refs/paint.cr`). Every value the oracle drew above, from the
# same source, without the oracle -- so the resolver and the oracle are
# held to one set of numbers.
describe "the paint steps on the layout (F2), from the resolver" do
  f2 = ->(body : String) do
    d = PlantUML.parse(ColourSpec.source(body))
    LayoutGeometry.new(PlantUML::Render::Layout.compute(d), d)
  end

  it "agrees with the oracle on the arrow, the notes, the lifeline, the group, the heads and monochrome" do
    {
      ColourSpec::ARROW => ["message 1's arrow is stroked \"#FF0000\"", "message 1's arrow is filled \"#FF0000\"", "message 1's arrow is stroked 3 wide",
                            "message 2's arrow is stroked dashed 2,2", "the self-loop of message 3 is stroked 3 wide", "the text of message 1's label is filled \"#0000FF\""],
      ColourSpec::NOTES => ["the note at element 7 is filled \"#AABBCC\"", "the note at element 8 is filled \"#ADD8E6\"", "the note at element 9 is stroked \"#008000\"",
                            "the note at element 8 is stroked 2 wide"],
      ColourSpec::GROUP => ["the frame of the group at element 5 is filled \"#FFEEEE\"", "the frame of the group at element 5 is stroked \"#0000FF\"",
                            "the frame of the group at element 5 is stroked 4 wide"],
      ColourSpec::HEADS => ["the head of \"Alice\" is filled \"#FF0000\"", "the head of \"Bob\" is filled \"#E2E2F0\"", "the head of \"Alice\" has corners of radius 10",
                            "the text of the head of \"Alice\" is filled \"#008000\"", "the text of the head of \"Alice\" is underlined"],
      ColourSpec::MONO    => ["the head of \"Alice\" is filled \"#E3E3E3\"", "message 1's arrow is stroked \"#4C4C4C\"", "the note at element 5 is filled \"#FAFAFA\""],
      ColourSpec::REVERSE => ["the head of \"Alice\" is stroked \"#E7E7E7\"", "the activation bar of \"Bob\" at message 1 is filled \"#000000\"",
                              "the diagram's background is \"#000000\""],
      ColourSpec::ARROW_STYLE => ["message 1's arrow is stroked dashed 7,7", "message 2's arrow is stroked dashed 7,7"],
    }.each do |body, steps|
      g = f2.call(body)
      steps.each { |s| ColourSpec.step(g, s) }
    end
    ColourSpec.step(f2.call(ColourSpec::TRANSPARENT), "the diagram has no background")
    ColourSpec.step(f2.call(ColourSpec::HEADS_OTHER), "the head of \"Alice\" is filled \"#E2E2F0\"")
  end
end

# Which keys the shard will draw (07's tally: 106 keys, 104 once
# normalised -- `sequenceArrowColor` is `arrowColor`, and `monochrome`
# counts its two values once), and the values and contexts it refuses.
describe "the keys Skin draws" do
  check = ->(body : String) { PlantUML::Render::Skin.check(PlantUML.parse(ColourSpec.source(body))) }

  it "is the tally's drawn class, and every one reaches a role" do
    PlantUML::Render::Skin::DRAWN.size.should eq(104)
    special = %w(monochrome participant)
    (PlantUML::Render::Skin::DRAWN.to_a - PlantUML::Render::Skin::KEYS.keys - PlantUML::Render::Skin::ROOT.keys - special).should eq([] of String)
  end

  it "draws a kind's keys, a stereotype-qualified kind key, and neither what the tally left out nor a qualified non-kind key" do
    {"sequenceArrowColor" => true, "ArrowColor" => true, "participantBackgroundColor<<X>>" => true,
     "sequenceParticipant" => true, "actorBorderThickness" => false, "actorRoundCorner" => false,
     "participantStereotypeFontColor" => true, "participantDiagonalCorner" => false, "arrowHeadColor" => false,
     "noteBorderStyle" => false, "hnoteRoundCorner" => false, "ArrowThickness<<X>>" => false,
     # A message tag (07 T146): the one qualified arrow key drawn.
     "ArrowColor<<X>>" => true}.each do |key, drawn|
      PlantUML::Render::Skin.drawn?(key).should eq(drawn)
    end
  end

  it "refuses a value no role draws, naming key and value" do
    {"skinparam ArrowColor red-blue"        => "skinparam ArrowColor red-blue",
     "skinparam ArrowThickness thick"       => "skinparam ArrowThickness thick",
     "skinparam participantBorderStyle 5;2" => "skinparam participantBorderStyle 5;2",
     "skinparam monochrome maybe"           => "skinparam monochrome maybe",
     "skinparam sequenceParticipant bold"   => "skinparam sequenceParticipant bold",
     "skinparam legendBorderRoundCorner -1" => "skinparam legendBorderRoundCorner -1"}.each do |line, reason|
      expect_raises(PlantUML::Render::Refused, reason) { check.call("#{line}\nA -> B") }
    end
  end

  it "refuses RoundCorner where it bends a path, naming the element, and only there" do
    {"note left of A : n" => "a note", "group g\nA -> B\nend" => "a group", "ref over A : r" => "a ref"}.each do |body, what|
      expect_raises(PlantUML::Render::Refused, "skinparam RoundCorner with #{what}") { check.call("skinparam RoundCorner 20\nA -> B\n#{body}") }
    end
    check.call("skinparam RoundCorner 20\nA -> B\nhnote over A : h\nrnote over B : r\n== d ==\nbox \"b\"\nparticipant C\nend box")
    check.call("A -> B\nnote left of A : n")
  end
end

# burl-ff, 2026-10-11: the SVG writer interpolated Paint, Stroke, Text,
# Group and Document strings raw, so `Paint.new(fill: %(#FF0000"/><rect
# …))` wrote an element. Once a colour can come from the source (this
# slice), that is reachable. Two layers, each with its own control: the
# display list takes only a colour the oracle draws, and the writer
# escapes every attribute value whatever reaches it. A valid colour
# draws at both.
describe "a colour that would break out of its attribute" do
  attack = %(#FF0000"/><rect x="0" y="0" width="9" height="9)

  it "is refused by the display list, wherever a colour goes, naming it" do
    expect_raises(PlantUML::Render::Refused, "a colour") { PlantUML::Render::DL::Colour.new(attack) }
    expect_raises(PlantUML::Render::Refused, "a colour") { PlantUML::Render::DL::Paint.new(fill: attack) }
    expect_raises(PlantUML::Render::Refused, "a colour") { PlantUML::Render::DL::Stroke.new(attack, 1.0) }
    expect_raises(PlantUML::Render::Refused, "a colour") { PlantUML::Render::DL::Text.new("t", 0.0, 0.0, 13.0, nil, fill: attack) }
    expect_raises(PlantUML::Render::Refused, "a colour") { PlantUML::Render::DL::Document.new(10, 10, [] of PlantUML::Render::DL::Prim, background: attack) }
  end

  it "is refused by name from a skinparam, before anything is laid out" do
    src = ColourSpec.source("skinparam ArrowColor #{attack}\nA -> B")
    expect_raises(PlantUML::Render::Refused, "skinparam ArrowColor #FF0000\"/><rect") { PlantUML::Render::Skin.check(PlantUML.parse(src)) }
  end

  it "while every colour the oracle draws goes into the list as the oracle writes it" do
    {"red" => "#FF0000", "#abc" => "#AABBCC", "Navy" => "#000080", "transparent" => "none"}.each do |written, drawn|
      PlantUML::Render::DL::Paint.new(fill: written).fill.not_nil!.value.should eq(drawn)
    end
  end

  it "comes out escaped from the writer in every other attribute, and the picture holds only what was drawn" do
    sneak = %(x"/><rect width="9" height="9"/><g class="y)
    items = [PlantUML::Render::DL::Group.new([PlantUML::Render::DL::Text.new("t", 1.0, 2.0, 13.0, 4.0, family: sneak, style: sneak, decoration: sneak)] of PlantUML::Render::DL::Prim, klass: sneak)] of PlantUML::Render::DL::Prim
    svg = PlantUML::Render::Svg.serialise(PlantUML::Render::DL::Document.new(10, 10, items, kind: sneak, background: "red"))
    svg.should_not contain(%("/><rect))
    svg.should contain("x&quot;/&gt;&lt;rect width=&quot;9&quot;")
    kinds = [] of String
    OracleSvg.parse(svg).each_descendant { |n| kinds << n.name }
    kinds.should eq(%w(defs g g text))
    svg.should contain("background:#FF0000;")
  end

  it "draws a valid colour through the writer exactly as before" do
    items = [PlantUML::Render::DL::Rect.new(1.0, 2.0, 3.0, 4.0, PlantUML::Render::DL::Paint.new(fill: "red", stroke: PlantUML::Render::DL::Stroke.new("#ABC", 0.5)))] of PlantUML::Render::DL::Prim
    PlantUML::Render::Svg.serialise(PlantUML::Render::DL::Document.new(10, 10, items)).should contain(
      %(<rect fill="#FF0000" height="4" style="stroke:#AABBCC;stroke-width:0.5;" width="3" x="1" y="2"/>))
  end
end

# Item 4: the shard draws 07's cosmetic rows (plan 318 slice 8), against
# the oracle's own SVG (1.2026.3, teoz, recorded 2026-10-11). Where the
# oracle's geometry is the shard's, byte for byte, its `<?plantuml ...?>`
# instructions cut; where a destroy or an else follows 1.2026.8 (ruling
# I), paint for paint, element by element, titles and background
# included. The top-level ones are also the PDF's: `plantumlChecks.plantuml-pdf-
# raster` rasterises each against its SVG.
describe "the shard's SVG under 07's cosmetic skinparams" do
  {
    "colour-arrow" => ColourSpec::ARROW, "colour-arrow-style" => ColourSpec::ARROW_STYLE, "colour-notes" => ColourSpec::NOTES,
    "colour-group" => ColourSpec::GROUP, "colour-heads" => ColourSpec::HEADS, "colour-heads-control" => ColourSpec::HEADS_OTHER,
    "colour-background" => ColourSpec::BACKGROUND, "colour-transparent" => ColourSpec::TRANSPARENT,
    "colour-divider-ref" => ColourSpec::DIVIDER_REF, "colour-box-legend" => ColourSpec::BOX_LEGEND, "colour-fonts" => ColourSpec::FONTS,
    "colour-note-inline" => ColourSpec::NOTE_INLINE,
  }.each do |file, body|
    it "draws #{file} byte for byte as 1.2026.3 did" do
      RenderProvenanceSpec.beside(ColourSpec.fixture(file), ColourSpec.shard(body)).should eq(File.read(ColourSpec.fixture(file)))
    end
  end

  # Two long names put enough underline on the page for the PDF raster
  # check to see one go missing (4 short names: 0.00100 without it, at
  # the 0.001 limit; these: 0.00719 without, 0.00027 with). Their widths
  # round in the 4th decimal (`textLength` 202.7751 against 202.7752).
  it "draws colour-underline as the oracle did, to three decimals, and painted alike" do
    svg, recorded = RenderProvenanceSpec.beside(ColourSpec.fixture("colour-underline"), ColourSpec.shard(ColourSpec::UNDERLINE)), File.read(ColourSpec.fixture("colour-underline"))
    SvgGeometry.difference(recorded, svg).should be_nil
    SvgGeometry.paint_difference(recorded, svg).should be_nil
  end

  # Its widths round in the 4th decimal, as colour-underline's do.
  it "draws colour-stereotype as the oracle did, to three decimals, and painted alike" do
    svg, recorded = RenderProvenanceSpec.beside(ColourSpec.fixture("colour-stereotype"), ColourSpec.shard(ColourSpec::STEREOTYPE)), File.read(ColourSpec.fixture("colour-stereotype"))
    SvgGeometry.difference(recorded, svg).should be_nil
    SvgGeometry.paint_difference(recorded, svg).should be_nil
    g = ColourSpec.oracle("colour-stereotype", ColourSpec::STEREOTYPE)
    ["the head of \"P\" is filled \"#FF0000\"", "the head of \"Q\" is filled \"#AABBCC\"",
     "the stereotype of the head of \"P\" is filled \"#0000FF\"", "the text of the head of \"P\" is filled \"#000000\"",
     "the text of the head of \"S\" is underlined"].each { |s| ColourSpec.step(g, s) }
  end

  # Six pages recorded from 1.2026.10 (plan 1354, 2026-11-17), each held
  # to it in geometry and in paint. Both read the recording without the
  # group border 1.2026.10 draws twice (`without_body_frames`), and paint
  # is compared by value (`SvgGeometry.paint_value`).
  ColourSpec::TARGET_PAGES.each do |file, body|
    it "draws #{file} as 1.2026.10 does" do
      SvgGeometry.difference(File.read(ColourSpec.fixture(file)), ColourSpec.shard(body), drop_body_frames: true).should be_nil
    end

    it "paints #{file} as 1.2026.10 does, element for element" do
      SvgGeometry.paint_difference(File.read(ColourSpec.fixture(file)), ColourSpec.shard(body), drop_body_frames: true, by_value: true).should be_nil
    end
  end

  # Each reading `by_value` makes keeps the value: a real difference of
  # each kind still reads as one, and so does a miter pair that is not
  # exactly the jar's.
  describe "paint by value" do
    recorded = File.read(ColourSpec.fixture("colour-group-else"))
    shard = ColourSpec.shard(ColourSpec::GROUP_ELSE)
    differs = ->(svg : String) { SvgGeometry.paint_difference(svg, shard, drop_body_frames: true, by_value: true) }

    it "reads the recording as the shard's paint" do
      differs.call(recorded).should be_nil
    end

    it "still tells a three-digit colour that is another colour" do
      recorded.should contain(%(fill="#EFE"))
      differs.call(recorded.sub(%(fill="#EFE"), %(fill="#EFF"))).should_not be_nil
    end

    # The else line: the first `#F00` stroke is the border drawn twice,
    # which the reading drops.
    it "still tells a stroke in three digits that is another colour" do
      line = "stroke:#F00;stroke-width:1;stroke-dasharray:2,2;"
      recorded.should contain(line)
      differs.call(recorded.sub(line, line.sub("#F00", "#F01"))).should_not be_nil
    end

    it "still tells an opacity that is another number" do
      recorded.should contain(%(fill-opacity="0"))
      differs.call(recorded.sub(%(fill-opacity="0"), %(fill-opacity="0.5"))).should_not be_nil
    end

    it "still tells another family on the enclosing <g>" do
      recorded.should contain(%(<g font-family="sans-serif"))
      differs.call(recorded.sub(%(<g font-family="sans-serif"), %(<g font-family="serif"))).should_not be_nil
    end

    it "reads a polygon's miter join as written, so any other join or limit differs" do
      recorded.should contain("stroke-linejoin:miter;stroke-miterlimit:10;")
      differs.call(recorded.sub("stroke-miterlimit:10;", "stroke-miterlimit:4;")).should_not be_nil
      differs.call(recorded.sub("stroke-linejoin:miter;", "stroke-linejoin:round;")).should_not be_nil
      differs.call(recorded.sub("stroke-linejoin:miter;stroke-miterlimit:10;", "")).should_not be_nil
    end
  end

  # colour-lifeline's Bob is destroyed before a delay: 1.2026.3 draws his
  # lifeline on past it in two pieces, the shard ends it at the destroy
  # (ruling I's cut), so the elements do not pair. Its paint is read
  # instead through the same steps the oracle's SVG passed above.
  it "paints colour-lifeline's lifelines, delay, cross and bar as the oracle did, read through the steps" do
    d = PlantUML.parse(ColourSpec.source(ColourSpec::LIFELINE))
    g = OracleGeometry.new(OracleSvg.parse(ColourSpec.shard(ColourSpec::LIFELINE)), d)
    ["the lifeline of \"Alice\" is stroked \"#FF0000\"", "the lifeline of \"Alice\" is stroked dashed 5,5",
     "the row of element 7 is stroked \"#FF0000\"", "the destroy cross of \"Bob\" is stroked \"#FF0000\"",
     "the activation bar of \"Carol\" at message 2 is filled \"#FFFF00\""].each { |s| ColourSpec.step(g, s) }
  end

  # The instrument's control, on the shard's side: the paint comparison
  # sees a colour that is wrong by one digit.
  it "would see a paint that differs" do
    svg = ColourSpec.shard(ColourSpec::KINDS)
    SvgGeometry.paint_difference(svg, svg.sub(%(fill="#FFDDDD"), %(fill="#FFDDDE"))).should_not be_nil
    SvgGeometry.paint_difference(svg, svg.sub("stroke-dasharray:7,7;", "")).should_not be_nil
  end

  # Every colour key the shard draws moves nothing: drawn with and without
  # them, the shard's SVGs agree to three decimals (an added body or
  # background rect aside, which `difference` counts).
  {"colour-arrow" => ColourSpec::ARROW, "colour-notes" => ColourSpec::NOTES, "colour-kinds" => ColourSpec::KINDS,
   "colour-divider-ref" => ColourSpec::DIVIDER_REF, "colour-box-legend" => ColourSpec::BOX_LEGEND,
   "colour-reverse-all" => ColourSpec::REVERSE_ALL}.each do |file, body|
    it "moves nothing with #{file}'s skinparams" do
      plain = body.lines.reject(&.starts_with?("skinparam ")).join('\n')
      diff = SvgGeometry.difference(ColourSpec.shard(plain), ColourSpec.shard(body))
      # Only a corner's radius may differ, and only where a RoundCorner key is set.
      (diff.nil? || (diff.includes?("rx") && body.includes?("RoundCorner"))).should be_true, diff
    end
  end
end

# The PDF follows the list (item 4): what the raster check cannot show
# on its own fixtures. `monochrome reverse` paints the canvas black with
# no rect drawn (the SVG's `background:` does it), and an underline is a
# filled rect under the run, 0.05 em thick, its centre 0.1 em below the
# baseline (Noto Sans's `post`). Each beside a plain page as its control.
describe "the PDF of 07's cosmetic skinparams" do
  pdf = ->(body : String) do
    b = PlantUML::PDF.from_list(PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(ColourSpec.source(body)))))
    String.build { |io| b.each { |c| io << c.chr } }
  end

  it "paints monochrome reverse's black canvas, and no canvas on a white page" do
    pdf.call("skinparam monochrome reverse\nAlice -> Bob : hi").should contain("q\n0 0 0 rg 0 0 115 138 re f\nQ\n")
    pdf.call("Alice -> Bob : hi").should_not contain("0 0 115 138 re f")
  end

  it "underlines a participant's name under sequenceParticipant underline, and nothing without it" do
    under = pdf.call("skinparam sequenceParticipant underline\nAlice -> Bob : hi")
    # Alice's head name: x 17, baseline 31.9659 (138 - 31.9659 = 106.0341
    # up), 14 pt: 0.7 thick, its bottom 1.75 below the baseline.
    under.should contain("> Tj ET\n17 104.2841 30.7859 0.7 re f\n")
    under.scan(/ 0\.7 re f\n/).size.should eq(4)
    pdf.call("Alice -> Bob : hi").scan(/ 0\.7 re f\n/).size.should eq(0)
  end

  it "refuses a text decoration it does not draw, by name" do
    doc = PlantUML::Render::DL::Document.new(10, 10, [PlantUML::Render::DL::Text.new("t", 1.0, 2.0, 13.0, nil, decoration: "line-through")] of PlantUML::Render::DL::Prim)
    expect_raises(PlantUML::PDF::NotDrawn, "text-decoration line-through") { PlantUML::PDF.from_list(doc) }
  end
end

# 3b backlog line 2 (burl-3a, routed to slice 8): a bar's own `#colour`
# fills it; the geometry is an uncoloured bar's (k8a-k8c). Each against
# the oracle's SVG byte for byte (1.2026.3, teoz, recorded 2026-10-11).
describe "coloured activations" do
  {
    "colour-act-nested"      => "A -> B ++ #red : x\nB -> C ++ #00F : y\nC -> B ++ #abc : z\nB -> A : r",
    "colour-act-activate"    => "A -> B : x\nactivate B #lightblue #red\nB -> A : y",
    "colour-act-transparent" => "A -> B ++ #transparent : x\nB -> A : y",
    "colour-act-skin"        => "skinparam sequenceLifeLineBackgroundColor yellow\nA -> B ++ #red : x\nB -> B ++ : self\nB -> A : y",
    "colour-act-mono"        => "skinparam monochrome true\nA -> B ++ #red : x\nB -> A : y",
    "colour-act-delay"       => "A -> B ++ #red : x\n...\nB -> A : y",
  }.each do |file, body|
    it "draws #{body.inspect} byte for byte as 1.2026.3 did (#{file})" do
      RenderProvenanceSpec.beside(ColourSpec.fixture(file), ColourSpec.shard(body)).should eq(File.read(ColourSpec.fixture(file)))
    end
  end

  # A gradient never reaches the layout: the parser refuses it as syntax,
  # as the oracle does. `automatic` parses (it is an HColorSet name) and
  # crashes the oracle, so the layout refuses it.
  it "refuses an activation colour the oracle does not draw as one, naming it" do
    {"A -> B ++ #automatic : x\nB -> A : y"          => "a coloured activation #automatic",
     "A -> B : x\nactivate B #automatic\nB -> A : y" => "a coloured activation #automatic"}.each do |body, reason|
      expect_raises(PlantUML::Render::Refused, reason) { ColourSpec.shard(body) }
    end
    {"A -> B ++ #red-blue : x\nB -> A : y", "A -> B : x\nactivate B #red-blue\nB -> A : y"}.each do |body|
      PlantUML.parse(ColourSpec.source(body)).renderable?.should be_false
    end
  end
end

# The seven keys the oracle draws nothing for (`Skin::IGNORED`): each is
# accepted, and the shard's SVG with it is byte for byte its SVG without,
# which is 1.2026.8's plain picture (oracle/skinparam-noop-base.svg, recorded
# 2026-10-11) to three decimals. A key still refused is the control: it
# is not ignored, and the layout refuses it by name.
describe "skinparams measured to change nothing" do
  base = "actor Ac\nparticipant P <<S>>\nqueue Qu\ncollections Co\nAc -> P : hi\nP -> Qu ++ : go\n...\nQu --> Ac -- : ok\n" \
         "note left of Ac : a note\nhnote over P : an hnote\nrnote right of Qu : an rnote\nP -> P : self\nP -> Co"
  plain = ColourSpec.shard(base)

  it "draws the plain diagram as the oracle does" do
    SvgGeometry.difference(File.read(Path[__DIR__, "fixtures", "render", "oracle", "skinparam-noop-base.svg"]), plain).should be_nil
  end

  {"actorRoundCorner 20", "noteBorderStyle dashed", "noteRoundCorner 20", "hnoteStereotypeFontColor red",
   "arrowHeadColor red", "sequenceLifeLineBorderThickness 3", "queueDiagonalCorner 10"}.each do |kv|
    it "accepts skinparam #{kv} and draws exactly what it draws without it" do
      PlantUML::Render::Skin.ignored?(kv.split.first).should be_true
      ColourSpec.shard("skinparam #{kv}\n#{base}").should eq(plain)
    end
  end

  # `hyperlinkColor` colours a link's text on both versions (measured
  # 2026-10-11), so it is not ignored: it is drawn (11 S22), and a key
  # that draws something and is not drawn here is refused by name.
  it "still refuses a key that draws something, by name" do
    PlantUML::Render::Skin.ignored?("hyperlinkColor").should be_false
    PlantUML::Render::Skin.ignored?("actorBorderThickness").should be_false
    expect_raises(PlantUML::Render::Refused, "skinparam actorBorderThickness") { ColourSpec.shard("skinparam actorBorderThickness 3\n#{base}") }
  end
end

# The rest of 07's "no change" keys (plan 318, lane-puml-geom6,
# 2026-10-11), on a diagram that draws what each could reach: every
# glyph kind, a note of each shape, a self-message and a `newpage`. The
# measurement is in the fixtures: each version's SVG with all of them set
# is its plain SVG, both pages, but for the source instruction and, on
# 1.2026.9, the `data-source-line` of its wrapper groups, which the
# skinparam lines above the diagram move (`o3/`,
# `oracle/skinparam-noop-glyphs*.svg`). Each key was also measured
# alone, with the same result; `noteShadowing true`, the control, moves
# everything 3 right.
describe "the remaining skinparams measured to change nothing" do
  base = "actor Ac\nboundary Bd\ncontrol Ct\ndatabase Db\nentity En\nqueue Qu\nparticipant P\nAc -> Bd : hi\nCt -> Db : x\n" \
         "En -> Qu : y\nnote left of Ac : a note\nhnote over Bd : an hnote\nrnote right of Qu : an rnote\nP -> P : self\n" \
         "newpage\nAc -> Bd : p2"
  keys = {"boundaryRoundCorner 20", "controlRoundCorner 20", "databaseRoundCorner 20", "entityRoundCorner 20",
          "queueRoundCorner 20", "hnoteRoundCorner 20", "actorDiagonalCorner 10", "boundaryDiagonalCorner 10",
          "controlDiagonalCorner 10", "databaseDiagonalCorner 10", "entityDiagonalCorner 10", "hnoteDiagonalCorner 10",
          "rnoteDiagonalCorner 10", "noteDiagonalCorner 10", "rnoteStereotypeFontColor red", "noteShadowing false",
          "sequenceNewpageSeparatorColor red"}
  pages = ->(body : String) { PlantUML::Render::Svg.render_pages(PlantUML.parse(ColourSpec.source(body))) }
  fixture = ->(v : String, name : String) { File.read(Path[__DIR__, "fixtures", "render", v, "#{name}.svg"]).sub(/<\?plantuml-src [^?]*\?>/, "").gsub(/ data-source-line="\d+"/, "") }
  plain = pages.call(base)

  it "is, on each version, the plain picture with every one of them set" do
    {"o3", "oracle"}.each do |v|
      {"", "-p2"}.each do |p|
        fixture.call(v, "skinparam-noop-glyphs-all#{p}").should eq(fixture.call(v, "skinparam-noop-glyphs#{p}"))
      end
    end
  end

  it "draws the plain diagram's pages as the oracle does" do
    plain.size.should eq(2)
    {"", "-p2"}.each_with_index do |p, i|
      SvgGeometry.difference(fixture.call("oracle", "skinparam-noop-glyphs#{p}"), plain[i]).should be_nil
    end
  end

  keys.each do |kv|
    it "accepts skinparam #{kv} and draws exactly what it draws without it" do
      pages.call("skinparam #{kv}\n#{base}").should eq(plain)
    end
  end

  # 1.2026.8's separator on `A -> B : x` / `newpage` / `A -> B : y`,
  # measured 2026-10-11 under each key: from 10 to 66.046 at y 93.774.
  it "draws the page separator in the colours 1.2026.8 does" do
    {"" => "#181818", "skinparam sequenceNewpageSeparatorColor red\n" => "#181818", "skinparam ArrowColor red\n" => "#181818",
     "skinparam monochrome true\n" => "#181818", "skinparam monochrome reverse\n" => "#E7E7E7"}.each do |k, colour|
      svg = pages.call("#{k}A -> B : x\nnewpage\nA -> B : y").first
      svg.should contain(%(<line style="stroke:#{colour};stroke-width:0.5;stroke-dasharray:2,2;" x1="10" x2="66.0459" y1="93.7739" y2="93.7739"/>))
    end
  end

  it "refuses noteShadowing on, by name" do
    expect_raises(PlantUML::Render::Refused, "skinparam noteShadowing true") { pages.call("skinparam noteShadowing true\n#{base}") }
  end
end

# 1.2026.8 writes `#FF0000` as `#F00` and `#000000` as `#000`, so a rule
# keyed on the skin's colour read 0 note outlines (and grouped no arrows)
# off its SVG (burl-ff, 12 of seed 8008's sources). Both sides are read as
# six upper-case digits (`OracleGeometry.hex`). Over seed 8008's 200
# sources on 1.2026.8, 2026-10-11: 43 note reads and 62 arrow groupings
# failed before, 5 note reads after, each a note whose fill another
# element shares (a colour collision, loud, and not this). The fixture
# is seed 8008's p139 (oracle/reader-short-hex.svg).
describe "OracleGeometry on 1.2026.8's short hex" do
  it "reads a colour as six upper-case digits, and anything else as written" do
    {"#F00" => "#FF0000", "#f0a" => "#FF00AA", "#abcdef" => "#ABCDEF", "#ABCDEF" => "#ABCDEF",
     "none" => "none", "red" => "red", "#FF00" => "#FF00"}.each do |c, want|
      OracleGeometry.hex(c).should eq(want)
    end
    OracleGeometry.hex(nil).should be_nil
  end

  src = "skinparam NoteBackgroundColor #FF0000\nskinparam ArrowFontColor Green\nparticipant A\nparticipant B\nparticipant C\n...\n" \
        "note over B : n1\nA -> B ++ : act2\nB --> A -- : ret2\nref over C, A : r3\nA -> C : m4\n...\nnote right of B : side6"
  recorded = File.read(Path[__DIR__, "fixtures", "render", "oracle", "reader-short-hex.svg"])

  it "reads both notes and their fill off 1.2026.8's #F00" do
    g = OracleGeometry.new(OracleSvg.parse(recorded), PlantUML.parse(ColourSpec.source(src)))
    ["the note at element 8 is filled \"#FF0000\"", "the note at element 14 is filled \"#FF0000\"",
     "message 1's arrow is stroked \"#181818\""].each { |s| ColourSpec.step(g, s) }
  end

  # The control: a fill that is really another colour still reads as one.
  it "still tells a different colour apart" do
    other = recorded.gsub(%(fill="#F00"), %(fill="#F01"))
    other.should_not eq(recorded)
    g = OracleGeometry.new(OracleSvg.parse(other), PlantUML.parse(ColourSpec.source(src)))
    expect_raises(GeometrySteps::Failure, /0 note outlines/) { ColourSpec.step(g, "the note at element 8 is filled \"#FF0000\"") }
  end
end

# At `ArrowThickness 0.5` an arrow's line is the width of the delay's
# dotted lifeline piece, which teoz draws outside the lifeline groups in
# `#181818`: the rule grouped it as an arrow ("8 shapes, parser has 5";
# burl-ff's p205, p243, p352 of seed 8008, on both versions). A `1,4`
# line is never a message's. The fixture is p352 on 1.2026.3
# (o3/reader-delay-thin-arrow.svg).
describe "OracleGeometry at ArrowThickness 0.5 with a delay" do
  src = "skinparam ArrowThickness 0.5\nparticipant A\nparticipant B\nparticipant C\nC -> C : self0\nB -> C : m1\n...\n" \
        "B -> A ++ : act3\nA --> B -- : ret3\nnote right of B : side4\nB -> C : m5"

  it "reads every message, the delay's dotted pieces left out" do
    g = OracleGeometry.new(OracleSvg.parse(File.read(Path[__DIR__, "fixtures", "render", "o3", "reader-delay-thin-arrow.svg"])),
      PlantUML.parse(ColourSpec.source(src)))
    ["message 2's arrow is stroked 0.5 wide", "message 3's arrow is stroked 0.5 wide",
     "message 4's arrow is stroked dashed 2,2", "message 5's arrow is stroked 0.5 wide"].each { |s| ColourSpec.step(g, s) }
  end
end

# An inline `#colour` fills its note over the skin's, through both seams:
# F1 reads it off the oracle's own SVG (colour-note-inline, 1.2026.3),
# F2 off the layout, and a plain note keeps `noteBackgroundColor`.
describe "inline note colours" do
  steps = ["the note at element 4 is filled \"#FF0000\"", "the note at element 5 is filled \"#FF8800\"",
           "the note at element 6 is filled \"#ADD8E6\"", "the note at element 7 is filled \"none\"",
           "the note at element 8 is filled \"#FF8800\"", "the note at element 9 is filled \"#0000FF\""]

  it "reads each note's fill off the oracle's SVG (F1)" do
    g = ColourSpec.oracle("colour-note-inline", ColourSpec::NOTE_INLINE)
    steps.each { |s| ColourSpec.step(g, s) }
  end

  it "reads each note's fill off the layout (F2)" do
    d = PlantUML.parse(ColourSpec.source(ColourSpec::NOTE_INLINE))
    g = LayoutGeometry.new(PlantUML::Render::Layout.compute(d), d)
    steps.each { |s| ColourSpec.step(g, s) }
  end

  # Measured 2026-10-11 on both versions: red greys to #4C4C4C.
  it "greys an inline colour under monochrome" do
    svg = ColourSpec.shard("skinparam monochrome true\nA -> B : x\nnote over A #red : n")
    svg.should contain(%(fill="#4C4C4C"))
    svg.should_not contain(%(fill="#FF0000"))
  end
end
