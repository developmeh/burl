require "./spec_helper"
require "./svg_geometry"
require "../src/plantuml/render"

# The chrome's colour: `defaultFontColor` and each element's own
# `titleFontColor`, `captionFontColor`, `headerFontColor` and
# `footerFontColor` reach the title, caption, header and footer wherever
# they are written, the last of the two written winning (07 T141; plan
# 318, lane-puml-chromecolor). Each fixture is 1.2026.8's own SVG
# (`fixtures/render/o8/chrome-col-*.svg` beside its `.puml`, recorded
# 2026-11-07 from the jar, sha256 5e1ecfa8…c462, file mode), compared for
# geometry and for paint. In a name, `d` is `defaultFontColor #FF0000`,
# `k` the element's key at `#00AA00`, `c` the chrome line, `l` a key
# written last, and `plain` a probe with no colour key.
private def chrome_colour_svg(name : String, page : Int32 = 0) : String
  source = File.read(Path[__DIR__, "fixtures", "render", "o8", "chrome-col-#{name}.puml"])
  PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source), page: page))
end

private def chrome_colour_fixture(name : String) : String
  File.read(Path[__DIR__, "fixtures", "render", "o8", "chrome-col-#{name}.svg"])
end

# The fill and weight of every drawn element, in order. 1.2026.8 shortens
# a colour to three digits where it can (`#F00`) and the shard writes six
# (`#FF0000`), so a three-digit fill is spelled out to six; the colour is
# unchanged. `SvgGeometry.paint_difference` also compares `font-family`,
# which 1.2026.8 does not write, so it cannot read these fixtures.
private def chrome_colour_paint(svg : String) : Array({String, String, String?, String?})
  SvgGeometry.elements(svg).map do |n|
    fill = n["fill"]?.try { |f| f.sub(/\A#([0-9A-Fa-f])([0-9A-Fa-f])([0-9A-Fa-f])\z/) { "##{$1 * 2}#{$2 * 2}#{$3 * 2}" }.upcase }
    {n.name, n.text, fill, n["font-weight"]?}
  end
end

private def chrome_colour_paint_difference(fixture : String, svg : String) : String?
  a, b = chrome_colour_paint(fixture), chrome_colour_paint(svg)
  return "#{a.size} drawn elements against #{b.size}" unless a.size == b.size
  a.zip(b).each_with_index { |(p, q), i| return "element #{i}: #{p} against #{q}" unless p == q }
  nil
end

private def chrome_colour_differs(fixture : String, svg : String) : String?
  SvgGeometry.difference(fixture, svg) || SvgGeometry.size_difference(fixture, svg) ||
    chrome_colour_paint_difference(fixture, svg)
end

# The chrome groups an SVG writes, by class, in order.
private def chrome_colour_groups(svg : String) : Array(String)
  svg.scan(/<g class="(title|header|footer|caption)"/).map(&.[1])
end

# A chrome colour of `transparent`, `none` or `background` (all three read
# as no paint by `Colour.parse`): 1.2026.8 writes no text and no group for
# that line, and keeps its room, so the canvas is the coloured line's size
# (07 T141; burl-support F1, probe a19).
describe "a chrome line with no paint, as 1.2026.8 draws it" do
  names = %w(title header footer caption).flat_map do |e|
    %w(k-transparent k-none k-background dk-transparent kd-transparent k-transparent-mono).map { |v| "#{e}-#{v}" }
  end + %w(tblock-k-transparent)
  names.each do |name|
    it "draws chrome-col-#{name} as 1.2026.8 does" do
      chrome_colour_differs(chrome_colour_fixture(name), chrome_colour_svg(name)).should be_nil
    end
  end

  it "draws page 2 of chrome-col-np-k-transparent as 1.2026.8 does" do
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

# Outside the chrome, a text whose colour is no paint is refused by name
# at the key that set it. 1.2026.8 writes no such text (under
# `defaultFontColor transparent`, no text at all, the canvas unchanged:
# the `*-d-transparent` fixtures), and the shard would write it with
# fill="none" (plan 318 Backlog, "BUG: a NONE-fill text is drawn";
# burl-support F2). The refusal is raised where a drawn text's colour is
# resolved (`Paints#font`, `#stereotype_font`), so it covers every key
# that reaches a text.
describe "a text other than the chrome's with no paint" do
  refusal = "a font colour of transparent, none or background on"

  it "refuses defaultFontColor at transparent, none or background by name, at its line" do
    %w(transparent none background).each do |v|
      %w(title header footer caption).each do |e|
        source = File.read(Path[__DIR__, "fixtures", "render", "o8", "chrome-col-#{e}-d-#{v}.puml"])
        ex = expect_raises(PlantUML::Render::Refused, refusal) { PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source))) }
        ex.line_number.should eq(2)
      end
    end
  end

  # burl-support's t_default_then_title and t_title_then_default: the
  # title is coloured, and the participants still take the no-paint key.
  it "refuses defaultFontColor transparent beside a coloured title, in both orders" do
    {"skinparam defaultFontColor transparent\nskinparam titleFontColor #0000FF",
     "skinparam titleFontColor #0000FF\nskinparam defaultFontColor transparent"}.each do |keys|
      expect_raises(PlantUML::Render::Refused, refusal) do
        chrome_colour_page("#{keys}\ntitle T\nparticipant A\nA -> B : m")
      end
    end
  end

  it "refuses a participant's or an arrow's font colour of transparent by name" do
    {"participantFontColor" => "participant", "arrowFontColor" => "arrow"}.each do |key, element|
      expect_raises(PlantUML::Render::Refused, "#{refusal} #{element} text") do
        chrome_colour_page("skinparam #{key} transparent\nparticipant A\nA -> B : m")
      end
    end
  end

  # A stereotype line resolves its colour apart from the name's
  # (`Paints#stereotype_font`), so it is refused on its own key too.
  it "refuses a stereotype's font colour of transparent by name" do
    expect_raises(PlantUML::Render::Refused, "#{refusal} participant text") do
      chrome_colour_page("skinparam participantStereotypeFontColor transparent\nparticipant A <<s>>\nA -> B : m")
    end
  end

  # The absence controls: a coloured text draws, and a no-paint key whose
  # element has no text in the diagram draws too (no note here).
  it "still draws a coloured text, and a no-paint key that reaches no drawn text" do
    chrome_colour_page("skinparam participantFontColor #0000FF\nskinparam arrowFontColor #00AA00\nparticipant A\nA -> B : m").should contain(%(fill="#0000FF"))
    chrome_colour_page("skinparam noteFontColor transparent\nparticipant A\nA -> B : m").should contain(">m</text>")
  end
end

describe "the chrome's colour, as 1.2026.8 draws it" do
  names = %w(title header footer caption).flat_map { |e| %w(plain d cd kl dk kd monod).map { |v| "#{e}-#{v}" } } +
          %w(title-k title-cdk title-ckd title-dkl title-mono2 all-rev all-revd tblock-d)
  names.each do |name|
    it "draws chrome-col-#{name} as 1.2026.8 does" do
      chrome_colour_differs(chrome_colour_fixture(name), chrome_colour_svg(name)).should be_nil
    end
  end

  # A newpage's title takes the keys as the first page's does, a key
  # written after the newpage included.
  %w(np-cd np-kl np-kd).each do |name|
    it "draws page 2 of chrome-col-#{name} as 1.2026.8 does" do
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
