require "./state_spec"

# Monospace creole `""…""` in a state diagram (plan 1355 S2M): in a state's
# description, a transition's label and a note. Each fixture in
# `fixtures/state/s2m-*` is a source, the `.dot` text PlantUML 1.2026.10
# (a00eddaf) wrote on dot's stdin for it, and that jar's SVG, recorded
# 2026-11-17 with the lock's Graphviz 15.1.0. s2m-aliases and
# s2m-state-colon are plantuml.com's state-diagram examples 34 and 35.
module StateMonospaceSpec
  PAGES = %w(s2m-aliases s2m-state-colon s2m-styles s2m-size s2m-lead s2m-empty s2m-unclosed s2m-open-break
    s2m-label s2m-label-lines s2m-note
    s2m-label-quote s2m-label-quote-after s2m-label-quote-closing s2m-label-plain-quotes s2m-start-label)

  # Each monospace text and its weight and style, in document order.
  # `SvgGeometry.difference` and `DescriptionSpec.paints` read no family, so
  # a run drawn in sans-serif at the right place passes both.
  def self.monospace(svg : String) : Array(String)
    SvgGeometry.elements(svg).select { |n| n.name == "text" && n["font-family"]? == "monospace" }.map do |n|
      "#{n["font-weight"]? || "-"}/#{n["font-style"]? || "-"}/#{n.text.gsub(' ', ' ')}"
    end
  end
end

describe "a state diagram's .dot text, with monospace creole (plan 1355 S2M)" do
  StateMonospaceSpec::PAGES.each do |name|
    it "is what 1.2026.10 wrote for #{name}, byte for byte" do
      StateSpec.dot_text(StateSpec.source(name)).should eq(File.read(StateSpec::DIR / "#{name}.dot"))
    end
  end
end

describe "a state diagram's page, with monospace creole (plan 1355 S2M)" do
  StateMonospaceSpec::PAGES.each do |name|
    it "draws #{name} as 1.2026.10 does, its monospace runs in the monospace family" do
      jar = File.read(StateSpec::DIR / "#{name}.svg")
      ours = StateSpec.svg(StateSpec.source(name))
      SvgGeometry.size_difference(jar, ours).should be_nil
      SvgGeometry.difference(jar, ours).should be_nil
      DescriptionSpec.paints(ours).should eq(DescriptionSpec.paints(jar))
      StateMonospaceSpec.monospace(ours).should eq(StateMonospaceSpec.monospace(jar))
    end
  end

  # The fixtures that draw a run must hold one, or the family check above
  # compares two empty lists.
  it "has monospace runs to compare in the fixtures that write a closed pair" do
    (StateMonospaceSpec::PAGES - %w(s2m-empty s2m-unclosed s2m-open-break)).each do |name|
      StateMonospaceSpec.monospace(File.read(StateSpec::DIR / "#{name}.svg")).should_not be_empty
    end
  end
end

describe "what a state diagram still refuses beside monospace creole (plan 1355 S2M)" do
  {
    # A label draws a lone `"` (S9), so `""a"b""` draws there
    # (s2m-label-quote), but a note does not. A `""` that is not a run's
    # whole pair in a label, and bold in a label, are refused as before;
    # what 1.2026.10 draws for `: ""` and `: a""b` is unmeasured.
    "[*] --> A\nnote right of A : \"\"a\"b\"\"" => "creole or an escape in a note in a state diagram",
    "[*] --> A\nA --> B : \"\""                 => "creole or an escape in a transition's label in a state diagram",
    "[*] --> A\nA --> B : a\"\"b"               => "creole or an escape in a transition's label in a state diagram",
    "[*] --> A\nA --> B : x **\"\"z\"\"**"      => "creole or an escape in a transition's label in a state diagram",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}" do
      StateSpec.refusal(body).should eq(construct)
    end
  end
end
