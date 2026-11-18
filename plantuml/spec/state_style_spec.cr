require "./state_spec"
require "../src/plantuml/style_sheet"

# `<style>` in a state diagram (plan 1355 S12a): the shared style reader
# (`PlantUML::StyleSheet`) and the paint it draws on a plain state, a
# choice and a transition. Each fixture in `fixtures/state/s12-*` is a
# source, the `.dot` text PlantUML 1.2026.10 (a00eddaf) wrote on dot's
# stdin for it, and that jar's SVG, recorded 2026-11-17 with the lock's
# Graphviz 15.1.0. s12-w30 is plantuml.com's state-diagram example 30.
module StateStyleSpec
  PAGES = %w(s12-w30 s12-state-paint s12-arrow-paint s12-choice-paint s12-diamond s12-diamond-activity
    s12-diamond-statediagram s12-statebody s12-order-later s12-order-earlier s12-order-repeated s12-syntax
    s12-two-blocks s12-closed-by-style)

  def self.jar(name : String) : String
    File.read(StateSpec::DIR / "#{name}.svg")
  end

  # The fill of the first drawn element named `tag` that is not a
  # transition's head (heads are filled #181818 or the arrow's colour).
  def self.fill(svg : String, tag : String, skip : String = "#181818") : String?
    SvgGeometry.elements(svg).select(&.name.==(tag)).map(&.["fill"]?).compact.reject { |f| DescriptionSpec.short_hex(f.downcase) == DescriptionSpec.short_hex(skip.downcase) }.first?
  end

  def self.sheet(text : String) : PlantUML::StyleSheet::Sheet
    PlantUML::StyleSheet::Sheet.new.read(text.split('\n'))
  end
end

describe "a state diagram's .dot text, with a <style> (plan 1355 S12a)" do
  StateStyleSpec::PAGES.each do |name|
    it "is what 1.2026.10 wrote for #{name}, byte for byte" do
      StateSpec.dot_text(StateSpec.source(name)).should eq(File.read(StateSpec::DIR / "#{name}.dot"))
    end
  end
end

describe "a state diagram's page, with a <style> (plan 1355 S12a)" do
  StateStyleSpec::PAGES.each do |name|
    it "draws #{name} as 1.2026.10 does" do
      jar = StateStyleSpec.jar(name)
      ours = StateSpec.svg(StateSpec.source(name))
      SvgGeometry.size_difference(jar, ours).should be_nil
      SvgGeometry.difference(jar, ours).should be_nil
      DescriptionSpec.paints(ours).should eq(DescriptionSpec.paints(jar))
    end
  end
end

# Two of 1.2026.10's matching rules look like bugs and are not: each is
# pinned here against the jar's own drawing, so that "fixing" either turns
# this red. A choice asks activityDiagram's diamond query
# (`EntityImageBranch`, `ACTIVITYDIAG_ACTIVITY_DIAMOND`, read at a00eddaf),
# and `stateBody` is a name no query asks.
describe "the style quirks 1.2026.10 has, kept (plan 1355 S12a)" do
  it "paints a choice from diamond {…}, as the jar does" do
    StateStyleSpec.fill(StateStyleSpec.jar("s12-diamond"), "polygon").should eq("#0F0")
    StateStyleSpec.fill(StateSpec.svg(StateSpec.source("s12-diamond")), "polygon").try(&.downcase).should eq("#00ff00")
  end

  it "paints a choice from activityDiagram { diamond {…} }, as the jar does" do
    StateStyleSpec.fill(StateStyleSpec.jar("s12-diamond-activity"), "polygon").should eq("#0F0")
    StateStyleSpec.fill(StateSpec.svg(StateSpec.source("s12-diamond-activity")), "polygon").try(&.downcase).should eq("#00ff00")
  end

  it "does not paint a choice from stateDiagram { diamond {…} }, as the jar does not" do
    StateStyleSpec.fill(StateStyleSpec.jar("s12-diamond-statediagram"), "polygon").should eq("#F1F1F1")
    StateStyleSpec.fill(StateSpec.svg(StateSpec.source("s12-diamond-statediagram")), "polygon").try(&.downcase).should eq("#f1f1f1")
  end

  it "does not paint a state from stateBody {…}, as the jar does not" do
    StateStyleSpec.fill(StateStyleSpec.jar("s12-statebody"), "rect").should eq("#F1F1F1")
    StateStyleSpec.fill(StateSpec.svg(StateSpec.source("s12-statebody")), "rect").try(&.downcase).should eq("#f1f1f1")
  end

  it "takes the later of two plain selectors, whichever names more elements" do
    StateStyleSpec.fill(StateStyleSpec.jar("s12-order-later"), "rect").should eq("#00F")
    StateStyleSpec.fill(StateStyleSpec.jar("s12-order-earlier"), "rect").should eq("#F00")
    StateStyleSpec.fill(StateSpec.svg(StateSpec.source("s12-order-later")), "rect").try(&.downcase).should eq("#0000ff")
    StateStyleSpec.fill(StateSpec.svg(StateSpec.source("s12-order-earlier")), "rect").try(&.downcase).should eq("#ff0000")
  end
end

