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
      next if name.in?("empty", "empty-between", "icon", "group-empty", "title-empty")
      MonospaceSpec.faces(MonospaceSpec.recorded(name)).any?(&.starts_with?("monospace/")).should be_true
    end
  end
end

describe "monospace creole a sequence diagram still refuses (plan 1355 S2M)" do
  {
    # What the run leaves is still read by the place's own check: a `""`
    # no run closes, a `~` escape, `<color>` in a label, and a `"` inside
    # the run's own text. A lone `"` the run leaves outside it draws, as
    # 1.2026.10 draws it (11 S25, render_plain_chars_spec.cr's
    # `quote-after-run`).
    "A -> B : ~\"\"not mono\"\""            => "creole or an escape in a label",
    "A -> B : \"\"a\"b\"\""                 => "creole or an escape in a label",
    "A -> B : \"\"unclosed"                 => "creole or an escape in a label",
    "A -> B : <color:red>\"\"r\"\"</color>" => "creole or an escape in a label",
    # A heading with a run in it: how a heading's bump nests is unmeasured.
    "participant A\nnote over A\n= \"\"h\"\"\nend note" => "creole inside a heading in a note",
    # A one-line title that is one run: the parser takes its outer quotes
    # as 1.2026.10 does, which draws `"t"` as written, and the lone `"`s
    # are refused. A group label and a divider draw a run since
    # lane-pumlmono2 (below).
    "title \"\"t\"\"\nA -> B : x" => "creole or an escape in a title",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}" do
      src = "@startuml\n#{body}\n@enduml\n"
      expect_raises(PlantUML::Render::Refused, construct) do
        PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
      end
    end
  end
end

# Monospace in the places that otherwise draw their text as written: a
# group's tab and second label, an else label, a divider, the title,
# header, footer and caption, and a legend's lines (`Render::MonoLine`;
# plan 1355's Backlog, lane-pumlmono2). Recorded 2026-11-18 from
# PlantUML 1.2026.10 (a00eddaf), `-tsvg -pipe`. 1.2026.10 draws a
# group's border twice; the group pages drop the copy, as every group
# page's example does (plan 1354).
describe "monospace creole in a group, a divider, the chrome and a legend, as 1.2026.10 draws it (lane-pumlmono2)" do
  {
    "group"           => {"a group label that is one run, its tab Hack's line tall", true},
    "group-mixed"     => {"a run inside a loop's bracketed label", true},
    "group-else"      => {"a run in an alt label and an else label", true},
    "group-second"    => {"a group's run and its second label's, the space before [ drawn", true},
    "group-size"      => {"runs in group labels under defaultFontSize 18", true},
    "group-loop"      => {"a loop label that is one run", true},
    "group-empty"     => {"an empty run in a group label", true},
    "divider"         => {"a divider that is one run, the space after it drawn", false},
    "divider-mixed"   => {"a run between words in a divider", false},
    "divider-tight"   => {"a divider with no space around its run", false},
    "divider-notail"  => {"a divider with no space after its run", false},
    "divider-twotail" => {"a divider with two spaces after its run", false},
    "padding"         => {"a group and a divider under skinparam padding 5", true},
    "title"           => {"a run between words in a one-line title", false},
    "title-block"     => {"a title block, a run alone and a run after a word", false},
    "title-empty"     => {"a title block of one empty run", false},
    "header"          => {"a header block with a run", false},
    "footer"          => {"a one-line footer with a run", false},
    "caption"         => {"a one-line caption with a run", false},
    "legend"          => {"a legend line that is one run", false},
    "legend-mixed"    => {"a run between words in a legend", false},
    "legend-centre"   => {"a legend's run centred under defaultTextAlignment center", false},
    "legend-indent"   => {"a legend line indented before its run", false},
  }.each do |name, (what, group)|
    it "draws #{what} as the oracle does (mono-#{name})" do
      recorded, svg = MonospaceSpec.recorded(name), MonospaceSpec.shard(name)
      SvgGeometry.size_difference(recorded, svg, drop_body_frames: group).should be_nil
      SvgGeometry.difference(recorded, svg, drop_body_frames: group).should be_nil
      MonospaceSpec.faces(svg).should eq(MonospaceSpec.faces(recorded))
    end
  end
end

describe "monospace creole those places still refuse (lane-pumlmono2)" do
  {
    # What a run leaves is read by the place's own check.
    "title a \"\"**b**\"\" c\nA -> B : x"                 => "creole or an escape in a title",
    "A -> B : x\ngroup a\"\"b\nA -> B : y\nend"           => "creole or an escape in a group label",
    "A -> B : x\nlegend left\n\"\"a\"\"b\"\"\nend legend" => "creole or an escape in a legend",
    "title <size:20>\"\"m\"\"</size>\nA -> B : x"         => "creole or an escape in a title",
    # A keyword's label in brackets keeps a `[` that the check refuses.
    "A -> B : x\ncritical \"\"c\"\" [\"\"d\"\"]\nA -> B : y\nend" => "creole or an escape in a group label",
    # What follows a run's label is drawn after it; anything but spaces
    # there is unmeasured.
    "A -> B : x\n== \"\"m\"\" \v =="                    => "a divider's monospace label followed by a character other than a space",
    "A -> B : x\ngroup \"\"a\"\"\t[b]\nA -> B : y\nend" => "a group's monospace label followed by whitespace other than spaces",
    # The places this does not reach.
    "A -> B : x\nref over A, B : \"\"m\"\""     => "creole or an escape in a ref",
    "A -> B : x\n... \"\"m\"\" ...\nA -> B : y" => "creole or an escape in a delay",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}" do
      src = "@startuml\n#{body}\n@enduml\n"
      expect_raises(PlantUML::Render::Refused, construct) do
        PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
      end
    end
  end
end

# A newpage's title is the second page's title block: `mono-newpage.svg`
# is that page as 1.2026.10 writes it in file mode (`<name>_001.svg`).
describe "monospace creole in a newpage's title, as 1.2026.10 draws it (lane-pumlmono2)" do
  it "draws the second page's title, a run between words, as the oracle does (mono-newpage)" do
    recorded = MonospaceSpec.recorded("newpage")
    svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(MonospaceSpec.source("newpage")), page: 1))
    SvgGeometry.size_difference(recorded, svg).should be_nil
    SvgGeometry.difference(recorded, svg).should be_nil
    MonospaceSpec.faces(svg).should eq(MonospaceSpec.faces(recorded))
  end
end
