require "./spec_helper"
require "../src/plantuml/render"
require "../src/plantuml/description"
require "../src/plantuml/state"
require "./svg_geometry"

# The warning 1.2026.10 adds for a preprocessor variable declared without
# `$` (upstream 8ae9ef41), and the banner it draws (plan 1354 M5b). Every
# fixture is the picture oracle's own SVG, recorded 2026-11-17 from the
# 1.2026.10 jar (`a00eddaf`).
module PreprocWarningSpec
  def self.source(body : String) : String
    "@startuml\n#{body}\n@enduml\n"
  end

  def self.warnings(body : String) : Array(Array(String))
    PlantUML.parse(source(body)).warnings
  end

  def self.no_dollar(name : String) : Array(String)
    ["This diagram is using the variable '#{name}' declared without '$', which is deprecated and will be removed in the future.",
     "You should use '$#{name}' instead in your diagram."]
  end

  def self.participant_padding(v : String) : Array(String)
    ["'skinparam ParticipantPadding' is ignored: use a style instead", "<style>", "participant {", "  Padding #{v}", "}", "</style>"]
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", "oracle", "#{name}.svg"])
  end

  def self.c4 : String
    File.read(Path[__DIR__, "..", "stdlib", "c4", "c4.puml"])
  end
end

describe "the preprocessor's warning for a variable declared without $" do
  it "warns once per name, for an assignment, a global and a foreach, and not for a $ name" do
    w = ->(b : String) { PreprocWarningSpec.warnings(b) }
    nd = ->(n : String) { PreprocWarningSpec.no_dollar(n) }
    w.call("!x = 1\nA -> B").should eq([nd.call("x")])
    w.call("!x = 1\n!x = 2\n!y = 3\nA -> B").should eq([nd.call("x"), nd.call("y")])
    w.call("!global g ?= 5\nA -> B").should eq([nd.call("g")])
    w.call("!foreach i in %splitstr(\"1,2\", \",\")\nA -> B : i\n!endfor").should eq([nd.call("i")])
    w.call("!$x = 1\nA -> B").should be_empty
  end

  # Measured on 1.2026.10: a ParticipantPadding line above `!x = 1` still
  # draws second (banner-nodollar-pp).
  it "puts the preprocessor's warnings before every command's" do
    PreprocWarningSpec.warnings("skinparam ParticipantPadding 4\n!x = 1\nA -> B").should eq(
      [PreprocWarningSpec.no_dollar("x"), PreprocWarningSpec.participant_padding("4")])
  end

  {
    "banner-nodollar"       => "!x = 1\nA -> B : hello",
    "banner-nodollar-twice" => "!x = 1\n!x = 2\n!y = 3\nA -> B : hello",
    "banner-nodollar-pp"    => "skinparam ParticipantPadding 4\n!x = 1\nA -> B : hello",
    "banner-global"         => "!global g ?= 5\nA -> B : g",
    "banner-foreach"        => "!foreach i in %splitstr(\"1,2\", \",\")\nA -> B : i\n!endfor",
    "banner-dollar-control" => "!$x = 1\nA -> B : hello",
  }.each do |name, body|
    it "draws #{body.inspect} as 1.2026.10 does (#{name})" do
      pages = PlantUML::Render::Svg.render_pages(PlantUML.parse(PreprocWarningSpec.source(body)))
      pages.size.should eq(1)
      o = PreprocWarningSpec.fixture(name)
      (SvgGeometry.difference(o, pages[0]) || SvgGeometry.size_difference(o, pages[0])).should be_nil
    end
  end

  # The vendored stdlib is 1.2026.8's C4-PlantUML, which declares four
  # variables without `$`; 1.2026.10's bundled copy declares none, so a
  # bundled-library line raises nothing (`Context#warn_without_dollar`).
  # This example is the exemption's expiry: it fails once stdlib/c4 is
  # re-vendored (plan 1354, M10), and the exemption comes off with it.
  it "raises nothing for the vendored C4 library, which still predates the $ migration" do
    c4 = PreprocWarningSpec.c4
    c4.should contain(%(!$c4Version  =  "2.13.0"))
    c4.should contain("\n!global NO_LAY_ROTATE ?= 0\n")
    PreprocWarningSpec.warnings("!include <C4/C4_Sequence>\nParticipant(a, \"A\")\nParticipant(b, \"B\")\nRel(a, b, \"x\")").should be_empty
  end

  # Description pages draw no banner (burl-coordinator's ruling): a C4
  # page that would warn is refused, and the same page without the line
  # is not.
  it "refuses a description diagram that would warn, and only that one" do
    base = "!include <C4/C4_Context>\nPerson(a, \"A\")\nSystem(s, \"S\")\nRel(a, s, \"uses\")"
    warned = PlantUML::Description.parse(PreprocWarningSpec.source("!NO_LAY_ROTATE = 1\n#{base}")).diagram.unsupported
    warned.map(&.construct).any?(&.includes?("a warning banner")).should be_true
    plain = PlantUML::Description.parse(PreprocWarningSpec.source(base)).diagram.unsupported
    plain.map(&.construct).any?(&.includes?("a warning banner")).should be_false
  end

  # State pages draw no banner either; 1.2026.10 draws one above `!x = 1`
  # and `!foreach s` (burl-support's break pass, 2026-11-17), and nothing
  # above `!$x = 1`.
  it "refuses a state diagram that would warn, and only that one" do
    banner = ->(body : String) do
      PlantUML::State.parse(PreprocWarningSpec.source(body)).diagram.unsupported.map(&.construct).any?(&.includes?("a warning banner"))
    end
    banner.call("!x = 1\n[*] --> A\nA --> B").should be_true
    banner.call("!foreach s in %splitstr(\"A,B\", \",\")\n[*] --> s\n!endfor").should be_true
    banner.call("!$x = 1\n[*] --> A\nA --> B").should be_false
  end
