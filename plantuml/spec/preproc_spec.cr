require "./spec_helper"
require "../src/plantuml/preproc"

# The preprocessor subset (formal-spec 09 S12; plan 318, PRE-A). Each
# fixture's `.pre` is 1.2026.8's `--preproc -pipe` output for its `.puml`
# (the jar at `149874a`, recorded 2026-10-15; the `inc/` ones run from
# that folder, as their includes are relative to it), and the shard's
# expansion must equal it byte for byte. The 14 that `!include <C4/...>`
# (`15-c4` and `c4-*`) were re-recorded from 1.2026.10, plan 1354 M10
# (2026-11-17), when `stdlib/c4` became 1.2026.10's: each is 2 blank
# lines longer, and `c4-h-props`'s property table leaves the `Rel`.
# The 20 `ovl-*` were re-recorded from 1.2026.10, plan 1354 O1
# (2026-11-18): `$zz` and `$longname_here` pick the other overload there
# (two layers of functions, upstream bd49ca55), and the other 16 are
# byte-equal on both jars. `ovl-resize-12` and `-13` are 1.2026.10's too:
# the diagram's own table grows from 16 buckets to 32 at its 13th
# function, and `$zz`'s pick flips with it.
module PreprocSpec
  DIR = Path[__DIR__, "fixtures", "preproc"]

  def self.expand(path : Path) : String
    lines = File.read(path).lines.map(&.lchop('\u{FEFF}'))
    PlantUML::Preproc.text(lines, PlantUML::Preproc.resolver(PlantUML::Preproc.files), path.parent.to_s)
  end

  def self.refusal(body : String) : String?
    PlantUML::Preproc.expand("@startuml\n#{body}\n@enduml".lines)
    nil
  rescue e : PlantUML::Preproc::Error
    e.construct
  end
end

describe "the preprocessor, against the --preproc each fixture was recorded from" do
  fixtures = (Dir.glob((PreprocSpec::DIR / "*.puml").to_s) + Dir.glob((PreprocSpec::DIR / "inc" / "*.puml").to_s)).sort

  it "has the fixtures it was measured on" do
    fixtures.size.should eq(59)
  end

  fixtures.each do |f|
    it "expands #{Path[f].relative_to(PreprocSpec::DIR)} as its jar does" do
      want = File.read(f.rchop(".puml") + ".pre")
      PreprocSpec.expand(Path[f]).should eq(want)
    end
  end
end

describe "the preprocessor's refusals" do
  # Outside the subset, each by name (09 S12, S9).
  it "refuses what the subset does not hold, naming it" do
    {
      "!option handwritten true"                   => "!option",
      "!define X 1"                                => "!define",
      "!theme plain"                               => "!theme",
      "!ifdef X\n!endif"                           => "!ifdef",
      "!assert 1 == 1"                             => "!assert",
      "A -> B : %date()"                           => "the preprocessor builtin %date",
      "A -> B : %upper(\"x\")"                     => "the preprocessor builtin %upper",
      "A -> B : %dec2hex(10)"                      => "the preprocessor builtin %dec2hex",
      "A -> B : %hex2dec(10)"                      => "the preprocessor builtin %hex2dec",
      "A -> B : %is_dark(\"red-blue\")"            => "%is_dark of a gradient (red-blue)",
      "A -> B : %is_dark(\"notacolour\")"          => "%is_dark of a value that is no colour (notacolour)",
      "A -> B : %str2json(1)"                      => "the preprocessor builtin %str2json",
      "!include nothing_here.iuml"                 => "an !include of a local file where no files can be read (nothing_here.iuml)",
      "!include <C4/C4_Nothing>"                   => "an !include of a library file the shard does not bundle (<C4/C4_Nothing>)",
      "!includeurl http://x/y"                     => "!includeurl",
      "!$j = {\"a\": 1}"                           => "JSON data in a preprocessor expression",
      "!IF 1\nA -> B\n!ENDIF"                      => "a preprocessor directive not written in lower case (!IF)",
      "!endif"                                     => "an !endif with no !if (No if related to this endif)",
      "!$i = 0\n!while 1\n!$i = $i + 1\n!endwhile" => "a preprocessor loop of more than 999 rounds (Infinite loop?)",
    }.each do |body, construct|
      PreprocSpec.refusal(body).should eq(construct)
    end
  end

  # Not refused: a `%name(` 1.2026.8 does not register is text (09 T133),
  # a near miss of a registered name included (`%dec2hexx(10)`, measured on
  # the 1.2026.8 jar 2026-10-16).
  it "leaves an unregistered %name( as it is written" do
    PlantUML::Preproc.text("@startuml\nA -> B : %nosuch(1) %dec2hexx(10)\n@enduml".lines).should eq("@startuml\nA -> B : %nosuch(1) %dec2hexx(10)\n@enduml\n")
  end
end

