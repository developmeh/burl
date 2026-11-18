require "./spec_helper"

# Area 07, formal-spec/07-skinparam-and-style.md: one example per row of
# its *Where burl differs* table that was fixed, asserting the oracle's
# answer (PlantUML 1.2026.3, the transcripts Tn of that document).

private def parse(source : String)
  PlantUML.parse("@startuml\n#{source}\n@enduml")
end

private def params(d : PlantUML::Diagram)
  d.elements.compact_map(&.as?(PlantUML::Skinparam))
end

private def layout?(line : String) : Bool
  params(parse("skinparam #{line}\nAlice -> Bob : hi")).first.layout?
end

describe PlantUML::Skinparam do
  describe "key normalisation (D17, G3)" do
    it "normalises a key with cleanForKeySlow's five rules" do
      PlantUML::Skinparam.normalize("SequenceMessageAlign").should eq "sequencemessagealignment"
      PlantUML::Skinparam.normalize("SequenceMessageAlignment").should eq "sequencemessagealignment"
      PlantUML::Skinparam.normalize("sequence_message_align").should eq "sequencemessagealignment"
      PlantUML::Skinparam.normalize(" sequence.Message.Align ").should eq "sequencemessagealignment"
      PlantUML::Skinparam.normalize("sequenceArrowThickness").should eq "arrowthickness"
      PlantUML::Skinparam.normalize("ArrowThickness").should eq "arrowthickness"
      PlantUML::Skinparam.normalize("sequenceParticipantPadding").should eq "participantpadding"
      PlantUML::Skinparam.normalize("sequenceActorBorderColor").should eq "actorbordercolor"
      PlantUML::Skinparam.normalize("participantBackgroundColor<<X>>").should eq "participantbackgroundcolor<<x>>"
    end

    it "classes every spelling of one parameter the same (T12, T14, T15)" do
      layout?("SequenceMessageAlignment right").should be_true
      layout?("sequence_message_align right").should be_true
      layout?("sequenceMessageAlign right").should be_true
    end

    it "records the key as written and exposes the normalised one" do
      sp = params(parse("skinparam Sequence_Message_Align right")).first
      sp.key.should eq "Sequence_Message_Align"
      sp.normalized_key.should eq "sequencemessagealignment"
    end
  end

  describe "the layout? list against the parameter table" do
    it "does not class ParticipantPadding as layout: the oracle ignores it (D1, T22)" do
      layout?("ParticipantPadding 40").should be_false
    end

    it "does not class sequenceBoxPadding as layout (D2, T28)" do
      layout?("sequenceBoxPadding 30").should be_false
    end

    it "does not class lifelineStrategy as layout (D3, T33, T34)" do
      layout?("lifelineStrategy solid").should be_false
    end

    it "does not class sequenceReferenceAlign as layout (D4, T38, T39)" do
      layout?("sequenceReferenceAlign right").should be_false
    end

    it "does not class sequenceParticipant as layout: underline only (D5, T76)" do
      layout?("sequenceParticipant underline").should be_false
    end

    it "does not class ArrowThickness in any spelling as layout: stroke only (D6, T29-T31)" do
      layout?("sequenceArrowThickness 4").should be_false
      layout?("ArrowThickness 4").should be_false
    end

    it "classes wrapMessageWidth as layout (D7, T4)" do
      layout?("wrapMessageWidth 40").should be_true
    end

    it "classes MinClassWidth as layout (D8, T55)" do
      layout?("MinClassWidth 100").should be_true
    end

    it "classes SequenceMessagePadding and SequenceMessageMargin as layout (D9, T56, T57)" do
      layout?("SequenceMessagePadding 10").should be_true
      layout?("SequenceMessageMargin 10").should be_true
    end

    it "classes Shadowing as layout (D10, T40)" do
      layout?("Shadowing true").should be_true
    end

    it "classes dpi as layout (D11, T67)" do
      layout?("dpi 192").should be_true
    end

    it "classes footbox as layout (D12, T100)" do
      layout?("footbox hide").should be_true
    end

    it "classes actorStyle as layout (D13, T61, T62)" do
      layout?("actorStyle awesome").should be_true
    end

    it "classes defaultTextAlignment as layout (D14, T59)" do
      layout?("defaultTextAlignment center").should be_true
    end

    it "classes every element font size and name as layout, but not sequenceTitleFontSize (D15, T48-T52)" do
      layout?("ArrowFontSize 20").should be_true
      layout?("participantFontSize 20").should be_true
      layout?("titleFontSize 30").should be_true
      layout?("noteFontName Courier").should be_true
      layout?("defaultFontSize 24").should be_true
      layout?("sequenceTitleFontSize 30").should be_false
    end

    it "classes maxAsciiMessageLength as layout (D16, T74)" do
      layout?("maxAsciiMessageLength 3").should be_true
    end

    it "classes style as layout only for strictuml (D18, T35)" do
      layout?("style strictuml").should be_true
      layout?("style StrictUML").should be_true
      layout?("style foo").should be_false
    end

    it "keeps the cosmetic and no-effect rows out of the list" do
      %w[RoundCorner\ 20 sequenceParticipantBorderThickness\ 4 handwritten\ true
        monochrome\ true ArrowColor\ red sameClassWidth\ true fooBarBaz\ 12
        sequenceLifeLineBorderColor\ red].each do |line|
        layout?(line).should be_false
      end
    end
  end
