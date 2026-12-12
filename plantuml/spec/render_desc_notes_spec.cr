require "./render_comp1a_spec"

# Notes on description elements, plan 2290 DESC-NOTES (formal-spec 12
# G12, S58, S59). Each fixture in `fixtures/description/note-*` is the
# jar's `.dot` through the shim and its SVG, recorded 2026-12-12 from
# 1.2026.10 (a00edda) with Graphviz 15.1.0. c01 to c04 are the census's
# component-diagram-05, -06 and -07 and use-case-diagram-12. The probes:
# n01 (the four sides under `left to right direction`), n02 (notes on a
# folder, whose link dot's path is moved for), n03 and n04 (a note
# written in a package and one outside it on its member), n05 (a
# floating note in the unlinked grid), n06 (a headed, labelled link to a
# note, drawn as its pointer), n07 (notes linked from either end), n08
# (bold, italic and `\n`), n09 (each form of target), n10 (the block
# forms and their ends), n11 (notes on an actor), n12 (upper case, a
# tight `:` and tabs), n13 (three notes on one element), n14 (a note
# on an element beside a floating one) and n15 (n06 with a label wider
# than the page, which is not drawn and so not counted in it).
module DescNotesSpec
  alias Notes = PlantUML::Description::Notes

  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "note-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort!
  end

  def self.parse(body : String) : PlantUML::Description::Graph
    PlantUML::Description.parse("@startuml\n#{body}\n@enduml\n")
  end

  # Each note's link as {from the note, length, dotted, headed}.
  def self.links(g : PlantUML::Description::Graph) : Array({Bool, Int32, Bool, Bool})
    g.links.map { |l| {g.entities.find!(&.alias.==(l.from)).shape == "note", l.length, l.dotted, l.head_to || l.head_from} }
  end

  # `Notes.tie` over `g`, each link's path of `points` points and each
  # entity sized as a note.
  def self.tie(g : PlantUML::Description::Graph, points : Int32) : Notes::Tied
    m = PlantUML::Description::SvekMeasure.new
    images = g.entities.map { |e| Notes.image(e.copy_with(shape: "note"), m) }
    at = g.entities.map_with_index { |_, i| {100.0 * i, 0.0} }
    Notes.tie(g, images, g.links.map { (0...points).map { |k| {k.to_f, k.to_f} } }, at)
  end

  # An outline as SVG path text, from the note's corner.
  def self.path(w : Float64, h : Float64, ptr : Notes::Pointer?) : String
    Notes.outline(w, h, ptr).map { |(c, (x, y))| c == 'A' ? "A#{x},#{y}" : "#{c}#{x},#{y}" }.join(' ')
  end

  # The refusals G12 names, each with a source that draws it.
  REFUSED = {
    "a note right of the element written last"                   => "[A]\nnote right : last",
    "a note on a link"                                           => "[A]\n[B]\nA --> B\nnote on link : n",
    "a note on the body P"                                       => "package P {\n[A]\n}\nnote right of P : n",
    "a note on a port"                                           => "component C {\nport p\n[A]\n}\nnote right of p : n",
    "a note on a note"                                           => "[A]\nnote \"n\" as N\nnote right of N : m",
    "a note on an undeclared B"                                  => "[A]\nnote right of B : n",
    "a tag on a note"                                            => "[A]\nnote right of A $t : n",
    "a stereotype on a note"                                     => "[A]\nnote right of A <<s>> : n",
    "a note color"                                               => "[A]\nnote right of A #red : n",
    "a [[link]] on a note"                                       => "[A]\nnote right of A [[http://x]] : n",
    "a note written with { }"                                    => "[A]\nnote right of A {\nn\n}",
    "a note written another way"                                 => "[A]\nnote \"n\" as N : more",
    "a \\l or \\r line break in a note"                          => "[A]\nnote right of A : a\\lb",
    "a \\n, \\l or \\r in a note's block"                        => "[A]\nnote right of A\na\\nb\nend note",
    "a note whose lines are indented unequally or end in blanks" => "[A]\nnote right of A\n  a\n    b\nend note",
    "an empty line in a note"                                    => "[A]\nnote right of A\na\n\nb\nend note",
    "a note with no text"                                        => "[A]\nnote right of A\nend note",
    "a note that is never closed"                                => "[A]\nnote right of A\nnever",
    "a note named A, as another element is"                      => "[A]\nnote \"n\" as A",
    "hide @unlinked beside a note"                               => "[A]\n[B]\nnote right of A : n\nhide @unlinked",
    "a note beside a frame"                                      => "frame F {\n[A]\n}\n[B]\nnote right of B : n",
  }
end

