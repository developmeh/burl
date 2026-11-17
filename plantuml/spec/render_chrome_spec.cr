require "./spec_helper"
require "./svg_geometry"
require "./oracle_expected"
require "../src/plantuml/render"

# The chrome: title, caption, header and footer (08 §8.16, T159-T165;
# plan 318, lane-puml-chrome). Each fixture is the picture oracle's own SVG
# (`fixtures/render/oracle/chrome-*.svg`, recorded 2026-10-16 from the jar,
# sha256 5e1ecfa8…c462; burl-44's probes from note 533, the rest
# lane-puml-chrome's), compared element by element.
private def chrome_svg(body : String, page : Int32 = 0) : String
  PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n"), page: page))
end

private def chrome_fixture(name : String) : String
  OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "chrome-#{name}.svg"])
end

describe "the chrome, as the oracle draws it" do
  {
    "t1"  => "title Short\nA -> B : msg",
    "t2"  => "title A title that is much wider than the diagram below it\nA -> B : msg",
    "t3"  => "title\nLine one\nLine two longer\nend title\nA -> B : msg",
    "t5"  => "title One\\nTwo\nA -> B : msg",
    "c1"  => "caption Cap\nA -> B : msg",
    "c2"  => "caption\nC1\nC2 longer\nend caption\nA -> B : msg",
    "c3"  => "caption A caption that is much wider than the diagram below it\nA -> B : msg",
    "h1"  => "header Head\nA -> B : msg",
    "h2"  => "left header Left\nA -> B : msg",
    "h3"  => "center header Center\nA -> B : msg",
    "h4"  => "right header Right\nA -> B : msg",
    "h5"  => "header\nH1\nH2 longer\nendheader\nA -> B : msg",
    "h6"  => "header A header that is much wider than the diagram below it\nA -> B : msg",
    "f1"  => "footer Foot\nA -> B : msg",
    "f2"  => "left footer Left\nA -> B : msg",
    "f3"  => "right footer Right\nA -> B : msg",
    "f4"  => "center footer Center\nA -> B : msg",
    "f5"  => "footer\nF1\nF2 longer\nend footer\nA -> B : msg",
    "f6"  => "footer A footer that is much wider than the diagram below it\nA -> B : msg",
    "a1"  => "title T\nheader H\nfooter F\ncaption C\nA -> B : msg",
    "a2"  => "title T\nlegend\nL\nendlegend\nA -> B : msg",
    "a3"  => "title T\nbox \"bx\"\nparticipant A\nend box\nA -> B : msg",
    "a4"  => "title T\nskinparam padding 5\nA -> B : msg",
    "p03" => "title T\nlegend top\nL\nendlegend\nA -> B : msg",
    "p04" => "skinparam padding 5\nheader H\nfooter F\nA -> B : msg",
    "p05" => "skinparam padding 5\ncaption C\nA -> B : msg",
    "p06" => "right header Right\nleft footer Left\nparticipant A\nparticipant B\nparticipant C\nparticipant D\nA -> D : a much wider message label here",
    "p08" => "title \"Quoted title\"\nA -> B : msg",
    "p09" => "title    Spaced title   \nA -> B : msg",
    "p10" => "left header\nH1\nH2 longer\nendheader\nA -> B : msg",
    "p11" => "left footer\nF1\nF2 longer\nend footer\nA -> B : msg",
    "p12" => "right footer\nF1\nF2 longer\nend footer\nA -> B : msg",
    "p13" => "center header\nH1\nH2 longer\nend header\nA -> B : msg",
    "p14" => "header One\\nTwo longer\nfooter\nF1\nF2 longer\nend footer\ncaption\nC1\nC2 longer\nend caption\nA -> B : msg",
    "p15" => "skinparam defaultFontSize 12\ntitle T\nheader H\nA -> B : msg",
    "p17" => "title T\ncaption C\nlegend\nL\nendlegend\nA -> B : msg",
    "p18" => "header H\nfooter F\nbox \"bx\"\nparticipant A\nend box\nA -> B : msg",
    "p19" => "title T\nskinparam padding 5\nlegend\nL\nendlegend\nA -> B : msg",
    "p21" => "skinparam defaultTextAlignment left\ntitle T\ncaption Cap longer\nA -> B : msg",
    "p23" => "hide footbox\ncaption C\nfooter F\nA -> B : msg",
    "p24" => "skinparam backgroundColor #EEEEEE\ntitle T\nA -> B : msg",
    # Corpus c0063 and c0053 (01's): a line keeps its spaces where it is
    # placed and drops them where it is drawn; a block's shared
    # indentation goes (C5).
    "c0063" => "title A \\n B\nAlice -> Bob : hi",
    "c0053" => "title\n  First line\n  Second line\nend title\nAlice -> Bob : hi",
  }.each do |name, body|
    it "draws #{body.gsub("\n", " / ")} (chrome-#{name})" do
      OracleExpected.check("render/oracle/chrome-#{name}.svg") do
        SvgGeometry.difference(chrome_fixture(name), chrome_svg(body)).should be_nil
      end
    end
  end

  # C6: the header, the footer and the caption on every page, the title
  # on the first only (file mode, page 2 of each).
  {
    "n1-page2" => "title T\nheader H\nfooter F\nA -> B : one\nnewpage\nA -> B : two",
    "n3-page2" => "title T\nheader H\nfooter F\ncaption C\nA -> B : one\nnewpage\nA -> B : two\nB -> A : three",
  }.each do |name, body|
    it "draws page 2 of #{body.gsub("\n", " / ")} (chrome-#{name})" do
      SvgGeometry.difference(chrome_fixture(name), chrome_svg(body, page: 1)).should be_nil
    end
  end

  # C6 and T181: a page after a `newpage` with text has that text as its
  # title, alone or beside the other chrome, and a bare `newpage` gives
  # its page none (np-p2-page3). Fixtures recorded 2026-11-06 from the
  # 1.2026.8 jar, file mode.
  {
    {"np-p1-page2", 1}  => "A -> B : one\nnewpage second page title\nA -> B : two",
    {"np-p2-page2", 1}  => "title T\nA -> B : one\nnewpage Two\nA -> B : two\nnewpage\nA -> B : three\nnewpage Four\nA -> B : four",
    {"np-p2-page3", 2}  => "title T\nA -> B : one\nnewpage Two\nA -> B : two\nnewpage\nA -> B : three\nnewpage Four\nA -> B : four",
    {"np-p2-page4", 3}  => "title T\nA -> B : one\nnewpage Two\nA -> B : two\nnewpage\nA -> B : three\nnewpage Four\nA -> B : four",
    {"np-p3-page2", 1}  => "title T\nheader H\nfooter F\ncaption C\nA -> B : one\nnewpage a much longer second page title here\nA -> B : two",
    {"np-p5-page2", 1}  => "A -> B : one\nnewpage : colon title\nA -> B : two",
    {"np-p7-page2", 1}  => "A -> B : one\nnewpage first\\nsecond\nA -> B : two",
    {"np-p9-page2", 1}  => "left header L\nright footer R\nA -> B : one\nnewpage Page Two\nA -> B : two",
    {"np-p13-page2", 1} => "legend\nL\nend legend\nA -> B : one\nnewpage Two\nA -> B : two",
    {"np-p15-page3", 2} => "A -> B : one\nnewpage Two\nA -> B : a much longer message than the title\nnewpage W",
    {"np-p16-page2", 1} => "A -> B : one\nnewpage    Two   \nA -> B : two",
  }.each do |(name, page), body|
    it "draws page #{page + 1} of #{body.gsub("\n", " / ")} (chrome-#{name})" do
      SvgGeometry.difference(chrome_fixture(name), chrome_svg(body, page: page)).should be_nil
    end
  end

  # T162 n5, named so CONFORMANCE.md can cite it (Q59, lifted).
  it "draws a newpage's text as its page's title, as the oracle does" do
    SvgGeometry.difference(chrome_fixture("np-n5-page2"), chrome_svg("title T\nA -> B : one\nnewpage second page title\nA -> B : two", page: 1)).should be_nil
  end

  # C9: its group carries the `newpage` line, counted from 0, as the
  # oracle's does (`data-source-line="3"` in np-n5-page2).
  it "writes a newpage title's group with the newpage's source line" do
    chrome_svg("title T\nA -> B : one\nnewpage second page title\nA -> B : two", page: 1).should contain %(<g class="title" data-source-line="3">)
  end

  # The control: page 2 with its title is not page 2 of the same diagram
  # after a bare `newpage`, so the comparisons above can fail.
  it "tells a page with a newpage title from the same page untitled" do
    SvgGeometry.difference(chrome_fixture("np-n5-page2"), chrome_svg("title T\nA -> B : one\nnewpage\nA -> B : two", page: 1)).should_not be_nil
  end

  # T159 a1, named so CONFORMANCE.md can cite it: all four together.
  it "draws a title, a caption, a header and a footer together, as the oracle does" do
    SvgGeometry.difference(chrome_fixture("a1"), chrome_svg("title T\nheader H\nfooter F\ncaption C\nA -> B : msg")).should be_nil
  end

  # The control: a fixture with chrome is not the diagram without it, so
  # the comparison above can fail.
  it "tells a titled diagram from the same diagram untitled" do
    SvgGeometry.difference(chrome_fixture("t1"), chrome_svg("A -> B : msg")).should_not be_nil
  end
