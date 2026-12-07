require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"
require "./gherkin/reader"
require "./gherkin/layout_geometry"
require "./gherkin/oracle_geometry"
require "./svg_geometry"
require "./oracle_expected"

# Slice 1 of plan 318: two participants and one message, laid out by
# 08's model and drawn as the oracle draws it. The acceptance test is
# 08's own @oracle scenario for T1 p02, read out of the feature file by
# its title (line numbers move when other lanes edit 08). Its steps must
# hold of the shard through both seams Paul ruled for (decision F,
# "Both"): the layout itself, and the shard's SVG read back the way the
# oracle's SVG is.
module RenderSpec
  T1_TITLE = "The oracle's canvas is the body plus two head rows plus 10 on each side"

  def self.scenario(title : String) : Gherkin::Scenario
    path = Path[__DIR__, "..", "features", "08-layout.feature"].to_s
    Gherkin.read_file(path).scenarios.find(&.title.==(title)) || raise "08-layout.feature has no scenario #{title.inspect}"
  end

  def self.source(sc : Gherkin::Scenario) : String
    sc.steps.find(&.keyword.==("Given")).not_nil!.docstring.not_nil!
  end

  # Runs every geometry Then of the scenario against `g`; returns the
  # number run, so a test can see that the steps were not all skipped.
  def self.run(sc : Gherkin::Scenario, g : GeometrySteps::Geometry) : Int32
    ran = 0
    sc.steps.each do |s|
      next unless s.keyword == "Then"
      found = GeometrySteps.matching(s.text)
      raise "no geometry step for #{s}" unless found.size == 1
      d, m = found.first
      # A ref the oracle's SVG draws nowhere (a row) is the layout's to
      # answer, not the SVG's: OracleGeometry skips it.
      if g.is_a?(OracleGeometry) && (diagram = g.diagram)
        next if d.refs.any? { |i| OracleGeometry.static_reason(GeometrySteps.parse_ref(m[i]), diagram) }
      end
      d.body.call(g, m)
      ran += 1
    end
    ran
  end

  # Why a scenario's Thens cannot be read off any SVG, or nil.
  def self.svg_unreadable(sc : Gherkin::Scenario, d : PlantUML::Diagram) : String?
    sc.steps.each do |s|
      next unless s.keyword == "Then"
      GeometrySteps.refs_of(s.text).try &.each do |ref|
        if why = OracleGeometry.static_reason(ref, d)
          return why
        end
      end
    end
    nil
  end

  # Every @oracle scenario of 08 whose When ran the oracle as svg, whose
  # Thens are all geometry steps, and whose source slice 1 lays out.
  # Their numbers are the oracle's, recorded in the feature file, so
  # they hold of the shard without running the oracle.
  def self.slice1_oracle_scenarios : Array(Gherkin::Scenario)
    path = Path[__DIR__, "..", "features", "08-layout.feature"].to_s
    Gherkin.read_file(path).scenarios.select do |sc|
      next false unless sc.tag?("oracle") && sc.steps.any? { |s| s.text == "it is run through the oracle as svg" }
      next false unless sc.steps.select(&.keyword.==("Then")).all? { |s| GeometrySteps.matching(s.text).size == 1 }
      begin
        PlantUML::Render::Layout.compute(PlantUML.parse(source(sc)))
        true
      rescue PlantUML::Render::Refused
        false
      end
    end
  end
end

describe "08's @oracle geometry scenarios that the layout draws" do
  scenarios = RenderSpec.slice1_oracle_scenarios

  # The list is computed, so a refactor that stops it matching anything
  # would pass vacuously. Slice 1 made it 7 (08:47, 163, 179, 193, 247,
  # 291, 1367); slice 2 adds 6 (206 two-line label, 304 autonumber, 418
  # maxMessageSize, 480 self-loop, 496 self row, 542 found message).
  it "finds at least the thirteen slices 1 and 2 cover" do
    scenarios.size.should be >= 13
  end

  # Slice 3 names its own, since a refusal that swallowed one would only
  # shrink the list: the bars, creates and destroys, and the self-messages
  # at bars (T17, T20, T64-T67, T70).
  it "holds every scenario slice 3 draws" do
    slice3 = [
      "The oracle's activation bar is 10 pixels wide, centred on the lifeline",
      "The oracle nests bars 5 pixels apart",
      "The third level is centred 10 pixels right of the lifeline",
      "The oracle starts that bar 8 pixels below the head row",
      "The oracle draws a created head at the top of its row",
      "The oracle's destroy cross is 18 pixels across",
      "The oracle draws no cross for a destroy directly after an activation",
      "The oracle draws a bar opened and closed on one message 13 pixels tall",
      "The oracle draws a self ++ closed on the same self-message as a 13-pixel bar at the return leg",
      "The oracle draws a self ++ loop from the old bar's edge to 42 past the new one",
      "The oracle draws the third level's loop off its bar and grows the canvas from the deepest bar",
      "The oracle draws a self-message an activate follows off the bar it opens",
      "The oracle starts a self-message at a bar on the bar's edge and pushes the next column from it",
      "The oracle opens a bar attached to a self-message at the loop's return leg",
      "The oracle opens the bar of a ++ on the creating message on the created lifeline",
      "The oracle ends a destroyed participant's bar at the destroy's message",
      "The oracle draws no bar for an activation a destroy follows directly",
      "The oracle draws activate and deactivate on one message as the same 13-pixel bar",
      "The oracle ends arrows on bar edges and widens a leftward gap for both active ends",
      "The oracle's bar 50 pixels from another lifeline still belongs to its own",
      "The oracle centres a destroy at depth 2 on the inner bar and leaves the outer bar open",
      "The oracle runs a bar still open at a destroy to the bottom of the body",
      "The oracle counts a bar dropped with its destroy toward the reach of a self-message",
      "The oracle draws one cross for two destroys of one participant",
      "The oracle draws an unlabelled return as a 14-pixel row",
      "The oracle draws a return with no bar to close as a row of its own",
      "The oracle closes nested bars at their returns",
      "The oracle brings back the return leg of a self-message that closes an older bar",
      "The oracle draws -- on a self-message as a deactivate after it",
      "The oracle lands the return leg at the depth after the close",
      "The oracle centres a self-message's destroy cross on its return leg",
      "The oracle holds a leftward self-message off a column with bars by its reach",
      "The oracle grows the canvas for a leftward self-message at a bar",
      "The oracle draws a self-message an unmatched deactivate follows as a plain loop",
      "The oracle draws a bar opened after an unmatched deactivate and widens nothing for it",
      "The oracle draws a standalone activate after an attached unmatched deactivate from its line",
      "The oracle draws a standalone activate from its line when nothing was deactivated",
      "The oracle cuts an activation bar at a delay",
      "The oracle cuts an activation bar at each delay it crosses",
      "The oracle widens a group frame for a bar opened inside it",
      "The oracle starts a group frame left of a bar on its first column",
      "The oracle frames a group without a bar opened before it",
      "The oracle frames a group without a bar a message opened before it",
      "The oracle closes a bar at the return leg of the self-message a destroy attaches to",
      "The oracle draws no cross for a destroy on the message that opened and deactivated a bar",
      "The oracle draws a destroy before any message as its row and cross",
      "The oracle starts a bar re-activated before any message at the next message involving it",
      "The oracle ends a found message on the bar's edge and aligns its label off the lifeline",
      "The oracle starts a lost message to the left edge on the bar's edge and aligns its label off the lifeline",
      "The oracle starts a lost message to the right edge on the bar's edge and moves its label with it",
      "The oracle draws a return answering a found message back to the edge",
      "The oracle draws an activate and a deactivate line under defaultFontSize",
      "The oracle frames a participant activated by a lifeline command inside a group",
      "The oracle frames a group from the bar a self-message in it opens on the first column",
      "The oracle widens the canvas to three bars opened on one message",
      "The oracle ends an arrow on a bar its parallel partner opens",
      "The oracle opens a bar at its activate line when a message comes between it and the loose deactivate",
      "The oracle frames a bar a group opens on top of one already open at its own depth",
      "The oracle ends a bar closed on a message that opens one with the bar it opens",
      "The oracle draws a self ++-- as a self ++ closed at once",
      "The oracle pushes the column after nested groups only from the lifeline of a message that opens no bar",
      "The oracle sizes a divider with the trailing spaces it keeps",
      "The oracle puts a note right of a message clear of the bars on its right end",
    ]
    (slice3 - scenarios.map(&.title)).should eq([] of String)
  end

  # G2 (plan 318 3b backlog line 12), named for the same reason: refused,
  # it would leave the list rather than fail.
  it "holds G2's & pair inside a group" do
    scenarios.map(&.title).should contain("The oracle frames a & pair inside a group by both members")
    scenarios.map(&.title).should contain("The oracle draws overlapping & messages inside a group as written")
  end

  scenarios.each do |sc|
    d = PlantUML.parse(RenderSpec.source(sc))
    layout = PlantUML::Render::Layout.compute(d)
    it "#{sc.title} -- holds of the layout (F2)" do
      RenderSpec.run(sc, LayoutGeometry.new(layout, d)).should be > 0
    end
    # A ref no SVG draws (a non-delay row, T43) is read off the layout
    # only: the oracle check pends it for the same reason
    # (`oracle_features.cr`, `OracleGeometry.static_reason`).
    if why = RenderSpec.svg_unreadable(sc, d)
      pending "#{sc.title} -- holds of the shard's SVG (F1): #{why}" do
      end
    else
      it "#{sc.title} -- holds of the shard's SVG (F1)" do
        svg = OracleSvg.parse(PlantUML::Render::Svg.render(layout))
        RenderSpec.run(sc, OracleGeometry.new(svg, d)).should be > 0
      end
    end
  end
end

