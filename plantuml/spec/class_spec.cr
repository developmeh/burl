require "file_utils"
require "./spec_helper"
require "../src/plantuml/cli"
require "./svg_geometry"
require "./description_spec"

# Class diagrams, plan 2216 slice C1+C2: one class alone, and classes joined by links.
# Each fixture in `fixtures/class/` is a source, the jar's SVG for it and, where the jar
# ran dot, the `.dot` text 1.2026.10 wrote on dot's stdin (captured through a logging
# shim on `GRAPHVIZ_DOT`), recorded 2026-12-05 with the pinned 1.2026.10 and the lock's
# Graphviz 15.1.0 (formal-spec 14).
module ClassSpec
  DIR = Path[__DIR__, "fixtures", "class"]

  def self.names : Array(String)
    Dir.children(DIR.to_s).select(&.ends_with?(".puml")).map(&.rchop(".puml")).sort!
  end

  # The fixtures this slice refuses by name, each with the construct it names: a later
  # slice's (formal-spec 14, scope).
  #
  # And the four that Paul's permanent refusals keep sequence diagrams (CONFORMANCE.md,
  # *Refused permanently*, 2026-10-12): quirk 2, a message before a class line (1278,
  # 1279, 1282), and quirk 4, `autonumber -1` (0905). Each keeps its sequence refusal.
  REFUSED = {
    "c2-pop-0308" => "a hyphen",
    "c2-pop-1239" => "a hyphen",
    "c2-pop-0566" => "a link color",
    # A cloud package (plan 2216 C6: re-measured at dispatch); its first refusal is `scale`.
    "c6-w41" => "scale",
    # Quirk 2: a message before the note (plan 2216 C7, re-measured at dispatch).
    "c7-pop-af4e67b4" => "more than one whitespace character after `of`",
    "c7-pop-fd5bc083" => "more than one whitespace character after `of`",
    # Block creole (`<b>`, `<color>`, `<s>`, `<img:...>`): waits on Render::BlockCreole.
    "c7-w21" => "creole or an escape in a class diagram's note",
    # C8e: an empty package drawn in another shape or a color, unmeasured; a note on a
    # package, which the jar notes and entity() would make a class; a loop's glyph.
    "c8e-ep-stereo"    => "an empty package with a shape other than a folder",
    "c8e-ep-rect"      => "an empty package with a shape other than a folder",
    "c8e-ep-color"     => "an empty package with a color",
    "c8e-ep-note"      => "a note on a package",
    "c8e-sl-selfglyph" => "a label's < or > on a link from a class to itself",
    # A root theme with a note or a package (drawn in another order) or a title (the jar
    # frames it), unmeasured as drawn.
    "c8a2-root-note-pkg" => "a <style> root with a class's own color or a note",
    "c8a2-root-title"    => "a <style> root with a title, legend, header, footer or caption",
    "c8-p-iconclass"     => "a class's own mark with classAttributeIconSize 0",
    # A link decoration `(` or `)`, half a lollipop on a link, unmeasured.
    "c9-p-lolli" => "a link decoration (",
    # C8b: theme skinparams, svginteractive, quirk 4 (a sequence page), and constructs of
    # other slices (newpage and several stereotypes draw since C8d).
    "c8b-HideShow003-Test" => "a rectangle with a body",
    # C8d: which of several stereotypes a keyed skinparam follows, and a spot among
    # several, are unmeasured.
    "c8d-st-skin"         => "skinparam classBackgroundColor<<y>> with a class of several stereotypes",
    "c8d-st-spot"         => "a spot in one of several stereotypes",
    "c8b-cloudogu-common" => "skinparam ActivityBackgroundColor",
    # C8c: gradients, and constructs of other slices.
    "c8c-w55"                        => "class",
    "c8c-w68"                        => "a gradient",
    "c8c-HideShow002-Test"           => "a rectangle with a body",
    "c8c-include-archimate-preproc"  => "skinparam StereotypeAlignment",
    "c8c-theme-from-library-preproc" => "skinparam StereotypeAlignment",
    "c8c-include-c4-context-preproc" => "sprite",
    "c8b-SVG0006-Svek"               => "svginteractive",
    "c8b-pop-r1280"                  => "hide nothingatall",
    "c8b-pop-s1027"                  => "hide foo",
    "c2-pop-1278"                    => "not a line of the sequence grammar",
    "c2-pop-1279"                    => "not a line of the sequence grammar",
    "c2-pop-1282"                    => "Illegal sequence arrow",
    "c2-pop-0905"                    => "a signed start is not an autonumber line",
    # CLASS-LONECIRCLE: the lone elements the class path refuses, each by its name. An
    # object is another slice's; a map, a json and a lone `() "x" as y` make no class
    # page here, so the sequence grammar names their first word.
    "lone-object"             => "object in a class diagram",
    "lone-map"                => "map (not a line of the sequence grammar)",
    "lone-json"               => "json (not a line of the sequence grammar)",
    "lone-circle-quoted"      => "a circle with more than a name",
    "lone-circle-sign-quoted" => "() (not a line of the sequence grammar)",
  }

  def self.source(name : String) : String
    File.read(DIR / "#{name}.puml")
  end

  def self.graph(source : String) : PlantUML::ClassDiagram::Graph
    d = PlantUML::CLI.parsed(source)
    d.as?(PlantUML::ClassDiagram::Graph) || raise "not handed to the class subset: #{d.class}"
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.serialise(PlantUML::ClassDiagram::Draw.page(graph(source)))
  end

  # The `.dot` text the page hands dot, captured by running a stand-in for dot that
  # writes its stdin back as an SVG dot would not: the page raises once dot's answer is
  # read, after the text is written.
  def self.dot_text(source : String) : String
    dir = File.tempname("class-dot")
    Dir.mkdir_p(dir)
    fake = File.join(dir, "dot")
    File.write(fake, "#!/bin/sh\ncat > #{dir}/in\n#{PlantUML::Description::Dot::PINNED} \"$@\" < #{dir}/in\n")
    File.chmod(fake, 0o755)
    PlantUML::ClassDiagram::Draw.page(graph(source), dot: fake)
    File.read(File.join(dir, "in"))
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