end

# 1.2026.10 reads `$foo` and `foo` as one variable, kept under the
# spelling that created it (upstream 9d5e0d8d; burl-coordinator's revised
# ruling, plan 1354 M5c). Every fixture is the picture oracle's own SVG,
# recorded 2026-11-17 from the 1.2026.10 jar; the `o` names are
# burl-support's break-pass probes. On 1.2026.8 alias-foo drew `2 1`,
# o3 `L G`, o11 `G x`, and the empty-type boundary an extra `[]` line.
describe "a preprocessor variable written both with and without $" do
  {
    "alias-foo"               => "!foo = 1\n!$foo = 2\nA -> B : $foo foo",
    "alias-foo-rev"           => "!$foo = 1\n!foo = 2\nA -> B : $foo foo",
    "alias-o2-fn-arg"         => "!$x = \"G\"\n!function $f(x)\n!return x + \"1\"\n!endfunction\nA -> B : $f(\"a\")",
    "alias-o3-local"          => "!$x = \"G\"\n!procedure $p()\n!local x = \"L\"\nA -> B : x $x\n!endprocedure\n$p()",
    "alias-o4-cond"           => "!foo = 1\n!$foo ?= 2\nA -> B : $foo foo",
    "alias-o6-getvalue"       => "!foo = 1\nA -> B : %get_variable_value(\"$foo\")",
    "alias-o7-getvalue-arg"   => "!procedure $p($a)\nA -> B : %get_variable_value(\"a\")\n!endprocedure\n$p(\"x\")",
    "alias-o11-arg"           => "!$a = \"G\"\n!procedure $p(a)\nA -> B : $a a\n!endprocedure\n$p(\"x\")",
    "alias-o12-arg-rev"       => "!a = \"G\"\n!procedure $p($a)\nA -> B : $a a\n!endprocedure\n$p(\"x\")",
    "alias-o14-arg-bare"      => "!$a = \"G\"\n!procedure $p(a)\nA -> B : a\n!endprocedure\n$p(\"x\")",
    "alias-c4seq-empty-type"  => "!include <C4/C4_Sequence>\nBoundary(b, \"Lbl\")\nContainer(api, \"API\", \"Java\")\nBoundary_End()",
    "alias-j3-dotted"         => "!$foo = \"x\"\n!$r = foo.y\nA -> B : $r",
    "alias-j4-dotted-rev"     => "!foo = \"x\"\n!$r = $foo.y\nA -> B : $r",
    "alias-j5-dotted-control" => "!$foo = \"x\"\n!$r = $foo.y\nA -> B : $r",
    "alias-o13b-return"       => "!$a = \"G\"\n!function f(a)\n!return \"[\" + $a + \"]\"\n!endfunction\nA -> B : f(\"x\")",
  }.each do |name, body|
    it "draws #{body.inspect} as 1.2026.10 does (#{name})" do
      d = PlantUML.parse(PreprocWarningSpec.source(body))
      d.unsupported.map(&.construct).should be_empty
      pages = PlantUML::Render::Svg.render_pages(d)
      pages.size.should eq(1)
      o = PreprocWarningSpec.fixture(name)
      (SvgGeometry.difference(o, pages[0]) || SvgGeometry.size_difference(o, pages[0])).should be_nil
    end
  end
end