end

describe "PlantUML skinparam blocks" do
  it "flattens a nameless block holding a nested block and a comment (T17)" do
    d = parse("skinparam {\n  sequence {\n    ' a comment\n    MessageAlign right\n  }\n}\nAlice -> Bob : hi")
    d.renderable?.should be_true
    params(d).map(&.key).should eq ["sequenceMessageAlign"]
    params(d).first.line_number.should eq 5
    params(d).first.layout?.should be_true
  end

  it "reads a nameless block holding a full key (T18)" do
    d = parse("skinparam {\n  sequenceMessageAlign right\n}\nBob --> Alice : ok")
    d.renderable?.should be_true
    d.skinparams.should eq({"sequenceMessageAlign" => "right"})
  end

  it "refuses a one-line block, as the oracle does with exit 200 (T91)" do
    d = parse("skinparam sequence { MessageAlign right }\nAlice -> Bob : hi")
    d.renderable?.should be_false
    d.skinparams.should be_empty
    d.unsupported.first.line_number.should eq 2
    d.unsupported.first.construct.should eq "skinparam"
  end

  it "refuses a value holding a brace (T90)" do
    d = parse("skinparam foo {bar}\nAlice -> Bob : hi")
    d.renderable?.should be_false
    d.skinparams.should be_empty
  end

  it "refuses an unterminated block without swallowing @enduml or the lines after it (T92)" do
    d = parse("skinparam sequence {\n  MessageAlign right\nAlice -> Bob : hi")
    d.complete?.should be_true
    d.renderable?.should be_false
    d.unsupported.first.line_number.should eq 2
    d.unsupported.first.source.should contain "Alice -> Bob : hi"
    d.skinparams.should be_empty
  end

  it "refuses a block line the oracle's SkinLoader cannot read, keeping the line" do
    d = parse("skinparam sequence {\n  foo-bar 1\n  ArrowColor red\n}\nAlice -> Bob : hi")
    d.renderable?.should be_false
    d.unsupported.map(&.line_number).should eq [3]
    d.skinparams.should eq({"sequenceArrowColor" => "red"})
  end

  it "reads skinparamlocked as skinparam (T19)" do
    d = parse("skinparamlocked sequenceMessageAlign right\nAlice -> Bob : hi")
    d.renderable?.should be_true
    d.skinparams.should eq({"sequenceMessageAlign" => "right"})
    params(d).first.layout?.should be_true
  end
end

describe "PlantUML footbox" do
  it "hides the footbox under style strictuml (T35)" do
    parse("skinparam style strictuml\nAlice -> Bob : hi").footbox?.should be_false
  end

  it "keeps strictuml's footbox hidden past a later show footbox (T36)" do
    parse("skinparam style strictuml\nshow footbox\nAlice -> Bob : hi").footbox?.should be_false
    parse("show footbox\nskinparam style strictuml\nAlice -> Bob : hi").footbox?.should be_false
  end

  it "hides the footbox for skinparam footbox hide, over a later show footbox (T100)" do
    parse("skinparam footbox hide\nAlice -> Bob : hi").footbox?.should be_false
    parse("skinparam footbox hide\nshow footbox\nAlice -> Bob : hi").footbox?.should be_false
    parse("skinparam footbox show\nhide footbox\nAlice -> Bob : hi").footbox?.should be_true
  end

  it "reads footbox off, footbox on and hidefootbox (T96, T97, T99)" do
    parse("footbox off\nAlice -> Bob : hi").footbox?.should be_false
    parse("hide footbox\nfootbox on\nAlice -> Bob : hi").footbox?.should be_true
    parse("hidefootbox\nAlice -> Bob : hi").footbox?.should be_false
    parse("hide footbox\nshowfootbox\nAlice -> Bob : hi").footbox?.should be_true
    parse("FOOTBOX OFF\nAlice -> Bob : hi").renderable?.should be_true
  end

  it "still refuses a bare footbox, which the 1.2026.3 oracle crashes on (T98)" do
    d = parse("footbox\nAlice -> Bob : hi")
    d.renderable?.should be_false
    d.unsupported.first.construct.should eq "footbox"
  end
end