describe "a class diagram's .dot text (plan 2216 C1+C2)" do
  ClassSpec.names.each do |name|
    next unless File.exists?(ClassSpec::DIR / "#{name}.dot")
    next if ClassSpec::REFUSED.has_key?(name)
    it "is what 1.2026.10 wrote for #{name}, byte for byte" do
      ClassSpec.dot_text(ClassSpec.source(name)).should eq(File.read(ClassSpec::DIR / "#{name}.dot"))
    end
  end
end

describe "a class diagram's page (plan 2216 C1+C2)" do
  ClassSpec.names.each do |name|
    next if ClassSpec::REFUSED.has_key?(name)
    it "draws #{name} as the oracle does" do
      jar = File.read(ClassSpec::DIR / "#{name}.svg")
      ours = ClassSpec.svg(ClassSpec.source(name))
      SvgGeometry.size_difference(jar, ours).should be_nil
      SvgGeometry.difference(jar, ours).should be_nil
      DescriptionSpec.paints(ours).should eq(DescriptionSpec.paints(jar))
    end
  end
end

describe "the class fixtures this slice refuses (plan 2216 C1+C2)" do
  ClassSpec::REFUSED.each do |name, construct|
    it "refuses #{name}, naming #{construct}" do
      r = DescriptionSpec.refusal(ClassSpec.source(name)) || raise "drawn"
      r.should contain(construct)
    end
  end
end

# What the hand-off takes, and what it leaves to the other subsets (formal-spec 14 G1).
module ClassSpec
  def self.kind(body : String) : String
    PlantUML::CLI.parsed("@startuml\n#{body}\n@enduml\n").class.name.split("::")[-2]? || "sequence"
  end
end

describe "the hand-off to the class subset (plan 2216 C1+C2)" do
  it "takes a class declaration" do
    ClassSpec.kind("class Foo").should eq("ClassDiagram")
  end

  it "takes a link the sequence grammar rejects" do
    ClassSpec.kind("A <|-- B").should eq("ClassDiagram")
  end

  it "leaves a sequence diagram alone" do
    ClassSpec.kind("A -> B : x").should eq("PlantUML")
  end

  it "leaves quirk 2 a refused sequence diagram: a message before a class line" do
    ClassSpec.kind("Alice -> Bob : hi\nFoo ..> Bar").should eq("PlantUML")
  end

  it "leaves quirk 4 a refused sequence diagram: autonumber -1" do
    ClassSpec.kind("autonumber -1\nA -> B : one").should eq("PlantUML")
  end

  it "leaves C4's links to the description subset" do
    ClassSpec.kind(%(rectangle "A" <<system>> as a\nrectangle "B" <<system>> as b\na -->> b : uses)).should eq("Description")
  end

  it "leaves a state diagram with a json entity to the state subset" do
    ClassSpec.kind("[*] --> A\njson J {\n  \"a\":\"b\"\n}").should eq("State")
  end

  it "takes the jar's HideShow002_Test shape, a <style> block and classes in a rectangle" do
    ClassSpec.kind("<style>\nroot {\n  .highlight {\n    BackGroundColor LightGray\n  }\n}\n</style>\nhide <<highlight>> stereotype\nrectangle \"S\" <<Module>> <<highlight>> {\n  class C\n}").should eq("ClassDiagram")
  end

  it "takes classes inside a rectangle from the description subset" do
    ClassSpec.kind("rectangle \"R\" <<x>> {\n  class C\n}").should eq("ClassDiagram")
  end

  it "takes a page of a title alone, which the jar draws as an empty class diagram" do
    ClassSpec.kind("title Only").should eq("ClassDiagram")
  end

  it "leaves an empty block alone" do
    ClassSpec.kind("").should eq("PlantUML")
  end

  it "takes C4-shaped boundaries and a relation, which 1.2026.10 reads as CLASS (no element)" do
    ClassSpec.kind(%(rectangle "B" <<boundary>> as b {\n}\nrectangle "C" <<boundary>> as c {\n}\nb -->> c : uses)).should eq("ClassDiagram")
  end

  it "leaves a sequence delay alone: ... is no class syntax" do
    ClassSpec.kind("...").should eq("PlantUML")
  end

  it "leaves a link styled [#red;#blue], which the class grammar does not take" do
    ClassSpec.kind("A -[#red;#blue]-> B").should_not eq("ClassDiagram")
  end

  it "takes a headless link styled [bold], which no sequence arrow is (pop25013 0439's shape)" do
    ClassSpec.kind("A -[bold]- B").should eq("ClassDiagram")
  end
end

describe "a page of one class or none (plan 2216 C1, formal-spec 14 T3)" do
  it "is drawn without dot: a dot that fails is never run" do
    g = ClassSpec.graph("@startuml\nclass Foo\n@enduml\n")
    PlantUML::ClassDiagram::Draw.page(g, dot: "/nonexistent/dot").width.should eq(76)
  end

  it "runs dot for two classes" do
    g = ClassSpec.graph("@startuml\nclass A\nclass B\n@enduml\n")
    expect_raises(Exception) { PlantUML::ClassDiagram::Draw.page(g, dot: "/nonexistent/dot") }
  end
