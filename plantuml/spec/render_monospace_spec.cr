require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Monospace creole `""…""` in a sequence diagram (plan 1355 S2M): in a
# message's label, wrapped or not, a self-message and a return, a label's
# table, a note, and a box title. Each fixture is the picture oracle's own
# SVG (`fixtures/render/oracle/mono-*.svg` beside its `.puml`), recorded
# 2026-11-17 from PlantUML 1.2026.10 (a00eddaf).
module MonospaceSpec
  def self.dir : Path
    Path[__DIR__, "fixtures", "render", "oracle"]
  end

  def self.source(name : String) : String
    File.read(dir / "mono-#{name}.puml")
  end

  def self.shard(name : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source(name))))
  end

  def self.recorded(name : String) : String
    File.read(dir / "mono-#{name}.svg")
  end

  # Each text's family, weight, style, decoration and text, in document
  # order. `SvgGeometry.difference` reads none of the family, weight or
  # style, and the family is the point here. The jar writes `monospace` on
  # a monospace text and no family on the rest, which inherit sans-serif;
  # a no-break space is the same text written raw or as `&#160;`.
  def self.faces(svg : String) : Array(String)
    SvgGeometry.elements(svg).select(&.name.==("text")).map do |n|
      "#{n["font-family"]? || "sans-serif"}/#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/" \
      "#{n["text-decoration"]? || "-"}/#{n.text.gsub(' ', ' ')}"
    end
  end
end

describe "monospace creole in a sequence diagram, as 1.2026.10 draws it (plan 1355 S2M)" do
  {
    "label"            => "a label that is one run",
    "mixed"            => "a run between plain text, its bottom on the line's",
    "spaces"           => "a run's spaces, written as U+00A0",
    "empty"            => "an empty run, which draws a blank line",
    "empty-between"    => "an empty run between two words, which draws nothing",
    "in-bold"          => "a run inside bold",
    "bold-inside"      => "bold inside a run",
    "in-italic"        => "a run inside italic",
    "italic-inside"    => "italic inside a run",
    "in-size"          => "a run inside <size:20>",
    "size-inside"      => "<size:20> inside a run",
    "tilde-inside"     => "a ~ inside a run, drawn as written",
    "cut-bold"         => "a run that opens first and takes a ** with it",
    "adjacent"         => "two runs side by side, each its own text",
    "alternate"        => "runs and plain text alternating",
    "underline"        => "a run inside <u>",
    "label-lines-note" => "a run on each line of a label, and a note",
    "note"             => "a note with a run and a bold run",
    "label-table"      => "a run in a label's table",
    "box"              => "a box title that is one run",
    "note-lines"       => "a note with a run on each line",
    "self"             => "a self-message's label",
    "note-size"        => "a note with a run inside <size:20>",
    "return"           => "a message and its return",
    "icon"             => "an icon inside a run",
    "link"             => "a link inside a run",
    "unicode"          => "a <U+0041> inside a run",
    "wrap"             => "a run cut by maxMessageSize",
    "wrap-whole"       => "a label that is one run, wrapped",
    "wrap-bold"        => "a bold run, wrapped",
    "wrap-long"        => "a run wider than the wrap width",
    "wrap-runs"        => "two runs and plain text, wrapped",
    "wrap-two"         => "two runs side by side, wrapped",
    "wrap-after"       => "a run after plain words, wrapped",
  }.each do |name, what|
    it "draws #{what} as the oracle does (mono-#{name})" do
      recorded, svg = MonospaceSpec.recorded(name), MonospaceSpec.shard(name)
      SvgGeometry.size_difference(recorded, svg).should be_nil
      SvgGeometry.difference(recorded, svg).should be_nil
      MonospaceSpec.faces(svg).should eq(MonospaceSpec.faces(recorded))
    end
  end

  # The family check compares two lists; a fixture that writes a closed
  # pair must give it a monospace text to compare, or it passes on nothing.
  it "has a monospace text in every fixture but the empty runs and the icon" do
    Dir.glob((MonospaceSpec.dir / "mono-*.svg").to_s).map { |f| File.basename(f, ".svg").lchop("mono-") }.each do |name|
      next if name.in?("empty", "empty-between", "icon")
      MonospaceSpec.faces(MonospaceSpec.recorded(name)).any?(&.starts_with?("monospace/")).should be_true
    end
  end
end

describe "monospace creole a sequence diagram still refuses (plan 1355 S2M)" do
  {
    # What the run leaves is still read by the place's own check: a lone
    # `"`, a `~` escape, `<color>` in a label.
    "A -> B : ~\"\"not mono\"\""            => "creole or an escape in a label",
    "A -> B : \"\"a\"b\"\""                 => "creole or an escape in a label",
    "A -> B : \"\"unclosed"                 => "creole or an escape in a label",
    "A -> B : \"\"a\"\"\""                  => "creole or an escape in a label",
    "A -> B : <color:red>\"\"r\"\"</color>" => "creole or an escape in a label",
    # A heading with a run in it: how a heading's bump nests is unmeasured.
    "participant A\nnote over A\n= \"\"h\"\"\nend note" => "creole inside a heading in a note",
    # The places that do not read creole through the shared reader.
    "A -> B : x\ngroup \"\"g\"\"\nA -> B : y\nend" => "creole or an escape in a group label",
    "A -> B : x\n== \"\"div\"\" =="                => "creole or an escape in a divider",
    "title \"\"t\"\"\nA -> B : x"                  => "creole or an escape in a title",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}" do
      src = "@startuml\n#{body}\n@enduml\n"
      expect_raises(PlantUML::Render::Refused, construct) do
        PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
      end
    end
  end
end
