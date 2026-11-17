require "./spec_helper"
require "file_utils"
require "../src/plantuml/render"
require "../src/plantuml/cli"
require "./svg_geometry"
require "./cli_spec"

# A lone CR (U+000D) ends a line, as LF and CRLF do (09 T160, plan 318,
# lane-puml-crline). 1.2026.8 reads its source with
# `BufferedReader.readLine`, so text after a CR is a line of its own: a
# command there draws, and anything else is refused at the line it
# starts. Each fixture is the jar's own SVG of the same source, recorded
# 2026-11-07 under `!pragma teoz true`.
module SourceLinesSpec
  def self.body(line : String) : String
    "@startuml\n!pragma teoz true\nA -> B : m\n#{line}\nA -> B : n\n@enduml\n"
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", "oracle", "crline-#{name}.svg"])
  end
end

describe "PlantUML.source_lines (09 T160)" do
  it "ends a line at CRLF, CR and LF, and opens no empty line after the last" do
    PlantUML.source_lines("a\r\nb\rc\nd").should eq(%w(a b c d))
    PlantUML.source_lines("a\r").should eq(%w(a))
    PlantUML.source_lines("a\r\r\n").should eq(["a", ""])
    PlantUML.source_lines("a\n\n").should eq(["a", ""])
    PlantUML.source_lines("").should eq([] of String)
  end
end

describe "a lone CR before a command (09 T160)" do
  {
    "msg-split"     => SourceLinesSpec.body("A -> B : x\rA -> B : y"),
    "part-split"    => SourceLinesSpec.body("participant C\rparticipant D"),
    "group-split"   => SourceLinesSpec.body("alt x\rA -> B : g\nend"),
    "note-split"    => SourceLinesSpec.body("note over A : x\rnote over B : y"),
    "div-split"     => SourceLinesSpec.body("== d ==\r== e =="),
    "comment-split" => SourceLinesSpec.body("' x\rA -> B : y"),
    "notem-mid"     => SourceLinesSpec.body("note over A\nx\ry\nend note"),
    "cr-all"        => "@startuml\r!pragma teoz true\rA -> B : m\r== d ==\rA -> B : n\r@enduml\r",
  }.each do |name, source|
    # 1.2026.8 draws a group's body rect twice; the group fixture drops it.
    it "draws #{source.inspect} as the oracle does (crline-#{name})" do
      SvgGeometry.difference(SourceLinesSpec.fixture(name), SourceLinesSpec.svg(source), drop_body_frames: name == "group-split").should be_nil
    end
  end
end

describe "a lone CR before text that is not a command (09 T160)" do
  # The refused line is the one the CR starts, numbered as the jar numbers
  # it: `A -> B : x<CR>y` on line 4 puts `y` on line 5 of this source (the
  # pragma is line 2), which the jar's `Error line` names.
  {
    "A -> B : x\ry"             => {5, "y"},
    "note over A : x\ry"        => {5, "y"},
    "ref over A : x\ry"         => {5, "y"},
    "title x\ry"                => {5, "y"},
    "alt x\ry\nA -> B : g\nend" => {5, "y"},
    "participant C\rD"          => {5, "D"},
    "' x\ry"                    => {5, "y"},
    "==d\r=="                   => {4, "==d"},
    "== d\re =="                => {4, "== d"},
  }.each do |line, (number, raw)|
    it "refuses #{line.inspect} at line #{number}, #{raw.inspect}" do
      u = PlantUML.parse(SourceLinesSpec.body(line)).unsupported.first
      {u.line_number, u.source}.should eq({number, raw})
    end
  end

  it "names the jar's line in file mode and in pipe mode" do
    source = "@startuml\nA -> B : m\nA -> B : x\ry\nA -> B : n\n@enduml\n"
    CLISpec.in_dir({"cr.puml" => source}) do |dir|
      path = File.join(dir, "cr.puml")
      CLISpec.run(["-tsvg", path]).stderr.lines[0].should eq("Error line 4 in file: #{path}")
    end
    CLISpec.run(["-tsvg", "-pipe"], source).stderr.lines[0, 2].should eq(["ERROR", "3"])
  end
end

describe "line endings that already drew (09 T57, T160)" do
  lf = "@startuml\nA -> B : m\n== d ==\nA -> B : n\n@enduml\n"

  it "draws CRLF, a CR-only file and a stray CR at a line's end as the LF file" do
    want = SourceLinesSpec.svg(lf)
    SourceLinesSpec.svg(lf.gsub("\n", "\r\n")).should eq(want)
    SourceLinesSpec.svg(lf.gsub("\n", "\r")).should eq(want)
    SourceLinesSpec.svg(lf.sub("A -> B : m\n", "A -> B : m\r\r\n")).should eq(want)
  end

  it "writes a CR-only file's page in file mode, where it wrote nothing (exit 100)" do
    CLISpec.in_dir({"cr.puml" => lf.gsub("\n", "\r")}) do |dir|
      CLISpec.run(["-tsvg", File.join(dir, "cr.puml")]).rc.should eq(0)
      File.exists?(File.join(dir, "cr.svg")).should be_true
    end
  end
end

describe "a lone CR in an included file (09 T160)" do
  # 1.2026.8 splits an included file's lines the same way (measured
  # 2026-11-07: `!include` of `A -> B : x<CR>A -> B : y<CR>` drew both).
  it "ends an included line at a CR" do
    dir = File.tempname("crline-inc")
    Dir.mkdir_p(dir)
    File.write(File.join(dir, "inc.iuml"), "A -> B : x\rA -> B : y\r")
    lines = "@startuml\n!include inc.iuml\n@enduml".lines
    PlantUML::Preproc.expand(lines, PlantUML::Preproc.resolver(PlantUML::Preproc.files), dir).map(&.text)
      .should eq(["@startuml", "A -> B : x", "A -> B : y", "@enduml"])
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end