describe PlantUML::Render::Layout do
  sc = RenderSpec.scenario(RenderSpec::T1_TITLE)
  source = RenderSpec.source(sc)
  diagram = PlantUML.parse(source)
  layout = PlantUML::Render::Layout.compute(diagram)
  svg = PlantUML::Render::Svg.render(layout)

  it "is the scenario T1 p02 is: Alice -> Bob : hello, under teoz" do
    source.should eq("@startuml\n!pragma teoz true\nAlice -> Bob : hello\n@enduml")
  end

  it "lays T1 p02 out at 117 by 138" do
    {layout.width_px, layout.height_px}.should eq({117, 138})
  end

  it "holds 08's T1 p02 steps of the layout (F2)" do
    RenderSpec.run(sc, LayoutGeometry.new(layout, diagram)).should eq(2)
  end

  it "holds 08's T1 p02 steps of the shard's SVG, read as the oracle's is (F1)" do
    RenderSpec.run(sc, OracleGeometry.new(OracleSvg.parse(svg), diagram)).should eq(2)
  end

  # The numbers T1 p02 records (08-layout.md, T1), to three decimals:
  # lifelines at 32.393 and 86.332 from 44.068 to 93.774, heads 44.786
  # and 40.18 wide, the arrow at 75.774 from 32.393 to its tip 84.332,
  # the label at 39.393.
  it "places T1 p02's lifelines, heads, arrow and label where the oracle does" do
    a, b = layout.columns
    {a.x, b.x, a.top, a.bottom}.map(&.round(3)).should eq({32.393, 86.332, 44.068, 93.774})
    {a.head.w, b.head.w, b.head.x}.map(&.round(3)).should eq({44.786, 40.18, 66.242})
    m = layout.messages.first
    {m.y, m.shaft[0], m.tip_x}.map(&.round(3)).should eq({75.774, 32.393, 84.332})
    m.texts.first.x.round(3).should eq(39.393)
    m.texts.first.y.round(3).should eq(69.965)
  end

  # The label's box on the layout (F2): from its tile's top + 4 (A5's
  # label offset, 52.068 + 4) for one 13-pt line, across `hello`.
  it "reads T1 p02's label box on the layout as one line from 56.068" do
    box = LayoutGeometry.new(layout, diagram).box!(GeometrySteps.parse_ref("message 1's label"))
    {box.x!.lo, box.x!.hi, box.y!.lo, box.y!.hi}.map(&.round(3)).should eq({39.393, 69.332, 56.068, 73.774})
  end

  # The oracle's own SVGs, recorded 2026-10-04 and -05 off PlantUML
  # 1.2026.3 / 208af3a with its two `<?plantuml ...?>` instructions cut,
  # which are the oracle naming itself. The shard draws THESE byte for
  # byte, which is stronger than decision G asks (three decimals) and is
  # not true in general: over 175 random diagrams, 853 lines differed in
  # the 4th decimal (burl-ff, slice 1), and summing advances in float32
  # fixed one case in six, so the cause is not known. Three decimals is
  # the claim; `OracleRender::CORPUS` holds it where a fixture cannot.
  # The second fixture holds what T1 does not: an arrow pointing left
  # (tip, shaft and label offsets) and a dotted line.
  {
    "t1-p02.svg"              => "Alice -> Bob : hello",
    "dotted-leftward.svg"     => "A <-- B : dotted back",
    "self-loop.svg"           => "A -> A : x\nA -> B",
    "self-leftward-first.svg" => "A <- A : leftmost loop",
    "edges.svg"               => "participant A\nparticipant B\nB ->] : far\n[--> A : dotted",
    "autonumber-lines.svg"    => "autonumber\nA -> A : x\\ny\nA -> B : first\\nsecond",
    "wrapped.svg"             => "skinparam maxMessageSize 200\nA -> B : short label fits",
    "align-center.svg"        => "skinparam sequenceMessageAlign center\nparticipant A\nparticipant B\nparticipant C\nA -> C : x\nC -> A : y\nA -> A : s",
    "below-arrow.svg"         => "skinparam responseMessageBelowArrow true\nA -> B : x\nA <-- B : y\nB --> A : z\nB <- B : s",
    "parallel.svg"            => "A -> B : one\n& C -> D : a two\\nline\nA -> D : after",
    "parallel-touch.svg"      => "A -> B : x\n& B -> C : y",
    "empty-line.svg"          => "A -> B : x\\n\\ny",
    "align-center-lines.svg"  => "skinparam sequenceMessageAlign center\nA -> B : two\\nlines\nB -> A : y",
    "align-right.svg"         => "skinparam sequenceMessageAlign right\nA -> B : x\nB -> A : y",
    "align-direction.svg"     => "skinparam sequenceMessageAlign direction\nA -> B : x\nB -> A : y",
    "align-reverse.svg"       => "skinparam sequenceMessageAlign reversedirection\nA -> B : x\nB -> A : y",
    "self-last.svg"           => "A -> B\nB -> B : loop on the last",
    "en-dash.svg"             => "A -> B : one–two–three–four–five",
    "hide-footbox.svg"        => "A -> B : x\nhide footbox",
    "hide-unlinked.svg"       => "hide unlinked\nparticipant Idle\nA -> B : hi",
    "hide-stereotype.svg"     => "hide stereotype\nparticipant A <<S>>\nA -> B : hi",
    # A visible stereotype at a font size, byte for byte (most stereotype
    # heads land a 4th decimal off: `render_heads_spec.cr`).
    "stereotype-font-size.svg"    => "skinparam participantFontSize 20\nparticipant Foo <<S>>\nFoo -> X : hi",
    "hide-unlinked-group.svg"     => "hide unlinked\nparticipant A\nparticipant C\nparticipant B\ngroup g\nA -> B : hi\nend",
    "hide-unlinked-divider.svg"   => "hide unlinked\nparticipant A\nparticipant C\nparticipant B\nA -> B : hi\n== divider ==\nA -> B : again",
    "hide-unlinked-actor.svg"     => "hide unlinked\nactor Idle\nA -> B : hi",
    "skinparam-footbox-hide.svg"  => "skinparam footbox hide\nA -> B : x",
    "found-short.svg"             => "participant A\nparticipant B\n[-> B : f",
    "found-autonumber.svg"        => "autonumber\nparticipant A\nparticipant B\n[-> B : f",
    "lost-center.svg"             => "skinparam sequenceMessageAlign center\nparticipant A\nparticipant B\nparticipant C\nA ->] : x",
    "lost-right.svg"              => "skinparam sequenceMessageAlign right\nparticipant A\nparticipant B\nparticipant C\nA ->] : x",
    "direction-lines.svg"         => "skinparam sequenceMessageAlign direction\nparticipant A\nparticipant B\nparticipant C\nC -> A : two\\nlonger line",
    "self-center-lines.svg"       => "skinparam sequenceMessageAlign center\nA -> A : two\\nlines\nA -> B : x",
    "wrap-message-width.svg"      => "skinparam wrapMessageWidth 60\nAlice -> Bob : hello world wraps here\nBob --> Alice : ok",
    "wrap-width-wins.svg"         => "skinparam wrapWidth 60\nskinparam wrapMessageWidth 200\nAlice -> Bob : hello world wraps here\nBob --> Alice : ok",
    "wrap-message-width-wins.svg" => "skinparam maxMessageSize 200\nskinparam wrapMessageWidth 60\nAlice -> Bob : hello world wraps here\nBob --> Alice : ok",
    "message-padding-1.svg"       => "skinparam SequenceMessagePadding 10\nAlice -> Bob : hello world\nBob --> Alice : ok",
    "message-padding-2.svg"       => "skinparam SequenceMessageMargin 10\nAlice -> Bob : hello world\nBob --> Alice : ok",
    "message-padding-3.svg"       => "skinparam SequenceMessagePadding 10\nAlice -> Alice : self\\ntwo\nAlice -> Bob",
    "message-padding-4.svg"       => "skinparam SequenceMessagePadding 6\nautonumber\nAlice -> Bob : one\n[-> Alice : in\nAlice ->] : out",
    "message-padding-5.svg"       => "skinparam SequenceMessagePadding 8\nskinparam responseMessageBelowArrow true\nAlice <-- Bob : under",
    "message-padding-6.svg"       => "skinparam SequenceMessageMargin 5\nskinparam sequenceMessageAlign right\nAlice -> Bob : r\\nlonger line",
    "message-padding-7.svg"       => "skinparam SequenceMessagePadding 4\nskinparam maxMessageSize 60\nAlice -> Bob : wrap these words here",
    "message-padding-8.svg"       => "skinparam SequenceMessagePadding 10\nAlice -> Alice\nAlice -> Bob\n[-> Bob",
    "message-padding-9.svg"       => "skinparam SequenceMessagePadding 0\nAlice -> Bob : hi",
    # Boxes (§8.12) where 1.2026.3 and 1.2026.8 agree: no box is last.
    "box-first.svg"        => "box \"one\"\nparticipant A\nparticipant B\nend box\nparticipant C\nA -> C : x",
    "box-nested-first.svg" => "box \"outer\"\nbox \"inner\"\nparticipant A\nend box\nparticipant B\nend box\nparticipant C\nA -> C : x",
    "box-nested-last.svg"  => "box \"outer\"\nparticipant A\nbox \"inner\"\nparticipant B\nend box\nend box\nparticipant C\nA -> C : x",
    "box-found-lost.svg"   => "box \"f\"\nparticipant A\nend box\nparticipant B\n[-> A : found\nA ->] : lost",
    "box-hide-footbox.svg" => "hide footbox\nbox \"h\"\nparticipant A\nend box\nA -> B : x",
    # A legend, byte for byte (most legends land a 4th decimal off).
    "legend-right-hide-footbox.svg" => "hide footbox\nA -> B : hi\nlegend right\nhello\nendlegend",
  }.each do |file, body|
    it "draws #{body.inspect} byte for byte as 1.2026.3 did (#{file})" do
      recorded = File.read(Path[__DIR__, "fixtures", "render", file])
      d = PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")
      RenderProvenanceSpec.beside(file, PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d))).should eq(recorded)
    end
  end

  # A hidden participant has no events, so no bar or cross can need its
  # column: slice 3 walks the drawn columns only (burl-fb, slice 5).
  # T75, T77: a cross per message destroys attach to, one for two on the
  # same message (the cross ref refuses two crosses, so this reads them).
  it "draws a cross per message destroys attach to" do
    two = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nA -> B : x\ndestroy B\nA -> B : y\ndestroy B\n@enduml"))
    PlantUML::Render::ActivationGeometry.crosses(two).map(&.y).should eq(two.messages.map(&.y))
    one = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nA -> B : y\ndestroy B\ndestroy B\n@enduml"))
    PlantUML::Render::ActivationGeometry.crosses(one).size.should eq(1)
  end

  # T183 (probes r02, r03): a `deactivate` between the message and the ref
  # closes the bar, so the destroy after the ref is drawn, with no cross,
  # rather than refused at a bar. The 08 scenarios cannot say so: a source
  # the layout refuses drops out of their shard runs instead of failing.
  {
    "@startuml\nA -> B ++ : m\ndeactivate B\nref over A, B : r\ndestroy B\n@enduml"          => 13.0,
    "@startuml\nactivate B\nA -> B : m\ndeactivate B\nref over A, B : r\ndestroy B\n@enduml" => 23.706,
  }.each do |src, bar|
    it "draws #{src.lines[1..-2].join(" / ")} with no cross and its bar closed at the message" do
      layout = PlantUML::Render::Layout.compute(PlantUML.parse(src))
      PlantUML::Render::ActivationGeometry.crosses(layout).should be_empty
      PlantUML::Render::ActivationGeometry.bars(layout).map(&.rect.h.round(3)).should eq([bar])
    end
  end

  # T199: a destroy hidden from 1.2026.8 by a gap, a ref or a merged note
  # ends the innermost bar where the lifeline is cut, at the destroy line,
  # with no cross; an outer bar runs on to the body's foot. Each {y, h} is
  # the jar's (b1-b3, p02-p12, r01; burl-support's dc2 and c3d, where a
  # `deactivate` in the destroy's run ends both bars 5 below the cut; d3 and
  # d7, a hidden destroy on a self-message that opens or closes the bar
  # itself, which the self-message refusal must leave drawn). The merged
  # `/` note's row was re-run on 1.2026.10, plan 1354 M4 (2026-11-17): the
  # `/` warning's banner puts its bar at 73.709 (1.2026.8: 52.068).
  {
    "participant C\nB -> B : s\nactivate B\n|||\ndestroy B"                                                               => [{88.774, 33.0}],
    "participant C\nactivate B\nB -> B : s\ndeactivate B\n|||\ndestroy B"                                                 => [{52.068, 23.706}],
    "participant C\nactivate B\nB -> B : s\ndeactivate B\nref over A : r\ndestroy B"                                      => [{52.068, 23.706}],
    "participant C\nA -> B ++ : m\nA -> B ++ : m2\nref over A : r\ndeactivate B\ndestroy B"                               => [{75.774, 93.756}, {107.48, 62.05}],
    "participant C\nA -> B ++ : m\nA -> B ++ : m2\n|||\ndeactivate B\ndestroy B"                                          => [{75.774, 69.706}, {107.48, 38.0}],
    "participant C\nA -> B ++ : m\nA -> B ++ : m2\nA -> B ++ : m3\nref over A : r\ndeactivate B\ndeactivate B\ndestroy B" => [{75.774, 125.462}, {107.48, 93.756}, {139.186, 62.05}],
    "activate B\nA -> B : x\nref over A, B : r\ndestroy B"                                                                => [{52.068, 80.756}],
    "A -> B ++ : x\nref over A, B : r\ndestroy B"                                                                         => [{75.774, 57.05}],
    "activate B\nA -> B : x\nnote over A : a\n/ note over B : b\ndestroy B"                                               => [{73.709, 69.412}],
    "A -> B ++ : x\n|||\ndestroy B"                                                                                       => [{75.774, 33.0}],
    "A -> B ++ : x\n||45||\ndestroy B"                                                                                    => [{75.774, 53.0}],
    "activate B\nA -> B ++ : x\nref over A, B : r\ndestroy B"                                                             => [{52.068, 90.756}, {75.774, 57.05}],
    "A -> B ++ : x\nref over A : r\nref over A : s\ndestroy B\nA -> A : y"                                                => [{75.774, 106.1}],
    "activate B\nA -> B ++ : x\n|||\ndestroy B\nA -> A : y"                                                               => [{52.068, 111.412}, {75.774, 33.0}],
    "A -> B ++ : m\n|||\ndeactivate B\ndestroy B"                                                                         => [{75.774, 38.0}],
  }.each do |body, bars|
    it "draws #{body.lines.join(" / ")} with no cross, its bar ended at the destroy line (T199)" do
      layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant B\n#{body}\n@enduml"))
      PlantUML::Render::ActivationGeometry.crosses(layout).should be_empty
      PlantUML::Render::ActivationGeometry.bars(layout).map { |b| {b.rect.y.round(3), b.rect.h.round(3)} }.should eq(bars)
    end
  end

  # T186 (probe na1): a note right of B between a `|||` gap and an
  # `activate B` clears the bar that activate opens (A12a), and the bar
  # starts under the note, at the activate's own tile. The 08 scenarios
  # cannot say so: a source the layout refuses drops out of their shard
  # runs instead of failing.
  it "draws a note right of B between a ||| gap and an activate B clear of B's bar (T186 na1)" do
    layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m\n|||\nnote right of B : n\nactivate B\nB -> A : r\n@enduml"))
    PlantUML::Render::ActivationGeometry.bars(layout).map { |b| {b.rect.x.round(3), b.rect.y.round(3), b.rect.h.round(3)} }.should eq([{52.628, 146.48, 41.706}])
    PlantUML::Render::Svg.render(layout).should match(/ d="M67\.628,113\.77\d* /)
  end

  # T111-T113 (1.2026.8; 1.2026.3 draws none of these crosses, and the cross
  # ref refuses two): a deactivate and a destroy on one message put the cross
  # where the bars left open say, {dx from the lifeline, y}.
  {
    "A -> B ++ : x\nA -> B ++ : x2\nA -> B : y\ndeactivate B\ndestroy B\nA -> C : z"                => [{0.0, 139.186}],
    "A -> B ++ : w\nA -> B ++ : x\nA -> B ++ : x3\nA -> B : y\ndeactivate B\ndestroy B\nA -> C : z" => [{5.0, 170.892}, {10.0, 170.892}],
    "A -> B ++ : w\nB -> B : s\ndeactivate B\ndestroy B"                                            => [{0.0, 107.48}],
  }.each do |body, want|
    it "draws the crosses of #{body.inspect} as 1.2026.8 does" do
      layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml"))
      c = layout.context.column("B").x
      PlantUML::Render::ActivationGeometry.crosses(layout).map { |x| {(x.x - c).round(3), x.y.round(3)} }.should eq(want)
    end
  end

  # No bar ref reads an initial bar, so these read the bars, as {y, h}.
  initial_bars = ->(body : String) do
    layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nparticipant A\nparticipant B\n#{body}\nA -> B : x\n@enduml"))
    PlantUML::Render::ActivationGeometry.bars(layout).map { |b| {b.rect.y.round(3), b.rect.h.round(3)} }
  end

  # T114: a bar opened and destroyed before any message is not drawn; with a
  # second activate the outer bar stays (probe i6e), the control that bars
  # are read.
  it "draws no bar for an activate and a destroy before any message" do
    initial_bars.call("activate B\ndestroy B").should be_empty
    initial_bars.call("activate B\nactivate B\ndestroy B").should eq([{52.068, 59.706}])
  end

  # T115: an activate and a deactivate before any message draw a 10 by 5 bar,
  # in both versions; i7h: a second pair adds nothing, its restart closed
  # before the message it would start at.
  it "draws a 5-pixel bar for an activate and a deactivate before any message" do
    initial_bars.call("activate B\ndeactivate B").should eq([{52.068, 5.0}])
    initial_bars.call("activate B\ndeactivate B\nactivate B\ndeactivate B").should eq([{52.068, 5.0}])
  end

  # T132 (1.2026.8): a loose or restarted bar whose start message opens a
  # bar of its own is passed over; only that bar is drawn, as {level, y}.
  # The bar ref reads the inner bar either way, so this reads them all.
  {"A -> A : q\ndeactivate B\nactivate B\nA -> B ++ : y\nB -> A : w" => [{2, 120.48}],
   "activate B\ndeactivate B\nactivate B\nA -> B ++ : y\nB -> A : z" => [{1, 52.068}, {2, 75.774}]}.each do |body, want|
    it "passes over the loose bar of #{body.inspect}" do
      layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nparticipant A\nparticipant B\n#{body}\n@enduml"))
      PlantUML::Render::ActivationGeometry.bars(layout).map { |b| {b.level, b.rect.y.round(3)} }.should eq(want)
    end
  end

  # The control for the newpage refusal: pages with no create still draw,
  # two of them.
  it "still draws a newpage diagram with no create" do
    PlantUML::Render::Svg.render_pages(PlantUML.parse("@startuml\nA -> B : x\nnewpage\nA -> B : y\n@enduml")).size.should eq(2)
  end

  # T123, T124 (1.2026.8 pages, ruling I): each page clips the bars, as
  # {y, h}, and shows the crosses centred on it, as y.
  it "clips bars and crosses to each page of a newpage diagram" do
    page = ->(body : String, n : Int32) do
      layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml"), page: n)
      {PlantUML::Render::ActivationGeometry.bars(layout).map { |b| {b.rect.y.round(3), b.rect.h.round(3)} },
       PlantUML::Render::ActivationGeometry.crosses(layout).map(&.y.round(3))}
    end
    bars = "A -> B ++ : x\nnewpage\nA -> B : y\nB -> A -- : z"
    page.call(bars, 0).should eq({[{75.774, 30.0}], [] of Float64})
    page.call(bars, 1).should eq({[{44.068, 76.412}], [] of Float64})
    cross = "A -> B : x\nnewpage\nA -> B : y\ndestroy B"
    page.call(cross, 0).should eq({[] of {Float64, Float64}, [] of Float64})
    page.call(cross, 1).should eq({[] of {Float64, Float64}, [88.774]})
  end

  # Probe n12 (1.2026.8): a delay piece, drawn edge by edge, loses the edge
  # its page clips, as {y, h, top open, bottom open}; the whole bar keeps
  # both of its own.
  it "opens the end of a delay piece a page clips" do
    src = "@startuml\n!pragma teoz true\nA -> B ++ : x\n...\nnewpage\nA -> B : y\nB -> A -- : z\n@enduml"
    pieces = ->(n : Int32) do
      layout = PlantUML::Render::Layout.compute(PlantUML.parse(src), page: n)
      PlantUML::Render::ActivationGeometry.bars(layout).map { |b| {b.rect.y.round(3), b.rect.h.round(3), b.top_open, b.bottom_open} }
    end
    pieces.call(0).should eq([{75.774, 8.0, false, true}, {111.774, 22.0, true, true}])
    pieces.call(1).should eq([{44.068, 76.412, true, false}])
  end

  # Backlog line 11: `defaultFontSize` reaches a bare `deactivate` and a
  # `return` (probes fs5, fs9; equal to both versions), each laid out with
  # its bar rather than refused.
  {"A -> B ++ : x\ndeactivate\nA -> B : y", "A -> B ++ : x\nreturn done"}.each do |body|
    it "lays out #{body.inspect} under defaultFontSize" do
      layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nskinparam defaultFontSize 20\n#{body}\n@enduml"))
      PlantUML::Render::ActivationGeometry.bars(layout).size.should eq(1)
    end
  end

  # T18, T86, T87: a return draws as a dotted message from the returner
  # back to its caller, one pixel longer at the returner's bar; one that
  # answers a return goes back the other way (both oracles).
  it "draws a return as a dotted message back to its caller" do
    {"@startuml\nA -> B ++ : x\nreturn y\n@enduml"        => {107.48, 26.473, 51.35, 22.473},
     "@startuml\nB -> A ++ : x\nreturn y\n@enduml"        => {107.48, 26.55, 51.427, 22.55},
     "@startuml\nA -> B : x\nreturn y\nreturn z\n@enduml" => {139.186, 21.473, 48.496, 52.496}}.each do |src, want|
      r = PlantUML::Render::Layout.compute(PlantUML.parse(src)).messages.last
      r.dotted?.should be_true
      {r.y.round(3), r.shaft[0].round(3), r.shaft[1].round(3), r.tip_x.round(3)}.should eq(want)
    end
  end

  # T94, T95: a self-return closes its bar on the loop, its return leg at
  # C + 5 (d - 1): on the lifeline at depth 1, at C + 5 at depth 2. T66
  # closes only the bar it opened, and keeps C + 5 d + 1 (60.496 = C + 6).
  it "draws a self-return's return leg at the depth after the close" do
    {"@startuml\nA -> A ++ : s\nreturn r\n@enduml"                                        => {21.473, 133.48, 68.473},
     "@startuml\nA -> B ++ : x\nB -> B ++ : s\nB -> B : t\nreturn r\nB -> A : y\n@enduml" => {62.35, 209.892, 109.35},
     "@startuml\nA -> B : x\nB -> B ++ : s\ndeactivate B\nA -> B : z\n@enduml"            => {60.496, 120.48, 101.496}}.each do |src, want|
      leg = PlantUML::Render::Layout.compute(PlantUML.parse(src)).self_messages.last.legs[2]
      {leg[0].round(3), leg[1].round(3), leg[2].round(3)}.should eq(want)
    end
  end

  # The reply to a leftward self `++` loops on the left as the call did,
  # against the picture oracle's own SVG (`oracle/return-left.svg`; both
  # versions, probes r0-r9, 2026-10-14; burl-ff's ng g145, g216). Before
  # 2026-10-14 the shard drew every return left to right, which loops a
  # self-reply on the right: a silent wrong picture on master.
  it "draws the return of a leftward self ++ on the left, as the oracle does" do
    src = "@startuml\n!pragma teoz true\nparticipant A\nparticipant B\nB -> A ++ : x\nA <- A ++ : left\nreturn r\nreturn s\n@enduml\n"
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
    SvgGeometry.difference(File.read(Path[__DIR__, "fixtures", "render", "oracle", "return-left.svg"]), svg).should be_nil
  end

  # T137's self form (k11, both versions): a loop that opens a bar draws its
  # return leg as with one `deactivate` (k3), though a second closes the bar
  # opened before it; a loop opening nothing has that close move its tip
  # 11 left (k4, 78.681 against 89.681).
  it "draws a self ++'s return leg as if the outer bar it closes were open" do
    tip = ->(src : String) { PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{src}\n@enduml")).self_messages.last.legs[2][0] }
    k11 = tip.call("Bob -> C : m4\nactivate C\nC -> C ++ : m7\ndeactivate C\ndeactivate C")
    k3 = tip.call("Bob -> C : m4\nactivate C\nC -> C ++ : m7\ndeactivate C")
    k4 = tip.call("Bob -> C ++-- : m4\nC -> C : m7\ndeactivate C")
    k11.round(3).should eq(k3.round(3))
    (k11 - k4).round(3).should eq(11.0)
  end

  # T144 (1.2026.8): a bar open across a `newpage` that a delay on the next
  # page cuts is drawn on the first page as the piece the delay cuts, its
  # edges each clipped by the page (`LiveBoxesDrawer`, `UClip`): a rect 29
  # tall with its left, right and top edges, and no bottom. Before the
  # page clip went per primitive it was a plain rect 30 tall.
  it "draws a bar the next page's delay cuts as that piece, clipped edge by edge, on the page before" do
    d = PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m0\nactivate B\nnewpage\n...\nA -> B : m1\n@enduml")
    layout = PlantUML::Render::Layout.compute(d)
    bar = PlantUML::Render::Page.build(layout).items.compact_map(&.as?(PlantUML::Render::DL::Group)).find!(&.title.==(""))
    shapes = bar.children.map do |c|
      case c
      when PlantUML::Render::DL::Rect then {"rect", c.y.round(3), c.h.round(3)}
      when PlantUML::Render::DL::Line then {"line", c.y1.round(3), c.y2.round(3)}
      else                                 {"other", 0.0, 0.0}
      end
    end
    shapes.should eq([{"rect", 75.774, 29.0}, {"line", 75.774, 104.774}, {"line", 75.774, 104.774}, {"line", 75.774, 75.774}])
    # The same group read off the shard's SVG (F1): a rect and three lines.
    g = OracleSvg.parse(PlantUML::Render::Svg.render(layout)).descendants("g").find! { |n| n.children.any? { |c| c.name == "title" && c.text.empty? } && n.children.any?(&.name.==("line")) }
    g.children.map(&.name).reject(&.==("title")).should eq(["rect", "line", "line", "line"])
  end

  # T96-T99: a leftward self-message at a bar, as {far leg, start, tip}:
  # the start 1 and the tip 2 left of the innermost bar's left edge (before
  # the message and after any close), the far leg 5 further left whenever
  # the participant is active before it.
  it "draws a leftward self-message off the innermost bar's left edge" do
    {"@startuml\nA -> B ++ : x\nB <- B : s\nB -> A : y\n@enduml"                   => {24.473, 65.473, 64.473},
     "@startuml\nA -> B : x\nB <- B ++ : s\nB -> A : y\n@enduml"                   => {29.473, 70.473, 64.473},
     "@startuml\nA -> B ++ : x\nB <- B : s\ndeactivate B\nA -> B : z\n@enduml"     => {24.473, 65.473, 69.473},
     "@startuml\nparticipant B\nA -> B ++ : x\nA -> B ++ : y\nB <- B : s\n@enduml" => {18.0, 64.0, 63.0}}.each do |src, want|
      legs = PlantUML::Render::Layout.compute(PlantUML.parse(src)).self_messages.last.legs
      {legs[0][0].round(3), legs[0][2].round(3), legs[2][2].round(3)}.should eq(want)
    end
  end

  # T136 and T138 are @renderer scenarios (1.2026.8 alone, ruling I), so the
  # features run them through the layout only (F2); here they also hold of
  # the shard's SVG read as the oracle's is (F1).
  ["A group frames a self-message to the bars its participant opens anywhere",
   "A lifeline command in a nested group clears the lifeline before it",
   "A bar on a message's left end in nested groups does not push the next column"].each do |title|
    it "#{title} -- holds of the shard's SVG (F1)" do
      sc = RenderSpec.scenario(title)
      d = PlantUML.parse(RenderSpec.source(sc))
      read = OracleSvg.parse(PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d)))
      RenderSpec.run(sc, OracleGeometry.new(read, d)).should eq(1)
    end
  end

  # The F1 cross reader on the shard's own SVG: a free destroy's cross is
  # drawn with the tiles, after the last lifeline group (1.2026.8's order),
  # and still belongs to the lifeline it is centred on; where two lifelines
  # 50 apart both fit, the group it follows decides.
  it "reads a destroy cross by its centre, and by the group it follows on a tie" do
    {"@startuml\nparticipant A\nCarl -> Carl : m23\ndestroy A\n@enduml"     => {"A", "Carl"},
     "@startuml\nA -> B ++ : x\nB -> A : y\ndestroy B\nA -> A : z\n@enduml" => {"B", "A"}}.each do |src, (owner, other)|
      d = PlantUML.parse(src)
      g = OracleGeometry.new(OracleSvg.parse(PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d))), d)
      box = g.box(GeometrySteps.parse_ref("the destroy cross of \"#{owner}\"")).not_nil!
      ((box.x!.lo + box.x!.hi) / 2).round(3).should eq(g.box(GeometrySteps.parse_ref("the lifeline of \"#{owner}\"")).not_nil!.x!.lo.round(3))
      g.box(GeometrySteps.parse_ref("the destroy cross of \"#{other}\"")).should be_nil
    end
  end

  # u-a, u-c, u-f (Paul, 2026-10-05: 1.2026.8): after a `deactivate C` with
  # nothing active that stands alone, a standalone `activate C` opens no bar
  # when no message involving C follows. u-d (the deactivate attached to a
  # message) and u-g (no deactivate) are the presence controls.
  it "opens no bar for a standalone activate no message follows after a loose unmatched deactivate" do
    bars = ->(src : String) { PlantUML::Render::ActivationGeometry.bars(PlantUML::Render::Layout.compute(PlantUML.parse(src))).map(&.participant) }
    bars.call("@startuml\nA -> A : s\ndeactivate C\nactivate C\nA -> A : t\n@enduml").should eq([] of String)
    bars.call("@startuml\nA -> C : x\nA -> A : s\ndeactivate C\nactivate C\nA -> A : t\n@enduml").should eq([] of String)
    bars.call("@startuml\nparticipant C\nA -> A : s\ndeactivate C\nactivate C\nA -> A : t\n@enduml").should eq([] of String)
    # u-h: the bar closes before the next message involving C comes.
    bars.call("@startuml\nA -> A : s\ndeactivate C\nactivate C\nA -> A : t\ndeactivate C\nA -> C : z\n@enduml").should eq([] of String)
    bars.call("@startuml\nA -> C : x\ndeactivate C\nA -> A : s\nactivate C\nA -> A : t\n@enduml").should eq(["C"])
    bars.call("@startuml\nA -> A : s\nactivate C\nA -> A : t\n@enduml").should eq(["C"])
  end

  # T60: each piece of a bar a delay cuts is a white-stroked rect with its
  # left and right edges, and the top or bottom only where the bar really
  # starts or ends: 4 edge lines from x 52.35 (two left, a top, a bottom),
  # 2 from x 62.35 (the rights), none across the delay.
  it "draws a bar cut by a delay as pieces with open ends" do
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nA -> B ++ : x\n...\nB -> A -- : y\n@enduml")))
    svg.scan(/stroke:#FFFFFF;stroke-width:1;" width="10"/).size.should eq(2)
    svg.scan(/<line style="stroke:#181818;stroke-width:1;" x1="52\.35"/).size.should eq(4)
    svg.scan(/<line style="stroke:#181818;stroke-width:1;" x1="62\.35"/).size.should eq(2)
  end

  # D1, D2 of burl-ff's delay review (both versions): a bar that starts at
  # a delay starts after it, closed (80.068, 10 tall); two delays in a row
  # leave no empty piece between them.
  it "starts a bar after a delay it begins at, and draws no empty piece" do
    bars = ->(src : String) { PlantUML::Render::ActivationGeometry.bars(PlantUML::Render::Layout.compute(PlantUML.parse(src))) }
    d1 = bars.call("@startuml\nparticipant A\nparticipant Bob\nparticipant C\nactivate C\n...\n@enduml")
    d1.map { |b| {b.rect.y.round(3), b.rect.h.round(3), b.top_open, b.bottom_open} }.should eq([{80.068, 10.0, false, false}])
    d2 = bars.call("@startuml\nparticipant A\nparticipant Bob\nparticipant C\nA -> A ++ : m4\n...\n...later...\n@enduml")
    d2.size.should eq(2)
    d2.all? { |b| b.rect.h > 0.0005 }.should be_true
  end

  # Overlapping `&` messages (burl-44, 2026-10-11, primitive-equal to
  # 1.2026.3 and 1.2026.8): 1.2026.8 pushes a pair apart only among the
  # diagram's top-level tiles (`PlayingSpace.ensureDisjoint`), and skips
  # a pair sent from one participant. So a pair inside a group, and a pair
  # with one sender, are drawn on top of each other as written.
  {
    "group g\nA -> C : wider label text\n& B -> A : q\nend"             => {[29.0, 62.023, 146.951], 182, 186},
    "A -> C : wider label text\n& A -> B : q\nA <- C : x\n& C -> B : y" => {[21.473, 54.496, 139.424], 161, 170},
  }.each do |body, (xs, w, h)|
    it "draws overlapping parallel messages in #{body.inspect} without pushing them apart" do
      l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant B\nparticipant C\n#{body}\n@enduml"))
      l.columns.map(&.x.round(3)).should eq(xs)
      {l.width_px, l.height_px}.should eq({w, h})
    end
  end

  it "draws bars on the drawn columns only under hide unlinked" do
    layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nhide unlinked\nparticipant Idle\nA -> B ++ : x\n@enduml"))
    layout.columns.map(&.participant.id).should eq(["A", "B"])
    PlantUML::Render::ActivationGeometry.bars(layout).map(&.participant).should eq(["B"])
  end

  {
    "@startuml\nparticipant A\nparticipant B\nparticipant C\nA -> C : w\n& B -> C : o\n@enduml"                                                => "parallel messages from different senders whose spans overlap",
    "@startuml\nA -> B : x\n& B -> B : s\n@enduml"                                                                                             => "a parallel self or edge message",
    "@startuml\nskinparam padding 5\nskinparam MinClassWidth 80\nA -> B\n@enduml"                                                              => "skinparam MinClassWidth with skinparam padding",
    "@startuml\nskinparam maxMessageSize 60\nA -> B : two  spaces\n@enduml"                                                                    => "a wrapped label with a run of spaces",
    "@startuml\nparticipant A\nparticipant B\nA -> A : q\ndeactivate B\nactivate B\nactivate B\nA -> B : y\n@enduml"                           => "a second activate before a loose bar starts",
    "@startuml\nparticipant A\nparticipant B\nA -> A : q\ndeactivate B\ngroup g\nactivate B\nA -> B : y\nend\n@enduml"                         => "a group edge between a deactivate with nothing active and an activate",
    "@startuml\nC -> A : m1\ngroup g\ndestroy A\nend\n@enduml"                                                                                 => "a destroy after a group start or else, on the message before it",
    "@startuml\nactivate B\nB -> B : s\n|||\ndestroy B\n@enduml"                                                                               => "a self-message by the destroyed participant before a hidden destroy",
    "@startuml\nparticipant A\nparticipant B\nparticipant C\nactivate B\nB -> B : s\nnote over A : n\n/ note over C : o\ndestroy B\n@enduml"   => "a self-message by the destroyed participant before a hidden destroy",
    "@startuml\nactivate B\nB -> B ++ : s\nreturn r\n|||\ndestroy B\n@enduml"                                                                  => "a self-message by the destroyed participant before a hidden destroy",
    "@startuml\nactivate B\nA -> B ++ : m\nB -> B ++ : s\nreturn r\nref over A : r\ndestroy B\n@enduml"                                        => "a self-message by the destroyed participant before a hidden destroy",
    "@startuml\nactivate B\nB -> B : s\n|||\ndeactivate B\ndestroy B\n@enduml"                                                                 => "a self-message by the destroyed participant before a hidden destroy",
    "@startuml\nA -> B ++ : m\nA -> B ++ : m2\nref over A : r\ndeactivate B\ndestroy C\ndestroy B\n@enduml"                                    => "another participant's destroy in a hidden destroy's run, with a deactivate",
    "@startuml\nA -> B ++ : m\nA -> B ++ : m2\nA -> C ++ : c\n|||\ndeactivate B\ndestroy B\ndestroy C\n@enduml"                                => "another participant's destroy in a hidden destroy's run, with a deactivate",
    "@startuml\nactivate Bob\n|||\ndestroy Bob\nA -> Bob : m\n@enduml"                                                                         => "a destroy before any message, with something between it and its activate",
    "@startuml\nparticipant C\nA -> B : x\ndestroy C\nactivate C\nA -> C : y\n@enduml"                                                         => "a standalone activate straight after a destroy attached to nothing",
    "@startuml\nA -> C !! : m0\nnote top : n\n@enduml"                                                                                         => "a note above a message whose !! destroys a participant",
    "@startuml\nparticipant A\nA -> New ** : c\nnote top : n\n@enduml"                                                                         => "a note above a message that creates its target",
    "@startuml\nparticipant A\nparticipant B\nparticipant C\nA -> B : p1\n& B -> C : p2\nnote right of B : n\nactivate B\nA -> B : m\n@enduml" => "an activate after a note on a message of a parallel pair",
    "@startuml\nactivate B\nhnote over B : h\ndeactivate B\nA -> B : x\n@enduml"                                                               => "a deactivate before any message, with something between it and its activate",
    "@startuml\nA -> B : x\nnewpage\ndestroy B\n@enduml"                                                                                       => "a destroy after a newpage, on the message before it",
    "@startuml\nB -> C : m\ndeactivate A\nactivate A\nA -> A ++ : r\ndeactivate A\n@enduml"                                                    => "a self-message opening a bar closed before a loose bar starts",
    "@startuml\nA -> B ++ : m\nnote over A : n\ndestroy B\n@enduml"                                                                            => "a destroy after a note, on a message that opens its bar",
    "@startuml\nparticipant A\nparticipant B\nactivate B\ndeactivate B\nactivate B\nactivate B\nA -> B : y\n@enduml"                           => "a second activate before a restarted bar starts",
    "@startuml\nA -> B : m\nnote over A : n\nactivate B\nactivate B\n@enduml"                                                                  => "a level the jar draws from the message to a note's bottom when two activates follow the note",
    "@startuml\nA -> B ++ : m\n/ note over A : n\nactivate B\n@enduml"                                                                         => "an activate after a / note row on a message that already activates it",
    "@startuml\nA -> B ++ #automatic : x\n@enduml"                                                                                             => "a coloured activation #automatic",
    "@startuml\nA -> B : x\nactivate B #automatic\n@enduml"                                                                                    => "a coloured activation #automatic",
    "@startuml\nA -> B ++ : w\nA -> B ++ : x\ndeactivate B\ndestroy B\n@enduml"                                                                => "a deactivate and a destroy on a message that opens a bar while another is open",
    "@startuml\nA -> B ++ : x\nB -> C : z\n& return y\n@enduml"                                                                                => "a parallel return",
    "@startuml\nparticipant A\nA -> C ** : one\nA -> C ** : two\n@enduml"                                                                      => "a participant created a second time",
    "@startuml\nparticipant A\ncreate C\nA -> C : one\ncreate C\nA -> C : two\n@enduml"                                                        => "a participant created a second time",
    "@startuml\nparticipant A\ncreate C\nA -> C : one\nA -> C ** : two\n@enduml"                                                               => "a participant created a second time",
    "@startuml\nparticipant A\nA -> B !! : m\ncreate B\nA -> B : c\n@enduml"                                                                   => "a participant created again after it was destroyed",
    "@startuml\nparticipant A\nA -> B : m\ndestroy B\nA -> B ** : c\n@enduml"                                                                  => "a participant created again after it was destroyed",
    "@startuml\nA -> B !! : k1\n& A -> C !! : k2\n@enduml"                                                                                     => "a destroy on the second message of a parallel pair",
    "@startuml\nA -> B : m\n& A -> C !! : k\n@enduml"                                                                                          => "a destroy on the second message of a parallel pair",
    "@startuml\nA -> B : m\n& A -> C : n\ndestroy B\ndestroy C\n@enduml"                                                                       => "a destroy line after the second message of a parallel pair",
    "@startuml\nA -> B : m\n& A -> C : n\ndestroy C\n@enduml"                                                                                  => "a destroy line after the second message of a parallel pair",
    "@startuml\n!pragma teoz false\nA -> B\n@enduml"                                                                                           => "!pragma teoz false",
    "@startuml\nA -> B : __u__\n@enduml"                                                                                                       => "creole or an escape in a label",
    "@startuml\nA -> B : --strike--\n@enduml"                                                                                                  => "creole strike-through, a heading or a separator in a label",
    "@startuml\nA -> B : a --s-- b\n@enduml"                                                                                                   => "creole strike-through, a heading or a separator in a label",
    "@startuml\nA -> B : = h\n@enduml"                                                                                                         => "creole strike-through, a heading or a separator in a label",
    "@startuml\nA -> B : x\\n----\n@enduml"                                                                                                    => "creole strike-through, a heading or a separator in a label",
    "@startuml\nA -> B : ....\n@enduml"                                                                                                        => "creole strike-through, a heading or a separator in a label",
    "@startuml\nA -> B : ..x..\n@enduml"                                                                                                       => "creole strike-through, a heading or a separator in a label",
    "@startuml\nA -> B : m\nnote over A : ..\n@enduml"                                                                                         => "creole strike-through, a heading or a separator in a note",
    "@startuml\nA -> B : m\n..........\nA -> B : n\n@enduml"                                                                                   => "creole strike-through, a heading or a separator in a delay",
    "@startuml\nA -> B ++ : x\nreturn a --s-- b\n@enduml"                                                                                      => "creole strike-through, a heading or a separator in a label",
    "@startuml\nA -> B ++ : x\nreturn __b__\n@enduml"                                                                                          => "creole or an escape in a label",
    "@startuml\nA -> B : m\nnote over A : --\n@enduml"                                                                                         => "creole strike-through, a heading or a separator in a note",
    "@startuml\nA -> B : m\nnote over A : x\\n---\n@enduml"                                                                                    => "creole strike-through, a heading or a separator in a note",
    "@startuml\nA -> B : m\nref over A : --s--\n@enduml"                                                                                       => "creole strike-through, a heading or a separator in a ref",
    "@startuml\nparticipant \"== H ==\" as P\nA -> P : m\n@enduml"                                                                             => "creole strike-through, a heading or a separator in a participant name",
    "@startuml\nA -> B : m\ngroup = h\nA -> B : n\nend\n@enduml"                                                                               => "creole strike-through, a heading or a separator in a group label",
    "@startuml\nA -> B : m\nalt a --s-- b\nA -> B : n\nend\n@enduml"                                                                           => "creole strike-through, a heading or a separator in a group label",
    "@startuml\nalt a\nA -> B : m\nelse a --s-- b\nA -> B : n\nend\n@enduml"                                                                   => "creole strike-through in an else label",
    "@startuml\nA -> B : m\n== = ==\n@enduml"                                                                                                  => "creole strike-through or a heading in a divider",
    "@startuml\nA -> B : m\n...= h...\nA -> B : n\n@enduml"                                                                                    => "creole strike-through, a heading or a separator in a delay",
    "@startuml\nA -> B : m\n... a --s-- b ...\nA -> B : n\n@enduml"                                                                            => "creole strike-through, a heading or a separator in a delay",
    "@startuml\nA -> B : hi\nlegend\n--s--\nendlegend\n@enduml"                                                                                => "creole strike-through, a heading or a separator in a legend",
    "@startuml\nA -> B : कख\n@enduml"                                                                                                          => "text the measure cannot size",
    "@startuml\nautonumber \"<font color=red>0\"\nA -> B : x\n@enduml"                                                                         => "an autonumber format with creole other than bold digits",
    "@startuml\nA -> B : hi\nlegend\n**bold**\nendlegend\n@enduml"                                                                             => "creole or an escape in a legend",
    "@startuml\nA -> B : hi\nlegend\nfirst\n\nthird\nendlegend\n@enduml"                                                                       => "an empty line in a legend",
    "@startuml\nparticipant A << (C,#ADD1B2) Svc >>\nA -> B : hi\n@enduml"                                                                     => "a stereotype's spot",
    "@startuml\nparticipant A <<(C,red)>>\nA -> B : hi\n@enduml"                                                                               => "a stereotype's spot",
    "@startuml\nparticipant A <<$sprite>>\nA -> B : hi\n@enduml"                                                                               => "a stereotype's spot",
    "@startuml\nparticipant A <<a&b <i>>>\nA -> B : hi\n@enduml"                                                                               => "a stereotype part in triple guillemets",
    "@startuml\nparticipant A <<**b**>>\nA -> B : hi\n@enduml"                                                                                 => "creole or an escape in a stereotype",
    "@startuml\nparticipant A <<a<b>c>>\nA -> B : hi\n@enduml"                                                                                 => "creole or an escape in a stereotype",
    "@startuml\nparticipant A <<[[url]]>>\nA -> B : hi\n@enduml"                                                                               => "creole or an escape in a stereotype",
    "@startuml\nparticipant A <<~*x*>>\nA -> B : hi\n@enduml"                                                                                  => "creole or an escape in a stereotype",
    "@startuml\nparticipant A <<O-O>>\nA -> B : hi\n@enduml"                                                                                   => "a stereotype <<O-O>>",
    "@startuml\nparticipant A <<<X>>>\nA -> B : hi\n@enduml"                                                                                   => "a stereotype part in triple guillemets",
    "@startuml\nparticipant A <<A>> x <<B>>\nA -> B : hi\n@enduml"                                                                             => "text between a stereotype's parts",
    "@startuml\nparticipant A <<  >>\nA -> B : hi\n@enduml"                                                                                    => "an empty stereotype",
    "@startuml\nskinparam BoxPadding wide\nbox\nparticipant A\nend box\nA -> B\n@enduml"                                                       => "skinparam BoxPadding wide",
    "@startuml\nparticipant a [[https://a.org]]\na -> a : hi\n@enduml"                                                                         => "a participant's link",
    "@startuml\nactor a [[https://a.org]]\na -> a : hi\n@enduml"                                                                               => "a participant's link",
    "@startuml\nboundary a [[https://a.org]]\na -> a : hi\n@enduml"                                                                            => "a participant's link",
    "@startuml\ncontrol a [[https://a.org]]\na -> a : hi\n@enduml"                                                                             => "a participant's link",
    "@startuml\nentity a [[https://a.org]]\na -> a : hi\n@enduml"                                                                              => "a participant's link",
    "@startuml\ndatabase a [[https://a.org]]\na -> a : hi\n@enduml"                                                                            => "a participant's link",
    "@startuml\ncollections a [[https://a.org]]\na -> a : hi\n@enduml"                                                                         => "a participant's link",
    "@startuml\nqueue a [[https://a.org]]\na -> a : hi\n@enduml"                                                                               => "a participant's link",
    "@startuml\nparticipant a [[https://a.org lbl]]\na -> a : hi\n@enduml"                                                                     => "a participant's link",
    "@startuml\nparticipant a <<s>> [[https://a.org]] #red\na -> a : hi\n@enduml"                                                              => "a participant's link",
    "@startuml\nparticipant a [[https://a.org]] [\n line\n]\na -> a : hi\n@enduml"                                                             => "a participant's link",
    "@startuml\nparticipant b\ncreate participant a [[https://a.org]]\nb -> a : hi\n@enduml"                                                   => "a participant's link",
    "@startuml\nskinparam maxMessageSize 150\nA -> B : 使用系统 ok\n@enduml"                                                                       => "CJK in a wrapped label",
    "@startuml\nskinparam maxMessageSize 400\nA -> B : 使用系统\n@enduml"                                                                          => "CJK in a wrapped label",
    "@startuml\nskinparam maxMessageSize 150\nA -> A : 使用系统 ok\n@enduml"                                                                       => "CJK in a wrapped label",
    "@startuml\nskinparam wrapWidth 150\nA -> B : x\nnote right of B : 使用系统 ok\n@enduml"                                                       => "CJK in a wrapped note",
    "@startuml\nskinparam wrapWidth 0\nA -> B : x\n@enduml"                                                                                    => "skinparam wrapWidth 0",
    "@startuml\nskinparam MinClassWidth wide\nA -> B\n@enduml"                                                                                 => "skinparam MinClassWidth wide",
    "@startuml\ngroup g\nA -> B : x\nnewpage\nA -> B : y\nend\n@enduml"                                                                        => "a newpage inside a group",
  }.each do |src, construct|
    it "refuses what slice 1 does not draw: #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { PlantUML::Render::Layout.compute(PlantUML.parse(src)) }
    end
  end

  # Each refusal names the create or the destroy that made it, not the
  # message before or after: the second create (its `create` line where
  # it has one), the `!!` message, the `destroy` line.
  {
    "participant A\nA -> C ** : one\nA -> C ** : two"               => 4,
    "participant A\ncreate C\nA -> C : one\ncreate C\nA -> C : two" => 5,
    "participant A\nA -> B !! : m\ncreate B\nA -> B : c"            => 4,
    "A -> B : m\n& A -> C !! : k"                                   => 3,
    "A -> B : m\n& A -> C : n\ndestroy B\ndestroy C"                => 5,
  }.each do |body, line|
    it "refuses #{body.gsub("\n", " / ")} at line #{line}" do
      e = expect_raises(PlantUML::Render::Refused) { PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml")) }
      e.line_number.should eq(line)
    end
  end

  # The controls for the refusals above: what each spares is drawn
  # (probes e4, f5, h2, h6, h7, c4, d1, k2, k3, n2, n3, n5 and burl-ff's A1
  # controls, 2026-10-14, each equal to 1.2026.8).
  {
    "A -> Bob ++ : m5\n|||\ndeactivate Bob",
    "A -> Bob ++ : m5\n||45||\ndeactivate Bob\nBob -> A : m1",
    "A -> Bob : m5\nactivate Bob\n|||\ndeactivate Bob",
    "A -> Bob ++ : m5\nref over A : r\ndeactivate Bob",
    "A -> Bob : m5\n|||\ndeactivate Bob",
    "activate Bob\nA -> Bob : x\nactivate Bob\nBob -> Bob ++ : m5",
    "A -> Bob : x\nactivate Bob\nBob <- Bob ++ : m5",
    "activate Bob\nBob -> Bob ++ : in1\nactivate Bob\nBob <- Bob : left",
    "Bob -> Bob ++ : in1\nactivate Bob\nBob <- Bob : left\ndeactivate Bob",
    "activate Bob\nactivate Bob\nactivate Bob\nBob <- Bob : left",
    "Bob <- Bob : left\nBob <- Bob : left\nactivate Bob\ndeactivate Bob",
    "Bob -> Bob : right\nBob -> Bob : right\nactivate Bob\nactivate Bob\ndeactivate Bob",
    "Bob -> C : m\ndeactivate A\nactivate A\nA -> A ++ : r",
    "Bob -> C : m\ndeactivate A\nactivate A\nA -> A : r\ndeactivate A",
    "A -> Bob : m\nnote over A : n\ndestroy Bob",
    "A -> Bob ++ : m\nnote over A : n\ndeactivate Bob",
    "A -> Bob ++ : m\nnote over A : n\nA -> C : z\ndestroy Bob",
    # A participant created once each, and destroys the pair's first
    # message or a sequence carries, or a destroy line the second message
    # does not involve (probes c3, c4, c6, d2, d3, d5, d8, 2026-10-16,
    # each equal to 1.2026.8).
    "create C\nA -> C : one\ncreate D\nA -> D : two",
    "A -> C ** : one\nA -> D ** : two",
    "create C\nA -> C ** : one\nA -> C : two",
    "A -> C : m\ncreate C\nA -> C : c",
    "A -> Bob !! : k1\nA -> C !! : k2",
    "A -> Bob : m\ndestroy Bob\ndestroy C",
    "A -> Bob !! : k1\n& A -> C : k2",
    "A -> Bob : m\n& A -> C : n\ndestroy Bob",
  }.each do |body|
    it "draws #{body.gsub("\n", " / ")}" do
      PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant Bob\n#{body}\n@enduml"))
    end
  end

  # Creole that got past `DiagramChecks::CREOLE` and was drawn as written,
  # where 1.2026.8 draws markup (lane-puml-creolegap, burl-ff's `//W//`,
  # 2026-10-15): `//text//` is italic, and `%builtin(` is a preprocessor
  # call. Each is refused by name at its own line, in every element kind
  # measured. The controls: what 1.2026.8 itself draws as written is drawn,
  # and as written.
  # In a label, `//` (and `**`, `<size>`) is drawn now, as 1.2026.8 draws it
  # (formal-spec 11; `render_creole_spec`), and in a note and a box title
  # (CR-4; `render_creole_places_spec`), so the rows here are forms still
  # outside that subset.
  {
    {"A -> B : ~~W~~", "creole or an escape in a label", 4},
    {"A -> B : see [[http://x.org]] [[x", "creole or an escape in a label", 4},
    {"note over A : ~~W~~", "creole or an escape in a note", 4},
    {"participant \"~~W~~\" as P\nP -> A", "creole or an escape in a participant name", 4},
    {"group //W//\nA -> B\nend", "creole or an escape in a group label", 4},
    {"== //W// ==", "creole or an escape in a divider", 4},
    {"...//W//...", "creole or an escape in a delay", 4},
    {"box \"~~W~~\"\nparticipant C\nend box", "creole or an escape in a box title", 4},
    {"box \"//W//\"\nparticipant C\nend box", "creole bold italic in a box title", 4},
    {"box \"~*a*\"\nparticipant C\nend box", "creole or an escape in a box title", 4},
    {"box \"*a\"\nparticipant C\nend box", "a creole bullet in a box title", 4},
    {"box \"# a\"\nparticipant C\nend box", "creole or an escape in a box title", 4},
  }.each do |(body, construct, line)|
    it "refuses #{body.gsub("\n", " / ")} as markup 1.2026.8 draws, at line #{line}" do
      e = expect_raises(PlantUML::Render::Refused, construct) do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant B\n#{body}\n@enduml"))
      end
      e.line_number.should eq(line)
    end
  end

  {"x//W", "//W", "a // b", "//", "////", "a////b", "a//\\nb//", "%foo()", "%NEWLINE()", "%newline", "% newline()", "100%", "%n"}.each do |label|
    it "draws #{label} as written, as 1.2026.8 does" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nA -> B : #{label}\n@enduml")))
      label.split("\\n").each { |part| svg.should contain(">#{part.strip}<") }
    end
  end

  # The control for the box-title refusals: a plain title draws.
  it "draws a plain box title, as 1.2026.8 does" do
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nbox \"a box title\"\nparticipant A\nend box\nparticipant B\nA -> B : m\n@enduml")))
    svg.should contain(">a box title<")
  end

  # Builtins after PRE-A (PREA-6). The 17 the expander implements are
  # answered before the layout reads the text, as 1.2026.8 answers them.
  # This covers a stereotype too: `<<%true()>>` draws «1», which burl-ff
  # found master drawing as written.
  {
    {"A -> B : v %version()", "v 1.2026.10"},
    {"alt a\nA -> B\nelse %true()\nA -> B\nend", "[1]"},
    {"ref over A : %true()", "1"},
    {"participant C <<%true()>>\nA -> C : x", "&#171;1&#187;"},
    # A call split by a continuation is one call: 1.2026.8 joins the
    # lines before its preprocessor runs (`ReadFilterMergeLines`), so the
    # expander must too, or the joined text reaches the layout unanswered
    # (burl-ff's final creolegap pass). The one-line call is the control.
    {"A -> B : %true\\\n()", "1"},
    {"A -> B : %version\\\n()", "1.2026.10"},
    {"A -> B : %true\\\n' between\n()", "1"},
    {"A -> B : %true()", "1"},
  }.each do |(body, drawn)|
    it "draws #{body.gsub("\n", " / ")} with the builtin answered, as the picture oracle does" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant B\n#{body}\n@enduml")))
      svg.should contain(">#{drawn}<")
    end
  end

  # The 57 it does not implement are refused by the parser at their own
  # line, by name, and never reach the layout as text.
  {"%dec2hex(10)", "%hex2dec(10)", "%str2json(1)", "%upper(\"a\")"}.each do |call|
    it "refuses #{call} at its line, as a builtin the preprocessor does not implement" do
      d = PlantUML.parse("@startuml\nparticipant A\nparticipant B\nA -> B : #{call}\n@enduml")
      d.unsupported.any? { |u| u.line_number == 4 && u.construct.includes?("the preprocessor builtin #{call.split('(').first}") }.should be_true
      expect_raises(PlantUML::Render::Refused) { PlantUML::Render::Layout.compute(d) }
    end
  end

  # A space after the `\` is not a continuation in 1.2026.8, which then
  # meets `()` as a command and refuses the diagram there; the shard
  # joined it after trimming and drew `%true()` as written.
  it "refuses %true\\ with a space after the backslash, at the line it does not join" do
    d = PlantUML.parse("@startuml\nparticipant A\nparticipant B\nA -> B : %true\\ \n()\n@enduml")
    d.unsupported.map(&.line_number).should eq [5]
    expect_raises(PlantUML::Render::Refused) { PlantUML::Render::Layout.compute(d) }
  end

  # The layout's guard names exactly the builtins the expander does not
  # implement: an implemented one, or a name 1.2026.8 does not register,
  # is not a preprocessor call to it.
  it "asks preprocessor_call? only of builtins the preprocessor does not implement" do
    {"%dec2hex(1)", "%upper(\"a\")", "a %getenv(\"X\") b"}.each { |t| PlantUML::Render::DiagramChecks.preprocessor_call?(t).should be_true }
    {"%true()", "%version()", "%strlen(\"a\")", "%foo()", "%NEWLINE()", "100%"}.each { |t| PlantUML::Render::DiagramChecks.preprocessor_call?(t).should be_false }
  end

  # `%newline()` expands to the preprocessor's own line-break mark
  # (`Jaws.BLOCK_E1_NEWLINE`, U+E100), which the layout cannot measure, so
  # it is refused by name rather than drawn wrong (1.2026.8 breaks the line).
  it "refuses %newline() in a label, by name" do
    expect_raises(PlantUML::Render::Refused, "text the measure cannot size") do
      PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant B\nA -> B : %newline()\n@enduml"))
    end
  end

  # Box titles 1.2026.8 draws as written, which master drew right and a
  # box title must not refuse (`DiagramChecks.box_title_creole?`; burl-ff's
  # break pass, 2026-10-16).
  {"**", "*a*", "a**b", "a [b] c", "&#x263A;", "a -- b", ",,a,,", "a\\b", "\\", "C:\\dir", "|a", "| a", "a < b > c"}.each do |title|
    it "draws the box title #{title} as written, as 1.2026.8 does" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nbox \"#{title}\"\nparticipant A\nend box\nparticipant B\nA -> B : x\n@enduml")))
      svg.should contain("<title>")
    end
  end

  # The other side of `DiagramChecks.creole_marks?`: each of these is a
  # `-`, `=` or `.` both versions draw as written (burl-44, 2026-10-11),
  # so refusing it would lose a right picture.
  it "draws as written the dashes, equals signs and dots the oracle does not read as creole" do
    [
      "A -> B : --s", "A -> B : s--", "A -> B : -x-", "A -> B : --", "A -> B : a == b", "A -> B : =",
      "A -> B : ...", "A -> B : .....", "A -> B : ..x.y..", "A -> B : a ..x.. b", "A -> B : --x- -", "A -> B : --s\\n--", "A -> B : x\\n---",
      "A -> B : m\nnote over A : -", "A -> B : m\nnote over A : ...",
      "A -> B : m\nalt = h\nA -> B : n\nend", "A -> B : m\nalt ----\nA -> B : n\nend",
      "alt a\nA -> B : m\nelse == h\nA -> B : n\nend",
      "A -> B : m\n... = h...\nA -> B : n", "A -> B : m\n...=...\nA -> B : n",
      "A -> B : m\n== ---- ==", "A -> B : m\n== .... ==",
    ].each do |body|
      PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml"))
    end
  end
