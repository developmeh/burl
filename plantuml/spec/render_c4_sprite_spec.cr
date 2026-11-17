require "./spec_helper"
require "compress/zlib"
require "base64"
require "../src/plantuml/render"
require "./svg_geometry"

# A C4 sprite, `<$person>`, in a participant's name, as 1.2026.8 draws it
# (plan 318, C4's next gate; formal-spec 11 S15, T15): an `<image>` whose PNG
# is the sprite's 16 grey levels coloured from the head's fill to its name's
# colour and scaled bilinearly by the name's size over 13. Each fixture is the
# picture oracle's own SVG (`oracle/sprite-*`, recorded 2026-11-07, the jar at
# `149874a` under the oracle's fonts). `SvgGeometry` does not read an
# `<image>`, so each page is compared twice: its other shapes and text by
# geometry, and each image by its size, place and decoded pixels.
module C4SpriteSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  record Img, w : Int32, h : Int32, x : Float64, y : Float64, rgba : Bytes

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.source(file : String) : String
    File.read(DIR / "#{file}.puml")
  end

  # Every `<image>` of a page, its attributes read by name (the jar and
  # the shard write them in different orders).
  def self.images(svg : String) : Array(Img)
    svg.scan(/<image\b([^>]*)>/).map do |m|
      a = ->(k : String) { m[1][/\s#{k}="([^"]*)"/, 1] }
      Img.new(a.call("width").to_i, a.call("height").to_i, a.call("x").to_f, a.call("y").to_f, rgba(a.call("xlink:href")))
    end
  end

  # An 8-bit RGBA PNG's pixels. The jar writes every row unfiltered
  # (`ImageIO` at zlib level 4, measured), and so does the shard.
  def self.rgba(href : String) : Bytes
    png = Base64.decode(href.lchop("data:image/png;base64,"))
    png[0, 8].should eq(Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    w = IO::ByteFormat::BigEndian.decode(UInt32, png[16, 4]).to_i
    h = IO::ByteFormat::BigEndian.decode(UInt32, png[20, 4]).to_i
    png[24, 5].should eq(Bytes[8, 6, 0, 0, 0])
    idat = IO::Memory.new
    o = 8
    while o < png.size
      len = IO::ByteFormat::BigEndian.decode(UInt32, png[o, 4]).to_i
      idat.write(png[o + 8, len]) if String.new(png[o + 4, 4]) == "IDAT"
      o += 12 + len
    end
    raw = Compress::Zlib::Reader.open(IO::Memory.new(idat.to_slice), &.getb_to_end)
    raw.size.should eq((w * 4 + 1) * h)
    px = Bytes.new(w * h * 4)
    h.times do |y|
      raw[y * (w * 4 + 1)].should eq(0)
      raw[y * (w * 4 + 1) + 1, w * 4].copy_to(px + y * w * 4)
    end
    px
  end

  # The shard's page for `file` against the jar's: nil when they agree.
  def self.difference(file : String) : String?
    o = File.read(DIR / "#{file}.svg")
    s = svg(source(file))
    SvgGeometry.difference(o, s).try { |d| return d }
    SvgGeometry.size_difference(o, s).try { |d| return d }
    a, b = images(o), images(s)
    return "#{a.size} images in 1.2026.8's page, #{b.size} in burl's" unless a.size == b.size
    a.zip(b).each_with_index do |(p, q), i|
      return "image #{i}: #{q.w}x#{q.h} for #{p.w}x#{p.h}" unless p.w == q.w && p.h == q.h
      return "image #{i}: at #{q.x},#{q.y} for #{p.x},#{p.y}" unless (p.x - q.x).abs <= 0.002 && (p.y - q.y).abs <= 0.002
      return "image #{i}: its pixels differ" unless p.rgba == q.rgba
    end
    nil
  end
end

describe "a C4 sprite in a participant's name" do
  {
    "sprite-person-c4"          => 1, # Person, on C4's #08427B in #FFF (c4-min's head)
    "sprite-person-ext-c4"      => 1, # Person_Ext, #686868
    "sprite-person2-robots-c4"  => 3, # $sprite="person2", "robot", "robot2"
    "sprite-plain"              => 2, # no C4 skin: #E2E2F0 in black, head and footbox
    "sprite-inline-colour"      => 2, # `#FF0000` on the participant
    "sprite-name-size-20"       => 2, # 20 points: 74 px from 48, in #00FF00
    "sprite-transparent-fill"   => 2, # `#transparent`: the sprite is shaded from white
    "sprite-declared-after-use" => 2, # the declaration below the head still counts
    "sprite-redeclared"         => 2, # `$p` declared person, then robot: robot draws
    "sprite-undeclared"         => 0, # `<$nope>` draws nothing; its line is one blank
  }.each do |file, count|
    it "draws #{file} as the oracle does" do
      C4SpriteSpec.images(File.read(C4SpriteSpec::DIR / "#{file}.svg")).size.should eq(count)
      C4SpriteSpec.difference(file).should be_nil
    end
  end

  it "is the redeclared sprite, not the first" do
    robot = C4SpriteSpec.images(C4SpriteSpec.svg(C4SpriteSpec.source("sprite-redeclared")))
    person = C4SpriteSpec.images(C4SpriteSpec.svg(C4SpriteSpec.source("sprite-plain")))
    robot.first.rgba.should_not eq(person.first.rgba)
  end

  d = "sprite $person #c4#c4_context:person\n"
  {
    "participant \"<$person,scale=.25>\\nU\" as u"      => "a C4 sprite with a colour or a scale in a participant name",
    "participant \"<$person{scale=2}>\\nU\" as u"       => "a C4 sprite with a colour or a scale in a participant name",
    "participant \"<#red$person>\\nU\" as u"            => "a C4 sprite with a colour or a scale in a participant name",
    "participant \"<$person> U\" as u"                  => "a C4 sprite beside text or inside creole in a participant name",
    "participant \"<b><$person></b>\\nU\" as u"         => "a C4 sprite beside text or inside creole in a participant name",
    "participant \"== <$person>\" as u"                 => "creole inside a heading in a participant name",
    "actor \"<$person>\\nU\" as u"                      => "a C4 sprite in the name of an actor",
    "collections \"<$person>\\nU\" as u"                => "a C4 sprite in the name of a collections",
    "participant A\nA -> A : <$person>"                 => "a C4 sprite in a label",
    "participant A\nnote over A : <$person>"            => "a C4 sprite in a note",
    "box \"<$person>\"\nparticipant A\nend box"         => "a C4 sprite in a box title",
    "skinparam dpi 192\nparticipant \"<$person>\" as u" => "the C4 sprite <$person> on a page drawn larger",
  }.each do |body, refusal|
    it "refuses #{refusal}: #{body.lines.last}" do
      expect_raises(PlantUML::Render::Refused, refusal) { C4SpriteSpec.svg("@startuml\n#{d}#{body}\n@enduml\n") }
    end
  end
end

describe PlantUML::Render::Bilinear do
  # Java2D's own results (tools/c4-sprites/Bilinear.java, seed 7), each
  # pixel matched exactly.
  it "scales as AffineTransformOp's TYPE_BILINEAR does" do
    n = 0
    File.each_line(Path[__DIR__, "fixtures", "bilinear-cases.txt"]) do |line|
      a, b = line.split(" | ")
      f, g = a.split(' '), b.split(' ')
      s = f[2].to_u64(16).unsafe_as(Float64)
      got, w, h = PlantUML::Render::Bilinear.scale(f[3..].map(&.to_u32(16)), f[0].to_i, f[1].to_i, s)
      {w, h}.should eq({g[0].to_i, g[1].to_i})
      got.should eq(g[2..].map(&.to_u32(16)))
      n += 1
    end
    n.should eq(120)
  end
end

describe PlantUML::Render::Sprite do
  it "holds C4's four sprites, 48 by 48, as the jar's stdlib does" do
    PlantUML::Render::Sprite.greys.keys.sort.should eq(%w(person person2 robot robot2))
    PlantUML::Render::Sprite.greys.each_value do |g|
      {g.width, g.height, g.levels.size}.should eq({48, 48, 2304})
      g.levels.max.should be <= 15
    end
  end
end