describe "PlantUML <style>" do
  it "reads a style block into the diagram's sheet and never reads its lines as participants (T82; plan 1354 S12c)" do
    d = parse("<style>\nsequenceDiagram {\n  participant {\n    Padding 20\n  }\n}\n</style>\nAlice -> Bob : hi")
    d.participants.map(&.id).should eq ["Alice", "Bob"]
    d.unsupported.should be_empty
    d.style_lines.should eq [2]
    d.style_sheet.resolve(%w(root element sequencediagram participant)).should eq({"Padding" => "20"})
    d.messages.size.should eq 1
  end

  it "closes a style block at a second <style> (T84)" do
    d = parse("<style>\nparticipant {\n  Padding 20\n}\n<style>\nAlice -> Bob : hi")
    d.unsupported.should be_empty
    d.style_sheet.resolve(%w(root element sequencediagram participant)).should eq({"Padding" => "20"})
    d.participants.map(&.id).should eq ["Alice", "Bob"]
  end

  it "reads a one-line style block, which only the text-art oracle rejects (T85, T86; plan 1354 S12c)" do
    d = parse("<style>participant { Padding 20 }</style>\nAlice -> Bob : hi")
    d.unsupported.should be_empty
    d.style_one_line.should eq [2]
    PlantUML::Txt::Classic.blockers(d).should contain("a one-line <style>, which 1.2026.3's text art rejects")
  end

  it "refuses an unterminated style block without reading its lines as participants (T87)" do
    d = parse("<style>\nparticipant {\n  Padding 20\n}\nAlice -> Bob : hi")
    d.complete?.should be_true
    d.renderable?.should be_false
    d.participants.should be_empty
    d.unsupported.map(&.construct).should eq ["<style>"]
    d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
  end
end

describe "PlantUML hide and show" do
  it "reads hide unlinked and hide stereotype into Diagram#hides, the last line winning (T104-T107, T109, T129-T131)" do
    none = parse("Alice -> Bob : hi").hides
    {none.unlinked?, none.stereotype?}.should eq({false, false})
    %w[unlinked @unlinked].each do |what|
      d = parse("hide #{what}\nAlice -> Bob : hi")
      d.unsupported.should be_empty
      {d.hides.unlinked?, d.hides.stereotype?}.should eq({true, false})
    end
    d = parse("hide stereotype\nAlice -> Bob : hi")
    d.unsupported.should be_empty
    {d.hides.unlinked?, d.hides.stereotype?}.should eq({false, true})
    parse("Alice -> Bob : hi\nhide stereotype").hides.stereotype?.should be_true
    parse("hide stereotype\nshow stereotype\nAlice -> Bob : hi").hides.stereotype?.should be_false
    parse("show stereotype\nhide stereotype\nAlice -> Bob : hi").hides.stereotype?.should be_true
    parse("hide unlinked\nshow unlinked\nAlice -> Bob : hi").hides.unlinked?.should be_false
    parse("show unlinked\nhide unlinked\nAlice -> Bob : hi").hides.unlinked?.should be_true
  end

  it "accepts hide circle, members and empty description as changing nothing (T110-T112, T132-T134)" do
    ["circle", "circles", "circled", "members", "methods", "fields", "attributes",
     "empty description"].each do |what|
      %w[hide show].each do |verb|
        d = parse("#{verb} #{what}\nAlice -> Bob : hi")
        d.unsupported.should be_empty
        {d.hides.unlinked?, d.hides.stereotype?}.should eq({false, false})
      end
    end
  end

  it "reads a qualified hide by its last word, the qualifier ignored (T135-T137)" do
    ["Alice members", "\"Long Name\" members", "Alice <<S>> members", "empty members",
     "empty methods", "Alice circle"].each do |what|
      %w[hide show].each do |verb|
        d = parse("#{verb} #{what}\nAlice -> Bob : hi")
        d.unsupported.should be_empty
        {d.hides.unlinked?, d.hides.stereotype?}.should eq({false, false})
      end
    end
    ["<<S>> stereotype", "Alice stereotype", "Zed stereotype", "empty stereotype",
     "Alice Bob stereotype", "<<My S>> stereotypes"].each do |what|
      d = parse("participant Alice <<S>>\nhide #{what}\nAlice -> Bob : hi")
      d.unsupported.should be_empty
      d.hides.stereotype?.should be_true
      parse("hide stereotype\nshow #{what}\nAlice -> Bob : hi").hides.stereotype?.should be_false
    end
  end

  it "refuses an unknown hide as out of scope: the oracle reclassifies the diagram (T113)" do
    u = parse("hide foo\nAlice -> Bob : hi").unsupported.first
    u.construct.should eq "hide foo"
    u.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
  end

  it "refuses hide unlinked that leaves no column as an empty diagram, only when nothing else was refused (02, 95-102)" do
    ["participant A\nhide unlinked", "hide unlinked\nparticipant A",
     "participant A\nparticipant B\nhide unlinked"].each do |src|
      d = parse(src)
      d.unsupported.map(&.construct).should eq ["empty diagram"]
      d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
    end
    ["participant A", "participant A\nhide unlinked\nA -> A : s",
     "participant A\nhide unlinked\nnote over A : n", "participant A\nhide unlinked\nactivate A",
     "participant A\nhide unlinked\nshow unlinked"].each do |src|
      parse(src).unsupported.should be_empty
    end
    # Another refusal already explains the empty picture: no second one.
    d = parse("participant A\nhide unlinked\nfoo bar")
    d.unsupported.map(&.construct).should eq ["foo"]
  end
