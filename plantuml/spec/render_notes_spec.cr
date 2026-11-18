require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# Plan 318 slice 4: notes, checked against the oracle's own SVG (PlantUML
# 1.2026.3 / 208af3a, recorded 2026-10-05 with its `<?plantuml ...?>`
# instructions cut, as slice 1's fixtures are).
module RenderNotesSpec
  def self.render(body : String) : String
    d = PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n")
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d))
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", name])
  end

  # An example drawn against the picture oracle's own SVG for the target
  # (`fixtures/render/oracle/<name>.svg`, beside the `.puml` it was drawn
  # from), compared by geometry, through `OracleExpected.check`. The five
  # that use it were 1.2026.3 drawings compared byte for byte until
  # 1.2026.10 drew them differently (plan 1354, M1c). The top-level
  # `<name>.svg` of the same name keeps those 1.2026.3 bytes, which the
  # shard still writes; only display_list_spec reads it now.
  def self.oracle(name : String) : Nil
    path = Path[__DIR__, "fixtures", "render", "oracle", "#{name}.svg"]
    OracleExpected.check("render/oracle/#{name}.svg") do
      d = PlantUML.parse(File.read(path.parent / "#{name}.puml"))
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(d))
      recorded = OracleExpected.read(path)
      (SvgGeometry.size_difference(recorded, svg) || SvgGeometry.difference(recorded, svg)).should be_nil
    end
  end

  # The drawing as one element per line, so two SVGs can be compared a
  # shape at a time.
  def self.shapes(svg : String) : Array(String)
    svg.gsub("><", ">\n<").lines
  end

  # A head or its name: the lines slice 1 draws for a column.
  def self.head?(line : String) : Bool
    line.includes?(%(fill="#E2E2F0")) || line.includes?(%(font-size="14"))
  end
end