end

describe PlantUML::Render::Svg do
  it "prints numbers as the oracle does: four decimals, trailing zeros dropped" do
    {10.0, 44.06792, 66.24207, 0.5, 117.0}.map { |v| PlantUML::Render::Svg.num(v) }.should eq({"10", "44.0679", "66.2421", "0.5", "117"})
  end

  # Quotes as written (`«a'b"c»`, 1.2026.3 and 1.2026.8, 2026-10-11).
  it "escapes as the oracle does, non-ASCII as decimal references" do
    PlantUML::Render::Svg.escape(%(a<b & "ü" 's)).should eq(%(a&lt;b &amp; "&#252;" 's))
  end

  # burl-ff's W1 and W3 on slice 1, measured 2026-10-05: an en dash is
  # drawn `-`, and a lifeline's title writes each non-ASCII character as
  # `.`. The rest of this diagram agrees with the oracle to three
  # decimals, not four (`OracleRender::CORPUS`).
  it "writes an en dash as `-` and a lifeline title's non-ASCII as `.`" do
    src = "@startuml\n!pragma teoz true\nparticipant \"Ünïcødé\" as U\nU -> B : a–b\n@enduml\n"
    d = PlantUML.parse(src)
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d))
    svg.should contain(%(<title>.n.c.d.</title>))
    svg.should contain(%(textLength="19.474" x="51.0969" y="69.9649">a-b</text>))
    OracleGeometry.new(OracleSvg.parse(svg), d).lifeline("U").x!.lo.round(3).should eq(44.097)
  end

  it "titles a stereotyped lifeline by its stereotype, as the oracle does" do
    d = PlantUML.parse("@startuml\nparticipant A <<S>>\nparticipant \"Ünï\" as U\n@enduml\n")
    PlantUML::Render::Svg.title(PlantUML::Render::Page.title(d.participants[0])).should eq("..S..")
    PlantUML::Render::Svg.title(PlantUML::Render::Page.title(d.participants[1])).should eq(".n.")
    # Two parts are titled with nothing between them, spaces inside kept
    # (`..A....B..`, `.. Svc ..`; 1.2026.3 and 1.2026.8, 2026-10-11).
    two = PlantUML.parse("@startuml\nparticipant A <<A>> <<B>>\nparticipant B << Svc >>\n@enduml\n").participants
    two.map { |q| PlantUML::Render::Svg.title(PlantUML::Render::Page.title(q)) }.should eq(["..A....B..", ".. Svc .."])
    two.map { |q| OracleGeometry.title(q) }.should eq(["..A....B..", ".. Svc .."])
    # Measured the same day: punctuation but `-`, `_`, `.` becomes `.`.
    p = PlantUML.parse("@startuml\nparticipant \"a b-c_d.e(f)g:h/i\" as X\nparticipant \"p<q>r&s#u\" as Y\n@enduml\n").participants
    p.map { |q| PlantUML::Render::Svg.title(PlantUML::Render::Page.title(q)) }.should eq(["a b-c_d.e.f.g.h.i", "p.q.r.s.u"])
    p.map { |q| OracleGeometry.title(q) }.should eq(["a b-c_d.e.f.g.h.i", "p.q.r.s.u"])
  end