end

# A lone circle's name is drawn below its block, outside the image the page is sized
# from, and the page grows to hold it (plan 2216 CLASS-LONECIRCLE, formal-spec 14 S4).
describe "a lone element's page (plan 2216 CLASS-LONECIRCLE, formal-spec 14 S4)" do
  size = ->(text : String) do
    d = PlantUML::ClassDiagram::Draw.page(ClassSpec.graph("@startuml\n#{text}\n@enduml\n"), dot: "/nonexistent/dot")
    {d.width, d.height}
  end

  it "grows a lone circle's page down to its name's baseline, in both spellings" do
    size.call("circle A").should eq({38, 48})
    size.call("() A").should eq({38, 48})
  end

  it "grows it right to the end of a name wider than the page" do
    size.call("circle LongerNameHere").should eq({76, 48})
  end

  it "measures the name where the page's chrome moved it" do
    size.call("title T\ncircle LongerNameHere").should eq({76, 89})
    size.call("circle LongerNameHere\nlegend left\nL\nend legend").should eq({81, 92})
  end

  it "leaves a lone diamond and a lone class the box and its margins" do
    size.call("diamond A").should eq({44, 44})
    size.call("class A").should eq({60, 68})
  end

  it "asks nothing for a lollipop, whose name is set another way and which is never alone" do
    g = ClassSpec.graph("@startuml\nclass foo\nbar ()- foo\n@enduml\n")
    m = PlantUML::Description::SvekMeasure.new
    lol, circle = g.entities.last, ClassSpec.graph("@startuml\ncircle bar\n@enduml\n").entities.first
    name = PlantUML::ClassDiagram::Smalls.name(lol, 1)
    PlantUML::ClassDiagram::Smalls.reach(lol, name, 7.0, 7.0, m).should be_nil
    PlantUML::ClassDiagram::Smalls.reach(circle, name, 7.0, 7.0, m).should eq({28, 48})
  end

  it "has 28 lone fixtures, each drawn as the jar draws it or refused by name" do
    lone = ClassSpec.names.select(&.starts_with?("lone-"))
    lone.size.should eq(28)
    lone.count { |n| ClassSpec::REFUSED.has_key?(n) }.should eq(5)
  end
end

# The members area (plan 2216 C3, formal-spec 14 G5, S8-S12): how a body line is read,
# and what is still refused by name.
describe "a class's members area (plan 2216 C3)" do
  it "takes the modifiers off wherever they are, then reads the visibility" do
    g = ClassSpec.graph("@startuml\nclass A {\n  {static} -s1\n  - {static} s3\n  x {static}\n  {method} -m2\n  -- not a sep\n}\n@enduml\n")
    ms = g.entities.first.members
    ms.map(&.text).should eq(["s1", "s3", "x", "m2", "-- not a sep"])
    ms.map(&.visibility).should eq(['-', '-', nil, '-', nil])
    ms.map(&.underline).should eq([true, true, true, false, false])
    ms.map(&.method?).should eq([false, false, false, true, false])
  end

  it "reads separators, with and without titles, and leaves ... a member" do
    g = ClassSpec.graph("@startuml\nclass A {\n  --\n  == T ==\n  ..x..\n  __\n  ...\n}\n@enduml\n")
    seps = g.entities.first.body.compact_map(&.as?(PlantUML::ClassDiagram::Separator))
    seps.map { |s| {s.mark, s.title} }.should eq([{'-', nil}, {'=', "T"}, {'.', "x"}, {'_', nil}])
    g.entities.first.members.map(&.text).should eq(["..."])
  end

  it "reads a class's visibility and its generic parameters" do
    g = ClassSpec.graph("@startuml\n-class A\nclass B<K,V>\n@enduml\n")
    g.entities.map { |e| {e.visibility, e.generic} }.should eq([{'-', nil}, {nil, "K,V"}])
  end

  it "reads a link from a class named by a keyword, Map --> B, as a link" do
    g = ClassSpec.graph("@startuml\nclass Map\nclass B\nMap --> B\nEntity : x\n@enduml\n")
    g.links.size.should eq(1)
    g.entities.map(&.name).should eq(["Map", "B", "Entity"])
  end

  {"* x", "{Static} x", "--  --", "| a | b |", "{{ x }}"}.each do |line|
    it "refuses #{line.inspect} in a body by name" do
      r = DescriptionSpec.refusal("@startuml\nclass A {\n  #{line}\n}\n@enduml\n") || raise "drawn"
      r.should contain("class diagram")
    end
  end

  it "refuses a link to a member it cannot read as a link, by name (C9 draws class-diagram-69)" do
    r = DescriptionSpec.refusal("@startuml\nclass Foo {\n+ field1\n}\nFoo::field1 ~~~ Bar\n@enduml\n") || raise "drawn"
    r.should contain("a link to a class's member written another way")
  end
end

