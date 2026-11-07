require "./spec_helper"
require "../src/plantuml/render"

# Paul's 2026-10-12 quirk ballot: these are refused by name for good,
# out of scope, and no lane spends time on them. Each refusal is already
# asserted inside a table elsewhere, under an interpolated title that
# CONFORMANCE.md cannot cite; these name each one, so its row can.

private def layout_refusal(body : String, construct : String)
  expect_raises(PlantUML::Render::Refused, construct) do
    PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml"))
  end
end

describe "refused permanently (Paul, 2026-10-12)" do
  it "Q17: refuses returnfoo, which 1.2026.3 reads as a return labelled foo" do
    d = PlantUML.parse("@startuml\nA -> B ++ : x\nreturnfoo\n@enduml")
    d.unsupported.map(&.construct).should eq ["returnfoo"]
  end

  it "Q21: refuses an autonumber format with creole other than bold digits" do
    layout_refusal("autonumber \"<font color=red>0\"\nA -> B : x", "an autonumber format with creole other than bold digits")
  end

  # 1.2026.8 draws an unclosed `<b>` as it draws `<b>…</b>` (08 T180,
  # p15), but it is creole, and quirk 21 keeps every creole format but
  # `<b>…</b>` refused (burl-coordinator, 2026-11-06).
  it "Q21: refuses an unclosed <b> autonumber format" do
    layout_refusal("autonumber \"<b>[000]\"\nA -> B : x", "an autonumber format with creole other than bold digits (<b>[001])")
  end

  it "Q37: refuses a & row whose earlier member 1.2026.8 measures before its columns settle" do
    layout_refusal("participant A\nparticipant B\nparticipant C\nparticipant D\nparticipant E\nparticipant F\nopt\nA -> B : m\nD -> B\nend\n& loop 2\nF -> E\nend",
      "a & row whose earlier member 1.2026.8 measures before its columns settle")
  end

  it "Q38: refuses parallel messages from different senders whose spans overlap" do
    layout_refusal("participant A\nparticipant B\nparticipant C\nA -> C : w\n& B -> C : o",
      "parallel messages from different senders whose spans overlap")
  end

  it "Q40: refuses / notes on the same column" do
    layout_refusal("note over A : a\n/ note over A : b", "/ notes on the same column")
  end

  it "Q41: refuses a non-integer font size and an unlabelled message under SequenceMessageMargin" do
    layout_refusal("skinparam participantFontSize 13.5\nA -> B : x", "skinparam participantFontSize 13.5")
    layout_refusal("skinparam SequenceMessageMargin 4\nA -> B", "an unlabelled message under SequenceMessageMargin")
  end

  it "Q56: refuses an activation after a destroy" do
    layout_refusal("A -> D : y\ndestroy D\nD --> D ++", "an activation after a destroy")
  end

  it "Q59: keeps refusing a newpage title" do
    layout_refusal("A -> B : x\nnewpage Second Page\nA -> B : y", "a newpage title")
  end

  it "Q63: refuses in text art a group edge tied between members with different margins" do
    Dir.glob((Path[__DIR__] / "txt" / "unreproducible" / "*.puml").to_s).should_not be_empty
    Dir.glob((Path[__DIR__] / "txt" / "unreproducible" / "*.puml").to_s).each do |puml|
      expect_raises(PlantUML::Txt::NotDrawn, "a group edge tied between members with different margins") do
        PlantUML::Txt.render(PlantUML.parse(File.read(puml)))
      end
    end
  end

  it "Q64: refuses in text art a note on a message to or from the edge, in a group" do
    expect_raises(PlantUML::Txt::NotDrawn, "a note on a message to or from the edge, in a group") do
      PlantUML::Txt.render(PlantUML.parse("@startuml\ngroup g\n[-> A : x\nnote left : n\nend\n@enduml"))
    end
  end
end