end

# The legend where 01's words put it, to three decimals against the
# oracle (1.2026.3, which 1.2026.8 agrees with here; 2026-10-05): the
# canvas, the legend's rect, and A's head, which a top legend moves down
# and a wide one centres.
describe "the legend" do
  {
    {"legend\nhello\nendlegend", {79, 192}, {17.585, 144.842, 42.242, 29.068}, {10.0, 10.0}},
    {"legend right\nhello\nendlegend", {79, 192}, {18.169, 144.842, 42.242, 29.068}, {10.0, 10.0}},
    {"legend top left\nhello\nendlegend", {79, 192}, {17.0, 17.0, 42.242, 29.068}, {10.0, 64.068}},
    {"legend hello one line", {134, 192}, {17.0, 144.842, 98.312, 29.068}, {37.45, 10.0}},
    {"legend\nfirst line\nsecond longer line\nendlegend", {167, 211}, {17.0, 144.842, 131.127, 48.136}, {53.858, 10.0}},
    {"legend bottom left\nhello\nendlegend", {79, 192}, {17.0, 144.842, 42.242, 29.068}, {10.0, 10.0}},
    {"legend top right\nhello\nendlegend", {79, 192}, {18.169, 17.0, 42.242, 29.068}, {10.0, 64.068}},
    {"legend center\nhello\nendlegend", {79, 192}, {17.585, 144.842, 42.242, 29.068}, {10.0, 10.0}},
    {"legend\na legend line much wider than the whole diagram is\nendlegend", {386, 192}, {17.0, 144.842, 350.857, 29.068}, {163.723, 10.0}},
  }.each do |words, size, rect, head|
    it "draws #{words.inspect} where the oracle does" do
      l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : hi\n#{words}\n@enduml\n"))
      {l.width_px, l.height_px}.should eq(size)
      r = l.legend.not_nil!.rect
      {r.x, r.y, r.w, r.h}.map(&.round(3)).should eq(rect)
      {l.columns[0].head.x, l.columns[0].head.y}.map(&.round(3)).should eq(head)
    end
  end

  # A divider and a found message run to the diagram's borders, not the
  # canvas's, under a legend wider than the diagram (155.223..230.633 of
  # a 386-wide canvas).
  it "keeps the diagram's borders where the diagram is under a wide legend" do
    src = "@startuml\n!pragma teoz true\nA -> B : hi\n== d ==\nA -> B\n[-> A : f\nlegend\na legend line much wider than the whole diagram is\nendlegend\n@enduml\n"
    l = PlantUML::Render::Layout.compute(PlantUML.parse(src))
    {l.left_border, l.right_border}.map(&.round(3)).should eq({155.223, 230.633})
  end

  # A top legend moves a box's frame down with everything else
  # (2026-10-05: `box "bx"` under `legend top`, the frame at y 65.068).
  it "moves a box's frame down under a top legend" do
    src = "@startuml\n!pragma teoz true\nbox \"bx\"\nparticipant A\nend box\nparticipant B\nA -> B : hi\nlegend top\nhello\nendlegend\n@enduml\n"
    l = PlantUML::Render::Layout.compute(PlantUML.parse(src))
    {l.width_px, l.height_px}.should eq({105, 225})
    f = l.boxes.first.frame
    # Within 0.0005, as G reads: the width is 39.6845 on both sides.
    {f.x, f.y, f.w, f.h}.to_a.zip([16.0, 65.0679, 39.6845, 145.5479]).each { |got, want| got.should be_close(want, 0.0005) }
  end

  it "writes the legend's source line, from 0, as the oracle does" do
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : hi\nlegend top\nhello\nendlegend\n@enduml\n")))
    svg.should contain(%(<defs/><g><g class="legend" data-source-line="3">))
  end