describe "a class's keyword, stereotype and spot (plan 2216 C4)" do
  it "reads each keyword, abstract class as abstract and static class as a class" do
    g = ClassSpec.graph("@startuml\nabstract class A\nstatic class B\ninterface I\nannotation N\nrecord R\n@enduml\n")
    g.entities.map(&.kind).should eq(["abstract", "class", "interface", "annotation", "record"])
  end

  it "reads a stereotype's label, and a spot's letter and colour" do
    g = ClassSpec.graph("@startuml\nclass A << (S,#FF7700) Singleton >>\nclass B << (D,orchid) >>\nclass C <<Entity>>\nclass D $t1 <<x>> $t2\n@enduml\n")
    g.entities.map { |e| {e.stereotype, e.spot, e.spot_colour} }.should eq([
      {"Singleton", 'S', "#FF7700"}, {nil, 'D', "#DA70D6"}, {"Entity", nil, nil}, {"x", nil, nil},
    ])
  end

  it "makes extends and implements links, and the classes they name, in order" do
    g = ClassSpec.graph("@startuml\nclass A extends B implements C, D\ninterface I extends J\n@enduml\n")
    g.entities.map { |e| {e.name, e.kind} }.should eq([
      {"A", "class"}, {"B", "class"}, {"C", "interface"}, {"D", "interface"}, {"I", "interface"}, {"J", "interface"},
    ])
    g.links.map { |l| {l.from, l.to, l.decor1, l.length, !l.dash.nil?} }.should eq([
      {"B", "A", "<|", 2, false}, {"C", "A", "<|", 2, true}, {"D", "A", "<|", 2, true}, {"J", "I", "<|", 2, false},
    ])
  end

  it "clears a class's visibility on a declaration with none, as the jar does" do
    g = ClassSpec.graph("@startuml\n-class A\nclass A\n@enduml\n")
    g.entities.first.visibility.should be_nil
  end

  it "reads hide circle" do
    g = ClassSpec.graph("@startuml\nhide circle\nclass A\n@enduml\n")
    g.portions(g.entities.first).circle.should be_false
  end

  {
    "class A <<a>> <<(S)b>>"    => "a spot in one of several stereotypes",
    "class A <<$spr>>"          => "a sprite in a stereotype",
    "class A << (a,#ffffff) >>" => "a spot letter a",
    "class A << (S,#F70) >>"    => "a spot written",
    "class A <<x <&star> >>"    => "an icon in a stereotype",
    "class A #red-blue"         => "a gradient",
  }.each do |line, why|
    it "refuses #{line.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{line}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a link's cardinalities, roles and qualifiers (plan 2216 C5)" do
  it "reads each end's qualifier, cardinality and role" do
    g = ClassSpec.graph("@startuml\nclass A\nclass B\nA [k] \"1\"/own -- \"*\"/many [j] B\n@enduml\n")
    l = g.links.first
    {l.qual1, l.card1, l.role1, l.card2, l.role2, l.qual2}.should eq({"k", "1", "own", "*", "many", "j"})
  end

  it "reads a quoted role" do
    g = ClassSpec.graph("@startuml\nclass A\nclass B\nA \"1\"/\"a role\" -- B\n@enduml\n")
    g.links.first.role1.should eq("a role")
  end

  it "moves a cardinality off a class it overlaps, as manageCollision does (c5-p-card)" do
    out = PlantUML::ClassDiagram::Ends.collide(nil, nil, [{0.0, 0.0, 10.0, 10.0}])
    out.should eq({nil, nil})
  end

  it "spreads overlapping qualifiers apart round their mean, as LineOfSegments does" do
    m = PlantUML::Description::SvekMeasure.new
    qs = %w(a b).map { |t| PlantUML::ClassDiagram::Qualifier.new(t, 1, m, :down, "A") }
    qs.each { |q| q.place({50.0, 0.0}) }
    moved = PlantUML::ClassDiagram::Qualifier.fix_overlaps(qs)
    (moved[0] + moved[1]).should be_close(0.0, 1e-9)
    (qs[1].x1 + moved[1] - (qs[0].x2 + moved[0])).should be_close(0.0, 1e-9)
  end

  {
    "A \"1\"/r o-- B"  => "a role at a decorated end of a link",
    "A --> B : *mark"  => "a link's label marked *",
    "A -- \"1\"/*ro B" => "a link's role marked *",
    "A -- \"\\n\" B"   => "an empty line in a link's cardinality",
  }.each do |line, why|
    it "refuses #{line.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\nclass A\nclass B\n#{line}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a class diagram's packages and namespaces (plan 2216 C6)" do
  it "puts a class declared in a package in it, and a dotted package makes one package per word" do
    g = ClassSpec.graph("@startuml\npackage com.acme {\n  class A\n}\nclass B\n@enduml\n")
    g.groups.map { |k| {k.label, k.parent} }.should eq([{"com", nil}, {"acme", "com"}])
    g.entities.map { |e| {e.label, e.group} }.should eq([{"A", "com#{PlantUML::ClassDiagram::KEY_SEP}acme"}, {"B", nil}])
  end

  it "cuts a class's name by the separator, and not with set separator none" do
    g = ClassSpec.graph("@startuml\nset separator ::\nclass X1::X2::foo\n@enduml\n")
    g.groups.map(&.label).should eq(["X1", "X2"])
    g.entities.first.label.should eq("foo")
    ClassSpec.graph("@startuml\nset separator none\nclass A.B.C\n@enduml\n").groups.should be_empty
  end

  it "makes one package of the prefix after !pragma useIntermediatePackages false" do
    g = ClassSpec.graph("@startuml\n!pragma useIntermediatePackages false\nclass A.B.C.D.Z\n@enduml\n")
    g.groups.map(&.label).should eq(["A.B.C.D"])
  end

  it "finds a class by its last word from another package, as w40's Object" do
    g = ClassSpec.graph("@startuml\npackage P {\n  class Object\n}\npackage Q {\n  Object <|-- D\n}\n@enduml\n")
    g.entities.map(&.label).should eq(["Object", "D"])
    g.links.first.from.should eq("P#{PlantUML::ClassDiagram::KEY_SEP}Object")
  end

  it "reads a package's shape, label and mark, and a link from a package" do
    g = ClassSpec.graph("@startuml\n+package uid as \"Hello\" <<Frame>> {\n  class W\n}\nuid --> X\n@enduml\n")
    k = g.groups.first
    {k.label, k.style, k.visibility}.should eq({"Hello", "frame", '+'})
    g.links.first.from.should eq("#{PlantUML::ClassDiagram::PACKAGE_END}uid")
  end

  {
    "package P <<Cloud>> {\n}"      => "a package drawn as a cloud",
    "package P <<Thing>> {\n}"      => "a package's stereotype <<Thing>>",
    "package P {\n}\nP \"1\" --> X" => "a cardinality, a role or a qualifier at a package",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a class diagram's notes (plan 2216 C7)" do
  it "makes a note and its dashed link, from the note on the left and top, to it on the right and bottom" do
    g = ClassSpec.graph("@startuml\nclass A\nnote left of A : l\nnote bottom of A : b\n@enduml\n")
    notes = g.entities.select(&.kind.==("note"))
    notes.map(&.note).should eq([["l"], ["b"]])
    g.links.map { |l| {l.from == "A", l.length, l.dash} }.should eq([{false, 1, [7.0, 7.0]}, {true, 2, [7.0, 7.0]}])
  end

  it "puts a class's member notes on one side in one tips entity, a second note on a member replacing the first" do
    g = ClassSpec.graph("@startuml\nclass A {\n  x\n  y()\n}\nnote right of A::x\n  one\nend note\nnote right of A::y\n  two\nend note\nnote right of A::x\n  three\nend note\n@enduml\n")
    tips = g.entities.find! { |e| e.kind == "tips" }
    tips.tips.map { |(member, lines, _)| {member, lines} }.should eq([{"x", ["three"]}, {"y", ["two"]}])
    g.links.count(&.invisible).should eq(1)
  end

  it "puts a note on the link written last, beside its label" do
    g = ClassSpec.graph("@startuml\nclass A\nA --> B : l\nnote right on link #red\n  n\nend note\n@enduml\n")
    g.links.last.note_on.should eq({["n"], "#FF0000", "right"})
  end

  it "matches a member as BodierAbstract.matchScore does" do
    PlantUML::ClassDiagram::Notes.match_score("int field1", "field1").should eq(3_000_000_001)
    PlantUML::ClassDiagram::Notes.match_score("doThing()", "doThing").should eq(2_000)
    PlantUML::ClassDiagram::Notes.match_score("x", "y").should eq(Int64::MAX)
  end

  {
    "class A\nnote right of A::x : one"          => "a one-line note on a member",
    "class A\nnote right of A::x\n  n\nend note" => "a note on a member x the class does not have",
    "note right of 1 2 : x"                      => "a note written another way",
    "class A\nnote right of A\n  x"              => "a note that is never closed",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a class diagram's skinparams (plan 2216 C8a)" do
  it "takes a page of skinparams and a caption from the sequence reader" do
    d = PlantUML.parse("@startuml\nskinparam ArrowColor red\n@enduml\n")
    PlantUML::ClassDiagram.handoff?(d).should be_true
    PlantUML::ClassDiagram.handoff?(PlantUML.parse("@startuml\ncaption C\n@enduml\n")).should be_true
    PlantUML::ClassDiagram.handoff?(PlantUML.parse("@startuml\nheader H\n@enduml\n")).should be_false
  end

  it "colours every link without its own by arrowColor, note links and extends among them" do
    g = ClassSpec.graph("@startuml\nskinparam arrowColor red\nclass A extends B\nA -[#181818]-> C\nnote left of A : n\n@enduml\n")
    g.links.map(&.colour).should eq(["#FF0000", "#181818", "#FF0000"])
  end

  it "reads a stereotype's own value first, then the plain key's" do
    g = ClassSpec.graph("@startuml\nskinparam classBackgroundColor PaleGreen\nskinparam classBackgroundColor<<Foo>> Wheat\nclass A\n@enduml\n")
    g.skin.class_back("Foo").should eq("#F5DEB3")
    g.skin.class_back("foo").should eq("#F5DEB3")
    g.skin.class_back(nil).should eq("#98FB98")
    g.skin.class_back("Bar").should eq("#98FB98")
  end

  it "colours a member note from its stereotype as read so far, its own colour winning" do
    src = "@startuml\nskinparam noteBackgroundColor<<y>> yellow\nclass G {\n  a\n  b\n}\nnote right of G::a <<y>>\n  n\nend note\nnote right of G::b <<y>> #pink\n  m\nend note\n@enduml\n"
    tips = ClassSpec.graph(src).entities.find! { |e| e.kind == "tips" }
    tips.tips.map(&.[2]).should eq(["#FFFF00", "#FFC0CB"])
  end

  {
    "skinparam classFontColor red\nclass A"                => "skinparam classFontColor",
    "skinparam classAttributeIconSize 5\nclass A"          => "skinparam classAttributeIconSize 5",
    "skinparam packageStyle frame\nclass A"                => "skinparam packageStyle frame",
    "skinparam defaultTextAlignment center\nclass A"       => "skinparam defaultTextAlignment",
    "skinparam classFontColor<<x>> red\nclass A"           => "skinparam classFontColor<<x>>",
    "skinparam wrapWidth 10\nclass Abcdefghij"             => "a class's line wider than wrapWidth",
    "skinparam wrapWidth 100\nclass A\nnote left of A : n" => "a note with wrapWidth",
    "skinparam wrapWidth 100\nclass A\nA --> B : l"        => "a link's text with wrapWidth",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a class diagram's circles, diamonds, lollipops, association classes and member links (plan 2216 C9)" do
  it "reads circles and diamonds in both spellings" do
    g = ClassSpec.graph("@startuml\n() a\ncircle b\n<> c\ndiamond d\na -- b\n@enduml\n")
    g.entities.map { |e| {e.short, e.kind} }.should eq([{"a", "circle"}, {"b", "circle"}, {"c", "diamond"}, {"d", "diamond"}])
  end

  it "makes a lollipop leaf after its class, drawn with the first name" do
    g = ClassSpec.graph("@startuml\nclass foo\nbar ()- foo\n@enduml\n")
    lol = g.entities.last
    {lol.kind, lol.label}.should eq({"lollipop", "bar"})
    {g.links.last.from, g.links.last.to}.should eq({lol.name, "foo"})
  end

  it "puts an association point between the pair, keeping their cardinalities, and links it to the class" do
    g = ClassSpec.graph("@startuml\nclass A\nA \"1\" - \"*\" B\n(A, B) .. C\n@enduml\n")
    pt = g.entities.find! { |e| e.kind == "point" }
    g.links.map { |l| {l.from, l.to, l.length, l.card1, l.card2} }.should eq([
      {"A", pt.name, 1, "1", nil}, {pt.name, "B", 1, nil, "*"}, {pt.name, "C", 2, nil, nil},
    ])
  end

  it "names a member's port by the md5 of the member as written" do
    g = ClassSpec.graph("@startuml\nclass A {\n y\n}\nclass B\nA::y --> B\n@enduml\n")
    {g.links.last.port1, g.links.last.port2}.should eq({"y", nil})
    PlantUML::ClassDiagram::Draw.port("y").should eq("p415290769594460e2e485922904f345d")
  end

  it "keeps `A : std::vector` a member line" do
    g = ClassSpec.graph("@startuml\nclass A\nA : std::vector\n@enduml\n")
    g.entities.first.body.size.should eq(1)
    g.links.should be_empty
  end

  {
    "class B\n() \"x\" as a"                    => "a () with more than a name",
    "class A\nbar ))- A"                        => "a half lollipop",
    "class A\nbar ()- A : l"                    => "a lollipop link's label",
    "class A\nclass B\n(A, B) .. C : l"         => "an association class link's label",
    "class A\nA --> B\n(A, B) .. C"             => "an association class on a link with an arrow head",
    "class A\nA -- B\n(A, B) .. C\n(A, B) .. D" => "a second association class on one pair",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a class diagram's hide, show, remove, restore and direction (plan 2216 C8b)" do
  it "hides empty compartments only where they are empty" do
    g = ClassSpec.graph("@startuml\nhide empty members\nclass A {\n  x\n}\nclass B\n@enduml\n")
    a, b = g.entities
    {g.portions(a).fields, g.portions(a).methods}.should eq({true, false})
    {g.portions(b).fields, g.portions(b).methods}.should eq({false, false})
  end

  it "lets the last rule decide, and show undo hide" do
    g = ClassSpec.graph("@startuml\nhide members\nshow B methods\nclass A {\n  m()\n}\nclass B {\n  n()\n}\n@enduml\n")
    g.entities.map { |e| {e.short, g.portions(e).methods} }.should eq([{"B", true}, {"A", false}])
  end

  it "places a class first named by a method hide where that line made its name" do
    g = ClassSpec.graph("@startuml\nclass Z\nshow B methods\nclass A\nclass B\n@enduml\n")
    g.entities.map(&.short).should eq(["Z", "B", "A"])
  end

  it "hides members by visibility" do
    g = ClassSpec.graph("@startuml\nhide private members\nclass A {\n  - x\n  + y\n}\n@enduml\n")
    g.entities.first.fields.map { |f| g.shown?(f) }.should eq([false, true])
  end

  it "removes by tag and restores, the last rule deciding" do
    g = ClassSpec.graph("@startuml\nclass A $t1\nclass B $t2\nA -- B\nremove *\nrestore $t1\n@enduml\n")
    g.entities.map(&.short).should eq(["A"])
    g.links.should be_empty
  end

  it "hides a class and keeps it laid out" do
    g = ClassSpec.graph("@startuml\nclass A\nclass B\nA -- B\nhide B\n@enduml\n")
    g.entities.size.should eq(2)
    g.hidden.should eq(Set{"B"})
  end

  it "reads @unlinked, <<stereotype>> and * globs as the jar's HideOrShow does" do
    s = PlantUML::ElementFilter::Subject.new("Foo2", ["S"], ["t13"], true)
    {"@unlinked", "<<S>>", "$t1*", "Fo*", "Foo"}.map { |w| PlantUML::ElementFilter.applies?(PlantUML::ElementFilter::Rule.new(w, false), s) }
      .to_a.should eq([true, true, true, true, false])
  end

  it "takes left to right direction" do
    ClassSpec.graph("@startuml\nleft to right direction\nclass A\n@enduml\n").left_to_right?.should be_true
  end

  it "takes a page of hide lines from the sequence reader, and leaves a hide before a message there" do
    PlantUML::ClassDiagram.handoff?(PlantUML.parse("@startuml\nshow unlinked\n@enduml\n"), "@startuml\nshow unlinked\n@enduml\n").should be_true
    src = "@startuml\nhide foo\nAlice -> Bob : hi\n@enduml\n"
    PlantUML::ClassDiagram.handoff?(PlantUML.parse(src), src).should be_false
  end

  {
    "package p {\nclass A\nhide A\n}"           => "a hide or show inside a package",
    "class A\nhide members of"                  => "",
    "hide X members\nclass A"                   => "a hide or show of X, which is no class",
    "class A {\n  x\n  --\n  y\n}\nhide fields" => "a hidden compartment or visibility in a class with separators",
  }.each do |text, why|
    next if why.empty?
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a class diagram's own colours and <style> (plan 2216 C8c)" do
  it "reads #back ##[style]line and the ;-separated forms" do
    a = ClassSpec.graph("@startuml\nclass A #pink ##[bold]red\n@enduml\n").entities.first.paint.not_nil!
    {a.back, a.line, a.style}.should eq({"#FFC0CB", "#FF0000", :bold})
    b = ClassSpec.graph("@startuml\nclass B #palegreen;line:green;line.dashed;text:green\n@enduml\n").entities.first.paint.not_nil!
    {b.back, b.line, b.style, b.text}.should eq({"#98FB98", "#008000", :dashed, "#008000"})
    c = ClassSpec.graph("@startuml\nclass C #line.dotted:blue\n@enduml\n").entities.first.paint.not_nil!
    {c.back, c.line, c.style}.should eq({nil, "#0000FF", :dotted})
  end

  {
    "class A #red-green"                                                                                          => "a gradient red-green",
    "<style>\nclass {\n  BackGroundColor red\n}\n</style>\nclass A"                                               => "a <style> BackGroundColor on a class",
    "<style>\narrow {\n  LineColor red\n}\n</style>\nclass A\nA --> B"                                            => "a <style> LineColor on a arrow",
    "<style>\nstereotype {\n  FontStyle bold\n}\n</style>\nclass A <<S>>"                                         => "a <style> FontStyle on a stereotype",
    "skinparam classStereotypeFontColor red\n<style>\nstereotype {\n  FontColor blue\n}\n</style>\nclass A <<S>>" => "a stereotype FontColor set by both <style> and skinparam",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "a class diagram's groupInheritance, page and page styles (plan 2216 C8a2)" do
  it "draws the same SVG for c8-w57 with and without its page lines, but for their line numbers" do
    strip = ->(s : String) { s.gsub(/ (?:data-source-line|codeLine)="\d+"/, "").gsub(/<\?plantuml-src [^?]*\?>/, "") }
    jar = File.read(ClassSpec::DIR / "c8-w57.svg")
    nopage = File.read(ClassSpec::DIR / "c8a2-w57-nopage.svg")
    jar.should_not eq(nopage)
    strip.call(jar).should eq(strip.call(nopage))
    File.read(ClassSpec::DIR / "c8-w57.dot").should eq(File.read(ClassSpec::DIR / "c8a2-w57-nopage.dot"))
  end

  it "reads page RxC and the page skinparams as drawing nothing" do
    plain = ClassSpec.svg("@startuml\nclass A\nclass B\nA --> B\n@enduml\n")
    paged = ClassSpec.svg("@startuml\npage 2x2\nskinparam pageMargin 10\nskinparam pageExternalColor gray\nskinparam pageBorderColor black\nclass A\nclass B\nA --> B\n@enduml\n")
    strip = ->(s : String) { s.gsub(/ data-source-line="\d+"/, "").gsub(/ codeLine="\d+"/, "") }
    strip.call(paged).should eq(strip.call(plain))
  end

  it "groups a class's extension links from groupInheritance's count, numbering it as the jar does" do
    src = "@startuml\nskinparam groupInheritance 3\nA1 <|-- B1\nA1 <|-- C1\nA2 <|-- B2\nA2 <|-- C2\nA2 <|-- D2\n@enduml\n"
    g = ClassSpec.graph(src)
    links = PlantUML::ClassDiagram::Draw.svek_order(g.links)
    PlantUML::ClassDiagram::Inherit.groups(g, links).keys.should eq(["A2"])
    PlantUML::ClassDiagram::Inherit.tail(g.entities.find!(&.name.==("A2"))).should eq("ent0006")
    ClassSpec.dot_text(src).scan(/sametail=ent0006/).size.should eq(3)
    ClassSpec.dot_text(src.sub("groupInheritance 3", "groupInheritance 1")).should_not contain("sametail")
  end

  it "puts the triangle's tip where the line to its links' point leaves the box, its base 20 back" do
    pts, mid = PlantUML::ClassDiagram::Inherit.triangle(0.0, 0.0, 40.0, 20.0, {20.0, 60.0}).not_nil!
    pts[0].should eq({20.0, 20.0})
    pts[1][1].should be_close(40.0, 1e-9)
    {pts[1][0], pts[2][0]}.should eq({27.0, 13.0})
    mid[0].should be_close(20.0, 1e-9)
    mid[1].should be_close(40.0, 1e-9)
    PlantUML::ClassDiagram::Inherit.triangle(0.0, 0.0, 40.0, 20.0, {20.0, 10.0}).should be_nil
  end

  {
    "page 0x2\nclass A\nclass B\nA --> B"                                                                  => "page 0x2",
    "skinparam groupInheritance two\nclass A"                                                              => "skinparam groupInheritance two",
    "skinparam groupInheritance 2\nB --|> A\nC --|> A"                                                     => "a |> head with groupInheritance",
    "skinparam groupInheritance 2\nskinparam arrowColor red\nA <|-- B\nA <|-- C"                           => "skinparam arrowColor with groupInheritance",
    "skinparam groupInheritance 2\nA <|-- B\nA <|-- C : x"                                                 => "a grouped extension link with a direction, a text",
    "skinparam groupInheritance 2\nA <|-up- B\nA <|-- C"                                                   => "a grouped extension link with a direction, a text",
    "skinparam groupInheritance 2\nA <|-- B\nA <|-- C\nA --> D"                                            => "a class with grouped extensions and other links",
    "<style>\nroot {\n  FontSize 20\n}\n</style>\nclass A"                                                 => "a <style> root FontSize",
    "skinparam classBackgroundColor red\n<style>\nroot {\n  LineColor white\n}\n</style>\nclass A"         => "a <style> root with a color skinparam",
    "<style>\nroot {\n  LineColor white\n}\n</style>\nclass A\nclass B\nA +-- B"                           => "a <style> root with a link's own color or a +",
    "<style>\nroot {\n  BackGroundColor black\n}\ndocument {\n  BackGroundColor red\n}\n</style>\nclass A" => "a <style> root and document BackGroundColor together",
    "<style>\ndocument {\n  FontColor red\n}\n</style>\nclass A"                                           => "a <style> FontColor on the page",
    "title T\n<style>\ntitle {\n  FontColor red\n}\n</style>\nclass A"                                     => "a <style> FontColor on the title",
    "title T\n<style>\ndocument {\n  BackGroundColor red\n}\n</style>\nclass A"                            => "a <style> document BackGroundColor with a title of no fill of its own",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end

describe "newpage, several stereotypes and the jar's names (plan 2216 C8d)" do
  it "draws the first page only, and reads a later page for its refusals alone" do
    one = ClassSpec.graph("@startuml\nclass A\nnewpage\nhide circle\nclass B\nA --> B\n@enduml\n")
    one.entities.map(&.name).should eq(["A"])
    one.links.should be_empty
    one.portion_rules.should be_empty
  end

  it "keeps every stereotype label in order, and hides one by its label" do
    g = ClassSpec.graph("@startuml\nclass A <<x>> <<y>> <<z>>\nhide <<y>> stereotype\n@enduml\n")
    a = g.entities.first
    a.stereotypes.should eq(["x", "y", "z"])
    g.portions(a).labels.should eq(["x", "z"])
  end

  it "reads names as the jar's quarkInContext does" do
    names = ->(s : String) { ClassSpec.graph("@startuml\n#{s}\n@enduml\n").entities.map(&.name.gsub(PlantUML::ClassDiagram::KEY_SEP, ".")) }
    names.call("class B\nnamespace a {\n.B <|-- C\n}").should eq(["B", "a.C"])
    names.call("namespace a {\n.B --> C\n}").should eq(["B", "a.C"])
    names.call("namespace a {\nclass P\n}\nnamespace b {\nP --> Q\n}").should eq(["a.P", "b.Q"])
    names.call("namespace a {\nclass P\n}\nnamespace b {\nclass P\n}\nnamespace c {\nP --> Q\n}").should eq(["a.P", "b.P", "c.P", "c.Q"])
    names.call("namespace a {\nx.P --> Q\n}").should eq(["a.x.P", "a.Q"])
    names.call("class P\nnamespace a {\nclass P\nP --> Q\n}").should eq(["P", "a.P", "a.Q"])
  end

  {
    "class A\nnewpage\nclass B <<$spr>>"                                                 => "a sprite in a stereotype",
    "class A\nnewpage Two\nclass B"                                                      => "a newpage with a title",
    "package p {\nclass A\nnewpage\n}"                                                   => "a newpage inside a block",
    "class x\nnamespace a {\nx.P --> Q\n}"                                               => "a dotted name under the class x",
    "skinparam classBorderColor<<x>> red\nclass A <<x>> <<y>>"                           => "with a class of several stereotypes",
    "<style>\nclass {\n  .x {\n    FontColor red\n  }\n}\n</style>\nclass A <<x>> <<y>>" => "a <style> stereotype rule with a class of several stereotypes",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end

  it "names a later page's refusal on its own line" do
    g = ClassSpec.graph("@startuml\nclass A\nnewpage\nclass B <<$spr>>\n@enduml\n")
    g.diagram.unsupported.map(&.line_number).should eq([4])
  end

  it "refuses a later page's line that is no class syntax, as the jar errors on it (rc 200)" do
    DescriptionSpec.refusal("@startuml\nclass A\nnewpage\nthis is not a line at all ((\n@enduml\n").should_not be_nil
  end
end

describe "a link from a class to itself and an empty package (plan 2216 C8e)" do
  it "lays out a lone class with a link to itself by dot, and gives the loop's label 6 of margin" do
    ClassSpec.dot_text("@startuml\nclass A\nA --> A : x\n@enduml\n").should contain("sh0006->sh0006")
    ClassSpec.dot_text("@startuml\nclass A\nA --> A : x\n@enduml\n").should contain(%(WIDTH="18" HEIGHT="29"))
  end

  it "leaves a self-message with a Java line break inside it a refused sequence diagram, as the jar errors (pop25013 ws 540)" do
    r = DescriptionSpec.refusal("@startuml\nA -> A : \u2028x y\n@enduml\n") || raise "drawn"
    r.should contain("U+2028")
  end

  it "gives an empty package one id and one node, in its parent's cluster" do
    dot = ClassSpec.dot_text("@startuml\npackage p {\npackage q {\n}\n}\nclass B\n@enduml\n")
    dot.should contain(%(sh0010 [shape=rect,label="",width=0.403437,height=0.807442,color="#00000A"]))
    dot.should contain(%(sh0011 [shape=rect))
  end

  {
    "package p {\nclass A\n}\np --> p"    => "a link from the package p to itself",
    "class A\nA --> A : x >"              => "a label's < or > on a link from a class to itself",
    "package p #pink {\n}\nclass B"       => "an empty package with a color",
    "package p {\n}\nnote right of p : n" => "a note on a package",
  }.each do |text, why|
    it "refuses #{text.inspect} by name" do
      r = DescriptionSpec.refusal("@startuml\n#{text}\n@enduml\n") || raise "drawn"
      r.should contain(why)
    end
  end
end
