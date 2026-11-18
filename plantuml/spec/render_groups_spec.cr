require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# Plan 318 slice 4: groups. Where 1.2026.3 and 1.2026.8 agree the shard
# draws 1.2026.3's SVG byte for byte (two fixtures, recorded 2026-10-05
# with the `<?plantuml ...?>` instructions cut, as slice 1's are). Where
# they differ -- an `else` (T37) and the column after a group (T41) --
# the geometry is 1.2026.8's (ruling I), checked here against numbers
# read off 1.2026.8's SVG the same day, to its three decimals. Every
# number for a column after a group is re-recorded from 1.2026.10, plan
# 1354 M2 (2026-11-17): it lands that column's lifeline, not its head,
# clear of the frame (upstream be731fa9).
module RenderGroupsSpec
  def self.layout(body : String) : PlantUML::Render::Layout
    PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", name])
  end

  def self.frame(l : PlantUML::Render::Layout, k = 0) : {Float64, Float64, Float64, Float64}
    f = l.groups[k][1].frame
    {f.x, f.y, f.w, f.h}.map(&.round(3))
  end

  def self.lifelines(l : PlantUML::Render::Layout) : Array(Float64)
    l.columns.map(&.x.round(3))
  end
end

describe "slice 4's groups, against the oracle's SVG" do
  # T39: an `alt` holding a `loop`, the inner frame 19 right of the outer.
  it "draws a nested group byte for byte as 1.2026.3 did (groups-nested.svg)" do
    l = RenderGroupsSpec.layout("A -> B : x\nalt ok\nloop inner\nA -> B : y\nend\nend")
    RenderProvenanceSpec.beside("groups-nested.svg", PlantUML::Render::Svg.render(l)).should eq(RenderGroupsSpec.fixture("groups-nested.svg"))
  end

  # A14, G8: `group`'s first label in the tab, the bracketed second
  # label 15 right of it; the tab sized with the space before `[`.
  it "draws a group's two labels byte for byte as 1.2026.3 did (groups-second-label.svg)" do
    l = RenderGroupsSpec.layout("A -> B : x\ngroup a long label [second]\nA -> B : y\nend")
    RenderProvenanceSpec.beside("groups-second-label.svg", PlantUML::Render::Svg.render(l)).should eq(RenderGroupsSpec.fixture("groups-second-label.svg"))
  end

  it "sizes a group's tab by its label as written, a space apiece before the `[`" do
    {"foo[bar]" => 79.421, "foo [bar]" => 82.801, "foo  [bar]" => 86.181}.each do |label, right|
      l = RenderGroupsSpec.layout("A -> B : x\ngroup #{label}\nA -> B : y\nend")
      l.groups[0][1].tab.right.round(3).should eq(right)
    end
  end

  # T37 under 1.2026.8: the else tile is 20.982, its line 1 below its top.
  it "lays an else out as 1.2026.8 does" do
    l = RenderGroupsSpec.layout("A -> B : x\nalt ok\nA -> B : y\nelse other\nA -> B : z\nend")
    RenderGroupsSpec.frame(l).should eq({13.0, 87.774, 113.701, 114.1})
    l.groups[0][1].elses.map(&.[0].round(3)).should eq([150.186])
    label = l.groups[0][1].elses[0][1].not_nil!.first
    {label.text, label.x.round(3), label.y.round(3)}.should eq({"[other]", 18.0, 163.945})
    {l.width_px, l.height_px}.should eq({146, 270})
  end

  # g11: a wide else label widens the frame to the label plus 7, and
  # does not push the next column.
  it "widens the frame for a long else label, and pushes nothing" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nA -> B : x\nalt\nA -> B : y\n" \
                                "else a very very long else label here\nA -> B : z\nend\nB -> C : w")
    RenderGroupsSpec.frame(l).should eq({13.0, 87.774, 183.219, 114.1})
    RenderGroupsSpec.lifelines(l).should eq([29.0, 62.023, 99.559])
  end

  # T41, its two arms: g4's long header puts C's lifeline 9 right of the
  # frame; g10's `i -> k` pushes l clear of k. Re-recorded from
  # 1.2026.10, plan 1354 M2.
  it "pushes the column after a group clear of its header (T41)" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nA -> B : x\n" \
                                "alt a much longer header label\nA -> B : y\nend\nB -> C : z")
    RenderGroupsSpec.frame(l).should eq({13.0, 87.774, 250.122, 61.412})
    RenderGroupsSpec.lifelines(l).should eq([29.0, 62.023, 272.122])
  end

  it "pushes the column after a group clear of its children (T41)" do
    l = RenderGroupsSpec.layout("participant i\nparticipant j\nparticipant k\nparticipant l\ni -> k\nopt\ni -> k\nend\nk -> l")
    RenderGroupsSpec.frame(l).should eq({13.0, 70.068, 89.156, 43.706})
    RenderGroupsSpec.lifelines(l).should eq([29.0, 56.612, 86.156, 115.7])
  end

  # burl-ff's G1 (08 g41a, g41b): the push reads the frame as drawn, so a
  # nested frame and a note count by their own extents, not by the
  # columns they name. Re-recorded from 1.2026.10, plan 1354 M2.
  it "pushes the column after nested groups clear of the outer frame (g41a)" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nloop c1\nopt c2\nA -> B : m\nend\nend")
    RenderGroupsSpec.lifelines(l).should eq([48.0, 84.155, 183.957])
  end

  it "pushes the columns after a group holding a note by the note's box (g41b)" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nloop c1\nnote left of A : n1\nend")
    RenderGroupsSpec.lifelines(l).should eq([75.47, 146.889, 179.863])
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nloop c1\nnote over A : n\nend")
    RenderGroupsSpec.lifelines(l).should eq([48.517, 146.889, 179.863])
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nloop c1\nnote right of A : a wider note\nend")
    RenderGroupsSpec.lifelines(l).should eq([29.0, 161.245, 194.219])
  end

  # burl-ff's G1c: an empty group's frame starts at the first head, so
  # every column moves 3, not 19 (both versions: A at 24.473).
  it "starts an empty group's frame at the first head (G1c)" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nloop c1\nend")
    RenderGroupsSpec.lifelines(l).should eq([24.473, 57.496, 90.47])
    RenderGroupsSpec.frame(l).should eq({13.0, 56.068, 124.889, 29.706})
  end

  # burl-ff's G1d: a divider spans every column, so the frame reaches
  # the first head (A at 40.473 under both versions). The push still
  # measures the header from the leftmost lifeline: with `critical`, C
  # goes to 137.62 whether the divider is first or not; with `group c1`,
  # whose header is short, the divider's own width binds (134.292).
  # Re-recorded from 1.2026.10, plan 1354 M2.
  it "widens a group holding a divider to the first head, and pushes from its lifelines (G1d)" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\ngroup c1\nB -> A : r\n== phase ==\nend")
    RenderGroupsSpec.lifelines(l).should eq([40.473, 73.496, 134.292])
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\ncritical\n== phase ==\nB -> A : r\nend")
    RenderGroupsSpec.lifelines(l).should eq([40.473, 73.496, 137.62])
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\ncritical\n== p ==\nB -> A : r\nend")
    RenderGroupsSpec.lifelines(l).should eq([40.473, 73.496, 137.62])
  end

  # burl-ff's G1e and G1f (08 g41c-g41h); 1.2026.3 moves none of these
  # columns. Re-recorded from 1.2026.10, plan 1354 M2.
  {
    "loop x\nnote over B, C : bc\nend"       => [21.473, 58.023, 90.997],  # g41c: the group's own columns
    "loop x\nrnote over C : rect\nend"       => [21.473, 54.496, 100.313], # g41d: the last column itself
    "loop x\nhnote over B : hex\nend"        => [21.473, 74.594, 158.265], # both sides
    "loop x\nnote over A, B : two cols\nend" => [52.91, 85.933, 164.702],  # g41e: the header from A's lifeline
    "loop x\nref over A, B : sub\nend"       => [40.473, 84.842, 152.265], # g41f: likewise for a ref
    "loop c1\nopt\nA -> B : hi\nend\nend"    => [48.0, 83.388, 165.889],   # g41g: a nested header, 25 further
    "loop c1\nopt x\nend\nA -> B : hi\nend"  => [43.473, 78.861, 161.362], # g41h: an empty nested group pushes nothing
  }.each do |body, xs|
    it "places the columns around #{body.lines[1].inspect} in a group as 1.2026.10 does (G1e, G1f)" do
      l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\n#{body}")
      RenderGroupsSpec.lifelines(l).should eq(xs)
    end
  end

  # burl-ff's G1g (08 g41i): a bare `else` has no text, so it is 2 + 4
  # under 1.2026.8, 14.982 shorter than a labelled one.
  it "makes a bare else 6 tall (G1g)" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nalt x\nelse\nend")
    l.columns.first.bottom.round(3).should eq(115.774)
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nalt x\nelse y\nend")
    l.columns.first.bottom.round(3).should eq(130.756)
  end

  # burl-ff's G1h (08 g41j, g41k): a note on a column beside a group,
  # before the group ends and after. 1.2026.8 counted the note only when
  # it came first, through the margin it baked into the push; 1.2026.10
  # pushes the lifeline, so no margin enters (be731fa9). Re-recorded from
  # 1.2026.10, plan 1354 M2.
  it "places the columns around a note beside a group, before it ends and after (G1h)" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nalt c1\nrnote over C : rect\nloop\nB -> A : m\nend\nend")
    RenderGroupsSpec.lifelines(l).should eq([48.0, 84.155, 130.704])
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nalt c1\nloop\nnote right of B : n2\nend\nrnote over C : rect\nend")
    RenderGroupsSpec.lifelines(l).should eq([21.473, 71.473, 154.177])
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\ngroup a much longer group label\nrnote over C : rect\nend\ngroup x\nA -> B : hi\nend")
    RenderGroupsSpec.lifelines(l).should eq([29.0, 64.388, 110.205])
  end

  # burl-fb's u486: a note over two columns grows the margin of the one
  # written first. Under 1.2026.8 that margin was in a following group's
  # push, so `note over D, C` (D right of C) pushed D. 1.2026.10 pushes
  # the lifeline and no margin enters (be731fa9): `D, C`, `D, B` and
  # `C, D` put D at 105.358 alike, and the wide note only shifts the
  # whole diagram. Re-recorded from 1.2026.10, plan 1354 M2.
  it "places the next column alike for a note over two columns written either way (u486)" do
    {
      "note over D, C : n1"                     => [29.0, 71.824, 105.358],
      "note over D, C : a much wider note text" => [36.441, 79.265, 112.799],
      "note over D, B : n1"                     => [29.0, 71.824, 105.358],
      "note over C, D : n1"                     => [29.0, 71.824, 105.358],
    }.each do |note, xs|
      l = RenderGroupsSpec.layout("participant B\nparticipant C\n#{note}\ngroup g5\nC -> B : in5\nend")
      got = l.columns.map(&.x)
      # Within ruling G's 0.0005 of the oracle's three printed decimals.
      {note, got.size == xs.size && got.zip(xs).all? { |a, b| (a - b).abs <= 0.0006 }}.should eq({note, true})
    end
  end

  # A divider does not count on the left (`stableMinX` leaves it out): in
  # a group touching B and C it would otherwise push B clear of the
  # diagram's left edge (1.2026.8, 2026-10-05, p2).
  it "lets a divider in a group push only the column after it" do
    l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nparticipant D\nloop\nB -> C : m\n== d ==\nend")
    RenderGroupsSpec.lifelines(l).should eq([40.473, 73.496, 109.651, 156.2])
  end

  # A message with a note on it is one tile to 1.2026.8's GroupingTile
  # (`CommunicationTileNoteRight`/`Left`): a note on its right pushes the
  # next column, one on its left pushes the group's own columns.
  # Re-recorded from 1.2026.10, plan 1354 M2.
  {
    "alt\nA -> B : x\nnote right : a wide note on the right\nend"                      => [29.0, 62.023, 264.442],
    "alt\nB -> C : x\nnote left : a wide note on the left\nend"                        => [21.473, 214.298, 247.272],
    "loop x\nA -> B : y\nnote left : a\\ntall\\nnote\nnote right : r\nend\nB -> C : z" => [87.924, 120.947, 199.716],
  }.each do |body, xs|
    it "places the columns around a group holding #{body.lines[1..2].join(" / ").inspect} as 1.2026.10 does" do
      l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\n#{body}")
      RenderGroupsSpec.lifelines(l).should eq(xs)
    end
  end

  # Alike under both versions: a note over two columns stretched to
  # their heads reaches its outline, 5 inside its box (G1e, x1).
  it "frames a stretched note over two columns by its outline" do
    l = RenderGroupsSpec.layout("participant A\nparticipant \"Somebody Long\" as L\ngroup g\nnote over A, L : x\nend")
    RenderGroupsSpec.frame(l)[0].should eq(13.0)
    l.columns.first.head.x.round(3).should eq(48.433)
  end

  # `&` groups (§8.14, T80), under 1.2026.8 (ruling I): each at the top
  # of the member before it, and the member further right pushed clear of
  # the other by their extents (a frame less 3 and plus 9, a message's
  # ends). Columns, frames in source order, and the canvas's height,
  # re-recorded from 1.2026.10, plan 1354 M2 (2026-11-17): every row as
  # 1.2026.8 drew it except the three self-message rows, whose next
  # column moved.
  {
    "alt x\nA -> B : m\nend\n& alt y\nC -> D : n\nend"                                                                                     => {[29.0, 65.155, 147.647, 181.181], [{13.0, 56.068, 106.647, 61.412}, {131.647, 56.068, 106.438, 61.412}], 186},
    "A -> B : m\n& alt y\nC -> D : n\nend"                                                                                                 => {[21.473, 57.628, 90.602, 124.136], [{74.602, 56.068, 106.438, 61.412}], 186},
    "alt a much longer guard label\nA -> B : m\nend\n& alt y\nC -> D : n\nend"                                                             => {[29.0, 65.155, 285.135, 318.669], [{13.0, 56.068, 244.135, 61.412}, {269.135, 56.068, 106.438, 61.412}], 186},
    "alt y\nC -> D : n\nend\n& alt x\nA -> B : m\nend"                                                                                     => {[29.0, 65.155, 147.647, 181.181], [{131.647, 56.068, 106.438, 61.412}, {13.0, 56.068, 106.647, 61.412}], 186},
    "A -> B : m\n& group g\nend"                                                                                                           => {[24.473, 60.628, 93.602, 127.136], [{13.0, 56.068, 69.401, 29.706}], 154},
    "A -> B : m\n& alt y\nC -> D : n\nend\nA -> B : after"                                                                                 => {[21.473, 74.632, 107.606, 141.14], [{91.606, 56.068, 106.438, 61.412}], 218},
    "alt x\nA -> B : m\nend\n& alt y\nC -> D : n\nC -> D : n2\nend\nA -> B : after"                                                        => {[29.0, 82.159, 147.647, 187.117], [{13.0, 56.068, 106.647, 61.412}, {131.647, 56.068, 106.438, 93.118}], 249},
    "A -> B : m\\nm2\\nm3\\nm4\n& alt y\nC -> D : n\nend\nA -> B : after"                                                                  => {[21.473, 74.632, 107.606, 141.14], [{91.606, 56.068, 106.438, 61.412}], 223},
    "participant E\nparticipant F\nA -> B : m\\nm2\\nm3\n& C -> D : k\n& alt y\nE -> F : n\nend\nA -> B : after"                           => {[21.473, 74.632, 107.606, 141.14, 174.142, 206.176], [{158.142, 91.48, 106.438, 61.412}], 253},                                   # behind the shorter member
    "loop 2\nA -> A : wider label text\nend"                                                                                               => {[29.0, 154.951, 187.925, 221.459], [{13.0, 56.068, 132.951, 74.412}], 199},                                                       # G1: a self-message's drawn edge
    "A -> B : m\nloop 2\nC <- C : wider label text\nend"                                                                                   => {[21.473, 57.628, 183.579, 295.844], [{66.628, 87.774, 132.951, 74.412}], 231},                                                    # G1, the loop leftward
    "loop 2\nB <- B : wider label text\nend"                                                                                               => {[21.473, 147.424, 259.689, 293.223], [{30.473, 56.068, 132.951, 74.412}], 199},                                                   # G1, the loop leftward, clear of A by 25
    "participant E\nparticipant F\nopt\nD -> C : wider label text\nend\n& group a much longer group label\nF -> E : wider label text\nend" => {[21.473, 54.496, 87.47, 205.421, 249.421, 367.372], [{71.47, 56.068, 149.951, 61.412}, {233.421, 56.068, 231.342, 61.412}], 186}, # the push read after its members settle (registered last)
    # G2 step 2 (burl-ff's amp2 group-33, 2026-10-11): D is still 85 short
    # when 1.2026.8 reads the left group's max, but `D -> C`'s own max is
    # C plus its arrow's width, already final, so nothing reads stale.
    "participant E\nparticipant F\ncritical x\nD -> C : wider label text\nC -> B : wider label text\nend\n& critical x\nF -> E\nE -> F : wider label text\nend\nF -> A : after" => {[21.473, 54.496, 172.447, 290.398, 334.398, 452.349], [{38.496, 56.068, 267.902, 93.118}, {318.398, 56.068, 149.951, 75.412}], 249},
  }.each do |body, (xs, frames, h)|
    it "lays out #{body.inspect} as 1.2026.10 does (T80)" do
      l = RenderGroupsSpec.layout("participant A\nparticipant B\nparticipant C\nparticipant D\n#{body}")
      RenderGroupsSpec.lifelines(l).should eq(xs)
      frames.each_with_index { |fr, k| RenderGroupsSpec.frame(l, k).should eq(fr) }
      l.height_px.should eq(h)
    end
  end

  {
    "A -> B\npar2\nA -> B\nend"                                                                                                                     => "a par2 group",
    "A -> B\npartition p\nA -> B\nend"                                                                                                              => "a partition",
    "A -> B\nalt#gold x\nA -> B\nend"                                                                                                               => "a group's colour",
    "A -> B\nalt #pink x\nA -> B\nend"                                                                                                              => "a group's colour",
    "A -> B\ngroup [bar]\nA -> B\nend"                                                                                                              => "a group with only a second label",
    "A -> B\nalt x\nA -> B\nend\n& alt y\nA -> B\nend"                                                                                              => "parallel members that share a column",
    "A -> B\nalt x\nA -> B\nend\n& alt y\nB -> C\nend"                                                                                              => "parallel members that share a column",
    "alt x\nA -> B\nend\n& C -> D"                                                                                                                  => "a parallel message or note after a group",
    "note over A : a\n& alt y\nC -> D\nend"                                                                                                         => "a parallel group after a note",
    "group o\nA -> B\nalt x\nA -> B\nend\n& alt y\nC -> D\nend\nend"                                                                                => "a parallel group inside a group",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nparticipant E\nparticipant F\nopt\nA -> B : m\nD -> B\nend\n& loop 2\nF -> E\nend" => "a & row whose earlier member 1.2026.8 measures before its columns settle",
    "A -> B\nalt **x**\nA -> B\nend"                                                                                                                => "creole or an escape in a group label",
    "A -> B\nalt\nA -> B\nelse #pink\nend"                                                                                                          => "an else's colour",
    "A -> B\nalt\nA -> B\nelse **y**\nend"                                                                                                          => "creole or an escape in an else label",
  }.each do |body, construct|
    it "refuses what slice 4 does not draw of a group: #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { RenderGroupsSpec.layout(body) }
    end
  end
