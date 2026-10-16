require "./spec_helper"

# Area 02 (formal-spec/02-participants.md). One example per row of that
# document's *Where burl differs* table that was a defect and is fixed,
# each asserting the oracle's answer. "T<n>" is the document's
# transcript n, run under PlantUML 1.2026.3.

private def parse(source : String)
  PlantUML.parse(source)
end

private def ids(d)
  d.participants.map(&.id)
end

describe "PlantUML participants (area 02)" do
  describe "D2: the column order is a stable sort by order, no order counting as 0" do
    it "draws a negative order before every participant without one (T29)" do
      d = parse("@startuml\nZed -> Amy\nparticipant Neg order -1\n@enduml")
      d.participant?("Neg").not_nil!.order.should eq -1
      ids(d).should eq ["Neg", "Zed", "Amy"]
    end

    it "treats order 0 as no order, so it keeps its place (T30)" do
      d = parse("@startuml\nparticipant Zero order 0\nZed -> Amy\n@enduml")
      ids(d).should eq ["Zero", "Zed", "Amy"]
    end

    it "keeps equal orders in the order they were inserted (T31)" do
      d = parse("@startuml\nparticipant A order 5\nparticipant B order 5\nparticipant C order 1\nA -> B\n@enduml")
      ids(d).should eq ["C", "A", "B"]
    end
  end

  describe "D3: re-declaring moves the participant last and changes nothing else" do
    it "moves a re-declared participant to the end of its order group (T35)" do
      d = parse("@startuml\nZed -> Amy\nparticipant Zed\n@enduml")
      ids(d).should eq ["Amy", "Zed"]
    end

    it "ignores the order a re-declaration gives (T36)" do
      d = parse("@startuml\nZed -> Amy\nparticipant Zed order -5\n@enduml")
      ids(d).should eq ["Amy", "Zed"]
      d.participant?("Zed").not_nil!.order.should be_nil
    end

    it "ignores the kind a re-declaration gives (T37)" do
      d = parse("@startuml\nBob -> Alice\nactor Bob\n@enduml")
      d.participant?("Bob").not_nil!.kind.should eq PlantUML::ParticipantKind::Participant
      ids(d).should eq ["Alice", "Bob"]
    end

    it "ignores the display, stereotype and colour a re-declaration gives (T38)" do
      d = parse(%(@startuml\nparticipant "Foo" as L2\nparticipant L2 <<S>> #red\nL2 -> X\n@enduml))
      p = d.participant?("L2").not_nil!
      p.name.should eq "Foo"
      p.stereotype.should be_nil
      p.color.should be_nil
      d.participants.size.should eq 2
    end

    it "keeps the re-declaring line as a declaration element of the same participant" do
      d = parse("@startuml\nZed -> Amy\nparticipant Zed\n@enduml")
      decl = d.elements[1].as(PlantUML::ParticipantDecl)
      decl.redeclaration?.should be_true
      decl.participant.should be d.participant?("Zed").not_nil!
    end
  end

  describe "D1, N1, N2: an unquoted id cannot contain a hyphen, anywhere" do
    it "refuses participant Foo-Bar, naming the hyphenated id (T77)" do
      d = parse("@startuml\nparticipant Foo-Bar\n@enduml")
      d.renderable?.should be_false
      # The refused line explains the emptiness, so D4 stays silent
      # (frame.cr: "empty diagram" fires only when nothing else was refused).
      d.unsupported.map(&.construct).should eq ["Foo-Bar"]
      d.participant?("Foo").should be_nil
      d.participants.should be_empty
    end

    it "refuses a hyphenated declaration after a valid line (T79)" do
      d = parse("@startuml\nAlice -> Bob\nparticipant Foo-Bar\n@enduml")
      d.renderable?.should be_false
      ids(d).should eq ["Alice", "Bob"]
      d.unsupported.first.line_number.should eq 3
    end

    it "refuses a hyphenated alias on either side of as" do
      d = parse(%(@startuml\nparticipant "Long" as Foo-Bar\nactor Foo-Bar as Z\nAlice -> Bob : y\n@enduml))
      d.unsupported.map(&.construct).should eq ["Foo-Bar", "Foo-Bar"]
    end

    it "refuses a hyphenated message target under the target's name (N2)" do
      d = parse("@startuml\nAlice -> Foo-Bar : x\nAlice -> Bob : y\n@enduml")
      d.unsupported.map(&.construct).should eq ["Foo-Bar"]
      d.unsupported.first.detail.not_nil!.should contain "may not contain a hyphen"
    end
  end

  describe "D4, D5, D9: the declaration tail" do
    it "refuses an order of eight digits (T33)" do
      d = parse("@startuml\nparticipant Big order 12345678\nZed -> Amy\n@enduml")
      d.renderable?.should be_false
      d.unsupported.first.construct.should eq "participant"
    end

    it "accepts an order of seven digits (T33)" do
      d = parse("@startuml\nparticipant Big order 1234567\nZed -> Amy\n@enduml")
      d.participant?("Big").not_nil!.order.should eq 1234567
    end

    it "refuses a colour written before order (T18)" do
      d = parse("@startuml\nparticipant Foo #red order 1\nFoo -> X\n@enduml")
      d.unsupported.map(&.line_number).should eq [2]
    end

    it "refuses a stereotype written after order (T19)" do
      d = parse("@startuml\nparticipant Foo order 10 <<S>>\nFoo -> X\n@enduml")
      d.unsupported.map(&.line_number).should eq [2]
    end

    it "reads every slot in sequence: stereotype, order, url, colour (T19, T20)" do
      d = parse("@startuml\nparticipant Foo <<S>> order 10 [[http://example.com]] #red\nFoo -> X\n@enduml")
      p = d.participant?("Foo").not_nil!
      {p.stereotype, p.order, p.color}.should eq({"S", 10, "#red"})
      d.renderable?.should be_true
    end

    it "lets an id run straight into order (T34)" do
      d = parse("@startuml\nparticipant Aorder 1\nZed -> Amy\n@enduml")
      d.participant?("A").not_nil!.order.should eq 1
      d.participant?("Aorder").should be_nil
    end
  end

  describe "D6: colours" do
    it "sees the id boundary at a colour that abuts it (T16c)" do
      d = parse("@startuml\nparticipant Foo#red\nFoo -> X\n@enduml")
      ids(d).should eq ["Foo", "X"]
      d.participant?("Foo").not_nil!.color.should eq "#red"
    end

    it "records a two-colour gradient (T16a, T16e)" do
      d = parse("@startuml\nparticipant Foo #red-blue\nparticipant Bar #red|blue\nparticipant Baz #red/blue\n@enduml")
      d.participants.map(&.color).should eq ["#red-blue", "#red|blue", "#red/blue"]
      d.renderable?.should be_true
    end

    it "refuses an unknown colour name (T16f)" do
      d = parse("@startuml\nparticipant Foo #ADD1B2\nparticipant Bar #nosuchcolour\nFoo -> Bar\n@enduml")
      d.unsupported.map(&.line_number).should eq [3]
      d.participant?("Foo").not_nil!.color.should eq "#ADD1B2"
    end

    it "refuses #line: and #back: forms, ## and a one-character colour (T16a, T16b, T16d, T17)" do
      %w(#line:red #back:blue;line:green ##red #F #red\\\\blue).each do |c|
        d = parse("@startuml\nparticipant Foo #{c}\nFoo -> X\n@enduml")
        d.unsupported.map(&.line_number).should eq [2]
      end
    end

    it "accepts named colours in any case, and 3, 6 and 8 digit hex (T16e)" do
      %w(#red #LightBlue #lightblue #FFF #FF0000 #FF0000FF).each do |c|
        parse("@startuml\nparticipant Foo #{c}\n@enduml").renderable?.should be_true
      end
      parse("@startuml\nparticipant Foo #FFFF\n@enduml").renderable?.should be_false
    end
  end

  describe "D7, D8, D18: the characters of an id" do
    it "refuses a space in an unquoted id (T8)" do
      d = parse("@startuml\nparticipant Foo Bar\nFoo -> X\n@enduml")
      d.unsupported.map(&.line_number).should eq [2]
    end

    it "refuses a dollar sign in an unquoted id (T10)" do
      d = parse("@startuml\nparticipant Foo$Bar\nFoo -> X\n@enduml")
      d.unsupported.map(&.line_number).should eq [2]
      d.participant?("Foo$Bar").should be_nil
    end

    it "refuses a backslash-n in an unquoted id (T71)" do
      d = parse(%(@startuml\nparticipant L as "Top\\nBottom"\nparticipant Plain\\nName\nL -> X\n@enduml))
      d.unsupported.map(&.line_number).should eq [3]
      d.participant?("L").not_nil!.name.should eq "Top\\nBottom"
    end

    it "treats typographic double quotes as quotes (T11)" do
      d = parse("@startuml\nparticipant “Foo Bar”\n\"Foo Bar\" -> X\n@enduml")
      ids(d).should eq ["Foo Bar", "X"]
      d.participant?("Foo Bar").not_nil!.declared?.should be_true
    end

    it "refuses an empty quoted id (T12)" do
      d = parse(%(@startuml\nparticipant ""\nA -> B\n@enduml))
      d.unsupported.map(&.line_number).should eq [2]
      ids(d).should eq ["A", "B"]
    end
  end

  describe "D10: boxes" do
    it "puts a participant in an unlabelled box, whose label is empty (T44)" do
      d = parse("@startuml\nbox\nparticipant A\nend box\nA -> B\n@enduml")
      d.participant?("A").not_nil!.box.should eq ""
      d.participant?("B").not_nil!.box.should be_nil
    end

    it "reads box #red as a box with a colour and no label (T46)" do
      d = parse("@startuml\nbox #red\nparticipant A\nend box\nA -> B\n@enduml")
      a = d.participant?("A").not_nil!
      a.box.should eq ""
      a.enclosure.not_nil!.color.should eq "#red"
    end

    it "keeps the outer box open after an inner one closes (T47)" do
      d = parse(<<-PUML)
        @startuml
        box "Outer"
        participant A
        box "Inner"
        participant B
        end box
        participant C
        end box
        A -> B
        B -> C
        @enduml
        PUML
      d.participants.map(&.box).should eq ["Outer", "Inner", "Outer"]
      b = d.participant?("B").not_nil!
      b.boxes.map(&.label).should eq ["Inner", "Outer"]
      b.enclosure.not_nil!.parent.should be d.participant?("A").not_nil!.enclosure
    end

    # A bare label is `CommandBoxStart`'s NAME2, `[^#]+`, its blank before
    # the `#colour` kept: 1.2026.8 sizes the title with it (plan 318 note
    # 549, `w6`, RND-3a).
    it "closes a box with endbox and reads a bare label (T45)" do
      d = parse("@startuml\nbox Plain Label #red\nparticipant A\nendbox\nA -> B\n@enduml")
      d.participant?("A").not_nil!.box.should eq "Plain Label "
      d.participant?("B").not_nil!.box.should be_nil
      d.renderable?.should be_true
    end

    it "refuses end box with no box open (T49)" do
      d = parse("@startuml\nend box\nA -> B\n@enduml")
      d.unsupported.map(&.construct).should eq ["end box"]
      d.unsupported.first.detail.not_nil!.should contain "Missing starting box"
    end

    it "does not read a name that starts with box as a box (Boxer)" do
      d = parse("@startuml\nBoxer -> A\n@enduml")
      d.messages.size.should eq 1
      d.participant?("Boxer").not_nil!.box.should be_nil
    end

    it "gives two boxes with one label two identities (T54)" do
      d = parse(%(@startuml\nbox "Same"\nparticipant A\nend box\nparticipant M\nbox "Same"\nparticipant B\nend box\n@enduml))
      a = d.participant?("A").not_nil!.enclosure.not_nil!
      b = d.participant?("B").not_nil!.enclosure.not_nil!
      a.should_not be b
    end
  end

  describe "D13: the multi-line participant block" do
    it "reads the lines between [ and ] as the display (T65)" do
      d = parse("@startuml\nparticipant Foo [\n  =Title\n  ----\n  second line\n]\nFoo -> X\n@enduml")
      d.renderable?.should be_true
      d.participant?("Foo").not_nil!.name.should eq "=Title\n----\nsecond line"
      d.elements.size.should eq 2
      d.elements.first.as(PlantUML::ParticipantDecl).line_number.should eq 2
    end

    it "drops text before the closing bracket (T66)" do
      d = parse("@startuml\nparticipant Foo [\nfirst\nlast]\nFoo -> X\n@enduml")
      d.participant?("Foo").not_nil!.name.should eq "first"
    end

    it "reads order on the block form and ignores its colour (T67, T68)" do
      d = parse("@startuml\nparticipant Foo order 3 #red [\nbody\n]\nparticipant Early order 1\nFoo -> X\n@enduml")
      ids(d).should eq ["X", "Early", "Foo"]
      d.participant?("Foo").not_nil!.color.should be_nil
    end

    it "refuses a block that is never closed, naming the opening line" do
      d = parse("@startuml\nparticipant Foo [\nbody\n@enduml")
      d.renderable?.should be_false
      d.unsupported.first.line_number.should eq 2
    end
  end
end
