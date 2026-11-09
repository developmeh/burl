require "./spec_helper"
require "../src/plantuml/render"

# What stays drawn beside the two refusals of plan 318's "master draws it
# WRONG" pair: a participant's `[[url]]` and CJK in a wrapped label
# (lane-seqwrong, 2026-11-08). Each source is EQ against 1.2026.8 in the
# judge; here it is only asserted to draw rather than refuse.
describe "shapes beside the participant-link and wrapped-CJK refusals" do
  {
    "unwrapped CJK in a message"                 => "A -> B : 使用系统 ok",
    "a [[url label]] link in a message label"    => "A -> B : [[https://a.org lbl]] ok",
    "a wrapped label with no CJK"                => "skinparam maxMessageSize 150\nA -> B : plain words here",
    "CJK in a note with only maxMessageSize set" => "skinparam maxMessageSize 150\nA -> B : x\nnote right of B : 使用系统 ok",
    "a participant with no link"                 => "participant a\nparticipant b <<s>> #red\na -> b : hi",
    "a redeclared participant's ignored link"    => "participant a\nparticipant a [[https://a.org]]\na -> a : hi",
  }.each do |what, body|
    it "still draws #{what}" do
      svg = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml"))
      svg.columns.should_not be_empty
    end
  end
end