end

# A create inside a group frames the created column's bars at the creating
# row, C - 5 to C + 5 d, bars opened before the group included (08 A15,
# T167; burl-ff's cb/g, plantuml.burl note 38). Each fixture is 1.2026.8's
# own SVG (`fixtures/render/oracle/group-create-*.svg`, recorded 2026-10-16
# from the jar, sha256 5e1ecfa8…c462; lane-puml-groupcreate), compared
# with its body rects dropped. `l`/`r` are leftward/rightward creates at
# 0-3 bars; the rest are the shapes around it, several of them controls
# that master already drew right.
# The shard paints a created head before every message, where 1.2026.8
# paints it at its creating message (318 backlog: the created head's paint
# order), so these compare order-free, as createbars' pp2 and rlpp3 do:
# the canvas, then each element's name, text and geometry to 0.01, sorted,
# 1.2026.8's doubled group body rects dropped.
module GroupCreateSpec
  def self.sig(svg : String, oracle : Bool) : Array(String)
    nodes = oracle ? SvgGeometry.without_body_frames(svg) : SvgGeometry.elements(svg)
    canvas = svg[/viewBox="[^"]*"/]? || ""
    [canvas] + nodes.map { |n|
      ([n.name, n.text] + SvgGeometry::GEOMETRIC.map { |k| n[k]?.try { |v| v.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f.round(2)).join(",") } || "" }).join("|")
    }.sort
  end

  def self.fixture(name : String) : String
    OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "group-create-#{name}.svg"])
  end

  def self.svg(body : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n")))
  end
end

describe "a create inside a group" do
  {
    "l0"  => "participant A\nparticipant X\nparticipant C\ngroup g\nC -> X ** : make\nend",
    "l1"  => "participant A\nparticipant X\nparticipant C\nactivate X\ngroup g\nC -> X ** : make\nend",
    "l2"  => "participant A\nparticipant X\nparticipant C\nactivate X\nactivate X\ngroup g\nC -> X ** : make\nend",
    "l3"  => "participant A\nparticipant X\nparticipant C\nactivate X\nactivate X\nactivate X\ngroup g\nC -> X ** : make\nend",
    "r0"  => "participant A\nparticipant C\nparticipant X\ngroup g\nC -> X ** : make\nend",
    "r1"  => "participant A\nparticipant C\nparticipant X\nactivate X\ngroup g\nC -> X ** : make\nend",
    "r2"  => "participant A\nparticipant C\nparticipant X\nactivate X\nactivate X\ngroup g\nC -> X ** : make\nend",
    "r3"  => "participant A\nparticipant C\nparticipant X\nactivate X\nactivate X\nactivate X\ngroup g\nC -> X ** : make\nend",
    "rk2" => "participant A\nparticipant C\nactivate X\nactivate X\ngroup g\ncreate X\nC -> X : make\nend",
    "rp1" => "participant A\nparticipant C\nparticipant X\nactivate X\ngroup g\nC -> X ** : make\nC -> A : after\nend",
    "ra2" => "participant A\nparticipant C\nparticipant X\ngroup g\nC -> X ** : make\nend\nactivate X\nactivate X",
    "la2" => "participant A\nparticipant X\nparticipant C\ngroup g\nC -> X ** : make\nend\nactivate X\nactivate X",
    "rc1" => "participant A\nparticipant C\nparticipant X\nactivate X\ndeactivate X\ngroup g\nC -> X ** : make\nend",
    "rm2" => "participant A\nparticipant C\nparticipant X\nactivate X\nactivate X\ngroup g\nC -> X : plain\nend",
    "n2"  => "participant A\nparticipant C\nparticipant X\nactivate X\nactivate X\ngroup outer\ngroup inner\nC -> X ** : make\nend\nend",
    "pp"  => "participant A\nparticipant C\nparticipant X\nC -> X ++ : a\nC -> X ++ : b\ngroup g\nC -> X ** : make\nend",
    "ac"  => "participant A\nparticipant C\nactor X\nactivate X\ngroup g\nC -> X ** : make\nend",
    "e2"  => "participant A\nparticipant C\nparticipant X\nactivate X\nalt a\nC -> A : m\nelse b\nC -> X ** : make\nend",
    "lb"  => "participant A\nparticipant X\nparticipant C\nactivate X\ngroup g\nC -> X ** : a much longer label on the create\nend",
    "q1"  => "participant A\nparticipant C\nparticipant X\ngroup outer\ngroup inner\nC -> X ** : make\nend\nend",
    "q2"  => "participant X\nparticipant C\ngroup outer\ngroup inner\nC -> X ** : make\nend\nend",
    "q3"  => "participant A\nparticipant X\nparticipant C\ngroup only\nC -> X ** : make\nend",
    # The columns beside a create clear its bar stack, 25 further a nesting
    # level (08 A15, T167): the nested leftward creates, and burl-ff's
    # groupcreate pass (plantuml.burl note 38) rightward and leftward.
    "n0"                   => "participant A\nparticipant X\nparticipant C\ngroup outer\ngroup inner\nC -> X ** : make\nend\nend",
    "n1"                   => "participant A\nparticipant X\nparticipant C\nactivate X\ngroup outer\ngroup inner\nC -> X ** : make\nend\nend",
    "q4"                   => "participant A\nparticipant B\nparticipant X\nparticipant C\ngroup outer\ngroup inner\nC -> X ** : make\nend\nend",
    "q5"                   => "participant A\nparticipant X\nparticipant C\ngroup outer\nC -> A : m\ngroup inner\nC -> X ** : make\nend\nend",
    "ff-g1-2-ltr-star"     => "participant A\nparticipant X\nparticipant C\nactivate X\nactivate X\ngroup g\nA -> X ** : make\nend",
    "ff-g2-0-ltr-star"     => "participant A\nparticipant X\nparticipant C\ngroup g\ngroup h\nA -> X ** : make\nend\nend",
    "ff-g2-2-ltr-line"     => "participant A\nparticipant X\nparticipant C\nactivate X\nactivate X\ngroup g\ngroup h\ncreate X\nA -> X : make\nend\nend",
    "ff-g3-3-ltr-star"     => "participant A\nparticipant X\nparticipant C\nactivate X\nactivate X\nactivate X\ngroup g\ngroup h\ngroup i\nA -> X ** : make\nend\nend\nend",
    "ff-ppbars-2-ltr-star" => "participant A\nparticipant X\nparticipant C\nA -> X ++ : o\nA -> X ++ : o\ngroup g\nA -> X ** : make\nend",
    "ff-g2-2-rtl-star"     => "participant A\nparticipant X\nparticipant C\nactivate X\nactivate X\ngroup g\ngroup h\nC -> X ** : make\nend\nend",
    "ff-g2-0-rtl-line"     => "participant A\nparticipant X\nparticipant C\ngroup g\ngroup h\ncreate X\nC -> X : make\nend\nend",
    "ff-g3-0-rtl-line"     => "participant A\nparticipant X\nparticipant C\ngroup g\ngroup h\ngroup i\ncreate X\nC -> X : make\nend\nend\nend",
  }.each do |name, body|
    it "draws #{body.gsub("\n", " / ")} as the oracle does (group-create-#{name})" do
      OracleExpected.check("render/oracle/group-create-#{name}.svg") do
        GroupCreateSpec.sig(GroupCreateSpec.svg(body), false).should eq(GroupCreateSpec.sig(GroupCreateSpec.fixture(name), true))
      end
    end
  end

  # Named, for CONFORMANCE.md: one bar, leftward, the frame 5 further left.
  it "frames a leftward create's bar stack from C - 5" do
    GroupCreateSpec.sig(PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant X\nparticipant C\nactivate X\ngroup g\nC -> X ** : make\nend\n@enduml\n"))), false).should eq(GroupCreateSpec.sig(GroupCreateSpec.fixture("l1"), true))
  end

  # The control: the same create with no bar draws a different frame, so
  # the comparison above can fail.
  it "tells a create at one bar from the same create at none" do
    GroupCreateSpec.sig(PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant X\nparticipant C\ngroup g\nC -> X ** : make\nend\n@enduml\n"))), false).should_not eq(GroupCreateSpec.sig(GroupCreateSpec.fixture("l1"), true))
  end

  # Named, for CONFORMANCE.md: a leftward create two groups deep clears
  # the column before it by 50 (n0).
  it "clears the column before a nested leftward create by 25 a level" do
    GroupCreateSpec.sig(GroupCreateSpec.svg("participant A\nparticipant X\nparticipant C\ngroup outer\ngroup inner\nC -> X ** : make\nend\nend"), false).should eq(GroupCreateSpec.sig(GroupCreateSpec.fixture("n0"), true))
  end
end

# A note on a bar-opening message inside a group: the next column clears
# the bar as for a bare message (08 A15, T172; burl-ff's barnote finding
# 2). Each fixture is the picture oracle's own SVG (`fixtures/render/oracle/
# group-note-*.svg`, recorded 2026-10-16 from the jar, sha256
# 5e1ecfa8…c462; lane-puml-groupnote), its doubled body rects dropped.
# `pl`, `plm`, `plw`, `pl2` and burl-ff's grp2_pp_l were wrong on master;
# the rest are the controls master drew right.
describe "a note on a bar-opening message inside a group" do
  {
    "pl"           => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B ++ : open\nnote left : n\nend\ndeactivate B",
    "plm"          => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B ++ : open\nnote left\nline one\nline two longer\nend note\nend\ndeactivate B",
    "plw"          => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B ++ : open\nnote left : a much wider note text\nend\ndeactivate B",
    "pl2"          => "participant A\nparticipant B\nparticipant C\ngroup g\ngroup h\nA -> B ++ : open\nnote left : n\nend\nend\ndeactivate B",
    "pr"           => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B ++ : open\nnote right : n\nend\ndeactivate B",
    "po"           => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B ++ : open\nnote over B : n\nend\ndeactivate B",
    "ml"           => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B : open\nnote left : n\nend",
    "pll"          => "participant A\nparticipant B\nparticipant C\ngroup g\nB -> A ++ : open\nnote left : n\nend\ndeactivate A",
    "ff-grp2-pp-l" => "participant A\nparticipant B\nparticipant C\ngroup g\nA -> B ++ : open\nnote left : n\nend\ndeactivate B",
  }.each do |name, body|
    it "draws #{body.gsub("\n", " / ")} as the oracle does (group-note-#{name})" do
      OracleExpected.check("render/oracle/group-note-#{name}.svg") do
        svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n")))
        SvgGeometry.difference(OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "group-note-#{name}.svg"]), svg, drop_body_frames: true).should be_nil
      end
    end
  end

  # Named, for CONFORMANCE.md, with its control: without the bar the
  # column stays where it was, so the fixture can tell the two apart.
  it "pushes the column after a group past a bar opened by a message with a note on its left" do
    OracleExpected.check("render/oracle/group-note-pl.svg") do
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant B\nparticipant C\ngroup g\nA -> B ++ : open\nnote left : n\nend\ndeactivate B\n@enduml\n")))
      SvgGeometry.difference(OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "group-note-pl.svg"]), svg, drop_body_frames: true).should be_nil
      bare = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nparticipant A\nparticipant B\nparticipant C\ngroup g\nA -> B : open\nnote left : n\nend\n@enduml\n")))
      SvgGeometry.difference(OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "group-note-pl.svg"]), bare, drop_body_frames: true).should_not be_nil
    end
  end
end
