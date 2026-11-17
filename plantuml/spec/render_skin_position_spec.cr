require "./spec_helper"
require "../src/plantuml/render"

# A skinparam written after an element it would reach (plan 318,
# lane-puml-notefill). 1.2026.8 applies a positional key only to elements
# created after its line; the shard refuses it by name rather than
# recolour what came before. The jar's verdicts are in
# `render/skin_position.tsv` and on plantuml.burl note 52.
module SkinPositionSpec
  def self.svg(body : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")))
  end

  def self.refusal(key : String, noun : String, verb : String) : String
    "skinparam #{key} written after the #{noun} it would #{verb} (1.2026.8 applies it only from its line onward)"
  end
end

describe "a skinparam written after an element it would reach" do
  # The filed shape (e04): the jar fills the note #FEFFDD, the default,
  # where master filled it #EEEEEE. e04c puts a message in place of the
  # second activate, and the jar draws it the same.
  it "refuses noteBackgroundColor after the note (e04, e04c)" do
    {"activate B", "A -> B : y"}.each do |last|
      body = "activate B\nA -> B : x\nnote right of B : a note\nskinparam noteBackgroundColor #eeeeee\n#{last}"
      expect_raises(PlantUML::Render::Refused, SkinPositionSpec.refusal("noteBackgroundColor", "note", "colour")) do
        SkinPositionSpec.svg(body)
      end
    end
  end

  # The same shape with declared participants and a wider note, as
  # render_noteact_spec.cr's walk table had it before the refusal.
  it "refuses the late note colour after a note before an activate" do
    body = "participant A\nparticipant B\nactivate B\nA -> B : x\nnote right of B : a wider note\nskinparam noteBackgroundColor #eeeeee\nactivate B"
    expect_raises(PlantUML::Render::Refused, SkinPositionSpec.refusal("noteBackgroundColor", "note", "colour")) do
      SkinPositionSpec.svg(body)
    end
  end

  # e04b: written before the note, the jar fills it #EEEEEE.
  it "draws noteBackgroundColor written before the note (e04b)" do
    svg = SkinPositionSpec.svg("activate B\nA -> B : x\nskinparam noteBackgroundColor #eeeeee\nnote right of B : a note\nactivate B")
    svg.should contain(%(fill="#EEEEEE"))
  end

  # One key per element a positional key reaches, each written straight
  # after that element and before a second of the same kind: the jar
  # gives the second the key and not the first.
  {
    {"participant P\nskinparam participantBackgroundColor #EE0001\nparticipant Q", "participantBackgroundColor", "participant", "colour"},
    {"actor P\nskinparam actorFontColor #EE0001\nactor Q", "actorFontColor", "actor", "colour"},
    {"A -> B : x\nskinparam participantBorderColor #EE0001\nparticipant C", "participantBorderColor", "participant", "colour"},
    {"A -> B : x\nskinparam participantFontSize 20\nA -> C : y", "participantFontSize", "participant", "size"},
    {"A -> B : x\nhnote over A : h\nskinparam hnoteBorderColor #EE0001\nhnote over B : i", "hnoteBorderColor", "hnote", "colour"},
    {"A -> B : x\nrnote over A : r\nskinparam noteFontColor #EE0001\nnote over B : n", "noteFontColor", "rnote", "colour"},
    # A late `arrowColor` is drawn by position since lane-puml-c4rel
    # (render_arrow_colour_position_spec.cr, 08 T200); its font colour is not.
    {"A -> B : x\nskinparam arrowFontColor #EE0001\nB -> A : y", "arrowFontColor", "message", "colour"},
    {"A -> B : x\nskinparam sequenceArrowThickness 3\nB -> A : y", "sequenceArrowThickness", "message", "draw"},
    {"group g\nA -> B : x\nend\nskinparam sequenceGroupBodyBackgroundColor #EE0001", "sequenceGroupBodyBackgroundColor", "group", "colour"},
    {"A -> B : x\n== d ==\nskinparam sequenceDividerBorderColor #EE0001", "sequenceDividerBorderColor", "divider", "colour"},
    {"A -> B : x\nref over A, B : r\nskinparam sequenceReferenceHeaderBackgroundColor #EE0001", "sequenceReferenceHeaderBackgroundColor", "ref", "colour"},
    {"A -> B : x\nactivate B\nskinparam sequenceLifeLineBackgroundColor #EE0001\ndeactivate B", "sequenceLifeLineBackgroundColor", "activation", "colour"},
    {"A -> B ++ : x\nskinparam sequenceLifeLineBackgroundColor #EE0001\nB -> A -- : y", "sequenceLifeLineBackgroundColor", "activation", "colour"},
    {"A -> B : x\n... later ...\nskinparam sequenceDelayFontColor #EE0001", "sequenceDelayFontColor", "delay", "colour"},
    {"A -> B : x\nskinparam defaultFontColor #EE0001", "defaultFontColor", "participant", "colour"},
    {"participant A <<T>>\nskinparam participantBackgroundColor<<T>> #EE0001", "participantBackgroundColor<<T>>", "participant", "colour"},
    # A key naming two stereotypes reaches a participant carrying both
    # (burl-support's t4, t5; plan 1354 M8, 2026-11-17).
    {"participant A <<a>><<b>>\nskinparam participantBackgroundColor<<a&b>> #EE0001", "participantBackgroundColor<<a&b>>", "participant", "colour"},
    {"participant A <<a>><<a>>\nskinparam participantBackgroundColor<<a&a>> #EE0001", "participantBackgroundColor<<a&a>>", "participant", "colour"},
  }.each do |body, key, noun, verb|
    it "refuses #{key} after a #{noun}" do
      expect_raises(PlantUML::Render::Refused, SkinPositionSpec.refusal(key, noun, verb)) do
        SkinPositionSpec.svg(body)
      end
    end
  end

  # A stereotype-qualified key reaches only participants with that
  # stereotype, so one written after a participant without it is still
  # in time.
  it "draws a qualified key written after a participant without its stereotype" do
    svg = SkinPositionSpec.svg("participant A <<U>>\nskinparam participantBackgroundColor<<T>> #EE0001\nparticipant B <<T>>\nA -> B : x")
    svg.should contain(%(fill="#EE0001"))
  end

  # `a&b` reaches only a participant carrying both, so one written after a
  # participant with `<<a>>` alone is still in time for the next.
  it "draws an a&b key written after a participant carrying only a" do
    svg = SkinPositionSpec.svg("participant A <<a>>\nskinparam participantBackgroundColor<<a&b>> #EE0001\nparticipant B <<a>><<b>>\nA -> B : x")
    svg.should contain(%(fill="#EE0001"))
  end

  it "draws a positional key written after elements it does not reach" do
    svg = SkinPositionSpec.svg("A -> B : x\nskinparam noteBackgroundColor #EE0001\nnote right of B : n")
    svg.should contain(%(fill="#EE0001"))
  end

  # A global key reaches the whole diagram in the jar wherever it is
  # written, so written last it draws exactly as written first.
  {
    "maxMessageSize 30",
    "sequenceMessageAlign right",
    "backgroundColor #EE0001",
    "sequenceLifeLineBorderColor #EE0001",
  }.each do |line|
    it "draws a global key written last, as written first: #{line}" do
      body = "A -> B : a long message label here\nnote right of B : n\nB -> C : another long label"
      SkinPositionSpec.svg("#{body}\nskinparam #{line}").should eq(SkinPositionSpec.svg("skinparam #{line}\n#{body}"))
    end
  end
end

describe PlantUML::Render::SkinPosition do
  # A key the shard honours with no row would be drawn for the whole
  # diagram wherever it is written, unmeasured.
  it "classifies every key the shard draws or lays out" do
    honoured = PlantUML::Render::Skin::DRAWN + PlantUML::Render::DiagramChecks::ACCEPTED_SKINPARAMS
    (honoured.to_a - PlantUML::Render::SkinPosition::CLASSES.keys).sort.should eq([] of String)
  end

  it "draws a late key that a tile honours by position" do
    d = PlantUML.parse("@startuml\nnote over A : n\nskinparam noteBackgroundColor #EE0001\n@enduml\n")
    expect_raises(PlantUML::Render::Refused, "skinparam noteBackgroundColor written after the note") do
      PlantUML::Render::SkinPosition.check(d)
    end
    PlantUML::Render::SkinPosition.check(d, Set{"notebackgroundcolor"})
  end

  it "reads only the four classes" do
    PlantUML::Render::SkinPosition::CLASSES.values.uniq.sort.should eq(%w(global nodraw partial positional))
  end
end
