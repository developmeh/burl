require "./spec_helper"
require "../src/burl_ui/puml_draw"
require "../src/burl_ui/puml_fence"

# Plan 1591 slice 1: a PlantUML fence as SVG, by burl's own shard, and the
# key a fence is cached under.

describe Burl::UI::PumlDraw do
  it "draws a sequence fence as SVG, framed or bare" do
    bare = Burl::UI::PumlDraw.svg("Alice -> Bob : hello\n")
    bare.should be_a(Bytes)
    String.new(bare.as(Bytes)).should start_with("<svg")
    String.new(bare.as(Bytes)).should contain("hello")
    framed = Burl::UI::PumlDraw.svg("@startuml\nAlice -> Bob : hello\n@enduml\n")
    framed.should be_a(Bytes)
  end

  # Plan 1591 slice 4 (REVIEW 2205): state and C4 are laid out by the
  # `dot` this build found. The spec build pins one, as burl-ui's does.
  it "finds the dot this build pinned" do
    Burl::UI::PumlDot.path.should eq(PlantUML::Description::Dot::PINNED)
  end

  it "draws a state diagram with dot" do
    drawn = Burl::UI::PumlDraw.svg("[*] --> Idle\nIdle --> Busy\n")
    drawn.should be_a(Bytes)
    text = String.new(drawn.as(Bytes))
    text.should start_with("<svg")
    text.should contain("Idle")
    text.should contain("Busy")
  end

  it "draws a C4 diagram with dot" do
    source = "!include <C4/C4_Context>\nPerson(u, \"User\")\nSystem(s, \"Notebook\")\nRel(u, s, \"Uses\")\n"
    drawn = Burl::UI::PumlDraw.svg(source)
    drawn.should be_a(Bytes)
    text = String.new(drawn.as(Bytes))
    text.should contain("User")
    text.should contain("Notebook")
  end

  it "refuses a state diagram, saying so, in a copy of burl with no Graphviz" do
    refused = Burl::UI::PumlDraw.svg("[*] --> Idle\nIdle --> Busy\n", dot: nil)
    refused.should be_a(Burl::UI::PumlDraw::Refusal)
    refused.as(Burl::UI::PumlDraw::Refusal).reason.should eq("a state diagram needs Graphviz, which this copy of burl does not have")
  end

  it "refuses a C4 diagram, saying so, in a copy of burl with no Graphviz" do
    # A C4 source the shard parses clean, so the refusal is the missing
    # dot's and not the parser's (a bare `rectangle` is refused before dot).
    source = "!include <C4/C4_Context>\nPerson(u, \"User\")\nSystem(s, \"Notebook\")\nRel(u, s, \"Uses\")\n"
    refused = Burl::UI::PumlDraw.svg(source, dot: nil)
    refused.should be_a(Burl::UI::PumlDraw::Refusal)
    refused.as(Burl::UI::PumlDraw::Refusal).reason.should eq("a C4 or description diagram needs Graphviz, which this copy of burl does not have")
  end

  it "refuses, never raises, when the dot it was given is gone" do
    refused = Burl::UI::PumlDraw.svg("[*] --> Idle\nIdle --> Busy\n", dot: "/nonexistent/burl-spec/dot")
    refused.should be_a(Burl::UI::PumlDraw::Refusal)
    refused.as(Burl::UI::PumlDraw::Refusal).reason.should contain("no Graphviz dot that runs")
  end

  it "names what it would not draw and its line, counted from the fence's first line" do
    refused = Burl::UI::PumlDraw.svg("Alice -> Bob : hi\n!theme plain\n")
    refused.should be_a(Burl::UI::PumlDraw::Refusal)
    refusal = refused.as(Burl::UI::PumlDraw::Refusal)
    refusal.reason.should contain("!theme")
    refusal.line.should eq(2)
  end
end

