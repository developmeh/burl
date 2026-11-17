require "./spec_helper"
require "./svg_geometry"
require "../src/plantuml/render"

# The chrome's colour: `defaultFontColor` and each element's own
# `titleFontColor`, `captionFontColor`, `headerFontColor` and
# `footerFontColor` reach the title, caption, header and footer wherever
# they are written, the last of the two written winning (07 T141; plan
# 318, lane-puml-chromecolor). Each fixture is the picture oracle's own SVG
# (`fixtures/render/oracle/chrome-col-*.svg` beside its `.puml`, recorded
# 2026-11-07 from the jar, sha256 5e1ecfa8…c462, file mode), compared for
# geometry and for paint. In a name, `d` is `defaultFontColor #FF0000`,
# `k` the element's key at `#00AA00`, `c` the chrome line, `l` a key
# written last, and `plain` a probe with no colour key.
private def chrome_colour_svg(name : String, page : Int32 = 0) : String
  source = File.read(Path[__DIR__, "fixtures", "render", "oracle", "chrome-col-#{name}.puml"])
  PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source), page: page))
end

private def chrome_colour_fixture(name : String) : String
  File.read(Path[__DIR__, "fixtures", "render", "oracle", "chrome-col-#{name}.svg"])
end

# The fill and weight of every drawn element, in order. 1.2026.8 shortens
# a colour to three digits where it can (`#F00`) and the shard writes six
# (`#FF0000`), so a three-digit fill is spelled out to six; the colour is
# unchanged. `SvgGeometry.paint_difference` also compares `font-family`,
# which 1.2026.8 does not write, so it cannot read these fixtures.
private def chrome_colour_paint(nodes : Array(OracleSvg::Node)) : Array({String, String, String?, String?})
  nodes.map do |n|
    fill = n["fill"]?.try { |f| f.sub(/\A#([0-9A-Fa-f])([0-9A-Fa-f])([0-9A-Fa-f])\z/) { "##{$1 * 2}#{$2 * 2}#{$3 * 2}" }.upcase }
    {n.name, n.text, fill, n["font-weight"]?}
  end
end

# `drop_body_frames: true` reads the fixture without the body rect
# 1.2026.8 draws for each group (`SvgGeometry.without_body_frames`).
private def chrome_colour_paint_difference(fixture : String, svg : String, drop_body_frames : Bool = false) : String?
  a = chrome_colour_paint(drop_body_frames ? SvgGeometry.without_body_frames(fixture) : SvgGeometry.elements(fixture))
  b = chrome_colour_paint(SvgGeometry.elements(svg))
  return "#{a.size} drawn elements against #{b.size}" unless a.size == b.size
  a.zip(b).each_with_index { |(p, q), i| return "element #{i}: #{p} against #{q}" unless p == q }
  nil
end

private def chrome_colour_differs(fixture : String, svg : String, drop_body_frames : Bool = false) : String?
  SvgGeometry.difference(fixture, svg, drop_body_frames) || SvgGeometry.size_difference(fixture, svg, drop_body_frames) ||
    chrome_colour_paint_difference(fixture, svg, drop_body_frames)
end

# The chrome groups an SVG writes, by class, in order.
private def chrome_colour_groups(svg : String) : Array(String)
  svg.scan(/<g class="(title|header|footer|caption)"/).map(&.[1])
end

# A chrome colour of `transparent`, `none` or `background` (all three read
# as no paint by `Colour.parse`): 1.2026.8 writes no text and no group for
# that line, and keeps its room, so the canvas is the coloured line's size
# (07 T141; burl-support F1, probe a19).
describe "a chrome line with no paint, as the oracle draws it" do
  names = %w(title header footer caption).flat_map do |e|
    %w(k-transparent k-none k-background dk-transparent kd-transparent k-transparent-mono).map { |v| "#{e}-#{v}" }
  end + %w(tblock-k-transparent) +
          %w(title header footer caption).flat_map { |e| %w(transparent none background).map { |v| "#{e}-d-#{v}" } }
  names.each do |name|
    it "draws chrome-col-#{name} as the oracle does" do
      chrome_colour_differs(chrome_colour_fixture(name), chrome_colour_svg(name)).should be_nil
    end
  end

  it "draws page 2 of chrome-col-np-k-transparent as the oracle does" do
    chrome_colour_differs(chrome_colour_fixture("np-k-transparent-page2"), chrome_colour_svg("np-k-transparent", page: 1)).should be_nil
  end

  # Named so CONFORMANCE.md can cite it.
  it "writes nothing for a chrome line whose FontColor key is transparent, none or background" do
    %w(title header footer caption).each do |e|
      %w(transparent none background).each do |v|
        name = "#{e}-k-#{v}"
        svg = chrome_colour_svg(name)
        chrome_colour_groups(svg).should eq([] of String)
        SvgGeometry.size_difference(chrome_colour_fixture(name), svg).should be_nil
      end
    end
  end

  # Of the two keys, the one written last still wins: red then
  # `transparent` writes nothing, and `transparent` then red draws #F00.
  it "lets the last written of defaultFontColor and its own key decide whether a chrome line is written" do
    %w(title header footer caption).each do |e|
      chrome_colour_groups(chrome_colour_svg("#{e}-dk-transparent")).should eq([] of String)
      chrome_colour_groups(chrome_colour_svg("#{e}-kd-transparent")).should eq([e])
    end
  end
end

private def chrome_colour_layout(body : String) : PlantUML::Render::Layout
  PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n"))
end

private def chrome_colour_page(body : String) : String
  PlantUML::Render::Svg.render(chrome_colour_layout(body))
end

# The texts an SVG writes, in order.
private def chrome_colour_texts(svg : String) : Array(String)
  svg.scan(/<text[^>]*>([^<]*)<\/text>/).map(&.[1])
end

private def nofill_svg(name : String) : String
  source = File.read(Path[__DIR__, "fixtures", "render", "oracle", "nofill-#{name}.puml"])
  PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
end

private def nofill_fixture(name : String) : String
  File.read(Path[__DIR__, "fixtures", "render", "oracle", "nofill-#{name}.svg"])
end

# Outside the chrome, a text whose colour is no paint is not written
# either, and keeps its room (`Draw.text`). Each fixture is 1.2026.8's own
# SVG (`fixtures/render/oracle/nofill-*.svg` beside its `.puml`, recorded
# 2026-11-07 from the jar, file mode, teoz), one per kind of text: heads
# and feet, a stereotype, message labels (a return and a self message
# among them), notes, the legend, group labels, a divider, a delay, a ref,
# a box title, autonumber, two-line names and labels, and an OpenIconic
# icon in a message label and a note. In a name, `d` is
# `defaultFontColor`, `k` the kind's own key (`a` an actor's, `n` the
# note's beside a message), and `s` or `sh` its `sequence…FontColor` key.
# Groups have no `else`, which `SvgGeometry.difference` misreads (plan 318,
# Instruments).
describe "a text other than the chrome's with no paint, as the oracle draws it" do
  kinds = %w(head stereo msg note legend group divider delay ref box auto multi icon)
  names = kinds.map { |k| "#{k}-d-transparent" } +
          %w(msg head).flat_map { |k| %w(none background).map { |v| "#{k}-d-#{v}" } } +
          %w(head-k head-a stereo-k msg-k note-k legend-k icon-k icon-n
            group-s group-sh divider-s delay-s ref-s box-s).map { |k| "#{k}-transparent" }
  names.each do |name|
    it "draws nofill-#{name} as the oracle does" do
      chrome_colour_differs(nofill_fixture(name), nofill_svg(name), name.starts_with?("group")).should be_nil
    end
  end

  # The absence controls: the same diagrams with a colour still draw
  # every text, in that colour.
  (kinds.map { |k| "#{k}-d-red" } + %w(group-s divider-s delay-s ref-s box-s).map { |k| "#{k}-red" } + %w(group-sh-red)).each do |name|
    it "draws nofill-#{name} as the oracle does" do
      chrome_colour_differs(nofill_fixture(name), nofill_svg(name), name.starts_with?("group")).should be_nil
    end
  end

  # Named so CONFORMANCE.md can cite it.
  it "writes no text whose colour is transparent, none or background, and keeps its room" do
    %w(transparent none background).each do |v|
      name = "msg-d-#{v}"
      svg = nofill_svg(name)
      chrome_colour_texts(svg).should eq([] of String)
      SvgGeometry.size_difference(nofill_fixture(name), svg).should be_nil
    end
    chrome_colour_texts(nofill_svg("msg-d-red")).should eq(%w(A B A B) + ["hello world", "back", "self"])
  end

  # Named so CONFORMANCE.md can cite it. The icon is the one part of a run
  # 1.2026.8 still writes: its path, with fill="none".
  it "still draws an OpenIconic icon whose colour is no paint, with fill none" do
    icons = ->(svg : String) { svg.scan(/<path d="M[^"]*" fill="([^"]*)"\/>/).map(&.[1]) }
    icons.call(nofill_svg("icon-d-transparent")).should eq(%w(none none))
    icons.call(nofill_svg("icon-d-red")).should eq(%w(#FF0000 #FF0000))
  end

  # burl-support's t_default_then_title and t_title_then_default: of
  # defaultFontColor and titleFontColor the title takes the last written,
  # and every other text takes defaultFontColor.
  it "writes only the coloured title beside defaultFontColor transparent, in both orders" do
    chrome_colour_texts(chrome_colour_page("skinparam defaultFontColor transparent\nskinparam titleFontColor #0000FF\ntitle T\nparticipant A\nA -> B : m")).should eq(["T"])
    chrome_colour_texts(chrome_colour_page("skinparam titleFontColor #0000FF\nskinparam defaultFontColor transparent\ntitle T\nparticipant A\nA -> B : m")).should eq([] of String)
  end
end

describe "the chrome's colour, as the oracle draws it" do
  names = %w(title header footer caption).flat_map { |e| %w(plain d cd kl dk kd monod).map { |v| "#{e}-#{v}" } } +
          %w(title-k title-cdk title-ckd title-dkl title-mono2 all-rev all-revd tblock-d)
  names.each do |name|
    it "draws chrome-col-#{name} as the oracle does" do
      chrome_colour_differs(chrome_colour_fixture(name), chrome_colour_svg(name)).should be_nil
    end
  end

  # A newpage's title takes the keys as the first page's does, a key
  # written after the newpage included.
  %w(np-cd np-kl np-kd).each do |name|
    it "draws page 2 of chrome-col-#{name} as the oracle does" do
      chrome_colour_differs(chrome_colour_fixture("#{name}-page2"), chrome_colour_svg(name, page: 1)).should be_nil
    end
  end

  # Named so CONFORMANCE.md can cite them.
  it "colours each chrome line with defaultFontColor, written before it or after it" do
    %w(title header footer caption).each do |e|
      %w(d cd).each { |v| chrome_colour_differs(chrome_colour_fixture("#{e}-#{v}"), chrome_colour_svg("#{e}-#{v}")).should be_nil }
    end
  end

  it "colours each chrome line with the last written of defaultFontColor and its own FontColor key" do
    %w(title header footer caption).each do |e|
      %w(dk kd).each { |v| chrome_colour_differs(chrome_colour_fixture("#{e}-#{v}"), chrome_colour_svg("#{e}-#{v}")).should be_nil }
    end
  end

  # The control: each fixture's chrome paint is not the default's, so the
  # comparisons above can fail on paint alone.
  it "tells a coloured chrome line from the same line uncoloured" do
    %w(title header footer caption).each do |e|
      plain = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(
        "@startuml\n#{e} #{e[0].upcase}\nparticipant A\nA -> B : m\nskinparam #{e}FontColor #000001\n@enduml\n")))
      SvgGeometry.difference(chrome_colour_fixture("#{e}-kl"), plain).should be_nil
      chrome_colour_paint_difference(chrome_colour_fixture("#{e}-kl"), plain).should_not be_nil
    end
  end

  # `SkinPosition` locates no chrome line (`SkinPosition.first` finds none
  # for "title"), so a chrome key is never refused whatever its row says.
  # The row records the jar's class, and is pinned here so that it cannot
  # drift to `positional` unnoticed.
  it "classes the four chrome colour keys global, as 1.2026.8 applies them" do
    %w(titlefontcolor captionfontcolor headerfontcolor footerfontcolor).each do |k|
      PlantUML::Render::SkinPosition::CLASSES[k]?.should eq("global")
    end
  end

  # `defaultFontColor` is `partial`: written after the chrome line alone it
  # draws (the `cd` fixtures above), and written after a participant it is
  # refused, as notefill's rule refuses it on every other element.
  it "still refuses defaultFontColor written after a participant, with chrome" do
    expect_raises(PlantUML::Render::Refused, "skinparam defaultFontColor written after the participant") do
      PlantUML::Render::Layout.compute(PlantUML.parse(
        "@startuml\ntitle T\nparticipant A\nA -> B : m\nskinparam defaultFontColor #FF0000\n@enduml\n"))
    end
  end

  it "still refuses the chrome's other font keys by name" do
    {"titleFontStyle italic", "headerFontSize 12", "captionFontName Hack"}.each do |kv|
      expect_raises(PlantUML::Render::Refused, "skinparam #{kv.split(' ').first}") do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nskinparam #{kv}\ntitle T\nheader H\ncaption C\nA -> B : m\n@enduml\n"))
      end
    end
  end
end