describe "slice 4's notes, against the oracle's SVG" do
  # T26's shape: one folded note left of the first column, which hangs
  # past the canvas's left edge and so moves it (A17).
  it "draws `note left of A` byte for byte as 1.2026.3 did (notes-left-of.svg)" do
    RenderProvenanceSpec.beside("notes-left-of.svg", RenderNotesSpec.render("A -> B : x\nnote left of A : n")).should eq(RenderNotesSpec.fixture("notes-left-of.svg"))
  end

  # Every shape and every participant placement in one diagram: right of
  # B, an `hnote` hexagon over A, an `rnote` rect over C, a folded note
  # over A and C stretched to their heads with its text where the
  # preferred box would put it, and a `\n` drawn as two lines.
  #
  # **Compared shape by shape, heads apart.** The third column's head x
  # is drawn 89.6069 here and 89.607 by the oracle: slice 1's column
  # arithmetic, within ruling G's three decimals, and not a note. Every
  # other line is compared exactly, and the head lines are still counted.
  it "draws every note shape and placement as the oracle did (notes-every-shape.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> B : x\nnote right of B : nr\n" \
           "hnote over A : nh\nrnote over C : rr\nnote over A, C : spans\nnote over B : two\\nlines"
    ours = RenderNotesSpec.shapes(RenderProvenanceSpec.beside("notes-every-shape.svg", RenderNotesSpec.render(body)))
    theirs = RenderNotesSpec.shapes(RenderNotesSpec.fixture("notes-every-shape.svg"))
    ours.count { |l| RenderNotesSpec.head?(l) }.should eq(theirs.count { |l| RenderNotesSpec.head?(l) })
    ours.reject { |l| RenderNotesSpec.head?(l) }.should eq(theirs.reject { |l| RenderNotesSpec.head?(l) })
  end

  # 05 T96, T112 (h23's `Note#body_lines`): `note over A :` and a block of
  # one blank line draw an empty box as tall as its padding; a block of
  # two blank lines draws each as a no-break space a space wide; a block
  # with no body lines draws nothing and takes no room. Recorded
  # 2026-10-05 off 1.2026.3; 1.2026.8 draws the same geometry.
  it "draws an empty note byte for byte as 1.2026.3 did (notes-empty.svg)" do
    RenderProvenanceSpec.beside("notes-empty.svg", RenderNotesSpec.render("A -> B : x\nnote over A :\nA -> B : y")).should eq(RenderNotesSpec.fixture("notes-empty.svg"))
    RenderProvenanceSpec.beside("notes-empty.svg", RenderNotesSpec.render("A -> B : x\nnote over A\n\nend note\nA -> B : y")).should eq(RenderNotesSpec.fixture("notes-empty.svg"))
  end

  it "draws a note of blank lines byte for byte as 1.2026.3 did (notes-blank-lines.svg)" do
    RenderProvenanceSpec.beside("notes-blank-lines.svg", RenderNotesSpec.render("A -> B : x\nnote over A\n\n\nend note\nA -> B : y")).should eq(RenderNotesSpec.fixture("notes-blank-lines.svg"))
  end

  it "draws nothing for a block note with no body lines" do
    RenderNotesSpec.render("A -> B : x\nnote over A\nend note\nA -> B : y").should eq(RenderNotesSpec.render("A -> B : x\nA -> B : y"))
  end

  # A13: a `note left` or `note right` with no participant is written
  # against the message just before it, and joins its row (T33, T35).
  # Recorded 2026-10-05 off 1.2026.3; 1.2026.8 draws the same.
  it "draws a note right of a message byte for byte as 1.2026.3 did (notes-attached-right.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> B : x\nnote right : n"
    RenderProvenanceSpec.beside("notes-attached-right.svg", RenderNotesSpec.render(body)).should eq(RenderNotesSpec.fixture("notes-attached-right.svg"))
  end

  it "makes the row as tall as a note on the message, the arrow kept (notes-attached-tall.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> B : y\nnote left : n\\ntwo\\nthree"
    RenderProvenanceSpec.beside("notes-attached-tall.svg", RenderNotesSpec.render(body)).should eq(RenderNotesSpec.fixture("notes-attached-tall.svg"))
  end

  it "lets a note on a message overhang the last column, and the next message follow the row (notes-attached-overhang.svg)" do
    body = "participant A\nparticipant B\nparticipant C\nA -> C : x\nnote right : n\nB -> C : y"
    RenderProvenanceSpec.beside("notes-attached-overhang.svg", RenderNotesSpec.render(body)).should eq(RenderNotesSpec.fixture("notes-attached-overhang.svg"))
  end

  # With nothing before it the oracle draws nothing (05 D21, T46).
  # `&` and `/` notes (§8.14, T79): in the previous tile's row, on its
  # contact line, a note's contact half its height (alike under 1.2026.3
  # and 1.2026.8, measured 2026-10-05). In a top-level row 1.2026.10 also
  # pushes a `&` note clear of the members before it, so overlapping notes
  # are drawn apart (upstream 2c679666; `render_amp_notes_spec.cr`).
  it "puts a `&` note in the row of the note before it (notes-parallel-pair.svg)" do
    RenderProvenanceSpec.beside("notes-parallel-pair.svg", RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\nA -> B : m\nnote over A : a\n& note over C : b")).should eq(RenderNotesSpec.fixture("notes-parallel-pair.svg"))
  end

  it "aligns a `&` row of notes on their contacts, half their heights (notes-parallel-contact.svg)" do
    RenderNotesSpec.oracle("notes-parallel-contact")
  end

  it "pushes two overlapping `&` notes apart (notes-parallel-overlap.svg)" do
    RenderNotesSpec.oracle("notes-parallel-overlap")
  end

  it "joins a `&` note to the tile just before it only (notes-parallel-previous-only.svg)" do
    RenderNotesSpec.oracle("notes-parallel-previous-only")
  end

  it "puts a `&` message in a note's row on the larger contact (notes-parallel-message.svg)" do
    RenderProvenanceSpec.beside("notes-parallel-message.svg", RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : a\n& C -> D : m\\nm2")).should eq(RenderNotesSpec.fixture("notes-parallel-message.svg"))
  end

  it "adds a `&` note to a row of two `&` messages (notes-parallel-three.svg)" do
    RenderProvenanceSpec.beside("notes-parallel-three.svg", RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\nA -> B : m\n& C -> D : k\n& note over A : n")).should eq(RenderNotesSpec.fixture("notes-parallel-three.svg"))
  end

  # A `/` note after a note of its height drew exactly as a `&` one under
  # 1.2026.8. 1.2026.10 adds the `/` warning's banner above it, so that
  # source is held to the jar's own drawing instead
  # (`render_amp_notes_spec.cr`, amp-slash-after-note).
  it "draws a `&` note with nothing before it as any note" do
    RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\n& note over A : first").should eq(RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : first"))
  end

  # `/` (burl-ff's N1, N2, 2026-10-05): merged with the note just before
  # it, if it is one (`SequenceDiagram.addNote`), into one top-aligned
  # tile whose members are pushed clear of each other (`NotesTile`);
  # after anything else, an ordinary note. Alike under both versions.
  it "draws a `/` note after a message as an ordinary note (notes-slash-msg.svg)" do
    RenderNotesSpec.oracle("notes-slash-msg")
  end

  it "draws `/` notes from one top, the tile as tall as the tallest (notes-slash-top.svg)" do
    RenderNotesSpec.oracle("notes-slash-top")
  end

  it "pushes a `/` note clear of the one it merges with (notes-slash-push.svg)" do
    RenderProvenanceSpec.beside("notes-slash-push.svg", RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\nnote over D : a much wider over note\n/ note over B, C : two")).should eq(RenderNotesSpec.fixture("notes-slash-push.svg"))
  end

  # A `/` after a `&` row merges with the row's last note, and the pair
  # is the next row: the merged `Notes` is never parallel. Measured
  # 2026-10-05 against both versions, to 3 decimals.
  it "takes a `&` row's last note into the `/` row after it" do
    pulled = RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\nA -> B : m\n& note over C : a\n/ note over D : b")
    split = RenderNotesSpec.render("participant A\nparticipant B\nparticipant C\nparticipant D\nA -> B : m\nnote over C : a\n/ note over D : b")
    pulled.should eq(split)
  end

  it "draws nothing for a note against a message with no message before it" do
    RenderNotesSpec.render("note left : n\nA -> B : x").should eq(RenderNotesSpec.render("A -> B : x"))
  end

  {
    "A -> B : x\nhnote bottom : n"                                                                                                                                               => "an hnote or rnote above or below a message",
    "A -> B : x\nref over A, B : r\nnote top : n"                                                                                                                                => "a note above or below a ref",
    "A -> A : x\nhnote top : n"                                                                                                                                                  => "an hnote or rnote above or below a message",
    "A -> B : x\nnote over A #red-blue : n"                                                                                                                                      => "a note's gradient #red-blue",
    "A -> B : x\nnote over A #red|blue : n"                                                                                                                                      => "a note's gradient #red|blue",
    "A -> B : x\nnote over A #FF000080 : n"                                                                                                                                      => "a note's colour with alpha #FF000080",
    "A -> B : x\nnote over A <<s>> : n"                                                                                                                                          => "a note's stereotype",
    "A -> B : x\nnote over A [[http://x]] : n"                                                                                                                                   => "a note's link",
    "A -> B : x\nnote over A : ~~b~~"                                                                                                                                            => "creole or an escape in a note",
    "== d ==\n& note over A : n"                                                                                                                                                 => "a parallel message or note after a divider",
    "note over A : a\n/ note over A : b"                                                                                                                                         => "/ notes on the same column",
    "group g\nnote over A : a\n/ note over B, C : bc\nend"                                                                                                                       => "a / note over two columns, right of the note it merges with",
    "note over A : a\n& / note over B : b"                                                                                                                                       => "a note written with both & and /",
    "group g\nnote over A : a\n/ note over C : c\n& A -> B\nend"                                                                                                                 => "a parallel message or note after / notes",
    "participant A\nparticipant B\nparticipant C\nnote over B : b\n/ note over C, A : ca"                                                                                        => "a / note over two columns, right of a note within its span",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : a\n/ note over B, D : bd\n/ note over C : c"                                                      => "a / note over two columns, right of one note, with another on a column it spans",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nalt y\nC -> D : n\nend\n& alt x\nA -> B : m\nend\nnote over A : n\n/ note over C, D : x"                        => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\nalt y\nC -> D : n\nend\n& alt x\nA -> B : m\nend"                        => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\nloop 2\nB <- B : wider label text\nend"                                  => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\ngroup a very long group header label here\nA -> B : m\nend"              => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\ngroup g\nA -> B : m\nnote right : a wide right note on the message\nend" => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\ngroup g\nnote over B : a wide note inside the group\nend"                => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\ngroup g\nA -> B : a longer label in the group\nend\nC -> D : after"      => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\ngroup g\nA -> B : m\nend\nB <- B : wider label text"                     => "a / note pair in a diagram with a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nnote over A : n\n/ note over C, D : x\ngroup g\nA -> B : m\nend\nA -> A : wider label text"                     => "a / note pair in a diagram with a group",
    "...\n& note over A : n"                                                                                                                                                     => "a parallel message or note after a delay",
    "ref over A : r\n& note over B : n"                                                                                                                                          => "a parallel message or note after a ref",
    "alt x\nA -> B : m\nend\n& note over B : n"                                                                                                                                  => "a parallel message or note after a group",
    "alt x\nA -> B : m\nend\n& A -> B : n"                                                                                                                                       => "a parallel message or note after a group",
    "A -> A : s\n& note over B : n"                                                                                                                                              => "a parallel self or edge message",
  }.each do |body, construct|
    it "refuses what slice 4 does not draw yet: #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { RenderNotesSpec.render(body) }
    end
  end

  # u59 (burl-ff, 2026-10-11): a block note's line is sized as written,
  # spaces and all, and drawn without the spaces at either end; a line of
  # spaces alone is drawn as U+00A0s. Recorded 2026-10-11 off 1.2026.3;
  # 1.2026.8 draws the same geometry.
  {
    "notes-block-trailing-spaces" => "A -> B : m\nnote right\nab   \nend note",
    "notes-block-line-of-spaces"  => "participant A\nparticipant B\nnote over A\nab\n      \ncd\nend note",
    "notes-block-two-trailing"    => "A -> B : m\nnote right\nab  \ncd     \nend note",
    "notes-block-leading-space"   => "A -> B : m\nnote right\n a\nbb\nend note",
    # A tab advances to the next stop, 8 spaces' width from the line's
    # start, and cuts the line into runs, each drawn by the rule above
    # (burl-ff's u71: a trailing tab on a line that is not the widest
    # was refused, where both versions draw it).
    "notes-block-tab-not-widest" => "A -> B : m\nnote right\n   tab1\t\n   longer\nend note",
    "notes-block-tab-widest"     => "A -> B : m\nnote right\nab\t\t\ncd\nend note",
    "notes-block-tab-spaces"     => "A -> B : m\nnote right\n  \tab\na b\t \nwider line here\nend note",
  }.each do |name, body|
    it "draws #{name} byte for byte as 1.2026.3 did (#{name}.svg)" do
      RenderProvenanceSpec.beside("#{name}.svg", RenderNotesSpec.render(body)).should eq(RenderNotesSpec.fixture("#{name}.svg"))
    end
  end

  # A tab between words: a run per piece, each from its stop. To three
  # decimals (ruling G): 1.2026.3 prints the second stop 0.0001 further
  # right (122.7081, its float accumulation), so no byte fixture.
  it "draws a line cut by tabs as a run per piece, each from its stop" do
    d = PlantUML.parse("@startuml\n!pragma teoz true\nA -> B : m\nnote right\nab\tb\tc\nwider line\nend note\n@enduml\n")
    l = PlantUML::Render::Layout.compute(d)
    runs = l.all_tiles.compact_map(&.as?(PlantUML::Render::NoteTile)).first.drawn(l).texts
    runs.map { |t| {t.text, t.x.round(3)} }.should eq([{"ab", 68.628}, {"b", 95.668}, {"c", 122.708}, {"wider line", 68.628}])
  end

  # A note over two columns reaches the solved middle less half the width
  # 1.2026.8 worked out with the heads packed (`NoteTile#extent`), on the
  # canvas and in a group's frame. Read off 1.2026.8's SVG, 2026-10-11
  # (1.2026.3 alike): the lifelines and the canvas's width.
  {
    "participant A\nparticipant Bob\nnote over A, Bob : xxxxxx"                                                                                     => {[25.35, 66.912], 98},            # past A's head: everything 3.877 right
    "participant Alice\nparticipant B\nnote over Alice, B : xxxxxx"                                                                                 => {[32.393, 76.336], 101},          # past B's: the canvas grows right
    "participant A\nparticipant Bob\nparticipant C\nBob -> C : wider label text\nopt\nnote right of Bob : x\\ny\n& note over A, Bob : a label\nend" => {[43.719, 85.282, 203.233], 225}, # and the frame 19.246 left of A's head
  }.each do |body, (xs, w)|
    it "reaches the packed width of #{body.lines.find!(&.includes?("note over")).inspect} as 1.2026.8 does" do
      l = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
      l.columns.map(&.x.round(3)).should eq(xs)
      l.width_px.should eq(w)
    end
  end

  # Written right to left (`NoteTile#rtl?`), a note over two columns
  # keeps its own width, centred between them. burl-ff's fuzz f268,
  # reduced 2026-10-11; columns D, A, E. Read off 1.2026.8's SVG (1.2026.3
  # alike): the lifelines, the canvas, and the note's outline.
  it "keeps the own width of a note over two columns written right to left" do
    d = PlantUML.parse("@startuml\n!pragma teoz true\nD --> A : a label\nnote over E, D : x\\ny\n@enduml\n")
    l = PlantUML::Render::Layout.compute(d)
    l.columns.map(&.x.round(3)).should eq([22.11, 86.111, 118.476])
    l.width_px.should eq(140)
    ink = l.all_tiles.compact_map(&.as?(PlantUML::Render::NoteTile)).first.drawn(l).ink
    {ink.x.round(3), ink.w}.should eq({56.354, 27.0})
  end
end
