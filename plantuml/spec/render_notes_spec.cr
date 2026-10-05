require "./spec_helper"
require "../src/plantuml/render"

# Plan 318 slice 4: notes, checked against the oracle's own SVG (PlantUML
# 1.2026.3 / 208af3a, recorded 2026-10-05 with its `<?plantuml ...?>`
# instructions cut, as slice 1's fixtures are).
module RenderNotesSpec
  def self.render(body : String) : String
    d = PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d))
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", name])
  end

  # The drawing as one element per line, so two SVGs can be compared a
  # shape at a time.
  def self.shapes(svg : String) : Array(String)
    svg.gsub("><", ">\n<").lines
  end

  # A head or its name: the lines slice 1 draws for a column.
  def self.head?(line : String) : Bool
    line.includes?(%(fill="#E2E2F0")) || line.includes?(%(font-size="14"))
  end
end

describe "slice 4's notes, against the oracle's SVG" do
  # T26's shape: one folded note left of the first column, which hangs
  # past the canvas's left edge and so moves it (A17).
  it "draws `note left of A` byte for byte as the oracle did (notes-left-of.svg)" do
    RenderNotesSpec.render("A -> B : x\nnote left of A : n").should eq(RenderNotesSpec.fixture("notes-left-of.svg"))
  end

  # Every shape and every participant placement in one diagram: right of
  # B, an `hnote` hexagon over A, an `rnote` rect over C, a folded note
  # over A and C stretched to their heads with its text where the
  # preferred box would put it, and a `\n` drawn as two lines.
  #
  # **Compared shape by shape, heads apart.** The third column's head x
  # is drawn 89.6069 here and 89.607 by the oracle: slice 1's column
  # arithmetic, within ruling G's three decimals, and not a note. Every
  # other line is compared exactly, and the head lines are still counted.
  it "draws every note shape and placement as the oracle did (notes-every-shape.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> B : x\nnote right of B : nr\n" \
           "hnote over A : nh\nrnote over C : rr\nnote over A, C : spans\nnote over B : two\\nlines"
    ours = RenderNotesSpec.shapes(RenderNotesSpec.render(body))
    theirs = RenderNotesSpec.shapes(RenderNotesSpec.fixture("notes-every-shape.svg"))
    ours.count { |l| RenderNotesSpec.head?(l) }.should eq(theirs.count { |l| RenderNotesSpec.head?(l) })
    ours.reject { |l| RenderNotesSpec.head?(l) }.should eq(theirs.reject { |l| RenderNotesSpec.head?(l) })
  end

  # 05 T96, T112 (h23's `Note#body_lines`): `note over A :` and a block of
  # one blank line draw an empty box as tall as its padding; a block of
  # two blank lines draws each as a no-break space a space wide; a block
  # with no body lines draws nothing and takes no room. Recorded
  # 2026-10-05 off 1.2026.3; 1.2026.8 draws the same geometry.
  it "draws an empty note byte for byte as the oracle did (notes-empty.svg)" do
    RenderNotesSpec.render("A -> B : x\nnote over A :\nA -> B : y").should eq(RenderNotesSpec.fixture("notes-empty.svg"))
    RenderNotesSpec.render("A -> B : x\nnote over A\n\nend note\nA -> B : y").should eq(RenderNotesSpec.fixture("notes-empty.svg"))
  end

  it "draws a note of blank lines byte for byte as the oracle did (notes-blank-lines.svg)" do
    RenderNotesSpec.render("A -> B : x\nnote over A\n\n\nend note\nA -> B : y").should eq(RenderNotesSpec.fixture("notes-blank-lines.svg"))
  end

  it "draws nothing for a block note with no body lines" do
    RenderNotesSpec.render("A -> B : x\nnote over A\nend note\nA -> B : y").should eq(RenderNotesSpec.render("A -> B : x\nA -> B : y"))
  end

  # A13: a `note left` or `note right` with no participant is written
  # against the message just before it, and joins its row (T33, T35).
  # Recorded 2026-10-05 off 1.2026.3; 1.2026.8 draws the same.
  it "draws a note right of a message byte for byte as the oracle did (notes-attached-right.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> B : x\nnote right : n"
    RenderNotesSpec.render(body).should eq(RenderNotesSpec.fixture("notes-attached-right.svg"))
  end

  it "makes the row as tall as a note on the message, the arrow kept (notes-attached-tall.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> B : y\nnote left : n\\ntwo\\nthree"
    RenderNotesSpec.render(body).should eq(RenderNotesSpec.fixture("notes-attached-tall.svg"))
  end

  it "lets a note on a message overhang the last column, and the next message follow the row (notes-attached-overhang.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> C : x\nnote right : n\nB -> C : y"
    RenderNotesSpec.render(body).should eq(RenderNotesSpec.fixture("notes-attached-overhang.svg"))
  end

  # With nothing before it the oracle draws nothing (05 D21, T46).
  it "draws nothing for a note against a message with no message before it" do
    RenderNotesSpec.render("note left : n\nA -> B : x").should eq(RenderNotesSpec.render("A -> B : x"))
  end

  {
    "A -> B : x\nnote top : n"                       => "a note above or below a message",
    "A -> B : x\n== d ==\nnote left : n"             => "a note against a message that is not the tile just before it",
    "A -> A : x\nnote right : n"                     => "a note against a message that is not the tile just before it",
    "A -> B : x\nnote over A #pink : n"              => "a note's colour",
    "A -> B : x\nnote over A <<s>> : n"              => "a note's stereotype",
    "A -> B : x\nnote over A [[http://x]] : n"       => "a note's link",
    "A -> B : x\nnote over A : **b**"                => "creole or an escape in a note",
    "A -> B : x\nnote over A : a\n/ note over B : b" => "a merged note",
  }.each do |body, construct|
    it "refuses what slice 4 does not draw yet: #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { RenderNotesSpec.render(body) }
    end
  end
end
