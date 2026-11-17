require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# Creole in a box title and in a note (formal-spec 11 S7, S11, S12; plan 318,
# RND-2 CR-4). Each fixture is a probe's source (`oracle/place-*.puml`) and
# the picture oracle's own SVG of it (`oracle/place-*.svg`), recorded
# 2026-10-16 from the jar at `149874a` with the oracle's fonts.conf:
# `place-m-*` box titles and their blanks (`t*` are burl-p8's, plantuml.burl
# note 36), `place-p2-*` each form in a box title and five kinds of note,
# `place-q-*` a note's edge cases, `place-eq-*` a line of `=`s in either,
# `place-hn-*` a heading with an NBSP at an end, `place-ff-boxu31` the same
# in an unquoted box title (burl-ff's CR-4 pass, plantuml.burl note 38,
# `cr4-break-2026-10-16.tar.gz`). 1.2026.8 kept that NBSP and 1.2026.10
# trims it, so these five are re-recorded from 1.2026.10 (plan 1354, M6).
module CreolePlacesSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "place-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("place-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style, size and text, in order (`difference`
  # compares none of the first two).
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).select(&.name.==("text")).map do |n|
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end
  end
end

describe "creole in a box title and a note" do
  it "has the fixtures it was measured on" do
    CreolePlacesSpec.names.size.should eq(143)
  end

  CreolePlacesSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      OracleExpected.check("render/oracle/place-#{name}.svg") do
        o = OracleExpected.read(CreolePlacesSpec::DIR / "place-#{name}.svg")
        s = CreolePlacesSpec.svg(File.read(CreolePlacesSpec::DIR / "place-#{name}.puml"))
        (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
        CreolePlacesSpec.styles(s).should eq(CreolePlacesSpec.styles(o))
      end
    end
  end

  # Not drawn, each by name at its line.
  {
    # A box title is bold throughout, so `//` there is bold italic.
    {"box \"//it//\"\nparticipant A\nend box\nA -> B : m", "creole bold italic in a box title", 2},
    {"box \"* a\"\nparticipant A\nend box\nA -> B : m", "a creole bullet in a box title", 2},
    {"box \"x\\n====\"\nparticipant A\nend box\nA -> B : m", "creole strike-through, a heading or a separator in a box title", 2},
    # `a\\n b` is one line to 1.2026.8, drawn as written.
    {"box \"a\\\\n b\"\nparticipant A\nend box\nA -> B : m", "creole or an escape in a box title", 2},
    {"box \"a ~~b~~\"\nparticipant A\nend box\nA -> B : m", "creole or an escape in a box title", 2},
    # A tab in a line with markup is refused by the escape check first; a
    # tab beside creole on another line is unmeasured.
    {"A -> B : m\nnote over A : **a**\\nx\ty", "creole with a tab in a note", 3},
    {"skinparam wrapWidth 60\nA -> B : m\nnote over A : **a** b", "creole in a wrapped note", 4},
    {"skinparam defaultTextAlignment center\nA -> B : m\nnote over A : **a** b", "creole in a centred note", 4},
    # A line of `=`s draws nothing in a note and leaves a gap; a blank
    # before `=` is read by a rule of its own (` = h` a heading, ` ==` text).
    {"A -> B : m\nnote over A : x\\n==\\ny", "creole strike-through, a heading or a separator in a note", 3},
    {"A -> B : m\nnote over A : x\\n = h", "creole strike-through, a heading or a separator in a note", 3},
    {"A -> B : m\nnote over A : x--y--z", "creole strike-through, a heading or a separator in a note", 3},
    {"A -> B : m\nnote over A : * a", "a creole bullet in a note", 3},
    {"A -> B : m\nnote over A : e\u0301**x**", "a combining mark in a note with creole", 3},
    {"A -> B : m\nnote over A : **//x//**", "creole bold italic in a note", 3},
    # A command's run inside a heading is bumped by the heading's increment
    # again (`== h<b>x</b>` draws `x` at 17 in a note), nesting unmeasured.
    {"A -> B : m\nnote over A : == h<b>x</b>", "creole inside a heading in a note", 3},
    {"box \"x\\n== h<b>b</b>\"\nparticipant A\nend box\nA -> B : m", "creole inside a heading in a box title", 2},
    # burl-ff's CR-4 pass: a `~` escape, which 1.2026.8 reads (`~**not**`
    # draws `**not**`, bold), quoted and unquoted; and a `\n` in a block
    # note's line, which is text in 1.2026.8, not a break.
    {"box \"~**not**\"\nparticipant A\nend box\nA -> B : m", "creole or an escape in a box title", 2},
    {"box ~**not**\nparticipant A\nend box\nA -> B : m", "creole or an escape in a box title", 2},
    {"A -> B : m\nnote right\na\\nb\nend note", "creole or an escape in a note", 3},
    {"note over A\n= Title\na\\nb\nend note\nA -> B : m", "creole or an escape in a note", 2},
    # A rule with a title in a note, where a display reads a heading.
    {"A -> B : m\nnote over A : ====x y====", "creole strike-through, a heading or a separator in a note", 3},
  }.each do |(body, construct, line)|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused, construct) { CreolePlacesSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.line_number.should eq(line)
    end
  end
end
