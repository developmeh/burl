require "./spec_helper"

# Area 01, `formal-spec/01-lexical-and-frame.md`: one example per row of
# its *Where burl differs* table that was a defect, each asserting what
# the oracle (PlantUML 1.2026.3 / 208af3a) does. The Dnn and Tnn in each
# name are that document's row and transcript.

private def parse(source : String)
  PlantUML.parse(source)
end

private def constructs(d : PlantUML::Diagram)
  d.unsupported.map(&.construct)
end

describe "01 lexical structure and the frame" do
  # D21, T84: one U+FEFF at the front of a line is dropped before the
  # line is read; inside a line it is kept; two, or one after a space,
  # leave a line no command matches.
  it "D21: drops one U+FEFF from the front of every line (T84)" do
    d = parse("\uFEFF@startuml\n\uFEFFparticipant A\n\uFEFFA -> B : \uFEFFm\n\uFEFF== d ==\nnote over A\n\uFEFFx y\n\uFEFF\uFEFFtwo\nend note\n\uFEFF@enduml\n")
    d.renderable?.should be_true
    d.participants.map(&.id).should eq ["A", "B"]
    d.messages.first.label.should eq "\uFEFFm"
    d.notes.first.text.should eq "x y\n\uFEFFtwo"
    ["@startuml\n\uFEFF\uFEFFA -> B : m\n@enduml\n", "@startuml\n \uFEFFA -> B : m\n@enduml\n"].each do |src|
      {src, parse(src).renderable?}.should eq({src, false})
    end
  end

  # Every en dash (U+2013) is read as `-` before a line is parsed, in any
  # position (`ReadLineReader.readLine`, v1.2026.8; 1.2026.3 draws `A –>
  # B` as an arrow and `a–b` as `a-b`, measured 2026-10-11). An em dash
  # is kept.
  it "reads an en dash as a hyphen, an em dash as written" do
    d = parse("@startuml\nA –> B : a–b—c\n@enduml\n")
    d.renderable?.should be_true
    d.messages.first.label.should eq "a-b—c"
  end
  describe "comments" do
    it "D5/T30: keeps the text after a leading inline block comment" do
      d = parse("@startuml\n/' lead '/ Alice -> Bob : hi\n@enduml")
      d.messages.size.should eq 1
      d.messages.first.label.should eq "hi"
      d.messages.first.line_number.should eq 2
      d.renderable?.should be_true
    end

    it "D6/T31: removes a trailing inline block comment from a label" do
      d = parse("@startuml\nAlice -> Bob : hi /' tail '/\n@enduml")
      d.messages.first.label.should eq "hi"
    end

    it "D6/T32: leaves a block comment in the middle of a line alone" do
      d = parse("@startuml\nAlice -> Bob : a /' mid '/ b\n@enduml")
      d.messages.first.label.should eq "a /' mid '/ b"
    end

    it "D7/T33: does not close a block comment at a '/ that is not at the end of its line" do
      d = parse("@startuml\n/' open\n'/ Carol -> Dave : after close\nAlice -> Bob : hi\n@enduml")
      d.messages.should be_empty
      d.renderable?.should be_false
    end

    it "D7/T34: closes a block comment at a line ending in '/" do
      d = parse("@startuml\n/' open\nclose '/\nAlice -> Bob : hi\n@enduml")
      d.messages.map(&.label).should eq ["hi"]
      d.renderable?.should be_true
    end

    it "D20/T78: draws what precedes an unclosed block comment when two lines or more remain" do
      d = parse("@startuml\nAlice -> Bob : hi\nCarol -> Dave : x\n/' never closed\nEve -> Fay : y\n@enduml")
      d.messages.size.should eq 2
      d.complete?.should be_true
      d.renderable?.should be_true
    end

    it "D20/T78, p2: does the same with no frame" do
      d = parse("Alice -> Bob : hi\nCarol -> Dave : x\n/' never closed\nEve -> Fay : y")
      d.renderable?.should be_true
    end

    it "D20/T35: refuses what an unclosed block comment leaves when it is one line" do
      d = parse("@startuml\nAlice -> Bob : hi\n/' never closed\nCarol -> Dave : x\n@enduml")
      d.complete?.should be_true
      constructs(d).should eq ["empty diagram"]
    end

    it "D20: leaves an unclosed frame unclosed when no end directive follows the comment" do
      d = parse("@startuml\nAlice -> Bob : hi\nCarol -> Dave : x\n/' never closed")
      d.complete?.should be_false
    end
  end

  describe "the frame" do
    # D1, D2: the oracle ignores what is outside the frame, and so does
    # burl (Paul, 2026-10-12, quirk 6: "reproduce"; until then it was
    # refused, 09 D5).
    it "D1/T10: ignores a line before @startuml, as the oracle does" do
      d = parse("Zed -> Yan : before\n@startuml\nAlice -> Bob : hi\n@enduml")
      d.participants.map(&.id).should eq ["Alice", "Bob"]
      d.messages.size.should eq 1
      d.unsupported.should be_empty
      d.renderable?.should be_true
    end

    it "D1/T11: ignores a line after @enduml, as the oracle does" do
      d = parse("@startuml\nAlice -> Bob : hi\n@enduml\nZed -> Yan : after")
      d.participants.map(&.id).should eq ["Alice", "Bob"]
      d.unsupported.should be_empty
      d.renderable?.should be_true
    end

    it "D1: ignores a blank line, a comment and a second @enduml outside the frame" do
      d = parse("' before\n@startuml\nAlice -> Bob : hi\n@enduml\n\n' after\n@enduml")
      d.renderable?.should be_true
    end

    it "D2/T12: stops reading the diagram at any @end directive" do
      d = parse("@startuml\nAlice -> Bob : hi\n@endmindmap\nCarol -> Dave : after")
      d.messages.size.should eq 1
      d.participants.map(&.id).should eq ["Alice", "Bob"]
      d.complete?.should be_true
      d.unsupported.should be_empty
    end

    it "D3/T15: reads \\startuml and \\enduml as directives" do
      d = parse("\\startuml\nAlice -> Bob : hi\n\\enduml")
      d.unsupported.should be_empty
      d.messages.size.should eq 1
      d.renderable?.should be_true
    end

    it "D4/T22: refuses an empty frame as an empty diagram, on its @startuml line" do
      d = parse("@startuml\n@enduml")
      d.renderable?.should be_false
      constructs(d).should eq ["empty diagram"]
      u = d.unsupported.first
      u.line_number.should eq 1
      u.source.should eq "@startuml"
      u.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
    end

    it "D4/T23, T24: refuses a frame holding only a blank line or a comment" do
      constructs(parse("@startuml\n\n@enduml")).should eq ["empty diagram"]
      constructs(parse("@startuml\n' only a comment\n@enduml")).should eq ["empty diagram"]
    end

    it "D4/T20: refuses a body with a title and no participants" do
      d = parse("@startuml\ntitle Only\n@enduml")
      d.title.should eq "Only"
      constructs(d).should eq ["empty diagram"]
    end

    it "D4/T21: reads `Title -> Bob : hi` as a title, leaving no participants" do
      d = parse("@startuml\nTitle -> Bob : hi\n@enduml")
      d.title.should eq "-> Bob : hi"
      constructs(d).should eq ["empty diagram"]
    end

    it "D4: refuses an empty source and a bare body with no participants" do
      constructs(parse("")).should eq ["empty diagram"]
      constructs(parse("== only a divider ==")).should eq ["empty diagram"]
    end

    it "D4/p5: does not refuse a diagram whose only participant is declared" do
      parse("@startuml\nparticipant A\n@enduml").renderable?.should be_true
    end

    # S3, T9 (Paul, 2026-10-12, quirk 7: "reproduce"; until then
    # refused, D19): the oracle decides it on the raw lines, so a
    # `@startuml` after a comment opener restarts the block too, and a
    # start after the block has closed is still a second diagram.
    it "D19/T9: a @startuml inside an open diagram restarts it, discarding the lines before" do
      d = parse("@startuml\nAlice -> Bob : one\n@startuml\nCarol -> Dave : two\n@enduml")
      d.participants.map(&.id).should eq ["Carol", "Dave"]
      d.messages.map(&.line_number).should eq [4]
      d.unsupported.should be_empty
      d = parse("@startuml\nA -> B : one\n@startuml\nC -> D : two\n@startuml\nE -> F : three\n@enduml")
      d.participants.map(&.id).should eq ["E", "F"]
      d = parse("@startuml\nA -> B : one\n@enduml\n@startuml\nC -> D : two\n@enduml")
      constructs(d).should eq ["a second @startuml in one source"]
    end
  end

  describe "line joining" do
    it "D8/T36: joins a line ending in one backslash to the next" do
      d = parse("@startuml\nAlice -> Bob : one \\\ntwo\n@enduml")
      d.messages.map(&.label).should eq ["one two"]
      d.messages.first.line_number.should eq 2
      d.renderable?.should be_true
    end

    it "D8/T37: joins in the middle of a message" do
      d = parse("@startuml\nAlice -> \\\nBob : hi\n@enduml")
      d.messages.size.should eq 1
      d.participants.map(&.id).should eq ["Alice", "Bob"]
      d.renderable?.should be_true
    end

    it "D8/T38: does not join a line ending in two backslashes" do
      d = parse("@startuml\nAlice -> Bob : ends in two \\\\\nCarol -> Dave : next\n@enduml")
      d.messages.size.should eq 2
    end

    it "D8/T79: joins into @enduml too, which leaves the frame unclosed" do
      d = parse("@startuml\nAlice -> Bob : hi \\\n@enduml")
      d.complete?.should be_false
    end

    # `StringUtils.endsWithBackslash` reads the line as written; 1.2026.8
    # refuses this at `b` (measured 2026-10-16, lane-puml-creolegap).
    it "does not join a line with a space or a tab after its backslash" do
      {" ", "\t"}.each do |after|
        d = parse("@startuml\nAlice -> Bob : a \\#{after}\nb\n@enduml")
        d.messages.map(&.label).should_not eq ["a b"]
        d.renderable?.should be_false
      end
    end

    it "D8/T39: skips a comment line between the two halves" do
      d = parse("@startuml\nAlice -> Bob : one \\\n' a comment between\ntwo\n@enduml")
      d.messages.map(&.label).should eq ["one two"]
    end
  end

  describe "newpage" do
    it "D9/T43-T48: reads newpage, @newpage and a titled newpage" do
      d = parse(<<-PUML)
        @startuml
        Alice -> Bob : one
        newpage
        @newpage
        newpage: Second Page
        Alice -> Bob : two
        @enduml
        PUML
      d.unsupported.should be_empty
      pages = d.elements.compact_map(&.as?(PlantUML::Newpage))
      pages.map { |p| {p.line_number, p.title} }.should eq [{3, nil}, {4, nil}, {5, "Second Page"}]
      d.messages.size.should eq 2
    end

    it "S19: reads ignore newpage and autonewpage as settings, and every newpage after ignore newpage as ignored" do
      d = parse(<<-PUML)
        @startuml
        Alice -> Bob : one
        newpage
        autonewpage 1
        ignore newpage
        newpage: Second Page
        @newpage
        Alice -> Bob : two
        @enduml
        PUML
      d.unsupported.should be_empty
      d.renderable?.should be_true
      d.elements.compact_map(&.as?(PlantUML::PageSetting)).map(&.line_number).should eq [4, 5]
      d.elements.compact_map(&.as?(PlantUML::Newpage)).map(&.line_number).should eq [3]
      d.elements.compact_map(&.as?(PlantUML::IgnoredNewpage)).map(&.line_number).should eq [6, 7]
    end
  end

  describe "title, header, footer, caption" do
    it "D10/T50, T67: reads a colon as the separator" do
      d = parse("title: Colon Title\nheader: Colon Head\nfooter: Colon Foot\ncaption: Colon Cap\nAlice -> Bob : hi")
      d.title.should eq "Colon Title"
      d.header.should eq "Colon Head"
      d.footer.should eq "Colon Foot"
      d.caption.should eq "Colon Cap"
    end

    it "D11/T51: strips the quotes from a quoted title" do
      parse(%(title "Quoted Title"\nAlice -> Bob : hi)).title.should eq "Quoted Title"
    end

    it "D12/T55: does not close a title block at `end  title` with two spaces" do
      d = parse("@startuml\ntitle\nOne\nend  title\nAlice -> Bob : hi\n@enduml")
      d.title.should be_nil
      d.unsupported.first.construct.should eq "title"
      d.unsupported.first.line_number.should eq 2
      d.messages.size.should eq 1
      d.renderable?.should be_false
    end

    it "D14/T58: refuses a one-line title with no letter, digit, underscore or dot" do
      d = parse("@startuml\ntitle ---\nAlice -> Bob : hi\n@enduml")
      d.title.should be_nil
      constructs(d).should eq ["title"]
    end

    it "D14/T77: accepts a title of dots" do
      parse("title ...\nAlice -> Bob : hi").title.should eq "..."
    end

    it "D15/T64: removes a comment line inside a title block" do
      d = parse("@startuml\ntitle\n' hidden\nOne\nend title\nAlice -> Bob : hi\n@enduml")
      d.title.should eq "One"
    end

    it "D16/T66: reads left, right or center before a one-line header or footer" do
      d = parse("left header Left Head\nright footer Right Foot\nAlice -> Bob : hi")
      d.header.should eq "Left Head"
      d.footer.should eq "Right Foot"
      d.unsupported.should be_empty
    end

    it "D16/T68: reads an aligned header block closed by endheader" do
      d = parse("@startuml\ncenter header\nH1\nH2\nendheader\nAlice -> Bob : hi\n@enduml")
      d.header.should eq "H1\nH2"
      d.renderable?.should be_true
    end

    it "D13/T57, T69, T70: refuses an empty title, caption, header or footer block" do
      %w(title caption header footer).each do |key|
        d = parse("@startuml\n#{key}\nend #{key}\nAlice -> Bob : hi\n@enduml")
        constructs(d).should eq [key]
        d.unsupported.first.line_number.should eq 2
        d.messages.size.should eq 1
        d.title.should be_nil
      end
    end

    it "D18/T56: refuses an unclosed title block on its own line and parses on" do
      d = parse("@startuml\ntitle\nOne\nAlice -> Bob : hi\n@enduml")
      d.title.should be_nil
      d.unsupported.first.construct.should eq "title"
      d.unsupported.first.line_number.should eq 2
      d.messages.size.should eq 1
      d.complete?.should be_true
      d.renderable?.should be_false
    end
  end

  describe "legend" do
    it "reads a legend's text and its opener's position words, nil when not written (T71-T74, T82)" do
      d = parse("@startuml\nlegend\nL1\nL2\nend legend\nAlice -> Bob : hi\n@enduml")
      {d.legend, d.legend_vertical, d.legend_horizontal}.should eq({"L1\nL2", nil, nil})
      d.renderable?.should be_true
      d = parse("@startuml\nlegend right\nL1\nendlegend\nAlice -> Bob : hi\n@enduml")
      {d.legend, d.legend_vertical, d.legend_horizontal}
        .should eq({"L1", nil, PlantUML::LegendHorizontal::Right})
      d = parse("@startuml\nLEGEND TOP LEFT\nL1\nEND LEGEND\nAlice -> Bob : hi\n@enduml")
      {d.legend, d.legend_vertical, d.legend_horizontal}
        .should eq({"L1", PlantUML::LegendVertical::Top, PlantUML::LegendHorizontal::Left})
      d = parse("@startuml\nlegend Single Line Legend\nAlice -> Bob : hi\n@enduml")
      {d.legend, d.legend_vertical, d.legend_horizontal}.should eq({"Single Line Legend", nil, nil})
      d.messages.size.should eq 1
      d.complete?.should be_true
      parse("Alice -> Bob : hi").legend.should be_nil
    end

    it "keeps the last legend whole, its position with it (T81)" do
      d = parse("@startuml\nlegend top left\nL1\nend legend\nlegend LineLeg\nAlice -> Bob : hi\n@enduml")
      {d.legend, d.legend_vertical, d.legend_horizontal}.should eq({"LineLeg", nil, nil})
      d = parse("@startuml\nlegend First\nlegend bottom right\nL2\nend legend\nAlice -> Bob : hi\n@enduml")
      {d.legend, d.legend_vertical, d.legend_horizontal}
        .should eq({"L2", PlantUML::LegendVertical::Bottom, PlantUML::LegendHorizontal::Right})
    end

    it "refuses an empty legend block as out of scope, as the oracle does (09 T90, M27)" do
      d = parse("@startuml\nlegend\nend legend\nAlice -> Bob : hi\n@enduml")
      constructs(d).should eq ["legend"]
      d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
      d.legend.should be_nil
    end
  end