describe Burl::UI::PumlFence do
  it "draws a fence tagged plantuml or puml, in any case, and nothing else" do
    Burl::UI::PumlFence.fence?("plantuml").should be_true
    Burl::UI::PumlFence.fence?("puml").should be_true
    Burl::UI::PumlFence.fence?("PlantUML").should be_true
    Burl::UI::PumlFence.fence?("mermaid").should be_false
    Burl::UI::PumlFence.fence?(nil).should be_false
  end

  it "keys a fence by its text alone, apart from every attachment" do
    a = Burl::UI::PumlFence.key("A -> B\n")
    a.should eq(Burl::UI::PumlFence.key("A -> B\n"))
    a.should_not eq(Burl::UI::PumlFence.key("A -> C\n"))
    a.note_id.should eq(0)
  end
end

# Plan 1591 slice 3 (REVIEW 1592 D): the scheme's colors go in as
# skinparams ahead of the fence's own lines.
describe "PumlFence's skin" do
  skin = Burl::UI::PumlFence.skin("#fdf6e3", "#586e75", "#eee8d5", "#93a1a1")

  it "goes in at the top of a bare fence, and after a first @startuml" do
    Burl::UI::PumlFence.skinned(skin, "A -> B\n").should eq(skin + "A -> B\n")
    Burl::UI::PumlFence.skinned(skin, "@startuml\nA -> B\n@enduml\n").should eq("@startuml\n" + skin + "A -> B\n@enduml\n")
  end

  it "names a refused line as the fence counts it, and none inside the skin" do
    n = skin.count('\n')
    Burl::UI::PumlFence.fence_line(n + 2, skin, "A -> B\n!theme x\n").should eq(2)
    Burl::UI::PumlFence.fence_line(1, skin, "@startuml\nA -> B\n").should eq(1)
    Burl::UI::PumlFence.fence_line(n + 2, skin, "@startuml\nA -> B\n").should eq(2)
    Burl::UI::PumlFence.fence_line(2, skin, "A -> B\n").should be_nil
    Burl::UI::PumlFence.fence_line(nil, skin, "A -> B\n").should be_nil
  end

  it "is drawn by the shard: every key it sets is one the shard draws" do
    svg = Burl::UI::PumlDraw.svg(Burl::UI::PumlFence.skinned(skin, "Alice -> Bob : hi\n"))
    svg.should be_a(Bytes)
    text = String.new(svg.as(Bytes)).downcase
    text.should contain("#fdf6e3")
    text.should contain("#eee8d5")
  end

  it "loses to a skinparam the fence sets itself" do
    svg = Burl::UI::PumlDraw.svg(Burl::UI::PumlFence.skinned(skin, "skinparam backgroundColor #FF0000\nAlice -> Bob : hi\n"))
    text = String.new(svg.as(Bytes)).downcase
    text.should contain("#ff0000")
    text.should_not contain("#fdf6e3")
  end

  it "goes into a sequence fence handed apart from it, as the child is handed it" do
    svg = Burl::UI::PumlDraw.svg("Alice -> Bob : hi\n", skin: skin)
    String.new(svg.as(Bytes)).downcase.should contain("#fdf6e3")
  end

  # Plan 1591 slice 4: the shard's state and description renderers refuse
  # every one of these skinparams by name, so a state or C4 fence is drawn
  # without the skin. The red arm: skinned, the shard refuses it.
  it "stays out of a state fence, which the state renderer would refuse" do
    source = "[*] --> Idle\nIdle --> Busy\n"
    Burl::UI::PumlDraw.svg(Burl::UI::PumlFence.skinned(skin, source)).should be_a(Burl::UI::PumlDraw::Refusal)
    drawn = Burl::UI::PumlDraw.svg(source, skin: skin)
    drawn.should be_a(Bytes)
    String.new(drawn.as(Bytes)).downcase.should_not contain("#fdf6e3")
  end

  it "names a sequence fence's refused line as the fence counts it" do
    refused = Burl::UI::PumlDraw.svg("Alice -> Bob : hi\n!theme plain\n", skin: skin)
    refused.as(Burl::UI::PumlDraw::Refusal).line.should eq(2)
  end

  it "keys a fence by its scheme too" do
    other = Burl::UI::PumlFence.skin("#ffffff", "#000000", "#eeeeee", "#999999")
    Burl::UI::PumlFence.key(skin + "A -> B\n").should_not eq(Burl::UI::PumlFence.key(other + "A -> B\n"))
  end
end
