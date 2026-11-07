require "./spec_helper"
require "../src/plantuml/render"
require "../src/plantuml/pdf"
require "../src/plantuml/png"

# An OpenIconic icon, `<&name>`, in a label and a note (formal-spec 11
# S13). The evidence is T13's blocks, read out of 11 so that the spec
# stays the record: each is 1.2026.8's own SVG reduced to its canvas, its
# icon paths and its texts, and the shard's SVG reduced the same way must
# match it, line for line.
module IconSpec
  record Transcript, name : String, source : String, lines : Array(String)

  def self.transcripts : Array(Transcript)
    text = File.read(Path[__DIR__, "..", "formal-spec", "11-creole.md"])
    section = text[/^### T13\..*?(?=^### |^## )/m]? || raise "11-creole.md has no T13"
    section.scan(/^`(p\d+)`, source:\n\n```\n(.*?)```\n\n```\n(.*?)```/m).map do |m|
      Transcript.new(m[1], "@startuml\n#{m[2]}@enduml\n", m[3].lines.map(&.strip).reject(&.empty?))
    end
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.doc(source : String) : PlantUML::Render::DL::Document
    PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # T13's reducer (`tr.pl`): the canvas, then in document order every
  # path with a fill and no style, and every text but the heads' 14-point
  # names. Colours are long lower-case hex and a U+00A0 is `<NBSP>`, as
  # the shard and the jar write them differently.
  def self.reduce(svg : String) : Array(String)
    w = svg[/<svg\b[^>]*? width="([\d.]+)px"/, 1]
    h = svg[/<svg\b[^>]*? height="([\d.]+)px"/, 1]
    out = ["canvas #{w} x #{h}"]
    svg.scan(/<(path|text)\b([^>]*)>(?:([^<]*)<\/text>)?/) do |m|
      a = {} of String => String
      m[2].scan(/([\w:-]+)="([^"]*)"/) { |q| a[q[1]] = q[2] }
      if m[1] == "path"
        next if a.has_key?("style") || !a.has_key?("fill")
        out << "path fill=#{long(a["fill"])} #{a["d"]}"
        next
      end
      t = (m[3]? || "").gsub("&#160;", "<NBSP>").gsub(' ', "<NBSP>")
      next if a["font-size"] == "14" && t.in?("A", "B")
      f = (a["font-weight"]? == "700" ? "B" : "") + (a["font-style"]? == "italic" ? "I" : "")
      out << %(text x=#{a["x"]} y=#{a["y"]} #{a["font-size"]} #{f.empty? ? "-" : f} tl=#{a["textLength"]? || "-"} "#{t}")
    end
    out
  end

  def self.long(c : String) : String
    c = c.downcase
    c.size == 4 ? "#" + c[1..].chars.map { |ch| "#{ch}#{ch}" }.join : c
  end

  # Within 0.0015, number for number, the rest of the line exactly. A
  # `textLength` the jar does not write is not compared: the shard writes
  # one on a single character (formal-spec 11 S2; backlog, VS).
  def self.close?(want : String, have : String) : Bool
    want, have = want.sub(/ tl=-/, ""), have.sub(/ tl=[\d.]+(?= ")/, "") if want.includes?(" tl=-")
    num = /-?\d+(?:\.\d+)?/
    return false unless want.gsub(num, "#") == have.gsub(num, "#")
    a, b = want.scan(num).map(&.[0].to_f), have.scan(num).map(&.[0].to_f)
    a.size == b.size && a.zip(b).all? { |x, y| (x - y).abs <= 0.0015 }
  end

  # The icon's box in a reduced line: its left, top and bottom, from the
  # star's path (its top point is 4 factors in, its two lowest at 8 down).
  def self.star(lines : Array(String)) : {Float64, Float64, Float64}
    path = lines.find(&.starts_with?("path")) || raise "no icon drawn"
    xs = path.scan(/(-?[\d.]+),(-?[\d.]+)/).map { |m| {m[1].to_f, m[2].to_f} }
    {xs.min_of(&.[0]), xs.min_of(&.[1]), xs.max_of(&.[1])}
  end

  def self.baseline(lines : Array(String), text : String) : {Float64, Float64}
    l = lines.find(&.ends_with?(%("#{text}"))) || raise "no text #{text}"
    {l[%r{ x=([\d.]+)}, 1].to_f, l[%r{ y=([\d.]+)}, 1].to_f}
  end
end

describe "an OpenIconic icon (formal-spec 11 S13, T13)" do
  transcripts = IconSpec.transcripts

  it "reads every block T13 shows" do
    transcripts.size.should eq 28
    transcripts.count { |t| t.lines.any?(&.starts_with?("path")) }.should eq 25
  end

  transcripts.each do |t|
    it "draws #{t.name} as 1.2026.8 does" do
      got = IconSpec.reduce(IconSpec.svg(t.source))
      bad = t.lines.zip?(got).reject { |want, have| have && IconSpec.close?(want, have) }
      if !bad.empty? || got.size != t.lines.size
        fail "#{t.name}: want\n#{t.lines.join('\n')}\ngot\n#{got.join('\n')}"
      end
    end
  end

  # The rules T13's numbers come from, at 13, 20 and 24 points: the factor
  # is size / 12, the icon 8 factors square in a box 2 wider, its bottom
  # 0.516 factors below the baseline.
  {13.0 => "A -> B : <&star> icon",
   20.0 => "A -> B : <&star> icon",
   24.0 => "A -> B : <size:24><&star> icon</size>"}.each do |size, line|
    it "sizes and places the icon by its factor at #{size.to_i} points" do
      head = size == 20.0 ? "skinparam arrowFontSize 20\n" : ""
      lines = IconSpec.reduce(IconSpec.svg("@startuml\n#{head}participant A\nparticipant B\n#{line}\n@enduml\n"))
      f = size / 12
      left, top, bottom = IconSpec.star(lines)
      x, base = IconSpec.baseline(lines, "icon")
      (bottom - top).should be_close(8 * f, 0.002)
      (bottom - base).should be_close(0.516 * f, 0.002)
      # The label starts at 28.473; `icon` is a space past the icon's box.
      (x - 28.473 - PlantUML::Render::TableMeasure.default.width(" ", size)).should be_close(8 * f + 2, 0.002)
      left.should be_close(28.473 + 1, 0.002)
    end
  end

  it "makes a line of icons alone the icon's height, 9.04 short of a line of text" do
    text = IconSpec.reduce(IconSpec.svg("@startuml\nA -> B : x\n@enduml\n")).first
    icon = IconSpec.reduce(IconSpec.svg("@startuml\nA -> B : <&star>\n@enduml\n")).first
    text.should eq "canvas 77 x 138"
    icon.should eq "canvas 78 x 129"
  end

  it "draws an unknown name as nothing, no wider than nothing" do
    plain = IconSpec.reduce(IconSpec.svg("@startuml\nA -> B : x icon\n@enduml\n"))
    {"<&nosuchicon>", "<&Star>"}.each do |name|
      lines = IconSpec.reduce(IconSpec.svg("@startuml\nA -> B : #{name} icon\n@enduml\n"))
      lines.none?(&.starts_with?("path")).should be_true
      IconSpec.baseline(lines, "icon")[0].should be_close(28.473 + 3.38, 0.002)
    end
    plain.should_not be_empty
  end

  it "leaves bold and italic off the icon" do
    plain, bold, italic = {"<&star> icon", "**<&star> icon**", "<i><&star> icon</i>"}.map do |l|
      IconSpec.star(IconSpec.reduce(IconSpec.svg("@startuml\nA -> B : #{l}\n@enduml\n")))
    end
    bold.should eq plain
    italic.should eq plain
  end

  it "fills the icon in the label's and the note's font colour" do
    label = IconSpec.reduce(IconSpec.svg("@startuml\nskinparam arrowFontColor #FF0000\nA -> B : <&star> icon\n@enduml\n"))
    note = IconSpec.reduce(IconSpec.svg("@startuml\nskinparam noteFontColor #0000FF\nnote over A : <&star> icon\n@enduml\n"))
    label.find(&.starts_with?("path")).not_nil!.should start_with "path fill=#ff0000 "
    note.find(&.starts_with?("path")).not_nil!.should start_with "path fill=#0000ff "
  end

  {"title <&star> T\nA -> B : m"                        => "an OpenIconic icon in a title",
   "participant \"<&star> A\" as A\nA -> B : m"         => "an OpenIconic icon in a participant name",
   "box \"<&star> b\"\nparticipant A\nend box"          => "an OpenIconic icon in a box title",
   "group <&star> g\nA -> B : m\nend"                   => "an OpenIconic icon in a group label",
   "alt a\nA -> B : m\nelse <&star> e\nA -> B : n\nend" => "an OpenIconic icon in an else label",
   "A -> B : m\n== <&star> d =="                        => "an OpenIconic icon in a divider",
   "A -> B : <&star{scale=2}> icon"                     => "an OpenIconic icon with a colour or a scale in a label",
   "A -> B : <#green&star> icon"                        => "an OpenIconic icon with a colour or a scale in a label",
   "note over A : <&star,color=blue> icon"              => "an OpenIconic icon with a colour or a scale in a note",
   "autonumber\nA -> B : <&star>"                       => "an OpenIconic icon alone on a line of a numbered label"}.each do |body, construct|
    it "refuses #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { IconSpec.svg("@startuml\n#{body}\n@enduml\n") }
    end
  end

  it "draws an icon of lines and curves in PNG and PDF, and refuses one with an arc by name" do
    star = IconSpec.doc("@startuml\nA -> B : <&star> <&aperture>\n@enduml\n")
    PlantUML::PNG.from_list(star).size.should be > 0
    PlantUML::PDF.from_list(star).size.should be > 0
    beaker = IconSpec.doc("@startuml\nA -> B : <&beaker> icon\n@enduml\n")
    expect_raises(PlantUML::PNG::NotDrawn, "the OpenIconic icon <&beaker>, whose path has an arc") { PlantUML::PNG.from_list(beaker) }
    expect_raises(PlantUML::PDF::NotDrawn, "the OpenIconic icon <&beaker>, whose path has an arc") { PlantUML::PDF.from_list(beaker) }
  end

  it "holds every icon in the jar, 21 of them with an arc" do
    icons = PlantUML::Render::OpenIconic.icons
    icons.size.should eq 223
    icons.count { |_, segs| segs.any?(&.op.==('A')) }.should eq 21
    icons["star"].map(&.op).join.should eq "MLLLLLLLLLLZ"
  end
end