end

# A page with no participant and a spacer is refused by its first
# spacer, not as an empty diagram: 1.2026.10 never reads it as a
# sequence diagram, but as a description or state diagram or an error
# page, by what else it holds, and the name claims none of those
# (measured 2026-11-18, lane-pumlmono2, with burl-support's b3 and s16,
# and the 31 such sources of pop25013, desc-regression and c4core; plan
# 1354's Backlog: c4core LayoutOptions-23, a C4 include and a `...`). A
# page with neither stays an empty diagram, a page with another refusal
# is named by that one alone, and a spacer beside a participant is drawn.
describe "a lone spacer with no participant" do
  name = "on a page with no participant, which is not a sequence diagram"
  {
    "..."                             => "...",
    "!include <C4/C4_Component>\n..." => "...",
    "...text..."                      => "...text...",
    "... wait ..."                    => "... wait ...",
    "...a\tb..."                      => "...a\tb...",
    "...five minutes later..."        => "...five minutes later...",
    "|||"                             => "|||",
    "||42||"                          => "||42||",
    "...\n|||"                        => "...",
    "|||\n...text..."                 => "|||",
    "autonumber\n|||"                 => "|||",
    "header H\n... wait ...\n..."     => "... wait ...",
  }.each do |body, construct|
    it "refuses #{body.inspect} as #{construct}" do
      d = parse("@startuml\n#{body}\n@enduml")
      d.unsupported.map(&.construct).should eq [construct]
      d.unsupported.first.detail.should eq "a #{construct} line #{name}"
    end
  end

  it "names only the other refusal when the page holds one" do
    d = parse("@startuml\n...\nmainframe M\n@enduml")
    d.unsupported.map(&.construct).should eq ["mainframe"]
  end

  it "refuses a page with no participant and no spacer as an empty diagram" do
    d = parse("@startuml\n!include <C4/C4_Component>\n@enduml")
    d.unsupported.map(&.construct).should eq ["empty diagram"]
  end

  it "draws a spacer beside a participant" do
    parse("@startuml\nA -> B : x\n...\n|||\n@enduml").unsupported.should be_empty
  end
end