end

# C5 and C8: what 1.2026.8 draws and the shard refuses, by name.
describe "the chrome's refusals" do
  {
    "title **Bold** and //italic//\nA -> B : msg"       => "creole or an escape in a title",
    "caption a < b\nA -> B : msg"                       => "creole or an escape in a caption",
    "title\nOne\n\nTwo\nend title\nA -> B : msg"        => "an empty line in a title",
    "title\n  a\n    b\nend title\nA -> B : msg"        => "a title block line with spaces at its start or end",
    "footer\nF1 \nF2\nend footer\nA -> B : msg"         => "a footer block line with spaces at its start or end",
    "skinparam titleFontSize 20\ntitle T\nA -> B : msg" => "skinparam titleFontSize",
  }.each do |body, construct|
    it "refuses #{body.gsub("\n", " / ")} by name" do
      expect_raises(PlantUML::Render::Refused, construct) do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n"))
      end
    end
  end

  # A newpage's title is refused as a title is (C5, T181), and the refusal
  # is the whole diagram's: page 1, before the title's page, is refused
  # too (burl-support F1, 2026-11-06).
  {
    "A -> B : x\nnewpage **Bold** page\nA -> B : y" => "creole or an escape in a title",
    "A -> B : x\nnewpage a\\n\\nb\nA -> B : y"      => "an empty line in a title",
  }.each do |body, construct|
    it "refuses #{body.gsub("\n", " / ")} by name from page 1" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml\n")
      {0, 1}.each do |page|
        expect_raises(PlantUML::Render::Refused, construct) do
          PlantUML::Render::Layout.compute(d, page: page)
        end
      end
    end
  end

  # The refusal of a title block's unequal indentation is the first
  # page's: a later page's title is the newpage's text, which is trimmed.
  it "draws page 2's newpage title under a first-page title refused for its indentation" do
    d = PlantUML.parse("@startuml\ntitle\n  a\n    b\nend title\nA -> B : x\nnewpage Two\nA -> B : y\n@enduml\n")
    expect_raises(PlantUML::Render::Refused, "a title block line with spaces at its start or end") do
      PlantUML::Render::Layout.compute(d, page: 0)
    end
    PlantUML::Render::Layout.compute(d, page: 1).chrome.map(&.klass).should eq ["title"]
  end

  # 1.2026.8 drops the indentation a block's lines share (corpus c0053),
  # so equal indentation is drawn: the refusal above is for unequal.
  it "draws a block whose lines share their indentation" do
    PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\ntitle\n  First line\n  Second line\nend title\nA -> B : msg\n@enduml\n")).chrome.map(&.klass).should eq ["title"]
  end
end
