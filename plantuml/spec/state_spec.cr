require "./spec_helper"
require "../src/plantuml/cli"
require "./svg_geometry"
require "./description_spec"

# State diagrams, plan 1355 slice S1: states, `[*]`, plain transitions and
# their labels. Each fixture in `fixtures/state/` is a source, the `.dot`
# text 1.2026.8 wrote on dot's stdin for it (captured through a logging
# shim on `GRAPHVIZ_DOT`), and the jar's SVG, recorded 2026-11-17 with the
# jar 5e1ecfa8 and the lock's Graphviz 15.1.0.
module StateSpec
  DIR = Path[__DIR__, "fixtures", "state"]

  PAGES = %w(s1-chain s1-reverse s1-single s1-declared s1-aliases s1-seq-words s1-preproc s1-long-dash s1-label-wide
    s1-declared-late s1-reverse-long s1-redeclare s1-redeclare-bare
    s2-fields s2-hide-empty s2-blank-lines s2-bold-cont s2-state-colon s2-field-first s2-hide-only
    s3-composite s3-inner-ends s3-nested s3-siblings s3-inner-labels s3-wide-name s3-empty s3-made-inside
    s4-into s4-out-of s4-dotted s4-nested s4-mixed s4-desc s4-both s4-labels s4-dotted-inside s4-dotted-existing
    s5-dirs s5-styles s5-hidden s5-heads s5-label-arrows s5-last-wins s5-cross-cluster
    s6-pseudo s6-history s6-loops s6-cluster-loops s6-labels s6-loop-edges
    s7-sides s7-blocks s7-floating s7-link s7-composite s7-same-side
    s8-stacked s8-side s8-nested s8-around
    s9-pins-push s9-exit-long s9-expansion s9-inverted s9-nested s9-sideways s9-only-port s9-outputs s9-in-cluster
    s9-pins-ends s9-quotes
    s10-gradient-run s10-gradient-cluster s10-styles s10-cluster-desc s10-diagonals s10-keys-redeclare s10-seed-spaces
    s10-legacy s10-nested s10-text-desc s10-seed-preproc s10-seed-bom
    s13-mainframe s13-mainframe-wide s13-mainframe-content s13-mainframe-composite s13-frame s13-frame-beside s13-frame-alias
    s13-json s13-json-nested s13-json-title s13-all s13-title-creole
    s13b-frame-nested s13b-composite-in-frame s13b-frame-in-composite s13b-json-links s13b-json-heads
    s11-scale-factor s11-scale-bg-gradient s11-node-sideways s11-node-inner s11-node-styled s11-skin-size s11-skin-stereo
    s11-skin-composite s11-tabs s11-tab-real s11-name-lines s11-bold s11-node-right s11-node-left s11-node-back
    s13c-json-in-frame s13c-json-in-composite s13c-json-in-cluster s13c-json-in-region s13c-json-nested-frame
    s11-fontname-impact s11-fontname-sansserif
    s12b-node-json s12b-node-json-up s12b-node-frame s12b-node-frame-nested
    s12b-stereo-plain s12b-stereo-composite s12b-hide-stereotype s12b-base-composite s12b-cluster-desc-body s12b-specificity
    s12b-cluster-title s12b-inner-only s12b-group2783)

  def self.source(name : String) : String
    File.read(DIR / "#{name}.puml")
  end

  def self.graph(source : String) : PlantUML::State::Graph
    PlantUML::State.parse(source)
  end

  def self.dot_text(source : String) : String
    PlantUML::State::Draw.dot_texts(graph(source)).join("\n--- next run\n")
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.serialise(PlantUML::State::Draw.page(graph(source)))
  end

  # Each text's family, in order: its own `font-family`, else the page
  # group's sans-serif, which a jar text inherits. Neither SvgGeometry nor
  # the paints read it, and S11 wrote w27's and w28's FontName as
  # sans-serif unseen (2026-11-18).
  def self.families(svg : String) : Array(String)
    svg.scan(/<text\b([^>]*)>/).map { |m| (m[1][/font-family="([^"]*)"/, 1]? || "sans-serif").downcase }
  end

  # The construct a body is refused as, without the CLI's "burl does not
  # draw this yet: " (a parse refusal) or "not laid out yet: … (line N)" (a
  # page refusal) around it.
  def self.refusal(body : String) : String?
    DescriptionSpec.refusal("@startuml\n#{body}\n@enduml\n").try do |r|
      r.sub(/\A(?:burl does not draw this yet|not laid out yet): /, "").sub(/ \(line \d+\)\z/, "")
    end
  end
end

describe "a state diagram's .dot text (plan 1355 S1)" do
  StateSpec::PAGES.each do |name|
    it "is what 1.2026.8 wrote for #{name}, byte for byte" do
      StateSpec.dot_text(StateSpec.source(name)).should eq(File.read(StateSpec::DIR / "#{name}.dot"))
    end
  end
end

describe "a state diagram's page (plan 1355 S1)" do
  StateSpec::PAGES.each do |name|
    it "draws #{name} as the oracle does" do
      jar = File.read(StateSpec::DIR / "#{name}.svg")
      ours = StateSpec.svg(StateSpec.source(name))
      SvgGeometry.size_difference(jar, ours).should be_nil
      SvgGeometry.difference(jar, ours).should be_nil
      DescriptionSpec.paints(ours).should eq(DescriptionSpec.paints(jar))
      StateSpec.families(ours).should eq(StateSpec.families(jar))
    end
  end
end

describe "the hand-off to the state subset (plan 1355 S1)" do
  it "takes a source with [*]" do
    PlantUML::State.handoff?(PlantUML.parse(StateSpec.source("s1-seq-words"))).should be_true
  end

  it "takes a source with a state line and no [*]" do
    # 1.2026.8 reads `state X` + `X --> Y` as STATE (measured 2026-11-17),
    # where a reading of the Java had said CLASS.
    PlantUML::State.handoff?(PlantUML.parse("@startuml\nstate X\nX --> Y\n@enduml\n")).should be_true
  end

  it "leaves a sequence diagram alone" do
    PlantUML::State.handoff?(PlantUML.parse("@startuml\nAlice -> Bob : hi\n@enduml\n")).should be_false
  end

  it "leaves a class diagram alone" do
    PlantUML::State.handoff?(PlantUML.parse("@startuml\nclass X\nX --> Y\n@enduml\n")).should be_false
  end

  # The jar's vega QualifiedAssoc001, a CLASS page: `[h]` is a qualifier,
  # not a history state, which is written `[H]`.
  it "leaves a class diagram's lower-case qualifier [h] alone" do
    src = "@startuml\nclass HashMap<K,V>\nHashMap [d4] +-l-> [h] V4\n@enduml\n"
    PlantUML::State.handoff?(PlantUML.parse(src)).should be_false
  end

  it "takes a history state [H] and a State line in any case" do
    PlantUML::State.handoff?(PlantUML.parse("@startuml\nA --> [H]\n@enduml\n")).should be_true
    PlantUML::State.handoff?(PlantUML.parse("@startuml\nSTATE X\n@enduml\n")).should be_true
  end

  it "leaves a C4 description diagram to the description subset" do
    PlantUML::State.handoff?(PlantUML.parse(DescriptionSpec.source("c4-ctx-min"))).should be_false
  end

  it "draws a state source through the CLI, exit 0" do
    page, err = IO::Memory.new, IO::Memory.new
    PlantUML::CLI.pipe(StateSpec.source("s1-chain"), "svg", page, err).should eq(0)
    page.to_s.should contain(%(data-diagram-type="STATE"))
  end
end

describe "what the state subset refuses by name (plan 1355 S1)" do
  {
    "state A {\nstate B\n}\nA : text"                                                                                                       => "a description on a composite state laid out in its own run",
    "state A {\nstate B\n}\n[*] --> B\nA <-- C"                                                                                             => "a transition written <--, -up-> or -left-> to or from a composite laid out as a cluster",
    "state x\nstate A.x"                                                                                                                    => "a state x in two composite states in a state diagram",
    "state A.B\nstate A.B.C"                                                                                                                => "a plain state B made a composite state by a dotted name in a state diagram",
    "state A {\nstate B\n}\nstate A.B.C"                                                                                                    => "a plain state B made a composite state by a dotted name in a state diagram",
    "state O {\nstate A {\nP --> Q\n}\n}\nstate A.Y"                                                                                        => "a state A in two composite states in a state diagram",
    "state O {\nstate A.B\n}\nstate A.B.C"                                                                                                  => "a state A in two composite states in a state diagram",
    "state A {\nstate B"                                                                                                                    => "a composite state A that is never closed in a state diagram",
    "[*] --> A\n}"                                                                                                                          => "a } with no composite state open in a state diagram",
    "state c <<junction>>\n[*] --> c"                                                                                                       => "a stereotype <<junction>> on a state in a state diagram",
    "state c <<choice>> #red\n[*] --> c"                                                                                                    => "a colour or a line style on a pseudo-state in a state diagram",
    "state A #red;header:blue\n[*] --> A"                                                                                                   => "header: in a state's colour in a state diagram",
    "state A #red;shadowing:true\n[*] --> A"                                                                                                => "shadowing: in a state's colour in a state diagram",
    "state A #notacolour\n[*] --> A"                                                                                                        => "a state's colour notacolour in a state diagram",
    "state A #transparent\n[*] --> A"                                                                                                       => "a state's colour transparent in a state diagram",
    "state A #line:red-blue\n[*] --> A"                                                                                                     => "a state's line colour red-blue in a state diagram",
    "hide empty description\nstate A #red\n[*] --> A"                                                                                       => "a colour or a line style on a state under hide empty description",
    "state S #line:red {\nstate X\n}"                                                                                                       => "a composite's colour that begins with line: (1.2026.10: No such color) in a state diagram",
    "state S #text:red;line:blue {\nstate X\n}"                                                                                             => "a composite's colour that begins with text: (1.2026.10: No such color) in a state diagram",
    "[*] --> A\nA :"                                                                                                                        => "an empty description line in a state diagram",
    "[*] --> A\nA : **bold\\nstill**"                                                                                                       => "bold (**) left open across a line break in a state's description in a state diagram",
    "[*] --> A\nA : x | y"                                                                                                                  => "creole or an escape in a state's description",
    "state \"L\" as A.X\n[*] --> X"                                                                                                         => "a state name with a dot in a state diagram",
    "!pragma layout smetana\n[*] --> A"                                                                                                     => "!pragma layout smetana, a layout engine other than dot, in a state diagram",
    "!pragma ratio 2\n[*] --> A"                                                                                                            => "!pragma ratio 2, which the reference implementation's layout reads, in a state diagram",
    "!pragma kermor true\n[*] --> A"                                                                                                        => "!pragma kermor true, which the reference implementation's layout reads, in a state diagram",
    "!pragma svek_trace off\n[*] --> A"                                                                                                     => "!pragma svek_trace off, which the reference implementation's layout reads, in a state diagram",
    "[*] --> A\nA --> B : x <U+D800> y"                                                                                                     => "a surrogate code point in a transition's label in a state diagram",
    "[*] --> A\nstate Q : <U+DFFF>"                                                                                                         => "a surrogate code point in a state's description in a state diagram",
    "[*] --> A\nstate S {\nstate X\n}\nX --> Y\nZ x-up-> S"                                                                                 => "a transition written <--, -up-> or -left-> to or from a composite laid out as a cluster",
    "[*] --> A\nA x-[#red]-> B"                                                                                                             => "a styled transition with an x or o head",
    "[*] --> A\nA ..> B"                                                                                                                    => "a transition written ..> in a state diagram",
    "[*] --> A\nA -up-left-> B"                                                                                                             => "a transition written -up-left-> in a state diagram",
    "state R <<SDLReceive>>\n[*] --> R"                                                                                                     => "a stereotype <<SDLReceive>> on a state in a state diagram",
    "state S <<fork>> {\nstate X\n}\n[*] --> S"                                                                                             => "a stereotype <<fork>> on a composite state in a state diagram",
    "hide empty description\nstate R <<sdlreceive>>\n[*] --> R"                                                                             => "an <<sdlreceive>> state under hide empty description",
    "state S {\nstate X\nX --> S[H]\n}\n[*] --> S"                                                                                          => "a history S[H] written inside a composite state in a state diagram",
    "[*] --> A\nA --> X[H]"                                                                                                                 => "a history X[H] of a state that is not a composite state in a state diagram",
    "state c <<choice>> : text\n[*] --> c"                                                                                                  => "a description line on a pseudo-state in a state diagram",
    "state c <<choice>>\nc : text\n[*] --> c"                                                                                               => "a description line on a pseudo-state in a state diagram",
    "state r <<sdlreceive>>\nr : text\n[*] --> r"                                                                                           => "a description line on a <<sdlreceive>> state in a state diagram",
    "state A\nstate A <<choice>>\n[*] --> A"                                                                                                => "a state A declared again with or without a stereotype in a state diagram",
    "[*] --> A\nA --> B : x\\n\\ny"                                                                                                         => "an empty line in a transition's label",
    "[*] --> A\nA --> B : <1 two\\n< three"                                                                                                 => "a < or > at either end of a transition label's second or later line in a state diagram",
    "[*] --> [*]"                                                                                                                           => "a transition from [*] to [*] in a state diagram",
    "state S {\nstate X\n}\n[*] --> X\nnote right of S : n"                                                                                 => "a note on a composite state laid out as a cluster",
    "[*] --> A\nA --> B : lbl\nnote on link : n"                                                                                            => "a note on a transition with a label in a state diagram",
    "[*] --> A\nA --> B\nnote left on link : n"                                                                                             => "a note left on a transition in a state diagram",
    "note on link : n\n[*] --> A"                                                                                                           => "a note on link with no transition before it in a state diagram",
    "[*] --> A\nA --> B\nnote on link : n\nnote on link : m"                                                                                => "a second note on one transition in a state diagram",
    "note \"n\" as N\n[*] --> N"                                                                                                            => "a transition to or from a note",
    "[*] --> A\nnote left of Q : n"                                                                                                         => "a note on Q, which names no state",
    "[*] --> A\nnote right of A : **b**"                                                                                                    => "creole or an escape in a note in a state diagram",
    "[*] --> A\nnote right of A\nx\n\ny\nend note"                                                                                          => "an empty line in a note in a state diagram",
    "[*] --> A\nnote right of A\nx"                                                                                                         => "a multi-line note with no end note in a state diagram",
    "state A\nnote \"n\" as A\n[*] --> A"                                                                                                   => "a note A named as a state is in a state diagram",
    "[*] --> A\nnote right of A : a\tb"                                                                                                     => "a tab in a note in a state diagram",
    "[*] --> A\nnote right : n"                                                                                                             => "a note written note right : in a state diagram",
    "[*] --> A\nstate X {\n--\n}"                                                                                                           => "a concurrent region with nothing before the first separator in a state diagram",
    "[*] --> A\n--\nB --> C"                                                                                                                => "a concurrent region (--) outside a composite state in a state diagram",
    "[*] --> A\nstate X {\nP -> Q\n--\nR -> S\n||\nT -> U\n}"                                                                               => "concurrent regions written with both -- and || in a state diagram",
    "[*] --> A\nstate X {\nP -> Q\n--\n}"                                                                                                   => "an empty concurrent region",
    "[*] --> A\nstate X {\nP -> Q\n--\nQ -> R\n}"                                                                                           => "a transition across concurrent regions",
    "[*] --> A\nstate X {\nP -> Q\n--\nR -> S\n}\nstate C {\nstate K\n}\nA --> K"                                                           => "concurrent regions beside a composite state laid out as a cluster",
    "[*] --> A\nstate X {\nP -> Q\n--\nnote left of R : n\nR -> S\n}"                                                                       => "a note in a concurrent region in a state diagram",
    "[*] --> A : **bold**"                                                                                                                  => "creole or an escape in a transition's label in a state diagram",
    "[*] --> A : x\\ty"                                                                                                                     => "creole or an escape in a transition's label in a state diagram",
    "state e <<entryPoint>>\n[*] --> e"                                                                                                     => "a <<entryPoint>> outside a composite state in a state diagram",
    "[*] --> X\nstate X {\nP -> Q\n--\nstate e <<inputPin>>\nR -> S\n}"                                                                     => "a <<inputPin>> in a concurrent region in a state diagram",
    "state C {\nstate e <<entryPoint>>\nstate a\ne --> a\n}\nA --> C"                                                                       => "a transition to or from a composite state with entry or exit points or pins",
    "state C {\nstate e <<entryPoint>>\nstate x <<exitPoint>>\ne --> x\n}"                                                                  => "a transition between two entry or exit points or pins of one composite state",
    "state C {\nstate e <<entryPoint>>\nstate a\ne --> a\n}\nnote left of e : n"                                                            => "a note on an entry or exit point or pin",
    "state C {\nstate e <<entryPoint>>\nstate a\ne --> a\n}\ne : text"                                                                      => "a description line on a pseudo-state in a state diagram",
    "[*] --> A\nA -> B : #{"very long label with many words in it to stretch the arrow"}"                                                   => "a transition's label large enough to widen dot's separation",
    "frame F <<s>> {\nstate a\n}"                                                                                                           => "a frame written frame F <<s>> { in a state diagram",
    "frame F begin\nstate a\nend frame"                                                                                                     => "a frame written frame F begin in a state diagram",
    "frame F {\n}\n[*] --> A"                                                                                                               => "an empty frame",
    "frame F {\nstate a\n}\nF --> a"                                                                                                        => "a transition or a note on a frame",
    "frame F {\nstate a\n}\nnote right of F : n"                                                                                            => "a transition or a note on a frame",
    "frame F {\nstate a\n}\nF : text"                                                                                                       => "a description on a frame",
    "frame F {\nstate a"                                                                                                                    => "a frame F that is never closed in a state diagram",
    "frame A.B {\nstate a\n}"                                                                                                               => "a frame name with a dot in a state diagram",
    "state F\nframe F {\nstate a\n}"                                                                                                        => "a frame named as a state is in a state diagram",
    "frame \"Label <i>x</i>\" as F {\nstate a\n}"                                                                                           => "italic in a frame's title",
    "frame \"//x//\" as F {\nstate a\n}"                                                                                                    => "italic in a frame's title",
    "frame \"<i></i>Label\" as F {\nstate a\n}"                                                                                             => "an empty <i></i> in a state diagram's text",
    "mainframe <b></b>Label\n[*] --> A"                                                                                                     => "an empty <b></b> in a state diagram's text",
    "[*] --> A\njson J {\n\"a\":\"<i></i>v\"\n}"                                                                                            => "an empty <i></i> in a state diagram's text",
    "[*] --> A\nA : <i></i>Label"                                                                                                           => "an empty <i></i> in a state's description",
    "[*] --> A\njson J {\n\"a\": [\n}"                                                                                                      => "json data that does not parse in a state diagram",
    "[*] --> A\njson J {\n\"a\":\"b\""                                                                                                      => "a json entity with no closing } in a state diagram",
    "[*] --> A\njson \"J\" as K {\n\"a\":\"b\"\n}"                                                                                          => "a json entity written json \"J\" as K { in a state diagram",
    "[*] --> A\njson J {\n}"                                                                                                                => "json data that is not an object with a member",
    "[*] --> A\njson J {\n[\"a\"]\n}"                                                                                                       => "json data that is not an object with a member",
    "[*] --> A\njson J {\n\"a\":\"\"\n}"                                                                                                    => "an empty key or value in json data",
    "[*] --> A\njson J {\n\"a\":\"b\\nc\"\n}"                                                                                               => "a line break in json data",
    "state J\njson J {\n\"a\":\"b\"\n}"                                                                                                     => "a json entity named as a state is in a state diagram",
    "[*] --> A\nA --> B : x\nA --> B : x\nskinparam stateDiagramEdgeLabelStyle node"                                                        => "two node-style labels alike on one pair of states in a state diagram",
    "[*] --> A\nA -[node]-> B"                                                                                                              => "a node-style transition with no label in a state diagram",
    "mainframe M\nscale 2\n[*] --> A"                                                                                                       => "scale beside a mainframe in a state diagram",
    "mainframe M\nskinparam backgroundColor red\n[*] --> A"                                                                                 => "skinparam backgroundColor beside a mainframe in a state diagram",
    "mainframe M\nskinparam state {\nBackgroundColor red\n}\n[*] --> A"                                                                     => "skinparam state beside a mainframe",
    "skinparam ArrowColor red\n[*] --> A"                                                                                                   => "skinparam ArrowColor in a state diagram",
    "skinparam ranksep 20\nstate C {\n[*] --> X\n}\n[*] --> C"                                                                              => "skinparam ranksep beside a composite state laid out in its own run",
    "skinparam state {\nBackgroundColor red\n}\nframe F {\nstate a\n}\n[*] --> A"                                                           => "skinparam state beside a frame",
    "skinparam state {\nBackgroundColor red\n}\nstate c <<choice>>\n[*] --> c"                                                              => "skinparam state beside a choice",
    "skinparam state {\nBackgroundColor red\n}\nstate C {\nstate X\n}\nX --> Y\n[*] --> X"                                                  => "skinparam state beside a composite state laid out as a cluster",
    "skinparam state {\nFontName Hack\n}\n[*] --> A"                                                                                        => "skinparam stateFontName Hack, a face unmeasured",
    "skinparam state {\nFontStyle italic\n}\n[*] --> A"                                                                                     => "skinparam stateFontStyle italic",
    "state \"A\\nB\" as C {\nstate X\n}\n[*] --> C"                                                                                         => "a line break in a composite state's name",
    "<style>\narrow {\nLineColor red\n}\n</style>\n[*] --> A\nA -[node]-> B : x"                                                            => "a <style> beside a transition label drawn as a node in a state diagram",
    "<style>\nstate {\nLineColor red\n}\n</style>\nskinparam ranksep 20\n[*] --> A"                                                         => "a <style> beside a skinparam in a state diagram",
    "skinparam stateBackgroundColor<<s>> pink\nstate C <<s>> {\nstate X\n}\n[*] --> C"                                                      => "skinparam stateBackgroundColor<<s>> on a composite state",
    "<style>\n.s {\nstate {\nBackgroundColor red\n}\n}\n</style>\nstate C <<s>> #blue {\nstate X\n}\n[*] --> C"                             => "a <style> on a state with an inline colour or border in a state diagram",
    "<style>\n.s {\nstate {\nBackgroundColor Wheat\nbody {\nBackgroundColor red\n}\n}\n}\n</style>\nstate C <<s>> {\nstate X\n}\n[*] --> C" => "a <style> BackGroundColor on a state's body in a state diagram",
    "<style>\n.s {\nstate {\nLineThickness 2\n}\n}\n</style>\nstate C <<s>> {\nstate X\n}\n[*] --> C"                                       => "a <style> LineThickness on a composite state in a state diagram",
    "<style>\nstate {\nbody {\nBackgroundColor transparent\n}\n}\n</style>\nstate A\n[*] --> A"                                             => "a <style> BackGroundColor on a state's body in a state diagram",
  }.each do |body, construct|
    it "refuses #{body.lines.last.inspect} as #{construct}" do
      StateSpec.refusal(body).should eq(construct)
    end
  end
end

# The pragmas 1.2026.10 draws a state page the same with as without
# (`Pragma::GRAPH_DRAWN`, measured 2026-11-18; plan 1354 P1).
describe "the pragmas a state page draws (plan 1354 P1)" do
  {"layout dot", "teoz true", "svek_trace on", "useVerticalIf on", "horizontalLineBetweenDifferentPackageAllowed"}.each do |pragma|
    it "draws !pragma #{pragma}" do
      g = PlantUML::State.parse("@startuml\n!pragma #{pragma}\n[*] --> A\nA --> B\n@enduml\n")
      PlantUML::CLI.parse_refusal(g.diagram).should be_nil
    end
  end
end