describe "notes on description elements (12 G12, S58, S59)" do
  it "has the fixtures it was measured on" do
    DescNotesSpec.names.size.should eq(19)
  end

  DescNotesSpec.names.each do |name|
    it "hands #{name} to the description path, which draws it" do
      source = File.read(Comp1aSpec::DIR / "#{name}.puml")
      body = source.sub("@startuml\n", "").sub(/@enduml\n?\z/, "")
      {Comp1aSpec.refusal(body), PlantUML::CLI.parsed(source).class}.should eq({nil, PlantUML::Description::Graph})
    end

    it "writes #{name}'s .dot as the jar did, byte for byte" do
      Comp1aSpec.dot_text(Comp1aSpec.graph(name)).should eq(File.read(Comp1aSpec::DIR / "#{name}.dot"))
    end

    it "draws #{name} as the oracle does" do
      jar = File.read(Comp1aSpec::DIR / "#{name}.svg")
      ours = Comp1aSpec.svg(Comp1aSpec.graph(name))
      SvgGeometry.difference(jar, ours).should be_nil
      SvgGeometry.size_difference(jar, ours).should be_nil
      Comp1aSpec.paints(ours).should eq(Comp1aSpec.paints(jar))
    end
  end

  it "reads a note on an element as a note and its dashed link, by its side" do
    g = DescNotesSpec.parse("[A]\nnote left of A : l\nnote right of A : r\nnote top of A : t\nnote bottom of A : b")
    DescNotesSpec.links(g).should eq([{true, 1, true, false}, {false, 1, true, false}, {true, 2, true, false}, {false, 2, true, false}])
  end

  it "turns a note's side under a left to right direction written above it" do
    g = DescNotesSpec.parse("[A]\nnote left of A : l\nleft to right direction\nnote left of A : l\nnote right of A : r\nnote top of A : t\nnote bottom of A : b")
    DescNotesSpec.links(g).should eq([{true, 1, true, false}, {true, 2, true, false}, {false, 2, true, false}, {true, 1, true, false}, {false, 1, true, false}])
  end

  it "puts a note in the body open at its line" do
    g = DescNotesSpec.parse("package P {\n[A]\nnote right of A : in\nnote \"free\" as N\n}\nnote left of A : out")
    g.entities.select(&.shape.==("note")).map(&.group).should eq(["P", "P", nil])
  end

  it "cuts a one-line note at each line break and a block at each line, trimmed" do
    g = DescNotesSpec.parse("[A]\nnote right of A : one\\ntwo\nnote left of A\n  three\n  four\nendnote\nnote \"five\\nsix\" as N\nnote as M\n seven\nEND NOTE")
    g.entities.select(&.shape.==("note")).map(&.label).should eq(["one\ntwo", "three\nfour", "five\nsix", "seven"])
  end

  it "names a floating note by its alias, which a link takes as any element's" do
    g = DescNotesSpec.parse("[A]\nnote \"n\" as N\nA --> N : x")
    {g.entities.map { |e| {e.alias, e.shape} }, g.links.map { |l| {l.from, l.to, l.label, l.head_to} }}.should eq({[{"A", "component"}, {"N", "note"}], [{"A", "N", "x", true}]})
  end

  it "reads a target in brackets, parentheses, colons or quotes as what they hold" do
    %w([A] (A) :A: "A").map { |t| PlantUML::Description::Parser.note_target(t) }.should eq(%w(A A A A))
  end

  it "reads a target after () as its name, quoted or not" do
    ["() A", "() \"A b\""].map { |t| PlantUML::Description::Parser.note_target(t) }.should eq(["A", "A b"])
  end

  it "sets a note's lines at 13, 6 in from its left" do
    g = DescNotesSpec.parse("[C]\nnote top of C : A top note")
    image = DescNotesSpec::Notes.image(g.entities[1], PlantUML::Description::SvekMeasure.new)
    image.runs(0.0, 0.0).map { |t| {t.x, t.size, t.text} }.should eq([{6.0, 13.0, "A top note"}])
  end

  it "sizes a note by its lines in margins of 6, 15, 5 and 5" do
    g = DescNotesSpec.parse("[C]\nnote top of C : A top note\nnote left of C : one\\ntwo")
    m = PlantUML::Description::SvekMeasure.new
    one, two = g.entities.select(&.shape.==("note")).map { |e| DescNotesSpec::Notes.image(e, m) }
    [one.block, one.width, one.height, two.height].map(&.round(3)).should eq([63.544, 84.544, 27.706, 45.412])
  end

  it "takes a pointer's base from the path's end nearer the note, and its side from the base" do
    # A note 80 by 28 at 100, 100, and a path to it from each side.
    paths = [
      [{60.0, 110.0}, {70.0, 111.0}, {90.0, 112.0}, {100.0, 113.0}],
      [{180.0, 113.0}, {190.0, 112.0}, {200.0, 111.0}, {220.0, 110.0}],
      [{140.0, 40.0}, {140.0, 60.0}, {141.0, 80.0}, {142.0, 100.0}],
      [{142.0, 128.0}, {141.0, 150.0}, {140.0, 170.0}, {140.0, 190.0}],
    ]
    paths.map { |ps| DescNotesSpec::Notes.pointer(ps, {100.0, 100.0}, 80.0, 28.0) }.map { |p| {p.side, p.base, p.tip} }.should eq([
      {:left, {0.0, 13.0}, {-40.0, 10.0}},
      {:right, {80.0, 13.0}, {120.0, 10.0}},
      {:up, {42.0, 0.0}, {40.0, -60.0}},
      {:down, {42.0, 28.0}, {40.0, 90.0}},
    ])
  end

  it "breaks a tie between sides left, right, up, then down" do
    # A note 20 by 20: a base on each corner, and one at its center.
    bases = [{0.0, 0.0}, {20.0, 0.0}, {20.0, 20.0}, {0.0, 20.0}, {10.0, 10.0}]
    sides = bases.map { |b| DescNotesSpec::Notes.pointer([b, {b[0] + 40, b[1] + 50}], {0.0, 0.0}, 20.0, 20.0).side }
    # And at the center of one 100 by 20, as near its top as its bottom.
    sides << DescNotesSpec::Notes.pointer([{50.0, 10.0}, {90.0, 60.0}], {0.0, 0.0}, 100.0, 20.0).side
    sides.should eq([:left, :right, :right, :left, :left, :up])
  end

  it "writes a note's outline with no pointer as a folded box" do
    DescNotesSpec.path(80.0, 28.0, nil).should eq("M0.0,0.0 L0.0,28.0 L80.0,28.0 L80.0,10.0 L70.0,0.0 L0.0,0.0")
  end

  it "cuts a pointer 8 wide into its side, with an arc of radius 0 at three corners" do
    ptrs = [
      DescNotesSpec::Notes::Pointer.new(:left, {0.0, 13.0}, {-40.0, 10.0}),
      DescNotesSpec::Notes::Pointer.new(:right, {80.0, 15.0}, {120.0, 10.0}),
      DescNotesSpec::Notes::Pointer.new(:up, {42.0, 0.0}, {40.0, -60.0}),
      DescNotesSpec::Notes::Pointer.new(:down, {42.0, 28.0}, {40.0, 90.0}),
    ]
    ptrs.map { |ptr| DescNotesSpec.path(80.0, 28.0, ptr) }.should eq([
      "M0.0,0.0 L0.0,9.0 L-40.0,10.0 L0.0,17.0 L0.0,28.0 A0.0,28.0 L80.0,28.0 A80.0,28.0 L80.0,10.0 L70.0,0.0 L0.0,0.0 A0.0,0.0",
      "M0.0,0.0 L0.0,28.0 A0.0,28.0 L80.0,28.0 A80.0,28.0 L80.0,19.0 L120.0,10.0 L80.0,11.0 L80.0,10.0 L70.0,0.0 L0.0,0.0 A0.0,0.0",
      "M0.0,0.0 L0.0,28.0 A0.0,28.0 L80.0,28.0 A80.0,28.0 L80.0,10.0 L70.0,0.0 L46.0,0.0 L40.0,-60.0 L38.0,0.0 L0.0,0.0 A0.0,0.0",
      "M0.0,0.0 L0.0,28.0 A0.0,28.0 L38.0,28.0 L40.0,90.0 L46.0,28.0 L80.0,28.0 A80.0,28.0 L80.0,10.0 L70.0,0.0 L0.0,0.0 A0.0,0.0",
    ])
  end

  it "holds a pointer's cut inside its side, clear of the fold" do
    # Where the cut starts on a note 80 by 28, for a base at each end of
    # each side: left from 0 to h-8, right from the fold's 10 to h-8, up
    # from 0 to w-10, down from 0 to w.
    cut = ->(side : Symbol, base : {Float64, Float64}, k : Int32) do
      DescNotesSpec::Notes.outline(80.0, 28.0, DescNotesSpec::Notes::Pointer.new(side, base, {0.0, 0.0}))[k][1]
    end
    [
      cut.call(:left, {0.0, 1.0}, 1), cut.call(:left, {0.0, 27.0}, 1),
      cut.call(:right, {80.0, 13.0}, 7), cut.call(:right, {80.0, 27.0}, 7),
      cut.call(:up, {1.0, 0.0}, 9), cut.call(:up, {79.0, 0.0}, 9),
      cut.call(:down, {1.0, 28.0}, 3), cut.call(:down, {99.0, 28.0}, 3),
    ].should eq([{0.0, 0.0}, {0.0, 20.0}, {80.0, 10.0}, {80.0, 20.0}, {0.0, 0.0}, {70.0, 0.0}, {0.0, 28.0}, {80.0, 28.0}])
  end

  it "counts a pointer's tip in a note's extent" do
    g = DescNotesSpec.parse("[C]\nnote top of C : A top note")
    image = DescNotesSpec::Notes.image(g.entities[1], PlantUML::Description::SvekMeasure.new)
    ptr = DescNotesSpec::Notes::Pointer.new(:left, {0.0, 13.0}, {-40.0, 60.0})
    DescNotesSpec::Notes.extent(image, 10.0, 20.0, ptr).to_a.map(&.round(3)).should eq([-30.0, 20.0, 94.544, 80.0])
  end

  it "ties a note to its only link, and to none when it has two, none, or one to a note" do
    g = DescNotesSpec.parse("[A]\n[B]\nnote right of A : one\nnote \"two\" as N\nA .. N\nN .. B\nnote \"free\" as F\nnote \"m\" as M\nnote \"o\" as O\nM .. O")
    tied = DescNotesSpec.tie(g, 4)
    {tied.pointers.keys, tied.skipped.to_a}.should eq({[2], [0]})
  end

  it "leaves a link dot bends a link" do
    g = DescNotesSpec.parse("[A]\nnote right of A : one")
    {DescNotesSpec.tie(g, 4).pointers.keys, DescNotesSpec.tie(g, 7).pointers.keys}.should eq({[1], [] of Int32})
  end

  it "leaves a hidden link a link" do
    g = DescNotesSpec.parse("[A]\nnote right of A : one")
    g.links[0] = g.links[0].copy_with(hidden: true)
    DescNotesSpec.tie(g, 4).pointers.should be_empty
  end

  it "strokes a note's fold at 0.5 with a pointer and at 1 without" do
    widths = ->(name : String) do
      Comp1aSpec.paints(Comp1aSpec.svg(Comp1aSpec.graph(name))).select(&.includes?("f=#feffdd")).map { |p| p[/sw=(\S+)/, 1] }
    end
    # c02's note has its pointer; c04's N2 has two links, after two with one.
    {widths.call("note-c02"), widths.call("note-c04")}.should eq({["0.5", "0.5"], ["0.5", "0.5", "0.5", "0.5", "0.5", "1"]})
  end

  it "draws neither the pointer's link, its head nor its label (n06)" do
    svg = Comp1aSpec.svg(Comp1aSpec.graph("note-n06"))
    SvgGeometry.elements(svg).map(&.name).tally.should eq({"rect" => 4, "text" => 2, "path" => 2})
  end

  it "counts neither the pointer's link nor its label in the page (n15)" do
    Comp1aSpec.svg(Comp1aSpec.graph("note-n15"))[/viewBox="([^"]*)"/, 1].should eq("0 0 69 177")
  end

  DescNotesSpec::REFUSED.each do |name, body|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain("#{name} in a description diagram")
    end
  end

  it "refuses an <img> in a note by name" do
    Comp1aSpec.refusal("[A]\nnote right of A : <img:http://x/y.png>").to_s.should contain("not laid out yet: an <img> in a note")
  end

  it "refuses a table in a note by name" do
    Comp1aSpec.refusal("[A]\nnote right of A\n|= a |= b |\nend note").to_s.should contain("not laid out yet: a table in a note")
  end

  {"a C4 sprite" => "<$s>", "an OpenIconic icon" => "an <&star>", "creole or an escape" => "a <color:red>b</color>", "creole strike-through, a heading or a separator" => "a --b-- c"}.each do |what, text|
    it "leaves #{what} in a note to its own refusal, which names the note" do
      Comp1aSpec.refusal("[A]\nnote right of A : #{text}").to_s.should contain("not laid out yet: #{what} in a note")
    end
  end

  it "refuses a note read before C4's first element where it was read, as it was" do
    Comp1aSpec.refusal("[A]\nnote right of A : n\nstack S <<x>>\nrectangle \"B\" <<system>> as b").to_s.should eq("ERROR\n2\nburl does not draw this yet: note in a description diagram\n")
  end

  it "keeps the old name for every note form beside C4's elements" do
    Comp1aSpec.refusal("rectangle \"A\" <<system>> as a\nnote right of a #red : n").to_s.should eq("ERROR\n2\nburl does not draw this yet: note in a description diagram\n")
  end

  it "reads any other line that starts with note as it was" do
    Comp1aSpec.refusal("[A]\nnote over A : n").to_s.should contain("burl does not draw this yet: note in a description diagram")
  end

  it "hands nothing over at a note written first, as before" do
    Comp1aSpec.refusal("note \"n\" as N\n[A]").to_s.should contain("not sequence-diagram syntax: note")
  end

  it "hands nothing over at a note top of a sequence participant, as before" do
    Comp1aSpec.refusal("database D\ndatabase E\nD --> E\nnote top of D : n").to_s.should contain("not sequence-diagram syntax: note")
  end
end
