require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Creole in message labels, the subset C4 writes (formal-spec 11; plan 318,
# RND-2 CR-1+2). Every fixture is the picture oracle's own SVG
# (`oracle/creole-*`), recorded 2026-10-16 from the jar at `149874a` with the
# oracle's fonts.conf: 11's probes of the same names (T1-T5).
module CreoleSpec
  def self.svg(body : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n")))
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", "oracle", "creole-#{name}.svg"])
  end

  # Each text's weight, style, size and text, in order. `difference`
  # compares none of the first two, which are the point here; a no-break
  # space is the same text written raw or as `&#160;`.
  def self.styles(svg : String) : Array(String)
    SvgGeometry.elements(svg).select(&.name.==("text")).map do |n|
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n["font-size"]?}/#{n.text}"
    end
  end
end

describe "creole in a message label" do
  {
    "l-b"    => "A -> B : **bold**",
    "l-i"    => "A -> B : //italic//",
    "l-sz"   => "A -> B : <size:12>small</size>",
    "l-sz18" => "A -> B : <size:18>big</size>",
    "l-mix"  => "A -> B : a **b c** d",
    "l-mixi" => "A -> B : a //b c// d",
    "l-sp1"  => "A -> B : **b **x",
    "l-sp2"  => "A -> B : x** b**",
    "l-sp3"  => "A -> B : **b** //i//",
    "l-sp5"  => "A -> B : x<size:18>  b</size>y",
    "p6"     => "!pragma teoz true\nparticipant A\nparticipant B\nA -> B : x**a****b**",
    "l-seq"  => "A -> B : **a**b**c**",
    "l-nest" => "A -> B : **a <size:12>b</size> c**",
    "l-html" => "A -> B : <b>b</b> <i>i</i>",
    "l-eolb" => "A -> B : <b>to the end",
    "l-uncs" => "A -> B : <size:12>open",
    "l-nl"   => "A -> B : one\\ntwo",
    "l-nlsz" => "A -> B : **one**\\n//<size:12>two</size>//",
    "l-nl3"  => "A -> B : a\\n<size:18>b</size>\\nc",
    "s-b"    => "A -> A : **bold**",
    "s-mix"  => "A -> A : a **b c** d",
    "s-sz"   => "A -> A : <size:12>small</size>",
    # Forms creolegap refused, drawn now, and a return and edge messages,
    # which draw their labels the same way (1.2026.8, 2026-10-16).
    "w1" => "participant A\nparticipant B\nA -> B : //W//",
    "w2" => "participant A\nparticipant B\nA -> B : see http://x.org/a//b",
    "r1" => "A -> B ++ : x\nreturn **b**",
    "r2" => "A -> B ++ : x\nreturn a //b// <size:12>c</size>",
    "x1" => "[-> B : **in**\nB ->] : //out//",
  }.each do |name, body|
    it "draws #{body} as the oracle does (#{name})" do
      o, s = CreoleSpec.fixture(name), CreoleSpec.svg(body)
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      CreoleSpec.styles(s).should eq(CreoleSpec.styles(o))
    end
  end

  # Not drawn yet, each by its own name at its line (11 G2, S3).
  {
    "A -> B : **//bi//**"         => "creole bold italic in a label",
    "A -> B : //**ib**//"         => "creole bold italic in a label",
    "A -> B : **open"             => "a creole bullet in a label",
    "A -> B : ** **"              => "a creole bullet in a label",
    "A -> B : __u__"              => "creole or an escape in a label",
    "A -> B : <color:red>c"       => "creole or an escape in a label",
    "A -> B : x**e\u0301**y"      => "a combining mark in a label with creole",
    "A -> B : two [%autonumber%]" => "%autonumber% in a label",
  }.each do |body, construct|
    it "refuses #{body} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused, construct) { CreoleSpec.svg(body) }
      e.line_number.should eq(2)
    end
  end

  # Creole under a wrap width is drawn (11 S16, `render_wrap_creole_spec.cr`).
  it "refuses creole it has not measured beside a number" do
    expect_raises(PlantUML::Render::Refused, "creole <size> in a numbered label") { CreoleSpec.svg("autonumber\nA -> B : <size:18>b</size>") }
  end
end

describe PlantUML::Render::Creole do
  piece = ->(t : String, b : Bool, i : Bool, s : Float64) { PlantUML::Render::Creole::Piece.new(t, b, i, s) }

  it "reads a line into pieces of one style each, as 11 G3-G5 read it" do
    {
      "a **b c** d"               => [piece.call("a ", false, false, 13.0), piece.call("b c", true, false, 13.0), piece.call(" d", false, false, 13.0)],
      "**a**b**c**"               => [piece.call("a", true, false, 13.0), piece.call("b", false, false, 13.0), piece.call("c", true, false, 13.0)],
      "**a <size:12>b</size> c**" => [piece.call("a ", true, false, 13.0), piece.call("b", true, false, 12.0), piece.call(" c", true, false, 13.0)],
      "<B>x</b> <i>y"             => [piece.call("x", true, false, 13.0), piece.call(" ", false, false, 13.0), piece.call("y", false, true, 13.0)],
      "x****y"                    => [piece.call("x****y", false, false, 13.0)],
    }.each do |line, want|
      if line == "x****y"
        # `**`, at least one character, then `**`: `****` is not a pair, and
        # its `*` stays, which `DiagramChecks` refuses unless the place
        # passes `stars`, as a label does (`render_star_spec.cr`).
        expect_raises(PlantUML::Render::Refused, "creole or an escape in a label") { PlantUML::Render::Creole.pieces(line, 13.0, "label", 1) }
        PlantUML::Render::Creole.pieces(line, 13.0, "label", 1, stars: true).should eq(want)
      else
        PlantUML::Render::Creole.pieces(line, 13.0, "label", 1).should eq(want)
      end
    end
  end
end
