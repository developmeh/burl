require "./render_arrow_ends_spec"

# Plan 318, lane-puml-groupedge: an `activate` or `deactivate` line after a
# group start, an `else` or a `newpage` steps at its own tile, as past a
# gap (08 A10, T196).
module GroupEdgeSpec
  record Page, name : String, page : Int32, source : String, geometry : Array(String)

  # T196's newpage transcripts, one per page, which `ArrowEndsSpec`'s
  # `-pipe` pattern does not read.
  def self.pages : Array(Page)
    text = File.read(Path[__DIR__, "..", "formal-spec", "08-layout.md"])
    section = text[/^### T196\..*?(?=^### |^## )/m]? || raise "08-layout.md has no T196"
    section.scan(/^```\n\$ java .*? -o out (\w+)\.puml.*?, page (\d) of \d .*?\n(@startuml.*?@enduml)\n--- geometry[^\n]*\n(.*?)^```/m).map do |m|
      Page.new(m[1], m[2].to_i, m[3] + "\n", m[4].lines.map(&.chomp).reject(&.empty?))
    end
  end

  # Every primitive `want` names is in `got`, and nothing else is. 1.2026.8
  # draws a group's frame rect twice and the shard once, the convention
  # svg-judge's `oracle_frames.py` undoes.
  def self.match(name : String, geometry : Array(String), got : Array(String)) : Nil
    want = geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }.uniq { |l| l.starts_with?("rect") ? l : l.object_id }
    left = got.dup
    want.each do |w|
      i = left.index { |g| ArrowEndsSpec.close?(g, w) }
      fail "#{name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
      left.delete_at(i)
    end
    left.should eq([] of String)
  end
end

describe "a lifeline command after a group start, an else or a newpage (08 A10, T196)" do
  it "reads T196's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T196").map(&.name).should eq(%w(g01 g02 g03 g04 g05 g06 g07 g08 g09 g10 g11 g12 e01 e02 e03 e04 k1 k2 k3 m7 x1 y1 y7 z1 s1 w1 w2))
    GroupEdgeSpec.pages.map { |p| "#{p.name}/#{p.page}" }.should eq(%w(n01/1 n01/2 n02/1 n02/2 n03/1 n03/2 n04/1 n04/2))
  end

  ArrowEndsSpec.transcripts("T196").each do |t|
    it "draws every primitive of #{t.name} (T196) as 1.2026.8 does, and nothing else" do
      GroupEdgeSpec.match(t.name, t.geometry, ArrowEndsSpec.prims(t.source))
    end
  end

  GroupEdgeSpec.pages.each do |p|
    it "draws every primitive of #{p.name}'s page #{p.page} (T196) as 1.2026.8 does, and nothing else" do
      svg = PlantUML::Render::Svg.render_pages(PlantUML.parse(p.source))[p.page - 1]
      GroupEdgeSpec.match("#{p.name}/#{p.page}", p.geometry, ArrowEndsSpec.reduce(svg))
    end
  end

  # A gap between as well changes nothing: the look-ahead stops at the
  # first edge either way. These three were refused under T138 and T144
  # until T196 and draw as the jar does (svg-judge EQ, 2026-11-07); burl-ff's
  # hunt 113 is the newpage shape.
  {
    "A -> B ++ : call\nreturn ret\nnewpage Page2\n||45||\ndeactivate B",
    "A -> B : m\n|||\ngroup g\nactivate B\nB -> A : r\nend",
    "A -> B : m\nalt x\nA -> A : s\nelse y\n|||\nactivate A\nA -> B : n\nend",
  }.each do |body|
    it "draws #{body.inspect}, with a gap beside the edge" do
      PlantUML::Render::Svg.render_pages(PlantUML.parse(ArrowEndsSpec.body(body))).should_not be_empty
    end
  end

  # A `destroy` past one of these edges stays on the message, and 1.2026.8
  # draws it as T143's shape past a gap (d01-d05), which no rule here
  # places.
  {
    "A -> B : x\ngroup g\ndestroy B\nend"                     => "a destroy after a group start or else, on the message before it",
    "A -> B : x\ngroup g\nA -> B : y\nelse e\ndestroy B\nend" => "a destroy after a group start or else, on the message before it",
    "A -> B ++ : x\nnewpage\ndestroy B"                       => "a destroy after a newpage, on the message before it",
  }.each do |body, reason|
    it "refuses #{body.inspect} as #{reason.inspect}" do
      expect_raises(PlantUML::Render::Refused, reason) do
        PlantUML::Render::Svg.render_pages(PlantUML.parse(ArrowEndsSpec.body(body)))
      end
    end
  end
end
