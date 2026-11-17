require "./spec_helper"
require "../src/plantuml/render"

# Plan 318, quirks 12 and 13 (Paul, 2026-10-12: "draw them as PlantUML
# 1.2026.8 does"): arrow heads, half heads and decorations, 08's A5a. The
# evidence is T151's transcripts, read out of 08-layout.md itself so that
# the spec stays the record: each one's source is drawn by the shard and
# every primitive the transcript lists must be in the shard's SVG.
module ArrowEndsSpec
  # One T151 transcript: its probe name, its source, and its geometry
  # lines (08's reducer, plus ` w=` and ` fill=`).
  record Transcript, name : String, source : String, geometry : Array(String)

  def self.transcripts(t = "T151") : Array(Transcript)
    text = File.read(Path[__DIR__, "..", "formal-spec", "08-layout.md"])
    section = text[/^### #{t}\..*?(?=^### |^## )/m]? || raise "08-layout.md has no #{t}"
    section.scan(/^```\n\$ java .*? < (\w+)\.puml.*?\n(@startuml.*?@enduml)\n--- geometry[^\n]*\n(.*?)^```/m).map do |m|
      Transcript.new(m[1], m[2] + "\n", m[3].lines.map(&.chomp).reject(&.empty?))
    end
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # 08's reducer, as the transcripts were made with it: one line per
  # primitive, numbers to 3 decimals, a stroke width other than 1 as
  # ` w=`, a fill on ellipses and polygons. Text is kept as its x, y and
  # content (1.2026.8 leaves out `textLength` on one-word texts).
  def self.reduce(svg : String) : Array(String)
    out = [] of String
    svg.scan(/<(rect|line|polygon|ellipse|path|text)\b([^>]*?)\/?>(?:([^<]*)<\/text>)?/) do |m|
      kind, attrs = m[1], m[2]
      a = {} of String => String
      attrs.scan(/([\w:-]+)="([^"]*)"/) { |q| a[q[1]] = q[2] }
      next if kind == "rect" && a["fill-opacity"]?.try(&.starts_with?('0'))
      style = a["style"]? || ""
      dash = style.includes?("dasharray") ? " dashed" : ""
      sw = style[/stroke-width:\s*([\d.]+)/, 1]?.try(&.to_f)
      w = sw && sw != 1.0 ? " w=#{r(sw)}" : ""
      # A stroke colour other than the default, as T153's reducer prints it.
      sc = style[/stroke:([^;]*)/, 1]?.try { |c| colour(c) }
      w += " s=#{sc}" if sc && sc != "#181818" && kind != "rect"
      fill = a["fill"]?.try { |f| " fill=#{colour(f)}" } || ""
      out << case kind
      when "rect"    then "rect x=#{r(a["x"])} y=#{r(a["y"])} w=#{r(a["width"])} h=#{r(a["height"])}#{dash}"
      when "line"    then "line #{r(a["x1"])},#{r(a["y1"])} -> #{r(a["x2"])},#{r(a["y2"])}#{dash}#{w}"
      when "polygon" then "polygon #{a["points"].split(',').map { |v| r(v) }.join(',')}#{w}#{fill}"
      when "ellipse" then "ellipse cx=#{r(a["cx"])} cy=#{r(a["cy"])} rx=#{r(a["rx"])} ry=#{r(a["ry"])}#{w}#{fill}"
      when "path"    then "path #{a["d"].gsub(/-?\d+\.\d+/) { |v| r(v) }}#{dash}#{w}"
      else                "text x=#{r(a["x"])} y=#{r(a["y"])} #{m[3]?.try { |s| decode(s) }}"
      end
    end
    out
  end

  # A text's numeric character references read as their characters, on
  # both sides: the shard writes a banner's spaces as `&#160;`, 1.2026.10
  # writes U+00A0 itself (08 T195's `/` warning), and older transcripts
  # hold the reference (08 T52, T55). Each spelling is the same text.
  def self.decode(s : String) : String
    s.gsub(/&#(\d+);/) { |_, d| d[1].to_i.chr.to_s }
  end

  def self.transcript_line(line : String) : String?
    return nil if line.starts_with?("SVG ") || line.starts_with?("-- ")
    if t = line.match(/\Atext x=(\S+) y=(\S+) len=\S* fs=\d+ "(.*)"\z/)
      return "text x=#{t[1]} y=#{t[2]} #{decode(t[3])}"
    end
    line.gsub(/(fill|s)=(#\w+|none)/) { "#{$1}=#{colour($2)}" }
  end

  # `#000` and `#000000` are one colour; the transcripts keep the
  # oracle's spelling and the shard writes six digits.
  def self.colour(c : String) : String
    c = c.downcase
    c.matches?(/\A#[0-9a-f]{3}\z/) ? "#" + c[1..].chars.map { |ch| "#{ch}#{ch}" }.join : c
  end

  def self.r(v : String | Float64) : String
    x = v.is_a?(String) ? v.to_f : v
    s = "%.3f" % x
    s.includes?('.') ? s.rstrip('0').rstrip('.') : s
  end

  # Within 0.0015 of each other, number for number: the transcripts are
  # rounded to 3 decimals and the shard's SVG to 4.
  def self.close?(a : String, b : String) : Bool
    na, nb = a.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f), b.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f)
    a.gsub(/-?\d+(?:\.\d+)?/, "N") == b.gsub(/-?\d+(?:\.\d+)?/, "N") &&
      na.size == nb.size && na.zip(nb).all? { |x, y| (x - y).abs <= 0.0015 }
  end

  def self.prims(source : String) : Array(String)
    reduce(svg(source))
  end

  def self.body(b : String) : String
    "@startuml\n!pragma teoz true\n#{b}\n@enduml\n"
  end
end

describe "arrow heads, half heads and decorations (08 A5a, quirks 12 and 13)" do
  it "reads ten T151 transcripts out of 08" do
    ArrowEndsSpec.transcripts.map(&.name).should eq(%w(c02 c04 c09 c11 c33 c22 s02 s13 e01 e05))
  end

  it "reads four T152 transcripts out of 08" do
    ArrowEndsSpec.transcripts("T152").map(&.name).should eq(%w(r061 r029 r167 r062))
  end

  (ArrowEndsSpec.transcripts + ArrowEndsSpec.transcripts("T152")).each do |t|
    it "draws every primitive of #{t.name} (T151, T152) as 1.2026.8 does, and nothing else" do
      want = t.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
      got = ArrowEndsSpec.prims(t.source)
      want.size.should eq(got.size)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "T151 #{t.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
    end
  end

  # Each quirk on its own, so that a later "fix" of one goes red by name.
  it "fills a circle black and draws it 0.75 above the arrow, with a 1.5 stroke (T151 c02)" do
    circle = ArrowEndsSpec.prims(ArrowEndsSpec.body("A ->o B : m")).find!(&.starts_with?("ellipse"))
    circle.should eq("ellipse cx=57.128 cy=75.024 rx=4 ry=4 w=1.5 fill=#000000")
  end

  it "moves the label 10 right when the arrow's left end has any head, a cross included (T151 c04)" do
    text = ->(a : String) { ArrowEndsSpec.prims(ArrowEndsSpec.body("A #{a} B : m")).find! { |l| l.starts_with?("text x=") && l.ends_with?(" m") }.split[1] }
    {text.call("->x"), text.call("x->"), text.call("x-"), text.call("<->"), text.call("o->")}
      .should eq({"x=28.473", "x=38.473", "x=38.473", "x=38.473", "x=28.473"})
  end

  it "halves only the receiver's head of a both-ways arrow (T151 c33)" do
    heads = ArrowEndsSpec.prims(ArrowEndsSpec.body("A /-\\ B : m")).select(&.starts_with?("polygon"))
    heads.map { |h| h.split[1].split(',').size }.sort.should eq([6, 8])
  end

  it "draws an async half head as one barb (T151 c11)" do
    lines = ArrowEndsSpec.prims(ArrowEndsSpec.body("A -\\\\ B : m")).select { |l| l.starts_with?("line") && !l.includes?("dashed") }
    lines.should eq(["line 55.628,75.774 -> 45.628,71.774", "line 21.473,75.774 -> 56.628,75.774"])
  end

  it "draws a full async head as two barbs, and the shaft to the tip (probe c13, `->>`)" do
    lines = ArrowEndsSpec.prims(ArrowEndsSpec.body("A ->> B : m")).select { |l| l.starts_with?("line") && !l.includes?("dashed") }
    lines.should eq(["line 55.628,75.774 -> 45.628,71.774", "line 55.628,75.774 -> 45.628,79.774", "line 21.473,75.774 -> 56.628,75.774"])
  end

  # T152: a cross keeps the part withPart gave its end, and a self-loop
  # draws its other head by it. One form per family: a filled half from
  # either end's glyph, an async barb from either, and the outgoing end's
  # own circle (probes r061, r101, r027, r043, r049, r167, r091; the jar,
  # 2026-10-15).
  {"A /->x A"      => "polygon 63.573,71.774,53.573,75.774,63.573,75.774 fill=#181818",
   "A \\->x A"     => "polygon 63.573,75.774,53.573,75.774,63.573,79.774 fill=#181818",
   "A <-\\\\x A"   => "polygon 63.573,71.774,53.573,75.774,63.573,75.774 fill=#181818",
   "A <<-\\x A"    => "line 54.573,75.774 -> 64.573,79.774",
   "A <<-//x A"    => "line 54.573,75.774 -> 64.573,71.774",
   "A o<<-\\\\x A" => "line 61.073,75.774 -> 71.073,79.774",
   "A //->>x A"    => "line 54.573,75.774 -> 64.573,79.774"}.each do |arrow, head|
    it "halves the self-loop's other head by the part its cross keeps: #{arrow} (T152)" do
      p = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant B\n#{arrow} : m"))
      heads = p.select { |l| (l.starts_with?("polygon") || l.starts_with?("line")) && !l.includes?("dashed") && !l.ends_with?(" w=2") && l.includes?(",75.774") && !l.includes?("96.573") }
      heads.should eq([head])
    end
  end

  it "keeps a full head between two columns, where nothing reads a cross's part (T152 r062)" do
    p = ArrowEndsSpec.prims(ArrowEndsSpec.body("A /->x B : m"))
    p.select(&.starts_with?("polygon")).should eq(["polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818"])
  end

  it "ports the self-loop's own arithmetic: a cross on the leg its x names (T151 s13)" do
    p = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant B\nA x<- A : m"))
    p.select { |l| l.starts_with?("line") && l.ends_with?(" w=2") }.should eq(["line 55.55,83.774 -> 65.55,93.774 w=2", "line 55.55,93.774 -> 65.55,83.774 w=2"])
    p.should contain("line 29.55,88.774 -> 58.55,88.774")
  end

  it "moves an edge message's label in with a circle at its edge end (T151 e02)" do
    p = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\n[o-> A : m"))
    p.should contain("ellipse cx=15.5 cy=75.024 rx=4 ry=4 w=1.5 fill=#000000")
    p.find! { |l| l.starts_with?("text x=") && l.ends_with?(" m") }.should start_with("text x=23 ")
  end

  it "draws a decorated self-message at an activation bar (b03; T156, render_selfbar_spec)" do
    ArrowEndsSpec.svg(ArrowEndsSpec.body("A -> A ++ : s\nA ->o A : t")).should start_with("<svg ")
  end
end

# 1.2026.8's return reuses the answered message's whole arrow, dotted and
# reversed (`CommandReturn.java:109-135 @ 149874a`; 08 A5b, T154).
# lane-puml-returnfix refused such a return (5d62fef2); lane-puml-
# arrowcolour draws it, each of these equal to the jar (probes r08,
# r11-r15, r17, r32, r36).
module ReturnRefusalSpec
  def self.layout(body : String) : PlantUML::Render::Layout
    PlantUML::Render::Layout.compute(PlantUML.parse(ArrowEndsSpec.body(body)))
  end
end

describe "a return answering a message with an arrow head other than ->" do
  {"full head, crossed"           => "A ->x B ++ : m\nreturn r",
   "half head"                    => "A -\\ B ++ : m\nreturn r",
   "async head"                   => "A ->> B ++ : m\nreturn r",
   "circle"                       => "A o-> B ++ : m\nreturn r",
   "both ways"                    => "A <-> B ++ : m\nreturn r",
   "edge, circle"                 => "participant A\n[->o A ++ : in\nreturn out",
   "no bar: the last one"         => "A ->x B : m\nreturn r",
   "answered crossed, near plain" => "A ->x B ++ : m\nA -> C : n\nreturn r"}.each do |family, body|
    it "is drawn with the answered message's arrow: #{family}" do
      ArrowEndsSpec.svg(ArrowEndsSpec.body(body)).should start_with("<svg ")
    end
  end

  {"A -> B ++ : m\nreturn r",
   "A <- A ++ : left\nreturn r",
   "A -> B ++ : m\nA ->x C : x\nreturn r",
   "A -> B ++ : m\nB -> C ++ : n\nreturn r1\nreturn r2"}.each do |body|
    it "draws a return answering a plain arrow: #{body.inspect}" do
      ArrowEndsSpec.svg(ArrowEndsSpec.body(body)).should start_with("<svg ")
    end
  end

  it "draws a decorated self-message at a bar and its return (r18)" do
    ArrowEndsSpec.svg(ArrowEndsSpec.body("A ->> A ++ : m\nreturn r")).should start_with("<svg ")
  end
end

# Plan 318: a short message, `?` for the edge's bracket, is the edge
# message drawn W from the lifeline instead of out to the border (08
# §8.6, T175). The transcripts are read out of 08, as T151's are.
describe "a short message (08 §8.6, T175)" do
  it "reads eleven T175 transcripts out of 08" do
    ArrowEndsSpec.transcripts("T175").map(&.name).should eq(%w(s01 s02 s03 s04 s23 s16 s11 s25 s29 s27 s36))
  end

  ArrowEndsSpec.transcripts("T175").each do |t|
    it "draws every primitive of #{t.name} (T175) as 1.2026.8 does, and nothing else" do
      want = t.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
      got = ArrowEndsSpec.prims(t.source)
      want.size.should eq(got.size)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "T175 #{t.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
    end
  end

  # The shaft of the one message in `participant A` / `participant B` /
  # `body`: its line, the lifelines left out.
  shaft = ->(body : String) do
    ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\n#{body}")).find! { |l| l.starts_with?("line ") && !l.includes?("dashed") }
  end

  it "ends a found short message W from the lifeline, where the bracket form runs to the border (T175 s01, s23; probes x40, x41)" do
    shaft.call("?-> B : in").should eq("line 19.108,75.774 -> 48.496,75.774")
    shaft.call("[-> B : in").should eq("line 10,75.774 -> 48.496,75.774")
  end

  it "moves the label in with a circle at the stub's end, by its inset 6 (T175 s11; probes x38, x39)" do
    label = ->(a : String) { ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\n#{a} B : m")).find!(&.ends_with?(" m")).split[1] }
    {label.call("?o->"), label.call("?->")}.should eq({"x=31.341", "x=25.341"})
  end

  it "still refuses one inside a group, as an edge message in a group is refused (T175 s19, s26)" do
    expect_raises(PlantUML::Render::Refused, /an end that is not a participant/) do
      ArrowEndsSpec.svg(ArrowEndsSpec.body("participant A\ngroup g\n?-> A : in\nend"))
    end
  end
end