end

# `newpage` as 1.2026.8 pages it (T46, ruling I), read off the 1.2026.8
# jar (149874a) in file mode on 2026-10-05: each page's canvas, A's
# lifeline (clipped 1 past a page that a newpage ends), A's footbox, and
# the dashed separator's y on the page.
describe "pages, as 1.2026.8 draws them (ruling I)" do
  {
    {"A -> B : x\nnewpage\nA -> B : y", [
      {77, 149, {44.068, 105.774}, 104.774, [93.774]},
      {77, 151, {44.068, 106.774}, 106.774, [54.068]},
    ]},
    {"A -> B : x\nnewpage\nA -> B : y\nnewpage\nB -> A : z", [
      {77, 149, {44.068, 105.774}, 104.774, [93.774]},
      {77, 162, {44.068, 118.774}, 117.774, [54.068, 106.774]},
      {77, 151, {44.068, 106.774}, 106.774, [54.068]},
    ]},
  }.each do |body, pages|
    d = PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")
    pages.each_with_index do |(w, h, life, foot, dashes), i|
      it "draws page #{i + 1} of #{body.inspect} as 1.2026.8 does" do
        l = PlantUML::Render::Layout.compute(d, page: i)
        {l.page_count, l.width_px, l.height_px}.should eq({pages.size, w, h})
        a = l.columns[0]
        {a.top, a.bottom}.map(&.round(3)).should eq(life)
        a.foot.not_nil!.y.round(3).should eq(foot)
        svg = PlantUML::Render::Svg.render(l)
        svg.scan(/dasharray:2,2;" x1="[^"]*" x2="[^"]*" y1="([^"]*)"/).map(&.[1].to_f.round(3)).should eq(dashes)
      end
    end
  end

  it "draws a message only on its own page" do
    pages = PlantUML::Render::Svg.render_pages(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : x\nnewpage\nA -> B : y\n@enduml\n"))
    pages.map { |s| {s.includes?(">x</text>"), s.includes?(">y</text>")} }.should eq([{true, false}, {false, true}])
  end

  it "repeats every column on every page, one named only later too" do
    d = PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : x\nnewpage\nB -> C : y\n@enduml\n")
    PlantUML::Render::Layout.compute(d, page: 0).columns.map(&.head.x.round(3)).should eq([10.0, 42.946, 76.046])
  end

  it "draws one page for a diagram with no newpage" do
    PlantUML::Render::Svg.render_pages(PlantUML.parse("@startuml\nA -> B\n@enduml\n")).size.should eq(1)
  end
end

# Boxes where 1.2026.3 and 1.2026.8 differ, which ruling I gives to
# 1.2026.8 (T56): a box that is last reaches 10 past its `posE` for the
# canvas. Read off the 1.2026.8 jar (149874a) on 2026-10-05, to three
# decimals, the precision it prints: frames, heads and canvas.
describe "boxes as the oracle draws them (ruling I)" do
  {
    {"box \"one\"\nparticipant A\nend box\nbox \"two\"\nparticipant B\nend box\nA -> B : x",
     {141, 171}, [{16.0, 48.45}, {76.45, 47.995}]},
    {"participant A\nbox \"last\"\nparticipant B\nend box\nA -> B : x",
     {103, 171}, [{38.946, 47.192}]},
    {"skinparam BoxPadding 30\nbox \"one\"\nparticipant A\nend box\nbox \"two\"\nparticipant B\nend box\nA -> B : x",
     {231, 171}, [{46.0, 48.45}, {166.45, 47.995}]},
  }.each do |body, size, frames|
    it "draws #{body.inspect} #{size[0]} by #{size[1]}, its frames where 1.2026.8 does" do
      l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
      {l.width_px, l.height_px}.should eq(size)
      l.boxes.map { |b| {b.frame.x.round(3), b.frame.w.round(3)} }.should eq(frames)
      l.boxes.each { |b| {b.frame.y, b.frame.h.round(3)}.should eq({11.0, 145.548}) }
    end
  end

  # A note written against a message clears no box in 1.2026.8 either
  # (`CommunicationTileNoteLeft` has no `ensureOwnBoxClearsNote`), so the
  # last box keeps 1.2026.8's reach: 223 wide, where 1.2026.3 draws 222.
  it "keeps 1.2026.8's reach past a last box with a note against a message" do
    body = "participant A\nbox \"b\"\nparticipant B\nend box\nA -> B\nnote left : attached long note"
    l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
    {l.width_px, l.height_px}.should eq({223, 177})
    l.boxes.map { |b| {b.frame.x.round(3), b.frame.y, b.frame.w.round(3), b.frame.h.round(3)} }.should eq([{173.978, 11.0, 32.401, 151.548}])
  end

  # Issue #2791 as 1.2026.8 draws it (Paul, 2026-10-11: pictures follow
  # 1.2026.8; before that, 2026-10-05, these followed 1.2026.3). A
  # self-loop or a note past its column's head grows that column's margin,
  # and a box whose first or last column it is widens and pushes its
  # neighbour, on either side. The canvas reaches past the frame only as
  # far as the loop or note does. Two-column notes read their overflow off
  # the packed pre-solve columns, with `livingSpace1` the first written:
  # `box-note-over-rtl` and `box-note-over-wide` fail if they are read off
  # the unsolved extent instead. Each fixture is the picture oracle's own SVG
  # (`fixtures/render/oracle/`, recorded 2026-10-11 from the jar, sha256
  # 5e1ecfa8…c462), compared element by element. All but
  # `box-self-first-column` (the control: nothing to clear) and
  # `box-note-over-rtl` differ from 1.2026.3.
  {
    "box-cleared-1"                    => "participant A\nbox \"b\"\nparticipant B\nend box\nA -> B\nnote left of B : a long note",
    "box-cleared-2"                    => "participant A\nbox \"mmmmmm\"\nparticipant B\nend box\nA -> B\nnote left of B : a long note",
    "box-cleared-3"                    => "participant A\nbox \"b\"\nparticipant B\nend box\nA -> B\nnote left of B : a",
    "box-cleared-4"                    => "participant A\nbox \"b\"\nparticipant B\nend box\nA -> B\nB <- B : self",
    "box-cleared-loop-past-title"      => "participant A\nbox \"mmmmmm\"\nparticipant B\nend box\nA -> B\nB -> B : s",
    "box-cleared-note-past-title"      => "participant A\nbox \"mmmm\"\nparticipant B\nend box\nA -> B\nnote right of B : n",
    "box-cleared-left-loop-past-title" => "participant A\nbox \"mmmm\"\nparticipant B\nend box\nA -> B\nB <- B : s",
    "box-self-one-column"              => "box\nparticipant C\nend box\nC -> C : s",
    "box-self-pushes-next"             => "box\nparticipant C\nend box\nparticipant D\nC -> C : s",
    "box-self-last-column"             => "box\nparticipant A\nparticipant B\nend box\nB -> B : self loop label",
    "box-self-first-column"            => "box\nparticipant A\nparticipant B\nend box\nA -> A : self loop label",
    "box-note-right-last-column"       => "box\nparticipant A\nparticipant B\nend box\nnote right of B : a right note here",
    "box-note-left-first-column"       => "box\nparticipant A\nparticipant B\nend box\nnote left of A : a left note here",
    "box-self-2791"                    => "box \"s\"\nparticipant A\nend box\nparticipant B\nA -> A : self loop label",
    "box-note-over-rtl"                => "box \"T0\"\nparticipant A\nparticipant B\nend box\nnote over B, A : n0",
    "box-note-over-wide"               => "box\nparticipant A\nparticipant B\nend box\nnote over A, B : a much wider note than both heads",
    # The controls for the refused shape below (recorded 2026-10-14): the
    # note's right column does not end the box; the loop is on that column
    # itself; the note is on one column.
    "box-note-over-loop-before-inner-end" => "box \"b\"\nparticipant A\nparticipant B\nparticipant C\nend box\nA -> A : act\nnote over A, B : a much longer self loop label here",
    "box-note-over-loop-on-edge"          => "box \"b\"\nparticipant A\nparticipant B\nend box\nB -> B : act\nnote over A, B : a much longer self loop label here",
    "box-note-right-loop-before"          => "box \"b\"\nparticipant A\nparticipant B\nend box\nA -> A : act\nnote right of B : a much longer self loop label here",
    # burl-ff's three that a shape rule over-refused (2026-10-14): a short
    # note over three; the loop left of the note's span; the loop outside
    # the box.
    "box-note-over-three-short-loop" => "box\nparticipant A\nparticipant B\nparticipant C\nend box\nnote over A, C : n2\nA -> A : self3",
    "box-loop-left-of-note-span"     => "box\nparticipant A\nparticipant B\nparticipant C\nend box\nnote over B, C : a much longer self loop label here\nA -> A : a much longer self loop label here",
    "box-loop-outside-box"           => "participant X\nbox\nparticipant A\nparticipant B\nend box\nX -> X : a much longer self loop label here\nnote over A, B : a much longer self loop label here",
    # A group frame ending before a box column (plan 318, lane-puml-boxclear,
    # burl-3a's source; recorded 2026-10-15): the group pushes the column's
    # posA, which is its head less the margin the box's title gave it. The
    # first four were drawn short of 1.2026.8 before (0.588 under `X`, and
    # under the long title no clearance at all). The controls drew right
    # already: the box before the group, a box whose heads outweigh its
    # title, a wide head, and no box.
    "group-box-clears-title"      => "group g\nA -> B : m\nend\nbox X\nparticipant C\nend box\nC -> A : c",
    "group-box-clears-wide-group" => "group a much longer group label here\nA -> B : m\nend\nbox X\nparticipant C\nend box\nC -> A : c",
    "group-box-clears-long-title" => "group g\nA -> B : m\nend\nbox \"a long box title text\"\nparticipant C\nend box\nC -> A : c",
    "group-box-clears-nested"     => "group g\ngroup h\nA -> B : m\nend\nend\nbox X\nparticipant C\nend box\nC -> A : c",
    "group-box-first-control"     => "box X\nparticipant C\nend box\ngroup g\nA -> B : m\nend\nC -> A : c",
    "group-box-two-heads-control" => "group g\nA -> B : m\nend\nbox X\nparticipant C\nparticipant D\nend box\nC -> A : c",
    "group-box-wide-head-control" => "group g\nA -> B : m\nend\nbox X\nparticipant LongerName\nend box\nLongerName -> A : c",
    "group-no-box-control"        => "group g\nA -> B : m\nend\nparticipant C\nC -> A : c",
    # The same push bakes a reverse self-loop's margin on that column, box
    # or not, when the loop registers first (`CommunicationTileSelf.
    # ensureOwnBoxClearsLoop`, recorded 2026-10-15). The first two were
    # drawn short before (C at 198.56 and 220.11 against 224.806). The
    # controls: the loop after the group, plain and boxed; a left note
    # before the group; and the loop with no group to push.
    "group-after-reverse-loop"                => "participant A\nparticipant B\nparticipant C\nC <- C : a reverse loop label\ngroup g\nA -> B : m\nend",
    "group-after-reverse-loop-boxed"          => "participant A\nparticipant B\nbox X\nparticipant C\nend box\nC <- C : a reverse loop label\ngroup g\nA -> B : m\nend",
    "group-before-reverse-loop-control"       => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B : m\nend\nC <- C : a reverse loop label",
    "group-before-reverse-loop-boxed-control" => "participant A\nparticipant B\nbox X\nparticipant C\nend box\ngroup g\nA -> B : m\nend\nC <- C : a reverse loop label",
    "group-after-left-note-control"           => "participant A\nparticipant B\nparticipant C\nnote left of C : a long left note here\ngroup g\nA -> B : m\nend",
    "reverse-loop-no-group-control"           => "participant A\nparticipant B\nparticipant C\nC <- C : a reverse loop label",
  }.each do |file, body|
    it "draws #{body.inspect} as the oracle does (#{file})" do
      OracleExpected.check("render/oracle/#{file}.svg") do
        svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")))
        # The group- fixtures carry the picture oracle's group body rects.
        recorded = OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "#{file}.svg"])
        SvgGeometry.difference(recorded, svg, drop_body_frames: file.starts_with?("group-")).should be_nil
      end
    end
  end

  # `drop_body_frames` takes out one rect per group from 1.2026.8's SVG
  # (two groups, two rects) and nothing from the shard's, which draws each
  # frame once: the comparison would still see a doubled frame there.
  it "drops one body rect per group from 1.2026.8's SVG and none from the shard's" do
    recorded = File.read(Path[__DIR__, "fixtures", "render", "oracle", "group-box-clears-nested.svg"])
    (SvgGeometry.elements(recorded).size - SvgGeometry.without_body_frames(recorded).size).should eq(2)
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\ngroup g\ngroup h\nA -> B : m\nend\nend\nbox X\nparticipant C\nend box\nC -> A : c\n@enduml\n")))
    SvgGeometry.without_body_frames(svg).size.should eq(SvgGeometry.elements(svg).size)
  end

  # A cleared frame wider than everything the canvas measures: 1.2026.8
  # draws every primitive as the shard does, but its canvas reaches the
  # frame by a rule not yet found (burl-ff, 2026-10-14: 290 against 283;
  # with no self-loop at all, 263 against 259). A frame that would be drawn
  # past the canvas is refused by name, at its box's line: a loop and a note
  # in either order, two boxes, the mirror on the left, and an hnote with no
  # loop at all. The controls above draw.
  {
    {"box \"b\"\nparticipant A\nparticipant B\nend box\nA -> A : act\nnote over A, B : a much longer self loop label here", 3},
    {"box \"b\"\nparticipant A\nparticipant B\nend box\nnote over A, B : a much longer self loop label here\nA -> A : act", 3},
    {"box \"b\"\nparticipant A\nend box\nbox \"c\"\nparticipant B\nend box\nA -> A : act\nnote over A, B : a much longer self loop label here", 6},
    {"participant Z\nbox \"b\"\nparticipant A\nparticipant B\nend box\nZ -> A : m\nB <- B : act\nnote over A, B : a much longer self loop label here", 4},
    {"participant A\nbox \"b\"\nparticipant E\nend box\nhnote over E : s\nnote over A, E : a much longer self loop label here", 4},
    {"participant Z\nbox \"b\"\nparticipant E\nparticipant F\nend box\nZ -> E : m\nF <- F : a much longer self loop label here\nnote over E, F : a much longer self loop label here", 4},
  }.each do |body, line|
    it "refuses a box frame past the canvas's edge, at line #{line}: #{body.lines.last(2).join(" / ").inspect}" do
      e = expect_raises(PlantUML::Render::Refused, "a box frame wider than the canvas measures") do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
      end
      e.line_number.should eq(line)
    end
  end

  # A refusal names its first offending line, box or no box: the clearing
  # pass measures self-loops ahead of the messages before them, and must
  # not get to refuse first (burl-ff, 2026-10-14: 24 autonumber refusals
  # had moved to a later self-loop). Line 4 (or 8) is the first message to
  # use the refused format, line 5 (or 9) a self-loop that would refuse it
  # too. The frame refusal above is the one exception: it needs the solved
  # canvas, so a refusal the solve raises comes first whatever its line.
  {
    {"autonumber \"<i>0</i>\"\nA -> B : first\nA -> A : loop", 4},
    {"box \"b\"\nparticipant A\nparticipant B\nend box\nautonumber \"<i>0</i>\"\nA -> B : first\nA -> A : loop", 8},
    {"box \"b\"\nparticipant A\nparticipant B\nend box\nautonumber \"<i>0</i>\"\nA -> B : first\nautonumber stop\nA -> A : act\nnote over A, B : a much longer self loop label here", 8},
  }.each do |body, line|
    it "names the first refused line, #{line}, ahead of a later self-loop: #{body.lines.first.inspect}" do
      e = expect_raises(PlantUML::Render::Refused, "an autonumber format") do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
      end
      e.line_number.should eq(line)
    end
  end

  # A note or a self-loop past a last box's edge, but inside the margin
  # its title already gives that edge: 1.2026.8 grows nothing, so nothing
  # is cleared, and the canvas is ruling I's 1.2026.8 reach (206; 1.2026.3
  # draws 190). The frame is the same in both.
  {
    {"B <- B : s", 198, 172.548},
    {"note right of B : n", 191, 165.548},
    {"B -> B : s", 198, 172.548},
  }.each do |tail, height, frame_h|
    it "keeps 1.2026.8's reach past a titled last box with #{tail.inspect} inside its margin" do
      body = "participant A\nbox \"a medium title here\"\nparticipant B\nend box\nA -> B\n#{tail}"
      l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
      {l.width_px, l.height_px}.should eq({206, height})
      l.boxes.map { |b| {b.frame.x.round(3), b.frame.y, b.frame.w.round(3), b.frame.h.round(3)} }.should eq([{38.946, 11.0, 150.451, frame_h}])
    end
  end

  # Both versions agree here (2026-10-05, to three decimals): the outer
  # title is the wider, so A keeps the outer box's margin, not the inner
  # one's. A column's margin is the largest any box asks of it.
  it "keeps the largest margin a column's boxes ask for" do
    body = "box \"a much longer outer title\"\nbox \"in\"\nparticipant A\nend box\nparticipant B\nend box\nparticipant C\nA -> C : x"
    l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
    {l.width_px, l.height_px}.should eq({272, 194})
    l.boxes.map { |b| {b.frame.x.round(3), b.frame.y.round(3), b.frame.w.round(3), b.frame.h.round(3)} }.should eq([
      {16.0, 11.0, 207.103, 168.254}, {16.0, 33.706, 98.788, 145.548},
    ])
    l.columns.map { |c| c.head.x.round(3) }.should eq([85.215, 130.788, 239.103])
  end
end

# The oracle's own SVG for two participants sharing a stereotype, then a
# non-ASCII name and a plain one (1.2026.3 / 208af3a, 2026-10-05; its
# processing instructions cut). Two lifelines are titled `..S..`, so
# only their position tells them apart.
describe "OracleGeometry's lifelines" do
  stereo = "@startuml\n!pragma teoz true\nparticipant A <<S>>\nparticipant B <<S>>\nparticipant \"Ünï\" as U\nparticipant C\nA -> B : x\nB -> U\nU -> C\n@enduml\n"
  svg = OracleSvg.parse(File.read(Path[__DIR__, "fixtures", "render", "oracle-stereotypes.svg"]))

  it "reads each participant's lifeline by its column, titles shared or not" do
    g = OracleGeometry.new(svg, PlantUML.parse(stereo))
    {"A", "B", "U", "C"}.map { |id| g.lifeline(id).x!.lo }.should eq({27.213, 71.6389, 117.1008, 156.7738})
  end

  it "fails, naming both, when a column's title is not its participant's" do
    plain = stereo.sub("participant B <<S>>", "participant B")
    expect_raises(GeometrySteps::Failure, %((column 2) is titled "..S..", not "B")) do
      OracleGeometry.new(svg, PlantUML.parse(plain)).lifeline("B")
    end
  end

  it "fails when the lifelines drawn and the participants differ in number" do
    more = stereo.sub("participant C", "participant C\nparticipant D")
    expect_raises(GeometrySteps::Failure, "4 lifelines drawn for 5 participants") do
      OracleGeometry.new(svg, PlantUML.parse(more)).lifeline("A")
    end
  end

  # The oracle's SVG with `order` (2026-10-05): drawn A, C, B, which is
  # the order the parser already lists them in.
  it "reads lifelines by position under `order` too" do
    src = "@startuml\n!pragma teoz true\nparticipant A\nparticipant B order 30\nparticipant C order 10\nA -> B : x\nC -> A\n@enduml\n"
    g = OracleGeometry.new(OracleSvg.parse(File.read(Path[__DIR__, "fixtures", "render", "oracle-order.svg"])), PlantUML.parse(src))
    {"A", "C", "B"}.map { |id| g.lifeline(id).x!.lo }.should eq({21.473, 54.3699, 87.3439})
  end

  # The oracle's own SVGs (byte for byte the shard's too): under `hide
  # unlinked` the drawn columns are the linked ones, and the hidden
  # participant has no lifeline to read.
  it "reads lifelines by drawn column under `hide unlinked`" do
    src = "@startuml\n!pragma teoz true\nhide unlinked\nparticipant Idle\nA -> B : hi\n@enduml\n"
    g = OracleGeometry.new(OracleSvg.parse(File.read(Path[__DIR__, "fixtures", "render", "hide-unlinked.svg"])), PlantUML.parse(src))
    {g.lifeline("A").x!.lo, g.lifeline("B").x!.lo}.should eq({21.473, 56.861})
    expect_raises(GeometrySteps::Failure, /hidden/) { g.lifeline("Idle") }
  end

  # Under `hide stereotype` the oracle titles the lifeline by its name.
  it "expects a name, not the stereotype, as the title under `hide stereotype`" do
    src = "@startuml\n!pragma teoz true\nhide stereotype\nparticipant A <<S>>\nA -> B : hi\n@enduml\n"
    g = OracleGeometry.new(OracleSvg.parse(File.read(Path[__DIR__, "fixtures", "render", "hide-stereotype.svg"])), PlantUML.parse(src))
    g.lifeline("A").x!.lo.should eq(21.473)
  end
end

# What `OracleGeometry` reads of messages, on SVGs the oracle drew (each
# fixture here is byte for byte the oracle's, and the shard's).
describe "OracleGeometry's messages" do
  fixture = ->(file : String, body : String) do
    src = "@startuml\n!pragma teoz true\n#{body}\n@enduml\n"
    OracleGeometry.new(OracleSvg.parse(File.read(Path[__DIR__, "fixtures", "render", file])), PlantUML.parse(src))
  end

  # The box the layout's own label ref gives (F2, above): the two seams
  # agree on what a label's box is.
  it "reads a label's box with the oracle's ascent and descent" do
    b = fixture.call("t1-p02.svg", "Alice -> Bob : hello").label(1)
    {b.x!.lo, b.x!.hi, b.y!.lo, b.y!.hi}.map(&.round(3)).should eq({39.393, 69.332, 56.068, 73.774})
  end

  # An autonumber is a bold text before the lines; it used to end the
  # message, so the lines that followed were nobody's and both sides
  # counted 0 label lines.
  it "keeps an autonumbered label's lines and number with their message" do
    g = fixture.call("autonumber-lines.svg", "autonumber\nA -> A : x\\ny\nA -> B : first\\nsecond")
    g.label_lines(2).should eq(2)
    g.message(2).numbers.map(&.text).should eq(["2"])
    g.label(2).x!.lo.should eq(g.message(2).numbers[0].f("x"))
  end

  it "splits a labelled `&` row into its members" do
    g = fixture.call("parallel.svg", "A -> B : one\n& C -> D : a two\\nline\nA -> D : after")
    a = g.arrow(2)
    {a.x!.lo, a.x!.hi, a.y!.lo}.should eq({101.678, 157.127, 93.4799})
    g.label_lines(2).should eq(2)
    g.arrow(3).y!.lo.should eq(125.186)
  end

  it "splits an unlabelled `&` row by its second head" do
    g = fixture.call("oracle-amp-bare.svg", "A -> B\n& C -> D\nB -> C : x")
    {g.arrow(1).x!.lo, g.arrow(1).x!.hi}.should eq({21.473, 52.4959})
    {g.arrow(2).x!.lo, g.arrow(2).x!.hi}.should eq({87.4699, 119.0039})
    g.arrow(3).y!.lo.should eq(89.7739)
  end

  # An unlabelled `&` pair whose heads are lines (`->>`): the reader
  # cannot split it, and says so without claiming the SVG draws one arrow
  # (the oracle's own SVG, 1.2026.3, 2026-10-05).
  it "fails on an unlabelled open-headed `&` pair, counting what it grouped" do
    g = fixture.call("oracle-amp-open-heads.svg", "A ->> B\n& C ->> D")
    expect_raises(GeometrySteps::Failure, /groups the SVG's arrow shapes into 1 and the parser has 2.*head drawn as lines/) { g.arrow(2) }
  end
end

# What later slices draw through (plan 318): lifeline breaks for slice 4,
# the column and message hooks for slice 3. Each is off by default, which
# the byte fixtures above hold; these say what each does once used.
#
# Later slices register into these hooks when their files load, so every
# example here runs with them emptied (`HookSpec.bare`) and puts back what
# was there, whatever happens: an example that cleared them would lay out
# every later one as if those slices did not exist (burl-3a, 2026-10-05).
module HookSpec
  alias R = PlantUML::Render

  def self.bare(&)
    ends, gaps, rows = R::MessageTile::END_HOOKS.dup, R::MessageTile::GAP_HOOKS.dup, R::MessageTile::ROW_HOOKS.dup
    drawers, accepts = R::Page::DRAWERS.dup, R::MessageTile.accepts_activation?
    {R::MessageTile::END_HOOKS, R::MessageTile::GAP_HOOKS, R::MessageTile::ROW_HOOKS}.each(&.clear)
    R::Page::DRAWERS.clear
    R::MessageTile.accepts_activation = false
    yield
  ensure
    R::MessageTile::END_HOOKS.replace(ends.not_nil!)
    R::MessageTile::GAP_HOOKS.replace(gaps.not_nil!)
    R::MessageTile::ROW_HOOKS.replace(rows.not_nil!)
    R::Page::DRAWERS.replace(drawers.not_nil!)
    R::MessageTile.accepts_activation = accepts.not_nil!
  end

  def self.layout(src : String) : R::Layout
    R::Layout.compute(PlantUML.parse(src))
  end
end

describe "the hooks slice 2 leaves for slices 3 and 4" do
  src = "@startuml\n!pragma teoz true\nA -> B : x\nA -> B : y\n@enduml\n"
  # A label wide enough that it, not the two heads, sets the gap.
  wide = "@startuml\n!pragma teoz true\nA -> B : a label wide enough to set the gap\n@enduml\n"

  # The oracle's delay (`A -> B : x`, `...`, `A -> B : y`, 2026-10-05):
  # A's lifeline a group 44.0679-83.7739, a 1,4-dotted line to 111.7739,
  # a group from there on.
  it "draws a broken lifeline as titled pieces with a dotted line between" do
    HookSpec.bare do
      layout = HookSpec.layout(src)
      layout.context.break_lifelines(83.7739 - layout.oy, 111.7739 - layout.oy)
      a = layout.columns.first
      svg = PlantUML::Render::Svg.render(layout)
      pieces = svg.scan(/<g><title>A<\/title>.*?<\/g>|<line style="[^"]*1,4;"[^>]*x1="21.473"[^>]*>/).map(&.[0])
      pieces.size.should eq(3)
      pieces[0].should contain(%(y1="44.0679" y2="83.7739"))
      pieces[1].should contain(%(y1="83.7739" y2="111.7739"))
      pieces[2].should contain(%(y1="111.7739" y2="#{PlantUML::Render::Svg.num(a.bottom)}"))
    end
  end

  # Two delays in a row (burl-66, 2026-10-05): one dotted line each, no
  # piece between them.
  it "draws two touching breaks as two dotted lines between two pieces" do
    HookSpec.bare do
      layout = HookSpec.layout(src)
      layout.context.break_lifelines(40.0, 50.0)
      layout.context.break_lifelines(50.0, 60.0)
      svg = PlantUML::Render::Svg.render(layout)
      kinds = svg.scan(/<g><title>A<\/title>|<line style="[^"]*1,4;"[^>]*x1="21.473"/).map { |md| md[0].starts_with?("<g>") ? "piece" : "dotted" }
      kinds.should eq(["piece", "dotted", "dotted", "piece"])
    end
  end

  # A drawer runs after the tiles and before the lifelines are listed:
  # what it appends after A's lifeline comes before B's.
  it "writes what a drawer buffers after a lifeline right after it" do
    HookSpec.bare do
      PlantUML::Render::Page::DRAWERS << ->(_l : PlantUML::Render::Layout, s : PlantUML::Render::DL::Sink) do
        s.after_lifeline(0) << PlantUML::Render::DL::Rect.new(1.0, 2.0, 3.0, 4.0, PlantUML::Render::DL::Paint.new(fill: "#ABCDEF"))
        nil
      end
      svg = PlantUML::Render::Svg.render(HookSpec.layout(src))
      svg.should match(/<title>A<\/title>[^!]*<\/g><rect fill="#ABCDEF" height="4" width="3" x="1" y="2"\/><g><title>B<\/title>/)
    end
  end

  it "adds END_HOOKS' shift to both ends of an arrow" do
    HookSpec.bare do
      base = HookSpec.layout(src).messages.first
      PlantUML::Render::MessageTile::END_HOOKS << ->(_c : PlantUML::Render::Context, _t : PlantUML::Render::MessageTile, _id : String, left : Bool) { left ? 2.0 : -3.0 }
      m = HookSpec.layout(src).messages.first
      m.shaft[0].should be_close(base.shaft[0] + 2, 1e-9)
      m.tip_x.should be_close(base.tip_x - 3, 1e-9)
    end
  end

  it "adds GAP_HOOKS' gap to the room a label takes" do
    HookSpec.bare do
      wl = HookSpec.layout(wide)
      PlantUML::Render::MessageTile::GAP_HOOKS << ->(_c : PlantUML::Render::Context, _t : PlantUML::Render::MessageTile) { 5.0 }
      l = HookSpec.layout(wide)
      (l.columns[1].x - l.columns[0].x).should be_close(wl.columns[1].x - wl.columns[0].x + 5, 1e-9)
    end
  end

  it "holds a message row at ROW_HOOKS' least height" do
    HookSpec.bare do
      base = HookSpec.layout(src)
      PlantUML::Render::MessageTile::ROW_HOOKS << ->(_c : PlantUML::Render::Context, t : PlantUML::Render::MessageTile) { t.index == 1 ? 100.0 : nil }
      l = HookSpec.layout(src)
      lh = PlantUML::Render::TableMeasure.default.line_height(13.0)
      (l.height - base.height).should be_close(100 - (lh + 14), 1e-9)
    end
  end

  it "draws an activation on a message only once a slice accepts it" do
    HookSpec.bare do
      act = "@startuml\n!pragma teoz true\nA -> B ++ : x\n@enduml\n"
      expect_raises(PlantUML::Render::Refused, "an activation on a message") { HookSpec.layout(act) }
      PlantUML::Render::MessageTile.accepts_activation = true
      HookSpec.layout(act).messages.size.should eq(1)
    end
  end

  # Set from a tile while the rows are solved (here a ROW_HOOKS entry that
  # answers nil), as slice 3's create and destroy will.
  it "starts and stops a lifeline, and moves a head, where a column says" do
    HookSpec.bare do
      base = HookSpec.layout(src)
      PlantUML::Render::MessageTile::ROW_HOOKS << ->(ctx : PlantUML::Render::Context, _t : PlantUML::Render::MessageTile) do
        b = ctx.column("B")
        b.lifeline_from, b.lifeline_to, b.created_at = 20.0, 30.0, {b.left, 5.0}
        nil.as(Float64?)
      end
      l = HookSpec.layout(src)
      b = l.columns[1]
      {b.top - l.oy, b.bottom - l.oy}.should eq({20.0, 30.0})
      {b.head.x, b.head.y}.should eq({base.columns[1].head.x, l.oy + 5.0})
      PlantUML::Render::Svg.render(l).should contain(%(y1="#{PlantUML::Render::Svg.num(l.oy + 20)}" y2="#{PlantUML::Render::Svg.num(l.oy + 30)}"))
    end
  end

  # What `bare` promises a later slice: its registrations survive.
  it "puts back whatever a later slice registered" do
    hook = ->(_c : PlantUML::Render::Context, _t : PlantUML::Render::MessageTile) { 1.0 }
    PlantUML::Render::MessageTile::GAP_HOOKS << hook
    before = PlantUML::Render::MessageTile.accepts_activation?
    PlantUML::Render::MessageTile.accepts_activation = true
    expect_raises(Exception, "inside") do
      HookSpec.bare do
        PlantUML::Render::MessageTile::GAP_HOOKS.should be_empty
        PlantUML::Render::MessageTile.accepts_activation?.should be_false
        raise "inside"
      end
    end
    PlantUML::Render::MessageTile::GAP_HOOKS.last.should eq(hook)
    PlantUML::Render::MessageTile.accepts_activation?.should be_true
  ensure
    PlantUML::Render::MessageTile::GAP_HOOKS.pop
    PlantUML::Render::MessageTile.accepts_activation = before.not_nil!
  end
end

# (a), burl-44, 2026-10-11: a label's line and a participant's name are
# sized as written and drawn without the blanks at either end, from where
# their first character would have been, as a note's line is (u59).
# Texts, x and canvas as 1.2026.8 draws them; a name of blanks alone is
# drawn as U+00A0s (1.2026.8 writes them raw, 1.2026.3 as `&#160;`).
describe "a label's line and a participant's name, without their end blanks" do
  {
    "A -> B : x \\ny"                      => {[{"x", 28.473}, {"y", 28.473}], "78x156"},
    "A -> B : x\\n y"                      => {[{"x", 28.473}, {"y", 31.853}], "78x156"},
    "A -> A : x \\ny"                      => {[{"x", 28.473}, {"y", 28.473}], "82x169"},
    "A -> B ++ : m\nreturn x \\ny"         => {[{"m", 28.473}, {"x", 38.473}, {"y", 38.473}], "85x188"},
    "participant \" a \" as P\nA -> P : m" => {[{"a", 20.64}, {"a", 20.64}, {"m", 41.567}], "83x138"},
    "participant \"  \" as P\nA -> P : m"  => {[{"  ", 17.0}, {"  ", 17.0}, {"m", 37.64}], "79x138"},
    # The name trimmed under a stereotype, which centres the block on the
    # name as written (burl-44, 2026-10-14, at the rebase onto stereotypes).
    "participant \" a \" as P <<X>>\nA -> P : m" => {[{"&#171;X&#187;", 17.0}, {"a", 23.44}, {"&#171;X&#187;", 17.0}, {"a", 23.44}, {"m", 44.367}], "88x176"},
  }.each do |body, (want, size)|
    it "draws #{body.inspect} as 1.2026.8 does" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml")))
      got = svg.scan(/<text[^>]*\sx="([0-9.]+)"[^>]*>([^<]*)<\/text>/).map { |m| {m[2].gsub("&#160;", " "), m[1].to_f} }
      got = got.reject { |(t, _)| t.in?("A", "B", "P") }
      root = svg[/viewBox="0 0 (\d+) (\d+)"/, 1] + "x" + svg[/viewBox="0 0 (\d+) (\d+)"/, 2]
      ok = got.size == want.size && got.zip(want).all? { |(t, x), (wt, wx)| t == wt && (x - wx).abs <= 0.0006 }
      {body, ok, root}.should eq({body, true, size})
    end
  end
end

# A divider's box is its text plus the trailing spaces the label keeps, and no
# more (08 T142, corrected 2026-10-15, plan 318, lane-puml-divider; corpus
# c0494). Each fixture is the picture oracle's own SVG
# (`fixtures/render/oracle/`, recorded 2026-10-15 from the jar), compared
# element by element. The first five were drawn one space (3.38) too wide
# before; the controls, which keep at least one trailing space, were already
# right.
describe "dividers as the oracle sizes them (T142)" do
  {
    "divider-no-spaces"                    => "==tight==",
    "divider-leading-space"                => "== tight==",
    "divider-inner-space"                  => "==a b==",
    "divider-leading-three"                => "==   lead==",
    "divider-no-spaces-lead"               => "==lead==",
    "divider-trailing-space-control"       => "==tight ==",
    "divider-both-spaces-control"          => "== spaced ==",
    "divider-two-spaces-control"           => "==  two  ==",
    "divider-leading-and-trailing-control" => "==   lead   ==",
  }.each do |file, line|
    it "draws #{line.inspect} as the oracle does (#{file})" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m1\n#{line}\nA -> B : m3\n@enduml\n")))
      SvgGeometry.difference(File.read(Path[__DIR__, "fixtures", "render", "oracle", "#{file}.svg"]), svg).should be_nil
    end
  end
end

# A control character after a divider's label widens the box by Noto
# Sans's glyph 0, emboldened, and is not drawn (plan 318, BUG SVGDIVTRIM,
# 2026-11-07). No face in 1.2026.8's composite maps VT, FF or U+0001 to
# U+001F. The shard trimmed them all and drew `==d<VT>==` 22.401 wide,
# where the jar draws 30.608. U+0000 is the control: Noto Sans maps it
# to an advance of 0, which bold does not widen, so it stays 22.401.
# Each fixture is the jar's own SVG, recorded that day.
describe "a control after a divider's label (SVGDIVTRIM)" do
  {
    "divider-trailing-vt"     => "==d\v==",
    "divider-trailing-ff"     => "==d\f==",
    "divider-trailing-01"     => "==d\u0001==",
    "divider-trailing-1c"     => "==d\u001C==",
    "divider-trailing-1d"     => "==d\u001D==",
    "divider-trailing-1e"     => "==d\u001E==",
    "divider-trailing-1f"     => "==d\u001F==",
    "divider-trailing-two-vt" => "==d\v\v==",
    "divider-spaced-vt"       => "== d\v ==",
    "divider-spaced-1f"       => "== d\u001F ==",
    "divider-both-ff"         => "==\fd\f==",
    "divider-space-then-vt"   => "== d \v==",
    "divider-vt-space-vt"     => "== d\v \v ==",
    "divider-trailing-nul"    => "==d\u0000==",
  }.each do |file, line|
    it "draws #{line.inspect} as the oracle does (#{file})" do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m1\n#{line}\nA -> B : m3\n@enduml\n")))
      SvgGeometry.difference(File.read(Path[__DIR__, "fixtures", "render", "oracle", "#{file}.svg"]), svg).should be_nil
    end
  end
end

# A tab after a divider's label is refused by name (08 T142, 2026-10-16,
# plan 318, lane-puml-dividertab): 1.2026.8 expands it to a tab stop that
# is not measured (75.04 for `== sect<TAB>==` where the shard drew 74.117).
# burl-ff's probes t1-t4 are refused at their line. Its controls draw as
# before: spaces alone (t5, t6), and a leading tab, which the regex's
# first spaces take. A tab inside the label is refused as before, by the
# width tables, which have no U+0009 (t7).
describe "a tab after a divider's label (T142)" do
  {"== sect\t==", "== sect\t ==", "== sect \t==", "==\tsect\t=="}.each do |line|
    it "refuses #{line.inspect} by name at its line" do
      e = expect_raises(PlantUML::Render::Refused, "a tab after a divider's label") do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m1\n#{line}\nA -> B : m3\n@enduml\n"))
      end
      e.line_number.should eq(4)
    end
  end
  {"== sect ==", "== sect  ==", "==\tsect =="}.each do |line|
    it "draws #{line.inspect}" do
      PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m1\n#{line}\nA -> B : m3\n@enduml\n"))
    end
  end
  it "still refuses a tab inside the label, by the width tables" do
    expect_raises(PlantUML::Render::Refused, "no glyph for U+0009") do
      PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m1\n== se\tct ==\nA -> B : m3\n@enduml\n"))
    end
  end
end

# PAGECHROME: `skinparam defaultTextAlignment center` centres a header on every page
# (probed on 1.2026.10: sequence, description and class pages).
describe "a sequence page's header under defaultTextAlignment center" do
  it "is centred, not on the right" do
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nskinparam defaultTextAlignment center\nheader H\nAlice -> Bob : hi\n@enduml")))
    svg.should contain(%(x="53.2779"))
  end

  it "refuses a header of more than one line there, by name" do
    d = PlantUML.parse("@startuml\nskinparam defaultTextAlignment center\nheader\nH\nI\nendheader\nAlice -> Bob : hi\n@enduml")
    expect_raises(PlantUML::Render::Refused, /a header of more than one line under defaultTextAlignment center/) { PlantUML::Render::Layout.compute(d) }
  end
end
