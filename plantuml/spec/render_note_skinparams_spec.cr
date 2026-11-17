require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# 07's two skinparams that reach notes as well as heads and messages
# (plan 318, lane-puml-geom6), against the oracle's own SVG under teoz
# (`o3/`). It was first recorded 2026-10-11 on 1.2026.3, where each case
# agreed with 1.2026.8; it is re-recorded from the pinned target. In the
# MinClassWidth cases the target centres each participant's name in its
# widened head, and the shard does too (`Heads.texts`; plan 1354, M3).
module NoteSkinparamSpec
  def self.shard(body : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")))
  end

  def self.holds(file : String, body : String) : Nil
    recorded = OracleExpected.read(Path[__DIR__, "fixtures", "render", "o3", "#{file}.svg"])
    svg = shard(body)
    SvgGeometry.difference(recorded, svg).should be_nil
    SvgGeometry.size_difference(recorded, svg).should be_nil
  end
end

# `MinClassWidth N`: a folded note's text block is at least N, an hnote's
# and an rnote's are not, and every column follows from the note's width
# by the rules notes already go by. 132 cases (three shapes; left, right,
# over one and two columns, across, on a message, `&`, in a group and an
# else, centred; N from 30 to 200, short text and long) equal both
# versions, groups following 1.2026.8 as ruling I has them. (A note
# on a self-message, 3 more, is refused on master for another reason.)
describe "skinparam MinClassWidth with a note" do
  {
    "minclass-note-left-50"             => "skinparam MinClassWidth 50\nparticipant A\nparticipant B\nA -> B : m\nnote left of A : n",
    "minclass-note-right-50"            => "skinparam MinClassWidth 50\nparticipant A\nparticipant B\nA -> B : m\nnote right of A : n",
    "minclass-note-over-50"             => "skinparam MinClassWidth 50\nparticipant A\nparticipant B\nA -> B : m\nnote over A : n",
    "minclass-note-two-columns-50"      => "skinparam MinClassWidth 50\nparticipant A\nparticipant B\nA -> B : m\nnote over A, B : n",
    "minclass-note-right-90"            => "skinparam MinClassWidth 90\nparticipant A\nparticipant B\nA -> B : m\nnote right of A : n",
    "minclass-note-over-90"             => "skinparam MinClassWidth 90\nparticipant A\nparticipant B\nA -> B : m\nnote over A : n",
    "minclass-note-two-columns-long-90" => "skinparam MinClassWidth 90\nparticipant A\nparticipant B\nA -> B : m\nnote over A, B : a rather long note text here",
    "minclass-hnote-90"                 => "skinparam MinClassWidth 90\nparticipant A\nparticipant B\nA -> B : m\nhnote over A : n",
    "minclass-rnote-90"                 => "skinparam MinClassWidth 90\nparticipant A\nparticipant B\nA -> B : m\nrnote over A : n",
    "minclass-note-left-150"            => "skinparam MinClassWidth 150\nparticipant A\nparticipant B\nA -> B : m\nnote left of A : n",
    "minclass-note-left-long-150"       => "skinparam MinClassWidth 150\nparticipant A\nparticipant B\nA -> B : m\nnote left of A : a rather long note text here",
    "minclass-note-message-left-120"    => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote left : on msg",
    "minclass-note-message-right-120"   => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote right : on msg",
    "minclass-note-amp-120"             => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\n& note over C : amp",
    "minclass-note-across-120"          => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nnote across : across all",
    "minclass-note-lines-120"           => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nnote over A : two\\nlines of text",
    "minclass-notes-both-sides-120"     => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nnote left of B : x\nnote right of B : y",
    "minclass-note-wide-span-120"       => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote over A, C : wide span",
    "minclass-note-centred-120"         => "skinparam MinClassWidth 120\nparticipant A\nparticipant B\nparticipant C\nskinparam defaultTextAlignment center\nnote over A : x\\nlonger",
  }.each do |file, body|
    it "draws #{body.lines.last} as the oracle does (#{file})" do
      OracleExpected.check("render/o3/#{file}.svg") { NoteSkinparamSpec.holds(file, body) }
    end
  end
end

# `wrapWidth N` (07, T3) wraps a note's text as it wraps a message's
# label: greedily, word by word, each word its own text with a no-break
# space's between. Every shape and position; 30 cases at 60, 120 and 200
# equal both versions (1.2026.8 writing the no-break space raw).
describe "skinparam wrapWidth with a note" do
  {
    "wrap-note-over-60"         => "skinparam wrapWidth 60\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote over A : a note with many words that would wrap somewhere",
    "wrap-note-left-120"        => "skinparam wrapWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote left of A : a note with many words that would wrap somewhere",
    "wrap-note-right-200"       => "skinparam wrapWidth 200\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote right of A : a note with many words that would wrap somewhere",
    "wrap-hnote-60"             => "skinparam wrapWidth 60\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nhnote over A : a note with many words that would wrap somewhere",
    "wrap-rnote-120"            => "skinparam wrapWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nrnote over A : a note with many words that would wrap somewhere",
    "wrap-note-two-columns-120" => "skinparam wrapWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote over A, C : a note with many words that would wrap somewhere",
    "wrap-note-lines-60"        => "skinparam wrapWidth 60\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote over A : first line here\\nsecond line is longer than the first",
    "wrap-note-long-word-60"    => "skinparam wrapWidth 60\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote over A : averyveryverylongsingleword and more",
    "wrap-note-message-60"      => "skinparam wrapWidth 60\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote right : on the message with words to wrap",
    "wrap-note-message-120"     => "skinparam wrapWidth 120\nparticipant A\nparticipant B\nparticipant C\nA -> B : m\nnote right : on the message with words to wrap",
  }.each do |file, body|
    it "draws #{body.lines.last} as the oracle does (#{file})" do
      OracleExpected.check("render/o3/#{file}.svg") { NoteSkinparamSpec.holds(file, body) }
    end
  end

  it "refuses what it has not measured, by name" do
    {"skinparam wrapWidth 60\nskinparam defaultTextAlignment center\nnote over A : some words to wrap" => "wrapWidth with defaultTextAlignment center on a note",
     "skinparam wrapWidth 60\nnote over A : two  spaces"                                               => "a wrapped note line with a run of spaces or a tab",
     "skinparam wrapWidth 60\nnote over A : a\tb"                                                      => "a wrapped note line with a run of spaces or a tab",
     "skinparam wrapWidth 0\nnote over A : n"                                                          => "skinparam wrapWidth 0"}.each do |body, reason|
      expect_raises(PlantUML::Render::Refused, reason) { NoteSkinparamSpec.shard("participant A\n#{body}") }
    end
  end
end