# `ReadFilterMergeLines` runs before 1.2026.8's preprocessor, so a call
# split by a continuation is one call. Each expected text is what the
# 1.2026.8 jar's --preproc printed (2026-10-16, lane-puml-creolegap).
describe "the preprocessor's continuation lines" do
  {
    {"A -> B : %true\\\n()", "A -> B : 1"},
    {"A -> B : %tr\\\nue()", "A -> B : 1"},
    {"A -> B : %true\\\n' a comment\n()", "A -> B : 1"},
    {"A -> B : %true\\\n/' block '/\n()", "A -> B : 1"},
    {"A -> B : %true\\\n/' open\nclose '/\n()", "A -> B : 1"},
    {"A -> B : %true\\\n/' c '/()", "A -> B : 1"},
    {"A -> B : %strlen(\"ab\\\nc\")", "A -> B : 3"},
    {"A -> B : %true\\ \n()", "A -> B : %true\\ \n()"},
    {"A -> B : x\\\\\n()", "A -> B : x\\\\\n()"},
  }.each do |(body, printed)|
    it "reads #{body.inspect} as 1.2026.8's --preproc prints it" do
      lines = "@startuml\n#{body}\n@enduml".lines
      PlantUML::Preproc.wanted?(lines).should eq(printed != body)
      PlantUML::Preproc.text(lines).should eq("@startuml\n#{printed}\n@enduml\n")
    end
  end

  it "charges a joined line to its first line" do
    PlantUML::Preproc.expand("@startuml\nA -> B : %true\\\n()\n@enduml".lines).map { |l| {l.text, l.origin} }.should eq([
      {"@startuml", 1}, {"A -> B : 1", 2}, {"@enduml", 4},
    ])
  end
end

describe "the preprocessor's line origins" do
  # A refusal after expansion names the diagram's own line: an included
  # line is charged to its `!include`, a procedure's lines to the call.
  it "charges included and generated lines to the source line that made them" do
    lines = "@startuml\n!procedure $two()\nA -> B : one\nB -> A : two\n!endprocedure\nA -> B : x\n$two()\n@enduml".lines
    PlantUML::Preproc.expand(lines).map { |l| {l.text, l.origin} }.should eq([
      {"@startuml", 1}, {"A -> B : x", 6}, {"A -> B : one", 7}, {"B -> A : two", 7}, {"@enduml", 8},
    ])
    inc = PreprocSpec::DIR / "inc" / "inc-local.puml"
    lines = File.read(inc).lines
    PlantUML::Preproc.expand(lines, PlantUML::Preproc.resolver(PlantUML::Preproc.files), inc.parent.to_s).map(&.origin).should eq([1, 2, 3, 4])
  end
end

# The parser runs the expansion (09 S12, "In the parser").
describe "the preprocessor in the parser" do
  # Every line C4's `!include` makes is now in the grammar, the sprite
  # declarations last (07 T142), so what is left to refuse is the
  # renderer's.
  it "reads a C4 diagram's included lines, each charged to the !include that made it" do
    d = PlantUML.parse(File.read(PreprocSpec::DIR / "c4-min.puml"))
    d.unsupported.should be_empty
    sprites = d.elements.select(PlantUML::SpriteDecl)
    sprites.map { |s| {s.line_number, s.name} }.should eq([{2, "person"}, {2, "person2"}, {2, "robot"}, {2, "robot2"}])
  end

  it "refuses a builtin outside the subset at its line, by name (N12)" do
    d = PlantUML.parse("@startuml\nA -> B : %upper(\"hi\")\n@enduml")
    d.unsupported.map { |u| {u.line_number, u.construct, u.reason} }
      .should eq([{2, "the preprocessor builtin %upper", PlantUML::Unsupported::Reason::Preprocessor}])
  end

  it "numbers what it reads by the source lines, past the directives the expansion drops" do
    d = PlantUML.parse("@startuml\n!$x = 1\n!if $x == 1\nA -> B : ok\n!endif\nskin rose\n@enduml")
    d.unsupported.map { |u| {u.line_number, u.construct} }.should eq([{6, "skin"}])
    # A block note's closer, with a directive inside the block: the
    # refusal is on `end note`'s source line, not an offset from `note`.
    d = PlantUML.parse("@startuml\nA -> B : x\nnote over A #nosuchcolour\n!$y = 2\nbody\nend note\n@enduml")
    d.unsupported.map(&.line_number).should eq([6])
  end

  it "reads a source that does not use the preprocessor as written" do
    PlantUML::Preproc.wanted?(["@startuml", "!pragma teoz true", "A -> B : 100%n and %nosuch(1)", "@enduml"]).should be_false
    PlantUML::Preproc.wanted?(["A -> B : %strlen(\"x\")"]).should be_true
    PlantUML::Preproc.wanted?(["  !$x = 1"]).should be_true
  end

  it "refuses only the line the expansion stopped on, and every other ! line by its directive" do
    d = PlantUML.parse("@startuml\n!define X 1\nA -> B : x\n!theme plain\n@enduml")
    d.unsupported.map { |u| {u.line_number, u.construct} }.should eq([{2, "!define"}, {4, "!theme"}])
  end
end

# Text art's oracle is 1.2026.3; the expansion answers as 1.2026.10 (the picture oracle).
describe "the preprocessor and the text art" do
  it "refuses a version-dependent builtin the expansion called, and draws one that is not" do
    d = PlantUML.parse("@startuml\nA -> B : %version() %true()\n@enduml")
    d.preprocessor_calls.should eq(Set{"%version", "%true"})
    PlantUML::Txt::Classic.blockers(d).should eq(["preprocessor call %version("])
    d = PlantUML.parse("@startuml\nA -> B : %newline()\n@enduml")
    PlantUML::Txt::Classic.blockers(d).should eq(["preprocessor call %newline("])
    PlantUML::Txt::Classic.blockers(PlantUML.parse("@startuml\nA -> B : %true()\n@enduml")).should be_empty
  end
end
