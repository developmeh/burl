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

  it "refuses a state diagram by name, until dot is packaged" do
    refused = Burl::UI::PumlDraw.svg("[*] --> Idle\nIdle --> Busy\n")
    refused.should be_a(Burl::UI::PumlDraw::Refusal)
    refused.as(Burl::UI::PumlDraw::Refusal).reason.should eq("burl does not draw a state diagram yet")
  end

  it "refuses a C4 diagram by name, until dot is packaged" do
    refused = Burl::UI::PumlDraw.svg(%(rectangle "a" as a\nrectangle "b" as b\na --> b\n))
    refused.should be_a(Burl::UI::PumlDraw::Refusal)
    refused.as(Burl::UI::PumlDraw::Refusal).reason.should eq("burl does not draw a C4 or description diagram yet")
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

  it "keys a fence by its scheme too" do
    other = Burl::UI::PumlFence.skin("#ffffff", "#000000", "#eeeeee", "#999999")
    Burl::UI::PumlFence.key(skin + "A -> B\n").should_not eq(Burl::UI::PumlFence.key(other + "A -> B\n"))
  end
end
