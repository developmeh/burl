require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Creole in notes and labels (plan 318, the census's unit 1: burl-ff's `u11n`,
# 74 sources). Each fixture is a probe's source (`oracle/notecreole-*.puml`)
# and the picture oracle's own SVG of it (`.svg`), recorded 2026-11-07 from
# the jar at `149874a` with the oracle's fonts.conf (lane-puml-notecreole):
# `u-*` an underline, `<u>`, in each note shape and each message kind; `t-*` a
# `~` drawn as written; `r-*` a rule with a title, `--title--`, in each note
# shape and side, beside a self-message, a note's sections, and the rule's
# paint. The three `*-u11n` are u11n's own forms.
module NoteCreoleSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "notecreole-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("notecreole-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, style, decoration, size and text, and each line's
  # stroke colour and width, in order (`difference` compares none of
  # them). A colour is written `#F00` by the jar and `#FF0000` here.
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      case n.name
      when "text"
        "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["text-decoration"]? || "-"}/#{n["font-size"]?}/#{n.text}"
      when "line"
        style = n["style"]? || ""
        colour = style[/stroke:(#[0-9A-Fa-f]+)/, 1]?.try { |c| c.size == 4 ? "#" + c[1..].chars.map { |h| "#{h}#{h}" }.join : c }
        "line/#{colour.try(&.downcase)}/#{style[/stroke-width:([0-9.]+)/, 1]?.try(&.to_f)}"
      end
    end
  end
end

describe "creole in notes and labels" do
  it "has the fixtures it was measured on" do
    NoteCreoleSpec.names.size.should eq(56)
  end

  NoteCreoleSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(NoteCreoleSpec::DIR / "notecreole-#{name}.svg")
      s = NoteCreoleSpec.svg(File.read(NoteCreoleSpec::DIR / "notecreole-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      NoteCreoleSpec.styles(s).should eq(NoteCreoleSpec.styles(o))
    end
  end

  # Not drawn, each by name at its line: what was not measured, in the
  # places these forms were not measured in, and what 1.2026.8 draws
  # otherwise.
  {
    # `<u>` and a literal `~` are measured in notes and labels only.
    {"A -> B : m\ngroup <u>g</u>\nA -> B : x\nend", "creole or an escape in a group label", 3},
    {"A -> B : m\ngroup ~a\nA -> B : x\nend", "creole or an escape in a group label", 3},
    {"participant \"<u>p</u>\" as P\nA -> P : m", "creole or an escape in a participant name", 2},
    {"A -> B : m\n== <u>d</u> ==", "creole or an escape in a divider", 3},
    {"A -> B : m\nref over A : ~a", "creole or an escape in a ref", 3},
    # A `~` before punctuation escapes it, which nothing here draws, and
    # the escape is read off the whole line: `~**b**` draws `**b**`.
    {"A -> B : m\nnote over A : ~**b**", "creole or an escape in a note", 3},
    {"A -> B : m\nnote over A : ~<b>x</b>", "creole or an escape in a note", 3},
    {"A -> B : ~//i//", "creole or an escape in a label", 2},
    {"A -> B : m\nnote over A : ~~b~~", "creole or an escape in a note", 3},
    # Struck text in a line is a `line-through` run, which no backend here
    # draws; a whole-line rule in a label is unmeasured there.
    {"A -> B : m\nnote over A : x --s-- y", "creole strike-through, a heading or a separator in a note", 3},
    {"A -> B : --strike--", "creole strike-through, a heading or a separator in a label", 2},
    # An hnote's rule keeps its title's blanks, unmeasured; an empty title
    # is a 10 x 10 line; a heading or struck text in a title is unmeasured.
    {"A -> B : m\nhnote over A : -- s --", "creole strike-through, a heading or a separator in a note", 3},
    {"A -> B : m\nnote over A : -- --", "creole strike-through, a heading or a separator in a note", 3},
    {"A -> B : m\nnote over A : --= h--", "creole strike-through, a heading or a separator in a note", 3},
    {"A -> B : m\nnote over A : --x--y--z--", "creole strike-through, a heading or a separator in a note", 3},
    # A rule is creole: beside a tab, wrapped or centred it is unmeasured.
    {"A -> B : m\nnote over A\n--t--\nx\ty\nend note", "creole with a tab in a note", 3},
    {"skinparam wrapWidth 50\nA -> B : m\nnote over A : --t--", "creole in a wrapped note", 4},
    {"skinparam defaultTextAlignment center\nA -> B : m\nnote over A : --t--", "creole in a centred note", 4},
    # `<u></u>` with nothing inside opens an underline to the line's end,
    # `</u>` drawn as text in it (burl-support-3, 2026-11-07); `<u> </u>`
    # is an underlined blank, drawn (`u-blank-inside`).
    {"A -> B : m\nnote over A : a <u></u> b", "an empty <u></u> in a note", 3},
    {"A -> B : a <u></u> b", "an empty <u></u> in a label", 2},
    {"A -> B : m\nnote over A : a <U></U> b", "an empty <u></u> in a note", 3},
    {"A -> B : m\nnote over A : a <u></u>", "an empty <u></u> in a note", 3},
    {"A -> A : self\nhnote right : a <u></u> b", "an empty <u></u> in a note", 3},
    {"A -> B : m\nactivate B\nreturn a <u></u> b", "an empty <u></u> in a label", 4},
    # `<i></i>` and `<b></b>` likewise open their style to the line's end
    # on 1.2026.10, where the reader dropped the pair (plan 1354's backlog,
    # F2; each was DIFF on master a03e71bd). `<i> </i>`, not empty, drew EQ
    # (probe e14, 1.2026.10, 2026-11-17).
    {"A -> B : <i></i>Label", "an empty <i></i> in a label", 2},
    {"A -> B : <b></b>Label", "an empty <b></b> in a label", 2},
    {"A -> B : ab <I></I>cd", "an empty <i></i> in a label", 2},
    {"A -> B : <i></i><b></b>Label", "an empty <i></i> in a label", 2},
    {"A -> B\nnote right : <i></i>Label", "an empty <i></i> in a note", 3},
    {"participant \"<i></i>P\" as P\nA -> P", "an empty <i></i> in a participant name", 2},
  }.each do |(body, construct, line)|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused) { NoteCreoleSpec.svg("@startuml\n#{body}\n@enduml\n") }
      e.construct.should eq(construct)
      e.line_number.should eq(line)
    end
  end
end
