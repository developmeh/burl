require "./render_arrow_ends_spec"

# Plan 318, lane-puml-arrowcolour: a message's own colour and line style
# in its bracket (`-[#c,dashed]->`), and the arrow a return reuses, as
# 1.2026.8 draws them (08 A5b, T153, T154). Before 2026-10-15 every
# bracket was refused as "an arrow colour", the style-only ones (`[dotted]`,
# `[dashed]`, `[bold]`, `[hidden]`) included: a misnaming on master, since
# none of those is a colour.
module ArrowColourSpec
  def self.prims(body : String) : Array(String)
    ArrowEndsSpec.prims(ArrowEndsSpec.body(body))
  end

  def self.layout(body : String) : PlantUML::Render::Layout
    PlantUML::Render::Layout.compute(PlantUML.parse(ArrowEndsSpec.body(body)))
  end

  # The arrow's own strokes and fills, without the lifelines, boxes and text.
  def self.arrow(body : String) : Array(String)
    prims(body).select { |l| (l.starts_with?("line") && !l.includes?("dashed w=0.5")) || l.starts_with?("polygon") || l.starts_with?("ellipse") }
  end
end

describe "a message's own colour and its return (08 A5b, T153, T154)" do
  {"T153" => %w(a010 a013 a011 a012 a076 a106 a129 a133 a130), "T154" => %w(r01 r03 r08 r11)}.each do |t, names|
    it "reads #{t}'s transcripts out of 08" do
      ArrowEndsSpec.transcripts(t).map(&.name).should eq(names)
    end
  end

  (ArrowEndsSpec.transcripts("T153") + ArrowEndsSpec.transcripts("T154")).each do |t|
    # a133 holds a <style> block, which the shard refuses as a whole.
    next if t.name == "a133"
    it "draws every primitive of #{t.name} (T153, T154) as 1.2026.8 does, and nothing else" do
      want = t.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
      got = ArrowEndsSpec.prims(t.source)
      want.size.should eq(got.size)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "#{t.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
    end
  end

  # Each quirk on its own, so that a later "fix" of one goes red by name.
  it "paints every stroke and the head's fill, but keeps the circle's fill black and the label's colour (a010)" do
    a = ArrowColourSpec.arrow("A -[#red]->o B : m")
    a.find!(&.starts_with?("ellipse")).should end_with("w=1.5 s=#ff0000 fill=#000000")
    a.find!(&.starts_with?("polygon")).should end_with("s=#ff0000 fill=#ff0000")
    ArrowColourSpec.prims("A -[#red]->o B : m").find! { |l| l.starts_with?("text") && l.ends_with?(" m") }.should_not be_nil
    ArrowEndsSpec.svg(ArrowEndsSpec.body("A -[#red]->o B : m")).should contain(%(fill="#000000" font-family))
  end

  it "takes the last of two colours (a076)" do
    ArrowColourSpec.arrow("A -[#red,#blue]-> B : m").all?(&.includes?("s=#0000ff")).should be_true
  end

  it "beats skinparam ArrowColor, which still paints the uncoloured message (a129)" do
    a = ArrowColourSpec.arrow("skinparam ArrowColor blue\nA -[#red]-> B : m\nA -> B : plain")
    a.count(&.includes?("s=#ff0000")).should eq(2)
    a.count(&.includes?("s=#0000ff")).should eq(2)
  end

  it "maps the colour through monochrome (a130: #F00 -> #4C4C4C)" do
    ArrowColourSpec.arrow("skinparam monochrome true\nA -[#red]->o B : m").all?(&.includes?("s=#4c4c4c")).should be_true
  end

  it "fills a circle through monochrome: black under true, white under reverse (burl-ff, 2026-10-16)" do
    {"true" => "fill=#000000", "reverse" => "fill=#ffffff"}.each do |mode, fill|
      circles = ArrowColourSpec.arrow("skinparam monochrome #{mode}\nA ->o B : m\nA -[#red]->o B : n").select(&.starts_with?("ellipse"))
      circles.size.should eq(2)
      circles.all?(&.ends_with?(fill)).should be_true
    end
  end

  it "draws #transparent as no stroke and an unfilled head (a106)" do
    ArrowColourSpec.arrow("A -[#transparent]-> B : m").all? { |l| l.includes?("s=none") }.should be_true
  end

  it "gives a return its message's colour, each nested return its own, and return #c its own (r01, r03, r16)" do
    ArrowColourSpec.arrow("A -[#red]> B ++ : m\nreturn r").all?(&.includes?("s=#ff0000")).should be_true
    two = ArrowColourSpec.arrow("A -[#red]> B ++ : m\nA -[#blue]> B ++ : n\nreturn r1\nreturn r2")
    {two.count(&.includes?("s=#ff0000")), two.count(&.includes?("s=#0000ff"))}.should eq({4, 4})
    ArrowColourSpec.arrow("A -> B ++ : m\nreturn #red r").count(&.includes?("s=#ff0000")).should eq(2)
  end

  it "gives a return its message's ends: a cross at the caller (r08)" do
    ArrowColourSpec.arrow("A ->x B ++ : m\nreturn r").count(&.ends_with?(" w=2")).should eq(4)
  end

  it "draws [bold] exactly as no bracket: bold is a no-op on 1.2026.8 (s16, s17)" do
    ArrowColourSpec.prims("A -[bold]> B : m").should eq(ArrowColourSpec.prims("A -> B : m"))
    ArrowColourSpec.prims("skinparam ArrowThickness 3\nA -[bold]-> B : m").should eq(ArrowColourSpec.prims("skinparam ArrowThickness 3\nA --> B : m"))
  end

  it "draws [dotted] and [dashed] dotted (s01-s10)" do
    {"A -[dotted]> B : m", "A -[dashed]> B : m"}.each do |body|
      ArrowColourSpec.arrow(body).find!(&.starts_with?("line")).should contain("dashed")
    end
  end

  it "still refuses [hidden], now under its own name rather than as a colour (s18, s19)" do
    {"A -[hidden]> B : m\nA -> B : n", "A -[#red,hidden]> B : m"}.each do |body|
      ex = expect_raises(PlantUML::Render::Refused) { ArrowColourSpec.layout(body) }
      ex.construct.should eq("a hidden arrow")
      ex.line_number.should eq(3)
    end
  end
end
