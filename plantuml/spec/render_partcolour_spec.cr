require "./spec_helper"
require "../src/plantuml/render"

# Plan 318: a participant's own colour (`participant A #red`) fills its
# head and footbox, over its kind's and its stereotype's skinparam (08
# §8.2, T178). The evidence is T178's transcripts, read out of 08 so that
# the spec stays the record: each lists every filled shape 1.2026.8
# draws, and the shard must draw the same, shape for shape.
module PartColourSpec
  record Transcript, name : String, source : String, fills : Array(String)

  def self.transcripts : Array(Transcript)
    text = File.read(Path[__DIR__, "..", "formal-spec", "08-layout.md"])
    section = text[/^### T178\..*?(?=^### |^## )/m]? || raise "08-layout.md has no T178"
    section.scan(/^```\n\$ java .*? < (\w+)\.puml.*?\n(@startuml.*?@enduml)\n--- fills[^\n]*\n(.*?)^```/m).map do |m|
      Transcript.new(m[1], m[2] + "\n", m[3].lines.map(&.chomp).reject(&.empty?))
    end
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # T178's reducer: every rect, ellipse, path and polygon but a
  # transparent one, as its kind, its fill as `#rrggbb` (or `none`), and
  # its first point.
  def self.fills(svg : String) : Array(String)
    out = [] of String
    svg.scan(/<(rect|ellipse|path|polygon)\b([^>]*?)\/?>/) do |m|
      a = {} of String => String
      m[2].scan(/([\w:-]+)="([^"]*)"/) { |q| a[q[1]] = q[2] }
      next if a["fill-opacity"]?.try(&.starts_with?('0'))
      point = if x = a["x"]? || a["cx"]?
                "#{x},#{a["y"]? || a["cy"]?}"
              elsif d = a["d"]?
                d[/\AM([\d.]+,[\d.]+)/, 1]
              else
                a["points"].split(',')[0, 2].join(',')
              end
      out << "#{m[1]} #{colour(a["fill"]? || "-")} #{point}"
    end
    out
  end

  def self.colour(c : String) : String
    c = c.downcase
    c.matches?(/\A#[0-9a-f]{3}\z/) ? "#" + c[1..].chars.map { |ch| "#{ch}#{ch}" }.join : c
  end

  # Within 0.0015, number for number (the shard writes 4 decimals).
  def self.close?(a : String, b : String) : Bool
    na, nb = a.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f), b.scan(/-?\d+(?:\.\d+)?/).map(&.[0].to_f)
    a.split(' ')[0, 2] == b.split(' ')[0, 2] && na.size == nb.size && na.zip(nb).all? { |x, y| (x - y).abs <= 0.0015 }
  end

  def self.body(b : String) : String
    "@startuml\n#{b}\n@enduml\n"
  end
end

describe "a participant's own colour (08 §8.2, T178)" do
  it "reads twelve T178 transcripts out of 08" do
    PartColourSpec.transcripts.map(&.name).should eq(%w(c09 c03 c04 c15 c05 c06 c12 c10 c23 c14 c16 c20))
  end

  PartColourSpec.transcripts.each do |t|
    it "fills every shape of #{t.name} (T178) as 1.2026.8 does, and draws no other" do
      got = PartColourSpec.fills(PartColourSpec.svg(t.source))
      got.size.should eq(t.fills.size)
      left = got.dup
      t.fills.each do |w|
        i = left.index { |g| PartColourSpec.close?(g, w) }
        fail "T178 #{t.name}: the shard fills no #{w.inspect}; it fills #{left.inspect}" unless i
        left.delete_at(i)
      end
    end
  end

  it "moves nothing: a coloured head has its uncoloured form's geometry (T178)" do
    strip = ->(s : String) { s.gsub(/ fill="[^"]*"/, "") }
    coloured = PartColourSpec.svg(PartColourSpec.body("participant A #red\nactor B #00F\nA -> B : m"))
    plain = PartColourSpec.svg(PartColourSpec.body("participant A\nactor B\nA -> B : m"))
    strip.call(coloured).should eq(strip.call(plain))
  end

  it "refuses a gradient by name, as quirk 42 does (T178 c22)" do
    expect_raises(PlantUML::Render::Refused, /a participant's colour #red-blue/) do
      PartColourSpec.svg(PartColourSpec.body("participant A #red-blue\nA -> A : m"))
    end
  end
end