end

describe "PlantUML scale" do
  it "records scale as a uniform, layout-affecting scale (T69-T72)" do
    ["scale 2", "scale 0.5", "scale 3/2", "scale 300 width", "scale 2 height",
     "scale 200*100", "scale max 300 width", "scale max 300 height", "scale max 200x100"].each do |line|
      d = parse("#{line}\nAlice -> Bob : hi")
      d.renderable?.should be_true
      s = d.elements.first.as(PlantUML::Scale)
      s.value.should eq line.lchop("scale ")
      s.layout?.should be_true
    end
  end

  it "refuses a zero scale, as the oracle does (T73)" do
    ["scale 0", "scale 0/2", "scale 2/0"].each do |line|
      d = parse("#{line}\nAlice -> Bob : hi")
      d.renderable?.should be_false
      d.unsupported.first.construct.should eq "scale"
    end
  end

  it "does not take a participant called Scale for the command" do
    parse("Scale -> Bob : hi").messages.size.should eq 1
  end
end

describe "PlantUML skinparam block closing line" do
  it "refuses a parameter written on a block's closing line, which the oracle silently drops" do
    d = parse("skinparam sequence {\n  MessageAlign right }\nAlice -> Bob : hi")
    d.skinparams.should be_empty
    d.unsupported.map(&.line_number).should eq [3]
  end
end

describe PlantUML::Pragma do
  it "records !pragma teoz, with any value or none, as a no-op the diagram can be drawn with (T115-T117)" do
    ["!pragma teoz true", "!pragma teoz false", "!pragma teoz", "!PRAGMA TEOZ TRUE"].each do |line|
      d = parse("#{line}\nAlice -> Bob : hi")
      d.renderable?.should be_true
      p = d.elements.first.as(PlantUML::Pragma)
      p.name.should eq "teoz"
      p.no_op?.should be_true
      p.layout?.should be_false
    end
    parse("!pragma teoz").elements.first.as(PlantUML::Pragma).value.should be_nil
  end

  it "records other pragmas like skinparams: sequence_message_span is layout, an unknown one is not (T118, T120)" do
    span = parse("!pragma sequence_message_span true\nAlice -> Bob : hi").elements.first.as(PlantUML::Pragma)
    span.value.should eq "true"
    span.layout?.should be_true
    span.no_op?.should be_false
    d = parse("!pragma fooBar baz\nAlice -> Bob : hi")
    d.renderable?.should be_true
    foo = d.elements.first.as(PlantUML::Pragma)
    {foo.name, foo.value, foo.layout?}.should eq({"foobar", "baz", false})
  end

  it "refuses the pragmas the oracle rejects, naming !pragma (T97, T98, T128)" do
    ["!pragma 123 abc", "!pragma graphviz_dot jdot", "!pragma graphviz_dot",
     "!pragma layout", "!pragma svgsize", "!pragma"].each do |line|
      d = parse("Alice -> Bob : hi\n#{line}\nBob -> Alice : ok")
      d.renderable?.should be_false
      u = d.unsupported.first
      {u.line_number, u.construct, u.reason}.should eq({3, "!pragma", PlantUML::Unsupported::Reason::OutOfScope})
    end
  end

  it "still refuses every other ! line as the preprocessor" do
    parse("!pragmatic x\nAlice -> Bob : hi").unsupported.first.reason
      .should eq PlantUML::Unsupported::Reason::Preprocessor
  end
end

describe "PlantUML skin and scale refusals (N9)" do
  it "refuses a skin by name as not implemented: it is sequence syntax that moves geometry (T81, T96)" do
    ["skin rose", "skin nosuchskin"].each do |line|
      u = parse("#{line}\nAlice -> Bob : hi").unsupported.first
      {u.construct, u.reason}.should eq({"skin", PlantUML::Unsupported::Reason::NotImplemented})
    end
  end

  it "refuses a zero scale as not implemented, naming scale: the command is sequence syntax (T73, T95)" do
    u = parse("scale 0\nAlice -> Bob : hi").unsupported.first
    {u.line_number, u.construct, u.reason}.should eq({2, "scale", PlantUML::Unsupported::Reason::NotImplemented})
  end
end
