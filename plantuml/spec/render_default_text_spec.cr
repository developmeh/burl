require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# `defaultFontSize` and `defaultTextAlignment center` (07, T46, T58) in the
# tiles that did not read them before (plan 318, lane-puml-geom6): notes,
# dividers, delays, groups and refs. Measured 2026-10-11 under teoz on
# 1.2026.3 and 1.2026.8, which agree on every case here but the else
# (ruling I: 1.2026.8's, `oracle/`, its doubled frame dropped):
#
# - `defaultFontSize N` draws every text of these at N, the delay's 11,
#   the ref body's 12 and a group's bracketed 11 included;
# - a group's second label is a comment whose height past 15 the frame
#   grows by (`getSuppHeightForComment`): nothing at 11, 12.24 at 20;
# - `defaultTextAlignment center` centres each line of a note in a block
#   as wide as the widest, and a folded note grows 9 (its left padding
#   becomes its right one, 15); dividers, delays, groups and refs do not
#   move.
module DefaultTextSpec
  def self.shard(body : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")))
  end
end

describe "defaultFontSize and defaultTextAlignment in notes, dividers, delays, groups and refs" do
  {
    {"o3", "fs-note-20"}              => "skinparam defaultFontSize 20\nparticipant A\nparticipant B\nA -> B : msg\nnote left of A : a note\\nline two\nnote right of B : nr",
    {"o3", "fs-hnote-9"}              => "skinparam defaultFontSize 9\nparticipant A\nparticipant B\nA -> B : msg\nhnote over B : an hnote",
    {"o3", "fs-rnote-20"}             => "skinparam defaultFontSize 20\nparticipant A\nparticipant B\nA -> B : msg\nrnote over A, B : an rnote",
    {"o3", "fs-divider-20"}           => "skinparam defaultFontSize 20\nparticipant A\nparticipant B\nA -> B : msg\n== a divider ==\nB -> A : back",
    {"o3", "fs-delay-9"}              => "skinparam defaultFontSize 9\nparticipant A\nparticipant B\nA -> B : msg\n... a delay ...\nB -> A : back",
    {"o3", "fs-group-label-20"}       => "skinparam defaultFontSize 20\nparticipant A\nparticipant B\nA -> B : msg\ngroup grp [a label]\nA -> B : in\nend",
    {"o3", "fs-group-label-12"}       => "skinparam defaultFontSize 12\nparticipant A\nparticipant B\nA -> B : msg\ngroup grp [a label]\nA -> B : in\nend",
    {"o3", "fs-group-30"}             => "skinparam defaultFontSize 30\nparticipant A\nparticipant B\nA -> B : msg\ngroup grp\nA -> B : in\nend",
    {"o3", "fs-ref-20"}               => "skinparam defaultFontSize 20\nparticipant A\nparticipant B\nA -> B : msg\nref over A, B : ref text\\nsecond line",
    {"o3", "fs-note-message-9"}       => "skinparam defaultFontSize 9\nparticipant A\nparticipant B\nA -> B : msg\nnote right : on a message",
    {"o3", "align-note-left-lines"}   => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nnote left of A : a much longer line\\nx",
    {"o3", "align-note-over"}         => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nnote over A : x\\nlonger line",
    {"o3", "align-hnote"}             => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nhnote over A : x\\nlonger line",
    {"o3", "align-rnote"}             => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nrnote over A : x\\nlonger line",
    {"o3", "align-note-two-columns"}  => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nnote over A, B : x\\nlonger line",
    {"o3", "align-rnote-two-columns"} => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nrnote over A, B : x\\nlonger line",
    {"o3", "align-note-right"}        => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nnote right of A : a",
    {"o3", "align-note-block"}        => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nnote left of A\nmulti\nline block\nend note",
    {"o3", "align-note-message"}      => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nA -> B : msg\nnote right : on a message",
    {"o3", "align-divider"}           => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nA -> B : msg\n== a divider ==\nB -> A : back",
    {"o3", "align-delay"}             => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nA -> B : msg\n... a delay ...\nB -> A : back",
    {"o3", "align-group"}             => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nA -> B : msg\ngroup grp [a label]\nA -> B : in\nend",
    {"o3", "align-ref"}               => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nA -> B : msg\nref over A, B : ref text\\nsecond line",
    # `left` moves a ref's lines, centred by default, to the frame's left
    # + 4. The message widens the frame past the text, so a centred line
    # would sit elsewhere.
    {"oracle", "align-left-ref"}          => "skinparam defaultTextAlignment left\nparticipant A\nparticipant B\nA -> B : a long message label that makes the column gap wide\nref over A, B : ref text",
    {"oracle", "align-left-ref-lines"}    => "skinparam defaultTextAlignment left\nparticipant A\nparticipant B\nA -> B : a long message label that makes the column gap wide\nref over A, B\nx\na longer second line\nend ref",
    {"oracle", "align-left-ref-indented"} => "skinparam defaultTextAlignment left\nparticipant A\nparticipant B\nA -> B : a long message label that makes the column gap wide\nref over A, B\n   indented\nend ref",
    {"oracle", "align-left-ref-18"}       => "skinparam defaultTextAlignment left\nskinparam defaultFontSize 18\nparticipant A\nparticipant B\nA -> B : a long message label that makes the column gap wide\nref over A, B : big",
  }.each do |(dir, file), body|
    it "draws #{body.lines.first} as the oracle does (#{file})" do
      recorded = File.read(Path[__DIR__, "fixtures", "render", dir, "#{file}.svg"])
      svg = DefaultTextSpec.shard(body)
      SvgGeometry.difference(recorded, svg).should be_nil
      SvgGeometry.size_difference(recorded, svg).should be_nil
    end
  end

  # The else is 1.2026.8's (ruling I), whose SVG orders the else line
  # among the texts differently and draws the frame twice, so every text
  # is compared by itself (its place, size and width), and the canvas.
  it "draws an else at defaultFontSize as the oracle does (fs-group-else-20)" do
    recorded = File.read(Path[__DIR__, "fixtures", "render", "oracle", "fs-group-else-20.svg"])
    svg = DefaultTextSpec.shard("skinparam defaultFontSize 20\nparticipant A\nparticipant B\nalt grp\nA -> B : in\nelse elabel\nB -> A : back\nend")
    texts = ->(s : String) do
      SvgGeometry.elements(s).select(&.name.==("text")).map { |n| {n.text, n["x"].to_f, n["y"].to_f, n["font-size"].to_f, n["textLength"]?.try(&.to_f)} }.sort_by(&.[0])
    end
    texts.call(recorded).size.should eq(texts.call(svg).size)
    texts.call(recorded).zip(texts.call(svg)).each do |r, s|
      s[0].should eq(r[0])
      s[1].should be_close(r[1], SvgGeometry::TOLERANCE)
      s[2].should be_close(r[2], SvgGeometry::TOLERANCE)
      s[3].should be_close(r[3], SvgGeometry::TOLERANCE)
      r[4].try { |w| s[4].not_nil!.should be_close(w, SvgGeometry::TOLERANCE) }
    end
    {"width", "height"}.each { |k| OracleSvg.parse(svg)[k].should eq(OracleSvg.parse(recorded)[k]) }
  end

  it "refuses a centred note whose line has spaces or a tab at an end, by name" do
    {"note over A : a \\nlonger line", "note over A\n  lead\nlonger\nend note", "note over A : a\tb\\nlonger"}.each do |n|
      expect_raises(PlantUML::Render::Refused, "defaultTextAlignment with spaces or a tab at a note line's end") do
        DefaultTextSpec.shard("skinparam defaultTextAlignment center\nparticipant A\n#{n}")
      end
    end
  end
end