describe PlantUML::StyleSheet do
  it "matches a rule whose names are a subset of the query's" do
    s = StateStyleSpec.sheet("stateDiagram {\n  state { LineColor red }\n}")
    s.resolve(%w(root element statediagram state)).should eq({"LineColor" => "red"})
    s.resolve(%w(root element state)).should be_empty
  end

  it "expands a comma list and reads a variable, a quoted value and every comment form" do
    s = StateStyleSpec.sheet("--c: #123456;\n// x\nstate, arrow { /* y */ LineColor var(--c); FontName \"A B\"\n/' z '/ }")
    s.resolve(%w(root element statediagram state)).should eq({"LineColor" => "#123456", "FontName" => "A B"})
    s.resolve(%w(root element arrow statediagram)).should eq({"LineColor" => "#123456", "FontName" => "A B"})
  end

  it "ranks a stereotype selector over a later plain one, and the later of two plain ones" do
    s = StateStyleSpec.sheet(".x { state { LineColor red } }\nstate { LineColor blue }\nstate { LineColor green }")
    s.resolve(%w(root element statediagram state), ["x"]).should eq({"LineColor" => "red"})
    s.resolve(%w(root element statediagram state)).should eq({"LineColor" => "green"})
  end

  it "ignores an unknown selector and an unknown property, as the jar does" do
    s = StateStyleSpec.sheet("nosuchthing { LineColor red }\nstate { NoSuchProperty 1 }")
    s.resolve(%w(root element statediagram state nosuchthing)).should be_empty
  end

  it "refuses what the jar's parser refuses, at the line it names" do
    expect_raises(PlantUML::StyleSheet::Error, "declared outside of any block") { StateStyleSpec.sheet("LineColor red") }
    e = expect_raises(PlantUML::StyleSheet::Error, "a number is expected") { StateStyleSpec.sheet("state {\n  LineThickness thick\n}") }
    e.line.should eq(1)
  end
end

describe "what a state diagram's <style> is refused as (plan 1355 S12a)" do
  {
    "<style>\nstateDiagram { BackgroundColor #AAAAAA }\n</style>\n[*] --> A"                         => "a <style> BackGroundColor on the page in a state diagram",
    "<style>\nstate { FontSize 20 }\n</style>\n[*] --> A"                                            => "a <style> FontSize on a state in a state diagram",
    "<style>\nstate { name { BackgroundColor red } }\n</style>\n[*] --> A"                           => "a <style> BackGroundColor on a state's name in a state diagram",
    "<style>\ncircle { BackgroundColor red }\n</style>\n[*] --> A"                                   => "a <style> BackGroundColor on a start in a state diagram",
    "<style>\nnote { BackgroundColor red }\n</style>\n[*] --> A\nnote right of A : n"                => "a <style> BackGroundColor on a note in a state diagram",
    "<style>\ndepth(1) { LineColor red }\n</style>\n[*] --> A"                                       => "depth(n) in a <style>",
    "<style>\nstate * { LineColor red }\n</style>\n[*] --> A"                                        => "a starred selector (*) in a <style>",
    "<style>\n@media (prefers-color-scheme:dark) {\nstate { LineColor red }\n}\n</style>\n[*] --> A" => "@media in a <style>",
    "<style>\n.x { state { LineColor red } }\n</style>\n[*] --> A"                                   => "a stereotype selector .x in a <style>",
    "<style>\nstate { BackgroundColor transparent }\n</style>\n[*] --> A"                            => "a transparent <style> colour for a state's BackgroundColor",
    "<style>\nstate { LineColor red }\n</style>\n[*] --> A\nstate B {\n  [*] --> C\n}"               => "a <style> on a composite state in a state diagram",
    "<style>\narrow { LineColor red }\n</style>\n[*] --> A\nA -[#blue]-> B"                          => "a <style> on a transition with an inline style or an x or o head",
    "<style>\nstate { LineColor red }\n</style>\nstate A #pink\n[*] --> A"                           => "a <style> on a state with an inline colour or border in a state diagram",
    "<style>\nstate { LineColor red }\n</style>\nmainframe M\n[*] --> A"                             => "a <style> beside a mainframe in a state diagram",
    "<style>\nstate { LineColor red }\n</style>\nframe F {\nstate a\n}\n[*] --> a"                   => "a <style> beside a frame in a state diagram",
    "<style>\nstate { LineColor red }\n</style>\njson J {\n  \"x\": \"1\"\n}\n[*] --> A"             => "a <style> beside a json entity in a state diagram",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}" do
      StateSpec.refusal(body).should eq(construct)
    end
  end

  {
    "<style>\nstate { LineColor red }\n[*] --> A"              => "not sequence-diagram syntax: <style> (an unterminated <style> block; the reference implementation rejects the diagram)",
    "[*] --> A\n<style>\nstate { LineColor red }"              => "an unterminated <style> block in a state diagram",
    "<style>\nLineColor red\n</style>\n[*] --> A"              => "an error in a <style> block (Property 'LineColor' declared outside of any block) in a state diagram",
    "<style>state { LineColor rgb(1,2,3) }</style>\n[*] --> A" => "a <style> line the jar does not read as a style block in a state diagram",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}, by the parser" do
      StateSpec.refusal(body).should eq(construct)
    end
  end
end
